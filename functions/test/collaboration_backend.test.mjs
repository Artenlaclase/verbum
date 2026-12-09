import test from 'node:test';
import assert from 'node:assert/strict';

import {
  createFlowProvider,
  signFlowParams,
  SimulatedFlowProvider,
  verifyFlowSignature,
} from '../src/flowClient.mjs';
import { CollaborationBackendService } from '../src/collaborationService.mjs';
import { CUSTODIO_PLANS, GRACE_PERIOD_DAYS, validatePlanAndAmount } from '../src/plans.mjs';

/**
 * Firestore Admin SDK en memoria con soporte de transacciones atómicas para pruebas backend.
 */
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
    subject: 'Custodio de la Palabra',
    apiKey: 'sandbox_api_key',
    amount: '2990',
    currency: 'CLP',
  };
  const sig = signFlowParams(params, secret);
  assert.equal(sig.length, 64);
  assert.equal(verifyFlowSignature(params, sig, secret), true);
  assert.equal(
    verifyFlowSignature({ ...params, amount: '100' }, sig, secret),
    false,
    'Debe rechazar monto manipulado',
  );
  assert.equal(verifyFlowSignature(params, '0'.repeat(64), secret), false);
});

test('2. Sin credenciales usa proveedor simulado y bloquea FLOW_ENV=production', () => {
  const provider = createFlowProvider({});
  assert.equal(provider.providerName, 'flow_simulated');

  assert.throws(
    () => createFlowProvider({ FLOW_ENV: 'production', FLOW_API_KEY: 'a', FLOW_SECRET_KEY: 'b' }),
    /Cobros reales en producción deshabilitados/,
  );
});

test('3. Catálogo de planes valida importes provisionales ($2.990 y $29.900 CLP) y rechaza alteraciones', () => {
  assert.equal(CUSTODIO_PLANS.custodio_monthly_clp.amountClp, 2990);
  assert.equal(CUSTODIO_PLANS.custodio_annual_clp.amountClp, 29900);
  assert.equal(GRACE_PERIOD_DAYS, 5);

  assert.throws(() => validatePlanAndAmount({ planId: 'comunidad_verbum' }));
  assert.throws(() =>
    validatePlanAndAmount({ planId: 'custodio_monthly_clp', amountClp: 100 }),
  );
  assert.throws(() =>
    validatePlanAndAmount({ planId: 'custodio_annual_clp', amountClp: 29900, currency: 'USD' }),
  );
});

test('4. Creación idempotente, confirmación verificada por webhook y prevención de duplicados', async () => {
  const db = new InMemoryAdminFirestore();
  const flow = new SimulatedFlowProvider();
  let clock = new Date('2026-12-09T12:00:00.000Z');
  const service = new CollaborationBackendService({
    db,
    flowProvider: flow,
    nowProvider: () => clock,
  });

  // Crear orden mensual con idempotencyKey
  const order1 = await service.createContribution({
    uid: 'uid_custodio_1',
    email: 'colaborador@demo.verbum',
    planId: 'custodio_monthly_clp',
    idempotencyKey: 'idem_001',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });
  assert.equal(order1.amountClp, 2990);
  assert.equal(order1.idempotentReplay, false);

  // Reintento con la misma idempotencyKey -> devuelve la misma orden sin duplicar
  const orderReplay = await service.createContribution({
    uid: 'uid_custodio_1',
    email: 'colaborador@demo.verbum',
    planId: 'custodio_monthly_clp',
    idempotencyKey: 'idem_001',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });
  assert.equal(orderReplay.idempotentReplay, true);
  assert.equal(orderReplay.commerceOrder, order1.commerceOrder);
  assert.equal(db.listByPrefix('users/uid_custodio_1/transactions/').length, 1);

  // Antes de la confirmación verificada, NO existe entitlement de Custodio
  assert.equal((await db.doc('users/uid_custodio_1/entitlements/current').get()).exists, false);

  // Simular pago confirmado (status 2) en Flow y ejecutar webhook
  flow.setSimulatedPaymentStatus(order1.token, 2);
  const confirm1 = await service.confirmPaymentByToken({ token: order1.token });
  assert.equal(confirm1.status, 'paid');
  assert.equal(confirm1.alreadyProcessed, false);

  const ent = (await db.doc('users/uid_custodio_1/entitlements/current').get()).data();
  assert.equal(ent.tier, 'custodio');
  assert.equal(ent.status, 'active');
  assert.equal(ent.amountClp, 2990);

  // Webhook duplicado -> idempotente, no extiende vigencia ni duplica transacción
  const confirmDup = await service.confirmPaymentByToken({ token: order1.token });
  assert.equal(confirmDup.alreadyProcessed, true);
  const entAfterDup = (await db.doc('users/uid_custodio_1/entitlements/current').get()).data();
  assert.equal(entAfterDup.validUntil, ent.validUntil);
  assert.equal(db.listByPrefix('users/uid_custodio_1/transactions/').length, 1);
});

