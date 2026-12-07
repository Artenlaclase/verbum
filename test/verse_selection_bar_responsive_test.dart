import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/features/bible/models/bible_verse.dart';
import 'package:verbum/features/bible/presentation/widgets/passage_range_helper.dart';

VerseRangeSelection _buildPsalm23Selection() {
  final verses = List<BibleVerse>.generate(
    6,
    (index) => BibleVerse(
      id: 19023001 + index,
      libroId: 19,
      capitulo: 23,
      numero: index + 1,
      texto: 'Versículo ${index + 1} del Salmo 23.',
      libroNombre: 'Salmos',
      libroAbreviatura: 'Sal',
    ),
  );
  return VerseRangeSelection.build(
    availableVerses: verses,
    anchor: verses.first,
    target: verses.last,
  )!;
}

void main() {
  final selection = _buildPsalm23Selection();
  const widths = <double>[320, 375, 768, 1440];
  const scales = <double>[1.0, 1.5];

  group('VerseSelectionBar - Diseño responsive y cero RenderFlex overflow', () {
    for (final width in widths) {
      for (final scale in scales) {
        testWidgets(
          'Ancho ${width.toInt()}px con textScaler ${scale}x sin overflow y controles completamente visibles',
          (tester) async {
            final errors = <FlutterErrorDetails>[];
            final prevOnError = FlutterError.onError;
            FlutterError.onError = (details) {
              errors.add(details);
            };
            addTearDown(() => FlutterError.onError = prevOnError);

            tester.view.physicalSize = Size(width, 800);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            int saveCalls = 0;
            int cancelCalls = 0;

            await tester.pumpWidget(
              MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 800),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Scaffold(
                    body: const SizedBox.expand(),
                    bottomNavigationBar: VerseSelectionBar(
                      selection: selection,
                      onSave: () => saveCalls++,
                      onCancel: () => cancelCalls++,
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            // 1. Cero RenderFlex overflow ni errores de layout
            expect(tester.takeException(), isNull);
            expect(errors, isEmpty);

            // 2. Todos los textos y botones están presentes y dentro del ancho del viewport
            final refFinder = find.text('Sal 23:1-6');
            final hintFinder = find.text(
              '6 versículos · Toca otro versículo para ajustar el rango',
            );
            final cancelFinder = find.text('Cancelar');
            final saveFinder = find.text('Guardar pasaje');

            expect(refFinder, findsOneWidget);
            expect(hintFinder, findsOneWidget);
            expect(cancelFinder, findsOneWidget);
            expect(saveFinder, findsOneWidget);

            for (final finder in [refFinder, hintFinder, cancelFinder, saveFinder]) {
              final rect = tester.getRect(finder);
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(width + 0.5));
              expect(rect.width, greaterThan(0));
              expect(rect.height, greaterThan(0));
            }

            // 3. En pantallas estrechas (< 600px) o texto ampliado (> 1.2x),
            // los botones se distribuyen verticalmente debajo de las instrucciones
            if (width < 600 || scale > 1.2) {
              final hintRect = tester.getRect(hintFinder);
              final saveRect = tester.getRect(saveFinder);
              expect(saveRect.top, greaterThanOrEqualTo(hintRect.bottom - 1));
            }

            // 4. Ambos botones responden al toque sin quedar tapados ni fuera de pantalla
            await tester.tap(saveFinder);
            await tester.pump();
            await tester.tap(cancelFinder);
            await tester.pump();

            expect(saveCalls, equals(1));
            expect(cancelCalls, equals(1));
          },
        );
      }
    }
  });
}
