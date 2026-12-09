# MODELO_ECONOMICO.md — Verbum 2.0 (Etapa 3A)

> **Mensaje institucional:** *«La Palabra permanece. La comunidad la sostiene».*  
> **Estado actual:** Etapa 3A implementada en modo no invasivo y sin cobros reales activos (`kFlowPaymentsEnabled = false`, `kComunidadVerbumEnabled = false`).

---

## 1. Modalidades Activas y Visibles (Etapa 3A)

En la Etapa 3A existen **únicamente dos modalidades visibles y activas**:

### 1.1 Camino Abierto (Acceso gratuito permanente)
- **Costo:** $0 CLP, para siempre y sin publicidad.
- **Siempre gratuito (incluso sin registro para lectura):**
  - Biblia completa (66 libros RVR09), lectura por capítulo y modo corrido.
  - Guía bíblica para tu día (120 pasajes RVR09, 5 temas, «Al azar» y tarjetas bíblicas para compartir).
  - Búsqueda bíblica completa y lectura 100 % offline.
  - Comunidad (Foro fraterno), Calendario litúrgico complementario y contenido compartido con enlaces directos.
- **Cuotas actuales del Relicario personal (sin cambios):**
  - Hasta **5 pasajes guardados**.
  - Hasta **10 anotaciones** (notas y subrayados combinados).

### 1.2 Custodio de la Palabra (Colaboración económica opcional)
- **Propósito:** Colaboración voluntaria para sostener el desarrollo, mantenimiento, infraestructura y administración de Verbum. **Jamás** otorga un privilegio espiritual.
- **Capacidad de estudio:** Relicario personal sin las cuotas de 5 pasajes y 10 anotaciones.
- **Aportes propuestos (pendientes de aprobación y activación definitiva; sin cobros activos):**
  - **Mensual:** **$2.990 CLP / mes**.
  - **Anual:** **$29.900 CLP / año**.
- **Periodicidad, renovación y cancelación:**
  - Modalidad mensual o anual elegida libremente por la persona colaboradora cuando Flow.cl esté habilitado.
  - Cancelable en cualquier momento sin penalizaciones; mantiene la vigencia hasta el cierre del período en curso.
- **Conservación íntegra de datos al finalizar un aporte:**
  - Al finalizar o vencer un aporte, **nunca** se eliminan pasajes, notas ni subrayados existentes, ni se bloquea su lectura, edición o exportación.

---

## 2. Modalidad Futura Oculta y Desactivada

### Comunidad Verbum (Documentación futura — desactivada en Etapa 3A)
- Permanece **oculta y desactivada** en la interfaz (`CollaborationConfig.kComunidadVerbumEnabled = false`).
- Su documentación de diseño institucional (iglesias, congregaciones, colegios y organizaciones mediante `organizationId`) se conserva íntegra en `docs/audit/PROPUESTA_ETAPA_3_MODELO_ECONOMICO.md` para una etapa futura cuando se autorice.

---

## 3. Política de Colaboración No Invasiva

1. **Sin lenguaje comercial ni tácticas de conversión:** No hay banners promocionales, ventanas emergentes, contadores de urgencia, descuentos artificiales ni solicitudes insistentes.
2. **Lenguaje oficial:** «Colaborar con Verbum», «Mi colaboración» y «Custodio de la Palabra».
3. **Acceso discreto:** Exclusivamente desde **Perfil** y **Acerca de Verbum**, sin interrumpir la lectura bíblica.
4. **Respeto a los datos:** Cero publicidad, cero venta de datos, cero eliminación o secuestro de datos personales al terminar una colaboración.

---

## 4. Arquitectura de Permisos y Preparación para Flow.cl (Sin Cobros Activos)

- **Autoridad exclusiva del backend (`fail-closed`):**
  - Los permisos se leen exclusivamente desde `users/{uid}/entitlements/current` (`allow read: if isOwner(userId); allow write: if false;` en `firestore.rules`).
  - El cliente jamás puede activar `Custodio de la Palabra` mediante preferencias locales ni backups JSON.
- **Contrato Flow.cl preparado (`lib/features/collaboration/models/collaboration_config.dart`):**
  - `FlowCheckoutIntent`: intención tipada para que una futura Cloud Function autenticada solicite la sesión a Flow.cl.
  - `FlowWebhookEventContract`: contrato para que el webhook firmado de Flow.cl actualice atómicamente `users/{uid}/entitlements/current` y registre recibos inmutables en `users/{uid}/transactions/{txId}`.
  - `InactiveFlowGateway`: implementación activa en Etapa 3A que bloquea cualquier intento de cobro real mientras `kFlowPaymentsEnabled == false`.
