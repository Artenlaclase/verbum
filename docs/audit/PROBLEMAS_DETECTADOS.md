# PROBLEMAS DETECTADOS — AUDITORÍA VERBUM 2.0

Catálogo formal de todos los hallazgos identificados en la Etapa 1, con trazabilidad completa de archivo, línea, gravedad, riesgo, solución y estado.

---

## C1. Estado de Custodio manipulable desde el cliente
- **Archivo:** `lib/core/providers/app_providers.dart`, `firestore.rules`, `lib/features/profile/data/profile_repository.dart`
- **Línea / Función:** `isCustodioProvider` (L38–L41), `importBackupJson` (L488–L508), regla `users/{userId}/{document=**}` (L6–L8)
- **Descripción:** El permiso de Custodio depende de `profile.preferencias['esCustodio'] == true`, modificable libremente por el cliente en Firestore o mediante importación JSON.
- **Gravedad:** Crítica
- **Riesgo:** Escalación de privilegios y evasión total del modelo de sostenimiento.
- **Solución propuesta:** Crear `EntitlementService` que lea únicamente de `users/{uid}/entitlements/current` (solo lectura en `firestore.rules`, escritura exclusiva por backend/Admin SDK) y/o Custom Claims; sanear `preferencias` al importar backups.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 1)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.

---

## C2. Eliminación de pasajes rota en Firestore (registros reaparecen)
- **Archivo:** `lib/features/profile/data/profile_repository.dart`, `lib/core/services/firestore_sync_service.dart`, `lib/features/profile/models/saved_passage.dart`
- **Línea / Función:** `deleteSavedPassage` (L256–L277), `deletePassage` (L171–L182)
- **Descripción:** `deleteSavedPassage` nunca llama a Firestore ni guarda `remoteId` ni tombstones locales; al recargar desde la nube los pasajes borrados reaparecen.
- **Gravedad:** Crítica
- **Riesgo:** Pérdida de integridad de datos y frustración severa del usuario.
- **Solución propuesta:** Agregar `remoteId` (UUID determinista) a `SavedPassage`, usar `.doc(remoteId)` en Firestore, persistir tombstones de borrado (`deleted_passages`) y encolar `deletePassage` en la cola offline.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 2)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.

---

## C3. Migración local → Firestore duplica notas y subrayados
- **Archivo:** `lib/core/services/firestore_sync_service.dart`
- **Línea / Función:** `migrateLocalToFirestore` (L321–L411)
- **Descripción:** Subrayados y notas se suben con `.add()` sin verificar existencia ni usar IDs deterministas ni marcar la migración completada por `uid`.
- **Gravedad:** Crítica
- **Riesgo:** Duplicación masiva de documentos en cada inicio de sesión.
- **Solución propuesta:** Generar IDs deterministas por contenido/timestamp (`remote_id`), usar `.doc(id).set(..., merge: true)` y registrar bandera `verbum_migrated_{uid}` con control idempotente.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 3)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.

---

## C4. Calendario litúrgico con lecturas inventadas y errores de cálculo
- **Archivo:** `lib/features/liturgical_calendar/data/liturgical_calculator.dart`, `lib/features/liturgical_calendar/data/liturgical_readings_data.dart`
- **Línea / Función:** `getLiturgicalDay` (L160–L346), `_getSundayReadings` (L80–L86), `_getWeekdayReadings` (L89–L203)
- **Descripción:** Generación algorítmica de citas bíblicas falsas (incluyendo sintaxis inválida `Rom 11:3:1-10` y capítulos inexistentes como `2 Tes 4`), error de cálculo de semana de Cuaresma (avanza en miércoles en lugar de domingo), cálculo erróneo del Tiempo Ordinario tras Pentecostés, lecturas estáticas en tiempos fuertes y solemnidades obligatorias omitidas.
- **Gravedad:** Crítica
- **Riesgo:** Mostrar referencias bíblicas inventadas como lecturas litúrgicas oficiales de la Iglesia Católica.
- **Solución propuesta:** Eliminar 100% de las lecturas generadas algorítmicamente; corregir matemáticamente Cuaresma, Tiempo Ordinario (conteo inverso desde Cristo Rey) y solemnidades móviles/fijas; incluir únicamente lecturas verificadas con metadato de fuente/estado y crear contrato extensible (`LectionaryProvider`) para cargar un leccionario oficial autorizado.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 6)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.

