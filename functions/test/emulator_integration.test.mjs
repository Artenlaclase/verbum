import test from 'node:test';
import assert from 'node:assert/strict';

import { AdminBackendService } from '../src/adminService.mjs';
import { CollaborationBackendService } from '../src/collaborationService.mjs';
import {
  createFlowProvider,
  FlowSandboxClient,
  SimulatedFlowProvider,
} from '../src/flowClient.mjs';

const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8085';
const PROJECT_ID = 'demo-verbum';
const BASE_DOC_URL = `http://${EMULATOR_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents`;

function toFsValue(val) {
  if (val === null || val === undefined) return { nullValue: null };
  if (typeof val === 'boolean') return { booleanValue: val };
  if (typeof val === 'number') {
    return Number.isInteger(val) ? { integerValue: String(val) } : { doubleValue: val };
  }
  if (typeof val === 'string') return { stringValue: val };
  if (Array.isArray(val)) {
    return { arrayValue: { values: val.map(toFsValue) } };
  }
  if (typeof val === 'object') {
    const fields = {};
    for (const [k, v] of Object.entries(val)) {
      fields[k] = toFsValue(v);
    }
    return { mapValue: { fields } };
  }
  return { stringValue: String(val) };
}

function fromFsValue(v) {
  if (!v) return null;
  if ('nullValue' in v) return null;
  if ('booleanValue' in v) return v.booleanValue;
  if ('integerValue' in v) return Number(v.integerValue);
  if ('doubleValue' in v) return Number(v.doubleValue);
  if ('stringValue' in v) return v.stringValue;
  if ('arrayValue' in v) return (v.arrayValue.values ?? []).map(fromFsValue);
  if ('mapValue' in v) {
    const out = {};
    for (const [k, val] of Object.entries(v.mapValue.fields ?? {})) {
      out[k] = fromFsValue(val);
    }
    return out;
  }
  return null;
}

/**
 * Adaptador Admin SDK directo contra Firestore Emulator REST (127.0.0.1:8085, demo-verbum).
 * Registra cada ruta sintética escrita para limpieza posterior sin tocar Alice ni cuentas QA.
 */
class FirestoreEmulatorAdminAdapter {
  constructor() {
    this.createdPaths = new Set();
  }

  doc(path) {
    const url = `${BASE_DOC_URL}/${path}`;
    return {
      path,
      get: async () => {
        const res = await fetch(url, {
          headers: { Authorization: 'Bearer owner' },
        });
        if (res.status === 404) {
          return { exists: false, data: () => undefined };
        }
        if (!res.ok) {
          throw new Error(`Emulator GET ${path} failed: ${res.status}`);
        }
        const json = await res.json();
        const obj = {};
        for (const [k, v] of Object.entries(json.fields ?? {})) {
          obj[k] = fromFsValue(v);
        }
        return { exists: true, data: () => obj };
      },
      set: async (data, opts = {}) => {
        let finalData = data;
        if (opts.merge) {
          const prev = await this.doc(path).get();
          if (prev.exists) {
            finalData = { ...prev.data(), ...data };
          }
        }
        const fields = {};
        for (const [k, v] of Object.entries(finalData)) {
          fields[k] = toFsValue(v);
        }
        const res = await fetch(url, {
          method: 'PATCH',
          headers: {
            Authorization: 'Bearer owner',
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ fields }),
        });
        if (!res.ok) {
          const txt = await res.text();
          throw new Error(`Emulator PATCH ${path} failed (${res.status}): ${txt}`);
        }
        this.createdPaths.add(path);
      },
    };
  }

  async runTransaction(fn) {
    const writes = [];
    const tx = {
      get: async (docRef) => docRef.get(),
      set: (docRef, data, opts = {}) => {
        writes.push({ docRef, data, opts });
      },
    };
    const result = await fn(tx);
    for (const w of writes) {
      await w.docRef.set(w.data, w.opts);
    }
    return result;
  }

  async cleanup() {
    for (const path of this.createdPaths) {
      try {
        await fetch(`${BASE_DOC_URL}/${path}`, {
          method: 'DELETE',
          headers: { Authorization: 'Bearer owner' },
        });
      } catch (_) {}
    }
    this.createdPaths.clear();
  }
}

test('E5.1 Distinción explícita entre Flow Sandbox y proveedor simulado (nunca simular producción)', () => {
  const sim = createFlowProvider({});
  assert.equal(sim.providerName, 'flow_simulated');
  assert.equal(sim.isSimulated, true);

  const realSandbox = createFlowProvider({
    FLOW_ENV: 'sandbox',
    FLOW_API_KEY: 'sandbox_key_demo',
    FLOW_SECRET_KEY: 'sandbox_secret_demo',
  });
  assert.ok(realSandbox instanceof FlowSandboxClient);
  assert.equal(realSandbox.providerName, 'flow_sandbox');
  assert.equal(realSandbox.isSimulated, false);

  assert.throws(
    () => createFlowProvider({ FLOW_ENV: 'sandbox', FLOW_REQUIRE_REAL_SANDBOX: 'true' }),
    /FLOW_REQUIRE_REAL_SANDBOX=true/,
  );
  assert.throws(
    () => createFlowProvider({ FLOW_ENV: 'production' }),
    /Nunca se permite simular un pago de producción/,
  );
});

