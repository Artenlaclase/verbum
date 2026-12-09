import { createHmac, randomUUID, timingSafeEqual } from 'node:crypto';

export const CURRENT_LEGAL_VERSION = '2026.1';
const DEFAULT_UNSUB_SECRET = 'verbum_sandbox_unsub_secret_dev_only';
const DEFAULT_UNSUB_TTL_SECONDS = 365 * 24 * 60 * 60; // 365 días

/**
 * Resuelve el secreto HMAC de baja bajo política fail-closed en producción.
 */
export function resolveUnsubscribeSecret(env = process.env, explicitSecret = null) {
  const candidate = (explicitSecret ?? env.UNSUB_TOKEN_SECRET ?? '').trim();
  const isProd =
    (env.NODE_ENV === 'production' || Boolean(env.K_SERVICE)) &&
    !env.FIRESTORE_EMULATOR_HOST &&
    !env.FUNCTIONS_EMULATOR;

  if (isProd) {
    if (!candidate || candidate === DEFAULT_UNSUB_SECRET || candidate.length < 16) {
      throw new Error(
        'UNSUB_TOKEN_SECRET obligatorio (>= 16 caracteres) en producción; no se permite secreto de desarrollo.',
      );
    }
    return candidate;
  }
  return candidate || DEFAULT_UNSUB_SECRET;
}

/**
 * Proveedor de correo SIMULADO exclusivo para entorno de pruebas (Etapa 6.2).
 * Nunca envía correos reales a terceros ni usa credenciales de producción.
 */
export class SimulatedEmailProvider {
  constructor() {
    this.providerName = 'email_simulated';
    this.isSimulated = true;
    this.sentMessages = [];
  }

  async sendEmail({ to, subject, body, channel, unsubscribeUrl = null }) {
    const record = {
      id: `sim_mail_${randomUUID().slice(0, 10)}`,
      to,
      subject,
      body,
      channel, // 'community_bulletin' | 'essential_security' | 'essential_collaboration'
      unsubscribeUrl,
      isSimulated: true,
      sentAt: new Date().toISOString(),
    };
    this.sentMessages.push(record);
    return record;
  }
}

/**
 * Genera un token firmado HMAC-SHA256 con propósito y expiración para baja sin login.
 */
export function signUnsubscribeToken(
  uid,
  secret = DEFAULT_UNSUB_SECRET,
  { nowMs = Date.now(), ttlSeconds = DEFAULT_UNSUB_TTL_SECONDS } = {},
) {
  if (!uid || typeof uid !== 'string') {
    throw new Error('uid requerido para generar token de baja');
  }
  const payload = JSON.stringify({
    uid,
    purpose: 'newsletter_unsub',
    exp: Math.floor(nowMs / 1000) + ttlSeconds,
  });
  const encodedPayload = Buffer.from(payload, 'utf8').toString('base64url');
  const sig = createHmac('sha256', secret).update(encodedPayload).digest('hex');
  return `${encodedPayload}.${sig}`;
}

/**
 * Verifica un token firmado de baja usando comparación en tiempo constante,
 * validando propósito y expiración. Devuelve `uid` si es válido o `null` si fue alterado/expirado.
 */
export function verifyUnsubscribeToken(
  token,
  secret = DEFAULT_UNSUB_SECRET,
  { nowMs = Date.now() } = {},
) {
  if (!token || typeof token !== 'string' || !token.includes('.')) return null;
  const parts = token.split('.');
  if (parts.length !== 2) return null;
  const [encodedPayload, receivedSig] = parts;
  if (!encodedPayload || !receivedSig) return null;

  const expectedSig = createHmac('sha256', secret).update(encodedPayload).digest('hex');
  const a = Buffer.from(expectedSig, 'utf8');
  const b = Buffer.from(receivedSig.trim().toLowerCase(), 'utf8');
  if (a.length !== b.length || !timingSafeEqual(a, b)) return null;

  try {
    const raw = Buffer.from(encodedPayload, 'base64url').toString('utf8');
    const parsed = JSON.parse(raw);
    if (
      !parsed ||
      typeof parsed.uid !== 'string' ||
      !parsed.uid ||
      parsed.purpose !== 'newsletter_unsub' ||
      typeof parsed.exp !== 'number'
    ) {
      return null;
    }
    if (Math.floor(nowMs / 1000) > parsed.exp) {
      return null;
    }
    return parsed.uid;
  } catch (_) {
    return null;
  }
}

