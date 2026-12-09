/**
 * Puntos de entrada Firebase Cloud Functions v2 (Admin SDK) — Etapa 4.
 *
 * IMPORTANTE:
 * - No desplegar a producción sin autorización explícita.
 * - `FLOW_API_KEY` y `FLOW_SECRET_KEY` se inyectan solo por Secret Manager / entorno servidor.
 * - El cliente Flutter jamás recibe secretos ni escribe `users/{uid}/entitlements/current`.
 */

import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { onRequest } from 'firebase-functions/v2/https';
import { AdminBackendService } from './src/adminService.mjs';
import { CollaborationBackendService } from './src/collaborationService.mjs';
import {
  CommunicationsBackendService,
  SimulatedEmailProvider,
  resolveUnsubscribeSecret,
} from './src/communicationsService.mjs';
import { createFlowProvider, verifyFlowSignature } from './src/flowClient.mjs';

initializeApp();

const db = getFirestore();
const isLivePaymentsEnabled = process.env.ENABLE_LIVE_PAYMENTS === 'true';
const isLiveEmailEnabled = process.env.ENABLE_LIVE_EMAIL === 'true';
const flowProvider = createFlowProvider(process.env);
const service = new CollaborationBackendService({ db, flowProvider });
const adminService = new AdminBackendService({ db });
const communicationsService = new CommunicationsBackendService({
  db,
  emailProvider: new SimulatedEmailProvider(),
  unsubSecret: resolveUnsubscribeSecret(process.env),
  liveEmailEnabled: isLiveEmailEnabled,
});

function assertPaymentsEnabledOrThrow() {
  if (!isLivePaymentsEnabled) {
    const err = new Error(
      'Los aportes económicos están desactivados en backend para la versión gratuita de lanzamiento.',
    );
    err.statusCode = 503;
    throw err;
  }
}

async function requireAuthenticatedUser(req) {
  const authHeader = req.headers.authorization ?? '';
  if (!authHeader.startsWith('Bearer ')) {
    const err = new Error('Token Bearer de Firebase Auth requerido');
    err.statusCode = 401;
    throw err;
  }
  const idToken = authHeader.slice('Bearer '.length).trim();
  const decoded = await getAuth().verifyIdToken(idToken);
  return {
    uid: decoded.uid,
    email: decoded.email ?? '',
    emailVerified: decoded.email_verified === true,
    role: typeof decoded.role === 'string' ? decoded.role : 'user',
  };
}

export const createCollaborationCheckout = onRequest({ cors: true }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    assertPaymentsEnabledOrThrow();
    const user = await requireAuthenticatedUser(req);
    await communicationsService.assertLegalConsentRecorded({ uid: user.uid });
    const {
      frequency = 'one_time',
      amountClp = 2990,
      recurringConsent = false,
      idempotencyKey,
      returnUrl,
      confirmationUrl,
    } = req.body ?? {};
    const result = await service.createContribution({
      uid: user.uid,
      email: user.email,
      frequency,
      amountClp,
      recurringConsent,
      idempotencyKey,
      returnUrl: returnUrl ?? 'https://verbum-v1.vercel.app/',
      confirmationUrl: confirmationUrl ?? 'https://verbum-v1.vercel.app/api/flow/webhook',
    });
    res.status(200).json(result);
  } catch (e) {
    res.status(e.statusCode ?? 400).json({ error: e.message });
  }
});

export const flowPaymentWebhook = onRequest({ cors: false }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    assertPaymentsEnabledOrThrow();
    const body = req.body ?? {};
    const token = String(body.token ?? '').trim();
    const secretKey = (process.env.FLOW_SECRET_KEY ?? '').trim();

    // Si hay firma `s` y secreto configurado, validar HMAC-SHA256 antes de consultar
    if (secretKey && body.s) {
      const valid = verifyFlowSignature(body, String(body.s), secretKey);
      if (!valid) {
        res.status(401).json({ error: 'Firma Flow.cl inválida' });
        return;
      }
    }

    const result = await service.confirmPaymentByToken({ token });
    res.status(200).json(result);
  } catch (e) {
    res.status(400).json({ error: e.message });
  }
});

export const cancelMyCollaboration = onRequest({ cors: true }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    const user = await requireAuthenticatedUser(req);
    const result = await service.cancelContribution({ uid: user.uid });
    res.status(200).json(result);
  } catch (e) {
    res.status(e.statusCode ?? 400).json({ error: e.message });
  }
});

export const adminSetCustodioEntitlement = onRequest({ cors: true }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    const actor = await requireAuthenticatedUser(req);
    const { targetUid, action, amountClp, frequency, reason, authorizationRef } = req.body ?? {};
    const result = await adminService.setCustodioEntitlementWithAudit({
      actor,
      targetUid,
      action,
      amountClp,
      frequency,
      reason,
      authorizationRef,
    });
    res.status(200).json(result);
  } catch (e) {
    res.status(e.statusCode ?? 400).json({ error: e.message });
  }
});

export const adminModerateForumReport = onRequest({ cors: true }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    const actor = await requireAuthenticatedUser(req);
    const { reportId, resolution, note } = req.body ?? {};
    const result = await adminService.moderateForumReport({
      actor,
      reportId,
      resolution,
      note,
    });
    res.status(200).json(result);
  } catch (e) {
    res.status(e.statusCode ?? 400).json({ error: e.message });
  }
});

export const getMyLegalConsentStatus = onRequest({ cors: true }, async (req, res) => {
  if (req.method !== 'GET') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    const user = await requireAuthenticatedUser(req);
    const result = await communicationsService.getLegalConsentStatus({ uid: user.uid });
    res.status(200).json(result);
  } catch (e) {
    res.status(e.statusCode ?? 400).json({ error: e.message });
  }
});

export const recordLegalConsent = onRequest({ cors: true }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    const user = await requireAuthenticatedUser(req);
    const { acceptedTerms, readPrivacy, newsletterOptIn, documentsVersion } = req.body ?? {};
    const result = await communicationsService.recordUserConsent({
      uid: user.uid,
      email: user.email,
      emailVerified: user.emailVerified,
      acceptedTerms,
      readPrivacy,
      newsletterOptIn,
      documentsVersion,
    });
    res.status(200).json(result);
  } catch (e) {
    res.status(e.statusCode ?? 400).json({ error: e.message });
  }
});

export const unsubscribeNewsletterByToken = onRequest({ cors: true }, async (req, res) => {
  if (req.method !== 'POST' && req.method !== 'GET') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    const token = String(req.body?.token ?? req.query?.token ?? '').trim();
    const result = await communicationsService.unsubscribeBySignedToken({ token });
    res.status(200).json(result);
  } catch (e) {
    res.status(e.statusCode ?? 400).json({ error: e.message });
  }
});

export const requestMyAccountDeletion = onRequest({ cors: true }, async (req, res) => {
  if (req.method !== 'POST') {
    res.status(405).json({ error: 'Método no permitido' });
    return;
  }
  try {
    const user = await requireAuthenticatedUser(req);
    const result = await communicationsService.requestAccountDeletion({
      uid: user.uid,
      email: user.email,
      reason: String(req.body?.reason ?? ''),
    });
    res.status(200).json(result);
  } catch (e) {
    res.status(e.statusCode ?? 400).json({ error: e.message });
  }
});
