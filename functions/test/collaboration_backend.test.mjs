import test from 'node:test';
import assert from 'node:assert/strict';

import { AdminBackendService } from '../src/adminService.mjs';
import {
  createFlowProvider,
  signFlowParams,
  SimulatedFlowProvider,
  verifyFlowSignature,
} from '../src/flowClient.mjs';
import { CollaborationBackendService } from '../src/collaborationService.mjs';
import {
  GRACE_PERIOD_DAYS,
  MIN_CONTRIBUTION_CLP,
  RELICARIO_QUOTAS,
  SUGGESTED_COFFEE_AMOUNTS_CLP,
  validateContributionRequest,
} from '../src/plans.mjs';

class InMemoryAdminFirestore {
  constructor() {
    this.store = new Map();
  }

  doc(path) {
    return {
      path,
      get: async () => ({
        exists: this.store.has(path),
        data: () => (this.store.has(path) ? structuredClone(this.store.get(path)) : undefined),
      }),
      set: async (data, opts = {}) => {
        if (opts.merge && this.store.has(path)) {
          this.store.set(path, { ...this.store.get(path), ...structuredClone(data) });
        } else {
          this.store.set(path, structuredClone(data));
        }
      },
    };
  }

  async runTransaction(fn) {
    const writes = [];
    const tx = {
      get: async (docRef) => docRef.get(),
      set: (docRef, data, opts = {}) => {
        writes.push({ docRef, data: structuredClone(data), opts });
      },
    };
    const result = await fn(tx);
    for (const w of writes) {
      await w.docRef.set(w.data, w.opts);
    }
    return result;
  }

  listByPrefix(prefix) {
    const items = [];
    for (const [k, v] of this.store.entries()) {
      if (k.startsWith(prefix)) items.push({ path: k, data: structuredClone(v) });
    }
    return items;
  }
}

test('1. Flow.cl HMAC-SHA256 firma alfabéticamente y rechaza manipulaciones', () => {
  const secret = 'sandbox_secret_test_key';
  const params = {
    subject: 'Verbum — Un Café',
    apiKey: 'sandbox_api_key',
    amount: '2990',
    currency: 'CLP',
  };
  const sig = signFlowParams(params, secret);
  assert.equal(sig.length, 64);
  assert.equal(verifyFlowSignature(params, sig, secret), true);
  assert.equal(verifyFlowSignature({ ...params, amount: '100' }, sig, secret), false);
});

test('2. Modelo Un Café: mínimo $2.990 CLP, 1/2/3 cafés, personalizado, único por defecto y anual oculta', () => {
  assert.equal(MIN_CONTRIBUTION_CLP, 2990);
  assert.deepEqual(SUGGESTED_COFFEE_AMOUNTS_CLP, [2990, 5980, 8970]);
  assert.deepEqual(RELICARIO_QUOTAS.camino_abierto, { passages: 5, annotations: 10 });
  assert.deepEqual(RELICARIO_QUOTAS.custodio, { passages: 50, annotations: 100 });
  assert.equal(GRACE_PERIOD_DAYS, 5);

  // Por defecto: aporte único 30 días, sin renovación
  const def = validateContributionRequest({});
  assert.equal(def.frequency, 'one_time');
  assert.equal(def.autoRenew, false);
  assert.equal(def.amountClp, 2990);
  assert.equal(def.isCustomAmount, false);

  // 2 y 3 cafés + importe personalizado reciben cuotas idénticas (50/100)
  const twoCoffees = validateContributionRequest({ amountClp: 5980 });
  const custom = validateContributionRequest({ amountClp: 12000 });
  assert.equal(twoCoffees.isCustomAmount, false);
  assert.equal(custom.isCustomAmount, true);
  assert.deepEqual(twoCoffees.quotas, custom.quotas);

  // Rechaza < $2.990, anual reservada y mensual sin consentimiento explícito
  assert.throws(() => validateContributionRequest({ amountClp: 2989 }));
  assert.throws(() => validateContributionRequest({ frequency: 'annual_reserved', amountClp: 29900 }));
  assert.throws(() =>
    validateContributionRequest({ frequency: 'monthly_recurring', amountClp: 2990, recurringConsent: false }),
    /consentimiento explícito/,
  );

  // Mensual CON consentimiento explícito es aceptado
  const monthly = validateContributionRequest({
    frequency: 'monthly_recurring',
    amountClp: 5980,
    recurringConsent: true,
  });
  assert.equal(monthly.autoRenew, true);
});