/**
 * Servicio backend (Admin SDK) de consentimientos legales, privacidad (Ley 19.628 / 21.719)
 * y comunicaciones de la comunidad (Etapa 6.2).
 *
 * Garantías:
 * - Registra UID, fecha del servidor, versión de documentos y aceptación/revocación.
 * - Separa estrictamente Boletín voluntario de comunicaciones esenciales de seguridad/colaboración.
 * - Baja inmediata por enlace firmado sin iniciar sesión.
 * - Prohibida cualquier segmentación basada en notas, subrayados o creencias religiosas.
 */
export class CommunicationsBackendService {
  constructor({
    db,
    emailProvider = new SimulatedEmailProvider(),
    unsubSecret = DEFAULT_UNSUB_SECRET,
    nowProvider = () => new Date(),
    liveEmailEnabled = false,
  }) {
    if (!db) throw new Error('db es requerido');
    if (emailProvider?.isSimulated !== true && liveEmailEnabled !== true) {
      throw new Error(
        'Envío de correos reales bloqueado desde backend (ENABLE_LIVE_EMAIL != true).',
      );
    }
    this.db = db;
    this.emailProvider = emailProvider;
    this.unsubSecret = unsubSecret;
    this.nowProvider = nowProvider;
    this.liveEmailEnabled = liveEmailEnabled === true;
  }

  _assertAdmin(actor) {
    if (!actor || !actor.uid || actor.role !== 'admin') {
      const err = new Error('Solo un administrador autorizado puede gestionar campañas.');
      err.statusCode = 403;
      throw err;
    }
  }

  /**
   * 1. Registra aceptación obligatoria de Términos + lectura de Privacidad
   *    y consentimiento independiente/voluntario del Boletín (false por defecto).
   */
  async recordUserConsent({
    uid,
    email,
    emailVerified = true,
    acceptedTerms,
    readPrivacy,
    newsletterOptIn = false,
    documentsVersion = CURRENT_LEGAL_VERSION,
  }) {
    if (!uid || typeof uid !== 'string') throw new Error('uid autenticado requerido');
    if (acceptedTerms !== true) {
      throw new Error('Debes aceptar los Términos y condiciones para continuar.');
    }
    if (readPrivacy !== true) {
      throw new Error('Debes confirmar la lectura de la Política de privacidad.');
    }
    if (newsletterOptIn === true && emailVerified !== true) {
      throw new Error('Debes verificar tu correo electrónico antes de suscribirte al boletín.');
    }

    const now = this.nowProvider().toISOString();
    const consentDoc = {
      uid,
      acceptedTerms: true,
      readPrivacy: true,
      documentsVersion,
      serverTimestamp: now,
      updatedAt: now,
    };
    const commPrefDoc = {
      uid,
      newsletterOptIn: newsletterOptIn === true,
      essentialNotifications: true,
      updatedAt: now,
    };
    const subscriberDoc = {
      uid,
      email: (email ?? '').trim().toLowerCase(),
      emailVerified: emailVerified === true,
      subscribed: newsletterOptIn === true,
      updatedAt: now,
      ...(newsletterOptIn === true ? { subscribedAt: now } : {}),
    };
    const auditId = `consent_${this.nowProvider().getTime()}_${randomUUID().slice(0, 8)}`;

    await this.db.runTransaction(async (tx) => {
      tx.set(this.db.doc(`users/${uid}/legal_consents/current`), consentDoc);
      tx.set(this.db.doc(`users/${uid}/communication_preferences/current`), commPrefDoc);
      tx.set(this.db.doc(`newsletter_subscribers/${uid}`), subscriberDoc, { merge: true });
      tx.set(this.db.doc(`consent_audit_logs/${auditId}`), {
        id: auditId,
        uid,
        action: 'record_consent',
        acceptedTerms: true,
        readPrivacy: true,
        newsletterOptIn: newsletterOptIn === true,
        documentsVersion,
        serverTimestamp: now,
      });
    });

    return { uid, documentsVersion, newsletterOptIn: newsletterOptIn === true, serverTimestamp: now };
  }

