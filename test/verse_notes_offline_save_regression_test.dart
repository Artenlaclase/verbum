import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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

class _RealHttpOverrides extends HttpOverrides {}

class _SingleChapterFakeBibleRepo extends BibleRepository {
  final BibleBook book;
  final List<BibleVerse> verses;

  _SingleChapterFakeBibleRepo({required this.book, required this.verses});

  @override
  Future<List<BibleBook>> getBooks({String? testamento}) async => [book];

  @override
  Future<BibleBook?> getBookById(int id) async => id == book.id ? book : null;

  @override
  Future<List<BibleVerse>> getVerses(int libroId, int capitulo) async =>
      (libroId == book.id && capitulo == 23) ? verses : const [];
}

class _WebLikeDatabaseHelper implements DatabaseHelper {
  @override
  Future<Database?> get database async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnresponsiveProfileRepo extends ProfileRepository {
  final String _uid;

  _UnresponsiveProfileRepo({
    required String uid,
    required super.firestoreSyncService,
    required super.entitlementProvider,
    super.entitlementTimeout,
  })  : _uid = uid,
        super(
          dbHelper: _WebLikeDatabaseHelper(),
          isAuthenticatedOverride: true,
          uidOverride: uid,
        );

  @override
  Future<UserProfile> getProfile() async => UserProfile(
        id: 1,
        nombre: 'Alice Offline',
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

  @override
  Future<List<UserNote>> getAllNotes({String? editionCode}) => getAllNotesWeb(
        uid: _uid,
        editionCode: editionCode ?? VerseIdentity.defaultEditionCode,
      );

  @override
  Future<List<UserNote>> getNotesForVerse(VerseIdentity identity) =>
      getNotesByCanonicalKeyWeb(identity.canonicalKey, uid: _uid);
}

class _AlwaysLimitErrorProfileRepo extends ProfileRepository {
  _AlwaysLimitErrorProfileRepo()
      : super(isAuthenticatedOverride: true, uidOverride: 'uid_limit_err');

  @override
  Future<List<UserNote>> getNotesForVerse(VerseIdentity identity) async =>
      const [];

  @override
  Future<List<UserNote>> getAllNotes({String? editionCode}) async => const [];

  @override
  Future<String> addNote(
    int versiculoId,
    String contenido, {
    VerseIdentity? identity,
    String? remoteIdOverride,
  }) async {
    throw const PlanLimitExceededException(
      feature: 'notas y subrayados',
      limit: VerbumPlanLimits.maxFreeAnnotations,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('verbum_reg_9c_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Regresión 2.8.4D.9C - Guardar segunda nota con Firestore sin respuesta', () {
    test('ProfileRepository.addNote persiste localmente y encola en SyncQueueService aunque entitlement y Firestore nunca respondan', () async {
      const uid = 'uid_reg_unresponsive';
      final queue = SyncQueueService.instance;
      final neverRespondsDoc = Completer<void>();
      final neverRespondsEntitlement = Completer<UserEntitlement>();

      final dbPath = p.join(tempDir.path, 'reg_9c.db');
      final db = await DatabaseHelper.instance.openAtPath(dbPath);
      addTearDown(() async => db.close());

      final hangingSync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        docWriter: (_, _, _, _) => neverRespondsDoc.future,
        collectionReader: (_, _) async =>
            throw Exception('Firestore inaccesible'),
        queue: queue,
        timeoutOverride: const Duration(milliseconds: 60),
      );

      final repo = ProfileRepository(
        databaseOverride: db,
        isAuthenticatedOverride: true,
        uidOverride: uid,
        firestoreSyncService: hangingSync,
        entitlementProvider: () => neverRespondsEntitlement.future,
        entitlementTimeout: const Duration(milliseconds: 60),
      );

      final sal23v4 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 4,
      );

      // Agregar 1ª y 2ª nota en Salmos 23:4 sin bloquearse indefinidamente
      final id1 = await repo
          .addNote(
            sal23v4.legacyNumericId,
            'Primera nota en Salmos 23:4',
            identity: sal23v4,
          )
          .timeout(const Duration(seconds: 2));
      final id2 = await repo
          .addNote(
            sal23v4.legacyNumericId,
            'Segunda nota en Salmos 23:4',
            identity: sal23v4,
          )
          .timeout(const Duration(seconds: 2));

      expect(id1, isNotEmpty);
      expect(id2, isNotEmpty);
      expect(id1, isNot(equals(id2)));

      // Persistencia local inmediata
      final localNotes = await repo.getNotesForVerse(sal23v4);
      expect(localNotes.length, equals(2));
      expect(
        localNotes.map((n) => n.remoteId).toSet(),
        equals({id1, id2}),
      );

      // Esperar a que venza el timeout corto del envío remoto en background -> ambos en cola durable
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final pending = await queue.loadQueue(uid: uid);
      expect(pending.length, equals(2));
      expect(pending.map((o) => o.entityId).toSet(), equals({id1, id2}));
      expect(
        pending.every((o) => o.canonicalKey == sal23v4.canonicalKey),
        isTrue,
      );
    });

    testWidgets('VerseNotesSheet + ChapterReaderScreen: agregar 2ª nota en Salmos 23:4 con remoto colgado no bloquea Guardar y actualiza contador a 2', (tester) async {
      const uid = 'uid_reg_ui_unresponsive';
      final queue = SyncQueueService.instance;
      final neverRespondsDoc = Completer<void>();
      final neverRespondsEntitlement = Completer<UserEntitlement>();

      final hangingSync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        docWriter: (_, _, _, _) => neverRespondsDoc.future,
        collectionReader: (_, _) async =>
            throw Exception('Firestore inaccesible'),
        queue: queue,
        timeoutOverride: const Duration(milliseconds: 50),
      );

      final repo = _UnresponsiveProfileRepo(
        uid: uid,
        firestoreSyncService: hangingSync,
        entitlementProvider: () => neverRespondsEntitlement.future,
        entitlementTimeout: const Duration(milliseconds: 50),
      );

      final sal23v4 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 4,
      );

      // Pre-cargar 1ª nota local en Salmos 23:4
      await repo.saveNoteWeb(
        UserNote.withIdentity(
          remoteId: 'note_existing_sal23_4',
          identity: sal23v4,
          contenido: 'Primera nota existente en Salmos 23:4',
          fechaCreacion: DateTime.utc(2026, 4, 20, 10, 0),
          fechaModificacion: DateTime.utc(2026, 4, 20, 10, 0),
        ),
        uid: uid,
        remoteId: 'note_existing_sal23_4',
      );

      final psalmsBook = BibleBook(
        id: 19,
        nombre: 'Salmos',
        abreviatura: 'Sal',
        testamento: 'AT',
        orden: 19,
        totalCapitulos: 150,
      );
      final fakeBible = _SingleChapterFakeBibleRepo(
        book: psalmsBook,
        verses: [
          BibleVerse.withIdentity(
            identity: sal23v4,
            texto: 'Aunque ande en valle de sombra de muerte, no temeré mal alguno.',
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

      // Inicialmente 1 nota -> marcador sin contador '2'
      expect(find.byType(VerseNoteMarker), findsOneWidget);
      expect(find.text('2'), findsNothing);

      // Abrir VerseNotesSheet y agregar la 2ª nota
      await tester.tap(find.byType(VerseNoteMarker));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Nueva'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'Segunda nota sin respuesta remota',
      );
      await tester.tap(find.text('Guardar Nota'));

      // Avanzar el reloj para que expire el entitlementTimeout (50ms) y el diálogo cierre sin bloquearse
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      // El diálogo se cerró correctamente y la 2ª nota ya se muestra en VerseNotesSheet
      expect(find.text('Guardar Nota'), findsNothing);
      expect(find.text('Segunda nota sin respuesta remota'), findsOneWidget);

      // Cerrar VerseNotesSheet -> el marcador dorado ahora muestra contador '2'
      Navigator.of(tester.element(find.byType(VerseNotesSheet))).pop();
      await tester.pumpAndSettle();

      expect(find.byType(VerseNoteMarker), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('VerseNotesSheet libera el estado de carga y reactiva Guardar Nota si addNote falla por límite gratuito', (tester) async {
      final sal23v4 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 4,
      );
      final verse = BibleVerse.withIdentity(
        identity: sal23v4,
        texto: 'Aunque ande en valle de sombra de muerte, no temeré mal alguno.',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileRepositoryProvider
                .overrideWithValue(_AlwaysLimitErrorProfileRepo()),
            authStateProvider.overrideWithValue(const AsyncData(null)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: VerseNotesSheet(
                verse: verse,
                referenceLabel: 'Sal 23:4',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Nueva'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Nota que supera límite');
      await tester.tap(find.text('Guardar Nota'));
      await tester.pumpAndSettle();

      // El botón Guardar Nota debe haberse liberado (habilitado y sin spinner bloqueado)
      final saveButton = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Guardar Nota'),
      );
      expect(saveButton.onPressed, isNotNull);
      expect(find.textContaining('límite de Camino Abierto'), findsOneWidget);
    });
  });

  group('Regresión 2.8.4D.9D - Registro durable write-ahead, cierre inmediato, reinicio y deduplicación', () {
    test('addNote y updateNote registran durablemente antes de confirmar; cierre antes del timeout (10s) + reconexión en demo-verbum sincroniza sin pérdida ni duplicados', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final queue = SyncQueueService.instance;
        final uid = 'test_9d_close_${DateTime.now().millisecondsSinceEpoch}';
        final neverResponds = Completer<void>();

        // Timeout largo (10s) con remoto que nunca responde: si dependiera del catch,
        // cerrar inmediatamente perdería la operación.
        final hangingSync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          docWriter: (_, _, _, _) => neverResponds.future,
          queue: queue,
          timeoutOverride: const Duration(seconds: 10),
        );

        final repo = ProfileRepository(
          dbHelper: _WebLikeDatabaseHelper(),
          isAuthenticatedOverride: true,
          uidOverride: uid,
          firestoreSyncService: hangingSync,
          entitlementProvider: () async => UserEntitlement.caminoAbierto(),
        );

        final sal23v4 = VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 23,
          versiculo: 4,
        );

        // 1. Guardar y editar de inmediato (cierre antes del timeout de 10s)
        final remoteId = await repo.addNote(
          sal23v4.legacyNumericId,
          'Nota inicial antes de cierre inmediato',
          identity: sal23v4,
        );
        await repo.updateNote(
          remoteId: remoteId,
          identity: sal23v4,
          contenido: 'Nota editada antes de cierre inmediato',
        );

        // A 0 ms (sin esperar el timeout de 10s): YA debe estar durable en SyncQueueService
        final immediatelyQueued = await queue.loadQueue(uid: uid);
        expect(immediatelyQueued.length, equals(1));
        expect(immediatelyQueued.first.entityId, equals(remoteId));
        expect(immediatelyQueued.first.revision, equals(2));
        expect(
          immediatelyQueued.first.payload['contenido'],
          equals('Nota editada antes de cierre inmediato'),
        );

        // Liberar el flush colgado de la "sesión anterior" para simular reinicio limpio de proceso
        neverResponds.completeError(const SocketException('App closed before timeout'));
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // 2. Reinicio + reconexión real en demo-verbum (si está activo en 8085)
        final httpClient = HttpClient()
          ..connectionTimeout = const Duration(seconds: 2);
        bool emulatorReachable = false;
        try {
          final req =
              await httpClient.getUrl(Uri.parse('http://127.0.0.1:8085/'));
          final res = await req.close();
          await res.drain<void>();
          emulatorReachable = res.statusCode == 200;
        } catch (_) {
          emulatorReachable = false;
        }

        const baseUrl =
            'http://127.0.0.1:8085/v1/projects/demo-verbum/databases/(default)/documents';
        final writtenLocalFallback = <String, Map<String, dynamic>>{};

        try {
          final restartedSync = FirestoreSyncService.forTesting(
            uidProvider: () => uid,
            docWriter: (reqUid, col, docId, payload) async {
              if (!emulatorReachable) {
                writtenLocalFallback['$reqUid/$col/$docId'] = payload;
                return;
              }
              final uri = Uri.parse('$baseUrl/users/$reqUid/$col/$docId');
              final req = await httpClient.patchUrl(uri);
              req.headers.set('Authorization', 'Bearer owner');
              req.headers.contentType = ContentType.json;
              final fields = <String, dynamic>{};
              payload.forEach((k, v) {
                if (v is int) {
                  fields[k] = {'integerValue': v.toString()};
                } else if (v != null) {
                  fields[k] = {'stringValue': v.toString()};
                }
              });
              req.write(jsonEncode({'fields': fields}));
              final res = await req.close();
              await res.drain<void>();
              if (res.statusCode < 200 || res.statusCode >= 300) {
                throw HttpException('Emulator write ${res.statusCode}');
              }
            },
            queue: queue,
          );

          final synced = await restartedSync.flushPendingOperations();
          expect(synced, equals(1));
          expect(await queue.loadQueue(uid: uid), isEmpty);

          if (emulatorReachable) {
            final uri = Uri.parse('$baseUrl/users/$uid/notes/$remoteId');
            final req = await httpClient.getUrl(uri);
            req.headers.set('Authorization', 'Bearer owner');
            final res = await req.close();
            final body = await utf8.decodeStream(res);
            expect(res.statusCode, equals(200));
            final decoded = jsonDecode(body) as Map<String, dynamic>;
            final fields = decoded['fields'] as Map<String, dynamic>;
            expect(
              (fields['contenido'] as Map<String, dynamic>)['stringValue'],
              equals('Nota editada antes de cierre inmediato'),
            );
          } else {
            expect(
              writtenLocalFallback['$uid/notes/$remoteId']?['contenido'],
              equals('Nota editada antes de cierre inmediato'),
            );
          }
        } finally {
          if (emulatorReachable) {
            try {
              final uri = Uri.parse('$baseUrl/users/$uid/notes/$remoteId');
              final req = await httpClient.deleteUrl(uri);
              req.headers.set('Authorization', 'Bearer owner');
              final res = await req.close();
              await res.drain<void>();
            } catch (_) {}
          }
          await queue.clear(uid: uid);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('Edición concurrente durante flush en background no se pierde ni sufre sobrescritura tardía', () async {
      const uid = 'uid_9d_concurrent_bg';
      final queue = SyncQueueService.instance;
      final firstWriteStarted = Completer<void>();
      final firstWriteGate = Completer<void>();
      final writtenVersions = <String>[];

      final sync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        docWriter: (_, _, _, payload) async {
          final text = payload['contenido'] as String? ?? '';
          writtenVersions.add(text);
          if (!firstWriteStarted.isCompleted) {
            firstWriteStarted.complete();
            await firstWriteGate.future;
          }
        },
        queue: queue,
      );

      final repo = ProfileRepository(
        dbHelper: _WebLikeDatabaseHelper(),
        isAuthenticatedOverride: true,
        uidOverride: uid,
        firestoreSyncService: sync,
        entitlementProvider: () async => UserEntitlement.caminoAbierto(),
      );

      final sal23v4 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 4,
      );

      // 1. addNote encola rev 1 y dispara flush en background
      final remoteId = await repo.addNote(
        sal23v4.legacyNumericId,
        'Versión 1',
        identity: sal23v4,
      );

      await firstWriteStarted.future.timeout(const Duration(seconds: 2));

      // 2. Mientras rev 1 está en vuelo, llega updateNote -> rev 2 en SyncQueueService
      await repo.updateNote(
        remoteId: remoteId,
        identity: sal23v4,
        contenido: 'Versión 2 reciente',
      );

      // Liberar rev 1
      firstWriteGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // rev 2 debe haber sobrevivido en cola y sincronizarse en el siguiente flush
      final remaining = await queue.loadQueue(uid: uid);
      expect(remaining.length, equals(1));
      expect(remaining.first.revision, equals(2));
      expect(remaining.first.payload['contenido'], equals('Versión 2 reciente'));

      final secondFlush = await sync.flushPendingOperations();
      expect(secondFlush, equals(1));
      expect(await queue.loadQueue(uid: uid), isEmpty);
      expect(writtenVersions, equals(['Versión 1', 'Versión 2 reciente']));
    });

    test('_countLocalAnnotations deduplica entradas repetidas y aplica el límite gratuito exacto (10)', () async {
      const uid = 'uid_9d_dedup_limit';
      final queue = SyncQueueService.instance;
      final sal23v4 = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 4,
      );

      // Pre-poblar 9 notas únicas (con 3 copias duplicadas del mismo remote_id = 12 entradas crudas)
      final rawNotes = <String>[
        for (int i = 1; i <= 9; i++)
          jsonEncode({
            'remote_id': 'note_unique_$i',
            'canonical_key': sal23v4.canonicalKey,
            'versiculo_id': sal23v4.legacyNumericId,
            'contenido': 'Nota $i',
            'fecha_creacion': '2026-04-20T10:0$i:00.000Z',
            'fecha_modificacion': '2026-04-20T10:0$i:00.000Z',
          }),
        // 3 duplicados del mismo remote_id que NO deben inflar el conteo
        for (int d = 0; d < 3; d++)
          jsonEncode({
            'remote_id': 'note_unique_1',
            'canonical_key': sal23v4.canonicalKey,
            'versiculo_id': sal23v4.legacyNumericId,
            'contenido': 'Nota 1 duplicada',
            'fecha_creacion': '2026-04-20T10:01:00.000Z',
            'fecha_modificacion': '2026-04-20T10:01:00.000Z',
          }),
      ];

      SharedPreferences.setMockInitialValues({
        ProfileRepository.notesPrefsKeyForUid(uid): rawNotes,
      });

      final sync = FirestoreSyncService.forTesting(
        uidProvider: () => uid,
        docWriter: (_, _, _, _) async {},
        queue: queue,
      );

      final repo = ProfileRepository(
        dbHelper: _WebLikeDatabaseHelper(),
        isAuthenticatedOverride: true,
        uidOverride: uid,
        firestoreSyncService: sync,
        entitlementProvider: () async => UserEntitlement.caminoAbierto(),
      );

      // 10ª anotación única debe permitirse (9 únicas < 10)
      final id10 = await repo.addNote(
        sal23v4.legacyNumericId,
        'Décima anotación legítima',
        identity: sal23v4,
      );
      expect(id10, isNotEmpty);

      // 11ª anotación debe rechazarse con PlanLimitExceededException
      await expectLater(
        repo.addNote(
          sal23v4.legacyNumericId,
          'Undécima excede límite',
          identity: sal23v4,
        ),
        throwsA(isA<PlanLimitExceededException>()),
      );
    });
  });
}
