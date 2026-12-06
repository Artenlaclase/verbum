@TestOn('browser')
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/auth_service.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

const FirebaseOptions _demoEmulatorOptions = FirebaseOptions(
  apiKey: 'demo-verbum-api-key',
  appId: '1:000000000000:web:demoverbum0001',
  messagingSenderId: '000000000000',
  projectId: 'demo-verbum',
  authDomain: '127.0.0.1',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    expect(kIsWeb, isTrue, reason: 'Esta suite debe ejecutarse en Chrome (Flutter Web)');
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: _demoEmulatorOptions);
      await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', 9099);
      FirebaseFirestore.instance.useFirestoreEmulator('127.0.0.1', 8085);
    }
    // Garantizar aislamiento: nunca conectar a producción
    expect(Firebase.app().options.projectId, equals('demo-verbum'));
  });

  test('E2E Chrome Web contra Firebase Emulator (demo-verbum): auth, notas, subrayados, pasajes, recarga, offline, borrado y aislamiento', () async {
    final repo = ProfileRepository();
    final sync = FirestoreSyncService.instance;

    // 1. Inicio de sesión con Alice (cuenta ficticia en Auth Emulator)
    await AuthService.instance.signOut();
    await repo.clearLocalUserData();

    final aliceCred = await AuthService.instance.signInWithEmail(
      email: 'alice@demo.verbum',
      password: 'DemoPass123!',
    );
    expect(aliceCred.user, isNotNull);
    final aliceUid = aliceCred.user!.uid;
    expect(AuthService.instance.isSignedIn, isTrue);

    // 2. Creación y recuperación de pasaje, subrayado y nota en Flutter Web (SQLite == null)
    final passage = SavedPassage(
      titulo: 'Creación E2E',
      referenciaInicio: 'Gn 1:1',
      libroId: 1,
      capituloInicio: 1,
      versiculoInicio: 1,
      textoSnapshot: 'En el principio crió Dios los cielos y la tierra.',
      etiqueta: 'Fe',
      color: '#C9A227',
      fechaGuardado: DateTime.now().toUtc(),
    );
    final savedId = await repo.savePassage(passage);
    expect(savedId, isPositive);

    await repo.addHighlight(1001001, '#C9A227');
    await repo.addNote(1001001, 'Nota E2E real en Chrome para Alice');

    // Esperar breve propagación de escrituras unawaited hacia Firestore Emulator
    await Future<void>.delayed(const Duration(milliseconds: 600));

    final passagesAfterCreate = await repo.getSavedPassages();
    expect(passagesAfterCreate.length, greaterThanOrEqualTo(1));
    final createdPassage = passagesAfterCreate.firstWhere((p) => p.titulo == 'Creación E2E');
    expect(createdPassage.remoteId, isNotNull);
    expect(createdPassage.remoteId, isNotEmpty);

    final notesInWeb = await repo.getAllNotes();
    expect(notesInWeb.any((n) => n.contenido == 'Nota E2E real en Chrome para Alice'), isTrue);

    final highlightsInWeb = await repo.getHighlightsForChapter(1, 1);
    expect(highlightsInWeb.any((h) => h.versiculoId == 1001001), isTrue);

    // 3. Persistencia tras recarga / segunda sesión independiente (sin caché local SharedPreferences)
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('verbum_saved_passages');
    await prefs.remove('verbum_notes');
    await prefs.remove('verbum_highlights');

    final passagesFromCloud = await repo.getSavedPassages();
    expect(passagesFromCloud.any((p) => p.remoteId == createdPassage.remoteId), isTrue);
    final notesFromCloud = await repo.getAllNotes();
    expect(notesFromCloud.any((n) => n.contenido == 'Nota E2E real en Chrome para Alice'), isTrue);
    final highlightsFromCloud = await repo.getHighlightsForChapter(1, 1);
    expect(highlightsFromCloud.any((h) => h.versiculoId == 1001001), isTrue);

    // 4. Funcionamiento offline (encolado) y reconexión real hacia Firestore Emulator
    await SyncQueueService.instance.enqueue(
      uid: aliceUid,
      entityType: 'note',
      entityId: 'note_offline_e2e_1',
      operation: 'upsert',
      payload: {
        'remote_id': 'note_offline_e2e_1',
        'perfil_id': 1,
        'versiculo_id': 43003016,
        'contenido': 'Nota creada offline y sincronizada al reconectar',
        'fecha_creacion': DateTime.now().toUtc().toIso8601String(),
        'fecha_modificacion': DateTime.now().toUtc().toIso8601String(),
      },
    );
    final flushed = await sync.flushPendingOperations();
    expect(flushed, equals(1));
    expect((await SyncQueueService.instance.loadQueue(uid: aliceUid)), isEmpty);

    final notesAfterReconnect = await sync.getNotes();
    expect(
      notesAfterReconnect.any((n) => n.contenido == 'Nota creada offline y sincronizada al reconectar'),
      isTrue,
    );

    // 5. Eliminación de pasaje sin reaparición (tombstone remoto + recarga limpia)
    await repo.deleteSavedPassage(
      createdPassage.id ?? createdPassage.remoteId.hashCode,
      remoteId: createdPassage.remoteId,
    );

    // Simular segunda sesión limpia sin caché local ni tombstone local
    await sync.clearTombstones();
    await prefs.remove('verbum_saved_passages');

    final passagesAfterDelete = await repo.getSavedPassages();
    expect(
      passagesAfterDelete.any((p) => p.remoteId == createdPassage.remoteId),
      isFalse,
      reason: 'El pasaje eliminado NO debe reaparecer ni siquiera en una segunda sesión sin caché local',
    );

    // 6. Cierre de sesión y aislamiento estricto al cambiar a Bob
    await AuthService.instance.signOut();
    await repo.clearLocalUserData();
    expect(AuthService.instance.isSignedIn, isFalse);
    expect(await repo.getSavedPassages(), isEmpty);
    expect(await repo.getAllNotes(), isEmpty);

    final bobCred = await AuthService.instance.signInWithEmail(
      email: 'bob@demo.verbum',
      password: 'DemoPass123!',
    );
    expect(bobCred.user, isNotNull);
    expect(bobCred.user!.uid, isNot(equals(aliceUid)));

    final bobPassages = await repo.getSavedPassages();
    final bobNotes = await repo.getAllNotes();
    final bobHighlights = await repo.getHighlightsForChapter(1, 1);
    expect(bobPassages, isEmpty, reason: 'Bob no debe ver pasajes de Alice');
    expect(bobNotes, isEmpty, reason: 'Bob no debe ver notas de Alice');
    expect(bobHighlights, isEmpty, reason: 'Bob no debe ver subrayados de Alice');

    // Limpieza final de sesión
    await AuthService.instance.signOut();
    await repo.clearLocalUserData();
  });
}
