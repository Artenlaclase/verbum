import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/providers/auth_providers.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/bible/models/bible_book.dart';
import 'package:verbum/features/bible/models/bible_verse.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/bible/presentation/widgets/verse_note_marker.dart';
import 'package:verbum/features/bible/presentation/widgets/verse_notes_sheet.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';
import 'package:verbum/features/profile/models/user_profile.dart';

class _WebNullDbHelper implements DatabaseHelper {
  @override
  Future<Database?> get database async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBibleRepo23 extends BibleRepository {
  final BibleBook book;
  final List<BibleVerse> verses;

  _FakeBibleRepo23({required this.book, required this.verses});

  @override
  Future<List<BibleBook>> getBooks({String? testamento}) async => [book];

  @override
  Future<BibleBook?> getBookById(int id) async => id == book.id ? book : null;

  @override
  Future<List<BibleVerse>> getVerses(int libroId, int capitulo) async =>
      (libroId == book.id && capitulo == 23) ? verses : const [];
}

class _WebProfileRepoForTest extends ProfileRepository {
  _WebProfileRepoForTest({
    required super.uidOverride,
    required super.firestoreSyncService,
    required super.entitlementProvider,
    super.entitlementTimeout,
  }) : super(
          dbHelper: _WebNullDbHelper(),
          isAuthenticatedOverride: true,
        );

  @override
  Future<UserProfile> getProfile() async => UserProfile(
        id: 1,
        nombre: 'Alice Test',
        avatar: '✝️',
        fechaCreacion: DateTime.utc(2026, 1, 1),
        preferencias: {'fontSize': 18.0},
      );

  @override
  Future<List<UserHighlight>> getHighlightsForChapter(
    int libroId,
    int capitulo, {
    String editionCode = VerseIdentity.defaultEditionCode,
  }) async =>
      const [];

  @override
  Future<void> logReading({
    required int libroId,
    required int capitulo,
    int? versiculoInicio,
    int? versiculoFin,
  }) async {}
}

class _SlowDeleteProfileRepo extends ProfileRepository {
  final List<UserNote> notes;
  final Completer<void> deleteGate;
  final List<String> deletedRemoteIds = <String>[];

  _SlowDeleteProfileRepo({
    required this.notes,
    required this.deleteGate,
  }) : super(
          dbHelper: _WebNullDbHelper(),
          isAuthenticatedOverride: true,
          uidOverride: 'uid_slow_del',
        );

  @override
  Future<List<UserNote>> getNotesForVerse(VerseIdentity identity) async =>
      List<UserNote>.from(notes);

  @override
  Future<List<UserNote>> getAllNotes({String? editionCode}) async =>
      List<UserNote>.from(notes);

