import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/verse_identity.dart';

class _RealHttpOverrides extends HttpOverrides {}

Map<String, dynamic> _encodeFirestoreValue(dynamic v) {
  if (v is int) return {'integerValue': v.toString()};
  if (v is bool) return {'booleanValue': v};
  return {'stringValue': v.toString()};
}

dynamic _decodeFirestoreValue(Map<String, dynamic> m) {
  if (m.containsKey('integerValue')) {
    return int.parse(m['integerValue'].toString());
  }
  if (m.containsKey('booleanValue')) {
    return m['booleanValue'] as bool;
  }
  if (m.containsKey('stringValue')) {
    return m['stringValue'] as String;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final queue = SyncQueueService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('R4 - Protección contra upserts antiguos y prevalencia de delete en note y highlight', () {
    test('note: ignora upserts antiguos, delete prevalece siempre y conserva UID/remoteId/canonicalKey/revisión', () async {
      const uid = 'uid_r4_note';
      const key = 'RVR09:20:1:7';
      const noteId = 'note_r4_pr1v7';
      final t1 = DateTime.utc(2026, 4, 12, 10, 0, 0).toIso8601String();
      final t2 = DateTime.utc(2026, 4, 12, 10, 5, 0).toIso8601String();
      final t3 = DateTime.utc(2026, 4, 12, 10, 10, 0).toIso8601String();

      // 1. Upsert más reciente (T2)
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: noteId,
        canonicalKey: key,
        operation: 'upsert',
        payload: {
          'contenido': 'Versión reciente T2',
          'fecha_modificacion': t2,
        },
      );

      // 2. Upsert antiguo (T1 < T2) -> debe ser ignorado sin alterar contenido ni revisión
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: noteId,
        canonicalKey: key,
        operation: 'upsert',
        payload: {
          'contenido': 'Versión obsoleta T1',
          'fecha_modificacion': t1,
        },
      );

      var pending = await queue.loadQueue(uid: uid);
      expect(pending.length, equals(1));
      expect(pending.first.operation, equals('upsert'));
      expect(pending.first.revision, equals(1));
      expect(pending.first.payload['contenido'], equals('Versión reciente T2'));
      expect(pending.first.uid, equals(uid));
      expect(pending.first.entityId, equals(noteId));
      expect(pending.first.canonicalKey, equals(key));

      // 3. Delete prevalece sobre upsert anterior e incrementa revisión (conservando canonicalKey)
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: noteId,
        operation: 'delete',
        payload: {
          'deleted_at': t2,
        },
      );

      pending = await queue.loadQueue(uid: uid);
      expect(pending.length, equals(1));
      expect(pending.first.operation, equals('delete'));
      expect(pending.first.revision, equals(2));
      expect(pending.first.canonicalKey, equals(key));
      expect(pending.first.payload['canonical_key'], equals(key));
      expect(pending.first.payload['uid'], equals(uid));
      expect(pending.first.payload['remote_id'], equals(noteId));

      // 4. Upsert tardío tras delete (incluso con T3) NO resucita la nota eliminada
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: noteId,
        canonicalKey: key,
        operation: 'upsert',
        payload: {
          'contenido': 'Intento tardío de resurrección',
          'fecha_modificacion': t3,
        },
      );

      pending = await queue.loadQueue(uid: uid);
      expect(pending.length, equals(1));
      expect(pending.first.operation, equals('delete'));
      expect(pending.first.revision, equals(2));
    });

    test('highlight: ignora upserts antiguos, bloquea obsoletos tras delete y permite recreación legítima', () async {
      const uid = 'uid_r4_hl';
      final identity = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 23,
        versiculo: 1,
      );
      final hlId = identity.remoteDocId('hl');
      final t1 = DateTime.utc(2026, 4, 12, 11, 0, 0).toIso8601String();
      final t2 = DateTime.utc(2026, 4, 12, 11, 5, 0).toIso8601String();
      final t3 = DateTime.utc(2026, 4, 12, 11, 10, 0).toIso8601String();
      final t4 = DateTime.utc(2026, 4, 12, 11, 15, 0).toIso8601String();

      // 1. Upsert T2 (azul) seguido de upsert obsoleto T1 (amarillo) -> conserva azul
      await queue.enqueue(
        uid: uid,
        entityType: 'highlight',
        entityId: hlId,
        canonicalKey: identity.canonicalKey,
        operation: 'upsert',
        payload: {
          'color': '#2196F3',
          'updated_at': t2,
        },
      );
      await queue.enqueue(
        uid: uid,
        entityType: 'highlight',
        entityId: hlId,
        canonicalKey: identity.canonicalKey,
        operation: 'upsert',
        payload: {
          'color': '#FFEB3B',
          'updated_at': t1,
        },
      );

      var pending = await queue.loadQueue(uid: uid);
      expect(pending.length, equals(1));
      expect(pending.first.payload['color'], equals('#2196F3'));
      expect(pending.first.revision, equals(1));

      // 2. Delete en T3 prevalece sobre upsert anterior
      await queue.enqueue(
        uid: uid,
        entityType: 'highlight',
        entityId: hlId,
        canonicalKey: identity.canonicalKey,
        operation: 'delete',
        payload: {
          'deleted_at': t3,
        },
      );

      pending = await queue.loadQueue(uid: uid);
      expect(pending.length, equals(1));
      expect(pending.first.operation, equals('delete'));
      expect(pending.first.revision, equals(2));

      // 3. Upsert obsoleto (T2 < T3), igual (T3 == T3) o sin timestamp -> bloqueados
      for (final stalePayload in [
        {'color': '#FFEB3B', 'updated_at': t2},
        {'color': '#FFEB3B', 'updated_at': t3},
        {'color': '#FFEB3B'},
      ]) {
        await queue.enqueue(
          uid: uid,
          entityType: 'highlight',
          entityId: hlId,
          canonicalKey: identity.canonicalKey,
          operation: 'upsert',
          payload: stalePayload,
        );
      }

      pending = await queue.loadQueue(uid: uid);
      expect(pending.length, equals(1));
      expect(pending.first.operation, equals('delete'));
      expect(pending.first.revision, equals(2));

      // 4. Recreación legítima estrictamente posterior (T4 > T3) -> permitida
      await queue.enqueue(
        uid: uid,
        entityType: 'highlight',
        entityId: hlId,
        canonicalKey: identity.canonicalKey,
        operation: 'upsert',
        payload: {
          'color': '#4CAF50',
          'updated_at': t4,
        },
      );

      pending = await queue.loadQueue(uid: uid);
      expect(pending.length, equals(1));
      expect(pending.first.operation, equals('upsert'));
      expect(pending.first.revision, equals(3));
      expect(pending.first.payload['color'], equals('#4CAF50'));
      expect(pending.first.uid, equals(uid));
      expect(pending.first.entityId, equals(hlId));
      expect(pending.first.canonicalKey, equals(identity.canonicalKey));
    });

    test('Concurrencia durante flush y reinicio: delete concurrente sobrevive y bloquea upsert tardío', () async {
      const uid = 'uid_r4_concurrent';
      const noteId = 'note_r4_conc_1';
      const key = 'RVR09:19:101:7';
      final t1 = DateTime.utc(2026, 4, 12, 12, 0, 0).toIso8601String();
      final t2 = DateTime.utc(2026, 4, 12, 12, 1, 0).toIso8601String();

      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: noteId,
        canonicalKey: key,
        operation: 'upsert',
        payload: {
          'contenido': 'Nota antes de borrar',
          'fecha_modificacion': t1,
        },
      );

      final started = Completer<void>();
      final release = Completer<void>();
      final executedOps = <String>[];

      final flushFuture = queue.flush((op) async {
        executedOps.add('${op.operation}@rev${op.revision}');
        started.complete();
        await release.future;
      }, uid: uid);

      await started.future;

      // Mientras se sincroniza rev1 (upsert), el usuario elimina la nota (rev2)
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: noteId,
        canonicalKey: key,
        operation: 'delete',
        payload: {'deleted_at': t2},
      );
      // Y llega un upsert tardío -> debe quedar descartado por el delete
      await queue.enqueue(
        uid: uid,
        entityType: 'note',
        entityId: noteId,
        canonicalKey: key,
        operation: 'upsert',
        payload: {
          'contenido': 'Resurrección tardía',
          'fecha_modificacion': t2,
        },
      );

      release.complete();
      await flushFuture;

      // Tras reinicio simulado (lectura fresca de SharedPreferences), solo queda delete@rev2
      final afterRestart = await queue.loadQueue(uid: uid);
      expect(afterRestart.length, equals(1));
      expect(afterRestart.first.operation, equals('delete'));
      expect(afterRestart.first.revision, equals(2));

      // Siguiente flush ejecuta el delete y deja la cola vacía
      final synced = await queue.flush((op) async {
        executedOps.add('${op.operation}@rev${op.revision}');
      }, uid: uid);
      expect(synced, equals(1));
      expect(executedOps, equals(['upsert@rev1', 'delete@rev2']));
      expect(await queue.loadQueue(uid: uid), isEmpty);
    });
  });

  group('Integración Emulator demo-verbum (R4) - Eliminación, recreación y reconexión', () {
    test('En demo-verbum: delete prevalece en nota y recreación legítima prevalece en subrayado', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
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

        if (!emulatorReachable) {
          httpClient.close(force: true);
          return;
        }

        const projectId = 'demo-verbum';
        final testUid = 'test_r4_prec_${DateTime.now().millisecondsSinceEpoch}';
        final baseUrl =
            'http://127.0.0.1:8085/v1/projects/$projectId/databases/(default)/documents';

        Future<void> patchDoc(
          String collection,
          String docId,
          Map<String, dynamic> payload,
        ) async {
          final uri = Uri.parse('$baseUrl/users/$testUid/$collection/$docId');
          final req = await httpClient.patchUrl(uri);
          req.headers.set('Authorization', 'Bearer owner');
          req.headers.contentType = ContentType.json;
          final fields = <String, dynamic>{};
          payload.forEach((k, v) {
            if (v != null) fields[k] = _encodeFirestoreValue(v);
          });
          req.write(jsonEncode({'fields': fields}));
          final res = await req.close();
          final body = await utf8.decodeStream(res);
          if (res.statusCode < 200 || res.statusCode >= 300) {
            throw HttpException('Emulator write ${res.statusCode}: $body');
          }
        }

        Future<void> deleteDoc(String collection, String docId) async {
          final uri = Uri.parse('$baseUrl/users/$testUid/$collection/$docId');
          final req = await httpClient.deleteUrl(uri);
          req.headers.set('Authorization', 'Bearer owner');
          final res = await req.close();
          await res.drain<void>();
        }

        Future<Map<String, dynamic>?> getDoc(
          String collection,
          String docId,
        ) async {
          final uri = Uri.parse('$baseUrl/users/$testUid/$collection/$docId');
          final req = await httpClient.getUrl(uri);
          req.headers.set('Authorization', 'Bearer owner');
          final res = await req.close();
          final body = await utf8.decodeStream(res);
          if (res.statusCode == 404) return null;
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          final fields =
              (decoded['fields'] as Map<String, dynamic>?) ?? const {};
          final out = <String, dynamic>{};
          fields.forEach((k, v) {
            out[k] = _decodeFirestoreValue(v as Map<String, dynamic>);
          });
          return out;
        }

        final identity = VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 23,
          versiculo: 1,
        );
        final hlId = identity.remoteDocId('hl');
        const noteId = 'note_r4_emu_1';
        final t1 = DateTime.utc(2026, 4, 12, 13, 0, 0).toIso8601String();
        final t2 = DateTime.utc(2026, 4, 12, 13, 1, 0).toIso8601String();
        final t3 = DateTime.utc(2026, 4, 12, 13, 2, 0).toIso8601String();

        try {
          // 1. Estado inicial en demo-verbum: existen nota y subrayado
          await patchDoc('notes', noteId, {
            'uid': testUid,
            'remote_id': noteId,
            'canonical_key': identity.canonicalKey,
            'contenido': 'Nota inicial en demo-verbum',
            'fecha_modificacion': t1,
          });
          await patchDoc('highlights', hlId, {
            'uid': testUid,
            'remote_id': hlId,
            'canonical_key': identity.canonicalKey,
            'color': '#FFEB3B',
            'updated_at': t1,
          });

          // 2. Offline: nota se edita, se elimina y luego llega upsert tardío -> prevalece delete
          await queue.enqueue(
            uid: testUid,
            entityType: 'note',
            entityId: noteId,
            canonicalKey: identity.canonicalKey,
            operation: 'upsert',
            payload: {'contenido': 'Edición previa', 'fecha_modificacion': t1},
          );
          await queue.enqueue(
            uid: testUid,
            entityType: 'note',
            entityId: noteId,
            canonicalKey: identity.canonicalKey,
            operation: 'delete',
            payload: {'deleted_at': t2},
          );
          await queue.enqueue(
            uid: testUid,
            entityType: 'note',
            entityId: noteId,
            canonicalKey: identity.canonicalKey,
            operation: 'upsert',
            payload: {'contenido': 'Resurrección', 'fecha_modificacion': t3},
          );

          // Offline: subrayado se elimina en T2, llega obsoleto T1 (ignorado) y recreación legítima T3
          await queue.enqueue(
            uid: testUid,
            entityType: 'highlight',
            entityId: hlId,
            canonicalKey: identity.canonicalKey,
            operation: 'delete',
            payload: {'deleted_at': t2},
          );
          await queue.enqueue(
            uid: testUid,
            entityType: 'highlight',
            entityId: hlId,
            canonicalKey: identity.canonicalKey,
            operation: 'upsert',
            payload: {'color': '#FFEB3B', 'updated_at': t1},
          );
          await queue.enqueue(
            uid: testUid,
            entityType: 'highlight',
            entityId: hlId,
            canonicalKey: identity.canonicalKey,
            operation: 'upsert',
            payload: {'color': '#4CAF50', 'updated_at': t3},
          );

          // 3. Reconexión: vaciar cola contra demo-verbum
          final processed = await queue.flush((op) async {
            final col = op.entityType == 'note' ? 'notes' : 'highlights';
            if (op.operation == 'delete') {
              await deleteDoc(col, op.entityId);
            } else {
              await patchDoc(col, op.entityId, op.payload);
            }
          }, uid: testUid);

          expect(processed, equals(2));
          expect(await queue.loadQueue(uid: testUid), isEmpty);

          // Verificar resultado remoto real en demo-verbum
          final remoteNote = await getDoc('notes', noteId);
          expect(remoteNote, isNull);

          final remoteHl = await getDoc('highlights', hlId);
          expect(remoteHl, isNotNull);
          expect(remoteHl!['color'], equals('#4CAF50'));
          expect(remoteHl['canonical_key'], equals(identity.canonicalKey));
        } finally {
          await deleteDoc('notes', noteId);
          await deleteDoc('highlights', hlId);
          httpClient.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
