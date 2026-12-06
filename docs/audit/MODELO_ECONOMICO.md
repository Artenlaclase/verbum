# MODELO ECONÓMICO Y SOSTENIBILIDAD — VERBUM 2.0

> *"LA PALABRA PERMANECE. LA COMUNIDAD LA SOSTIENE."*

## 1. Principios Rectores

1. **La Palabra no se vende:** Ninguna función espiritual esencial (lectura bíblica íntegra, calendario litúrgico, lecturas del día, búsqueda, guía temática) estará jamás bloqueada por un muro de pago.
2. **Sostenimiento transparente y voluntario:** Quienes deseen y puedan colaborar sostienen los servidores, el desarrollo continuo y el acceso libre para toda la comunidad.
3. **Respeto y lenguaje devocional:** Sin anuncios invasivos, sin venta de datos personales, sin tácticas agresivas de conversión.

---

## 2. Los Tres Pilares del Modelo

### 2.1. CAMINO ABIERTO (Gratuito para siempre)
- Lectura completa de la Sagrada Escritura (66 libros RVR09 y futuras versiones de dominio público).
- Modo Corrido con marcador de lectura.
- Calendario Litúrgico Católico y lecturas del día.
- Búsqueda completa de citas y palabras clave.
- Guía Bíblica Temática diaria.
- Estudio personal básico con cuenta: hasta **5 pasajes guardados** y **10 anotaciones (notas/subrayados)** (valores parametrizables desde configuración).
- Participación en el Foro Fraterno (con cuenta verificada).

### 2.2. CUSTODIO DE LA PALABRA (Colaboración Voluntaria)
Orientado a lectores que desean sostener el proyecto y acceder a herramientas avanzadas de estudio y preservación:
- Pasajes guardados, notas y subrayados **ilimitados**.
- Sincronización multidispositivo prioritaria y copias de seguridad automáticas.
- Exportación e importación del **Relicario** (respaldo íntegro en JSON/PDF futuro).
- **Ajustes del Scriptorium:** personalización avanzada de tipografías, temas y lectura.

#### Aportes iniciales de referencia (configurables desde `VERBUM ADMIN` / `app_config/sostenimiento`)
| Modalidad | Aporte sugerido (CLP) | Periodicidad | Nota |
| :--- | :---: | :--- | :--- |
| **Semilla** | \$1.990 CLP | Mensual o único | Sostiene costos base de hosting y lectura. |
| **Lámpara** | \$3.990 CLP | Mensual o único | Sostiene almacenamiento y sincronización multidispositivo. |
| **Custodio** | \$6.990 CLP | Mensual o único | Impulsa nuevas traducciones, leccionario y desarrollo móvil. |

> *Nota:* Estos valores son exclusivamente de referencia inicial y se almacenarán en una colección de configuración administrativa (`config/sostenimiento`) para poder ajustarlos sin publicar nuevas versiones de la app. **No se activan cobros reales en esta etapa.**

### 2.3. COMUNIDAD VERBUM (Sostenimiento Institucional)
Diseñado para parroquias, colegios católicos/cristianos, comunidades religiosas, grupos de estudio bíblico y organizaciones colaboradoras:
- **Licenciamiento por comunidad:** cupos gestionados para miembros (ej. 25, 100 o 500 miembros) con estado de Custodio activado mediante código de invitación o dominio institucional.
- **Espacios comunitarios dedicados (fase posterior):** salas privadas de oración y estudio en el foro, calendario con celebraciones patronales propias y guías de lectura compartidas.
- **Transparencia:** emisión de comprobante/factura institucional y reporte anual de impacto.

---

## 3. Modelo de Datos de Sostenimiento (Solo Diseño — Sin Producción)

- `users/{uid}/entitlements/current` *(solo lectura para cliente; escritura exclusiva de backend)*:
  - `tier`: `'camino_abierto' | 'custodio' | 'comunidad'`
  - `status`: `'active' | 'grace_period' | 'expired' | 'revoked'`
  - `source`: `'voluntary_monthly' | 'voluntary_one_time' | 'institutional' | 'manual_grant'`
  - `organizationId`: `string | null`
  - `validUntil`: `Timestamp | null`
  - `updatedAt`: `Timestamp`
- `organizations/{orgId}`:
  - `name`, `type` (`parroquia | colegio | comunidad | grupo`), `seatsTotal`, `seatsUsed`, `status`, `adminUids`.
- `config/sostenimiento`:
  - `tiersCLP`: `[1990, 3990, 6990]`, `freeLimits`: `{ maxPassages: 5, maxAnnotations: 10 }`, `paymentsEnabled: false`.
