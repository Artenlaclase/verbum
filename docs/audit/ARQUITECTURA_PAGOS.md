# ARQUITECTURA DE PAGOS — VERBUM 2.0 (SOLO DISEÑO)

> **Estado:** Diseño arquitectónico desacoplado de Flutter. **No se activan pagos reales, SDKs de cobro ni credenciales de producción sin autorización expresa.**

---

## 1. Principios de Seguridad Obligatorios

1. **Cero confianza en el cliente:** Flutter jamás marca a un usuario como `custodio` ni confirma pagos.
2. **Sin almacenamiento de tarjetas:** Ningún dato de tarjeta (PAN, CVV, expiración) toca servidores de Verbum ni Firestore (cumplimiento PCI-DSS delegando al checkout hospedado de la pasarela).
3. **Backend como única fuente de verdad:** Solo Cloud Functions / API Backend (con Firebase Admin SDK) puede escribir en `users/{uid}/entitlements/current` y en `transactions/{txId}`.
4. **Idempotencia en webhooks:** Toda notificación repetida de la pasarela se deduplica por `providerEventId` / `providerPaymentId`.

---

## 2. Evaluación Comparativa de Pasarelas (Chile / LATAM)

| Criterio | Mercado Pago | Flow.cl | Webpay Plus / Oneclick (Transbank) |
| :--- | :--- | :--- | :--- |
| **Checkout externo hospedado** | Sí (Checkout Pro / Suscripciones) | Sí (muy ágil en Chile) | Sí (estándar bancario Chile) |
| **Pagos recurrentes (mensuales)** | Sí (Preapproval API nativa) | Sí (Planes y suscripciones) | Sí (Oneclick Mall / inscripción) |
| **Pagos únicos** | Sí | Sí | Sí |
| **Comisión referencial Chile** | ~3,19%–3,49% + IVA | ~2,89%–3,19% + IVA | ~1,49%–2,95% + IVA (según débito/crédito) |
| **Complejidad de integración** | Baja / media (Webhooks bien documentados) | Baja (API REST simple) | Media / alta (certificación Transbank) |
| **Soporte internacional (LATAM)** | Alto | Limitado a Chile/Perú/México | Solo Chile |

### Recomendación Arquitectónica: Patrón `PaymentGatewayAdapter`
Diseñar el backend con una interfaz agnóstica (`PaymentGatewayPort`) que permita iniciar con **Mercado Pago** (por cobertura LATAM + suscripciones nativas) o **Flow** (por simplicidad en Chile) y añadir **Webpay** posteriormente sin cambiar la app Flutter ni el esquema de Firestore.

---

## 3. Flujo de Operación End-to-End

```mermaid
sequenceDiagram
    participant App as Flutter (Verbum)
    participant API as Backend API / Cloud Functions
    participant GW as Pasarela (Mercado Pago / Flow / Webpay)
    participant DB as Cloud Firestore (Admin SDK)

    App->>API: POST /payments/create-checkout (ID Token + planId)
    API->>API: Verifica Firebase ID Token + obtiene monto desde config/sostenimiento
    API->>DB: Crea intent en payment_intents/{intentId} (status: pending)
    API->>GW: Crea preferencia / orden con external_reference = intentId
    GW-->>API: checkoutUrl + providerOrderId
    API-->>App: Retorna checkoutUrl (URL externa)
    App->>GW: Abre navegador externo para pago seguro
    GW->>API: POST /webhooks/{provider} (firma HMAC / x-signature)
    API->>API: Verifica firma criptográfica + consulta estado oficial a API de GW
    API->>DB: Transacción atómica: registra transactions/{txId} + actualiza users/{uid}/entitlements/current
    App->>DB: Stream en tiempo real detecta tier = 'custodio' y desbloquea funciones
```

---

## 4. Ciclo de Vida Completo Contemplado

1. **Creación desde backend:** El monto siempre se lee de `config/sostenimiento`, nunca del request del cliente.
2. **Checkout externo:** Apertura en navegador del sistema (`url_launcher` en fase de implementación) cumpliendo políticas de tiendas cuando aplique (nota: en iOS/Android App Store/Play Store revisar requisitos de IAP para beneficios digitales vs. donaciones web).
3. **Webhooks verificados:** Validación de firma HMAC + consulta *server-to-server* (`GET /v1/payments/{id}`) antes de otorgar permisos.
4. **Registro contable (`transactions/{txId}`):** `uid`, `provider`, `providerPaymentId`, `grossAmount`, `feeAmount`, `netAmount`, `currency`, `type` (`monthly | one_time`), `status`, `createdAt`.
5. **Renovaciones:** Webhook de cobro recurrente extiende `validUntil` en `entitlements/current`.
6. **Cancelaciones:** Marca `cancelAtPeriodEnd = true` conservando el acceso hasta `validUntil`.
7. **Reembolsos / Contracargos:** Webhook `refunded` / `charged_back` registra contraasiento y revoca `status = 'revoked'`.
8. **Período de gracia:** 3 días de gracia en fallos de cobro recurrente antes de degradar a `camino_abierto` (sin borrar jamás los datos guardados del usuario; solo restringe nuevas creaciones por sobre el límite gratuito).
