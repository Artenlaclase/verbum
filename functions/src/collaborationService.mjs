import { randomUUID } from 'node:crypto';
import { addDays, GRACE_PERIOD_DAYS, validatePlanAndAmount } from './plans.mjs';

/**
 * Servicio backend (Admin SDK) para gestionar el ciclo de vida completo de
 * colaboraciones recurrentes «Custodio de la Palabra»:
 * - Creación idempotente de orden de aporte (sin guardar tarjetas ni secretos).
 * - Confirmación verificada por webhook (activando `users/{uid}/entitlements/current`
 *   exclusivamente desde backend).
 * - Renovación, periodo de gracia de 5 días, cancelación y vencimiento.
 * - Conservación íntegra de datos personales del usuario al vencer.
 */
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
   * 1. Crea una orden de colaboración de forma idempotente y validando importe en servidor.
   */
  async createContribution({
    uid,
    email,
    planId,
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

    const plan = validatePlanAndAmount({ planId });
    const lockKey = `${uid}_${idempotencyKey}`;

    // Protección contra concurrencia simultánea con la misma idempotencyKey
    if (this._inFlightIdempotency.has(lockKey)) {
      const firstResult = await this._inFlightIdempotency.get(lockKey);
      return {
        ...firstResult,
        idempotentReplay: true,
      };
    }

    const workPromise = (async () => {
      const idemRef = this._idempotencyRef(uid, idempotencyKey);
      const existingIdem = await idemRef.get();
      if (existingIdem.exists) {
        const prev = existingIdem.data();
        return {
          ...prev,
          idempotentReplay: true,
        };
      }

      const now = this.nowProvider();
      const commerceOrder = `VBM-${plan.id === 'custodio_annual_clp' ? 'A' : 'M'}-${randomUUID().slice(0, 12).toUpperCase()}`;

      const flowRes = await this.flowProvider.createPayment({
        commerceOrder,
        subject: plan.label,
        amount: plan.amountClp,
        currency: plan.currency,
        email,
        urlConfirmation: confirmationUrl,
        urlReturn: returnUrl,
      });

      const orderDoc = {
        commerceOrder,
        uid,
        planId: plan.id,
        amountClp: plan.amountClp,
        currency: plan.currency,
        token: flowRes.token,
        flowOrder: flowRes.flowOrder,
        checkoutUrl: flowRes.checkoutUrl,
        provider: flowRes.provider,
        isSimulated: this.flowProvider.isSimulated === true,
        status: 'pending',
        createdAt: now.toISOString(),
      };

      const persisted = await this.db.runTransaction(async (tx) => {
        const check = await tx.get(idemRef);
        if (check.exists) {
          return { ...check.data(), idempotentReplay: true };
        }

        const summary = {
          commerceOrder,
          token: flowRes.token,
          checkoutUrl: flowRes.checkoutUrl,
          planId: plan.id,
          amountClp: plan.amountClp,
          currency: plan.currency,
          provider: flowRes.provider,
          isSimulated: this.flowProvider.isSimulated === true,
        };
        tx.set(idemRef, summary);
        tx.set(this._orderRef(commerceOrder), orderDoc);
        tx.set(this._transactionRef(uid, commerceOrder), {
          id: commerceOrder,
          uid,
          planId: plan.id,
          amountClp: plan.amountClp,
          currency: plan.currency,
          status: 'pending',
          provider: flowRes.provider,
          isSimulated: this.flowProvider.isSimulated === true,
          flowOrder: flowRes.flowOrder,
          createdAt: now.toISOString(),
          updatedAt: now.toISOString(),
        });
        return { ...summary, idempotentReplay: false };
      });

      return persisted;
    })();

    this._inFlightIdempotency.set(lockKey, workPromise);
    try {
      return await workPromise;
    } finally {
      this._inFlightIdempotency.delete(lockKey);
    }
  }

  /**
   * 2. Procesa confirmación de pago desde webhook de Flow.cl.
   * Consulta directamente a Flow (`getPaymentStatus`), valida importe/moneda
   * y activa `Custodio de la Palabra` exclusivamente desde backend con idempotencia.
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

    // Validación estricta del importe y moneda contra el catálogo del servidor
    const plan = validatePlanAndAmount({
      planId: order.planId,
      amountClp: amount,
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

      // Flow status: 2 = pagado, 3 = rechazado, 4 = anulado, 1 = pendiente
      if (status === 2) {
        const baseDate =
          currentEnt?.validUntil && new Date(currentEnt.validUntil) > now
            ? new Date(currentEnt.validUntil)
            : now;
        const validUntil = addDays(baseDate, plan.intervalDays);
        const subscriptionId =
          currentEnt?.subscriptionId ?? `sub_${order.uid.slice(0, 8)}_${commerceOrder}`;

        tx.set(entRef, {
          tier: 'custodio',
          status: 'active',
          source: provider,
          planId: plan.id,
          subscriptionId,
          amountClp: plan.amountClp,
          currency: plan.currency,
          cancelAtPeriodEnd: false,
          validUntil: validUntil.toISOString(),
          graceUntil: null,
          updatedAt: now.toISOString(),
        });

        tx.set(
          txDocRef,
          {
            id: commerceOrder,
            uid: order.uid,
            planId: plan.id,
            amountClp: plan.amountClp,
            currency: plan.currency,
            status: 'paid',
            provider,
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
          validUntil: validUntil.toISOString(),
          subscriptionId,
        };
      }

      const mappedStatus =
        status === 3 ? 'rejected' : status === 4 ? 'annulled' : 'pending';

      tx.set(
        txDocRef,
        {
          id: commerceOrder,
          uid: order.uid,
          planId: plan.id,
          amountClp: plan.amountClp,
          currency: plan.currency,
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
   * 3. Procesa intento de renovación recurrente (exitosa o fallida con periodo de gracia de 5 días).
   */
  async processRenewal({ uid, planId, renewalEventId, paid }) {
    if (!uid || !renewalEventId) {
      throw new Error('uid y renewalEventId son obligatorios');
    }
    const plan = validatePlanAndAmount({ planId });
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
        throw new Error(`No existe colaboración activa para renovación: ${uid}`);
      }
      const ent = entSnap.data();

      if (paid) {
        const base =
          ent.validUntil && new Date(ent.validUntil) > now
            ? new Date(ent.validUntil)
            : now;
        const newValidUntil = addDays(base, plan.intervalDays);
        const txId = `REN-${renewalEventId}`;

        tx.set(
          entRef,
          {
            ...ent,
            tier: 'custodio',
            status: 'active',
            planId: plan.id,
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
          planId: plan.id,
          amountClp: plan.amountClp,
          currency: plan.currency,
          status: 'paid',
          provider: ent.source ?? this.flowProvider.providerName,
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

      // Renovación fallida -> entra en periodo de gracia de exactamente 5 días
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
   * 4. Cancela la renovación de la colaboración del propio usuario autenticado.
   * Conserva el acceso hasta `validUntil` y jamás elimina datos personales.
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
   * 5. Evalúa vencimientos y expiración del periodo de gracia de 5 días.
   * Nunca toca ni elimina `passages`, `notes` ni `highlights` del usuario.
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
      if (ent.cancelAtPeriodEnd) {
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
