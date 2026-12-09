/// Configuración pública centralizada de Verbum 2.0.
///
/// Centraliza el dominio público para facilitar futuros cambios de URL
/// y garantiza que nunca se compartan enlaces `localhost` ni datos privados.
class AppConfig {
  AppConfig._();

  /// URL pública oficial de la plataforma Verbum.
  static const String publicBaseUrl = 'https://verbum-v1.vercel.app/';

  /// Host público legible para mostrar en tarjetas visuales PNG.
  static const String publicDisplayHost = 'verbum-v1.vercel.app';

  /// Encabezado editorial oficial para contenido compartido.
  static const String shareBrandLine = 'VERBUM — La Palabra permanece.';

  /// Construye un enlace público limpio hacia Verbum o hacia un pasaje bíblico
  /// específico cuando se proveen coordenadas canónicas válidas (`libro` 1..66,
  /// `cap` >= 1 y opcionalmente `ver` >= 1).
  ///
  /// Nunca utiliza `Uri.base`, `localhost` ni datos privados del usuario.
  static String buildPassageDeepLink({
    int? bookId,
    int? chapter,
    int? verse,
    String edition = 'RVR09',
  }) {
    final baseUri = Uri.parse(publicBaseUrl);
    if (bookId == null ||
        chapter == null ||
        bookId < 1 ||
        bookId > 66 ||
        chapter < 1) {
      return publicBaseUrl;
    }

    final cleanEdition = edition.trim().isEmpty ? 'RVR09' : edition.trim();
    final params = <String, String>{
      'libro': '$bookId',
      'cap': '$chapter',
      if (verse != null && verse >= 1) 'ver': '$verse',
      'ed': cleanEdition,
    };

    return baseUri.replace(queryParameters: params).toString();
  }
}
