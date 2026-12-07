import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BibleCorpusIndex rvr09Corpus;
  late LegacyVerseIdResolver resolver;
  late ProfileRepository repo;

  final now = DateTime.utc(2026, 12, 6, 20, 0, 0);
  final psalm101Rvr = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 19,
    capitulo: 101,
    versiculo: 1,
  );
  final prov1Rvr = VerseIdentity(
    editionCode: 'RVR09',
    libroId: 20,
    capitulo: 1,
    versiculo: 1,
  );
  final psalm101Kjv = VerseIdentity(
    editionCode: 'KJV',
    libroId: 19,
    capitulo: 101,
    versiculo: 1,
  );

  setUpAll(() {
    rvr09Corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: rvr09Corpus);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = ProfileRepository(
      legacyResolver: resolver,
      isAuthenticatedOverride: true,
      uidOverride: 'uid_alice',
    );
  });

  group('ProfileRepository Web (SharedPreferences) - Salmos 101:1 vs Proverbios 1:1 y persistencia', () {
    test('Guarda con toExtendedMap(), separa Salmos 101:1 de Proverbios 1:1 y persiste tras recrear repositorio', () async {
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#FFEB3B',
          fechaCreacion: now,
        ),
        uid: 'uid_alice',
      );
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: prov1Rvr,
          color: '#4CAF50',
          fechaCreacion: now,
        ),
        uid: 'uid_alice',
      );

      // Simular recarga creando una nueva instancia de ProfileRepository
      final reloadedRepo = ProfileRepository(
        legacyResolver: resolver,
        isAuthenticatedOverride: true,
        uidOverride: 'uid_alice',
      );

      final hlPsalm = await reloadedRepo.getHighlightByCanonicalKeyWeb(
        'RVR09:19:101:1',
        uid: 'uid_alice',
      );
      final hlProv = await reloadedRepo.getHighlightByCanonicalKeyWeb(
        'RVR09:20:1:1',
        uid: 'uid_alice',
      );

      expect(hlPsalm, isNotNull);
      expect(hlProv, isNotNull);
      expect(hlPsalm!.color, equals('#FFEB3B'));
      expect(hlProv!.color, equals('#4CAF50'));
      expect(hlPsalm.canonicalKey, equals('RVR09:19:101:1'));
      expect(hlProv.canonicalKey, equals('RVR09:20:1:1'));

      final chPsalm = await reloadedRepo.getHighlightsForChapterWeb(
        19,
        101,
        uid: 'uid_alice',
      );
      final chProv = await reloadedRepo.getHighlightsForChapterWeb(
        20,
        1,
        uid: 'uid_alice',
      );
      expect(chPsalm.length, equals(1));
      expect(chPsalm.first.canonicalKey, equals('RVR09:19:101:1'));
      expect(chProv.length, equals(1));
      expect(chProv.first.canonicalKey, equals('RVR09:20:1:1'));
    });

    test('Garantiza un único subrayado sin duplicados y permite múltiples notas diferentes', () async {
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#FFEB3B',
          fechaCreacion: now,
        ),
        uid: 'uid_alice',
      );
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#2196F3',
          fechaCreacion: now.add(const Duration(seconds: 5)),
        ),
        uid: 'uid_alice',
      );
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#9C27B0',
          fechaCreacion: now.add(const Duration(seconds: 10)),
        ),
        uid: 'uid_alice',
      );
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: prov1Rvr,
          color: '#4CAF50',
          fechaCreacion: now,
        ),
        uid: 'uid_alice',
      );

      final prefs = await SharedPreferences.getInstance();
      final rawList =
          prefs.getStringList(ProfileRepository.highlightsPrefsKeyForUid('uid_alice')) ??
              [];
      expect(rawList.length, equals(2));

      final hlPsalm = await repo.getHighlightByCanonicalKeyWeb(
        'RVR09:19:101:1',
        uid: 'uid_alice',
      );
      expect(hlPsalm?.color, equals('#9C27B0'));

      // Múltiples notas diferentes en el mismo versículo
      await repo.saveNoteWeb(
        UserNote.withIdentity(
          identity: psalm101Rvr,
          contenido: 'Nota 1 en Salmos 101:1',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
        uid: 'uid_alice',
      );
      await repo.saveNoteWeb(
        UserNote.withIdentity(
          identity: psalm101Rvr,
          contenido: 'Nota 2 en Salmos 101:1',
          fechaCreacion: now.add(const Duration(minutes: 1)),
          fechaModificacion: now.add(const Duration(minutes: 1)),
        ),
        uid: 'uid_alice',
      );
      await repo.saveNoteWeb(
        UserNote.withIdentity(
          identity: prov1Rvr,
          contenido: 'Nota en Proverbios 1:1',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
        uid: 'uid_alice',
      );

      final psalmNotes = await repo.getNotesByCanonicalKeyWeb(
        'RVR09:19:101:1',
        uid: 'uid_alice',
      );
      final provNotes = await repo.getNotesByCanonicalKeyWeb(
        'RVR09:20:1:1',
        uid: 'uid_alice',
      );
      expect(psalmNotes.length, equals(2));
      expect(
        psalmNotes.map((n) => n.contenido).toSet(),
        equals({'Nota 1 en Salmos 101:1', 'Nota 2 en Salmos 101:1'}),
      );
      expect(provNotes.length, equals(1));
      expect(provNotes.first.contenido, equals('Nota en Proverbios 1:1'));
    });
  });

  group('ProfileRepository Web (SharedPreferences) - Aislamiento por UID y edición bíblica', () {
    test('Aísla estrictamente subrayados y notas entre cuentas (UID) y entre ediciones (RVR09 vs KJV)', () async {
      // Alice guarda en RVR09 y en KJV
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#FFEB3B',
          fechaCreacion: now,
        ),
        uid: 'uid_alice',
      );
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: psalm101Kjv,
          color: '#E91E63',
          fechaCreacion: now,
        ),
        uid: 'uid_alice',
      );
      await repo.saveNoteWeb(
        UserNote.withIdentity(
          identity: psalm101Rvr,
          contenido: 'Nota Alice RVR09',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
        uid: 'uid_alice',
      );
      await repo.saveNoteWeb(
        UserNote.withIdentity(
          identity: psalm101Kjv,
          contenido: 'Nota Alice KJV',
          fechaCreacion: now,
          fechaModificacion: now,
        ),
        uid: 'uid_alice',
      );

      // Bob guarda su propio subrayado en RVR09:19:101:1
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#2196F3',
          fechaCreacion: now,
        ),
        uid: 'uid_bob',
      );

      // Aislamiento por UID
      final aliceHl = await repo.getHighlightByCanonicalKeyWeb(
        'RVR09:19:101:1',
        uid: 'uid_alice',
      );
      final bobHl = await repo.getHighlightByCanonicalKeyWeb(
        'RVR09:19:101:1',
        uid: 'uid_bob',
      );
      expect(aliceHl?.color, equals('#FFEB3B'));
      expect(bobHl?.color, equals('#2196F3'));
      expect(
        await repo.getNotesByCanonicalKeyWeb('RVR09:19:101:1', uid: 'uid_bob'),
        isEmpty,
      );

      // Aislamiento por edición bíblica dentro del mismo UID
      final aliceRvrChapter = await repo.getHighlightsForChapterWeb(
        19,
        101,
        uid: 'uid_alice',
        editionCode: 'RVR09',
      );
      final aliceKjvChapter = await repo.getHighlightsForChapterWeb(
        19,
        101,
        uid: 'uid_alice',
        editionCode: 'KJV',
      );
      expect(aliceRvrChapter.length, equals(1));
      expect(aliceRvrChapter.first.canonicalKey, equals('RVR09:19:101:1'));
      expect(aliceRvrChapter.first.color, equals('#FFEB3B'));

      expect(aliceKjvChapter.length, equals(1));
      expect(aliceKjvChapter.first.canonicalKey, equals('KJV:19:101:1'));
      expect(aliceKjvChapter.first.color, equals('#E91E63'));

      final aliceRvrNotes = await repo.getNotesByCanonicalKeyWeb(
        'RVR09:19:101:1',
        uid: 'uid_alice',
      );
      final aliceKjvNotes = await repo.getNotesByCanonicalKeyWeb(
        'KJV:19:101:1',
        uid: 'uid_alice',
      );
      expect(aliceRvrNotes.length, equals(1));
      expect(aliceRvrNotes.first.contenido, equals('Nota Alice RVR09'));
      expect(aliceKjvNotes.length, equals(1));
      expect(aliceKjvNotes.first.contenido, equals('Nota Alice KJV'));
    });
  });

  group('ProfileRepository Web (SharedPreferences) - LegacyVerseIdResolver y registros ambiguos', () {
    test('Recupera históricos inequívocos (101001 y 2019176) y conserva intactos los ambiguos (2001001)', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        ProfileRepository.highlightsPrefsKeyForUid('uid_alice'),
        [
          jsonEncode({
            'uid': 'uid_alice',
            'remote_id': 'hl_v_101001',
            'perfil_id': 1,
            'versiculo_id': 101001, // Génesis 1:1 (inequívoco)
            'color': '#FFEB3B',
            'fecha_creacion': now.toIso8601String(),
          }),
          jsonEncode({
            'uid': 'uid_alice',
            'remote_id': 'hl_v_2019176',
            'perfil_id': 1,
            'versiculo_id': 2019176, // Salmos 119:176 (desambiguado por corpus RVR09)
            'color': '#9C27B0',
            'fecha_creacion': now.toIso8601String(),
          }),
          jsonEncode({
            'uid': 'uid_alice',
            'remote_id': 'hl_v_2001001',
            'perfil_id': 1,
            'versiculo_id': 2001001, // Ambiguo: Salmos 101:1 vs Proverbios 1:1
            'color': '#4CAF50',
            'fecha_creacion': now.toIso8601String(),
          }),
        ],
      );
      await prefs.setStringList(
        ProfileRepository.notesPrefsKeyForUid('uid_alice'),
        [
          jsonEncode({
            'uid': 'uid_alice',
            'remote_id': 'note_legacy_gen1',
            'perfil_id': 1,
            'versiculo_id': 101001,
            'contenido': 'Nota histórica Génesis 1:1',
            'fecha_creacion': now.toIso8601String(),
            'fecha_modificacion': now.toIso8601String(),
          }),
          jsonEncode({
            'uid': 'uid_alice',
            'remote_id': 'note_legacy_ambig',
            'perfil_id': 1,
            'versiculo_id': 2001001,
            'contenido': 'Nota histórica ambigua',
            'fecha_creacion': now.toIso8601String(),
            'fecha_modificacion': now.toIso8601String(),
          }),
        ],
      );

      // Inequívocos recuperados correctamente
      final genHl = await repo.getHighlightByCanonicalKeyWeb(
        'RVR09:1:1:1',
        uid: 'uid_alice',
      );
      expect(genHl?.canonicalKey, equals('RVR09:1:1:1'));
      expect(genHl?.color, equals('#FFEB3B'));

      final psalm119Hls = await repo.getHighlightsForChapterWeb(
        19,
        119,
        uid: 'uid_alice',
      );
      expect(psalm119Hls.length, equals(1));
      expect(psalm119Hls.first.canonicalKey, equals('RVR09:19:119:176'));

      final genNotes = await repo.getNotesByCanonicalKeyWeb(
        'RVR09:1:1:1',
        uid: 'uid_alice',
      );
      expect(genNotes.length, equals(1));
      expect(genNotes.first.contenido, equals('Nota histórica Génesis 1:1'));

      // Ambiguo (2001001) jamás asignado a Salmos 101:1 ni a Proverbios 1:1
      expect(
        await repo.getHighlightByCanonicalKeyWeb('RVR09:19:101:1', uid: 'uid_alice'),
        isNull,
      );
      expect(
        await repo.getHighlightByCanonicalKeyWeb('RVR09:20:1:1', uid: 'uid_alice'),
        isNull,
      );
      expect(
        await repo.getHighlightsForChapterWeb(19, 101, uid: 'uid_alice'),
        isEmpty,
      );
      expect(
        await repo.getHighlightsForChapterWeb(20, 1, uid: 'uid_alice'),
        isEmpty,
      );
      expect(
        await repo.getNotesByCanonicalKeyWeb('RVR09:19:101:1', uid: 'uid_alice'),
        isEmpty,
      );
      expect(
        await repo.getNotesByCanonicalKeyWeb('RVR09:20:1:1', uid: 'uid_alice'),
        isEmpty,
      );

      // Guardar subrayado v2 en Salmos 101:1 conserva intacto el registro histórico ambiguo
      await repo.saveHighlightWeb(
        UserHighlight.withIdentity(
          identity: psalm101Rvr,
          color: '#2196F3',
          fechaCreacion: now,
        ),
        uid: 'uid_alice',
      );

      final storedRaw =
          prefs.getStringList(ProfileRepository.highlightsPrefsKeyForUid('uid_alice')) ??
              [];
      final ambiguousEntries = storedRaw
          .map((s) => jsonDecode(s) as Map<String, dynamic>)
          .where((m) => m['versiculo_id'] == 2001001 && m['canonical_key'] == null)
          .toList();
      expect(ambiguousEntries.length, equals(1));
      expect(ambiguousEntries.first['color'], equals('#4CAF50'));

      // getAllNotesWeb enriquece 101001 y conserva intacta la nota ambigua (canonicalKey == null)
      final allNotes = await repo.getAllNotesWeb(uid: 'uid_alice');
      expect(allNotes.length, equals(2));
      final ambigNote = allNotes.firstWhere((n) => n.versiculoId == 2001001);
      final genNote = allNotes.firstWhere((n) => n.versiculoId == 101001);
      expect(ambigNote.canonicalKey, isNull);
      expect(ambigNote.identity, isNull);
      expect(genNote.canonicalKey, equals('RVR09:1:1:1'));
    });
  });
}
