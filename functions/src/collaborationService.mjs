import { randomUUID } from 'node:crypto';
import {
  addDays,
  CONTRIBUTION_DURATION_DAYS,
  GRACE_PERIOD_DAYS,
  MIN_CONTRIBUTION_CLP,
  RELICARIO_QUOTAS,
  validateConfirmedOrderAmount,
  validateContributionRequest,
} from './plans.mjs';

/**
 * Servicio backend (Admin SDK) — Etapa 5.1 (Modelo «Un Café» y Relicario Ampliado).
 *
 * - Aporte único (30 días, sin renovación) por defecto; aporte mensual solo con consentimiento.
 * - Importes variables >= $2.990 CLP (1, 2, 3 cafés o personalizado) con beneficios idénticos.
 * - Cuotas de Relicario validadas en servidor: 5/10 (Camino Abierto) y 50/100 (Custodio).
 * - Idempotencia concurrente, confirmación verificada por Flow, 5 días de gracia (mensual)
 *   y conservación íntegra de datos personales al vencer.
 */
export function assertBackendPaymentsEnabled(env = process.env) {
  if (env.ENABLE_LIVE_PAYMENTS !== 'true') {
    const err = new Error(
      'Los aportes económicos están desactivados en backend (ENABLE_LIVE_PAYMENTS != true).',
    );
    err.statusCode = 503;
    throw err;
  }
}

export class CollaborationBackendService {
  constructor({ db, flowProvider, nowProvider = () => new Date() }) {
    if (!db) throw new Error('db es requerido');
    if (!flowProvider) throw new Error('flowProvider es requerido');
    this.db = db;
    this.flowProvider = flowProvider;
    this.nowProvider = nowProvider;
    this._inFlightIdempotency = new Map();
  }

  _entitlementRef(uid) {
    return this.db.doc(`users/${uid}/entitlements/current`);
  }

  _transactionRef(uid, txId) {
    return this.db.doc(`users/${uid}/transactions/${txId}`);
  }

  _orderRef(commerceOrder) {
    return this.db.doc(`payment_orders/${commerceOrder}`);
  }

  _idempotencyRef(uid, key) {
    return this.db.doc(`payment_idempotency/${uid}_${key}`);
  }

  _webhookEventRef(eventId) {
    return this.db.doc(`payment_webhook_events/${eventId}`);
  }

