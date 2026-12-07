import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:verbum/core/database/database_helper.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late BibleCorpusIndex rvr09Corpus;
  late LegacyVerseIdResolver resolver;
  late Directory tempDir;
  late Database db;
  late ProfileRepository repo;

  final now = DateTime.utc(2026, 12, 6, 18, 0, 0);
  final psalm101 = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 19,
    capitulo: 101,
    versiculo: 1,
  );
  final prov1 = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 20,
    capitulo: 1,
    versiculo: 1,
  );

  setUpAll(() {
    rvr09Corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: rvr09Corpus);
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('verbum_profile_sqlite_v3_');
    final dbPath = p.join(tempDir.path, 'verbum_profile_test.db');
    db = await DatabaseHelper.instance.openAtPath(dbPath);
    repo = ProfileRepository(
      databaseOverride: db,
      legacyResolver: resolver,
      isAuthenticatedOverride: true,
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ProfileRepository SQLite v3 - Salmos 101:1 vs Proverbios 1:1', () {
    test('Guarda con toExtendedMap() y consulta por clave canónica separando Salmos 101:1 y Proverbios 1:1', () async {
      await repo.saveHighlightSqlite(
        UserHighlight.withIdentity(
          perfilId: 1,
          identity: psalm101,
          color: '#FFEB3B',
          fechaCreacion: now,
        ),
      );
      await repo.saveHighlightSqlite(
        UserHighlight.withIdentity(
          perfilId: 1,
          identity: prov1,
          color: '#4CAF50',
          fechaCreacion: now,
        ),
      );

      final hlPsalm = await repo.getHighlightByCanonicalKeySqlite('RVR09:19:101:1');
      final hlProv = await repo.getHighlightByCanonicalKeySqlite('RVR09:20:1:1');

      expect(hlPsalm, isNotNull);
      expect(hlProv, isNotNull);
      expect(hlPsalm!.color, equals('#FFEB3B'));
      expect(hlProv!.color, equals('#4CAF50'));
      expect(hlPsalm.canonicalKey, equals('RVR09:19:101:1'));
      expect(hlProv.canonicalKey, equals('RVR09:20:1:1'));
      expect(hlPsalm.editionCode, equals('RVR09'));
      expect(hlPsalm.schemaVersion, equals(2));
      expect(hlPsalm.libroId, equals(19));
      expect(hlPsalm.capitulo, equals(101));
      expect(hlPsalm.versiculo, equals(1));
      expect(hlProv.libroId, equals(20));
      expect(hlProv.capitulo, equals(1));
      expect(hlProv.versiculo, equals(1));

      // Consulta por capítulo también los mantiene estrictamente separados
      final psalmChapterHls = await repo.getHighlightsForChapterSqlite(19, 101);
      final provChapterHls = await repo.getHighlightsForChapterSqlite(20, 1);
      expect(psalmChapterHls.length, equals(1));
      expect(psalmChapterHls.first.canonicalKey, equals('RVR09:19:101:1'));
      expect(provChapterHls.length, equals(1));
      expect(provChapterHls.first.canonicalKey, equals('RVR09:20:1:1'));
    });

    test('Garantiza un único subrayado activo por usuario y versículo, sin afectar otros usuarios ni versículos', () async {
      // Usuario 1 subraya Salmos 101:1 en amarillo y luego cambia a azul
      await repo.saveHighlightSqlite(
        UserHighlight.withIdentity(
          perfilId: 1,
          identity: psalm101,
          color: '#FFEB3B',
          fechaCreacion: now,
        ),
      );
      await repo.saveHighlightSqlite(
        UserHighlight.withIdentity(
          perfilId: 1,
          identity: psalm101,
          color: '#2196F3',
          fechaCreacion: now.add(const Duration(seconds: 5)),
        ),
      );

      // Usuario 2 subraya el mismo versículo (Salmos 101:1) en rosa
      await repo.saveHighlightSqlite(
        UserHighlight.withIdentity(
          perfilId: 2,
          identity: psalm101,
          color: '#E91E63',
          fechaCreacion: now,
        ),
      );

      // Usuario 1 subraya Proverbios 1:1 (mismo ID legado 2001001) en verde
      await repo.saveHighlightSqlite(
        UserHighlight.withIdentity(
          perfilId: 1,
          identity: prov1,
          color: '#4CAF50',
          fechaCreacion: now,
        ),
      );

      final rowsUser1Psalm = await db.query(
        'subrayados',
        where: 'perfil_id = ? AND canonical_key = ? AND deleted_at IS NULL',
        whereArgs: [1, 'RVR09:19:101:1'],
      );
      expect(rowsUser1Psalm.length, equals(1));
      expect(rowsUser1Psalm.first['color'], equals('#2196F3'));

      final user2Psalm = await repo.getHighlightByCanonicalKeySqlite(
        'RVR09:19:101:1',
        perfilId: 2,
      );
      expect(user2Psalm?.color, equals('#E91E63'));

      final user1Prov = await repo.getHighlightByCanonicalKeySqlite(
        'RVR09:20:1:1',
        perfilId: 1,
      );
      expect(user1Prov?.color, equals('#4CAF50'));
    });

    test('Permite múltiples notas diferentes por versículo separando Salmos 101:1 y Proverbios 1:1', () async {
      await repo.saveNoteSqlite(
        UserNote.withIdentity(
          perfilId: 1,
          identity: psalm101,
          contenido: 'Primera nota sobre Salmos 101:1',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
      );
      await repo.saveNoteSqlite(
        UserNote.withIdentity(
          perfilId: 1,
          identity: psalm101,
          contenido: 'Segunda nota sobre Salmos 101:1',
          fechaCreacion: now.add(const Duration(minutes: 1)),
          fechaModificacion: now.add(const Duration(minutes: 1)),
        ),
      );
      await repo.saveNoteSqlite(
        UserNote.withIdentity(
          perfilId: 1,
          identity: prov1,
          contenido: 'Nota sobre Proverbios 1:1',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
      );

      final psalmNotes = await repo.getNotesByCanonicalKeySqlite('RVR09:19:101:1');
      final provNotes = await repo.getNotesByCanonicalKeySqlite('RVR09:20:1:1');

      expect(psalmNotes.length, equals(2));
      expect(
        psalmNotes.map((n) => n.contenido).toSet(),
        equals({
          'Primera nota sobre Salmos 101:1',
          'Segunda nota sobre Salmos 101:1',
        }),
      );
      expect(provNotes.length, equals(1));
      expect(provNotes.first.contenido, equals('Nota sobre Proverbios 1:1'));
    });
  });

  group('ProfileRepository SQLite v3 - LegacyVerseIdResolver y protección de ambiguos', () {
    test('Recupera registros históricos inequívocos (101001 y 2019176) sin mutar la base SQLite', () async {
      // Insertar registros históricos v1/v2 sin canonical_key
      await db.insert('subrayados', {
        'remote_id': 'hl_v_101001',
        'perfil_id': 1,
        'versiculo_id': 101001, // Génesis 1:1 (inequívoco)
        'color': '#FFEB3B',
        'fecha_creacion': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      });
      await db.insert('subrayados', {
        'remote_id': 'hl_v_2019176',
        'perfil_id': 1,
        'versiculo_id': 2019176, // Salmos 119:176 (desambiguado por corpus real RVR09)
        'color': '#9C27B0',
        'fecha_creacion': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      });
      await db.insert('notas', {
        'remote_id': 'note_legacy_gen1',
        'perfil_id': 1,
        'versiculo_id': 101001,
        'contenido': 'Nota histórica en Génesis 1:1',
        'fecha_creacion': now.toIso8601String(),
        'fecha_modificacion': now.toIso8601String(),
      });

      final genHl = await repo.getHighlightByCanonicalKeySqlite('RVR09:1:1:1');
      expect(genHl, isNotNull);
      expect(genHl!.canonicalKey, equals('RVR09:1:1:1'));
      expect(genHl.color, equals('#FFEB3B'));

      final psalm119Hls = await repo.getHighlightsForChapterSqlite(19, 119);
      expect(psalm119Hls.length, equals(1));
      expect(psalm119Hls.first.canonicalKey, equals('RVR09:19:119:176'));
      expect(psalm119Hls.first.color, equals('#9C27B0'));

      final genNotes = await repo.getNotesByCanonicalKeySqlite('RVR09:1:1:1');
      expect(genNotes.length, equals(1));
      expect(genNotes.first.contenido, equals('Nota histórica en Génesis 1:1'));

      // Verificar que SQLite no fue mutado (no se convirtió automáticamente en disco)
      final rawRows = await db.query('subrayados', where: 'canonical_key IS NULL');
      expect(rawRows.length, equals(2));
    });

    test('Conserva intactos los registros ambiguos (2001001) y jamás los asigna a Salmos 101:1 ni Proverbios 1:1', () async {
      await db.insert('subrayados', {
        'id': 50,
        'remote_id': 'hl_v_2001001',
        'perfil_id': 1,
        'versiculo_id': 2001001,
        'color': '#FFEB3B',
        'fecha_creacion': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      });
      await db.insert('notas', {
        'id': 60,
        'remote_id': 'note_legacy_ambig',
        'perfil_id': 1,
        'versiculo_id': 2001001,
        'contenido': 'Nota ambigua sin metadatos',
        'fecha_creacion': now.toIso8601String(),
        'fecha_modificacion': now.toIso8601String(),
      });

      // Ninguna consulta por clave canónica o capítulo debe apropiarse del registro ambiguo
      expect(await repo.getHighlightByCanonicalKeySqlite('RVR09:19:101:1'), isNull);
      expect(await repo.getHighlightByCanonicalKeySqlite('RVR09:20:1:1'), isNull);
      expect(await repo.getHighlightsForChapterSqlite(19, 101), isEmpty);
      expect(await repo.getHighlightsForChapterSqlite(20, 1), isEmpty);
      expect(await repo.getNotesByCanonicalKeySqlite('RVR09:19:101:1'), isEmpty);
      expect(await repo.getNotesByCanonicalKeySqlite('RVR09:20:1:1'), isEmpty);

      // Guardar un subrayado v3 en Salmos 101:1 NO debe borrar ni alterar la fila ambigua
      await repo.saveHighlightSqlite(
        UserHighlight.withIdentity(
          perfilId: 1,
          identity: psalm101,
          color: '#2196F3',
          fechaCreacion: now,
        ),
      );

      final ambiguousHlRows = await db.query('subrayados', where: 'id = ?', whereArgs: [50]);
      expect(ambiguousHlRows.length, equals(1));
      expect(ambiguousHlRows.first['versiculo_id'], equals(2001001));
      expect(ambiguousHlRows.first['canonical_key'], isNull);
      expect(ambiguousHlRows.first['color'], equals('#FFEB3B'));

      // getAllNotesSqlite conserva la nota ambigua con canonicalKey == null e identity == null
      final allNotes = await repo.getAllNotesSqlite();
      expect(allNotes.length, equals(1));
      expect(allNotes.first.versiculoId, equals(2001001));
      expect(allNotes.first.canonicalKey, isNull);
      expect(allNotes.first.identity, isNull);
    });
  });
}
