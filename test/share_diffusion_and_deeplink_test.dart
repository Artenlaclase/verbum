import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/config/app_config.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/services/share_service.dart';
import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/core/utils/passage_deep_link.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/daily_word/data/daily_word_service.dart';
import 'package:verbum/features/daily_word/presentation/share_scripture_card_sheet.dart';
import 'package:verbum/features/home/presentation/home_screen.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/bookmark.dart';
import 'package:verbum/features/profile/models/user_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Verbum 2.0 — Difusión de contenido compartido y enlaces directos', () {
    test('AppConfig centraliza la URL pública oficial y nunca emite localhost ni datos privados', () {
      expect(AppConfig.publicBaseUrl, equals('https://verbum-v1.vercel.app/'));
      expect(AppConfig.publicDisplayHost, equals('verbum-v1.vercel.app'));
      expect(AppConfig.shareBrandLine, equals('VERBUM — La Palabra permanece.'));

      final baseOnly = AppConfig.buildPassageDeepLink();
      expect(baseOnly, equals('https://verbum-v1.vercel.app/'));

      final invalid = AppConfig.buildPassageDeepLink(bookId: 99, chapter: 1);
      expect(invalid, equals('https://verbum-v1.vercel.app/'));

      final direct = AppConfig.buildPassageDeepLink(
        bookId: 19,
        chapter: 23,
        verse: 4,
        edition: 'RVR09',
      );
      expect(
        direct,
        equals('https://verbum-v1.vercel.app/?libro=19&cap=23&ver=4&ed=RVR09'),
      );
      expect(direct.contains('localhost'), isFalse);
      expect(direct.contains('127.0.0.1'), isFalse);
    });

    test('ShareService.formatSharedPassage incluye texto, referencia, edición, marca y enlace público', () {
      final generic = ShareService.formatSharedPassage(
        reference: 'Salmos 119:105',
        text: 'Lámpara es a mis pies tu palabra, y lumbrera á mi camino.',
      );
      expect(generic, contains('«Lámpara es a mis pies tu palabra, y lumbrera á mi camino.»'));
      expect(generic, contains('— Salmos 119:105 (RVR09)'));
      expect(generic, contains('VERBUM — La Palabra permanece.'));
      expect(generic, contains('https://verbum-v1.vercel.app/'));
      expect(generic.contains('localhost'), isFalse);

      final withDeepLink = ShareService.formatSharedPassage(
        reference: 'Salmos 23:4',
        text: 'Aunque ande en valle de sombra de muerte, no temeré mal alguno.',
        version: 'RVR09',
        bookId: 19,
        chapter: 23,
        verse: 4,
      );
      expect(
        withDeepLink,
        contains('https://verbum-v1.vercel.app/?libro=19&cap=23&ver=4&ed=RVR09'),
      );
      expect(withDeepLink.contains('localhost'), isFalse);
    });

    test('PassageDeepLink parsea enlaces directos válidos (query y fragmento) y rechaza inválidos', () {
      final parsed = PassageDeepLink.tryParse(
        Uri.parse('https://verbum-v1.vercel.app/?libro=19&cap=23&ver=4&ed=RVR09'),
      );
      expect(parsed, isNotNull);
      expect(parsed!.bookId, equals(19));
      expect(parsed.chapter, equals(23));
      expect(parsed.verse, equals(4));
      expect(parsed.edition, equals('RVR09'));

      final parsedHash = PassageDeepLink.tryParse(
        Uri.parse('https://verbum-v1.vercel.app/#/?libro=43&cap=3&ver=16'),
      );
      expect(parsedHash, isNotNull);
      expect(parsedHash!.bookId, equals(43));
      expect(parsedHash.chapter, equals(3));
      expect(parsedHash.verse, equals(16));

      expect(
        PassageDeepLink.tryParse(Uri.parse('https://verbum-v1.vercel.app/')),
        isNull,
      );
      expect(
        PassageDeepLink.tryParse(
          Uri.parse('https://verbum-v1.vercel.app/?libro=0&cap=1'),
        ),
        isNull,
      );
      expect(
        PassageDeepLink.tryParse(
          Uri.parse('https://verbum-v1.vercel.app/?libro=67&cap=1'),
        ),
        isNull,
      );
      expect(
        PassageDeepLink.tryParse(
          Uri.parse('https://verbum-v1.vercel.app/?libro=abc&cap=1'),
        ),
        isNull,
      );
    });

    testWidgets(
      'Tarjeta bíblica PNG muestra dirección web y marca en ambos estilos (oscuro y marfil) y ofrece Compartir PNG',
      (tester) async {
        final service = DailyWordService(bibleRepository: BibleRepository());
        final passage = (await tester.runAsync(
          () => service.getDailyPassage(date: DateTime(2026, 12, 9)),
        ))!;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () => showShareScriptureCardSheet(
                      context: ctx,
                      passage: passage,
                    ),
                    child: const Text('Abrir tarjeta'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir tarjeta'));
        await tester.pumpAndSettle();

        // Estilo oscuro: dirección web y marca dentro del RepaintBoundary exportable
        final boundaryFinder = find.byType(RepaintBoundary);
        expect(boundaryFinder, findsWidgets);
        expect(find.text(AppConfig.publicDisplayHost), findsOneWidget);
        expect(find.text(AppConfig.shareBrandLine), findsOneWidget);
        expect(find.text('Compartir PNG'), findsOneWidget);
        expect(find.text('Copiar texto'), findsOneWidget);

        // Estilo marfil: también incluye dirección web y marca
        await tester.tap(find.text('Estilo marfil'));
        await tester.pumpAndSettle();
        expect(find.text(AppConfig.publicDisplayHost), findsOneWidget);
        expect(find.text(AppConfig.shareBrandLine), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Enlace directo (?libro=19&cap=23&ver=4&ed=RVR09) abre automáticamente ChapterReaderScreen en Salmos 23',
      (tester) async {
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeProfile = UserProfile(
          id: 1,
          nombre: 'Lector QA',
          avatar: '📖',
          fechaCreacion: DateTime(2026, 1, 1),
        );
        final fakeBookmark = Bookmark(
          perfilId: 1,
          libroId: 1,
          capitulo: 1,
          versiculo: 1,
          modo: 'continuo',
          fechaActualizacion: DateTime(2026, 12, 9),
          libroNombre: 'Génesis',
          libroAbreviatura: 'Gn',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              profileRepositoryProvider.overrideWithValue(
                ProfileRepository(isAuthenticatedOverride: false),
              ),
              allNotesProvider.overrideWith((ref) async => const []),
              userProfileProvider.overrideWith((ref) async => fakeProfile),
              bookmarkProvider.overrideWith((ref) async => fakeBookmark),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: HomeScreen(
                initialDeepLinkUri: Uri.parse(
                  'https://verbum-v1.vercel.app/?libro=19&cap=23&ver=4&ed=RVR09',
                ),
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(ChapterReaderScreen), findsOneWidget);
        final reader = tester.widget<ChapterReaderScreen>(
          find.byType(ChapterReaderScreen),
        );
        expect(reader.book.id, equals(19));
        expect(reader.chapter, equals(23));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
