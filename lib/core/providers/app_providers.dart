import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/bible/data/bible_repository.dart';
import '../../features/bible/data/search_history_repository.dart';
import '../../features/bible/models/bible_book.dart';
import '../../features/liturgical_calendar/data/liturgical_calculator.dart';
import '../../features/liturgical_calendar/models/liturgical_day.dart';
import '../../features/profile/data/profile_repository.dart';
import '../../features/profile/models/bookmark.dart';
import '../../features/profile/models/saved_passage.dart';
import '../../features/profile/models/user_annotation.dart';
import '../../features/profile/models/user_profile.dart';
import '../../features/thematic_suggestions/data/thematic_suggestions_repository.dart';
import '../../features/thematic_suggestions/models/thematic_suggestion.dart';
import '../services/entitlement_service.dart';
import '../utils/legacy_verse_id_resolver.dart';
import '../utils/verse_identity.dart';
import 'auth_providers.dart';

// Resolvedor de identificadores históricos inicializado contra el corpus RVR09 real
final legacyVerseIdResolverProvider =
    FutureProvider<LegacyVerseIdResolver>((ref) async {
  final corpus = await BibleCorpusIndex.fromAssetLoader(
    rootBundle.loadString,
    editionCode: VerseIdentity.defaultEditionCode,
  );
  return LegacyVerseIdResolver(corpus: corpus);
});

// Repositorios
final bibleRepositoryProvider = Provider<BibleRepository>((ref) {
  return BibleRepository();
});

final profileRepositoryProvider = Provider<ProfileRepository>((ref) {
  final resolver = ref.watch(legacyVerseIdResolverProvider).asData?.value;
  return ProfileRepository(legacyResolver: resolver);
});

final entitlementServiceProvider = Provider<EntitlementService>((ref) {
  return EntitlementService.instance;
});

// Límites unificados de «Camino Abierto» (5/10) y «Custodio de la Palabra» (50/100)
class VerbumPlanLimits {
  static const int maxFreePassages = 5;
  static const int maxFreeAnnotations = 10;
  static const int maxCustodioPassages = 50;
  static const int maxCustodioAnnotations = 100;

  static int passagesLimitFor(bool isCustodio) =>
      isCustodio ? maxCustodioPassages : maxFreePassages;

  static int annotationsLimitFor(bool isCustodio) =>
      isCustodio ? maxCustodioAnnotations : maxFreeAnnotations;
}

// Proveedor del Perfil del usuario (se actualiza automáticamente al iniciar/cerrar sesión)
final userProfileProvider = FutureProvider<UserProfile>((ref) async {
  ref.watch(authStateProvider);
  final repo = ref.watch(profileRepositoryProvider);
  return repo.getProfile();
});

// Permisos validados exclusivamente desde backend (users/{uid}/entitlements/current)
final userEntitlementProvider = StreamProvider<UserEntitlement>((ref) {
  final authUser = ref.watch(authStateProvider).asData?.value;
  final service = ref.watch(entitlementServiceProvider);
  return service.watchEntitlement(authUser?.uid);
});

// Indica si el usuario posee permisos activos de «Custodio de la Palabra» o «Comunidad Verbum»
// Nunca depende de preferencias locales modificables por el usuario.
final isCustodioProvider = Provider<bool>((ref) {
  final entitlement = ref.watch(userEntitlementProvider).asData?.value;
  return entitlement?.isCustodio ?? false;
});

// Historial de aportes (solo lectura desde `users/{uid}/transactions`)
final userTransactionsProvider =
    StreamProvider<List<CollaborationTransaction>>((ref) {
  final authUser = ref.watch(authStateProvider).asData?.value;
  final service = ref.watch(entitlementServiceProvider);
  return service.watchTransactions(authUser?.uid);
});

// Proveedor de estadísticas del perfil (se actualiza automáticamente al iniciar/cerrar sesión)
final readingStatsProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  ref.watch(authStateProvider);
  final repo = ref.watch(profileRepositoryProvider);
  return repo.getReadingStats();
});

// Proveedor del marcador de lectura continua (se actualiza automáticamente al iniciar/cerrar sesión)
final bookmarkProvider = FutureProvider<Bookmark?>((ref) async {
  ref.watch(authStateProvider);
  final repo = ref.watch(profileRepositoryProvider);
  return repo.getBookmark();
});

// Notas personales de un versículo específico consultadas por identidad canónica
final notesForVerseProvider =
    FutureProvider.family<List<UserNote>, VerseIdentity>((ref, identity) async {
  ref.watch(authStateProvider);
  final repo = ref.watch(profileRepositoryProvider);
  return repo.getNotesForVerse(identity);
});

// Todas las notas personales del usuario (separadas de las observaciones de pasajes guardados)
final allNotesProvider = FutureProvider<List<UserNote>>((ref) async {
  ref.watch(authStateProvider);
  final repo = ref.watch(profileRepositoryProvider);
  return repo.getAllNotes();
});

// Índice reactivo de notas por canonicalKey derivado de allNotesProvider.
// Evita consultas individuales a Firestore por cada versículo y excluye históricos ambiguos.
final notesByCanonicalKeyProvider = Provider<Map<String, List<UserNote>>>((ref) {
  final notesAsync = ref.watch(allNotesProvider);
  final notes = notesAsync.asData?.value;
  if (notes == null || notes.isEmpty) return const {};

  final grouped = <String, List<UserNote>>{};
  for (final note in notes) {
    final key = note.canonicalKey;
    if (key == null || key.isEmpty) continue;
    grouped.putIfAbsent(key, () => <UserNote>[]).add(note);
  }
  return grouped;
});

