/// Enlace directo canónico a un pasaje bíblico público de Verbum.
///
/// Soporta URLs del tipo:
/// - `https://verbum-v1.vercel.app/?libro=19&cap=23&ver=4&ed=RVR09`
/// - `https://verbum-v1.vercel.app/#/?libro=19&cap=23&ver=4`
class PassageDeepLink {
  final int bookId;
  final int chapter;
  final int? verse;
  final String edition;

  const PassageDeepLink({
    required this.bookId,
    required this.chapter,
    this.verse,
    this.edition = 'RVR09',
  });

  /// Indica si [uri] contiene intención de abrir un pasaje directo (`libro` o `cap`).
  static bool hasPassageIntent(Uri uri) {
    if (uri.queryParameters.containsKey('libro') ||
        uri.queryParameters.containsKey('cap')) {
      return true;
    }
    if (uri.fragment.contains('?')) {
      final queryPart = uri.fragment.substring(uri.fragment.indexOf('?') + 1);
      try {
        final params = Uri.splitQueryString(queryPart);
        return params.containsKey('libro') || params.containsKey('cap');
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  /// Intenta extraer coordenadas bíblicas válidas desde [uri].
  /// Devuelve `null` si no existen parámetros válidos o están fuera de rango.
  static PassageDeepLink? tryParse(Uri uri) {
    Map<String, String> params = uri.queryParameters;

    // Compatibilidad con rutas con fragmento (p. ej. `#/?libro=19&cap=23`)
    if (!params.containsKey('libro') && uri.fragment.contains('?')) {
      final queryPart = uri.fragment.substring(uri.fragment.indexOf('?') + 1);
      try {
        params = Uri.splitQueryString(queryPart);
      } catch (_) {
        return null;
      }
    }

    final bookId = int.tryParse(params['libro'] ?? '');
    final chapter = int.tryParse(params['cap'] ?? '');
    if (bookId == null || chapter == null) return null;
    if (bookId < 1 || bookId > 66 || chapter < 1) return null;

    final parsedVerse = int.tryParse(params['ver'] ?? '');
    final validVerse =
        (parsedVerse != null && parsedVerse >= 1) ? parsedVerse : null;

    final rawEd = (params['ed'] ?? '').trim();
    final edition = rawEd.isEmpty ? 'RVR09' : rawEd;

    return PassageDeepLink(
      bookId: bookId,
      chapter: chapter,
      verse: validVerse,
      edition: edition,
    );
  }
}
