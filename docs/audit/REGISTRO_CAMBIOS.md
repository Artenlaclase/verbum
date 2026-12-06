# REGISTRO DE CAMBIOS — VERBUM 2.0 (RAMA `verbum-2.0`)

Registro cronológico y verificable de cada modificación efectuada en la rama `verbum-2.0` a partir de `actualizacionV2` (conservada intacta).

---

## Preparación
- **Rama creada:** `verbum-2.0` desde `actualizacionV2`.
- **Documentación creada en `docs/audit/`:**
  1. `AUDITORIA_TECNICA.md`
  2. `ARQUITECTURA_ACTUAL.md`
  3. `PROBLEMAS_DETECTADOS.md`
  4. `PLAN_CORRECCIONES.md`
  5. `MODELO_ECONOMICO.md`
  6. `ARQUITECTURA_PAGOS.md`
  7. `SEGURIDAD_FIREBASE.md`
  8. `PLAN_VERBUM_2.md`
  9. `REGISTRO_CAMBIOS.md`

---

## Correcciones Implementadas (Etapa 2 — Orden 1 al 9)

### 1. Seguridad y Permisos de Custodio (C1)
- **Archivos:** `lib/core/services/entitlement_service.dart` (nuevo), `lib/core/providers/app_providers.dart`, `firestore.rules`, `lib/features/profile/data/profile_repository.dart`, `lib/core/services/firestore_sync_service.dart`.
- **Cambios:**
  - Se creó `EntitlementService` y `UserEntitlement` leyendo exclusivamente `users/{uid}/entitlements/current` (y Custom Claims como respaldo de solo lectura).
  - `isCustodioProvider` ahora depende únicamente de `userEntitlementProvider`, eliminando la dependencia insegura de `preferencias['esCustodio']`.
  - Se sanean claves reservadas (`esCustodio`, `custodio`, `tier`, `role`) al guardar perfil o importar JSON.
  - En `firestore.rules`, `users/{userId}/entitlements/{docId}` y `transactions/{txId}` son de solo lectura para cliente (`allow write: if false`).

### 2. Integridad de Datos y Eliminación de Pasajes (C2, I4)
- **Archivos:** `lib/core/utils/id_generator.dart` (nuevo), `lib/features/profile/models/saved_passage.dart`, `lib/core/database/schema.dart`, `lib/core/database/database_helper.dart`, `lib/features/profile/data/profile_repository.dart`, `lib/core/services/firestore_sync_service.dart`, `lib/features/profile/presentation/saved_passages_screen.dart`.
- **Cambios:**
  - `SavedPassage` incorpora `remoteId` (UUID v4) y `updatedAt`.
  - `DatabaseSchema` elevado a versión `2` con columnas `remote_id`, `updated_at`, `deleted_at` y tabla `sync_queue`, más `_upgradeDB` en `DatabaseHelper`.
  - `deleteSavedPassage` elimina local (SQLite + SharedPreferences), elimina en Firestore (`doc(remoteId).delete()`), registra tombstone local (`verbum_deleted_passages_v2`) y encola la eliminación si no hay red.

### 3. Migración e Idempotencia de Notas y Subrayados (C3)
- **Archivos:** `lib/core/services/firestore_sync_service.dart`, `lib/core/utils/id_generator.dart`.
- **Cambios:**
  - `migrateLocalToFirestore` utiliza `IdGenerator.deterministicId` + `.doc(id).set(..., SetOptions(merge: true))` y bandera `verbum_migrated_v2_{uid}`, garantizando 0 duplicados ante migraciones repetidas.

### 4. Sincronización Offline y Soporte Flutter Web (I2, I3)
- **Archivos:** `lib/core/services/sync_queue_service.dart` (nuevo), `lib/core/services/firestore_sync_service.dart`, `lib/features/profile/data/profile_repository.dart`.
- **Cambios:**
  - Cola persistente `SyncQueueService` con deduplicación por `(entityType, entityId)`, reintentos controlados (`maxRetries = 5`), registro de errores y `ValueNotifier<SyncState>`.
  - `getHighlightsForChapter` y `getAllNotes` ahora funcionan en Flutter Web leyendo desde Firestore y `SharedPreferences` cuando SQLite retorna `null`.

### 5. Reglas de Seguridad y Robustez del Foro (C5, I5)
- **Archivos:** `firestore.rules`, `lib/features/forum/data/forum_repository.dart`, `lib/features/forum/presentation/topic_detail_screen.dart`.
- **Cambios:**
  - Validación de tipos, longitudes y categorías permitidas en `firestore.rules` y `ForumRepository`.
  - Protección estricta de `likes` (`isValidSelfLikeToggle()`) y `respuestas_count` (`+1` exacto).
  - Likes atómicos con `FieldValue.arrayUnion` / `arrayRemove`, cooldown anti-spam local, colección `forum_reports` para moderación y vista reactiva `watchTopic` en `TopicDetailScreen`.