  /**
   * 1b. Verifica desde backend si un usuario (incluso registrado directamente en Firebase Auth)
   *     posee consentimiento legal vigente registrado en el servidor.
   */
  async getLegalConsentStatus({ uid }) {
    if (!uid || typeof uid !== 'string') throw new Error('uid autenticado requerido');
    const snap = await this.db.doc(`users/${uid}/legal_consents/current`).get();
    if (!snap.exists) {
      return {
        uid,
        hasValidConsent: false,
        requiresLegalConsent: true,
        documentsVersion: null,
        requiredVersion: CURRENT_LEGAL_VERSION,
      };
    }
    const data = snap.data() ?? {};
    const valid =
      data.acceptedTerms === true &&
      data.readPrivacy === true &&
      data.documentsVersion === CURRENT_LEGAL_VERSION;
    return {
      uid,
      hasValidConsent: valid,
      requiresLegalConsent: !valid,
      documentsVersion: data.documentsVersion ?? null,
      requiredVersion: CURRENT_LEGAL_VERSION,
      serverTimestamp: data.serverTimestamp ?? null,
    };
  }

  async assertLegalConsentRecorded({ uid }) {
    const status = await this.getLegalConsentStatus({ uid });
    if (!status.hasValidConsent) {
      const err = new Error(
        'Consentimiento legal vigente no registrado en backend (Términos y Política de privacidad obligatorios).',
      );
      err.statusCode = 403;
      throw err;
    }
    return status;
  }

  /**
   * 2. Activa o revoca el Boletín voluntario para un usuario autenticado.
   */
  async updateNewsletterPreference({ uid, email, emailVerified = true, subscribed }) {
    if (!uid) throw new Error('uid requerido');
    const optIn = subscribed === true;
    if (optIn) {
      await this.assertLegalConsentRecorded({ uid });
      if (emailVerified !== true) {
        throw new Error('Debes verificar tu correo electrónico antes de suscribirte al boletín.');
      }
    }
    const now = this.nowProvider().toISOString();
    const auditId = `comm_${this.nowProvider().getTime()}_${randomUUID().slice(0, 8)}`;

    await this.db.runTransaction(async (tx) => {
      tx.set(
        this.db.doc(`users/${uid}/communication_preferences/current`),
        { uid, newsletterOptIn: optIn, essentialNotifications: true, updatedAt: now },
        { merge: true },
      );
      tx.set(
        this.db.doc(`newsletter_subscribers/${uid}`),
        {
          uid,
          ...(email ? { email: email.trim().toLowerCase() } : {}),
          subscribed: optIn,
          updatedAt: now,
          ...(optIn ? { subscribedAt: now } : { unsubscribedAt: now }),
        },
        { merge: true },
      );
      tx.set(this.db.doc(`consent_audit_logs/${auditId}`), {
        id: auditId,
        uid,
        action: optIn ? 'newsletter_opt_in' : 'newsletter_revoke',
        newsletterOptIn: optIn,
        serverTimestamp: now,
      });
    });

    return { uid, subscribed: optIn, serverTimestamp: now };
  }

