import 'dart:typed_data';

import 'web_share_helper_stub.dart'
    if (dart.library.js_interop) 'web_share_helper_web.dart' as impl;

enum ShareCardDeliveryResult {
  /// Compartido mediante API nativa del navegador/plataforma con PNG + enlace activo.
  sharedImageAndLink,

  /// PNG descargado localmente y enlace/texto copiado al portapapeles.
  downloadedPngAndCopiedLink,

  /// Plataforma sin descarga web: texto con enlace activo copiado al portapapeles.
  copiedLinkFallback,
}

/// Comparte una tarjeta bíblica PNG adjuntando texto y enlace público activo
/// cuando la plataforma lo permite, o realiza un respaldo limpio offline.
Future<ShareCardDeliveryResult> shareOrDownloadScripturePng({
  required Uint8List pngBytes,
  required String fileName,
  required String title,
  required String text,
  required String url,
}) {
  return impl.shareOrDownloadScripturePng(
    pngBytes: pngBytes,
    fileName: fileName,
    title: title,
    text: text,
    url: url,
  );
}