  /**
   * 1. Crea una orden de colaboración «Un Café» de forma idempotente y segura ante concurrencia.
   * Por defecto usa `frequency = 'one_time'` ($2.990 CLP, 30 días, sin renovación).
   */
  async createContribution({
    uid,
    email,
    frequency = 'one_time',
    amountClp = MIN_CONTRIBUTION_CLP,
    recurringConsent = false,
    idempotencyKey,
    returnUrl,
    confirmationUrl,
  }) {
    if (!uid || typeof uid !== 'string') {
      throw new Error('Usuario autenticado requerido (uid)');
    }
    if (!email || !email.includes('@')) {
      throw new Error('Correo válido requerido para generar orden en Flow.cl');
    }
    if (!idempotencyKey || typeof idempotencyKey !== 'string') {
      throw new Error('idempotencyKey es obligatorio para prevenir duplicados');
    }

    const validated = validateContributionRequest({
      frequency,
      amountClp,
      currency: 'CLP',
      recurringConsent,
    });
    const lockKey = `${uid}_${idempotencyKey}`;

    if (this._inFlightIdempotency.has(lockKey)) {
      const firstResult = await this._inFlightIdempotency.get(lockKey);
      return { ...firstResult, idempotentReplay: true };
    }

    const workPromise = (async () => {
      const idemRef = this._idempotencyRef(uid, idempotencyKey);
      const existingIdem = await idemRef.get();
      if (existingIdem.exists) {
        return { ...existingIdem.data(), idempotentReplay: true };
      }

      const now = this.nowProvider();
      const prefix = validated.frequency === 'monthly_recurring' ? 'M' : 'U';
      const commerceOrder = `VBM-${prefix}-${randomUUID().slice(0, 12).toUpperCase()}`;

      const flowRes = await this.flowProvider.createPayment({
        commerceOrder,
        subject: `Verbum — ${validated.label}`,
        amount: validated.amountClp,
        currency: validated.currency,
        email,
        urlConfirmation: confirmationUrl,
        urlReturn: returnUrl,
      });

      const orderDoc = {
        commerceOrder,
        uid,
        planId: validated.planId,
        frequency: validated.frequency,
        autoRenew: validated.autoRenew,
        amountClp: validated.amountClp,
        isCustomAmount: validated.isCustomAmount,
        currency: validated.currency,
        token: flowRes.token,
        flowOrder: flowRes.flowOrder,
        checkoutUrl: flowRes.checkoutUrl,
        provider: flowRes.provider,
        isSimulated: this.flowProvider.isSimulated === true,
        status: 'pending',
        createdAt: now.toISOString(),
      };

      return this.db.runTransaction(async (tx) => {
        const check = await tx.get(idemRef);
        if (check.exists) {
          return { ...check.data(), idempotentReplay: true };
        }

        const summary = {
          commerceOrder,
          token: flowRes.token,
          checkoutUrl: flowRes.checkoutUrl,
          planId: validated.planId,
          frequency: validated.frequency,
          autoRenew: validated.autoRenew,
          amountClp: validated.amountClp,
          isCustomAmount: validated.isCustomAmount,
          currency: validated.currency,
          provider: flowRes.provider,
          isSimulated: this.flowProvider.isSimulated === true,
        };
        tx.set(idemRef, summary);
        tx.set(this._orderRef(commerceOrder), orderDoc);
        tx.set(this._transactionRef(uid, commerceOrder), {
          id: commerceOrder,
          uid,
          planId: validated.planId,
          frequency: validated.frequency,
          amountClp: validated.amountClp,
          isCustomAmount: validated.isCustomAmount,
          currency: validated.currency,
          status: 'pending',
          provider: flowRes.provider,
          isSimulated: this.flowProvider.isSimulated === true,
          flowOrder: flowRes.flowOrder,
          createdAt: now.toISOString(),
          updatedAt: now.toISOString(),
        });
        return { ...summary, idempotentReplay: false };
      });
    })();

    this._inFlightIdempotency.set(lockKey, workPromise);
    try {
      return await workPromise;
    } finally {
      this._inFlightIdempotency.delete(lockKey);
    }
  }

