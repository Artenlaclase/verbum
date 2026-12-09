import { randomUUID } from 'node:crypto';
import { addDays, validatePlanAndAmount } from './plans.mjs';

/**
 * Servicio backend de administración (Admin SDK) — Etapa 5.
 *
 * Seguridad estricta:
 * - Solo acepta roles `admin` y `moderator` provenientes de Firebase Auth Custom Claims verificados.
 * - Nunca expone ni consulta notas, subrayados ni pasajes privados del usuario.
 * - Impide activar Custodio sin rol `admin` + motivo + referencia de autorización verificable.
 * - Registra toda acción administrativa sensible en `admin_audit_logs/{id}` (inmutable para clientes).
 */
export class AdminBackendService {
  constructor({ db, nowProvider = () => new Date() }) {
    if (!db) throw new Error('db es requerido');
    this.db = db;
    this.nowProvider = nowProvider;
  }

  _assertRole(actor, allowedRoles) {
    if (!actor || !actor.uid || !allowedRoles.includes(actor.role)) {
      const err = new Error(
        `Permisos insuficientes: se requiere uno de [${allowedRoles.join(', ')}].`,
      );
      err.statusCode = 403;
      throw err;
    }
  }

  async _writeAuditLog({ actor, action, targetType, targetId, reason, authorizationRef, details = {} }) {
    const now = this.nowProvider();
    const id = `audit_${now.getTime()}_${randomUUID().slice(0, 8)}`;
    const entry = {
      id,
      actorUid: actor.uid,
      actorRole: actor.role,
      action,
      targetType,
      targetId,
      reason: reason ?? '',
      authorizationRef: authorizationRef ?? '',
      details,
      createdAt: now.toISOString(),
    };
    await this.db.doc(`admin_audit_logs/${id}`).set(entry);
    return entry;
  }

  /**
   * Activa o revoca Custodio de la Palabra exclusivamente con rol `admin`,
   * motivo explícito y referencia de autorización verificable (p. ej. recibo Flow o acta).
   */
  async setCustodioEntitlementWithAudit({
    actor,
    targetUid,
    action, // 'grant' | 'revoke'
    planId = 'custodio_monthly_clp',
    reason,
    authorizationRef,
  }) {
    this._assertRole(actor, ['admin']);

    if (!targetUid || typeof targetUid !== 'string') {
      throw new Error('targetUid es obligatorio');
    }
    if (!reason || reason.trim().length < 5) {
      throw new Error('Motivo verificable obligatorio (mínimo 5 caracteres)');
    }
    if (!authorizationRef || authorizationRef.trim().length < 4) {
      throw new Error('Referencia de autorización verificable obligatoria');
    }

    const now = this.nowProvider();
    const entRef = this.db.doc(`users/${targetUid}/entitlements/current`);

    if (action === 'grant') {
      const plan = validatePlanAndAmount({ planId });
      const validUntil = addDays(now, plan.intervalDays);

      await entRef.set({
        tier: 'custodio',
        status: 'active',
        source: 'admin_verified',
        planId: plan.id,
        amountClp: plan.amountClp,
        currency: plan.currency,
        cancelAtPeriodEnd: false,
        validUntil: validUntil.toISOString(),
        graceUntil: null,
        authorizationRef: authorizationRef.trim(),
        updatedAt: now.toISOString(),
      });

      const audit = await this._writeAuditLog({
        actor,
        action: 'grant_custodio',
        targetType: 'user_entitlement',
        targetId: targetUid,
        reason: reason.trim(),
        authorizationRef: authorizationRef.trim(),
        details: { planId: plan.id, validUntil: validUntil.toISOString() },
      });

      return { status: 'active', validUntil: validUntil.toISOString(), auditId: audit.id };
    }

    if (action === 'revoke') {
      await entRef.set(
        {
          tier: 'custodio',
          status: 'revoked',
          source: 'admin_revoked',
          cancelAtPeriodEnd: true,
          graceUntil: null,
          updatedAt: now.toISOString(),
        },
        { merge: true },
      );

      const audit = await this._writeAuditLog({
        actor,
        action: 'revoke_custodio',
        targetType: 'user_entitlement',
        targetId: targetUid,
        reason: reason.trim(),
        authorizationRef: authorizationRef.trim(),
      });

      return { status: 'revoked', auditId: audit.id };
    }

    throw new Error(`Acción administrativa no soportada: ${action}`);
  }

  /**
   * Modera un reporte del foro (`admin` o `moderator`) y registra auditoría inmutable.
   */
  async moderateForumReport({ actor, reportId, resolution, note = '' }) {
    this._assertRole(actor, ['admin', 'moderator']);
    if (!reportId) throw new Error('reportId es obligatorio');
    if (!['resolved', 'dismissed', 'action_taken'].includes(resolution)) {
      throw new Error(`Resolución inválida: ${resolution}`);
    }

    const now = this.nowProvider();
    const reportRef = this.db.doc(`forum_reports/${reportId}`);
    const snap = await reportRef.get();
    if (!snap.exists) {
      throw new Error(`Reporte no encontrado: ${reportId}`);
    }

    await reportRef.set(
      {
        ...snap.data(),
        status: resolution,
        moderatedBy: actor.uid,
        moderationNote: note.trim(),
        moderatedAt: now.toISOString(),
      },
      { merge: true },
    );

    const audit = await this._writeAuditLog({
      actor,
      action: `moderate_report_${resolution}`,
      targetType: 'forum_report',
      targetId: reportId,
      reason: note.trim() || `Resolución: ${resolution}`,
      authorizationRef: `mod_${reportId}`,
    });

    return { reportId, status: resolution, auditId: audit.id };
  }
}
