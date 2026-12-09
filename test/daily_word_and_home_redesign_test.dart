import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/daily_word/data/daily_word_service.dart';
import 'package:verbum/features/daily_word/models/daily_word.dart';
import 'package:verbum/features/daily_word/presentation/daily_word_card.dart';
import 'package:verbum/features/daily_word/presentation/floral_botanical_artwork.dart';
import 'package:verbum/features/daily_word/presentation/share_scripture_card_sheet.dart';
import 'package:verbum/features/home/presentation/home_screen.dart';
import 'package:verbum/features/home/presentation/widgets/continue_reading_card.dart';
import 'package:verbum/features/home/presentation/widgets/today_liturgical_card.dart';
import 'package:verbum/features/profile/models/bookmark.dart';
import 'package:verbum/features/profile/models/user_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Etapa 2.9 (Bloque 5B) - Diseño claro/oscuro, 120 pasajes e Inicio unificado', () {
    test('AppTheme expone ambos modos (claro marfil/dorado y oscuro carbón/dorado) con fuentes 100% offline', () {
      // Paleta oscura oficial
      expect(AppTheme.darkBg, equals(const Color(0xFF101113)));
      expect(AppTheme.darkSurface, equals(const Color(0xFF1B1B1E)));
      expect(AppTheme.primaryGold, equals(const Color(0xFFD8B451)));
      expect(AppTheme.ivoryText, equals(const Color(0xFFF6F1E5)));
      expect(AppTheme.sageAccent, equals(const Color(0xFF849B88)));

      // Paleta clara oficial (marfil, blanco cálido y dorado)
      expect(AppTheme.lightBg, equals(const Color(0xFFF6F1E5)));
      expect(AppTheme.lightSurface, equals(const Color(0xFFFFFDF8)));
      expect(AppTheme.lightGold, equals(const Color(0xFFB68D2C)));

      final dark = AppTheme.darkTheme;
      expect(dark.brightness, equals(Brightness.dark));
      expect(dark.scaffoldBackgroundColor, equals(const Color(0xFF101113)));
      expect(dark.colorScheme.surface, equals(const Color(0xFF1B1B1E)));
      expect(dark.colorScheme.primary, equals(const Color(0xFFD8B451)));
      expect(dark.colorScheme.secondary, equals(const Color(0xFF849B88)));
      expect(dark.colorScheme.onSurface, equals(const Color(0xFFF6F1E5)));

      final light = AppTheme.lightTheme;
      expect(light.brightness, equals(Brightness.light));
      expect(light.scaffoldBackgroundColor, equals(const Color(0xFFF6F1E5)));
      expect(light.colorScheme.surface, equals(const Color(0xFFFFFDF8)));
      expect(light.colorScheme.primary, equals(const Color(0xFFB68D2C)));

      // Tipografía serif y sans-serif offline (sin descargas externas)
      final scripture = AppTheme.scriptureStyle();
      final ui = AppTheme.uiStyle();
      expect(scripture.fontFamily, equals(AppTheme.serifFontFamily));
      expect(scripture.fontFamilyFallback, isNotEmpty);
      expect(ui.fontFamily, equals(AppTheme.sansFontFamily));
      expect(ui.fontFamilyFallback, isNotEmpty);
    });

    test(
      'Catálogo de 120 pasajes cubre exactamente 5 temas (24 c/u) y resuelve texto real RVR09',
      () async {
        final service = DailyWordService(bibleRepository: BibleRepository());

        // Exactamente 5 temas con etiquetas oficiales
        expect(DailyWordTheme.values.length, equals(5));
        expect(
          DailyWordTheme.values.map((t) => t.label).toList(),
          equals([
            'Amor',
            'Dinero y trabajo',
            'Salud',
            'Amistad y armonía',
            'Paz',
          ]),
        );

        // Exactamente 120 pasajes únicos (24 por tema)
        expect(DailyWordService.catalog.length, equals(120));
        final ids = DailyWordService.catalog.map((e) => e.id).toSet();
        expect(ids.length, equals(120));
        for (final t in DailyWordTheme.values) {
          expect(service.entriesForTheme(t).length, equals(24));
        }

        // Todos los 120 pasajes resuelven texto real del corpus assets/bible/books/*.json
        for (final entry in DailyWordService.catalog) {
          final passage = await service.resolveEntry(
            entry,
            date: DateTime(2026, 12, 9),
          );
          expect(
            passage.verses,
            isNotEmpty,
            reason: 'Falta versículo real en corpus para ${entry.id} (${entry.reference})',
          );
          expect(
            passage.text.trim(),
            isNotEmpty,
            reason: 'Texto vacío para ${entry.id} (${entry.reference})',
          );
          final saved = passage.toSavedPassage();
          expect(saved.schemaVersion, equals(2));
          expect(saved.editionCode, equals('RVR09'));
          expect(saved.verseKeys, isNotNull);
          expect(saved.verseKeys, isNotEmpty);
        }
      },
    );

    test(
      'Pasaje diario es estable en la misma fecha, rota al cambiar de día y «Al azar» evita repetición inmediata',
      () {
        final service = DailyWordService(bibleRepository: BibleRepository());
        final day1Morning = service.entryForDate(DateTime(2026, 12, 9, 8, 0));
        final day1Night = service.entryForDate(DateTime(2026, 12, 9, 23, 59));
        final day2 = service.entryForDate(DateTime(2026, 12, 10, 8, 0));

        expect(day1Morning.id, equals(day1Night.id));
        expect(day2.id, isNot(equals(day1Morning.id)));

        final rng = Random(42);
        final randomPick = service.randomEntry(
          excludeId: day1Morning.id,
          random: rng,
        );
        expect(randomPick.id, isNot(equals(day1Morning.id)));

        final saludPick = service.randomEntry(
          theme: DailyWordTheme.salud,
          random: rng,
        );
        expect(saludPick.theme, equals(DailyWordTheme.salud));
      },
    );

    testWidgets(
      'DailyWordCard (floral, 5 temas + Al azar, Leer/Guardar/Compartir) y tarjeta de compartir funcionan sin overflow en claro y oscuro',
      (tester) async {
        DailyWordPassage? readInContextPassage;
        DailyWordPassage? savedPassage;
        DailyWordPassage? sharedPassage;
        bool continuedReading = false;

        Future<void> pumpAtSize(
          Size size,
          double textScale, {
          required ThemeData theme,
        }) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: Scaffold(
                    body: Builder(
                      builder: (ctx) => SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            DailyWordCard(
                              initialDate: DateTime(2026, 12, 9),
                              onReadInContext: (p) => readInContextPassage = p,
                              onSaveToRelicario: (p) async => savedPassage = p,
                              onShare: (p) {
                                sharedPassage = p;
                                showShareScriptureCardSheet(
                                  context: ctx,
                                  passage: p,
                                );
                              },
                            ),
                            const SizedBox(height: 16),
                            ContinueReadingCard(
                              bookmark: Bookmark(
                                perfilId: 1,
                                libroId: 19,
                                capitulo: 23,
                                versiculo: 4,
                                modo: 'continuo',
                                fechaActualizacion: DateTime(2026, 12, 9),
                                libroNombre: 'Salmos',
                                libroAbreviatura: 'Sal',
                              ),
                              onTap: () => continuedReading = true,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
        }

        // 1. Modo oscuro en 320px x 1.5x -> 0 overflow, sin chips visibles, solo control compacto Temas y 3 acciones
        await pumpAtSize(const Size(320, 900), 1.5, theme: AppTheme.darkTheme);
        expect(tester.takeException(), isNull);
        expect(find.text('GUÍA BÍBLICA PARA TU DÍA'), findsOneWidget);
        expect(find.byType(FloralBotanicalBackground), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(DailyWordCard),
            matching: find.byType(ChoiceChip),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(DailyWordCard),
            matching: find.byType(ActionChip),
          ),
          findsNothing,
        );
        expect(find.text('Temas'), findsOneWidget);
        expect(find.text('Leer'), findsOneWidget);
        expect(find.text('Guardar'), findsOneWidget);
        expect(find.text('Compartir'), findsOneWidget);

        // 2. Modo claro en 320px x 1.5x -> 0 overflow
        await pumpAtSize(const Size(320, 900), 1.5, theme: AppTheme.lightTheme);
        expect(tester.takeException(), isNull);
        expect(find.text('GUÍA BÍBLICA PARA TU DÍA'), findsOneWidget);

        // 3. Desktop 1440px -> acciones Leer, Guardar, Compartir y menú desplegable Temas (5 temas + Al azar)
        await pumpAtSize(const Size(1440, 900), 1.0, theme: AppTheme.darkTheme);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Leer'));
        await tester.pump();
        expect(readInContextPassage, isNotNull);
        expect(readInContextPassage!.text, isNotEmpty);

        await tester.tap(find.text('Guardar'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(savedPassage, isNotNull);
        expect(savedPassage!.reference, equals(readInContextPassage!.reference));

        await tester.tap(find.text('Compartir'));
        await tester.pumpAndSettle();
        expect(sharedPassage, isNotNull);
        expect(find.text('Tarjeta bíblica para compartir'), findsOneWidget);
        expect(find.text('Estilo marfil'), findsOneWidget);
        await tester.tap(find.text('Estilo marfil'));
        await tester.pump();
        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();

        // Abrir menú compacto «Temas» y comprobar exactamente los 5 temas + Al azar
        await tester.tap(find.text('Temas'));
        await tester.pumpAndSettle();
        for (final t in DailyWordTheme.values) {
          expect(find.text(t.label), findsOneWidget);
        }
        expect(find.text('Al azar'), findsOneWidget);

        // Seleccionar un tema desde el menú
        await tester.tap(find.text('Dinero y trabajo'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Dinero y trabajo · Toca para volver a hoy'), findsOneWidget);

        // Seleccionar «Al azar» desde el menú
        await tester.tap(find.text('Temas'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Al azar'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Al azar · '), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Continuar lectura en Sal 23:4'));
        await tester.pump();
        expect(continuedReading, isTrue);
      },
    );

    testWidgets(
      'HomeScreen respeta el orden definitivo de las 5 secciones, incluye PALABRA DE VIDA permanente y alterna claro/oscuro sin overflow',
      (tester) async {
        tester.view.physicalSize = const Size(390, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeProfile = UserProfile(
          id: 1,
          nombre: 'Peregrino QA',
          avatar: '📖',
          fechaCreacion: DateTime(2026, 1, 1),
        );
        final fakeBookmark = Bookmark(
          perfilId: 1,
          libroId: 19,
          capitulo: 23,
          versiculo: 1,
          modo: 'continuo',
          fechaActualizacion: DateTime(2026, 12, 9),
          libroNombre: 'Salmos',
          libroAbreviatura: 'Sal',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userProfileProvider.overrideWith((ref) async => fakeProfile),
              bookmarkProvider.overrideWith((ref) async => fakeBookmark),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                final mode = ref.watch(themeModeStateProvider);
                return MaterialApp(
                  theme: AppTheme.lightTheme,
                  darkTheme: AppTheme.darkTheme,
                  themeMode: mode,
                  home: const HomeScreen(),
                );
              },
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(tester.takeException(), isNull);

        // Verificar presencia y orden vertical exacto de las 5 secciones:
        // 1. Encabezado Verbum
        // 2. Guía bíblica para tu día
        // 3. Continuar lectura
        // 4. Calendario litúrgico complementario
        // 5. Palabra de vida (Salmos 119:105 RVR09)
        final headerFinder = find.text('VERBUM');
        final guideFinder = find.byType(DailyWordCard);
        final continueFinder = find.byType(ContinueReadingCard);
        final liturgicalFinder = find.byType(TodayLiturgicalCard);
        final wordOfLifeFinder = find.text('PALABRA DE VIDA');

        expect(headerFinder, findsOneWidget);
        expect(guideFinder, findsOneWidget);
        expect(continueFinder, findsOneWidget);
        expect(liturgicalFinder, findsOneWidget);
        expect(wordOfLifeFinder, findsOneWidget);
        expect(
          find.text('«Lámpara es a mis pies tu palabra, y lumbrera a mi camino».'),
          findsOneWidget,
        );
        expect(find.text('— Salmos 119:105 (RVR09)'), findsOneWidget);

        final y1 = tester.getTopLeft(headerFinder).dy;
        final y2 = tester.getTopLeft(guideFinder).dy;
        final y3 = tester.getTopLeft(continueFinder).dy;
        final y4 = tester.getTopLeft(liturgicalFinder).dy;
        final y5 = tester.getTopLeft(wordOfLifeFinder).dy;
        expect(y1, lessThan(y2));
        expect(y2, lessThan(y3));
        expect(y3, lessThan(y4));
        expect(y4, lessThan(y5));

        // Verificar cambio rápido a modo claro y regreso a oscuro
        await tester.tap(find.byTooltip('Cambiar a modo claro'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byTooltip('Cambiar a modo oscuro'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
