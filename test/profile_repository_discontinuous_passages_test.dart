import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late BibleCorpusIndex corpus;
  late LegacyVerseIdResolver resolver;
  late Directory tempDir;

  setUpAll(() {
    corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: corpus);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('verbum_discont_repo_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  SavedPassage buildPsalm23Full({
    required String remoteId,
    List<String>? verseKeys,
  }) {
    final texts = [
      for (int v = 1; v <= 6; v++) '$v ${corpus.getVerseText(19, 23, v)}',
    ].join(' ');
    return SavedPassage(
      remoteId: remoteId,
      perfilId: 1,
      titulo: 'El Buen Pastor',
      referenciaInicio: 'Sal 23:1',
      referenciaFin: 'Sal 23:6',
      libroId: 19,
      capituloInicio: 23,
      versiculoInicio: 1,
      capituloFin: 23,
      versiculoFin: 6,
      textoSnapshot: texts,
      etiqueta: 'Paz',
      color: '#2E7D32',
      fechaGuardado: DateTime.utc(2026, 12, 7, 10, 0),
      notas: 'Salmo completo de confianza',
      editionCode: 'RVR09',
      schemaVersion: 2,
      canonicalStartKey: 'RVR09:19:23:1',
      canonicalEndKey: 'RVR09:19:23:6',
      verseKeys: verseKeys,
    );
  }

  group('ProfileRepository SQLite v4 - Pasajes discontinuos (Salmos 23:1-2,4-6)', () {
    test('Persiste verse_keys_json, actualiza por remoteId sin duplicar, excluye versículo retirado y sobrevive reapertura', () async {
      final dbPath = p.join(tempDir.path, 'verbum_v4_discont.db');
      final db = await DatabaseHelper.instance.openAtPath(dbPath);

      final repo = ProfileRepository(
        databaseOverride: db,
        legacyResolver: resolver,
        isAuthenticatedOverride: true,
        uidOverride: 'uid_alice_local',
      );

      // 1. Guardar pasaje continuo histórico (verseKeys == null)
      final original = buildPsalm23Full(remoteId: 'psg_sal23_sqlite', verseKeys: null);
      await repo.savePassage(original);

      // 2. Quitar versículo 3 -> Sal 23:1-2,4-6 y actualizar sin id local para verificar cero duplicados
      final discont = original.removeVerse('RVR09:19:23:3', corpus: corpus)!;
      await repo.updateSavedPassage(discont.copyWith(id: null));

      final rows = await db.query('pasajes_guardados');
      expect(rows.length, equals(1));
      expect(rows.first['remote_id'], equals('psg_sal23_sqlite'));
      expect(rows.first['verse_keys_json'], isNotNull);

      // 3. Consultas por clave canónica excluyen Sal 23:3 e incluyen 1, 2, 4, 5, 6
      expect(await repo.getPassagesByCanonicalKey('RVR09:19:23:3'), isEmpty);
      for (final v in [1, 2, 4, 5, 6]) {
        final found = await repo.getPassagesByCanonicalKey('RVR09:19:23:$v');
        expect(found.length, equals(1));
        expect(found.first.remoteId, equals('psg_sal23_sqlite'));
        expect(found.first.referenciaCompleta, equals('Sal 23:1-2,4-6'));
      }

      await db.close();

      // 4. Reapertura real de SQLite v4 -> pasaje discontinuo intacto sin duplicados
      final reopenedDb = await DatabaseHelper.instance.openAtPath(dbPath);
      final reopenedRepo = ProfileRepository(
        databaseOverride: reopenedDb,
        legacyResolver: resolver,
        isAuthenticatedOverride: true,
        uidOverride: 'uid_alice_local',
      );

      final afterReopen = await reopenedRepo.getSavedPassages();
      expect(afterReopen.length, equals(1));
      expect(afterReopen.first.remoteId, equals('psg_sal23_sqlite'));
      expect(afterReopen.first.referenciaCompleta, equals('Sal 23:1-2,4-6'));
      expect(afterReopen.first.titulo, equals('El Buen Pastor'));
      expect(afterReopen.first.etiqueta, equals('Paz'));
      expect(afterReopen.first.color, equals('#2E7D32'));
      expect(afterReopen.first.verseKeys, equals([
        'RVR09:19:23:1',
        'RVR09:19:23:2',
        'RVR09:19:23:4',
        'RVR09:19:23:5',
        'RVR09:19:23:6',
      ]));
      expect(await reopenedRepo.getPassagesByCanonicalKey('RVR09:19:23:3'), isEmpty);

      await reopenedDb.close();
    });

    test('Rechaza selecciones vacías o inválidas sin modificar el registro original', () async {
      final dbPath = p.join(tempDir.path, 'verbum_v4_validation.db');
      final db = await DatabaseHelper.instance.openAtPath(dbPath);

      final repo = ProfileRepository(
        databaseOverride: db,
        legacyResolver: resolver,
        isAuthenticatedOverride: true,
        uidOverride: 'uid_alice_local',
      );

      final base = buildPsalm23Full(remoteId: 'psg_sal23_valid')
          .removeVerse('RVR09:19:23:3', corpus: corpus)!;
      await repo.savePassage(base);

      // Vacía explícita ([])
      await expectLater(
        repo.updateSavedPassage(base.copyWith(verseKeys: const [])),
        throwsArgumentError,
      );
      // Desordenada
      await expectLater(
        repo.updateSavedPassage(base.copyWith(verseKeys: const ['RVR09:19:23:4', 'RVR09:19:23:1'])),
        throwsArgumentError,
      );
      // Duplicada
      await expectLater(
        repo.updateSavedPassage(base.copyWith(verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:1'])),
        throwsArgumentError,
      );
      // Inexistente en corpus real
      await expectLater(
        repo.updateSavedPassage(base.copyWith(verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:99'])),
        throwsArgumentError,
      );

      // El registro original permanece intacto tanto en SQLite como en SharedPreferences
      final stored = await repo.getSavedPassages();
      expect(stored.length, equals(1));
      expect(stored.first.referenciaCompleta, equals('Sal 23:1-2,4-6'));
      expect(stored.first.verseKeys, equals(base.verseKeys));

      await db.close();
    });
  });

  group('ProfileRepository Web (SharedPreferences) - Aislamiento por UID, históricos y tombstones', () {
    test('Guarda verse_keys por UID, conserva históricos y tombstones y aísla entre usuarios', () async {
      final repoA = ProfileRepository(
        legacyResolver: resolver,
        isAuthenticatedOverride: true,
        uidOverride: 'uid_a',
      );
      final repoB = ProfileRepository(
        legacyResolver: resolver,
        isAuthenticatedOverride: true,
        uidOverride: 'uid_b',
      );

      // uid_a guarda: 1) histórico (verseKeys == null), 2) discontinuo (Sal 23:1-2,4-6), 3) pasaje a eliminar
      final historicalA = SavedPassage(
        remoteId: 'psg_a_hist_sal101',
        referenciaInicio: 'Sal 101:1',
        libroId: 19,
        capituloInicio: 101,
        versiculoInicio: 1,
        textoSnapshot: corpus.getVerseText(19, 101, 1)!,
        etiqueta: 'Estudio',
        color: '#D4AF37',
        fechaGuardado: DateTime.utc(2026, 12, 6),
        editionCode: 'RVR09',
        schemaVersion: 2,
        verseKeys: null,
      );
      final discontA = buildPsalm23Full(remoteId: 'psg_a_sal23_discont')
          .removeVerse('RVR09:19:23:3', corpus: corpus)!;
      final toDeleteA = SavedPassage(
        remoteId: 'psg_a_deleted_pr1',
        referenciaInicio: 'Pr 1:1',
        libroId: 20,
        capituloInicio: 1,
        versiculoInicio: 1,
        textoSnapshot: corpus.getVerseText(20, 1, 1)!,
        etiqueta: 'Sabiduría',
        color: '#2E7D32',
        fechaGuardado: DateTime.utc(2026, 12, 5),
        editionCode: 'RVR09',
        schemaVersion: 2,
      );

      // uid_b guarda su propio pasaje
      final passageB = SavedPassage(
        remoteId: 'psg_b_sal23_full',
        referenciaInicio: 'Sal 23:1',
        referenciaFin: 'Sal 23:6',
        libroId: 19,
        capituloInicio: 23,
        versiculoInicio: 1,
        capituloFin: 23,
        versiculoFin: 6,
        textoSnapshot: 'Salmo 23 de uid_b',
        etiqueta: 'Paz',
        color: '#2E7D32',
        fechaGuardado: DateTime.utc(2026, 12, 7),
        editionCode: 'RVR09',
        schemaVersion: 2,
      );

      // Usar SharedPreferences puro (sin SQLite) simulando Web
      SharedPreferences.setMockInitialValues({
        ProfileRepository.passagesPrefsKeyForUid('uid_a'): [
          jsonEncode(historicalA.toExtendedMap()),
          jsonEncode(discontA.toExtendedMap()),
          jsonEncode(toDeleteA.toExtendedMap()),
        ],
        ProfileRepository.passagesPrefsKeyForUid('uid_b'): [
          jsonEncode(passageB.toExtendedMap()),
        ],
      });

      // Eliminar pasaje de uid_a -> genera tombstone en verbum_deleted_passages_uid_a
      await repoA.deleteSavedPassage(0, remoteId: 'psg_a_deleted_pr1');

      // Recargar uid_a
      final passagesA = await repoA.getSavedPassages();
      expect(passagesA.length, equals(2));
      expect(
        passagesA.map((p) => p.remoteId).toSet(),
        equals({'psg_a_hist_sal101', 'psg_a_sal23_discont'}),
      );

      final loadedHist = passagesA.firstWhere((p) => p.remoteId == 'psg_a_hist_sal101');
      final loadedDiscont = passagesA.firstWhere((p) => p.remoteId == 'psg_a_sal23_discont');
      expect(loadedHist.verseKeys, isNull);
      expect(loadedHist.isHistoricalContinuousRange, isTrue);
      expect(loadedDiscont.referenciaCompleta, equals('Sal 23:1-2,4-6'));
      expect(loadedDiscont.notas, equals('Salmo completo de confianza'));

      // Consulta por clave canónica en uid_a excluye Sal 23:3 y Pr 1:1 (eliminado)
      expect(await repoA.getPassagesByCanonicalKey('RVR09:19:23:3'), isEmpty);
      expect(await repoA.getPassagesByCanonicalKey('RVR09:20:1:1'), isEmpty);
      expect((await repoA.getPassagesByCanonicalKey('RVR09:19:23:4')).length, equals(1));

      // uid_b permanece completamente aislado e incluye Sal 23:3 en su pasaje continuo
      final passagesB = await repoB.getSavedPassages();
      expect(passagesB.length, equals(1));
      expect(passagesB.first.remoteId, equals('psg_b_sal23_full'));
      expect((await repoB.getPassagesByCanonicalKey('RVR09:19:23:3')).length, equals(1));
    });
  });
}