  @override
  Future<void> deleteNote({
    required String remoteId,
    required VerseIdentity identity,
  }) async {
    deletedRemoteIds.add(remoteId);
    await deleteGate.future;
    notes.removeWhere((n) => n.remoteId == remoteId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Regresión 2.8.4D.9G - Límites con caché incompleta, borrado durable y reactividad sin F5', () {
    test('Aplica límite de 10 anotaciones con caché local vacía (online) y tras hidratación con Firestore bloqueado (offline)', () async {
      const uid = 'uid_9g_limit';
      final queue = SyncQueueService.instance;
      final sal23v4 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 4,
      );

      // Firestore tiene 8 notas + 2 subrayados = 10 anotaciones; caché local Web vacía
      bool firestoreOnline = true;
      final cloudNotes = [
        for (int i = 1; i <= 8; i++)
          {
            'uid': uid,
            'remote_id': 'cloud_note_$i',
            'versiculo_id': sal23v4.legacyNumericId,
            'canonical_key': sal23v4.canonicalKey,
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 4,
            'contenido': 'Nota remota $i',
            'fecha_creacion': '2026-04-20T10:0$i:00.000Z',
            'fecha_modificacion': '2026-04-20T10:0$i:00.000Z',
          },
      ];
      final cloudHighlights = [
        {
          'uid': uid,
          'remote_id': 'hl_RVR09_19_23_4',
          'canonical_key': 'RVR09:19:23:4',
          'color': '#A5D6A7',
        },
        {
          'uid': uid,
          'remote_id': 'hl_RVR09_20_1_1',
          'canonical_key': 'RVR09:20:1:1',
          'color': '#A5D6A7',
        },
      ];

      final sync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        collectionReader: (_, col) async {
          if (!firestoreOnline) {
            throw Exception('Firestore bloqueado');
          }
          if (col == 'notes') return cloudNotes;
          if (col == 'highlights') return cloudHighlights;
          return const [];
        },
        docWriter: (_, _, _, _) async {},
        queue: queue,
        timeoutOverride: const Duration(milliseconds: 60),
      );

      final repo = _WebProfileRepoForTest(
        uidOverride: uid,
        firestoreSyncService: sync,
        entitlementProvider: () async => UserEntitlement.caminoAbierto(),
        entitlementTimeout: const Duration(milliseconds: 60),
      );

      // 1. Con caché local vacía y 10 en Firestore -> DEBE rechazar con PlanLimitExceededException
      await expectLater(
        repo.addNote(
          sal23v4.legacyNumericId,
          'Nota 11 debe bloquearse',
          identity: sal23v4,
        ),
        throwsA(isA<PlanLimitExceededException>()),
      );

      // 2. Cargar notas online hidrata la caché local Web (8 notas)
      final loaded = await repo.getAllNotes();
      expect(loaded.length, equals(8));

      // 3. Simular bloqueo de Firestore: aunque falle el conteo remoto, no bloquea ni tarda
      firestoreOnline = false;
      final addedOffline = await repo
          .addNote(
            sal23v4.legacyNumericId,
            'Nota 9 offline (8 locales < 10)',
            identity: sal23v4,
          )
          .timeout(const Duration(seconds: 2));
      expect(addedOffline, isNotEmpty);
    });

    testWidgets('Eliminar en VerseNotesSheet con servidor sin respuesta actualiza UI y contador SIN F5 y encola delete por remoteId/UID', (tester) async {
      const uid = 'uid_9g_delete_react';
      final queue = SyncQueueService.instance;
      final neverRespondsDelete = Completer<void>();

      final sal23v3 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 3,
      );

      // El servidor remoto SIEMPRE devuelve las 2 notas (simulando delete en background aún no aplicado)
      final staleCloudNotes = [
        {
          'uid': uid,
          'remote_id': 'note_sal23_3_a',
          'versiculo_id': sal23v3.legacyNumericId,
          'canonical_key': sal23v3.canonicalKey,
          'edition_code': 'RVR09',
          'schema_version': 2,
          'libro_id': 19,
          'capitulo': 23,
          'versiculo': 3,
          'contenido': 'Primera nota en Salmos 23:3',
          'fecha_creacion': '2026-04-20T10:01:00.000Z',
          'fecha_modificacion': '2026-04-20T10:01:00.000Z',
        },
        {
          'uid': uid,
          'remote_id': 'note_sal23_3_b',
          'versiculo_id': sal23v3.legacyNumericId,
          'canonical_key': sal23v3.canonicalKey,
          'edition_code': 'RVR09',
          'schema_version': 2,
          'libro_id': 19,
          'capitulo': 23,
          'versiculo': 3,
          'contenido': 'Segunda nota en Salmos 23:3',
          'fecha_creacion': '2026-04-20T10:02:00.000Z',
          'fecha_modificacion': '2026-04-20T10:02:00.000Z',
        },
      ];

      final sync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        collectionReader: (_, col) async =>
            col == 'notes' ? staleCloudNotes : const [],
        docDeleter: (_, _, _) => neverRespondsDelete.future,
        queue: queue,
        timeoutOverride: const Duration(milliseconds: 80),
      );

      final repo = _WebProfileRepoForTest(
        uidOverride: uid,
        firestoreSyncService: sync,
        entitlementProvider: () async => UserEntitlement.caminoAbierto(),
        entitlementTimeout: const Duration(milliseconds: 50),
      );

