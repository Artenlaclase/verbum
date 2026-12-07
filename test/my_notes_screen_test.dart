import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/providers/auth_providers.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';
import 'package:verbum/features/profile/presentation/my_notes_screen.dart';

class _FakeAllNotesRepo extends ProfileRepository {
  final List<UserNote> notes;
  final List<String> updatedIds = [];
  final List<String> deletedIds = [];

  _FakeAllNotesRepo(this.notes);

  @override
  Future<List<UserNote>> getAllNotes() async => List.unmodifiable(notes);

  @override
  Future<void> updateNote({
    required String remoteId,
    required VerseIdentity identity,
    required String contenido,
  }) async {
    updatedIds.add(remoteId);
    final idx = notes.indexWhere((n) => n.remoteId == remoteId);
    if (idx >= 0) {
      final old = notes[idx];
      notes[idx] = UserNote.withIdentity(
        remoteId: old.remoteId,
        identity: identity,
        contenido: contenido,
        fechaCreacion: old.fechaCreacion,
        fechaModificacion: DateTime.now(),
      );
    }
  }

  @override
  Future<void> deleteNote({
    required String remoteId,
    required VerseIdentity identity,
  }) async {
    deletedIds.add(remoteId);
    notes.removeWhere((n) => n.remoteId == remoteId);
  }

  @override
  Future<List<UserHighlight>> getHighlightsForChapter(
    int libroId,
    int capitulo,
  ) async =>
      const [];

  @override
  Future<void> logReading({
    required int libroId,
    required int capitulo,
    int? versiculoInicio,
    int? versiculoFin,
  }) async {}
}

void main() {
  final now = DateTime.utc(2026, 12, 7, 0, 30, 0);
  final psalm101v7 = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 19,
    capitulo: 101,
    versiculo: 7,
  );
  final prov1v7 = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 20,
    capitulo: 1,
    versiculo: 7,
  );

  List<UserNote> buildSampleNotes() => [
        UserNote.withIdentity(
          remoteId: 'note_psalm_101_7',
          identity: psalm101v7,
          contenido: 'Los que realizan fraudes no entran.',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
        UserNote.withIdentity(
          remoteId: 'note_prov_1_7',
          identity: prov1v7,
          contenido: 'Los insensatos desprecian la sabiduría y la enseñanza.',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
        UserNote(
          id: 99,
          remoteId: 'note_legacy_ambig',
          versiculoId: 2001001,
          contenido: 'Apunte histórico ambiguo sin asignar.',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
      ];

  group('MyNotesScreen / MyNotesListView', () {
    testWidgets('Muestra referencias separadas, edición, fecha y etiqueta «Pendiente de revisión» en históricos ambiguos', (tester) async {
      final repo = _FakeAllNotesRepo(buildSampleNotes());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(home: MyNotesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mis notas'), findsOneWidget);
      expect(find.text('Salmos 101:7'), findsOneWidget);
      expect(find.text('Proverbios 1:7'), findsOneWidget);
      expect(find.text('RVR09'), findsNWidgets(2));
      expect(find.text('Los que realizan fraudes no entran.'), findsOneWidget);
      expect(find.text('Los insensatos desprecian la sabiduría y la enseñanza.'), findsOneWidget);

      // Registro histórico ambiguo visible y claramente identificado
      expect(find.text('Pendiente de revisión'), findsOneWidget);
      expect(find.text('Apunte histórico ambiguo sin asignar.'), findsOneWidget);
      // Solo las 2 notas con identidad canónica ofrecen 'Abrir versículo', editar y eliminar
      expect(find.text('Abrir versículo'), findsNWidgets(2));
      expect(find.byTooltip('Editar nota'), findsNWidgets(2));
      expect(find.byTooltip('Eliminar nota'), findsNWidgets(2));
    });

    testWidgets('Permite buscar por referencia o contenido', (tester) async {
      final repo = _FakeAllNotesRepo(buildSampleNotes());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(home: MyNotesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Proverbios');
      await tester.pumpAndSettle();

      expect(find.text('Proverbios 1:7'), findsOneWidget);
      expect(find.text('Salmos 101:7'), findsNothing);
    });

    testWidgets('Permite editar y eliminar una nota con confirmación preservando las demás y las ambiguas', (tester) async {
      final repo = _FakeAllNotesRepo(buildSampleNotes());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(home: MyNotesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Editar la primera nota (Salmos 101:7)
      await tester.tap(find.byTooltip('Editar nota').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
        'Nota editada desde Mis notas',
      );
      await tester.tap(find.text('Guardar cambios'));
      await tester.pumpAndSettle();

      expect(repo.updatedIds, equals(['note_psalm_101_7']));
      expect(find.text('Nota editada desde Mis notas'), findsOneWidget);

      // Eliminar la primera nota con confirmación
      await tester.tap(find.byTooltip('Eliminar nota').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(repo.deletedIds, equals(['note_psalm_101_7']));
      expect(find.text('Nota editada desde Mis notas'), findsNothing);
      expect(find.text('Proverbios 1:7'), findsOneWidget);
      expect(find.text('Pendiente de revisión'), findsOneWidget);
    });

    testWidgets('Abrir versículo navega directamente al ChapterReaderScreen de Salmos 101', (tester) async {
      final repo = _FakeAllNotesRepo([buildSampleNotes().first]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(home: MyNotesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Abrir versículo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(ChapterReaderScreen), findsOneWidget);
      expect(find.textContaining('Salmos 101'), findsWidgets);
    });
  });
}
