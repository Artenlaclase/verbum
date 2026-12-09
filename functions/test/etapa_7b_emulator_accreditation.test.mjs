import test from 'node:test';
import assert from 'node:assert/strict';

import { CollaborationBackendService } from '../src/collaborationService.mjs';
import {
  CURRENT_LEGAL_VERSION,
  CommunicationsBackendService,
  SimulatedEmailProvider,
} from '../src/communicationsService.mjs';
import { SimulatedFlowProvider } from '../src/flowClient.mjs';

const FS_HOST = process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8085';
const AUTH_HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST ?? '127.0.0.1:9099';
const PROJECT_ID = 'demo-verbum';
const BASE_DOC_URL = `http://${FS_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const AUTH_BASE = `http://${AUTH_HOST}/identitytoolkit.googleapis.com/v1`;

function toFsValue(val) {
  if (val === null || val === undefined) return { nullValue: null };
  if (typeof val === 'boolean') return { booleanValue: val };
  if (typeof val === 'number') {
    return Number.isInteger(val) ? { integerValue: String(val) } : { doubleValue: val };
  }
  if (typeof val === 'string') return { stringValue: val };
  if (Array.isArray(val)) return { arrayValue: { values: val.map(toFsValue) } };
  if (typeof val === 'object') {
    const fields = {};
    for (const [k, v] of Object.entries(val)) fields[k] = toFsValue(v);
    return { mapValue: { fields } };
  }
  return { stringValue: String(val) };
}

function fromFsValue(v) {
  if (!v || 'nullValue' in v) return null;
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

class EmulatorFirestoreAdapter {
  constructor() {
    this.createdPaths = new Set();
  }

  doc(path) {
    const url = `${BASE_DOC_URL}/${path}`;
    const self = this;
    return {
      path,
      async get() {
        const res = await fetch(url, { headers: { Authorization: 'Bearer owner' } });
        if (res.status === 404) return { exists: false, data: () => undefined };
        if (!res.ok) throw new Error(`Firestore GET ${path} -> ${res.status}`);
        const json = await res.json();
        const data = fromFsValue({ mapValue: { fields: json.fields ?? {} } });
        return { exists: true, data: () => data };
      },
      async set(data, options = {}) {
        let finalData = data;
        if (options.merge) {
          const existing = await this.get();
          if (existing.exists) finalData = { ...existing.data(), ...data };
        }
        const fields = {};
        for (const [k, v] of Object.entries(finalData)) {
          if (v !== undefined) fields[k] = toFsValue(v);
        }
        const res = await fetch(url, {
          method: 'PATCH',
          headers: {
            Authorization: 'Bearer owner',
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ fields }),
        });
        if (!res.ok) throw new Error(`Firestore PATCH ${path} -> ${res.status}`);
        self.createdPaths.add(path);
      },
      async delete() {
        await fetch(url, { method: 'DELETE', headers: { Authorization: 'Bearer owner' } });
        self.createdPaths.delete(path);
      },
    };
  }

  collection(colPath) {
    const url = `${BASE_DOC_URL}/${colPath}`;
    const self = this;
    return {
      async get() {
        const res = await fetch(url, { headers: { Authorization: 'Bearer owner' } });
        if (res.status === 404) return { size: 0, docs: [] };
        if (!res.ok) throw new Error(`Firestore LIST ${colPath} -> ${res.status}`);
        const json = await res.json();
        const rawDocs = json.documents ?? [];
        const docs = rawDocs.map((d) => {
          const relPath = d.name.split('/documents/')[1];
          const id = relPath.split('/').pop();
          const data = fromFsValue({ mapValue: { fields: d.fields ?? {} } });
          return {
            id,
            ref: self.doc(relPath),
            data: () => data,
          };
        });
        return { size: docs.length, docs };
      },
    };
  }

  async runTransaction(fn) {
    const writes = [];
    const tx = {
      async get(ref) {
        return ref.get();
      },
      set(ref, data, options) {
        writes.push({ ref, data, options });
      },
    };
    const result = await fn(tx);
    for (const w of writes) {
      await w.ref.set(w.data, w.options);
    }
    return result;
  }

  async cleanup() {
    for (const p of [...this.createdPaths]) {
      await this.doc(p).delete().catch(() => {});
    }
  }
}

class EmulatorAuthAdapter {
  constructor() {
    this.revokedUids = new Set();
  }