      final psalmsBook = BibleBook(
        id: 19,
        nombre: 'Salmos',
        abreviatura: 'Sal',
        testamento: 'AT',
        orden: 19,
        totalCapitulos: 150,
      );
      final fakeBible = _FakeBibleRepo23(
        book: psalmsBook,
        verses: [
          BibleVerse.withIdentity(
            identity: sal23v3,
            texto: 'Confortará mi alma; guiaráme por sendas de justicia.',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bibleRepositoryProvider.overrideWithValue(fakeBible),
            profileRepositoryProvider.overrideWithValue(repo),
            authStateProvider.overrideWithValue(const AsyncData(null)),
          ],
          child: MaterialApp(
            home: ChapterReaderScreen(book: psalmsBook, chapter: 23),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inicialmente marcador dorado con contador '2'
      expect(find.byType(VerseNoteMarker), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      // Abrir VerseNotesSheet y eliminar la primera nota visible ('Segunda nota...' por orden desc)
      await tester.tap(find.byType(VerseNoteMarker));
      await tester.pumpAndSettle();

      expect(find.text('Segunda nota en Salmos 23:3'), findsOneWidget);
      expect(find.text('Primera nota en Salmos 23:3'), findsOneWidget);

      await tester.tap(find.byTooltip('Eliminar nota').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      // SIN F5: la nota eliminada desaparece inmediatamente y la otra permanece intacta
      expect(find.text('Segunda nota en Salmos 23:3'), findsNothing);
      expect(find.text('Primera nota en Salmos 23:3'), findsOneWidget);

      // Operación delete durable en SyncQueueService exclusivamente por remoteId y UID
      final queued = await queue.loadQueue(uid: uid);
      expect(queued.length, equals(1));
      expect(queued.first.operation, equals('delete'));
      expect(queued.first.entityId, equals('note_sal23_3_b'));
      expect(queued.first.uid, equals(uid));

      // Cerrar VerseNotesSheet -> el marcador dorado bajó reactivamente de '2' a 1 nota (sin '2')
      Navigator.of(tester.element(find.byType(VerseNotesSheet))).pop();
      await tester.pumpAndSettle();

      expect(find.byType(VerseNoteMarker), findsOneWidget);
      expect(find.text('2'), findsNothing);
    });

    testWidgets('Bloquea pulsaciones repetidas durante eliminación evitando borrados adicionales', (tester) async {
      final sal23v3 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 3,
      );
      final verse = BibleVerse.withIdentity(
        identity: sal23v3,
        texto: 'Confortará mi alma.',
      );
      final deleteGate = Completer<void>();
      final repo = _SlowDeleteProfileRepo(
        deleteGate: deleteGate,
        notes: [
          UserNote.withIdentity(
            remoteId: 'note_keep_1',
            identity: sal23v3,
            contenido: 'Nota 1',
            fechaCreacion: DateTime.utc(2026, 4, 20, 10, 1),
            fechaModificacion: DateTime.utc(2026, 4, 20, 10, 1),
          ),
          UserNote.withIdentity(
            remoteId: 'note_del_2',
            identity: sal23v3,
            contenido: 'Nota 2',
            fechaCreacion: DateTime.utc(2026, 4, 20, 10, 2),
            fechaModificacion: DateTime.utc(2026, 4, 20, 10, 2),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileRepositoryProvider.overrideWithValue(repo),
            authStateProvider.overrideWithValue(const AsyncData(null)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: VerseNotesSheet(
                verse: verse,
                referenceLabel: 'Sal 23:3',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Confirmar borrado de la primera fila ('note_keep_1')
      await tester.tap(find.byTooltip('Eliminar nota').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pump();

      // Mientras el borrado sigue en curso, todos los botones Eliminar nota están deshabilitados
      final deleteButtons = tester
          .widgetList<IconButton>(
            find.ancestor(
              of: find.byTooltip('Eliminar nota'),
              matching: find.byType(IconButton),
            ),
          )
          .toList();
      expect(deleteButtons.length, equals(2));
      expect(deleteButtons.every((b) => b.onPressed == null), isTrue);

      // Intentar pulsar de nuevo NO dispara un segundo borrado
      await tester.tap(find.byTooltip('Eliminar nota').last, warnIfMissed: false);
      await tester.pump();
      expect(repo.deletedRemoteIds, equals(['note_keep_1']));

      // Completar borrado -> solo se eliminó 1 nota, la segunda sigue intacta
      deleteGate.complete();
      await tester.pumpAndSettle();

      expect(repo.deletedRemoteIds, equals(['note_keep_1']));
      expect(find.text('Nota 1'), findsNothing);
      expect(find.text('Nota 2'), findsOneWidget);
    });
  });
}
