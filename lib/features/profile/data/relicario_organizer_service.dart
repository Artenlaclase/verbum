import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Estrategias para organizar el Relicario o archivar excedentes al vencer Custodio.
enum RelicarioRetentionStrategy {
  /// Por defecto: conserva activos los registros más recientes.
  mostRecent('Más recientes'),

  /// Conserva activos los registros más antiguos.
  oldest('Más antiguos'),

  /// Permite elegir manualmente qué registros permanecen activos.
  manual('Selección manual');

  final String label;
  const RelicarioRetentionStrategy(this.label);
}

class RelicarioPartition<T> {
  final List<T> active;
  final List<T> archived;

  const RelicarioPartition({
    required this.active,
    required this.archived,
  });
}

/// Servicio no destructivo de organización y archivado del Relicario (Etapa 5.1).
///
/// Garantías:
/// - Disponible desde el primer día (no espera al vencimiento).
/// - Al vencer una colaboración, archiva excedentes sin eliminar ningún registro,
///   conservando activos por defecto los más recientes.
/// - Permite consultar, editar, exportar y recuperar archivados dentro de la cuota vigente.
/// - Impide que el archivado eluda las cuotas de almacenamiento.
/// - Aislado por UID en almacenamiento local sin alterar identidades canónicas ni tombstones.
class RelicarioOrganizerService {
  RelicarioOrganizerService._();

  static String _prefsKeyForUid(String? uid) {
    final scope = (uid == null || uid.trim().isEmpty) ? 'local' : uid.trim();
    return 'verbum_relicario_archive_v1_$scope';
  }

  /// Divide una colección en [active] (hasta [activeQuota]) y [archived] (excedentes
  /// conservados sin eliminación) según [strategy].
  static RelicarioPartition<T> partitionByQuota<T>({
    required List<T> items,
    required String Function(T item) idOf,
    required DateTime Function(T item) dateOf,
    required int activeQuota,
    RelicarioRetentionStrategy strategy = RelicarioRetentionStrategy.mostRecent,
    Set<String> manualKeepIds = const {},
  }) {
    if (activeQuota <= 0) {
      return RelicarioPartition<T>(active: const [], archived: List<T>.from(items));
    }
    if (items.length <= activeQuota) {
      return RelicarioPartition<T>(active: List<T>.from(items), archived: const []);
    }

    final sorted = List<T>.from(items);
    switch (strategy) {
      case RelicarioRetentionStrategy.mostRecent:
        sorted.sort((a, b) => dateOf(b).compareTo(dateOf(a)));
        return RelicarioPartition<T>(
          active: sorted.take(activeQuota).toList(),
          archived: sorted.skip(activeQuota).toList(),
        );
      case RelicarioRetentionStrategy.oldest:
        sorted.sort((a, b) => dateOf(a).compareTo(dateOf(b)));
        return RelicarioPartition<T>(
          active: sorted.take(activeQuota).toList(),
          archived: sorted.skip(activeQuota).toList(),
        );
      case RelicarioRetentionStrategy.manual:
        final active = <T>[];
        final archived = <T>[];
        // Priorizar los seleccionados manualmente hasta activeQuota
        for (final item in sorted) {
          if (manualKeepIds.contains(idOf(item)) && active.length < activeQuota) {
            active.add(item);
          } else {
            archived.add(item);
          }
        }
        // Si quedaron cupos libres, completar con los más recientes
        if (active.length < activeQuota && archived.isNotEmpty) {
          archived.sort((a, b) => dateOf(b).compareTo(dateOf(a)));
          final needed = activeQuota - active.length;
          active.addAll(archived.take(needed));
          archived.removeRange(0, needed.clamp(0, archived.length));
        }
        return RelicarioPartition<T>(active: active, archived: archived);
    }
  }

  /// Verifica si es posible recuperar un registro archivado al espacio activo
  /// respetando la cuota vigente.
  static bool canRecoverArchived({
    required int currentActiveCount,
    required int activeQuota,
  }) {
    return currentActiveCount < activeQuota;
  }

  /// Verifica si se puede crear un nuevo registro sin eludir cuotas mediante archivado.
  static bool canCreateNewWithoutBypass({
    required int activeCount,
    required int archivedCount,
    required int activeQuota,
  }) {
    return activeCount < activeQuota && (activeCount + archivedCount) < activeQuota;
  }

  /// Persiste la estrategia y el conjunto de IDs archivados aislados por UID.
  static Future<void> saveArchivePreferences({
    required String? uid,
    required RelicarioRetentionStrategy strategy,
    required Set<String> archivedIds,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = jsonEncode({
      'strategy': strategy.name,
      'archivedIds': archivedIds.toList(),
    });
    await prefs.setString(_prefsKeyForUid(uid), payload);
  }

  /// Carga la estrategia y los IDs archivados para [uid].
  static Future<({RelicarioRetentionStrategy strategy, Set<String> archivedIds})>
      loadArchivePreferences({required String? uid}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKeyForUid(uid));
      if (raw == null || raw.isEmpty) {
        return (
          strategy: RelicarioRetentionStrategy.mostRecent,
          archivedIds: <String>{},
        );
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final strategyName = map['strategy'] as String? ?? 'mostRecent';
      final strategy = RelicarioRetentionStrategy.values.firstWhere(
        (s) => s.name == strategyName,
        orElse: () => RelicarioRetentionStrategy.mostRecent,
      );
      final ids = ((map['archivedIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toSet();
      return (strategy: strategy, archivedIds: ids);
    } catch (_) {
      return (
        strategy: RelicarioRetentionStrategy.mostRecent,
        archivedIds: <String>{},
      );
    }
  }
}