// Notifier para filtro de etiquetas de pasajes
class SelectedTagNotifier extends Notifier<String> {
  @override
  String build() => 'Todos';
  void setTag(String tag) => state = tag;
}

final selectedTagFilterProvider =
    NotifierProvider<SelectedTagNotifier, String>(SelectedTagNotifier.new);

final savedPassagesProvider = FutureProvider<List<SavedPassage>>((ref) async {
  ref.watch(authStateProvider);
  final repo = ref.watch(profileRepositoryProvider);
  final tag = ref.watch(selectedTagFilterProvider);
  return repo.getSavedPassages(etiqueta: tag == 'Todos' ? null : tag);
});

// Notifier para fecha litúrgica seleccionada
class SelectedLiturgicalDateNotifier extends Notifier<DateTime> {
  @override
  DateTime build() => DateTime.now();
  void setDate(DateTime date) => state = date;
}

final selectedLiturgicalDateProvider =
    NotifierProvider<SelectedLiturgicalDateNotifier, DateTime>(SelectedLiturgicalDateNotifier.new);

final currentLiturgicalDayProvider = Provider<LiturgicalDay>((ref) {
  final selectedDate = ref.watch(selectedLiturgicalDateProvider);
  return LiturgicalCalculator.getLiturgicalDay(selectedDate);
});

// Notifier para filtro de testamento (null = Todos, 'AT', 'NT')
class BibleTestamentFilterNotifier extends Notifier<String?> {
  @override
  String? build() => null;
  void setFilter(String? filter) => state = filter;
}

final bibleTestamentFilterProvider =
    NotifierProvider<BibleTestamentFilterNotifier, String?>(BibleTestamentFilterNotifier.new);

final bibleBooksProvider = FutureProvider<List<BibleBook>>((ref) async {
  final repo = ref.watch(bibleRepositoryProvider);
  final filter = ref.watch(bibleTestamentFilterProvider);
  return repo.getBooks(testamento: filter);
});

// Notifier para pestaña activa de la barra inferior en HomeScreen (0: Inicio, 1: Biblia, 2: Calendario, 3: Guardados, 4: Foro, 5: Perfil)
class HomeTabIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void setTab(int index) => state = index.clamp(0, 5);
}

final homeTabIndexProvider =
    NotifierProvider<HomeTabIndexNotifier, int>(HomeTabIndexNotifier.new);

// Notifier para ThemeMode (claro / oscuro / sistema) con persistencia local offline
const String kThemeModePreferenceKey = 'verbum_theme_mode_v1';

class ThemeModeNotifier extends Notifier<ThemeMode> {
  bool _userChanged = false;

  @override
  ThemeMode build() {
    _userChanged = false;
    _restorePersistedMode();
    return ThemeMode.dark;
  }

  Future<void> _restorePersistedMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(kThemeModePreferenceKey);
      if (_userChanged || saved == null) return;
      final restored = switch (saved) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => null,
      };
      if (restored != null && ref.mounted && state != restored) {
        state = restored;
      }
    } catch (_) {
      // Mantiene el modo por defecto si SharedPreferences no está disponible.
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _userChanged = true;
    state = mode;
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };
      await prefs.setString(kThemeModePreferenceKey, encoded);
    } catch (_) {}
  }
}

final themeModeStateProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

// Proveedor de sugerencias bíblicas temáticas diarias
final thematicSuggestionsRepositoryProvider =
    Provider<ThematicSuggestionsRepository>((ref) {
  return ThematicSuggestionsRepository.instance;
});

final dailyThematicSuggestionsProvider =
    Provider<List<ThematicReadingSuggestion>>((ref) {
  final repo = ref.watch(thematicSuggestionsRepositoryProvider);
  return repo.getDailySuggestions();
});

// Historial persistente de búsquedas bíblicas (aislado por UID o sesión anónima)
final searchHistoryRepositoryProvider = Provider<SearchHistoryRepository>((ref) {
  return SearchHistoryRepository();
});

final searchHistoryScopeUidProvider = Provider<String?>((ref) {
  return ref.watch(authStateProvider).asData?.value?.uid;
});

class SearchHistoryNotifier extends AsyncNotifier<List<String>> {
  @override
  Future<List<String>> build() async {
    final uid = ref.watch(searchHistoryScopeUidProvider);
    final repo = ref.watch(searchHistoryRepositoryProvider);
    return repo.getHistory(uid: uid);
  }

  Future<void> recordSearch(String query) async {
    final uid = ref.read(searchHistoryScopeUidProvider);
    final repo = ref.read(searchHistoryRepositoryProvider);
    final updated = await repo.addQuery(query, uid: uid);
    state = AsyncData(updated);
  }

  Future<void> removeSearch(String query) async {
    final uid = ref.read(searchHistoryScopeUidProvider);
    final repo = ref.read(searchHistoryRepositoryProvider);
    final updated = await repo.removeQuery(query, uid: uid);
    state = AsyncData(updated);
  }

  Future<void> clearAll() async {
    final uid = ref.read(searchHistoryScopeUidProvider);
    final repo = ref.read(searchHistoryRepositoryProvider);
    await repo.clearHistory(uid: uid);
    state = const AsyncData(<String>[]);
  }
}

final searchHistoryProvider =
    AsyncNotifierProvider<SearchHistoryNotifier, List<String>>(
  SearchHistoryNotifier.new,
);

