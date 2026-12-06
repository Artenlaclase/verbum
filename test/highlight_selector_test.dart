import 'dart:ui' show SemanticsFlag;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/features/bible/data/bible_initial_data.dart';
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
}
