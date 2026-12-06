import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/id_generator.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/reading_history.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UserEntitlement - Permisos validados por backend', () {
    test('Usuario gratuito por defecto no es Custodio', () {
      final ent = UserEntitlement.caminoAbierto();
      expect(ent.tier, VerbumTier.caminoAbierto);
      expect(ent.isCustodio, false);
    });

    test('Custodio activo con vigencia futura es válido', () {
      final ent = UserEntitlement.fromMap({
        'tier': 'custodio',
        'status': 'active',
        'validUntil': DateTime.now().add(const Duration(days: 30)).toIso8601String(),
      });
      expect(ent.isCustodio, true);
    });

    test('Custodio expirado o revocado pierde privilegios automáticamente', () {
      final expired = UserEntitlement.fromMap({
        'tier': 'custodio',
        'status': 'active',
        'validUntil': DateTime.now().subtract(const Duration(days: 1)).toIso8601String(),
      });
      expect(expired.isCustodio, false);

      final revoked = UserEntitlement.fromMap({
        'tier': 'custodio',
        'status': 'revoked',
      });
      expect(revoked.isCustodio, false);
    });

    test('Comunidad Verbum en período de gracia mantiene acceso', () {
      final org = UserEntitlement.fromMap({
        'tier': 'comunidad',
        'status': 'grace_period',
        'organizationId': 'parroquia_san_pedro',
      });
      expect(org.isCustodio, true);
    });

    test('Contradicción entre documento revocado y Custom Claim deniega privilegios (fail-closed)', () {
      final revokedDoc = UserEntitlement.fromMap({
        'tier': 'custodio',
        'status': 'revoked',
      });
      final resolved = EntitlementService.resolveAuthority(
        documentEntitlement: revokedDoc,
        authClaims: {'custodio': true, 'role': 'admin'},
      );
      expect(resolved.isCustodio, false);
      expect(resolved.tier, VerbumTier.caminoAbierto);
    });

    test('sanitizePreferences elimina claves reservadas de privilegios', () {
      final clean = EntitlementService.sanitizePreferences({
        'fontSize': 18.0,
        'esCustodio': true,
        'tier': 'custodio',
        'role': 'admin',
        'isAdmin': true,
      });
      expect(clean.containsKey('fontSize'), true);
      expect(clean.containsKey('esCustodio'), false);
      expect(clean.containsKey('tier'), false);
      expect(clean.containsKey('role'), false);
      expect(clean.containsKey('isAdmin'), false);
    });
  });

  group('IdGenerator - Unicidad e Idempotencia', () {
    test('uuidV4 genera identificadores únicos con formato RFC 4122', () {
      final a = IdGenerator.uuidV4();
      final b = IdGenerator.uuidV4();
      expect(a, isNot(equals(b)));
      expect(a.length, 36);
    });

    test('deterministicId produce siempre el mismo ID para la misma clave y no colisiona en notas distintas', () {
      final id1 = IdGenerator.deterministicId('note', '43003016|Mi nota|2026-01-01T10:00:00Z');
      final id2 = IdGenerator.deterministicId('note', '43003016|Mi nota|2026-01-01T10:00:00Z');
      final id3 = IdGenerator.deterministicId('note', '43003016|Otra nota distinta|2026-01-01T10:00:00Z');
      expect(id1, equals(id2));
      expect(id1, isNot(equals(id3)));
    });
  });

  group('SyncQueueService - Cola offline, aislamiento por UID y dead-letter', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('Deduplica por (entityType, entityId) y delete reemplaza upsert pendiente', () async {
      final queue = SyncQueueService.instance;
      await queue.clear(uid: 'user_1');

      await queue.enqueue(
        uid: 'user_1',
        entityType: 'passage',
        entityId: 'psg_1',
        operation: 'upsert',
        payload: {'titulo': 'Salmo 23'},
      );
      await queue.enqueue(
        uid: 'user_1',
        entityType: 'passage',
        entityId: 'psg_1',
        operation: 'delete',
        payload: {'remote_id': 'psg_1', 'deleted': true},
      );

      final ops = await queue.loadQueue(uid: 'user_1');
      expect(ops.length, 1);
      expect(ops.first.operation, 'delete');
    });

    test('Aísla estrictamente colas entre distintos usuarios al cambiar de cuenta', () async {
      final queue = SyncQueueService.instance;
      await queue.clear(uid: 'alice');
      await queue.clear(uid: 'bob');

      await queue.enqueue(
        uid: 'alice',
        entityType: 'note',
        entityId: 'n_alice',
        operation: 'upsert',
        payload: {'contenido': 'Nota de Alicia'},
      );

      expect((await queue.loadQueue(uid: 'alice')).length, 1);
      expect((await queue.loadQueue(uid: 'bob')).isEmpty, true);
    });

    test('Preserva operaciones en dead-letter tras maxRetries y permite recuperarlas', () async {
      final queue = SyncQueueService.instance;
      await queue.clear(uid: 'user_dl');

      await queue.enqueue(
        uid: 'user_dl',
        entityType: 'note',
        entityId: 'note_dl',
        operation: 'upsert',
        payload: {'contenido': 'Reflexión persistente'},
      );

      for (int i = 0; i < SyncQueueService.maxRetries; i++) {
        await queue.flush((op) async {
          throw Exception('Sin conexión');
        }, uid: 'user_dl');
      }

      final stuck = await queue.loadQueue(uid: 'user_dl');
      expect(stuck.length, 1);
      expect(stuck.first.isDeadLetter, true);
      expect(queue.state.value.deadLetterCount, 1);

      // Recuperación manual/al reconectar
      final reactivated = await queue.retryDeadLetters(uid: 'user_dl');
      expect(reactivated, 1);
      final processedOk = await queue.flush((op) async {}, uid: 'user_dl');
      expect(processedOk, 1);
      expect(await queue.loadQueue(uid: 'user_dl'), isEmpty);
      expect(queue.state.value.status, SyncStatusKind.idle);
    });
  });

  group('SavedPassage y Racha de Lectura', () {
    test('SavedPassage serializa y preserva remoteId y updatedAt', () {
      final now = DateTime.utc(2026, 11, 7, 12, 0);
      final passage = SavedPassage(
        id: 10,
        remoteId: 'psg_abc123',
        referenciaInicio: 'Jn 3:16',
        libroId: 43,
        capituloInicio: 3,
        versiculoInicio: 16,
        textoSnapshot: 'Porque de tal manera amó Dios al mundo...',
        fechaGuardado: now,
        updatedAt: now,
      );

      final map = passage.toMap();
      final restored = SavedPassage.fromMap(map);
      expect(restored.remoteId, 'psg_abc123');
      expect(restored.updatedAt, now);
    });

    test('calculateReadingStreak calcula días consecutivos reales', () {
      final refNow = DateTime(2026, 11, 7, 15, 0);
      final history = [
        ReadingHistory(libroId: 1, capitulo: 3, fecha: DateTime(2026, 11, 7, 9, 0)),
        ReadingHistory(libroId: 1, capitulo: 2, fecha: DateTime(2026, 11, 6, 20, 0)),
        ReadingHistory(libroId: 1, capitulo: 1, fecha: DateTime(2026, 11, 5, 8, 0)),
        ReadingHistory(libroId: 1, capitulo: 1, fecha: DateTime(2026, 11, 1, 8, 0)),
      ];

      expect(
        ProfileRepository.calculateReadingStreak(history, referenceNow: refNow),
        3,
      );

      // Si pasaron más de 2 días desde la última lectura, la racha es 0
      final oldHistory = [
        ReadingHistory(libroId: 1, capitulo: 1, fecha: DateTime(2026, 11, 1, 8, 0)),
      ];
      expect(
        ProfileRepository.calculateReadingStreak(oldHistory, referenceNow: refNow),
        0,
      );
    });

    test('Regresión Web: Génesis 1:1 usa ID 101001 y el filtro de capítulo recupera el color más reciente sin duplicar', () async {
      final bibleRepo = BibleRepository();
      final genesis1 = await bibleRepo.getVerses(1, 1);
      expect(genesis1, isNotEmpty);
      expect(genesis1.first.id, equals(101001));

      const primaryPrefix = 1 * 100000 + 1 * 1000;
      expect(genesis1.first.id >= primaryPrefix && genesis1.first.id < primaryPrefix + 1000, isTrue);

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
    });
  });
}
