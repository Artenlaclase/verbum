import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/services/firestore_sync_service.dart';
import 'package:verbum/core/services/sync_queue_service.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BibleCorpusIndex corpus;
  late LegacyVerseIdResolver resolver;
  final queue = SyncQueueService.instance;

  setUpAll(() {
    corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: corpus);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    queue.resetTransientState();
  });

  group('Bloque 3 (2.8.4G) - Migración histórica a identidades canónicas', () {
    test(
      'Lectura remota con mezcla de válidos, históricos inequívocos, ambiguos (colisiones) e incompatibles resuelve sin suposiciones ni pérdida',
      () async {
        const uid = 'uid_2_8_4g_mixed';
        final nowIso = DateTime.now().toUtc().toIso8601String();

        final remoteNotes = <Map<String, dynamic>>[
          // 1. Válido v2 canónico (Salmos 101:7)
          {
            'uid': uid,
            'remote_id': 'note_v2_sal101_7',
            'perfil_id': 1,
            'versiculo_id': 2001007,
            'canonical_key': 'RVR09:19:101:7',
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 101,
            'versiculo': 7,
            'contenido': 'Nota v2 Salmos 101:7',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          },
          // 2. Histórico v1 inequívoco (Génesis 1:1 = 101001)
          {
            'uid': uid,
            'remote_id': 'note_v1_gen1_1',
            'perfil_id': 1,
            'versiculo_id': 101001,
            'contenido': 'Nota histórica inequívoca Gén 1:1',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          },
          // 3. Histórico v1 AMBIGUO (colisión 2001007: Salmos 101:7 vs Proverbios 1:7)
          {
            'uid': uid,
            'remote_id': 'note_v1_ambig_2001007',
            'perfil_id': 1,
            'versiculo_id': 2001007,
            'contenido': 'Nota histórica ambigua sin metadatos',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          },
          // 4. Documento incompatible (falta contenido / versiculo_id inválido)
          {
            'uid': uid,
            'remote_id': 'note_corrupt_schema',
            'contenido': null,
            'versiculo_id': 'not_an_int',
          },
        ];

        final remoteHighlights = <Map<String, dynamic>>[
          // 1. Válido v2 canónico (Proverbios 1:1)
          {
            'uid': uid,
            'remote_id': 'hl_RVR09_20_1_1',
            'perfil_id': 1,
            'versiculo_id': 2001001,
            'canonical_key': 'RVR09:20:1:1',
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 20,
            'capitulo': 1,
            'versiculo': 1,
            'color': '#FFF59D',
            'fecha_creacion': nowIso,
          },
          // 2. Histórico v1 inequívoco (Génesis 1:1 = 101001)
          {
            'uid': uid,
            'remote_id': 'hl_v_101001',
            'perfil_id': 1,
            'versiculo_id': 101001,
            'color': '#A5D6A7',
            'fecha_creacion': nowIso,
          },
          // 3. Histórico v1 AMBIGUO (2001001)
          {
            'uid': uid,
            'remote_id': 'hl_v_2001001_ambig',
            'perfil_id': 1,
            'versiculo_id': 2001001,
            'color': '#90CAF9',
            'fecha_creacion': nowIso,
          },
          // 4. Documento incompatible
          {
            'uid': uid,
            'remote_id': 'hl_corrupt_schema',
            'versiculo_id': 'bad',
            'color': null,
          },
        ];

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          legacyResolver: resolver,
          collectionReader: (_, col) async {
            if (col == 'notes') return remoteNotes;
            if (col == 'highlights') return remoteHighlights;
            return const [];
          },
          queue: queue,
        );

        // Notas: recupera las 3 válidas/históricas y aísla la incompatible
        final notes = await sync.getNotes();
        expect(notes.length, equals(3));

        final v2Note = notes.firstWhere((n) => n.remoteId == 'note_v2_sal101_7');
        expect(v2Note.canonicalKey, equals('RVR09:19:101:7'));

        final v1Unambig = notes.firstWhere((n) => n.remoteId == 'note_v1_gen1_1');
        expect(v1Unambig.canonicalKey, equals('RVR09:1:1:1'));

        final v1Ambig =
            notes.firstWhere((n) => n.remoteId == 'note_v1_ambig_2001007');
        // NUNCA resolver ambigua por suposición
        expect(v1Ambig.canonicalKey, isNull);

        // Consulta específica de Salmos 101:7 NO incluye la nota ambigua 2001007
        final sal101v7Notes = await sync.getNotesByCanonicalKey('RVR09:19:101:7');
        expect(
          sal101v7Notes.map((n) => n.remoteId).toList(),
          equals(['note_v2_sal101_7']),
        );

        // Subrayados: Proverbios 1 devuelve solo v2; Génesis 1 resuelve histórico inequívoco; Salmos 101 NO asigna el ambiguo
        final prov1Hl = await sync.getHighlights(libroId: 20, capitulo: 1);
        expect(prov1Hl.length, equals(1));
        expect(prov1Hl.first.canonicalKey, equals('RVR09:20:1:1'));

        final gen1Hl = await sync.getHighlights(libroId: 1, capitulo: 1);
        expect(gen1Hl.length, equals(1));
        expect(gen1Hl.first.canonicalKey, equals('RVR09:1:1:1'));

        final sal101Hl = await sync.getHighlights(libroId: 19, capitulo: 101);
        expect(sal101Hl, isEmpty);
      },
    );

    test(
      'Migración local -> remoto es no destructiva, idempotente, bloquea ambiguos y aísla incompatibles',
      () async {
        const uid = 'uid_2_8_4g_migration_idempotent';
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final remotePassages = <String, Map<String, dynamic>>{};
        final remoteNotes = <String, Map<String, dynamic>>{};
        final remoteHighlights = <String, Map<String, dynamic>>{};

        final validPassage = SavedPassage(
          remoteId: 'psg_mig_1',
          editionCode: 'RVR09',
          libroId: 19,
          capituloInicio: 23,
          versiculoInicio: 1,
          capituloFin: 23,
          versiculoFin: 2,
          verseKeys: const ['RVR09:19:23:1', 'RVR09:19:23:2'],
          referenciaInicio: 'Sal 23:1',
          referenciaFin: 'Sal 23:2',
          textoSnapshot: 'Jehová es mi pastor.',
          etiqueta: 'Estudio',
          fechaGuardado: DateTime.utc(2026, 12, 8, 20, 0),
        );

        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList('verbum_saved_passages', [
          jsonEncode(validPassage.toExtendedMap()),
          jsonEncode({'remote_id': 'psg_corrupt_mig', 'texto': 'incompleto'}),
        ]);
        await prefs.setStringList('verbum_notes', [
          jsonEncode({
            'remote_id': 'note_mig_valid',
            'versiculo_id': 1923004,
            'canonical_key': 'RVR09:19:23:4',
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 4,
            'contenido': 'Nota válida migrada',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          }),
          // Ambigua sin VerseIdentity -> bloqueada en envío remoto pero preservada localmente
          jsonEncode({
            'versiculo_id': 2001007,
            'contenido': 'Nota ambigua 2001007',
            'fecha_creacion': nowIso,
            'fecha_modificacion': nowIso,
          }),
          'not-valid-json',
        ]);
        await prefs.setStringList('verbum_highlights', [
          jsonEncode({
            'versiculo_id': 1923001,
            'canonical_key': 'RVR09:19:23:1',
            'edition_code': 'RVR09',
            'schema_version': 2,
            'libro_id': 19,
            'capitulo': 23,
            'versiculo': 1,
            'color': '#FFF59D',
            'fecha_creacion': nowIso,
          }),
          // Ambiguo sin VerseIdentity -> bloqueado en envío remoto
          jsonEncode({
            'versiculo_id': 2001001,
            'color': '#90CAF9',
            'fecha_creacion': nowIso,
          }),
        ]);

        final sync = FirestoreSyncService.forTesting(
          uidProvider: () => uid,
          legacyResolver: resolver,
          docWriter: (_, col, docId, data) async {
            if (col == 'passages') remotePassages[docId] = data;
            if (col == 'notes') remoteNotes[docId] = data;
            if (col == 'highlights') remoteHighlights[docId] = data;
          },
          collectionReader: (_, _) async => const [],
          queue: queue,
        );

        // Ejecutar migración 2 veces (simulando re-ejecución tras reset de flag) -> 100% idempotente
        await sync.migrateLocalToFirestore();
        await prefs.remove('verbum_firestore_migrated_v2_$uid');
        await sync.migrateLocalToFirestore();

        // Solo los válidos llegaron a remoto, 0 duplicados, ningún ambiguo escrito remotamente
        expect(remotePassages.keys.toList(), equals(['psg_mig_1']));
        expect(remoteNotes.keys.toList(), equals(['note_mig_valid']));
        expect(remoteHighlights.keys.toList(), equals(['hl_RVR09_19_23_1']));

        // No destructivo: los datos locales originales (incluidos los ambiguos) se conservan intactos
        expect(prefs.getStringList('verbum_saved_passages')!.length, equals(2));
        expect(prefs.getStringList('verbum_notes')!.length, equals(3));
        expect(prefs.getStringList('verbum_highlights')!.length, equals(2));
      },
    );

    test(
      'Todas las colisiones históricas (Salmos 101–150 vs Proverbios) se clasifican como ambiguous de forma idempotente sin suposiciones',
      () {
        for (final legacyId in const [2001001, 2001007, 2005001, 2010001]) {
          final r1 = resolver.resolve(
            LegacyVerseRecord(
              versiculoId: legacyId,
              schemaVersion: 1,
              editionCode: 'RVR09',
            ),
          );
          final r2 = resolver.resolve(
            LegacyVerseRecord(
              versiculoId: legacyId,
              schemaVersion: 1,
              editionCode: 'RVR09',
            ),
          );
          expect(r1.status, equals(VerseResolutionStatus.ambiguous));
          expect(r1.resolved, isNull);
          expect(r1.candidates.length, greaterThanOrEqualTo(2));
          // Idempotencia exacta
          expect(r2.status, equals(r1.status));
          expect(
            r2.candidates.map((c) => c.canonicalKey).toList(),
            equals(r1.candidates.map((c) => c.canonicalKey).toList()),
          );
        }
      },
    );
  });
}
