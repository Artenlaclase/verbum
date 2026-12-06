import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/id_generator.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/reading_history.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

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
  });

  group('IdGenerator - Unicidad e Idempotencia', () {
    test('uuidV4 genera identificadores únicos con formato RFC 4122', () {
      final a = IdGenerator.uuidV4();
      final b = IdGenerator.uuidV4();
      expect(a, isNot(equals(b)));
      expect(a.length, 36);
    });

    test('deterministicId produce siempre el mismo ID para la misma clave', () {
      final id1 = IdGenerator.deterministicId('note', '43003016|Mi nota|2026-01-01');
      final id2 = IdGenerator.deterministicId('note', '43003016|Mi nota|2026-01-01');
      final id3 = IdGenerator.deterministicId('note', '43003016|Otra nota|2026-01-01');
      expect(id1, equals(id2));
      expect(id1, isNot(equals(id3)));
    });
  });

  group('SyncQueueService - Cola offline, deduplicación y reintentos', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('Deduplica por (entityType, entityId) y delete reemplaza upsert pendiente', () async {
      final queue = SyncQueueService.instance;
      await queue.clear();

      await queue.enqueue(
        entityType: 'passage',
        entityId: 'psg_1',
        operation: 'upsert',
        payload: {'titulo': 'Salmo 23'},
      );
      await queue.enqueue(
        entityType: 'passage',
        entityId: 'psg_1',
        operation: 'delete',
        payload: {'remote_id': 'psg_1'},
      );

      final ops = await queue.loadQueue();
      expect(ops.length, 1);
      expect(ops.first.operation, 'delete');
    });

    test('Reintenta operaciones fallidas y vacía cola cuando la red vuelve', () async {
      final queue = SyncQueueService.instance;
      await queue.clear();

      await queue.enqueue(
        entityType: 'note',
        entityId: 'note_1',
        operation: 'upsert',
        payload: {'contenido': 'Reflexión'},
      );

      // Primer intento falla (sin conexión)
      final processedFail = await queue.flush((op) async {
        throw Exception('Sin conexión');
      });
      expect(processedFail, 0);
      final afterFail = await queue.loadQueue();
      expect(afterFail.length, 1);
      expect(afterFail.first.retryCount, 1);
      expect(queue.state.value.status, SyncStatusKind.error);

      // Segundo intento exitoso
      final processedOk = await queue.flush((op) async {});
      expect(processedOk, 1);
      expect(await queue.loadQueue(), isEmpty);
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
  });
}