  /**
   * 2. Confirma el pago consultando a Flow.cl, valida importe exacto y activa Custodio
   * con beneficios idénticos (50 pasajes / 100 anotaciones combinadas).
   */
  async confirmPaymentByToken({ token }) {
    if (!token || typeof token !== 'string') {
      throw new Error('Token de confirmación Flow.cl requerido');
    }

    const paymentStatus = await this.flowProvider.getPaymentStatus(token);
    const { commerceOrder, status, amount, currency, flowOrder, provider } =
      paymentStatus;

    const orderSnap = await this._orderRef(commerceOrder).get();
    if (!orderSnap.exists) {
      throw new Error(`Orden no registrada en Verbum: ${commerceOrder}`);
    }
    const order = orderSnap.data();

    validateConfirmedOrderAmount({
      expectedAmountClp: order.amountClp,
      receivedAmountClp: amount,
      currency,
    });

    const eventId = `flow_confirm_${commerceOrder}_${status}`;
    const eventRef = this._webhookEventRef(eventId);
    const now = this.nowProvider();

    return this.db.runTransaction(async (tx) => {
      const eventSnap = await tx.get(eventRef);
      if (eventSnap.exists) {
        return {
          alreadyProcessed: true,
          commerceOrder,
          uid: order.uid,
          status: eventSnap.data().resultingStatus,
        };
      }

      const entRef = this._entitlementRef(order.uid);
      const entSnap = await tx.get(entRef);
      const currentEnt = entSnap.exists ? entSnap.data() : null;
      const txDocRef = this._transactionRef(order.uid, commerceOrder);
      const orderRef = this._orderRef(commerceOrder);

      if (status === 2) {
        const baseDate =
          currentEnt?.validUntil && new Date(currentEnt.validUntil) > now
            ? new Date(currentEnt.validUntil)
            : now;
        const validUntil = addDays(baseDate, CONTRIBUTION_DURATION_DAYS);
        const isRecurring = order.frequency === 'monthly_recurring' && order.autoRenew === true;
        const subscriptionId = isRecurring
          ? currentEnt?.subscriptionId ?? `sub_${order.uid.slice(0, 8)}_${commerceOrder}`
          : null;

        tx.set(entRef, {
          tier: 'custodio',
          status: 'active',
          source: provider,
          planId: order.planId,
          frequency: order.frequency,
          autoRenew: isRecurring,
          subscriptionId,
          amountClp: order.amountClp,
          isCustomAmount: order.isCustomAmount === true,
          currency: 'CLP',
          passagesLimit: RELICARIO_QUOTAS.custodio.passages,
          annotationsLimit: RELICARIO_QUOTAS.custodio.annotations,
          cancelAtPeriodEnd: !isRecurring,
          validUntil: validUntil.toISOString(),
          graceUntil: null,
          updatedAt: now.toISOString(),
        });

        tx.set(
          txDocRef,
          {
            id: commerceOrder,
            uid: order.uid,
            planId: order.planId,
            frequency: order.frequency,
            amountClp: order.amountClp,
            isCustomAmount: order.isCustomAmount === true,
            currency: 'CLP',
            status: 'paid',
            provider,
            isSimulated: this.flowProvider.isSimulated === true,
            flowOrder,
            periodEnd: validUntil.toISOString(),
            createdAt: order.createdAt,
            updatedAt: now.toISOString(),
          },
          { merge: true },
        );
        tx.set(
          orderRef,
          { status: 'paid', confirmedAt: now.toISOString() },
          { merge: true },
        );
        tx.set(eventRef, {
          eventId,
          commerceOrder,
          uid: order.uid,
          resultingStatus: 'paid',
          processedAt: now.toISOString(),
        });

        return {
          alreadyProcessed: false,
          commerceOrder,
          uid: order.uid,
          status: 'paid',
          frequency: order.frequency,
          autoRenew: isRecurring,
          validUntil: validUntil.toISOString(),
          subscriptionId,
          quotas: RELICARIO_QUOTAS.custodio,
        };
      }

      const mappedStatus =
        status === 3 ? 'rejected' : status === 4 ? 'annulled' : 'pending';

      tx.set(
        txDocRef,
        {
          id: commerceOrder,
          uid: order.uid,
          planId: order.planId,
          frequency: order.frequency,
          amountClp: order.amountClp,
          currency: 'CLP',
          status: mappedStatus,
          provider,
          flowOrder,
          createdAt: order.createdAt,
          updatedAt: now.toISOString(),
        },
        { merge: true },
      );
      tx.set(
        orderRef,
        { status: mappedStatus, updatedAt: now.toISOString() },
        { merge: true },
      );
      tx.set(eventRef, {
        eventId,
        commerceOrder,
        uid: order.uid,
        resultingStatus: mappedStatus,
        processedAt: now.toISOString(),
      });

      return {
        alreadyProcessed: false,
        commerceOrder,
        uid: order.uid,
        status: mappedStatus,
      };
    });
  }

