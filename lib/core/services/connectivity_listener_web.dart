import 'dart:async';
import 'dart:js_interop';

@JS('window')
external _BrowserWindow get _window;

extension type _BrowserWindow(JSObject _) implements JSObject {
  external void addEventListener(JSString type, JSFunction listener);
  external void removeEventListener(JSString type, JSFunction listener);
}

/// Emite `true` cuando el navegador dispara el evento `online` y `false` cuando
/// dispara `offline`. Limpia los listeners al cancelarse todas las suscripciones.
Stream<bool> createConnectivityOnlineStream() {
  late StreamController<bool> controller;
  JSFunction? onlineHandler;
  JSFunction? offlineHandler;

  controller = StreamController<bool>.broadcast(
    onListen: () {
      try {
        onlineHandler = (() {
          if (!controller.isClosed) controller.add(true);
        }).toJS;
        offlineHandler = (() {
          if (!controller.isClosed) controller.add(false);
        }).toJS;
        _window.addEventListener('online'.toJS, onlineHandler!);
        _window.addEventListener('offline'.toJS, offlineHandler!);
      } catch (_) {}
    },
    onCancel: () {
      try {
        if (onlineHandler != null) {
          _window.removeEventListener('online'.toJS, onlineHandler!);
          onlineHandler = null;
        }
        if (offlineHandler != null) {
          _window.removeEventListener('offline'.toJS, offlineHandler!);
          offlineHandler = null;
        }
      } catch (_) {}
    },
  );

  return controller.stream;
}