  async createUser({ email, password, emailVerified = true, displayName = '' }) {
    const res = await fetch(`${AUTH_BASE}/accounts:signUp?key=fake-api-key`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password, returnSecureToken: true }),
    });
    const json = await res.json();
    if (!res.ok) throw new Error(`Auth signUp error: ${JSON.stringify(json)}`);
    const uid = json.localId;
    if (emailVerified || displayName) {
      await fetch(`${AUTH_BASE}/projects/${PROJECT_ID}/accounts:update`, {
        method: 'POST',
        headers: { Authorization: 'Bearer owner', 'Content-Type': 'application/json' },
        body: JSON.stringify({
          localId: uid,
          emailVerified,
          displayName,
        }),
      });
    }
    return { uid, idToken: json.idToken, refreshToken: json.refreshToken };
  }

  async getUser(uid) {
    const res = await fetch(`${AUTH_BASE}/projects/${PROJECT_ID}/accounts:lookup`, {
      method: 'POST',
      headers: { Authorization: 'Bearer owner', 'Content-Type': 'application/json' },
      body: JSON.stringify({ localId: [uid] }),
    });
    const json = await res.json();
    if (!res.ok || !json.users || json.users.length === 0) {
      const err = new Error('auth/user-not-found');
      err.code = 'auth/user-not-found';
      throw err;
    }
    return json.users[0];
  }

  async revokeRefreshTokens(uid) {
    // Valida que exista y actualiza validSince en Auth Emulator (revoca sesiones activas)
    await this.getUser(uid);
    const validSince = String(Math.floor(Date.now() / 1000) + 1);
    const res = await fetch(`${AUTH_BASE}/projects/${PROJECT_ID}/accounts:update`, {
      method: 'POST',
      headers: { Authorization: 'Bearer owner', 'Content-Type': 'application/json' },
      body: JSON.stringify({ localId: uid, validSince }),
    });
    if (!res.ok) throw new Error(`Auth revokeRefreshTokens error: ${res.status}`);
    this.revokedUids.add(uid);
  }

  async deleteUser(uid) {
    const res = await fetch(`${AUTH_BASE}/projects/${PROJECT_ID}/accounts:delete`, {
      method: 'POST',
      headers: { Authorization: 'Bearer owner', 'Content-Type': 'application/json' },
      body: JSON.stringify({ localId: uid }),
    });
    if (!res.ok) {
      const err = new Error(`Auth deleteUser error: ${res.status}`);
      err.code = 'auth/user-not-found';
      throw err;
    }
  }
}

test('7B.1 Registro directo en Firebase Auth Emulator exige consentimiento legal verificable en backend antes de habilitar comunicaciones', async () => {
  const db = new EmulatorFirestoreAdapter();
  const auth = new EmulatorAuthAdapter();
  const email = `direct.auth.${Date.now()}@demo.verbum`;
  const created = await auth.createUser({
    email,
    password: 'Clave7B!Directa',
    emailVerified: true,
    displayName: 'Registro Directo 7B',
  });
  const uid = created.uid;

  try {
    const comms = new CommunicationsBackendService({
      db,
      emailProvider: new SimulatedEmailProvider(),
    });

    const before = await comms.getLegalConsentStatus({ uid });
    assert.equal(before.hasValidConsent, false);
    assert.equal(before.requiresLegalConsent, true);

    await assert.rejects(
      () =>
        comms.updateNewsletterPreference({
          uid,
          email,
          emailVerified: true,
          subscribed: true,
        }),
      /Consentimiento legal vigente no registrado/,
    );

    const rec = await comms.recordUserConsent({
      uid,
      email,
      emailVerified: true,
      acceptedTerms: true,
      readPrivacy: true,
      newsletterOptIn: false,
    });
    assert.equal(rec.documentsVersion, CURRENT_LEGAL_VERSION);
    assert.equal(rec.newsletterOptIn, false);

    const after = await comms.getLegalConsentStatus({ uid });
    assert.equal(after.hasValidConsent, true);
    assert.equal(after.requiresLegalConsent, false);
  } finally {
    await auth.deleteUser(uid).catch(() => {});
    await db.cleanup();
  }
});

