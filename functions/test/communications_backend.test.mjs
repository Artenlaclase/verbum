import test from 'node:test';
import assert from 'node:assert/strict';

import {
  CURRENT_LEGAL_VERSION,
  CommunicationsBackendService,
  SimulatedEmailProvider,
  resolveUnsubscribeSecret,
  signUnsubscribeToken,
  verifyUnsubscribeToken,
} from '../src/communicationsService.mjs';

class InMemoryFirestore {
  constructor() {
    this.store = new Map();
  }

  doc(path) {
    const db = this;
    return {
      path,
      async get() {
        const data = db.store.get(path);
        return {
          exists: data !== undefined,
          data: () => (data ? structuredClone(data) : undefined),
        };
      },
      async set(data, options = {}) {
        if (options.merge && db.store.has(path)) {
          db.store.set(path, { ...db.store.get(path), ...structuredClone(data) });
        } else {
          db.store.set(path, structuredClone(data));
        }
      },
    };
  }

  async runTransaction(fn) {
    const pendingWrites = [];
    const tx = {
      async get(ref) {
        return ref.get();
      },
      set(ref, data, options) {
        pendingWrites.push({ ref, data, options });
      },
    };
    const result = await fn(tx);
    for (const w of pendingWrites) {
      await w.ref.set(w.data, w.options);
    }
    return result;
  }
}

test('1. Registro de consentimiento exige Términos y Privacidad, mantiene boletín desmarcado por defecto y guarda auditoría con fecha del servidor', async () => {
  const db = new InMemoryFirestore();
  const service = new CommunicationsBackendService({
    db,
    nowProvider: () => new Date('2026-12-09T18:00:00.000Z'),
  });

  await assert.rejects(
    () =>
      service.recordUserConsent({
        uid: 'u_consent_1',
        email: 'lector@demo.verbum',
        acceptedTerms: false,
        readPrivacy: true,
      }),
    /Términos y condiciones/,
  );

  await assert.rejects(
    () =>
      service.recordUserConsent({
        uid: 'u_consent_1',
        email: 'lector@demo.verbum',
        acceptedTerms: true,
        readPrivacy: false,
      }),
    /Política de privacidad/,
  );

  const res = await service.recordUserConsent({
    uid: 'u_consent_1',
    email: 'lector@demo.verbum',
    acceptedTerms: true,
    readPrivacy: true,
  });

  assert.equal(res.documentsVersion, CURRENT_LEGAL_VERSION);
  assert.equal(res.newsletterOptIn, false);
  assert.equal(res.serverTimestamp, '2026-12-09T18:00:00.000Z');

  const consentSnap = await db.doc('users/u_consent_1/legal_consents/current').get();
  assert.equal(consentSnap.exists, true);
  assert.equal(consentSnap.data().documentsVersion, '2026.1');

  const subSnap = await db.doc('newsletter_subscribers/u_consent_1').get();
  assert.equal(subSnap.data().subscribed, false);
});

test('2. Enlace firmado de desuscripción funciona sin login, rechaza tokens alterados y se respeta de inmediato en envíos', async () => {
  const db = new InMemoryFirestore();
  const emailProvider = new SimulatedEmailProvider();
  const service = new CommunicationsBackendService({
    db,
    emailProvider,
    unsubSecret: 'test_secret_6_2',
  });

  await service.recordUserConsent({
    uid: 'u_sub_a',
    email: 'a@demo.verbum',
    acceptedTerms: true,
    readPrivacy: true,
    newsletterOptIn: true,
  });
  await service.recordUserConsent({
    uid: 'u_sub_b',
    email: 'b@demo.verbum',
    acceptedTerms: true,
    readPrivacy: true,
    newsletterOptIn: true,
  });

  const tokenB = signUnsubscribeToken('u_sub_b', 'test_secret_6_2');
  assert.equal(verifyUnsubscribeToken(tokenB, 'test_secret_6_2'), 'u_sub_b');
  assert.equal(verifyUnsubscribeToken(`${tokenB}tampered`, 'test_secret_6_2'), null);

  await assert.rejects(
    () => service.unsubscribeBySignedToken({ token: 'invalid.token' }),
    /inválido/,
  );

  // Baja inmediata sin iniciar sesión para u_sub_b
  const unsubRes = await service.unsubscribeBySignedToken({ token: tokenB });
  assert.equal(unsubRes.uid, 'u_sub_b');
  assert.equal(unsubRes.unsubscribed, true);

  const admin = { uid: 'admin_1', role: 'admin' };
  const draft = await service.createCampaignDraft({
    actor: admin,
    subject: 'Boletín de novedades Verbum',
    body: 'Compartimos avances de lectura bíblica y mejoras comunitarias.',
  });

  const delivery = await service.sendCommunityBulletin({
    actor: admin,
    campaignId: draft.id,
    candidateSubscriberUids: ['u_sub_a', 'u_sub_b'],
  });

  assert.equal(delivery.sentCount, 1);
  assert.equal(delivery.skippedUnsubscribed, 1);
  assert.equal(delivery.isSimulated, true);
  assert.equal(emailProvider.sentMessages.length, 1);
  assert.equal(emailProvider.sentMessages[0].to, 'a@demo.verbum');
  assert.equal(emailProvider.sentMessages[0].channel, 'community_bulletin');
  assert.match(emailProvider.sentMessages[0].unsubscribeUrl, /\?unsub=/);
});

