import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/providers/auth_providers.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/bible/models/bible_verse.dart';
import 'package:verbum/features/bible/presentation/widgets/passage_range_helper.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';
import 'package:verbum/features/profile/presentation/saved_passages_screen.dart';
import 'package:verbum/features/profile/presentation/widgets/edit_passage_verses_sheet.dart';

class _FakePsalm23BibleRepo extends BibleRepository {
  static final List<BibleVerse> _psalm23 = [
    BibleVerse(
      id: 19023001,
      libroId: 19,
      capitulo: 23,
      numero: 1,
      texto: 'Salmo de David. JEHOVÁ es mi pastor; nada me faltará.',
      libroNombre: 'Salmos',
      libroAbreviatura: 'Sal',
    ),
    BibleVerse(
      id: 19023002,
      libroId: 19,
      capitulo: 23,
      numero: 2,
      texto: 'En lugares de delicados pastos me hará yacer: junto á aguas de reposo me pastoreará.',
      libroNombre: 'Salmos',
      libroAbreviatura: 'Sal',
    ),
    BibleVerse(
      id: 19023003,
      libroId: 19,
      capitulo: 23,
      numero: 3,
      texto: 'Confortará mi alma; guiaráme por sendas de justicia por amor de su nombre.',
      libroNombre: 'Salmos',
      libroAbreviatura: 'Sal',
    ),
    BibleVerse(
      id: 19023004,
      libroId: 19,
      capitulo: 23,
      numero: 4,
      texto: 'Aunque ande en valle de sombra de muerte, no temeré mal alguno.',
      libroNombre: 'Salmos',
      libroAbreviatura: 'Sal',
    ),
    BibleVerse(
      id: 19023005,
      libroId: 19,
      capitulo: 23,
      numero: 5,
      texto: 'Aderezarás mesa delante de mí, en presencia de mis angustiadores.',
      libroNombre: 'Salmos',
      libroAbreviatura: 'Sal',
    ),
    BibleVerse(
      id: 19023006,
      libroId: 19,
      capitulo: 23,
      numero: 6,
      texto: 'Ciertamente el bien y la misericordia me seguirán todos los días de mi vida.',
      libroNombre: 'Salmos',
      libroAbreviatura: 'Sal',
    ),
  ];

  @override
  Future<List<BibleVerse>> getVerses(int libroId, int capitulo) async {
    if (libroId == 19 && capitulo == 23) return _psalm23;
    return const [];
  }
}

class _FakeEditVersesRepo extends ProfileRepository {
  final List<SavedPassage> _passages;
  final List<SavedPassage> updatedLog = [];
  final List<String?> deletedRemoteIds = [];

  _FakeEditVersesRepo(List<SavedPassage> initial)
      : _passages = List<SavedPassage>.from(initial);

  @override
  Future<List<SavedPassage>> getSavedPassages({
    String? etiqueta,
    String? editionCode,
  }) async =>
      List<SavedPassage>.from(_passages);

  @override
  Future<List<UserNote>> getAllNotes() async => const [];

  @override
  Future<Map<String, dynamic>> getReadingStats() async => {
        'rachaDias': 1,
        'capitulosLeidos': 1,
        'pasajesGuardados': _passages.length,
        'anotaciones': 0,
      };

  @override
  Future<int> updateSavedPassage(SavedPassage updated) async {
    updatedLog.add(updated);
    final idx = _passages.indexWhere((p) => p.remoteId == updated.remoteId);
    if (idx >= 0) {
      _passages[idx] = updated;
    }
    return updated.id ?? 1;
  }

  @override
  Future<void> deleteSavedPassage(int id, {String? remoteId}) async {
    deletedRemoteIds.add(remoteId);
    _passages.removeWhere((p) => p.remoteId == remoteId);
  }
}

SavedPassage _psalm23Group() {
  return SavedPassage(
    id: 10,
    remoteId: 'psg_sal23_group_10c',
    titulo: 'El Buen Pastor',
    referenciaInicio: 'Sal 23:1',
    referenciaFin: 'Sal 23:6',
    libroId: 19,
    capituloInicio: 23,
    versiculoInicio: 1,
    capituloFin: 23,
    versiculoFin: 6,
    textoSnapshot: '1 JEHOVÁ es mi pastor... 6 Ciertamente...',
    etiqueta: 'Paz',
    color: '#2E7D32',
    fechaGuardado: DateTime.utc(2026, 12, 7),
    notas: 'Nota personal del pasaje',
    editionCode: 'RVR09',
    schemaVersion: 2,
    canonicalStartKey: 'RVR09:19:23:1',
    canonicalEndKey: 'RVR09:19:23:6',
  );
}