  /**
   * 3. Desuscripción inmediata mediante enlace firmado SIN iniciar sesión.
   */
  async unsubscribeBySignedToken({ token }) {
    const uid = verifyUnsubscribeToken(token, this.unsubSecret, {
      nowMs: this.nowProvider().getTime(),
    });
    if (!uid) {
      const err = new Error('Enlace de desuscripción inválido o expirado.');
      err.statusCode = 400;
      throw err;
    }

    const now = this.nowProvider().toISOString();
    const auditId = `unsub_${this.nowProvider().getTime()}_${randomUUID().slice(0, 8)}`;

    await this.db.runTransaction(async (tx) => {
      tx.set(
        this.db.doc(`users/${uid}/communication_preferences/current`),
        { uid, newsletterOptIn: false, essentialNotifications: true, updatedAt: now },
        { merge: true },
      );
      tx.set(
        this.db.doc(`newsletter_subscribers/${uid}`),
        { uid, subscribed: false, unsubscribedAt: now, updatedAt: now },
        { merge: true },
      );
      tx.set(this.db.doc(`consent_audit_logs/${auditId}`), {
        id: auditId,
        uid,
        action: 'newsletter_unsubscribe_by_link',
        newsletterOptIn: false,
        serverTimestamp: now,
      });
    });

    return { uid, unsubscribed: true, serverTimestamp: now };
  }

  /**
   * 4. Crea borrador de Boletín de la comunidad (solo administrador).
   * Rechaza cualquier intento de segmentación por notas, subrayados o creencias religiosas.
   */
  async createCampaignDraft({ actor, subject, body, segmentation = null }) {
    this._assertAdmin(actor);
    if (segmentation !== null && segmentation !== undefined) {
      throw new Error(
        'Segmentación por datos sensibles, notas, subrayados o creencias religiosas está estrictamente prohibida.',
      );
    }
    if (!subject || subject.trim().length < 3) {
      throw new Error('Asunto obligatorio (mínimo 3 caracteres)');
    }
    if (!body || body.trim().length < 10) {
      throw new Error('Contenido obligatorio (mínimo 10 caracteres)');
    }

    const now = this.nowProvider().toISOString();
    const id = `camp_${this.nowProvider().getTime()}_${randomUUID().slice(0, 8)}`;
    const draft = {
      id,
      subject: subject.trim(),
      body: body.trim(),
      status: 'draft',
      channel: 'community_bulletin',
      provider: this.emailProvider.providerName,
      isSimulated: this.emailProvider.isSimulated === true,
      createdBy: actor.uid,
      createdAt: now,
      updatedAt: now,
    };
    await this.db.doc(`community_campaigns/${id}`).set(draft);
    return draft;
  }

  /**
   * 5. Envía un Boletín de la comunidad usando proveedor simulado.
   * Respeta INMEDIATAMENTE todas las bajas verificando el estado actual de cada suscriptor.
   */
  async sendCommunityBulletin({ actor, campaignId, candidateSubscriberUids = [] }) {
    this._assertAdmin(actor);
    const campRef = this.db.doc(`community_campaigns/${campaignId}`);
    const campSnap = await campRef.get();
    if (!campSnap.exists) throw new Error(`Campaña no encontrada: ${campaignId}`);
    const campaign = campSnap.data();

    const now = this.nowProvider().toISOString();
    let sentCount = 0;
    let skippedUnsubscribed = 0;

    for (const uid of candidateSubscriberUids) {
      const subSnap = await this.db.doc(`newsletter_subscribers/${uid}`).get();
      if (!subSnap.exists) {
        skippedUnsubscribed++;
        continue;
      }
      const sub = subSnap.data();
      if (sub.subscribed !== true || !sub.email || sub.emailVerified === false) {
        skippedUnsubscribed++;
        continue;
      }
      const token = signUnsubscribeToken(uid, this.unsubSecret, {
        nowMs: this.nowProvider().getTime(),
      });
      const unsubscribeUrl = `https://verbum-v1.vercel.app/?unsub=${encodeURIComponent(token)}`;
      await this.emailProvider.sendEmail({
        to: sub.email,
        subject: campaign.subject,
        body: `${campaign.body}\n\n---\nPara dejar de recibir este boletín sin iniciar sesión: ${unsubscribeUrl}`,
        channel: 'community_bulletin',
        unsubscribeUrl,
      });
      sentCount++;
    }

    const auditId = `audit_camp_${this.nowProvider().getTime()}_${randomUUID().slice(0, 6)}`;
    await this.db.runTransaction(async (tx) => {
      tx.set(
        campRef,
        {
          ...campaign,
          status: 'sent_simulated',
          sentCount,
          skippedUnsubscribed,
          sentAt: now,
          updatedAt: now,
        },
        { merge: true },
      );
      tx.set(this.db.doc(`admin_audit_logs/${auditId}`), {
        id: auditId,
        actorUid: actor.uid,
        actorRole: actor.role,
        action: 'send_community_bulletin_simulated',
        targetType: 'community_campaign',
        targetId: campaignId,
        reason: `Envío simulado: ${sentCount} enviados, ${skippedUnsubscribed} bajas respetadas`,
        authorizationRef: campaignId,
        createdAt: now,
      });
    });

    return { campaignId, sentCount, skippedUnsubscribed, isSimulated: true };
  }

