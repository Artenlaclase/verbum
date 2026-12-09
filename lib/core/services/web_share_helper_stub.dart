import 'dart:typed_data';

import 'web_share_helper.dart';

Future<ShareCardDeliveryResult> shareOrDownloadScripturePng({
  required Uint8List pngBytes,
  required String fileName,
  required String title,
  required String text,
  required String url,
}) async {
  return ShareCardDeliveryResult.copiedLinkFallback;
}
