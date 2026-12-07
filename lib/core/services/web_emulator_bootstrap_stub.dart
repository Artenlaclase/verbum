/// Clave de `window.sessionStorage` leída por `firebase_auth_web` durante
/// `Firebase.initializeApp()` -> `ensurePluginInitialized` ANTES de `onWaitInitState()`.
const String kDefaultAuthEmulatorSessionKey = '[DEFAULT]-firebaseEmulatorOrigin';

/// En plataformas no Web (Android, iOS, Desktop, VM tests) no se requiere
/// pre-configuración en `sessionStorage`.
void prepareWebAuthEmulatorBeforeInit({
  required bool useEmulator,
  String host = 'localhost',
  int port = 9099,
}) {}

/// Devuelve el origen configurado en `sessionStorage` en Web, o `null` fuera de Web.
String? readWebAuthEmulatorOrigin() => null;