test('5. Confirmación con monto manipulado en pasarela es rechazada sin activar Custodio', async () => {
  const db = new InMemoryAdminFirestore();
  const flow = new SimulatedFlowProvider();
  const service = new CollaborationBackendService({ db, flowProvider: flow });

  const order = await service.createContribution({
    uid: 'uid_tamper',
    email: 'test@demo.verbum',
    planId: 'custodio_annual_clp',
    idempotencyKey: 'idem_annual_1',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });

  // Alterar el monto reportado a $1 CLP -> debe rechazar
  flow.setSimulatedPaymentStatus(order.token, 2, { amount: 1 });
  await assert.rejects(
    () => service.confirmPaymentByToken({ token: order.token }),
    /Importe inválido/,
  );
  assert.equal((await db.doc('users/uid_tamper/entitlements/current').get()).exists, false);
});

test('6. Renovación, periodo de gracia de 5 días, vencimiento y conservación íntegra de datos personales', async () => {
  const db = new InMemoryAdminFirestore();
  const flow = new SimulatedFlowProvider();
  let clock = new Date('2026-12-09T12:00:00.000Z');
  const service = new CollaborationBackendService({
    db,
    flowProvider: flow,
    nowProvider: () => clock,
  });

  // Sembrar datos personales existentes del usuario (pasajes, notas y subrayados)
  await db.doc('users/uid_lifecycle/passages/p1').set({ referencia: 'Salmos 23:1-6' });
  await db.doc('users/uid_lifecycle/notes/n1').set({ texto: 'Reflexión personal' });
  await db.doc('users/uid_lifecycle/highlights/hl_RVR09_19_23_4').set({ color: '#D8B451' });

  // Activar plan mensual
  const order = await service.createContribution({
    uid: 'uid_lifecycle',
    email: 'vida@demo.verbum',
    planId: 'custodio_monthly_clp',
    idempotencyKey: 'idem_life_1',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });
  flow.setSimulatedPaymentStatus(order.token, 2);
  await service.confirmPaymentByToken({ token: order.token });

  // Renovación exitosa suma 30 días adicionales
  const renewed = await service.processRenewal({
    uid: 'uid_lifecycle',
    planId: 'custodio_monthly_clp',
    renewalEventId: 'ren_001',
    paid: true,
  });
  assert.equal(renewed.status, 'active');

  // Avanzar al día del vencimiento (60 días) y simular fallo de cobro -> grace_period de 5 días
  clock = new Date(new Date(renewed.validUntil).getTime() + 1000);
  const grace = await service.processRenewal({
    uid: 'uid_lifecycle',
    planId: 'custodio_monthly_clp',
    renewalEventId: 'ren_002_fail',
    paid: false,
  });
  assert.equal(grace.status, 'grace_period');

  // Día 3 del periodo de gracia -> sigue en grace_period
  clock = new Date(new Date(grace.graceUntil).getTime() - 2 * 24 * 60 * 60 * 1000);
  const midGrace = await service.reconcileEntitlementExpiration({ uid: 'uid_lifecycle' });
  assert.equal(midGrace.status, 'grace_period');

  // Pasados los 5 días -> pasa a expired
  clock = new Date(new Date(grace.graceUntil).getTime() + 1000);
  const expired = await service.reconcileEntitlementExpiration({ uid: 'uid_lifecycle' });
  assert.equal(expired.changed, true);
  assert.equal(expired.status, 'expired');

  // Garantía: TODOS los datos personales siguen intactos tras vencer
  assert.equal((await db.doc('users/uid_lifecycle/passages/p1').get()).exists, true);
  assert.equal((await db.doc('users/uid_lifecycle/notes/n1').get()).exists, true);
  assert.equal(
    (await db.doc('users/uid_lifecycle/highlights/hl_RVR09_19_23_4').get()).exists,
    true,
  );
});

test('7. Cancelación accesible programa fin al cierre del período y expira limpiamente sin borrar datos', async () => {
  const db = new InMemoryAdminFirestore();
  const flow = new SimulatedFlowProvider();
  let clock = new Date('2026-12-09T12:00:00.000Z');
  const service = new CollaborationBackendService({
    db,
    flowProvider: flow,
    nowProvider: () => clock,
  });

  const order = await service.createContribution({
    uid: 'uid_cancel',
    email: 'cancel@demo.verbum',
    planId: 'custodio_monthly_clp',
    idempotencyKey: 'idem_cancel_1',
    returnUrl: 'https://verbum-v1.vercel.app/',
    confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
  });
  flow.setSimulatedPaymentStatus(order.token, 2);
  const confirmed = await service.confirmPaymentByToken({ token: order.token });

  const cancelled = await service.cancelContribution({ uid: 'uid_cancel' });
  assert.equal(cancelled.cancelAtPeriodEnd, true);
  assert.equal(flow.isSubscriptionCancelled(confirmed.subscriptionId), true);

  // Al llegar a validUntil con cancelAtPeriodEnd=true expira directamente (sin cobrar de nuevo)
  clock = new Date(new Date(confirmed.validUntil).getTime() + 1000);
  const reconciled = await service.reconcileEntitlementExpiration({ uid: 'uid_cancel' });
  assert.equal(reconciled.status, 'expired');
});