SavedPassage _proverbs1Single() {
  return SavedPassage(
    id: 11,
    remoteId: 'psg_pr1_single_10c',
    titulo: 'Proverbios 1:1',
    referenciaInicio: 'Pr 1:1',
    libroId: 20,
    capituloInicio: 1,
    versiculoInicio: 1,
    textoSnapshot: 'LOS proverbios de Salomón, hijo de David, rey de Israel:',
    etiqueta: 'Sabiduría',
    color: '#D4AF37',
    fechaGuardado: DateTime.utc(2026, 12, 7),
    editionCode: 'RVR09',
    schemaVersion: 2,
    canonicalStartKey: 'RVR09:20:1:1',
    canonicalEndKey: 'RVR09:20:1:1',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SavedPassagesScreen - Editar versículos de un pasaje agrupado', () {
    testWidgets(
      'Muestra Editar versículos solo en pasajes agrupados, quita Sal 23:3 -> Sal 23:1-2,4-6 y conserva remoteId y metadatos',
      (tester) async {
        final fakeRepo = _FakeEditVersesRepo([
          _psalm23Group(),
          _proverbs1Single(),
        ]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authStateProvider.overrideWith((ref) => const Stream.empty()),
              isAuthenticatedProvider.overrideWithValue(true),
              bibleRepositoryProvider.overrideWithValue(_FakePsalm23BibleRepo()),
              profileRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: const MaterialApp(
              home: SavedPassagesScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Solo el pasaje agrupado (Sal 23:1-6) muestra «Editar versículos»
        expect(find.text('Editar versículos'), findsOneWidget);

        // Abrir editor de versículos
        await tester.tap(find.text('Editar versículos'));
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.textContaining('6 de 6 seleccionados'), findsOneWidget);

        // Desmarcar versículo 3 (Confortará mi alma)
        final v3Tile = find.textContaining('23:3');
        expect(v3Tile, findsOneWidget);
        await tester.tap(v3Tile);
        await tester.pump();

        // Vista previa actualizada en vivo a Sal 23:1-2,4-6
        expect(find.textContaining('Sal 23:1-2,4-6'), findsOneWidget);
        expect(find.textContaining('5 de 6 seleccionados'), findsOneWidget);

        // Guardar cambios
        await tester.tap(find.text('Guardar cambios'));
        await tester.pumpAndSettle();

        expect(fakeRepo.updatedLog.length, equals(1));
        final saved = fakeRepo.updatedLog.first;
        expect(saved.remoteId, equals('psg_sal23_group_10c'));
        expect(saved.titulo, equals('El Buen Pastor'));
        expect(saved.etiqueta, equals('Paz'));
        expect(saved.color, equals('#2E7D32'));
        expect(saved.notas, equals('Nota personal del pasaje'));
        expect(saved.referenciaCompleta, equals('Sal 23:1-2,4-6'));
        expect(saved.verseKeys, equals([
          'RVR09:19:23:1',
          'RVR09:19:23:2',
          'RVR09:19:23:4',
          'RVR09:19:23:5',
          'RVR09:19:23:6',
        ]));

        // La tarjeta del Relicario muestra la referencia actualizada
        expect(find.text('Sal 23:1-2,4-6'), findsOneWidget);
      },
    );

    testWidgets(
      'Cancelar descarta cambios y quitar todos los versículos pide confirmación antes de eliminar el pasaje',
      (tester) async {
        final twoVerses = SavedPassage(
          id: 20,
          remoteId: 'psg_sal23_1_2',
          titulo: 'Dos versículos',
          referenciaInicio: 'Sal 23:1',
          referenciaFin: 'Sal 23:2',
          libroId: 19,
          capituloInicio: 23,
          versiculoInicio: 1,
          capituloFin: 23,
          versiculoFin: 2,
          textoSnapshot: '1 JEHOVÁ... 2 En lugares...',
          etiqueta: 'Paz',
          color: '#2E7D32',
          fechaGuardado: DateTime.utc(2026, 12, 7),
          editionCode: 'RVR09',
          schemaVersion: 2,
          canonicalStartKey: 'RVR09:19:23:1',
          canonicalEndKey: 'RVR09:19:23:2',
          verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:2'],
        );

        final fakeRepo = _FakeEditVersesRepo([twoVerses]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authStateProvider.overrideWith((ref) => const Stream.empty()),
              isAuthenticatedProvider.overrideWithValue(true),
              bibleRepositoryProvider.overrideWithValue(_FakePsalm23BibleRepo()),
              profileRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: const MaterialApp(
              home: SavedPassagesScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Abrir, desmarcar v1 y Cancelar -> no modifica nada
        await tester.tap(find.text('Editar versículos'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pumpAndSettle();

        expect(find.byType(CheckboxListTile), findsNWidgets(2));
        await tester.tap(find.byType(CheckboxListTile).at(0));
        await tester.pump();
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();

        expect(fakeRepo.updatedLog, isEmpty);
        expect(fakeRepo.deletedRemoteIds, isEmpty);

        // 2. Abrir nuevamente, desmarcar ambos (23:1 y 23:2) y pulsar Guardar cambios
        await tester.tap(find.text('Editar versículos'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pumpAndSettle();

        expect(find.byType(CheckboxListTile), findsNWidgets(2));
        await tester.tap(find.byType(CheckboxListTile).at(0));
        await tester.pump();
        await tester.tap(find.byType(CheckboxListTile).at(1));
        await tester.pump();

        expect(find.textContaining('0 de 2 seleccionados'), findsOneWidget);

        await tester.tap(find.text('Guardar cambios'));
        await tester.pumpAndSettle();

        // Muestra diálogo de confirmación
        expect(find.text('¿Eliminar el pasaje completo?'), findsOneWidget);

        // Cancelar diálogo conserva el pasaje
        await tester.tap(find.text('Cancelar').last);
        await tester.pumpAndSettle();
        expect(fakeRepo.deletedRemoteIds, isEmpty);

        // Confirmar eliminación borra el pasaje completo por remoteId
        await tester.tap(find.text('Guardar cambios'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Eliminar pasaje'));
        await tester.pumpAndSettle();

        expect(fakeRepo.deletedRemoteIds, equals(['psg_sal23_1_2']));
      },
    );
  });

  group('EditPassageVersesSheet - Responsive (375, 768, 1440px) sin superposición del aviso Emulator', () {
    for (final width in const <double>[375, 768, 1440]) {
      testWidgets(
        'Ancho ${width.toInt()}px con aviso inferior de Firebase Emulator visible: 0 overflow y botones clickeables',
        (tester) async {
          final errors = <FlutterErrorDetails>[];
          final prevOnError = FlutterError.onError;
          FlutterError.onError = (details) => errors.add(details);
          addTearDown(() => FlutterError.onError = prevOnError);

          const height = 812.0;
          tester.view.physicalSize = Size(width, height);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final bannerHeight = width < 600 ? 48.0 : 32.0;
          final clearance =
              VerseSelectionBar.defaultEmulatorBannerClearance(maxWidth: width);
          final fakeRepo = _FakeEditVersesRepo([_psalm23Group()]);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authStateProvider.overrideWith((ref) => const Stream.empty()),
                isAuthenticatedProvider.overrideWithValue(true),
                profileRepositoryProvider.overrideWithValue(fakeRepo),
              ],
              child: MaterialApp(
                home: Stack(
                  children: [
                    Scaffold(
                      body: Align(
                        alignment: Alignment.bottomCenter,
                        child: Material(
                          child: EditPassageVersesSheet(
                            passage: _psalm23Group(),
                            bottomOverlayInset: clearance,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: bannerHeight,
                      child: const ColoredBox(
                        key: Key('emulator_banner_10c'),
                        color: Color(0xFFFFF3CD),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(tester.takeException(), isNull);
          expect(errors, isEmpty);

          final bannerRect =
              tester.getRect(find.byKey(const Key('emulator_banner_10c')));
          final cancelRect = tester.getRect(find.text('Cancelar'));
          final saveRect = tester.getRect(find.text('Guardar cambios'));

          expect(cancelRect.left, greaterThanOrEqualTo(0));
          expect(cancelRect.right, lessThanOrEqualTo(width + 0.5));
          expect(cancelRect.bottom, lessThanOrEqualTo(bannerRect.top));

          expect(saveRect.left, greaterThanOrEqualTo(0));
          expect(saveRect.right, lessThanOrEqualTo(width + 0.5));
          expect(saveRect.bottom, lessThanOrEqualTo(bannerRect.top));
        },
      );
    }
  });
}
