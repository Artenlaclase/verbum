import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'web_share_helper.dart';

@JS('navigator')
external JSObject? get _navigator;

@JS('URL.createObjectURL')
external JSString _createObjectUrl(JSObject blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(JSString url);

@JS('document')
external JSObject get _document;

@JS('File')
extension type _JsFile._(JSObject _) implements JSObject {
  external factory _JsFile(
    JSArray<JSAny> bits,
    JSString name,
    JSObject options,
  );
}

@JS('Blob')
extension type _JsBlob._(JSObject _) implements JSObject {
  external factory _JsBlob(
    JSArray<JSAny> bits,
    JSObject options,
  );
}

Future<ShareCardDeliveryResult> shareOrDownloadScripturePng({
  required Uint8List pngBytes,
  required String fileName,
  required String title,
  required String text,
  required String url,
}) async {
  final mimeOptions = JSObject()..['type'] = 'image/png'.toJS;
  final bits = <JSAny>[pngBytes.toJS].toJS;

  // 1. Intentar Web Share API nativa con archivo PNG + texto + enlace público activo
  try {
    final nav = _navigator;
    if (nav != null && nav.hasProperty('share'.toJS).toDart) {
      final file = _JsFile(bits, fileName.toJS, mimeOptions);
      final filesArray = <JSAny>[file].toJS;
      final shareData = JSObject()
        ..['files'] = filesArray
        ..['title'] = title.toJS
        ..['text'] = text.toJS
        ..['url'] = url.toJS;

      var canShareFiles = false;
      if (nav.hasProperty('canShare'.toJS).toDart) {
        final canShareCheck = JSObject()..['files'] = filesArray;
        final result = nav.callMethod<JSBoolean?>('canShare'.toJS, canShareCheck);
        canShareFiles = result?.toDart ?? false;
      }

      if (canShareFiles) {
        final promise = nav.callMethod<JSPromise<JSAny?>>('share'.toJS, shareData);
        await promise.toDart;
        return ShareCardDeliveryResult.sharedImageAndLink;
      }
    }
  } catch (_) {
    // Si el usuario cancela o el navegador no soporta compartir archivos, usar descarga PNG + enlace.
  }

  // 2. Respaldo web 100% offline: descargar tarjeta PNG (el llamador copia además el texto con enlace)
  try {
    final blob = _JsBlob(bits, mimeOptions);
    final objectUrl = _createObjectUrl(blob);
    final anchor = _document.callMethod<JSObject>('createElement'.toJS, 'a'.toJS)
      ..['href'] = objectUrl
      ..['download'] = fileName.toJS;
    anchor.callMethod<JSAny?>('click'.toJS);
    _revokeObjectUrl(objectUrl);
    return ShareCardDeliveryResult.downloadedPngAndCopiedLink;
  } catch (_) {
    return ShareCardDeliveryResult.copiedLinkFallback;
  }
}