  /**
   * 6. Canal estrictamente separado para comunicaciones esenciales (seguridad / colaboración).
   * Funciona de manera independiente a la baja del boletín voluntario.
   */
  async sendEssentialCommunication({ uid, email, category, subject, body }) {
    if (!['security', 'collaboration'].includes(category)) {
      throw new Error('Categoría esencial inválida: solo se permite security o collaboration.');
    }
    if (!uid || !email) throw new Error('uid y email requeridos');
    return this.emailProvider.sendEmail({
      to: email.trim().toLowerCase(),
      subject,
      body,
      channel: `essential_${category}`,
    });
  }

  /**
   * 7. Registra solicitud verificable de eliminación de cuenta (Ley 19.628 / 21.719).
   */
  async requestAccountDeletion({ uid, email, reason = '' }) {
    if (!uid) throw new Error('uid autenticado requerido');
    const now = this.nowProvider().toISOString();
    const auditId = `delreq_${this.nowProvider().getTime()}_${randomUUID().slice(0, 8)}`;
    await this.db.runTransaction(async (tx) => {
      tx.set(this.db.doc(`account_deletion_requests/${uid}`), {
        uid,
        email: (email ?? '').trim().toLowerCase(),
        reason: reason.trim(),
        status: 'requested',
        requestedAt: now,
      });
      tx.set(
        this.db.doc(`users/${uid}/communication_preferences/current`),
        { uid, newsletterOptIn: false, essentialNotifications: true, updatedAt: now },
        { merge: true },
      );
      tx.set(
        this.db.doc(`newsletter_subscribers/${uid}`),
        { uid, subscribed: false, unsubscribedAt: now, updatedAt: now },
        { merge: true },
      );
      tx.set(this.db.doc(`consent_audit_logs/${auditId}`), {
        id: auditId,
        uid,
        action: 'account_deletion_requested',
        newsletterOptIn: false,
        serverTimestamp: now,
      });
    });
    return { uid, status: 'requested', requestedAt: now };
  }

