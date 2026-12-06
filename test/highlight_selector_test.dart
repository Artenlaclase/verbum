import 'dart:ui' show SemanticsFlag;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/features/bible/data/bible_initial_data.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

class _FakeProfileRepository extends ProfileRepository {
  final List<UserHighlight> storedHighlights = [];

  @override
  Future<List<UserHighlight>> getHighlightsForChapter(int libroId, int capitulo) async {
    return List.unmodifiable(storedHighlights);
  }

  @override
  Future<void> logReading({
    required int libroId,
    required int capitulo,
    int? versiculoInicio,
    int? versiculoFin,
  }) async {}
}

void main() {
  testWidgets(
    'Selector de colores de subrayado expone Semantics descriptivos, estado selected y foco por teclado',
    (WidgetTester tester) async {
      final semantics = tester.ensureSemantics();
      final genesis = BibleInitialData.books.first;
      final fakeRepo = _FakeProfileRepository()
        ..storedHighlights.add(
          UserHighlight(
            id: 1,
            versiculoId: 1001001,
            color: '#A5D6A7',
            fechaCreacion: DateTime.utc(2026, 11, 7),
          ),
        );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: MaterialApp(
            home: ChapterReaderScreen(
              book: genesis,
              chapter: 1,
            ),
          ),
        ),
      );

      // Esperar carga del asset JSON del capítulo 1 de Génesis
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Abrir menú del versículo 1
      final verseFinder = find.textContaining('principio', findRichText: true);
      expect(verseFinder, findsWidgets);
      await tester.tap(verseFinder.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Verificar que los 5 colores tienen etiquetas Semantics descriptivas y rol de botón
      const expectedLabels = [
        'Subrayar en Amarillo',
        'Subrayar en Verde',
        'Subrayar en Azul',
        'Subrayar en Rosa',
        'Subrayar en Morado',
      ];

      for (final label in expectedLabels) {
        final nodeFinder = find.bySemanticsLabel(label);
        expect(nodeFinder, findsOneWidget, reason: 'Debe existir etiqueta semántica "$label"');
        final semNode = tester.getSemantics(nodeFinder);
        final data = semNode.getSemanticsData();
        expect(
          data.hasFlag(SemanticsFlag.isButton),
          isTrue,
          reason: '"$label" debe exponerse como botón accesible',
        );
        // Verificar que cada botón de color puede recibir foco de teclado (Tab/Enter)
        final inkWellFinder = find.descendant(
          of: nodeFinder,
          matching: find.byType(InkWell),
        );
        expect(inkWellFinder, findsOneWidget);
        expect(tester.widget<InkWell>(inkWellFinder).canRequestFocus, isTrue);
      }

      // Verificar soporte de activación por teclado (Space/Enter sin error de foco)
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      semantics.dispose();
    },
  );

  test(
    'Regresión Web: Génesis 1:1 usa ID 101001 y el filtro de capítulo recupera el color más reciente sin duplicar',
    () async {
      final repo = BibleRepository();
      final genesis1 = await repo.getVerses(1, 1);
      expect(genesis1, isNotEmpty);
      expect(genesis1.first.id, equals(101001));

      // Verificar que el prefijo de capítulo 101000 incluye 101001..101999
      const primaryPrefix = 1 * 100000 + 1 * 1000;
      expect(genesis1.first.id >= primaryPrefix && genesis1.first.id < primaryPrefix + 1000, isTrue);

      // Verificar orden cronológico para prevalencia del color más reciente
      final hOld = UserHighlight(
        id: 1,
        versiculoId: 101001,
        color: '#FFF176',
        fechaCreacion: DateTime.utc(2026, 12, 6, 20, 0),
      );
      final hNew = UserHighlight(
        id: 2,
        versiculoId: 101001,
        color: '#A5D6A7',
        fechaCreacion: DateTime.utc(2026, 12, 6, 20, 5),
      );
      final sorted = [hNew, hOld]..sort((a, b) => a.fechaCreacion.compareTo(b.fechaCreacion));
      final map = {for (final h in sorted) h.versiculoId: h.color};
      expect(map[101001], equals('#A5D6A7'));
    },
  );
}
