import { randomUUID } from 'node:crypto';
import {
  addDays,
  CONTRIBUTION_DURATION_DAYS,
  MIN_CONTRIBUTION_CLP,
  RELICARIO_QUOTAS,
} from './plans.mjs';

/**
 * Servicio backend de administración (Admin SDK) — Etapa 5.1.
 *
 * Seguridad estricta:
 * - Solo acepta roles `admin` y `moderator` provenientes de Firebase Auth Custom Claims verificados.
 * - Auditoría ATÓMICA: cada mutación administrativa y su registro en `admin_audit_logs`
 *   se escriben dentro de la misma transacción Firestore.
 * - Estadísticas agregadas de almacenamiento SIN revelar jamás contenido privado de usuarios.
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

  _buildAuditEntry({ actor, action, targetType, targetId, reason, authorizationRef, details = {} }) {
    const now = this.nowProvider();
    const id = `audit_${now.getTime()}_${randomUUID().slice(0, 8)}`;
    return {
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
  }

  /**
   * Activa o revoca Custodio de la Palabra de forma ATÓMICA junto con `admin_audit_logs`.
   * Todos los Custodios reciben idénticas cuotas (50 pasajes / 100 anotaciones).
   */
  async setCustodioEntitlementWithAudit({
    actor,
    targetUid,
    action, // 'grant' | 'revoke'
    amountClp = MIN_CONTRIBUTION_CLP,
    frequency = 'one_time',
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
      const validUntil = addDays(now, CONTRIBUTION_DURATION_DAYS);
      const audit = this._buildAuditEntry({
        actor,
        action: 'grant_custodio',
        targetType: 'user_entitlement',
        targetId: targetUid,
        reason: reason.trim(),
        authorizationRef: authorizationRef.trim(),
        details: {
          frequency,
          amountClp: Number(amountClp),
          validUntil: validUntil.toISOString(),
          quotas: RELICARIO_QUOTAS.custodio,
        },
      });
      const auditRef = this.db.doc(`admin_audit_logs/${audit.id}`);

      await this.db.runTransaction(async (tx) => {
        tx.set(entRef, {
          tier: 'custodio',
          status: 'active',
          source: 'admin_verified',
          planId: frequency === 'monthly_recurring' ? 'custodio_monthly_clp' : 'custodio_one_time_clp',
          frequency,
          autoRenew: false,
          amountClp: Number(amountClp),
          currency: 'CLP',
          passagesLimit: RELICARIO_QUOTAS.custodio.passages,
          annotationsLimit: RELICARIO_QUOTAS.custodio.annotations,
          cancelAtPeriodEnd: true,
          validUntil: validUntil.toISOString(),
          graceUntil: null,
          authorizationRef: authorizationRef.trim(),
          updatedAt: now.toISOString(),
        });
        tx.set(auditRef, audit);
      });

      return { status: 'active', validUntil: validUntil.toISOString(), auditId: audit.id };
    }

    if (action === 'revoke') {
      const audit = this._buildAuditEntry({
        actor,
        action: 'revoke_custodio',
        targetType: 'user_entitlement',
        targetId: targetUid,
        reason: reason.trim(),
        authorizationRef: authorizationRef.trim(),
      });
      const auditRef = this.db.doc(`admin_audit_logs/${audit.id}`);

      await this.db.runTransaction(async (tx) => {
        tx.set(
          entRef,
          {
            tier: 'custodio',
            status: 'revoked',
            source: 'admin_revoked',
            autoRenew: false,
            cancelAtPeriodEnd: true,
            graceUntil: null,
            updatedAt: now.toISOString(),
          },
          { merge: true },
        );
        tx.set(auditRef, audit);
      });

      return { status: 'revoked', auditId: audit.id };
    }

    throw new Error(`Acción administrativa no soportada: ${action}`);
  }

  /**
   * Modera un reporte del foro (`admin` o `moderator`) con auditoría ATÓMICA.
   */
  async moderateForumReport({ actor, reportId, resolution, note = '' }) {
    this._assertRole(actor, ['admin', 'moderator']);
    if (!reportId) throw new Error('reportId es obligatorio');
    if (!['resolved', 'dismissed', 'action_taken'].includes(resolution)) {
      throw new Error(`Resolución inválida: ${resolution}`);
    }

    const now = this.nowProvider();
    const reportRef = this.db.doc(`forum_reports/${reportId}`);
    const audit = this._buildAuditEntry({
      actor,
      action: `moderate_report_${resolution}`,
      targetType: 'forum_report',
      targetId: reportId,
      reason: note.trim() || `Resolución: ${resolution}`,
      authorizationRef: `mod_${reportId}`,
    });
    const auditRef = this.db.doc(`admin_audit_logs/${audit.id}`);

    await this.db.runTransaction(async (tx) => {
      const snap = await tx.get(reportRef);
      if (!snap.exists) {
        throw new Error(`Reporte no encontrado: ${reportId}`);
      }
      tx.set(
        reportRef,
        {
          ...snap.data(),
          status: resolution,
          moderatedBy: actor.uid,
          moderationNote: note.trim(),
          moderatedAt: now.toISOString(),
        },
        { merge: true },
      );
      tx.set(auditRef, audit);
    });

    return { reportId, status: resolution, auditId: audit.id };
  }

  /**
   * Calcula estadísticas agregadas de almacenamiento sin exponer jamás
   * UID individuales ni textos de pasajes, notas o subrayados.
   */
  buildAggregatedStorageStats({ actor, countersList = [] }) {
    this._assertRole(actor, ['admin', 'moderator']);
    let totalPassages = 0;
    let totalAnnotations = 0;
    let totalArchived = 0;

    for (const c of countersList) {
      totalPassages += Number(c.passagesCount ?? 0);
      totalAnnotations += Number(c.annotationsCount ?? 0);
      totalArchived += Number(c.archivedCount ?? 0);
    }

    return {
      sampledAccounts: countersList.length,
      totalPassages,
      totalAnnotations,
      totalArchived,
    };
  }
}