  /**
   * 8. Ejecuta y audita el cierre efectivo de una solicitud de eliminación de cuenta
   *    (solo administrador autorizado, cumplimiento Ley 19.628 / 21.719):
   *    - Revoca sesiones activas en Firebase Auth (`revokeRefreshTokens`).
   *    - Elimina datos personales privados (`notes`, `highlights`, `passages`, `history`, `bookmarks`, perfil).
   *    - Anonimiza suscripciones y ticket de solicitud.
   *    - Conserva exclusivamente registros de retención legal/contable (`consent_audit_logs`, `admin_audit_logs`, `transactions`).
   *    - Elimina el usuario en Firebase Auth (`deleteUser`).
   */
  async completeAccountDeletion({ actor, uid, authorizationRef = '', auth = null }) {
    this._assertAdmin(actor);
    if (!uid) throw new Error('uid objetivo requerido');
    if (!authorizationRef || authorizationRef.trim().length < 4) {
      throw new Error('authorizationRef verificable requerida para completar eliminación');
    }

    const reqRef = this.db.doc(`account_deletion_requests/${uid}`);
    const reqSnap = await reqRef.get();
    if (!reqSnap.exists) {
      throw new Error(`No existe solicitud de eliminación para uid ${uid}`);
    }

    const now = this.nowProvider().toISOString();
    const auditId = `deldone_${this.nowProvider().getTime()}_${randomUUID().slice(0, 8)}`;

    // 1. Revocar sesiones activas en Firebase Auth antes de purgar datos
    let authTokensRevoked = false;
    let authUserDeleted = false;
    if (auth && typeof auth.revokeRefreshTokens === 'function') {
      try {
        await auth.revokeRefreshTokens(uid);
        authTokensRevoked = true;
      } catch (e) {
        if (e?.code !== 'auth/user-not-found') throw e;
      }
    }

    // 2. Eliminar subcolecciones personales privadas (nunca tocar transactions ni audit logs)
    // Reintentable/idempotente ante fallos parciales.
    const purgedCollections = {};
    const personalSubcollections = [
      'notes',
      'highlights',
      'passages',
      'history',
      'bookmarks',
      'data',
      'preferences',
      'legal_consents',
      'entitlements',
    ];
    if (typeof this.db.collection === 'function') {
      for (const sub of personalSubcollections) {
        const snap = await this.db.collection(`users/${uid}/${sub}`).get();
        let count = 0;
        for (const docSnap of snap.docs) {
          await docSnap.ref.delete();
          count++;
        }
        purgedCollections[sub] = count;
      }
      const userDocRef = this.db.doc(`users/${uid}`);
      if (typeof userDocRef.delete === 'function') {
        await userDocRef.delete();
      }
    }

    // 3. Anonimizar ticket/comunicaciones y registrar constancia atómica
    await this.db.runTransaction(async (tx) => {
      tx.set(
        reqRef,
        {
          uid,
          email: '[ELIMINADO]',
          status: 'completed',
          completedAt: now,
          completedBy: actor.uid,
          authorizationRef: authorizationRef.trim(),
          authTokensRevoked,
          purgedCollections,
        },
        { merge: true },
      );
      tx.set(
        this.db.doc(`newsletter_subscribers/${uid}`),
        {
          uid,
          email: '',
          subscribed: false,
          purgedAt: now,
          updatedAt: now,
        },
        { merge: true },
      );
      tx.set(
        this.db.doc(`users/${uid}/communication_preferences/current`),
        {
          uid,
          newsletterOptIn: false,
          essentialNotifications: false,
          purgedAt: now,
          updatedAt: now,
        },
        { merge: true },
      );
      tx.set(this.db.doc(`consent_audit_logs/${auditId}`), {
        id: auditId,
        uid,
        action: 'account_deletion_completed',
        actorUid: actor.uid,
        authorizationRef: authorizationRef.trim(),
        serverTimestamp: now,
      });
      tx.set(this.db.doc(`admin_audit_logs/${auditId}`), {
        id: auditId,
        actorUid: actor.uid,
        actorRole: actor.role,
        action: 'complete_account_deletion',
        targetType: 'account_deletion_request',
        targetId: uid,
        reason: 'Cumplimiento Ley 19.628 / 21.719',
        authorizationRef: authorizationRef.trim(),
        createdAt: now,
      });
    });

    // 4. Eliminar definitivamente la cuenta en Firebase Auth
    if (auth && typeof auth.deleteUser === 'function') {
      try {
        await auth.deleteUser(uid);
        authUserDeleted = true;
      } catch (e) {
        if (e?.code !== 'auth/user-not-found') throw e;
      }
    }

    return {
      uid,
      status: 'completed',
      completedAt: now,
      auditId,
      authTokensRevoked,
      authUserDeleted,
      purgedCollections,
    };
  }
}