  /**
   * 3. Valida cuotas de almacenamiento en el servidor (5/10 Camino Abierto, 50/100 Custodio).
   * Impide que archivar registros permita eludir la cuota activa o crear excedentes ilimitados.
   */
  async validateStorageQuota({
    uid,
    entityType, // 'passage' | 'annotation'
    currentActiveCount,
    currentArchivedCount = 0,
    isRecovery = false,
  }) {
    const now = this.nowProvider();
    const snap = await this._entitlementRef(uid).get();
    const ent = snap.exists ? snap.data() : null;

    const isCustodioActive =
      ent &&
      ent.tier === 'custodio' &&
      ((ent.status === 'active' && (!ent.validUntil || new Date(ent.validUntil) > now)) ||
        (ent.status === 'grace_period' &&
          (!(ent.graceUntil ?? ent.validUntil) ||
            new Date(ent.graceUntil ?? ent.validUntil) > now)));

    const quotas = isCustodioActive ? RELICARIO_QUOTAS.custodio : RELICARIO_QUOTAS.camino_abierto;
    const limit = entityType === 'passage' ? quotas.passages : quotas.annotations;

    if (isRecovery) {
      // Recuperar un archivado solo exige cupo disponible en la cuota activa vigente
      const allowed = currentActiveCount < limit;
      return { allowed, limit, activeCount: currentActiveCount, tier: isCustodioActive ? 'custodio' : 'camino_abierto' };
    }

    // Crear un nuevo registro exige cupo activo Y no superar la cuota combinada al archivar
    const effectiveCount = currentActiveCount + currentArchivedCount;
    const allowed = currentActiveCount < limit && effectiveCount < limit;
    return {
      allowed,
      limit,
      activeCount: currentActiveCount,
      archivedCount: currentArchivedCount,
      tier: isCustodioActive ? 'custodio' : 'camino_abierto',
    };
  }

  /**
   * 4. Procesa renovación mensual (solo válida para aportes con `autoRenew === true`).
   */
  async processRenewal({ uid, renewalEventId, paid }) {
    if (!uid || !renewalEventId) {
      throw new Error('uid y renewalEventId son obligatorios');
    }
    const eventRef = this._webhookEventRef(`renewal_${renewalEventId}`);
    const now = this.nowProvider();

    return this.db.runTransaction(async (tx) => {
      const seen = await tx.get(eventRef);
      if (seen.exists) {
        return { alreadyProcessed: true, status: seen.data().resultingStatus };
      }

      const entRef = this._entitlementRef(uid);
      const entSnap = await tx.get(entRef);
      if (!entSnap.exists) {
        throw new Error(`No existe colaboración para renovación: ${uid}`);
      }
      const ent = entSnap.data();
      if (ent.autoRenew !== true || ent.frequency === 'one_time') {
        throw new Error('Un aporte único no puede renovarse automáticamente.');
      }

      const amountClp = ent.amountClp ?? MIN_CONTRIBUTION_CLP;

      if (paid) {
        const base =
          ent.validUntil && new Date(ent.validUntil) > now
            ? new Date(ent.validUntil)
            : now;
        const newValidUntil = addDays(base, CONTRIBUTION_DURATION_DAYS);
        const txId = `REN-${renewalEventId}`;

        tx.set(
          entRef,
          {
            ...ent,
            tier: 'custodio',
            status: 'active',
            cancelAtPeriodEnd: false,
            validUntil: newValidUntil.toISOString(),
            graceUntil: null,
            updatedAt: now.toISOString(),
          },
          { merge: true },
        );
        tx.set(this._transactionRef(uid, txId), {
          id: txId,
          uid,
          planId: ent.planId ?? 'custodio_monthly_clp',
          frequency: 'monthly_recurring',
          amountClp,
          currency: 'CLP',
          status: 'paid',
          provider: ent.source ?? this.flowProvider.providerName,
          isSimulated: this.flowProvider.isSimulated === true,
          periodEnd: newValidUntil.toISOString(),
          createdAt: now.toISOString(),
          updatedAt: now.toISOString(),
        });
        tx.set(eventRef, {
          resultingStatus: 'active',
          processedAt: now.toISOString(),
        });
        return {
          alreadyProcessed: false,
          status: 'active',
          validUntil: newValidUntil.toISOString(),
        };
      }

      const baseExpiry = ent.validUntil ? new Date(ent.validUntil) : now;
      const graceBase = baseExpiry > now ? baseExpiry : now;
      const graceUntil = addDays(graceBase, GRACE_PERIOD_DAYS);

      tx.set(
        entRef,
        {
          ...ent,
          tier: 'custodio',
          status: 'grace_period',
          graceUntil: graceUntil.toISOString(),
          updatedAt: now.toISOString(),
        },
        { merge: true },
      );
      tx.set(eventRef, {
        resultingStatus: 'grace_period',
        graceUntil: graceUntil.toISOString(),
        processedAt: now.toISOString(),
      });

      return {
        alreadyProcessed: false,
        status: 'grace_period',
        graceUntil: graceUntil.toISOString(),
      };
    });
  }

