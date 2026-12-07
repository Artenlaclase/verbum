import 'dart:js_interop';

/// Clave de `window.sessionStorage` leída por `firebase_auth_web` durante
/// `Firebase.initializeApp()` -> `ensurePluginInitialized` ANTES de `onWaitInitState()`.
const String kDefaultAuthEmulatorSessionKey = '[DEFAULT]-firebaseEmulatorOrigin';

@JS('window.sessionStorage')
external _BrowserStorage get _sessionStorage;

extension type _BrowserStorage(JSObject _) implements JSObject {
  external JSString? getItem(JSString key);
  external void setItem(JSString key, JSString value);
  external void removeItem(JSString key);
}

/// Pre-configura (o limpia si `useEmulator == false`) la clave de origen del
/// Auth Emulator en `window.sessionStorage` **antes** de `Firebase.initializeApp()`.
///
/// Causa raíz corregida:
/// En `firebase_auth_web` (v5.15.x), `Firebase.initializeApp()` ejecuta
/// `ensurePluginInitialized`, que llama `await authDelegate.onWaitInitState()`
/// antes de devolver el control a `main.dart`. Si `sessionStorage` no contiene
/// todavía `[DEFAULT]-firebaseEmulatorOrigin` (p. ej. nueva pestaña o reinicio
/// limpio de Chrome), Firebase Auth JS inicializa la red contra
/// `identitytoolkit.googleapis.com` y una llamada posterior a `useAuthEmulator`
/// lanza `auth/emulator-config-failed` (capturado silenciosamente por el plugin),
/// dejando `signInWithPassword` apuntando a producción con `demo-verbum-api-key`.
void prepareWebAuthEmulatorBeforeInit({
  required bool useEmulator,
  String host = 'localhost',
  int port = 9099,
}) {
  try {
    if (useEmulator) {
      final origin = 'http://$host:$port';
      _sessionStorage.setItem(
        kDefaultAuthEmulatorSessionKey.toJS,
        origin.toJS,
      );
    } else {
      _sessionStorage.removeItem(kDefaultAuthEmulatorSessionKey.toJS);
    }
  } catch (_) {}
}

/// Lee el origen actualmente almacenado en `window.sessionStorage`.
String? readWebAuthEmulatorOrigin() {
  try {
    return _sessionStorage.getItem(kDefaultAuthEmulatorSessionKey.toJS)?.toDart;
  } catch (_) {
    return null;
  }
}