---

## C5. Reglas del Foro insuficientes contra abuso y manipulación
- **Archivo:** `firestore.rules`, `lib/features/forum/data/forum_repository.dart`, `lib/features/forum/presentation/topic_detail_screen.dart`
- **Línea / Función:** `forum_topics` (L17–L37), `toggleLike` (L61–L77), `deleteTopic` (L125–L131)
- **Descripción:** Cualquier usuario puede sobrescribir `likes` de terceros o alterar `respuestas_count` arbitrariamente; falta validación de longitud, categoría, rate-limit, moderación/reportes y operaciones atómicas.
- **Gravedad:** Crítica
- **Riesgo:** Manipulación de datos comunitarios, spam y documentos huérfanos.
- **Solución propuesta:** Validar campos, longitudes y categorías en `firestore.rules`; restringir mutaciones de `likes` (solo añadir/quitar el propio `request.auth.uid` con `hasOnly` + `toSet().difference`) y `respuestas_count` (+1 exacto); usar `FieldValue.arrayUnion/arrayRemove`; agregar reportes (`forum_reports`) y roles de moderación; limpiar subcolección al borrar tema.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 5)
- **Prueba realizada:** Validado en Firebase Emulator `demo-verbum` (8/8 suites aprobadas).

---

## C6. Colisión de 408 identificadores bíblicos entre Salmos (caps. 101–131) y Proverbios (caps. 1–31)
- **Archivo:** `lib/features/bible/data/bible_repository.dart`, `lib/features/profile/data/profile_repository.dart`, `lib/core/services/firestore_sync_service.dart`
- **Línea / Función:** `BibleRepository.getVerses` (L147), `BibleRepository.searchVerses` (L232), `addHighlight`, `getHighlightsForChapter`
- **Descripción:** La fórmula histórica `libroId * 100000 + capitulo * 1000 + versiculo` solo reserva espacio para 99 capítulos por libro. Como Salmos (`libroId = 19`) tiene 150 capítulos, genera **408 colisiones exactas** entre Salmos 101–131 y Proverbios 1–31 (ej. `2001001` = Sal 101:1 ≡ Prov 1:1) y desborda Salmos 132–150 al prefijo `20`.
- **Gravedad:** Crítica
- **Riesgo:** Sobrescritura y mezcla de subrayados, notas y sincronización entre Salmos 101–131 y Proverbios 1–31.
- **Solución propuesta:** Adopción gradual de la utilidad centralizada `VerseIdentity` (`lib/core/utils/verse_identity.dart`) con ID numérico v2 (`libroId * 1000000 + capitulo * 1000 + versiculo`, 0 colisiones en 31.084 versículos), clave canónica `EDICION:libroId:capitulo:versiculo`, metadatos explícitos y manejo seguro de IDs históricos ambiguos.
- **Estado de resolución:** Base `VerseIdentity` implementada y verificada (Etapa 2.8.4C.1B); migración de identificadores existentes pendiente de autorización.
- **Prueba realizada:** `test/verse_identity_test.dart` (unicidad de los 31.084 versículos, separación de ediciones y detección de legados ambiguos).

---

## I1. Límites gratuitos inconsistentes y solo en UI
- **Archivo:** `lib/core/providers/app_providers.dart`, `lib/features/profile/data/profile_repository.dart`
- **Línea / Función:** `VerbumPlanLimits` (L25–L28), `savePassage`, `addNote`, `addHighlight`
- **Descripción:** `maxFreeAnnotations` (5 en código vs 10 en README) no se valida en ningún lugar; `maxFreePassages` solo se valida en UI.
- **Gravedad:** Importante
- **Riesgo:** Inconsistencia funcional y evasión trivial de límites.
- **Solución propuesta:** Centralizar evaluación en `PlanPolicy` / `ProfileRepository` (tanto pasajes como anotaciones) usando `EntitlementService` y reflejar límites consistentes en UI y documentación.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 7)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.