  /**
   * 5. Cancela la renovación mensual del usuario (sin borrar jamás sus datos personales).
   */
  async cancelContribution({ uid }) {
    if (!uid || typeof uid !== 'string') {
      throw new Error('Usuario autenticado requerido');
    }
    const now = this.nowProvider();
    const entRef = this._entitlementRef(uid);
    const entSnap = await entRef.get();
    if (!entSnap.exists) {
      throw new Error('No existe una colaboración activa para cancelar.');
    }
    const ent = entSnap.data();
    if (ent.tier !== 'custodio' || (ent.status !== 'active' && ent.status !== 'grace_period')) {
      throw new Error('La colaboración actual no está activa.');
    }

    if (ent.subscriptionId) {
      await this.flowProvider.cancelSubscription(ent.subscriptionId, true);
    }

    await entRef.set(
      {
        ...ent,
        autoRenew: false,
        cancelAtPeriodEnd: true,
        cancelledAt: now.toISOString(),
        updatedAt: now.toISOString(),
      },
      { merge: true },
    );

    return {
      uid,
      status: ent.status,
      cancelAtPeriodEnd: true,
      validUntil: ent.validUntil ?? null,
    };
  }

  /**
   * 6. Evalúa vencimientos (aporte único vence a los 30 días sin renovar;
   * aporte mensual entra en 5 días de gracia y luego vence). Nunca elimina datos personales.
   */
  async reconcileEntitlementExpiration({ uid }) {
    const now = this.nowProvider();
    const entRef = this._entitlementRef(uid);
    const snap = await entRef.get();
    if (!snap.exists) return { changed: false, status: 'camino_abierto' };

    const ent = snap.data();
    const validUntil = ent.validUntil ? new Date(ent.validUntil) : null;
    const graceUntil = ent.graceUntil ? new Date(ent.graceUntil) : null;

    if (ent.status === 'active' && validUntil && now >= validUntil) {
      const noRenewal = ent.cancelAtPeriodEnd === true || ent.autoRenew === false || ent.frequency === 'one_time';
      if (noRenewal) {
        await entRef.set(
          {
            ...ent,
            status: 'expired',
            graceUntil: null,
            updatedAt: now.toISOString(),
          },
          { merge: true },
        );
        return { changed: true, status: 'expired' };
      }

      const newGraceUntil = addDays(validUntil, GRACE_PERIOD_DAYS);
      if (now >= newGraceUntil) {
        await entRef.set(
          {
            ...ent,
            status: 'expired',
            graceUntil: newGraceUntil.toISOString(),
            updatedAt: now.toISOString(),
          },
          { merge: true },
        );
        return { changed: true, status: 'expired' };
      }

      await entRef.set(
        {
          ...ent,
          status: 'grace_period',
          graceUntil: newGraceUntil.toISOString(),
          updatedAt: now.toISOString(),
        },
        { merge: true },
      );
      return {
        changed: true,
        status: 'grace_period',
        graceUntil: newGraceUntil.toISOString(),
      };
    }

    if (ent.status === 'grace_period') {
      const deadline = graceUntil ?? (validUntil ? addDays(validUntil, GRACE_PERIOD_DAYS) : null);
      if (deadline && now >= deadline) {
        await entRef.set(
          {
            ...ent,
            status: 'expired',
            updatedAt: now.toISOString(),
          },
          { merge: true },
        );
        return { changed: true, status: 'expired' };
      }
    }

    return { changed: false, status: ent.status };
  }
}