test('E5.2 Integración real Firestore Emulator (demo-verbum): idempotencia concurrente, renovación, cancelación, vencimiento y auditoría admin', async () => {
  const db = new FirestoreEmulatorAdminAdapter();
  const flow = new SimulatedFlowProvider();
  const uid = `e5_synth_${Date.now()}`;
  let clock = new Date('2026-12-09T14:00:00.000Z');

  const collab = new CollaborationBackendService({
    db,
    flowProvider: flow,
    nowProvider: () => clock,
  });
  const admin = new AdminBackendService({
    db,
    nowProvider: () => clock,
  });

  try {
    // Sembrar dato privado del usuario sintético (no debe perderse al vencer)
    await db.doc(`users/${uid}/passages/p_synth_1`).set({
      referencia: 'Salmos 119:105',
      uid,
    });

    // 1. Idempotencia concurrente real: 2 llamadas simultáneas con misma idempotencyKey (mensual con consentimiento)
    const [r1, r2] = await Promise.all([
      collab.createContribution({
        uid,
        email: 'synth.e5@demo.verbum',
        frequency: 'monthly_recurring',
        amountClp: 5980,
        recurringConsent: true,
        idempotencyKey: 'concurrent_key_1',
        returnUrl: 'https://verbum-v1.vercel.app/',
        confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
      }),
      collab.createContribution({
        uid,
        email: 'synth.e5@demo.verbum',
        frequency: 'monthly_recurring',
        amountClp: 5980,
        recurringConsent: true,
        idempotencyKey: 'concurrent_key_1',
        returnUrl: 'https://verbum-v1.vercel.app/',
        confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
      }),
    ]);

    assert.equal(r1.commerceOrder, r2.commerceOrder);
    assert.equal(r1.isSimulated, true);
    assert.equal(r1.provider, 'flow_simulated');
    assert.ok(r1.idempotentReplay || r2.idempotentReplay);

    // 2. Confirmación verificada en Firestore Emulator real
    flow.setSimulatedPaymentStatus(r1.token, 2);
    const confirmed = await collab.confirmPaymentByToken({ token: r1.token });
    assert.equal(confirmed.status, 'paid');

    const entAfterConfirm = (await db.doc(`users/${uid}/entitlements/current`).get()).data();
    assert.equal(entAfterConfirm.tier, 'custodio');
    assert.equal(entAfterConfirm.status, 'active');

    // 3. Renovación recurrente exitosa
    const renewed = await collab.processRenewal({
      uid,
      renewalEventId: `ren_${Date.now()}`,
      paid: true,
    });
    assert.equal(renewed.status, 'active');

    // 4. Cancelación efectiva + vencimiento automático al llegar validUntil
    const cancelled = await collab.cancelContribution({ uid });
    assert.equal(cancelled.cancelAtPeriodEnd, true);

    clock = new Date(new Date(renewed.validUntil).getTime() + 1000);
    const expired = await collab.reconcileEntitlementExpiration({ uid });
    assert.equal(expired.changed, true);
    assert.equal(expired.status, 'expired');

    // Dato personal sigue intacto tras expiración
    assert.equal((await db.doc(`users/${uid}/passages/p_synth_1`).get()).exists, true);

    // 5. Seguridad administrativa: usuario normal y moderador NO pueden otorgar Custodio
    await assert.rejects(
      () =>
        admin.setCustodioEntitlementWithAudit({
          actor: { uid: 'mod_1', role: 'moderator' },
          targetUid: uid,
          action: 'grant',
          reason: 'Intento no autorizado',
          authorizationRef: 'REF-001',
        }),
      /Permisos insuficientes/,
    );

    // Admin sin motivo verificable es rechazado
    await assert.rejects(
      () =>
        admin.setCustodioEntitlementWithAudit({
          actor: { uid: 'admin_1', role: 'admin' },
          targetUid: uid,
          action: 'grant',
          reason: '',
          authorizationRef: '',
        }),
      /Motivo verificable obligatorio/,
    );

    // Admin con autorización verificable activa y registra auditoría atómica inmutable en Emulator real
    const granted = await admin.setCustodioEntitlementWithAudit({
      actor: { uid: 'admin_1', role: 'admin' },
      targetUid: uid,
      action: 'grant',
      amountClp: 8970,
      frequency: 'one_time',
      reason: 'Verificación de comprobante manual de prueba',
      authorizationRef: 'ACTA-E5-2026',
    });
    assert.equal(granted.status, 'active');
    const auditDoc = await db.doc(`admin_audit_logs/${granted.auditId}`).get();
    assert.equal(auditDoc.exists, true);
    assert.equal(auditDoc.data().action, 'grant_custodio');
    assert.equal(auditDoc.data().authorizationRef, 'ACTA-E5-2026');
  } finally {
    await db.cleanup();
  }
});
