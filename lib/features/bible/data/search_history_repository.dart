import 'package:shared_preferences/shared_preferences.dart';

/// Repositorio local persistente para el historial de búsquedas bíblicas.
/// Almacena hasta [maxItems] búsquedas recientes en [SharedPreferences],
/// estrictamente aisladas por UID de usuario o sesión anónima ([anonymousScope]).
class SearchHistoryRepository {
  static const int maxItems = 30;
  static const String anonymousScope = 'anon';
  static const String _keyPrefix = 'verbum_search_history_v1_';

  /// Devuelve la clave de almacenamiento aislada por UID o sesión anónima.
  static String storageKeyForUid(String? uid) {
    final trimmed = uid?.trim() ?? '';
    final scope = trimmed.isEmpty ? anonymousScope : trimmed;
    return '$_keyPrefix$scope';
  }

  /// Normaliza espacios redundantes al inicio, fin o interior de la consulta.
  static String normalizeQuery(String query) {
    return query.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Obtiene las búsquedas recientes del usuario o sesión anónima (más reciente primero).
  Future<List<String>> getHistory({String? uid}) async {
    final prefs = await SharedPreferences.getInstance();
    final key = storageKeyForUid(uid);
    final stored = prefs.getStringList(key) ?? const <String>[];
    if (stored.length <= maxItems) {
      return List<String>.unmodifiable(stored);
    }
    return List<String>.unmodifiable(stored.sublist(0, maxItems));
  }

  /// Registra una búsqueda nueva o la mueve al inicio si ya existía (evita duplicados
  /// sin distinguir mayúsculas/minúsculas) respetando el límite de [maxItems].
  Future<List<String>> addQuery(String query, {String? uid}) async {
    final normalized = normalizeQuery(query);
    if (normalized.isEmpty) {
      return getHistory(uid: uid);
    }

    final prefs = await SharedPreferences.getInstance();
    final key = storageKeyForUid(uid);
    final current = List<String>.from(prefs.getStringList(key) ?? const <String>[]);
    final lower = normalized.toLowerCase();

    current.removeWhere((item) => normalizeQuery(item).toLowerCase() == lower);
    current.insert(0, normalized);

    if (current.length > maxItems) {
      current.removeRange(maxItems, current.length);
    }

    await prefs.setStringList(key, current);
    return List<String>.unmodifiable(current);
  }

  /// Elimina una entrada específica del historial del usuario o sesión anónima.
  Future<List<String>> removeQuery(String query, {String? uid}) async {
    final normalized = normalizeQuery(query);
    final prefs = await SharedPreferences.getInstance();
    final key = storageKeyForUid(uid);
    final current = List<String>.from(prefs.getStringList(key) ?? const <String>[]);
    final lower = normalized.toLowerCase();

    current.removeWhere((item) => normalizeQuery(item).toLowerCase() == lower);

    if (current.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setStringList(key, current);
    }
    return List<String>.unmodifiable(current);
  }

  /// Limpia por completo el historial del usuario o sesión anónima sin afectar otras sesiones.
  Future<void> clearHistory({String? uid}) async {
    final prefs = await SharedPreferences.getInstance();
    final key = storageKeyForUid(uid);
    await prefs.remove(key);
  }
}
