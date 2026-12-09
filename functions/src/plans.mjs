/**
 * Catálogo autoritativo del servidor — Etapa 5.1 (Modelo «Un Café» y Relicario Ampliado).
 *
 * Principios inmutables:
 * - Solo dos modalidades activas: Camino Abierto (gratuito) y Custodio de la Palabra (opcional).
 * - Aporte mínimo: $2.990 CLP (1, 2, 3 cafés o importe personalizado >= $2.990 CLP).
 * - Todos los Custodios reciben idénticos beneficios (50 pasajes y 100 anotaciones combinadas).
 * - Aporte único (30 días, sin renovación) seleccionado por defecto.
 * - Aporte mensual: renovación solo con consentimiento explícito.
 * - Modalidad anual reservada y oculta; Comunidad Verbum desactivada.
 */

export const MIN_CONTRIBUTION_CLP = 2990;
export const MAX_CONTRIBUTION_CLP = 500000;
export const CONTRIBUTION_DURATION_DAYS = 30;
export const GRACE_PERIOD_DAYS = 5;

export const SUGGESTED_COFFEE_AMOUNTS_CLP = Object.freeze([2990, 5980, 8970]);

export const RELICARIO_QUOTAS = Object.freeze({
  camino_abierto: Object.freeze({ passages: 5, annotations: 10 }),
  custodio: Object.freeze({ passages: 50, annotations: 100 }),
});

export const CONTRIBUTION_FREQUENCIES = Object.freeze({
  one_time: Object.freeze({
    id: 'one_time',
    planId: 'custodio_one_time_clp',
    label: 'Aporte único (30 días, sin renovación)',
    intervalDays: CONTRIBUTION_DURATION_DAYS,
    autoRenew: false,
    requiresExplicitConsent: false,
    enabled: true,
  }),
  monthly_recurring: Object.freeze({
    id: 'monthly_recurring',
    planId: 'custodio_monthly_clp',
    label: 'Aporte mensual (renovación con consentimiento)',
    intervalDays: CONTRIBUTION_DURATION_DAYS,
    autoRenew: true,
    requiresExplicitConsent: true,
    enabled: true,
  }),
  annual_reserved: Object.freeze({
    id: 'annual_reserved',
    planId: 'custodio_annual_clp',
    label: 'Modalidad anual (reservada)',
    intervalDays: 365,
    autoRenew: true,
    requiresExplicitConsent: true,
    enabled: false,
  }),
});

/**
 * Valida una solicitud de colaboración «Un Café» en el servidor.
 * Rechaza importes < $2.990 CLP, no enteros, moneda distinta de CLP,
 * modalidad anual reservada o mensual sin consentimiento explícito.
 */
export function validateContributionRequest({
  frequency = 'one_time',
  amountClp = MIN_CONTRIBUTION_CLP,
  currency = 'CLP',
  recurringConsent = false,
}) {
  const freq = CONTRIBUTION_FREQUENCIES[frequency];
  if (!freq || !freq.enabled) {
    throw new Error(`Modalidad de colaboración no habilitada o inválida: ${frequency}`);
  }
  if (freq.requiresExplicitConsent && recurringConsent !== true) {
    throw new Error(
      'El aporte mensual requiere consentimiento explícito de renovación periódica.',
    );
  }
  if (String(currency).toUpperCase() !== 'CLP') {
    throw new Error('Moneda inválida: solo se acepta CLP');
  }
  const numericAmount = Number(amountClp);
  if (
    !Number.isInteger(numericAmount) ||
    numericAmount < MIN_CONTRIBUTION_CLP ||
    numericAmount > MAX_CONTRIBUTION_CLP
  ) {
    throw new Error(
      `Importe inválido: debe ser un entero entre ${MIN_CONTRIBUTION_CLP} y ${MAX_CONTRIBUTION_CLP} CLP`,
    );
  }

  return {
    frequency: freq.id,
    planId: freq.planId,
    label: freq.label,
    amountClp: numericAmount,
    currency: 'CLP',
    intervalDays: freq.intervalDays,
    autoRenew: freq.autoRenew,
    isCustomAmount: !SUGGESTED_COFFEE_AMOUNTS_CLP.includes(numericAmount),
    quotas: RELICARIO_QUOTAS.custodio,
  };
}

/**
 * Valida que el importe confirmado por Flow.cl coincida exactamente con la orden emitida.
 */
export function validateConfirmedOrderAmount({ expectedAmountClp, receivedAmountClp, currency = 'CLP' }) {
  if (String(currency).toUpperCase() !== 'CLP') {
    throw new Error('Moneda inválida en confirmación Flow.cl');
  }
  if (
    !Number.isInteger(Number(receivedAmountClp)) ||
    Number(receivedAmountClp) < MIN_CONTRIBUTION_CLP ||
    Number(receivedAmountClp) !== Number(expectedAmountClp)
  ) {
    throw new Error(
      `Importe inválido en confirmación: esperado ${expectedAmountClp} CLP, recibido ${receivedAmountClp} CLP`,
    );
  }
  return true;
}

export function addDays(date, days) {
  return new Date(date.getTime() + days * 24 * 60 * 60 * 1000);
}
