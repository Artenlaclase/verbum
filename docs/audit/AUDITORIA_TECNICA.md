# AUDITORÍA TÉCNICA INTEGRAL — VERBUM v1.1 → v2.0

**Proyecto:** Verbum — Sagrada Escritura (RVR09) y Calendario Litúrgico  
**Rama de trabajo:** `verbum-2.0` (creada desde `actualizacionV2`)  
**Plataformas soportadas:** Web, Android, iOS, Windows, Linux, macOS  
**Identidad:** *"LA PALABRA PERMANECE. LA COMUNIDAD LA SOSTIENE."*

---

## 1. Inventario del Stack Tecnológico

| Capa | Tecnología / Paquete | Versión (`pubspec.yaml`) | Estado |
| :--- | :--- | :--- | :--- |
| SDK | Dart / Flutter 3 | `sdk: ^3.10.8` | Compatible |
| Estado | `flutter_riverpod` | `^3.3.2` | Activo |
| Persistencia Local | `sqflite`, `sqflite_common_ffi`, `sqflite_common_ffi_web`, `shared_preferences` | `^2.4.2+1` / `^2.5.5` | Activo (con brecha en Web para SQLite) |
| Backend Cloud | `firebase_core`, `firebase_auth`, `cloud_firestore`, `google_sign_in` | `^3.12.1` / `^5.6.1` / `^5.6.6` / `^6.2.3` | Activo |
| UI / Tipografía | `google_fonts`, `cupertino_icons`, `intl` | `^8.2.1` / `^1.0.8` / `^0.20.3` | Activo (68 llamadas deprecadas a `.withOpacity`) |

---

## 2. Evaluación por Subsistemas

### 2.1. Arquitectura y Gestión de Estado
- Organización por *features* (`auth`, `bible`, `forum`, `home`, `liturgical_calendar`, `profile`, `thematic_suggestions`) y núcleo compartido (`core/`).
- Separación funcional aceptable en lectura bíblica, pero acoplamiento alto en `ProfileRepository` (maneja simultáneamente SQLite, `SharedPreferences` y llamadas `unawaited` a `FirestoreSyncService`).
- `isCustodioProvider` estaba acoplado a una preferencia editable por el usuario en lugar de un servicio de *entitlements* controlado por backend.

### 2.2. Firebase y Seguridad
- **Firebase Auth:** Google Sign-In + Email/Password con validación de sintaxis/dominio y verificación por correo con cuenta regresiva de 2 minutos.
- **Cloud Firestore:** Aislamiento correcto por usuario en `users/{userId}`, pero con brechas críticas en permisos de Custodio (escritura libre en `users/{uid}/data/profile`) y en `forum_topics` (manipulación de `likes` y `respuestas_count`, ausencia de validación de longitud/categorías y moderación).

### 2.3. Persistencia Local (SQLite + SharedPreferences) y Sincronización
- En dispositivos nativos se utiliza `verbum_local.db` (versión 1, sin `onUpgrade`).
- En Web (`kIsWeb`), `DatabaseHelper.database` devuelve `null`, dejando inoperantes las lecturas de notas y subrayados que dependían exclusivamente de SQLite.
- Falta cola de operaciones offline, identificadores únicos (`remote_id` / UUID), tombstones de borrado y protección idempotente en migraciones.

### 2.4. Motor Bíblico y Calendario Litúrgico
- **Biblia:** 66 libros completos RVR09 en `assets/bible/books/{1..66}.json`. El parser de citas (`BibleReferenceParser`) es robusto, pero la búsqueda por texto libre solo consultaba `seedVerses` en lugar de todos los libros.
- **Calendario Litúrgico:** Algoritmo de Pascua (Meeus/Jones/Butcher) correcto, pero con errores graves en el cálculo de semanas de Cuaresma y Tiempo Ordinario, solemnidades faltantes y generación algorítmica de referencias bíblicas no oficiales (incluyendo sintaxis inválida `Rom 11:3:1-10`).

---

## 3. Conclusión Técnica

La evolución a **Verbum 2.0** requiere consolidar la seguridad del modelo de permisos, garantizar integridad y sincronización offline-first (incluyendo Flutter Web), reemplazar toda lectura litúrgica inventada por fuentes verificadas o una estructura extensible para leccionario autorizado, y sentar las bases documentadas de sostenibilidad económica y administración.