test('3. Aporte único (30 días, sin renovación) vence automáticamente sin renovar ni borrar datos', async () => {
  const db = new InMemoryAdminFirestore();
  const flow = new SimulatedFlowProvider();
  let clock = new Date('2026-12-09T12:00:00.000Z');
  const service = new CollaborationBackendService({
    db,
    flowProvider: flow,
    nowProvider: () => clock,
  });

  await db.doc('users/uid_cafe/passages/p1').set({ referencia: 'Salmos 23:1-6' });

  const order = await service.createContribution({
    uid: 'uid_cafe',
    email: 'cafe@demo.verbum',
    amountClp: 5980, // 2 cafés, aporte único por defecto
    idempotencyKey: 'idem_cafe_1',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });
  assert.equal(order.frequency, 'one_time');
  assert.equal(order.autoRenew, false);

  flow.setSimulatedPaymentStatus(order.token, 2);
  const confirmed = await service.confirmPaymentByToken({ token: order.token });
  assert.equal(confirmed.status, 'paid');
  assert.deepEqual(confirmed.quotas, { passages: 50, annotations: 100 });

  // Un aporte único NO puede renovarse automáticamente
  await assert.rejects(
    () => service.processRenewal({ uid: 'uid_cafe', renewalEventId: 'ren_bad', paid: true }),
    /aporte único no puede renovarse/,
  );

  // A los 30 días vence directamente a expired y conserva los datos personales
  clock = new Date(new Date(confirmed.validUntil).getTime() + 1000);
  const exp = await service.reconcileEntitlementExpiration({ uid: 'uid_cafe' });
  assert.equal(exp.status, 'expired');
  assert.equal((await db.doc('users/uid_cafe/passages/p1').get()).exists, true);
});

test('4. Cuotas de almacenamiento en backend (5/10 vs 50/100) y bloqueo de elusión vía archivado', async () => {
  const db = new InMemoryAdminFirestore();
  const flow = new SimulatedFlowProvider();
  const now = new Date('2026-12-09T12:00:00.000Z');
  const service = new CollaborationBackendService({
    db,
    flowProvider: flow,
    nowProvider: () => now,
  });

  // Camino Abierto: 5 pasajes / 10 anotaciones
  const caOk = await service.validateStorageQuota({
    uid: 'uid_ca',
    entityType: 'passage',
    currentActiveCount: 4,
    currentArchivedCount: 0,
  });
  assert.equal(caOk.allowed, true);
  assert.equal(caOk.limit, 5);

  // Archivar 2 pasajes cuando se tienen 3 activos + 2 archivados = 5 -> NO permite crear un 6to para eludir cuota
  const caBypass = await service.validateStorageQuota({
    uid: 'uid_ca',
    entityType: 'passage',
    currentActiveCount: 3,
    currentArchivedCount: 2,
  });
  assert.equal(caBypass.allowed, false);

  // Pero SÍ permite recuperar uno archivado si activos < 5
  const caRecover = await service.validateStorageQuota({
    uid: 'uid_ca',
    entityType: 'passage',
    currentActiveCount: 3,
    currentArchivedCount: 2,
    isRecovery: true,
  });
  assert.equal(caRecover.allowed, true);

  // Custodio activo: 50 pasajes / 100 anotaciones (NO ilimitado)
  const order = await service.createContribution({
    uid: 'uid_cust',
    email: 'cust@demo.verbum',
    amountClp: 8970,
    idempotencyKey: 'idem_cust_q',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });
  flow.setSimulatedPaymentStatus(order.token, 2);
  await service.confirmPaymentByToken({ token: order.token });

  const cust49 = await service.validateStorageQuota({
    uid: 'uid_cust',
    entityType: 'passage',
    currentActiveCount: 49,
  });
  assert.equal(cust49.allowed, true);
  assert.equal(cust49.limit, 50);

  const cust50 = await service.validateStorageQuota({
    uid: 'uid_cust',
    entityType: 'passage',
    currentActiveCount: 50,
  });
  assert.equal(cust50.allowed, false);

  const cust100Ann = await service.validateStorageQuota({
    uid: 'uid_cust',
    entityType: 'annotation',
    currentActiveCount: 100,
  });
  assert.equal(cust100Ann.allowed, false);
  assert.equal(cust100Ann.limit, 100);
});