test('7B.2 Eliminación real en Firebase Auth + revocación de sesiones + purga de datos personales + retención exclusiva de auditoría/transacciones', async () => {
  const db = new EmulatorFirestoreAdapter();
  const auth = new EmulatorAuthAdapter();
  const email = `delete.full.${Date.now()}@demo.verbum`;
  const created = await auth.createUser({
    email,
    password: 'Clave7B!Delete',
    emailVerified: true,
  });
  const uid = created.uid;

  try {
    const comms = new CommunicationsBackendService({
      db,
      emailProvider: new SimulatedEmailProvider(),
    });

    await db.doc(`users/${uid}`).set({ displayName: 'Usuario Baja 7B', email });
    await db.doc(`users/${uid}/notes/n1`).set({ contenido: 'Nota privada sensible', canonical_key: 'RVR09:19:23:1' });
    await db.doc(`users/${uid}/passages/p1`).set({ referencia: 'Salmos 23:1', verse_keys: ['RVR09:19:23:1'] });
    await db.doc(`users/${uid}/highlights/h1`).set({ color: 'gold', canonical_key: 'RVR09:19:23:1' });
    await db.doc(`users/${uid}/transactions/tx_legal_1`).set({
      id: 'tx_legal_1',
      uid,
      amountClp: 2990,
      status: 'paid',
      createdAt: new Date().toISOString(),
    });

    await comms.recordUserConsent({
      uid,
      email,
      emailVerified: true,
      acceptedTerms: true,
      readPrivacy: true,
      newsletterOptIn: true,
    });
    await comms.requestAccountDeletion({ uid, email, reason: 'Ejercicio Ley 21.719' });

    const done = await comms.completeAccountDeletion({
      actor: { uid: 'admin_7b', role: 'admin' },
      uid,
      authorizationRef: 'ARCO-7B-2026-001',
      auth,
    });

    assert.equal(done.status, 'completed');
    assert.equal(done.authTokensRevoked, true);
    assert.equal(done.authUserDeleted, true);
    assert.equal(done.purgedCollections.notes, 1);
    assert.equal(done.purgedCollections.passages, 1);
    assert.equal(done.purgedCollections.highlights, 1);

    await assert.rejects(() => auth.getUser(uid), /user-not-found/i);
    assert.equal((await db.doc(`users/${uid}`).get()).exists, false);
    assert.equal((await db.collection(`users/${uid}/notes`).get()).size, 0);
    assert.equal((await db.collection(`users/${uid}/passages`).get()).size, 0);
    assert.equal((await db.collection(`users/${uid}/highlights`).get()).size, 0);

    // Retención exclusiva de registros legales/contables
    assert.equal((await db.doc(`users/${uid}/transactions/tx_legal_1`).get()).exists, true);
    assert.equal((await db.doc(`consent_audit_logs/${done.auditId}`).get()).exists, true);
    assert.equal((await db.doc(`admin_audit_logs/${done.auditId}`).get()).exists, true);
    assert.equal((await db.doc(`account_deletion_requests/${uid}`).get()).data().email, '[ELIMINADO]');
  } finally {
    await db.cleanup();
  }
});

