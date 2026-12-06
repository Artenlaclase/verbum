# ARQUITECTURA ACTUAL — VERBUM v1.1

## 1. Estructura de Carpetas (`lib/`)

```text
lib/
├── main.dart                                  # Inicialización SQLite, Firebase y ProviderScope
├── firebase_options.dart                      # Configuración Firebase multiplataforma (verbumv1)
├── core/
│   ├── database/                              # DatabaseHelper, DatabaseSchema, platform_init_*
│   ├── providers/                             # app_providers.dart, auth_providers.dart
│   ├── services/                              # auth_service.dart, firestore_sync_service.dart, share_service.dart
│   ├── theme/                                 # app_theme.dart, liturgical_colors.dart
│   └── utils/                                 # bible_reference_parser.dart
└── features/
    ├── auth/presentation/                     # auth_screen.dart
    ├── bible/                                 # data/, models/, presentation/ (4 pantallas)
    ├── forum/                                 # data/, models/, presentation/ (2 pantallas)
    ├── home/presentation/                     # home_screen.dart + widgets/
    ├── liturgical_calendar/                   # data/, models/, presentation/
    ├── profile/                               # data/, models/, presentation/
    └── thematic_suggestions/                  # data/, models/, presentation/
```

## 2. Flujo de Datos y Dependencias

```mermaid
flowchart TD
    UI["Pantallas Flutter (Riverpod ConsumerWidget)"] --> Providers["Core Providers (app_providers / auth_providers)"]
    Providers --> BibleRepo["BibleRepository"]
    Providers --> ProfileRepo["ProfileRepository"]
    Providers --> LitCalc["LiturgicalCalculator"]
    UI --> ForumRepo["ForumRepository"]
    UI --> AuthSvc["AuthService (FirebaseAuth)"]

    BibleRepo --> Assets["assets/bible/books/*.json"]
    BibleRepo --> SQLite["SQLite (verbum_local.db)"]

    ProfileRepo --> SQLite
    ProfileRepo --> Prefs["SharedPreferences"]
    ProfileRepo --> SyncSvc["FirestoreSyncService"]

    SyncSvc --> Firestore["Cloud Firestore (verbumv1)"]
    ForumRepo --> Firestore
```

## 3. Estructura de Colecciones en Cloud Firestore (v1.1)

- `users/{uid}`: metadatos raíz (`uid`, `email`, `nombre`, `avatar`, `ultima_sincronizacion`).
  - `data/profile`: objeto `UserProfile` + `preferencias`.
  - `data/bookmark`: marcador de Modo Corrido.
  - `data/custodio_waitlist`: interés en Custodio de la Palabra.
  - `passages/{autoId}`: pasajes guardados.
  - `history/{autoId}`: historial de lectura (máx. 50).
  - `highlights/{autoId}`: subrayados.
  - `notes/{autoId}`: notas personales.
- `custodio_interesados/{docId}`: lista de espera de interesados.
- `forum_topics/{topicId}`: temas del foro comunitario.
  - `replies/{replyId}`: respuestas del tema.

## 4. Limitaciones Arquitectónicas Identificadas en v1.1

1. **Ausencia de capa de *Entitlements*:** Permisos económicos mezclados en `users/{uid}/data/profile.preferencias`.
2. **Doble escritura sin coordinación:** `ProfileRepository` escribe en SQLite, `SharedPreferences` y dispara `unawaited` a Firestore sin cola ni IDs compartidos.
3. **Brecha Web:** SQLite retorna `null` en Web, pero ciertos métodos de lectura (`getAllNotes`, `getHighlightsForChapter`) solo consultan SQLite.
4. **Sin backend administrativo ni de pagos:** No existen Cloud Functions ni panel administrativo todavía (se diseñan para Verbum 2.0).
