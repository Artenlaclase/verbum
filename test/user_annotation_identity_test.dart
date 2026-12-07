import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';

void main() {
  late BibleCorpusIndex rvr09Corpus;
  late LegacyVerseIdResolver resolver;
  final now = DateTime.utc(2026, 12, 6, 12, 0, 0);

  setUpAll(() {
    rvr09Corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: rvr09Corpus);
  });

  group('UserHighlight y UserNote - Separación Salmos 101:1 vs Proverbios 1:1', () {
    test('UserHighlight.withIdentity separa inequívocamente Salmos 101:1 y Proverbios 1:1 conservando versiculoId legado', () {
      final psalmId = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 1);
      final provId = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 1);

      final hlPsalm = UserHighlight.withIdentity(
        identity: psalmId,
        color: '#FFEB3B',
        fechaCreacion: now,
        referencia: 'Salmos 101:1',
      );
      final hlProv = UserHighlight.withIdentity(
        identity: provId,
        color: '#4CAF50',
        fechaCreacion: now,
        referencia: 'Proverbios 1:1',
      );

      expect(hlPsalm.canonicalKey, equals('RVR09:19:101:1'));
      expect(hlProv.canonicalKey, equals('RVR09:20:1:1'));
      expect(hlPsalm.canonicalKey, isNot(equals(hlProv.canonicalKey)));

      expect(hlPsalm.identity?.numericId, equals(19101001));
      expect(hlProv.identity?.numericId, equals(20001001));
      expect(hlPsalm.schemaVersion, equals(2));
      expect(hlProv.schemaVersion, equals(2));
      expect(hlPsalm.editionCode, equals('RVR09'));
      expect(hlProv.editionCode, equals('RVR09'));
      expect(hlPsalm.hasStructuredReference, isTrue);
      expect(hlProv.hasStructuredReference, isTrue);

      // Conserva temporalmente el ID legado para compatibilidad con repositorios actuales
      expect(hlPsalm.versiculoId, equals(2001001));
      expect(hlProv.versiculoId, equals(2001001));
    });

    test('UserNote.withIdentity separa inequívocamente Salmos 101:1 y Proverbios 1:1', () {
      final psalmId = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 101, versiculo: 1);
      final provId = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 1);

      final notePsalm = UserNote.withIdentity(
        identity: psalmId,
        contenido: 'Misericordia y juicio',
        fechaCreacion: now,
        fechaModificacion: now,
        referencia: 'Salmos 101:1',
      );
      final noteProv = UserNote.withIdentity(
        identity: provId,
        contenido: 'Proverbios de Salomón',
        fechaCreacion: now,
        fechaModificacion: now,
        referencia: 'Proverbios 1:1',
      );

      expect(notePsalm.canonicalKey, equals('RVR09:19:101:1'));
      expect(noteProv.canonicalKey, equals('RVR09:20:1:1'));
      expect(notePsalm.identity?.numericId, equals(19101001));
      expect(noteProv.identity?.numericId, equals(20001001));
      expect(notePsalm.libroId, equals(19));
      expect(notePsalm.capitulo, equals(101));
      expect(notePsalm.versiculo, equals(1));
      expect(noteProv.libroId, equals(20));
      expect(noteProv.capitulo, equals(1));
      expect(noteProv.versiculo, equals(1));
      expect(notePsalm.versiculoId, equals(2001001));
      expect(noteProv.versiculoId, equals(2001001));
    });
  });

  group('Serialización y retrocompatibilidad con registros históricos', () {
    test('toMap conserva contrato SQLite actual y toExtendedMap/fromMap preservan identidad v2 completa', () {
      final identity = VerseIdentity(editionCode: 'RVR09', libroId: 20, capitulo: 1, versiculo: 1);

      final hl = UserHighlight.withIdentity(
        id: 7,
        identity: identity,
        color: '#2196F3',
        fechaCreacion: now,
        referencia: 'Proverbios 1:1',
      );
      final legacyHlMap = hl.toMap();
      expect(
        legacyHlMap.keys.toSet(),
        equals({'id', 'perfil_id', 'versiculo_id', 'color', 'fecha_creacion'}),
      );

      final extHlMap = hl.toExtendedMap();
      final restoredHl = UserHighlight.fromMap(extHlMap);
      expect(restoredHl.canonicalKey, equals('RVR09:20:1:1'));
      expect(restoredHl.editionCode, equals('RVR09'));
      expect(restoredHl.schemaVersion, equals(2));
      expect(restoredHl.libroId, equals(20));
      expect(restoredHl.capitulo, equals(1));
      expect(restoredHl.versiculo, equals(1));
      expect(restoredHl.identity, equals(identity));
      expect(restoredHl.versiculoId, equals(2001001));

      final note = UserNote.withIdentity(
        id: 9,
        identity: identity,
        contenido: 'Estudio sobre sabiduría',
        fechaCreacion: now,
        fechaModificacion: now,
        referencia: 'Proverbios 1:1',
      );
      final legacyNoteMap = note.toMap();
      expect(
        legacyNoteMap.keys.toSet(),
        equals({
          'id',
          'perfil_id',
          'versiculo_id',
          'contenido',
          'fecha_creacion',
          'fecha_modificacion',
        }),
      );

      final restoredNote = UserNote.fromMap(note.toExtendedMap());
      expect(restoredNote.canonicalKey, equals('RVR09:20:1:1'));
      expect(restoredNote.editionCode, equals('RVR09'));
      expect(restoredNote.schemaVersion, equals(2));
      expect(restoredNote.libroId, equals(20));
      expect(restoredNote.capitulo, equals(1));
      expect(restoredNote.versiculo, equals(1));
      expect(restoredNote.identity, equals(identity));
    });

    test('fromMap sobre registro histórico v1 sin canonical_key no deduce ni asigna identidad', () {
      final legacyHighlight = UserHighlight.fromMap({
        'id': 1,
        'perfil_id': 1,
        'versiculo_id': 2001001,
        'color': '#FFEB3B',
        'fecha_creacion': now.toIso8601String(),
      });

      expect(legacyHighlight.versiculoId, equals(2001001));
      expect(legacyHighlight.canonicalKey, isNull);
      expect(legacyHighlight.editionCode, isNull);
      expect(legacyHighlight.schemaVersion, isNull);
      expect(legacyHighlight.hasStructuredReference, isFalse);
      expect(legacyHighlight.identity, isNull);

      final legacyNote = UserNote.fromMap({
        'id': 2,
        'perfil_id': 1,
        'versiculo_id': 2001001,
        'contenido': 'Nota histórica',
        'fecha_creacion': now.toIso8601String(),
        'fecha_modificacion': now.toIso8601String(),
      });

      expect(legacyNote.versiculoId, equals(2001001));
      expect(legacyNote.canonicalKey, isNull);
      expect(legacyNote.identity, isNull);
    });
  });

  group('Resolución segura con LegacyVerseIdResolver (sin autoasignar ambiguos)', () {
    test('Registro histórico ambiguo (2001001 sin metadatos) no se asigna automáticamente', () {
      final ambiguousHl = UserHighlight(
        versiculoId: 2001001,
        color: '#FFEB3B',
        fechaCreacion: now,
      );

      final result = ambiguousHl.resolveIdentity(
        resolver,
        assumedSchemaVersion: 1,
        assumedEditionCode: 'RVR09',
      );
      expect(result.status, equals(VerseResolutionStatus.ambiguous));
      expect(result.resolved, isNull);
      expect(result.candidates.length, equals(2));

      final afterApply = ambiguousHl.applyResolution(result);
      expect(identical(afterApply, ambiguousHl), isTrue);
      expect(afterApply.canonicalKey, isNull);
      expect(afterApply.identity, isNull);
    });

    test('Registro histórico con metadatos (referencia o versiculoTexto) se resuelve y es idempotente', () {
      final psalmText = rvr09Corpus.getVerseText(19, 101, 1);
      expect(psalmText, isNotNull);

      final legacyNote = UserNote(
        versiculoId: 2001001,
        contenido: 'Cántico de David',
        fechaCreacion: now,
        fechaModificacion: now,
        versiculoTexto: psalmText,
      );

      final res1 = legacyNote.resolveIdentity(
        resolver,
        assumedSchemaVersion: 1,
        assumedEditionCode: 'RVR09',
      );
      expect(res1.status, equals(VerseResolutionStatus.unambiguous));
      expect(res1.resolved?.canonicalKey, equals('RVR09:19:101:1'));

      final enriched = legacyNote.applyResolution(res1);
      expect(enriched.canonicalKey, equals('RVR09:19:101:1'));
      expect(enriched.editionCode, equals('RVR09'));
      expect(enriched.schemaVersion, equals(2));
      expect(enriched.libroId, equals(19));
      expect(enriched.capitulo, equals(101));
      expect(enriched.versiculo, equals(1));
      expect(enriched.versiculoId, equals(2001001)); // Contrato legado conservado

      // Re-evaluación sobre registro enriquecido con canonicalKey + versiculoId v2:
      final v2Note = UserNote.withIdentity(
        identity: enriched.identity!,
        versiculoId: enriched.identity!.numericId,
        contenido: enriched.contenido,
        fechaCreacion: now,
        fechaModificacion: now,
        versiculoTexto: psalmText,
      );
      final res2 = v2Note.resolveIdentity(resolver);
      expect(res2.status, equals(VerseResolutionStatus.valid));
      expect(res2.resolved, equals(res1.resolved));
    });
  });
}
