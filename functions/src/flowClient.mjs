import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';

export const FLOW_SANDBOX_BASE_URL = 'https://sandbox.flow.cl/api';

/**
 * Firma parámetros según la especificación oficial de Flow.cl:
 * 1. Excluir parámetro `s`.
 * 2. Ordenar llaves alfabéticamente ascendente.
 * 3. Concatenar `llave + valor` sin separadores.
 * 4. Aplicar HMAC-SHA256 con `secretKey` en formato hexadecimal minúsculas.
 */
export function signFlowParams(params, secretKey) {
  if (!secretKey || typeof secretKey !== 'string') {
    throw new Error('FLOW_SECRET_KEY es requerido para firmar solicitudes Flow.cl');
  }
  const keys = Object.keys(params)
    .filter((k) => k !== 's' && params[k] !== undefined && params[k] !== null)
    .sort();
  let payload = '';
  for (const key of keys) {
    payload += `${key}${params[key]}`;
  }
  return createHmac('sha256', secretKey).update(payload).digest('hex');
}

/**
 * Verifica una firma `s` de Flow.cl usando comparación en tiempo constante.
 */
export function verifyFlowSignature(params, receivedSignature, secretKey) {
  if (!receivedSignature || typeof receivedSignature !== 'string' || !secretKey) {
    return false;
  }
  const expected = signFlowParams(params, secretKey);
  const a = Buffer.from(expected, 'utf8');
  const b = Buffer.from(receivedSignature.trim().toLowerCase(), 'utf8');
  if (a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

/**
 * Cliente HTTP oficial para Flow.cl Sandbox (https://developers.flow.cl/).
 * Nunca almacena datos de tarjetas ni expone `secretKey` al cliente Flutter.
 */
export class FlowSandboxClient {
  constructor({ apiKey, secretKey, baseUrl = FLOW_SANDBOX_BASE_URL, fetchImpl = fetch }) {
    if (!apiKey || !secretKey) {
      throw new Error('FlowSandboxClient requiere apiKey y secretKey');
    }
    this.apiKey = apiKey;
    this.secretKey = secretKey;
    this.baseUrl = baseUrl.replace(/\/$/, '');
    this.fetchImpl = fetchImpl;
    this.providerName = 'flow_sandbox';
    this.isSimulated = false;
  }

  async _postForm(path, params) {
    const bodyParams = { apiKey: this.apiKey, ...params };
    const s = signFlowParams(bodyParams, this.secretKey);
    const form = new URLSearchParams({ ...bodyParams, s });

    const response = await this.fetchImpl(`${this.baseUrl}${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: form.toString(),
    });

    const data = await response.json();
    if (!response.ok) {
      throw new Error(`Flow.cl Sandbox error (${response.status}): ${data?.message ?? 'desconocido'}`);
    }
    return data;
  }

  async _get(path, params) {
    const queryParams = { apiKey: this.apiKey, ...params };
    const s = signFlowParams(queryParams, this.secretKey);
    const qs = new URLSearchParams({ ...queryParams, s }).toString();

    const response = await this.fetchImpl(`${this.baseUrl}${path}?${qs}`, {
      method: 'GET',
    });

    const data = await response.json();
    if (!response.ok) {
      throw new Error(`Flow.cl Sandbox error (${response.status}): ${data?.message ?? 'desconocido'}`);
    }
    return data;
  }

  async createPayment({
    commerceOrder,
    subject,
    amount,
    currency = 'CLP',
    email,
    urlConfirmation,
    urlReturn,
  }) {
    const data = await this._postForm('/payment/create', {
      commerceOrder,
      subject,
      currency,
      amount: String(amount),
      email,
      urlConfirmation,
      urlReturn,
    });
    return {
      token: data.token,
      flowOrder: String(data.flowOrder ?? ''),
      checkoutUrl: `${data.url}?token=${encodeURIComponent(data.token)}`,
      provider: this.providerName,
    };
  }

  async getPaymentStatus(token) {
    const data = await this._get('/payment/getStatus', { token });
    return {
      token,
      flowOrder: String(data.flowOrder ?? ''),
      commerceOrder: String(data.commerceOrder ?? ''),
      status: Number(data.status), // 1: pendiente, 2: pagado, 3: rechazado, 4: anulado
      amount: Number(data.amount),
      currency: String(data.currency ?? 'CLP'),
      payer: String(data.payer ?? ''),
      provider: this.providerName,
    };
  }

  async cancelSubscription(subscriptionId, atPeriodEnd = true) {
    return this._postForm('/subscription/cancel', {
      subscriptionId,
      at_period_end: atPeriodEnd ? '1' : '0',
    });
  }
}

/**
 * Proveedor simulado para desarrollo y pruebas locales cuando no existen
 * credenciales de Flow.cl Sandbox (no bloquea el desarrollo ni ejecuta cobros reales).
 */
export class SimulatedFlowProvider {
  constructor() {
    this.providerName = 'flow_simulated';
    this.isSimulated = true;
    this._payments = new Map();
    this._cancelledSubscriptions = new Set();
  }

  async createPayment({ commerceOrder, amount, currency = 'CLP', email }) {
    const token = `sim_tok_${randomBytes(10).toString('hex')}`;
    const flowOrder = `sim_ord_${randomBytes(6).toString('hex')}`;
    const record = {
      token,
      flowOrder,
      commerceOrder,
      status: 1, // pendiente hasta confirmación explícita
      amount: Number(amount),
      currency,
      payer: email,
      provider: this.providerName,
    };
    this._payments.set(token, record);
    return {
      token,
      flowOrder,
      checkoutUrl: `https://sandbox.flow.cl/app/web/pay.php?token=${token}&simulated=1`,
      provider: this.providerName,
    };
  }

  /** Helper de pruebas/sandbox para simular el resultado de pago en Flow. */
  setSimulatedPaymentStatus(token, status, overrides = {}) {
    const existing = this._payments.get(token);
    if (!existing) {
      throw new Error(`Token simulado no encontrado: ${token}`);
    }
    this._payments.set(token, {
      ...existing,
      status: Number(status),
      ...overrides,
    });
  }

  async getPaymentStatus(token) {
    const record = this._payments.get(token);
    if (!record) {
      throw new Error(`Pago no encontrado en proveedor simulado: ${token}`);
    }
    return { ...record };
  }

  async cancelSubscription(subscriptionId, atPeriodEnd = true) {
    this._cancelledSubscriptions.add(subscriptionId);
    return {
      subscriptionId,
      status: 'cancelled',
      at_period_end: atPeriodEnd ? 1 : 0,
      provider: this.providerName,
    };
  }

  isSubscriptionCancelled(subscriptionId) {
    return this._cancelledSubscriptions.has(subscriptionId);
  }
}

/**
 * Selecciona Flow.cl Sandbox cuando existen credenciales válidas; si faltan,
 * usa automáticamente el proveedor simulado para no bloquear desarrollo ni pruebas.
 */
export function createFlowProvider(env = process.env) {
  const apiKey = (env.FLOW_API_KEY ?? '').trim();
  const secretKey = (env.FLOW_SECRET_KEY ?? '').trim();
  const flowEnv = (env.FLOW_ENV ?? 'sandbox').trim().toLowerCase();
  const requireRealSandbox =
    String(env.FLOW_REQUIRE_REAL_SANDBOX ?? '').trim().toLowerCase() === 'true';

  // Seguridad: jamás simular silenciosamente un pago de producción ni activar producción sin autorización
  if (flowEnv === 'production') {
    throw new Error(
      'Cobros reales en producción deshabilitados. Nunca se permite simular un pago de producción.',
    );
  }

  if (apiKey && secretKey) {
    return new FlowSandboxClient({
      apiKey,
      secretKey,
      baseUrl: FLOW_SANDBOX_BASE_URL,
    });
  }

  if (requireRealSandbox) {
    throw new Error(
      'FLOW_REQUIRE_REAL_SANDBOX=true pero faltan FLOW_API_KEY o FLOW_SECRET_KEY.',
    );
  }

  return new SimulatedFlowProvider();
}