### 6. Corrección del Calendario Litúrgico (C4)
- **Archivos:** `lib/features/liturgical_calendar/data/liturgical_calculator.dart`, `lib/features/liturgical_calendar/data/liturgical_readings_data.dart`, `lib/features/liturgical_calendar/models/liturgical_day.dart`, `lib/features/home/presentation/widgets/today_liturgical_card.dart`, `lib/features/liturgical_calendar/presentation/calendar_screen.dart`.
- **Cambios:**
  - Eliminado el 100% de las lecturas bíblicas generadas algorítmicamente (incluyendo la cita rota `Rom 11:3:1-10`).
  - Corregido el cálculo de semanas de Cuaresma (conteo desde I Domingo de Cuaresma) y Tiempo Ordinario (conteo inverso desde Cristo Rey Semana 34).
  - Añadidas solemnidades móviles y fijas universales (Jueves Santo, Sábado Santo, Ascensión, Santísima Trinidad, Corpus Christi, Sagrado Corazón, Sagrada Familia, San José, Anunciación, San Juan Bautista, Pedro y Pablo, Asunción, Todos los Santos, Inmaculada Concepción).
  - Creada interfaz extensible `LectionaryProvider` para incorporar un Leccionario Romano autorizado, y aviso transparente en UI cuando una fecha no posee lecturas verificadas cargadas.

### 7. Unificación de Límites Gratuitos (I1)
- **Archivos:** `lib/core/providers/app_providers.dart`, `lib/features/profile/data/profile_repository.dart`.
- **Cambios:**
  - Unificados `VerbumPlanLimits.maxFreePassages = 5` y `maxFreeAnnotations = 10`.
  - Validación real en repositorio (`PlanLimitExceededException`) al guardar pasajes, subrayados y notas.

### 8. Búsqueda Bíblica Completa y Racha Real (I5)
- **Archivos:** `lib/features/bible/data/bible_repository.dart`, `lib/features/profile/data/profile_repository.dart`.
- **Cambios:**
  - `searchVerses` ahora busca por texto normalizado (sin tildes) a través de los 66 libros RVR09 empaquetados (con caché en memoria y tope de 80 resultados).
  - `calculateReadingStreak` calcula días consecutivos reales a partir del historial.

### 9. Accesibilidad y APIs Obsoletas (I5)
- **Archivos:** 12 pantallas/widgets en `lib/features/`.
- **Cambios:**
  - Migradas las 68 llamadas deprecadas de `.withOpacity(...)` a `.withValues(alpha: ...)` preservando UTF-8 limpio (`0` ocurrencias restantes).

---

## Pruebas Agregadas y Resultados Reales
- `test/liturgical_calculator_test.dart`: ampliado con fechas verificadas (Pascua 2024–2027, ciclos A/B/C y I/II, Cuaresma sin desfase, Triduo, Ascensión, Trinidad, Corpus Christi, Cristo Rey, conteo inverso Tiempo Ordinario y `LectionaryProvider`).
- `test/verbum_v2_core_test.dart` (nuevo): pruebas unitarias para `UserEntitlement`, `IdGenerator`, `SyncQueueService`, `SavedPassage` y `calculateReadingStreak`.
- **`flutter analyze --no-pub`:** **0 errores** (24 avisos menores de estilo/imports preexistentes; 0 advertencias de `.withOpacity`).
- **`flutter test --no-pub`:** **33/33 pruebas exitosas** (`All tests passed!`).
- **Pendiente de entorno externo:** Pruebas de reglas en Firebase Emulator (requieren `firebase-tools` + Java y autorización para emulador).

---

## Etapa 2.7 — Ejecución, Validación y Consolidación Técnica
- **`.gitignore`:** Se excluyeron `docs/audit/`, `REGISTRO_CAMBIOS.md`, `AUDITORIA_SEGURIDAD_Y_REVISION_EXHAUSTIVA.md` y `test/firestore_rules/node_modules/`.
- **Seguridad Custodio (2.7.2):** Política *fail-closed* con autoridad inequívoca (`EntitlementService.resolveAuthority` + `sanitizePreferences` + bloqueo de campos reservados en `firestore.rules`).
- **Firebase Emulator (2.7.3):** Suite aislada creada en `test/firestore_rules/` para proyecto `demo-verbum` (8 grupos / 14 escenarios); bloqueada la instalación `npm install` por certificado TLS local (`UNABLE_TO_GET_ISSUER_CERT_LOCALLY`).
- **Foro Atómico (2.7.4):** `isValidAtomicReplyIncrement` con `WriteBatch` + `!exists` + `existsAfter` + `getAfter` en `firestore.rules` y `ForumRepository.addReply`.
- **Offline / Multidispositivo / Migración (2.7.5–2.7.6):** Aislamiento por `uid` en `SyncQueueService` y tombstones locales, preservación `isDeadLetter` recuperable con `retryDeadLetters()`, soft-delete remoto (`deleted: true`) en Firestore, bandera `verbum_migrated_v2_{uid}` solo si la cola quedó vacía.
- **UX y Calidad (2.7.8):** Prellenado de versículo compartido al abrir el Foro (`ShareService` → `ForumScreen`) y reducción de avisos de `flutter analyze` de 24 a 10 `info` (0 `error`, 0 `warning`).
- **Identidad Ecuménica (2.7.9):** Creado `AGENTS.md` en raíz y 4 documentos adicionales en `docs/audit/` (`VALIDACION_ETAPA_2.md`, `IDENTIDAD_ECUMENICA.md`, `MATRIZ_PRUEBAS.md`, `RIESGOS_RESIDUALES.md`).
- **Pruebas Finales (2.7.10):**
  - `flutter --version`: Flutter 3.38.9 / Dart 3.10.8 (exit code 0).
  - `flutter analyze --no-pub`: 0 errores, 0 warnings, 10 `info` (exit code 1 por lints `info`).
  - `flutter test --no-pub`: **36/36 pruebas aprobadas** (`All tests passed!`, exit code 0).
  - `flutter build web --release --no-pub`: **`√ Built build\web`** en 79,2s (exit code 0).