---

## I2. Sincronización sin cola offline, sin reintentos y sin visibilidad de estado
- **Archivo:** `lib/core/services/firestore_sync_service.dart`, `lib/features/profile/data/profile_repository.dart`
- **Línea / Función:** Todos los métodos `save*` / `add*` / `logReading`
- **Descripción:** Escrituras `unawaited` que descartan errores en `catch` sin reintento ni cola persistente.
- **Gravedad:** Importante
- **Riesgo:** Pérdida silenciosa de cambios realizados sin conexión o durante timeouts.
- **Solución propuesta:** Implementar `SyncQueueService` con cola persistente (`SharedPreferences` + SQLite), reintentos con backoff, identificadores únicos, resolución de conflictos por `updated_at`, estado reactivo `SyncStatus` y registro estructurado de errores.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 4)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.

---

## I3. Notas y subrayados inoperantes en Flutter Web
- **Archivo:** `lib/features/profile/data/profile_repository.dart`
- **Línea / Función:** `getHighlightsForChapter` (L398–L417), `getAllNotes` (L445–L465)
- **Descripción:** Solo consultan SQLite (que es `null` en Web), devolviendo siempre `[]` en navegador.
- **Gravedad:** Importante
- **Riesgo:** Funcionalidad rota para todos los usuarios de `verbum-v1.vercel.app`.
- **Solución propuesta:** Leer desde Firestore (si hay sesión) y respaldar con `SharedPreferences` en Web, guardando metadatos de referencia/texto para renderizado sin SQLite.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 4)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.

---

## I4. SQLite sin `onUpgrade` ni esquema de sincronización
- **Archivo:** `lib/core/database/database_helper.dart`, `lib/core/database/schema.dart`
- **Línea / Función:** `_initDB` (L31–L47), `DatabaseSchema` (L1–L194)
- **Descripción:** Versión 1 sin `onUpgrade`; faltan columnas `remote_id`, `updated_at`, `deleted_at` y tabla `sync_queue`.
- **Gravedad:** Importante
- **Riesgo:** Imposibilidad de evolucionar el esquema local sin perder datos de usuarios existentes.
- **Solución propuesta:** Elevar `DatabaseSchema.version = 2` e implementar `_upgradeDB` con `ALTER TABLE` seguros y creación de `sync_queue`.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Orden 2 y 4)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.

---

## I5. Búsqueda bíblica limitada, racha fija, APIs deprecadas y detalles UX
- **Archivo:** `lib/features/bible/data/bible_repository.dart` (L213), `lib/features/profile/data/profile_repository.dart` (L364), `lib/features/forum/presentation/topic_detail_screen.dart` (L175), `lib/core/services/share_service.dart` (L140), 68 usos de `.withOpacity()`.
- **Descripción:** La búsqueda por texto libre solo revisa `seedVerses`; `rachaDias` devuelve siempre `1`; likes en `TopicDetailScreen` no son reactivos; 68 llamadas deprecadas a `.withOpacity`.
- **Gravedad:** Importante / Mejora
- **Riesgo:** Mala experiencia de búsqueda, estadísticas inexactas y advertencias de compilación futuras.
- **Solución propuesta:** Buscar texto en los 66 libros JSON (con caché/límite), calcular racha real por fechas consecutivas, hacer reactiva `TopicDetailScreen` vía stream, y migrar `.withOpacity` a `.withValues(alpha:)`.
- **Estado de resolución:** Implementado en rama `verbum-2.0` (Etapa 2 — Órdenes 8 y 9)
- **Prueba realizada:** Pendiente de verificación en Etapa 2.
