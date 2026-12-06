# PLAN DE CORRECCIONES — ETAPA 2 (VERBUM 2.0)

Ejecución estricta en 9 bloques incrementales sobre la rama `verbum-2.0` (sin modificar `actualizacionV2` ni producción Firebase):

| Orden | Bloque | Hallazgos | Archivos principales | Criterio de verificación |
| :---: | :--- | :--- | :--- | :--- |
| **1** | Seguridad y permisos de Custodio | C1 | `entitlement_service.dart`, `app_providers.dart`, `firestore.rules`, `profile_repository.dart` | El cliente no puede activar Custodio mediante `preferencias` ni backup JSON; solo lectura desde `entitlements/current`. |
| **2** | Integridad de datos y eliminación de pasajes | C2, I4 | `saved_passage.dart`, `schema.dart`, `database_helper.dart`, `profile_repository.dart`, `firestore_sync_service.dart`, `saved_passages_screen.dart` | Cada pasaje tiene `remoteId` UUID; `deleteSavedPassage` borra local + remoto + registra tombstone para evitar resurrección. |
| **3** | Migración e idempotencia de notas y subrayados | C3 | `firestore_sync_service.dart`, `profile_repository.dart` | Ejecutar `migrateLocalToFirestore()` múltiples veces produce exactamente 0 duplicados. |
| **4** | Sincronización offline y soporte Flutter Web | I2, I3, I4 | `sync_queue_service.dart`, `firestore_sync_service.dart`, `profile_repository.dart`, `app_providers.dart` | Operaciones fallidas se encolan con reintentos y estado `SyncStatus`; notas y subrayados se leen y muestran correctamente en Web. |
| **5** | Reglas de seguridad y robustez del Foro | C5, I5 | `firestore.rules`, `forum_repository.dart`, `topic_detail_screen.dart`, `forum_screen.dart` | Validación de contenido/categorías, likes atómicos protegidos por UID, contador protegido, reportes de moderación y vista detalle reactiva. |
| **6** | Corrección del Calendario Litúrgico | C4 | `liturgical_calculator.dart`, `liturgical_readings_data.dart`, `daily_reading.dart`, `calendar_screen.dart` | Cero lecturas inventadas; cálculo exacto de Cuaresma y Tiempo Ordinario; solemnidades completas; arquitectura `LectionaryProvider` preparada para leccionario oficial; tests con fechas verificadas. |
| **7** | Unificación de límites gratuitos | I1 | `app_providers.dart`, `profile_repository.dart`, `chapter_reader_screen.dart`, `continuous_reader_screen.dart`, `profile_screen.dart` | Límites de Camino Abierto (pasajes y anotaciones) validados en repositorio + UI, unificados con documentación. |
| **8** | Búsqueda bíblica completa y racha real | I5 | `bible_repository.dart`, `profile_repository.dart` | Búsqueda por palabra clave en los 66 libros RVR09; cálculo real de días consecutivos en `rachaDias`. |
| **9** | Accesibilidad y migración de APIs obsoletas | I5 | Todos los archivos con `.withOpacity(` y widgets clave | 0 ocurrencias de `.withOpacity(`; mejoras de `Semantics` y flujo de `ShareService`. |
