/**
 * Catálogo autoritativo del servidor para colaboraciones de Verbum 2.0 (Etapa 4).
 *
 * Principios:
 * - Solo existen dos modalidades: Camino Abierto (gratuito) y Custodio de la Palabra (opcional).
 * - Los importes se validan siempre en backend; nunca se confía en montos enviados por el cliente.
 */

export const GRACE_PERIOD_DAYS = 5;

export const CUSTODIO_PLANS = Object.freeze({
  custodio_monthly_clp: Object.freeze({
    id: 'custodio_monthly_clp',
    tier: 'custodio',
    label: 'Custodio de la Palabra — Mensual',
    amountClp: 2990,
    currency: 'CLP',
    intervalDays: 30,
    gracePeriodDays: GRACE_PERIOD_DAYS,
    provisional: true,
  }),
  custodio_annual_clp: Object.freeze({
    id: 'custodio_annual_clp',
    tier: 'custodio',
    label: 'Custodio de la Palabra — Anual',
    amountClp: 29900,
    currency: 'CLP',
    intervalDays: 365,
    gracePeriodDays: GRACE_PERIOD_DAYS,
    provisional: true,
  }),
});

/**
 * Obtiene y valida un plan de Custodio de la Palabra.
 * Rechaza cualquier plan inexistente o monto/moneda alterados.
 */
export function validatePlanAndAmount({ planId, amountClp, currency = 'CLP' }) {
  const plan = CUSTODIO_PLANS[planId];
  if (!plan) {
    throw new Error(`Plan de colaboración inválido o no autorizado: ${planId}`);
  }
  if (String(currency).toUpperCase() !== plan.currency) {
    throw new Error(`Moneda inválida: se esperaba ${plan.currency}`);
  }
  if (amountClp !== undefined && Number(amountClp) !== plan.amountClp) {
    throw new Error(
      `Importe inválido para ${planId}: esperado ${plan.amountClp} ${plan.currency}, recibido ${amountClp}`,
    );
  }
  return plan;
}

export function addDays(date, days) {
  return new Date(date.getTime() + days * 24 * 60 * 60 * 1000);
}