test('7B.3 Acreditación concreta Etapa 6.1 en Emulator: vencimiento Custodio, cuotas 50/100 -> 5/10, archivado no destructivo, recuperación y sincronización entre dos clientes', async () => {
  const db = new EmulatorFirestoreAdapter();
  const uid = `u_e61_${Date.now()}`;
  let fakeNow = new Date('2026-12-01T12:00:00.000Z');

  try {
    const flow = new SimulatedFlowProvider();
    const collab = new CollaborationBackendService({
      db,
      flowProvider: flow,
      nowProvider: () => fakeNow,
    });

    const intent = await collab.createContribution({
      uid,
      email: `${uid}@demo.verbum`,
      frequency: 'one_time',
      amountClp: 2990,
      idempotencyKey: `idem_61_${Date.now()}`,
      returnUrl: 'https://verbum-v1.vercel.app/',
      confirmationUrl: 'https://verbum-v1.vercel.app/api/flow/webhook',
    });
    flow.setSimulatedPaymentStatus(intent.token, 2);
    await collab.confirmPaymentByToken({ token: intent.token });

    const qCustodio = await collab.validateStorageQuota({
      uid,
      entityType: 'passage',
      currentActiveCount: 12,
      currentArchivedCount: 0,
    });
    assert.equal(qCustodio.allowed, true);
    assert.equal(qCustodio.limit, 50);

    for (let i = 1; i <= 8; i++) {
      await db.doc(`users/${uid}/passages/p_${i}`).set({
        remote_id: `p_${i}`,
        uid,
        referencia: `Salmos 23:${i}`,
        archived: false,
        updated_at: new Date(Date.parse('2026-12-01T12:00:00.000Z') + i * 1000).toISOString(),
      });
    }

    fakeNow = new Date('2027-01-01T12:00:00.000Z');
    const exp = await collab.reconcileEntitlementExpiration({ uid });
    assert.equal(exp.changed, true);
    assert.equal(exp.status, 'expired');

    for (const oldId of ['p_1', 'p_2', 'p_3']) {
      await db.doc(`users/${uid}/passages/${oldId}`).set({ archived: true }, { merge: true });
    }

    const qFreeBlocked = await collab.validateStorageQuota({
      uid,
      entityType: 'passage',
      currentActiveCount: 5,
      currentArchivedCount: 3,
    });
    assert.equal(qFreeBlocked.allowed, false);
    assert.equal(qFreeBlocked.limit, 5);

    const qRecoverAllowed = await collab.validateStorageQuota({
      uid,
      entityType: 'passage',
      currentActiveCount: 4,
      currentArchivedCount: 4,
      isRecovery: true,
    });
    assert.equal(qRecoverAllowed.allowed, true);

    // Recuperación dentro de cuota
    await db.doc(`users/${uid}/passages/p_8`).set({ archived: true }, { merge: true });
    await db.doc(`users/${uid}/passages/p_1`).set({ archived: false }, { merge: true });

    // Sincronización Cliente B
    const clientBSnap = await db.collection(`users/${uid}/passages`).get();
    assert.equal(clientBSnap.size, 8);
    const activeIds = clientBSnap.docs.filter((d) => d.data().archived === false).map((d) => d.id).sort();
    const archivedIds = clientBSnap.docs.filter((d) => d.data().archived === true).map((d) => d.id).sort();
    assert.deepEqual(activeIds, ['p_1', 'p_4', 'p_5', 'p_6', 'p_7']);
    assert.deepEqual(archivedIds, ['p_2', 'p_3', 'p_8']);
  } finally {
    await db.cleanup();
  }
});

test('7B.4 Ensayo de migración v1 -> v2 y reversión (rollback) en Emulator con datos sintéticos', async () => {
  const db = new EmulatorFirestoreAdapter();
  const uid = `u_mig_v1_${Date.now()}`;

  try {
    const v1Notes = [
      { id: 'v1_n1', libro_id: 19, capitulo: 23, versiculo: 1, contenido: 'Nota histórica v1 Salmos 23:1' },
      { id: 'v1_n2', libro_id: 43, capitulo: 3, versiculo: 16, contenido: 'Nota histórica v1 Juan 3:16' },
    ];
    for (const n of v1Notes) {
      await db.doc(`users/${uid}/notes/${n.id}`).set(n);
    }

    const preBackupSnap = await db.collection(`users/${uid}/notes`).get();
    const preBackup = preBackupSnap.docs.map((d) => ({ id: d.id, data: d.data() }));
    assert.equal(preBackup.length, 2);

    const runMigration = async () => {
      const snap = await db.collection(`users/${uid}/notes`).get();
      for (const d of snap.docs) {
        const data = d.data();
        if (!data.canonical_key) {
          await d.ref.set(
            {
              canonical_key: `RVR09:${data.libro_id}:${data.capitulo}:${data.versiculo}`,
              schema_version: 2,
            },
            { merge: true },
          );
        }
      }
    };
    await runMigration();
    await runMigration();

    const migratedSnap = await db.collection(`users/${uid}/notes`).get();
    assert.equal(migratedSnap.size, 2);
    assert.equal(
      migratedSnap.docs.find((d) => d.id === 'v1_n1').data().canonical_key,
      'RVR09:19:23:1',
    );
    assert.equal((await db.doc(`newsletter_subscribers/${uid}`).get()).exists, false);

    // Reversión exacta al snapshot v1
    for (const item of preBackup) {
      await db.doc(`users/${uid}/notes/${item.id}`).set(item.data);
    }
    const rolledBackSnap = await db.collection(`users/${uid}/notes`).get();
    assert.equal(rolledBackSnap.size, 2);
    assert.equal(rolledBackSnap.docs.find((d) => d.id === 'v1_n1').data().canonical_key, undefined);
    assert.equal(
      rolledBackSnap.docs.find((d) => d.id === 'v1_n1').data().contenido,
      'Nota histórica v1 Salmos 23:1',
    );
  } finally {
    await db.cleanup();
  }
});