test('5. Confirmación con monto manipulado rechazada; mensual con consentimiento renueva, entra en 5d de gracia y cancela', async () => {
  const db = new InMemoryAdminFirestore();
  const flow = new SimulatedFlowProvider();
  let clock = new Date('2026-12-09T12:00:00.000Z');
  const service = new CollaborationBackendService({
    db,
    flowProvider: flow,
    nowProvider: () => clock,
  });

  // Monto manipulado rechazado
  const badOrder = await service.createContribution({
    uid: 'uid_tamper',
    email: 't@demo.verbum',
    amountClp: 5980,
    idempotencyKey: 'idem_t1',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });
  flow.setSimulatedPaymentStatus(badOrder.token, 2, { amount: 2990 });
  await assert.rejects(() => service.confirmPaymentByToken({ token: badOrder.token }), /Importe inválido/);

  // Mensual con consentimiento explícito
  const order = await service.createContribution({
    uid: 'uid_monthly',
    email: 'm@demo.verbum',
    frequency: 'monthly_recurring',
    amountClp: 2990,
    recurringConsent: true,
    idempotencyKey: 'idem_m1',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });
  flow.setSimulatedPaymentStatus(order.token, 2);
  const confirmed = await service.confirmPaymentByToken({ token: order.token });
  assert.equal(confirmed.autoRenew, true);

  const renewed = await service.processRenewal({
    uid: 'uid_monthly',
    renewalEventId: 'ren_1',
    paid: true,
  });
  assert.equal(renewed.status, 'active');

  clock = new Date(new Date(renewed.validUntil).getTime() + 1000);
  const grace = await service.processRenewal({
    uid: 'uid_monthly',
    renewalEventId: 'ren_2_fail',
    paid: false,
  });
  assert.equal(grace.status, 'grace_period');

  clock = new Date(new Date(grace.graceUntil).getTime() + 1000);
  const expired = await service.reconcileEntitlementExpiration({ uid: 'uid_monthly' });
  assert.equal(expired.status, 'expired');
});

test('6. AdminBackendService ejecuta auditoría atómica y estadísticas agregadas sin revelar contenido privado', async () => {
  const db = new InMemoryAdminFirestore();
  const admin = new AdminBackendService({ db });

  const stats = admin.buildAggregatedStorageStats({
    actor: { uid: 'mod_1', role: 'moderator' },
    countersList: [
      { passagesCount: 5, annotationsCount: 10, archivedCount: 2, privateText: 'SECRETO' },
      { passagesCount: 20, annotationsCount: 40, archivedCount: 0 },
    ],
  });
  assert.deepEqual(stats, {
    sampledAccounts: 2,
    totalPassages: 25,
    totalAnnotations: 50,
    totalArchived: 2,
  });
  assert.equal('privateText' in stats, false);

  const granted = await admin.setCustodioEntitlementWithAudit({
    actor: { uid: 'admin_1', role: 'admin' },
    targetUid: 'uid_u1',
    action: 'grant',
    amountClp: 2990,
    reason: 'Autorización administrativa verificada',
    authorizationRef: 'ACTA-51',
  });
  assert.equal(granted.status, 'active');
  assert.equal((await db.doc(`admin_audit_logs/${granted.auditId}`).get()).exists, true);
  assert.equal((await db.doc('users/uid_u1/entitlements/current').get()).data().passagesLimit, 50);
});

test('7. Proveedor simulado vs Flow Sandbox y bloqueo de producción', () => {
  assert.equal(createFlowProvider({}).isSimulated, true);
  assert.throws(() => createFlowProvider({ FLOW_ENV: 'production' }));
});