test('3. Prohíbe segmentación por notas, subrayados o creencias religiosas y exige rol admin', async () => {
  const db = new InMemoryFirestore();
  const service = new CommunicationsBackendService({ db });

  await assert.rejects(
    () =>
      service.createCampaignDraft({
        actor: { uid: 'mod_1', role: 'moderator' },
        subject: 'Intento sin permisos',
        body: 'Contenido suficientemente largo.',
      }),
    /Solo un administrador autorizado/,
  );

  await assert.rejects(
    () =>
      service.createCampaignDraft({
        actor: { uid: 'admin_1', role: 'admin' },
        subject: 'Segmentación prohibida',
        body: 'Contenido suficientemente largo.',
        segmentation: { religion: 'catolica', notesKeyword: 'oracion' },
      }),
    /estrictamente prohibida/,
  );
});

test('4. Separa estrictamente comunicaciones esenciales de seguridad/colaboración del boletín voluntario', async () => {
  const db = new InMemoryFirestore();
  const emailProvider = new SimulatedEmailProvider();
  const service = new CommunicationsBackendService({ db, emailProvider });

  const sec = await service.sendEssentialCommunication({
    uid: 'u_no_bulletin',
    email: 'usuario@demo.verbum',
    category: 'security',
    subject: 'Alerta de seguridad de cuenta',
    body: 'Se solicitó un restablecimiento de contraseña.',
  });
  assert.equal(sec.channel, 'essential_security');
  assert.equal(sec.isSimulated, true);
  assert.equal(sec.unsubscribeUrl, null);

  const collab = await service.sendEssentialCommunication({
    uid: 'u_no_bulletin',
    email: 'usuario@demo.verbum',
    category: 'collaboration',
    subject: 'Aviso de vencimiento de Custodio',
    body: 'Tu periodo de colaboración finaliza en 5 días.',
  });
  assert.equal(collab.channel, 'essential_collaboration');

  await assert.rejects(
    () =>
      service.sendEssentialCommunication({
        uid: 'u_no_bulletin',
        email: 'usuario@demo.verbum',
        category: 'marketing',
        subject: 'Promoción',
        body: 'No permitida',
      }),
    /Categoría esencial inválida/,
  );
});

test('5. Solicitud de eliminación de cuenta registra ticket pendiente y revoca boletín inmediatamente', async () => {
  const db = new InMemoryFirestore();
  const service = new CommunicationsBackendService({ db });

  await service.recordUserConsent({
    uid: 'u_del_1',
    email: 'baja@demo.verbum',
    acceptedTerms: true,
    readPrivacy: true,
    newsletterOptIn: true,
  });

  const req = await service.requestAccountDeletion({
    uid: 'u_del_1',
    email: 'baja@demo.verbum',
    reason: 'Decisión personal',
  });
  assert.equal(req.status, 'requested');

  const subSnap = await db.doc('newsletter_subscribers/u_del_1').get();
  assert.equal(subSnap.data().subscribed, false);
});

test('6. Seguridad de tokens (fail-closed en producción y expiración), correo verificado obligatorio para boletín y eliminación completa auditable', async () => {
  // 6a. Fail-closed si se intenta usar secreto de desarrollo en producción
  assert.throws(
    () => resolveUnsubscribeSecret({ NODE_ENV: 'production' }),
    /UNSUB_TOKEN_SECRET obligatorio/,
  );
  assert.equal(
    resolveUnsubscribeSecret({
      NODE_ENV: 'production',
      UNSUB_TOKEN_SECRET: 'prod_secret_super_strong_32chars',
    }),
    'prod_secret_super_strong_32chars',
  );

  // 6b. Token HMAC expirado es rechazado
  const t0 = Date.parse('2026-12-09T10:00:00.000Z');
  const shortToken = signUnsubscribeToken('u_exp', 'sec_exp', {
    nowMs: t0,
    ttlSeconds: 60,
  });
  assert.equal(verifyUnsubscribeToken(shortToken, 'sec_exp', { nowMs: t0 + 30_000 }), 'u_exp');
  assert.equal(verifyUnsubscribeToken(shortToken, 'sec_exp', { nowMs: t0 + 120_000 }), null);

  // 6c. Correo no verificado no puede suscribirse al boletín
  const db = new InMemoryFirestore();
  const service = new CommunicationsBackendService({ db });
  await assert.rejects(
    () =>
      service.recordUserConsent({
        uid: 'u_unverified',
        email: 'sinconfirmar@demo.verbum',
        emailVerified: false,
        acceptedTerms: true,
        readPrivacy: true,
        newsletterOptIn: true,
      }),
    /verificar tu correo electrónico/,
  );

  // 6d. Procedimiento completo de eliminación de cuenta (requiere admin + authorizationRef)
  await service.recordUserConsent({
    uid: 'u_purge',
    email: 'purge@demo.verbum',
    emailVerified: true,
    acceptedTerms: true,
    readPrivacy: true,
    newsletterOptIn: true,
  });
  await service.requestAccountDeletion({
    uid: 'u_purge',
    email: 'purge@demo.verbum',
    reason: 'Ejercicio Ley 21.719',
  });

  const done = await service.completeAccountDeletion({
    actor: { uid: 'admin_1', role: 'admin' },
    uid: 'u_purge',
    authorizationRef: 'TICKET-ARCO-2026-01',
  });
  assert.equal(done.status, 'completed');

  const reqSnap = await db.doc('account_deletion_requests/u_purge').get();
  assert.equal(reqSnap.data().status, 'completed');
  assert.equal(reqSnap.data().email, '[ELIMINADO]');

  const subSnap = await db.doc('newsletter_subscribers/u_purge').get();
  assert.equal(subSnap.data().subscribed, false);
  assert.equal(subSnap.data().email, '');
});
