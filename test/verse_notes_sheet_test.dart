import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/providers/auth_providers.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/bible/data/bible_initial_data.dart';
import 'package:verbum/features/bible/models/bible_verse.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/bible/presentation/widgets/verse_notes_sheet.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

class _StatefulFakeNotesRepo extends ProfileRepository {
  final Map<String, List<UserNote>> byCanonicalKey = {};
  bool shouldThrow = false;
  Completer<List<UserNote>>? pendingCompleter;
  final List<String> updatedRemoteIds = [];
  final List<String> deletedRemoteIds = [];

  @override
  Future<List<UserNote>> getNotesForVerse(VerseIdentity identity) async {
    if (pendingCompleter != null) {
      return pendingCompleter!.future;
    }
    if (shouldThrow) {
      throw Exception('Error simulado de lectura');
    }
    return List.unmodifiable(byCanonicalKey[identity.canonicalKey] ?? const []);
  }

  @override
  Future<void> updateNote({
    required String remoteId,
    required VerseIdentity identity,
    required String contenido,
  }) async {
    updatedRemoteIds.add(remoteId);
    final list = byCanonicalKey[identity.canonicalKey];
    if (list == null) return;
    final idx = list.indexWhere((n) => n.remoteId == remoteId);
    if (idx >= 0) {
      final old = list[idx];
      list[idx] = UserNote.withIdentity(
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
    deletedRemoteIds.add(remoteId);
    byCanonicalKey[identity.canonicalKey]
        ?.removeWhere((n) => n.remoteId == remoteId);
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
  final now = DateTime.utc(2026, 12, 7, 0, 15, 0);
  final psalm101v7 = BibleVerse.withIdentity(
    identity: VerseIdentity(
      editionCode: 'RVR09',
      libroId: 19,
      capitulo: 101,
      versiculo: 7,
    ),
    texto: 'No habitará dentro de mi casa el que hace fraude...',
    libroNombre: 'Salmos',
    libroAbreviatura: 'Sal',
  );
  final prov1v7 = BibleVerse.withIdentity(
    identity: VerseIdentity(
      editionCode: 'RVR09',
      libroId: 20,
      capitulo: 1,
      versiculo: 7,
    ),
    texto: 'El principio de la sabiduría es el temor de Jehová...',
    libroNombre: 'Proverbios',
    libroAbreviatura: 'Prov',
  );

  group('VerseNotesSheet - Estados (carga, vacío, error) y CRUD con identidad canónica', () {
    testWidgets('Muestra estado de carga y luego estado vacío cuando no hay notas', (tester) async {
      final repo = _StatefulFakeNotesRepo();
      final completer = Completer<List<UserNote>>();
      repo.pendingCompleter = completer;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: VerseNotesSheet(
                verse: psalm101v7,
                referenceLabel: 'Sal 101:7',
              ),
            ),
          ),
        ),
      );

      // Estado de carga
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Resolver vacío
      repo.pendingCompleter = null;
      completer.complete(const []);
      await tester.pumpAndSettle();

      expect(find.text('Aún no tienes notas en este versículo.'), findsOneWidget);
      expect(find.text('Añadir nota'), findsOneWidget);
    });

    testWidgets('Muestra estado de error y permite reintentar recargando el provider', (tester) async {
      final repo = _StatefulFakeNotesRepo()
        ..shouldThrow = true
        ..byCanonicalKey[psalm101v7.canonicalKey] = [
          UserNote.withIdentity(
            remoteId: 'note_retry_1',
            identity: psalm101v7.identity,
            contenido: 'Nota recuperada tras reintento',
            fechaCreacion: now,
            fechaModificacion: now,
          ),
        ];

      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: VerseNotesSheet(
                verse: psalm101v7,
                referenceLabel: 'Sal 101:7',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No se pudieron cargar tus notas.'), findsOneWidget);
      repo.shouldThrow = false;
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();

      expect(find.text('Nota recuperada tras reintento'), findsOneWidget);
    });

    testWidgets('Lista, edita y elimina con confirmación usando remoteId e identidad canónica sin afectar Proverbios 1:7', (tester) async {
      final repo = _StatefulFakeNotesRepo()
        ..byCanonicalKey[psalm101v7.canonicalKey] = [
          UserNote.withIdentity(
            remoteId: 'note_psalm_7_a',
            identity: psalm101v7.identity,
            contenido: 'Los que realizan fraudes no entran.',
            fechaCreacion: now,
            fechaModificacion: now,
          ),
        ]
        ..byCanonicalKey[prov1v7.canonicalKey] = [
          UserNote.withIdentity(
            remoteId: 'note_prov_7_a',
            identity: prov1v7.identity,
            contenido: 'Los insensatos desprecian la sabiduría.',
            fechaCreacion: now,
            fechaModificacion: now,
          ),
        ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: VerseNotesSheet(
                verse: psalm101v7,
                referenceLabel: 'Sal 101:7',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Solo muestra la nota de Salmos 101:7 (no la de Proverbios 1:7)
      expect(find.text('Los que realizan fraudes no entran.'), findsOneWidget);
      expect(find.text('Los insensatos desprecian la sabiduría.'), findsNothing);

      // 1. Editar la nota
      await tester.tap(find.byTooltip('Editar nota'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Nota editada Salmos 101:7');
      await tester.tap(find.text('Guardar cambios'));
      await tester.pumpAndSettle();

      expect(repo.updatedRemoteIds, equals(['note_psalm_7_a']));
      expect(find.text('Nota editada Salmos 101:7'), findsOneWidget);

      // 2. Abrir confirmación de eliminación y CANCELAR -> la nota se conserva
      await tester.tap(find.byTooltip('Eliminar nota'));
      await tester.pumpAndSettle();
      expect(find.text('Eliminar nota'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(repo.deletedRemoteIds, isEmpty);
      expect(find.text('Nota editada Salmos 101:7'), findsOneWidget);

      // 3. Confirmar eliminación -> se elimina por remoteId y Proverbios 1:7 queda intacto
      await tester.tap(find.byTooltip('Eliminar nota'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(repo.deletedRemoteIds, equals(['note_psalm_7_a']));
      expect(find.text('Aún no tienes notas en este versículo.'), findsOneWidget);
      expect(repo.byCanonicalKey[prov1v7.canonicalKey]?.length, equals(1));
    });

    testWidgets('ChapterReaderScreen expone «Ver mis notas» en el menú del versículo', (tester) async {
      final psalmsBook = BibleInitialData.books.firstWhere((b) => b.id == 19);
      final repo = _StatefulFakeNotesRepo();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: ChapterReaderScreen(book: psalmsBook, chapter: 101),
          ),
        ),
      );

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final verseFinder = find.textContaining('MISERICORDIA', findRichText: true);
      expect(verseFinder, findsWidgets);
      await tester.tap(verseFinder.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Ver mis notas'), findsOneWidget);
    });
  });
}
