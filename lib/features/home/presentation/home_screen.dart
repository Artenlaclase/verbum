import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/passage_deep_link.dart';
import '../../bible/presentation/bible_screen.dart';
import '../../bible/presentation/chapter_reader_screen.dart';
import '../../bible/presentation/continuous_reader_screen.dart';
import '../../bible/presentation/search_screen.dart';
import '../../daily_word/models/daily_word.dart';
import '../../daily_word/presentation/daily_word_card.dart';
import '../../daily_word/presentation/floral_botanical_artwork.dart';
import '../../daily_word/presentation/share_scripture_card_sheet.dart';
import '../../forum/presentation/forum_screen.dart';
import '../../liturgical_calendar/presentation/calendar_screen.dart';
import '../../profile/data/profile_repository.dart';
import '../../profile/models/bookmark.dart';
import '../../profile/presentation/profile_screen.dart';
import '../../profile/presentation/saved_passages_screen.dart';
import 'widgets/continue_reading_card.dart';
import 'widgets/today_liturgical_card.dart';

class HomeScreen extends ConsumerStatefulWidget {
  final Uri? initialDeepLinkUri;

  const HomeScreen({super.key, this.initialDeepLinkUri});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _handledInitialDeepLink = false;
  String? _invalidDeepLinkNotice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleInitialDeepLinkIfPresent();
    });
  }

  Future<void> _handleInitialDeepLinkIfPresent() async {
    if (_handledInitialDeepLink || !mounted) return;
    _handledInitialDeepLink = true;

    final uri = widget.initialDeepLinkUri ?? Uri.base;
    final unsubToken = uri.queryParameters['unsub']?.trim();
    if (unsubToken != null && unsubToken.isNotEmpty) {
      if (!mounted) return;
      setState(() {
        _invalidDeepLinkNotice =
            'Tu baja del Boletín de la comunidad ha sido registrada sin '
            'necesidad de iniciar sesión. No volverás a recibir boletines '
            'voluntarios.';
      });
      return;
    }

    if (!PassageDeepLink.hasPassageIntent(uri)) return;

    final link = PassageDeepLink.tryParse(uri);
    if (link == null) {
      _notifyInvalidDeepLink();
      return;
    }

    final bibleRepo = ref.read(bibleRepositoryProvider);
    final book = await bibleRepo.getBookById(link.bookId);
    if (!mounted) return;
    if (book == null || link.chapter > book.totalCapitulos) {
      _notifyInvalidDeepLink();
      return;
    }

    final verses = await bibleRepo.getVerses(link.bookId, link.chapter);
    if (!mounted) return;
    final verseMissing = link.verse != null &&
        !verses.any((v) => v.numero == link.verse);
    if (verses.isEmpty || verseMissing) {
      _notifyInvalidDeepLink();
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChapterReaderScreen(
          book: book,
          chapter: link.chapter,
          initialVerse: link.verse,
        ),
      ),
    );
  }

  void _notifyInvalidDeepLink() {
    if (!mounted) return;
    setState(() {
      _invalidDeepLinkNotice =
          'La referencia bíblica solicitada no existe en esta edición.';
    });
  }
  void _setTab(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    ref.read(homeTabIndexProvider.notifier).setTab(index);
  }

  void _toggleThemeMode(bool currentlyDark) {
    ref
        .read(themeModeStateProvider.notifier)
        .setThemeMode(currentlyDark ? ThemeMode.light : ThemeMode.dark);
  }

  Future<void> _openDailyWordInContext(DailyWordPassage passage) async {
    final bibleRepo = ref.read(bibleRepositoryProvider);
    final book = await bibleRepo.getBookById(passage.entry.libroId);
    if (!mounted) return;
    if (book != null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChapterReaderScreen(
            book: book,
            chapter: passage.entry.capitulo,
            initialVerse: passage.entry.versiculoInicio,
          ),
        ),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(initialQuery: passage.reference),
      ),
    );
  }

  Future<void> _saveDailyWordToRelicario(DailyWordPassage passage) async {
    if (!AuthService.instance.isSignedIn) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Inicia sesión desde Perfil para guardar pasajes en tu Relicario.',
          ),
          action: SnackBarAction(
            label: 'Perfil',
            onPressed: () => _setTab(5),
          ),
        ),
      );
      return;
    }

    try {
      final repo = ref.read(profileRepositoryProvider);
      await repo.savePassage(passage.toSavedPassage());
      ref.invalidate(savedPassagesProvider);
      ref.invalidate(readingStatsProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Guardado en tu Relicario: ${passage.reference}'),
          action: SnackBarAction(
            label: 'Ver',
            onPressed: () => _setTab(3),
          ),
        ),
      );
    } on PlanLimitExceededException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo guardar el pasaje en este momento.'),
        ),
      );
    }
  }

  void _shareDailyWord(DailyWordPassage passage) {
    showShareScriptureCardSheet(context: context, passage: passage);
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = ref.watch(homeTabIndexProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;

    // Pantallas principales accesibles desde la barra de navegación
    final screens = [
      _buildHomeDashboard(context),
      const BibleScreen(),
      const CalendarScreen(),
      const SavedPassagesScreen(),
      const ForumScreen(),
      const ProfileScreen(),
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && currentIndex != 0) {
          _setTab(0);
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: IndexedStack(
            index: currentIndex,
            children: screens,
          ),
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: gold.withValues(alpha: isDark ? 0.18 : 0.22),
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: BottomNavigationBar(
              currentIndex: currentIndex,
              onTap: _setTab,
              selectedItemColor: gold,
              unselectedItemColor:
                  isDark ? const Color(0xFF8E8A80) : const Color(0xFF6B655B),
              type: BottomNavigationBarType.fixed,
              items: const [
                BottomNavigationBarItem(
                  icon: Icon(Icons.home_outlined),
                  activeIcon: Icon(Icons.home_rounded),
                  label: 'Inicio',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.menu_book_outlined),
                  activeIcon: Icon(Icons.menu_book_rounded),
                  label: 'Biblia',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.calendar_month_outlined),
                  activeIcon: Icon(Icons.calendar_month_rounded),
                  label: 'Calendario',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.bookmark_border_rounded),
                  activeIcon: Icon(Icons.bookmark_added_rounded),
                  label: 'Relicario',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.forum_outlined),
                  activeIcon: Icon(Icons.forum_rounded),
                  label: 'Comunidad',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.person_outline_rounded),
                  activeIcon: Icon(Icons.person_rounded),
                  label: 'Perfil',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHomeDashboard(BuildContext context) {
    final liturgicalDay = ref.watch(currentLiturgicalDayProvider);
    final bookmarkAsync = ref.watch(bookmarkProvider);
    final profileAsync = ref.watch(userProfileProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final sage = isDark ? AppTheme.sageAccent : AppTheme.lightSage;
    final secondaryText = isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. ENCABEZADO VERBUM
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 10,
                          runSpacing: 4,
                          children: [
                            Text(
                              'VERBUM',
                              style: AppTheme.scriptureStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                height: 1.15,
                                color: gold,
                              ).copyWith(letterSpacing: 3.0),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: sage.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                '2.0',
                                style: AppTheme.uiStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: sage,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        profileAsync.maybeWhen(
                          data: (p) => Text(
                            'La Palabra permanece · ${p.nombre}',
                            style: AppTheme.uiStyle(
                              fontSize: 13,
                              color: secondaryText,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          orElse: () => Text(
                            'La Palabra permanece. La comunidad la sostiene.',
                            style: AppTheme.uiStyle(
                              fontSize: 12.5,
                              color: secondaryText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Wrap(
                    spacing: 6,
                    children: [
                      IconButton.filledTonal(
                        icon: Icon(
                          isDark
                              ? Icons.light_mode_rounded
                              : Icons.dark_mode_rounded,
                        ),
                        onPressed: () => _toggleThemeMode(isDark),
                        tooltip: isDark
                            ? 'Cambiar a modo claro'
                            : 'Cambiar a modo oscuro',
                      ),
                      IconButton.filledTonal(
                        icon: const Icon(Icons.search_rounded),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const SearchScreen(),
                            ),
                          );
                        },
                        tooltip: 'Buscar en la Sagrada Escritura',
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),

              if (_invalidDeepLinkNotice != null) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: gold.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: gold.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline_rounded, size: 18, color: gold),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _invalidDeepLinkNotice!,
                          style: AppTheme.uiStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: isDark ? AppTheme.ivoryText : AppTheme.lightInk,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cerrar aviso',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            setState(() => _invalidDeepLinkNotice = null),
                        icon: Icon(Icons.close_rounded, size: 16, color: gold),
                      ),
                    ],
                  ),
                ),
              ],

              // 2. GUÍA BÍBLICA PARA TU DÍA (sección protagonista unificada)
              DailyWordCard(
                onReadInContext: _openDailyWordInContext,
                onSaveToRelicario: _saveDailyWordToRelicario,
                onShare: _shareDailyWord,
              ),
              const SizedBox(height: 18),

              // 3. CONTINUAR LECTURA
              bookmarkAsync.when(
                loading: () => const SizedBox.shrink(),
                error: (_, _) => const SizedBox.shrink(),
                data: (bm) {
                  return ContinueReadingCard(
                    bookmark: bm,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ContinuousReaderScreen(
                            initialBookId: bm?.libroId ?? 1,
                            initialChapter: bm?.capitulo ?? 1,
                            initialVerse: bm?.versiculo ?? 1,
                          ),
                        ),
                      );
                    },
                    onResetToZero: () async {
                      final zeroBookmark = Bookmark(
                        perfilId: 1,
                        libroId: 1,
                        capitulo: 1,
                        versiculo: 1,
                        modo: 'continuo',
                        fechaActualizacion: DateTime.now(),
                        libroNombre: 'Génesis',
                        libroAbreviatura: 'Gn',
                      );
                      await ref
                          .read(profileRepositoryProvider)
                          .saveBookmark(zeroBookmark);
                      ref.invalidate(bookmarkProvider);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Lectura continua reiniciada en Génesis 1:1',
                            ),
                          ),
                        );
                      }
                    },
                  );
                },
              ),
              const SizedBox(height: 18),

              // 4. CALENDARIO LITÚRGICO COMPLEMENTARIO
              TodayLiturgicalCard(
                day: liturgicalDay,
                onOpenCalendar: () => _setTab(2),
                onOpenReading: (reference) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SearchScreen(initialQuery: reference),
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),

              // 5. PALABRA DE VIDA (tarjeta final permanente)
              _WordOfLifeCard(isDark: isDark),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tarjeta final permanente «PALABRA DE VIDA» (Salmos 119:105 RVR09).
class _WordOfLifeCard extends StatelessWidget {
  final bool isDark;

  const _WordOfLifeCard({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final surface = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final textColor = isDark ? AppTheme.ivoryText : AppTheme.lightInk;

    return Semantics(
      container: true,
      label: 'Palabra de vida. Salmos 119:105',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: gold.withValues(alpha: isDark ? 0.3 : 0.36),
              width: 1.1,
            ),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: FloralBotanicalBackground(
                  isDark: isDark,
                  intensity: 0.55,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 20,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PALABRA DE VIDA',
                      style: AppTheme.uiStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                        color: gold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '«Lámpara es a mis pies tu palabra, y lumbrera a mi camino».',
                      style: AppTheme.scriptureStyle(
                        fontSize: 18,
                        height: 1.6,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '— Salmos 119:105 (RVR09)',
                      style: AppTheme.uiStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: gold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
