# PLAN MAESTRO VERBUM 2.0 Y DISEÑO DE «VERBUM ADMIN»

> *"LA PALABRA PERMANECE. LA COMUNIDAD LA SOSTIENE."*

---

## 1. Hoja de Ruta por Fases

| Fase | Objetivo | Estado |
| :--- | :--- | :---: |
| **Fase 1** | Auditoría integral técnica, seguridad, datos y liturgia (solo lectura) | Completada |
| **Fase 2** | Correcciones críticas (C1–C5) e importantes (I1–I5) en rama `verbum-2.0` + pruebas + documentación `docs/audit/` | En curso |
| **Fase 3** | Backend de Entitlements y Cloud Functions (sin cobros reales aún, con Firebase Emulator) | Pendiente de autorización |
| **Fase 4** | Integración de pasarela de pagos (sandbox → producción) y activación voluntaria de Custodio | Pendiente de autorización |
| **Fase 5** | Panel web `VERBUM ADMIN` y modalidad institucional `Comunidad Verbum` | Pendiente de autorización |
| **Fase 6** | Carga de Leccionario Católico autorizado completo y expansión de versiones bíblicas | Pendiente de autorización |

---

## 2. Diseño del Panel Web Independiente: «VERBUM ADMIN»

Aplicación web independiente (ej. Next.js / React o Flutter Web desplegado en subdominio privado `admin.verbum...`), autenticada con Firebase Auth + **Custom Claims obligatorios** (`role: 'admin' | 'editor' | 'moderator' | 'finance'`).

### 2.1. Control de Acceso por Roles (RBAC)
| Rol | Usuarios | Sostenimiento / Finanzas | Contenido Litúrgico / Biblia | Moderación Foro | Sistema |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Super Admin (`admin`)** | Total | Total | Total | Total | Total |
| **Finanzas (`finance`)** | Solo lectura | Total (reportes, reembolsos) | — | — | Costos |
| **Editor (`editor`)** | — | — | Total | — | — |
| **Moderador (`moderator`)** | Suspender foro | — | — | Total | — |
| **Usuario común** | **Bloqueado (403)** | **Bloqueado (403)** | **Bloqueado (403)** | **Bloqueado (403)** | **Bloqueado (403)** |

### 2.2. Módulos Funcionales de VERBUM ADMIN
1. **Usuarios:** Listado con búsqueda por email/UID, usuarios activos (DAU/MAU), estado de cuenta (`activo | suspendido`), concesión o revocación auditada de estado `Custodio` o membresía institucional (`Comunidad Verbum`).
2. **Sostenimiento:** Aportes mensuales (MRR) y únicos, ingresos brutos, comisiones de pasarela, ingresos netos, tasa de cancelación (*churn*), historial filtrable de transacciones y edición de montos sugeridos en `config/sostenimiento`.
3. **Contenido:** Gestión del calendario litúrgico y carga/validación del leccionario autorizado, administración de versiones bíblicas (dominio público / licenciadas) y curación de la Guía Bíblica Temática.
4. **Moderación:** Bandeja de `forum_reports`, ocultamiento de temas/respuestas que incumplan normas de fraternidad y registro de auditoría (`admin_audit_logs`).
5. **Sistema:** Monitoreo de lecturas/escrituras de Firestore, errores agregados de sincronización, latencia, cuotas de Firebase y proyección de costos de infraestructura.
