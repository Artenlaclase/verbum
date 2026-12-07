import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';

void main() {
  late BibleCorpusIndex corpus;

  setUpAll(() {
    corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
  });

  SavedPassage buildPsalm23Full({List<String>? verseKeys}) {
    final texts = [
      for (int v = 1; v <= 6; v++) '$v ${corpus.getVerseText(19, 23, v)}',
    ].join(' ');
    return SavedPassage(
      id: 42,
      remoteId: 'psg_sal23_remote_stable',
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
      notas: 'Reflexión personal sobre el Salmo 23',
      editionCode: 'RVR09',
      schemaVersion: 2,
      canonicalStartKey: 'RVR09:19:23:1',
      canonicalEndKey: 'RVR09:19:23:6',
      verseKeys: verseKeys,
    );
  }

  group('SavedPassage - Salmos 23:1-2,4-6 (selección discontinua)', () {
    test('Quitar Salmos 23:3 produce Sal 23:1-2,4-6 conservando remoteId y metadatos', () {
      // Partiendo incluso de un registro histórico continuo (verseKeys == null)
      final original = buildPsalm23Full(verseKeys: null);
      expect(original.isHistoricalContinuousRange, isTrue);
      expect(original.isSelectionValid(corpus: corpus), isTrue);

      final updated = original.removeVerse(
        'RVR09:19:23:3',
        corpus: corpus,
        now: DateTime.utc(2026, 12, 7, 12, 0),
      );

      expect(updated, isNotNull);
      expect(updated!.verseKeys, equals([
        'RVR09:19:23:1',
        'RVR09:19:23:2',
        'RVR09:19:23:4',
        'RVR09:19:23:5',
        'RVR09:19:23:6',
      ]));
      expect(updated.referenciaCompleta, equals('Sal 23:1-2,4-6'));
      expect(updated.isDiscontinuous, isTrue);
      expect(updated.isRange, isTrue);
      expect(updated.isHistoricalContinuousRange, isFalse);
      expect(updated.isSelectionValid(corpus: corpus), isTrue);

      // Extremos sincronizados
      expect(updated.capituloInicio, equals(23));
      expect(updated.versiculoInicio, equals(1));
      expect(updated.capituloFin, equals(23));
      expect(updated.versiculoFin, equals(6));
      expect(updated.canonicalStartKey, equals('RVR09:19:23:1'));
      expect(updated.canonicalEndKey, equals('RVR09:19:23:6'));

      // Texto completo actualizado sin el versículo 3
      expect(updated.textoSnapshot, contains('JEHOVÁ es mi pastor'));
      expect(updated.textoSnapshot, contains('delicados pastos'));
      expect(updated.textoSnapshot, isNot(contains('Confortará mi alma')));
      expect(updated.textoSnapshot, contains('valle de sombra de muerte'));
      expect(updated.textoSnapshot, contains('moraré por largos días'));

      // containsIdentity excluye Sal 23:3 y otra edición
      expect(updated.containsIdentity(VerseIdentity.parseCanonicalKey('RVR09:19:23:1')), isTrue);
      expect(updated.containsIdentity(VerseIdentity.parseCanonicalKey('RVR09:19:23:2')), isTrue);
      expect(updated.containsIdentity(VerseIdentity.parseCanonicalKey('RVR09:19:23:3')), isFalse);
      expect(updated.containsIdentity(VerseIdentity.parseCanonicalKey('RVR09:19:23:4')), isTrue);
      expect(updated.containsIdentity(VerseIdentity.parseCanonicalKey('RVR09:19:23:6')), isTrue);
      expect(updated.containsIdentity(VerseIdentity.parseCanonicalKey('KJV:19:23:1')), isFalse);

      // Conserva remoteId y todos los metadatos intactos
      expect(updated.id, equals(42));
      expect(updated.remoteId, equals('psg_sal23_remote_stable'));
      expect(updated.perfilId, equals(1));
      expect(updated.titulo, equals('El Buen Pastor'));
      expect(updated.etiqueta, equals('Paz'));
      expect(updated.color, equals('#2E7D32'));
      expect(updated.notas, equals('Reflexión personal sobre el Salmo 23'));
      expect(updated.fechaGuardado, equals(DateTime.utc(2026, 12, 7, 10, 0)));
      expect(updated.updatedAt, equals(DateTime.utc(2026, 12, 7, 12, 0)));
      expect(updated.editionCode, equals('RVR09'));
      expect(updated.schemaVersion, equals(2));
    });
  });

  group('SavedPassage - Versículo único y eliminación del último versículo', () {
    test('Reducir hasta un único versículo actualiza extremos, referencia y texto sin prefijo numérico', () {
      final full = buildPsalm23Full();
      final discont = full.removeVerse('RVR09:19:23:3', corpus: corpus)!;

      final single = discont.removeVerses(
        ['RVR09:19:23:1', 'RVR09:19:23:2', 'RVR09:19:23:5', 'RVR09:19:23:6'],
        corpus: corpus,
      );

      expect(single, isNotNull);
      expect(single!.verseKeys, equals(['RVR09:19:23:4']));
      expect(single.referenciaInicio, equals('Sal 23:4'));
      expect(single.referenciaFin, isNull);
      expect(single.referenciaCompleta, equals('Sal 23:4'));
      expect(single.capituloInicio, equals(23));
      expect(single.versiculoInicio, equals(4));
      expect(single.capituloFin, isNull);
      expect(single.versiculoFin, isNull);
      expect(single.canonicalStartKey, equals('RVR09:19:23:4'));
      expect(single.canonicalEndKey, equals('RVR09:19:23:4'));
      expect(single.isRange, isFalse);
      expect(single.isDiscontinuous, isFalse);
      expect(single.textoSnapshot, equals(corpus.getVerseText(19, 23, 4)));
      expect(single.remoteId, equals('psg_sal23_remote_stable'));
      expect(single.titulo, equals('El Buen Pastor'));
      expect(single.notas, equals('Reflexión personal sobre el Salmo 23'));

      // Eliminar el último versículo devuelve null (pasaje vacío -> confirmar borrado completo)
      final emptyResult = single.removeVerse('RVR09:19:23:4', corpus: corpus);
      expect(emptyResult, isNull);
    });
  });

  group('SavedPassage - Validaciones estrictas y distinción histórico vs vacío inválido', () {
    test('Valida orden, unicidad, edición, libro y existencia en corpus real RVR09', () {
      // Válida
      final valid = SavedPassage.validateVerseKeys(
        ['RVR09:19:23:1', 'RVR09:19:23:2', 'RVR09:19:23:4'],
        expectedEditionCode: 'RVR09',
        expectedLibroId: 19,
        corpus: corpus,
      );
      expect(valid.length, equals(3));

      // Lista vacía
      expect(
        () => SavedPassage.validateVerseKeys(
          const [],
          expectedEditionCode: 'RVR09',
          expectedLibroId: 19,
          corpus: corpus,
        ),
        throwsArgumentError,
      );

      // Desorden
      expect(
        () => SavedPassage.validateVerseKeys(
          ['RVR09:19:23:4', 'RVR09:19:23:2'],
          expectedEditionCode: 'RVR09',
          expectedLibroId: 19,
          corpus: corpus,
        ),
        throwsArgumentError,
      );

      // Duplicados
      expect(
        () => SavedPassage.validateVerseKeys(
          ['RVR09:19:23:1', 'RVR09:19:23:1'],
          expectedEditionCode: 'RVR09',
          expectedLibroId: 19,
          corpus: corpus,
        ),
        throwsArgumentError,
      );

      // Edición inconsistente
      expect(
        () => SavedPassage.validateVerseKeys(
          ['RVR09:19:23:1', 'KJV:19:23:2'],
          expectedEditionCode: 'RVR09',
          expectedLibroId: 19,
          corpus: corpus,
        ),
        throwsArgumentError,
      );

      // Libro inconsistente
      expect(
        () => SavedPassage.validateVerseKeys(
          ['RVR09:19:23:1', 'RVR09:20:1:1'],
          expectedEditionCode: 'RVR09',
          expectedLibroId: 19,
          corpus: corpus,
        ),
        throwsArgumentError,
      );

      // Versículo inexistente en el corpus real (Salmos 23 solo tiene 6 versículos)
      expect(
        () => SavedPassage.validateVerseKeys(
          ['RVR09:19:23:1', 'RVR09:19:23:99'],
          expectedEditionCode: 'RVR09',
          expectedLibroId: 19,
          corpus: corpus,
        ),
        throwsArgumentError,
      );
    });

    test('Distingue registros históricos (verseKeys == null) de selecciones vacías inválidas ([])', () {
      final historical = buildPsalm23Full(verseKeys: null);
      final emptyInvalid = buildPsalm23Full(verseKeys: const []);

      expect(historical.isHistoricalContinuousRange, isTrue);
      expect(historical.hasInvalidEmptySelection, isFalse);
      expect(historical.isSelectionValid(corpus: corpus), isTrue);
      expect(historical.containsIdentity(VerseIdentity.parseCanonicalKey('RVR09:19:23:3')), isTrue);

      expect(emptyInvalid.isHistoricalContinuousRange, isFalse);
      expect(emptyInvalid.hasInvalidEmptySelection, isTrue);
      expect(emptyInvalid.isSelectionValid(corpus: corpus), isFalse);
      expect(emptyInvalid.containsIdentity(VerseIdentity.parseCanonicalKey('RVR09:19:23:3')), isFalse);
      expect(
        () => emptyInvalid.removeVerse('RVR09:19:23:1', corpus: corpus),
        throwsStateError,
      );
    });
  });

  group('SavedPassage - Retrocompatibilidad, copyWith y serialización extendida', () {
    test('toExtendedMap y fromMap preservan tanto históricos (null) como discontinuos y vacíos inválidos', () {
      // 1. Histórico (null) -> no serializa verse_keys y reconstruye null
      final historical = buildPsalm23Full(verseKeys: null);
      final histMap = historical.toExtendedMap();
      expect(histMap.containsKey('verse_keys'), isFalse);
      final histRebuilt = SavedPassage.fromMap(histMap);
      expect(histRebuilt.verseKeys, isNull);
      expect(histRebuilt.isHistoricalContinuousRange, isTrue);
      expect(histRebuilt.referenciaCompleta, equals('Sal 23:1 - Sal 23:6'));

      // 2. Discontinuo (Sal 23:1-2,4-6) -> ida y vuelta intacta
      final discont = historical.removeVerse('RVR09:19:23:3', corpus: corpus)!;
      final discontMap = discont.toExtendedMap();
      expect(discontMap['verse_keys'], equals([
        'RVR09:19:23:1',
        'RVR09:19:23:2',
        'RVR09:19:23:4',
        'RVR09:19:23:5',
        'RVR09:19:23:6',
      ]));
      final discontRebuilt = SavedPassage.fromMap(discontMap);
      expect(discontRebuilt.verseKeys, equals(discont.verseKeys));
      expect(discontRebuilt.referenciaCompleta, equals('Sal 23:1-2,4-6'));
      expect(discontRebuilt.remoteId, equals('psg_sal23_remote_stable'));
      expect(discontRebuilt.notas, equals('Reflexión personal sobre el Salmo 23'));

      // 3. Vacío explícito ([]) -> se preserva como selección vacía inválida, nunca null
      final emptyMap = {...histMap, 'verse_keys': <String>[]};
      final emptyRebuilt = SavedPassage.fromMap(emptyMap);
      expect(emptyRebuilt.verseKeys, isNotNull);
      expect(emptyRebuilt.hasInvalidEmptySelection, isTrue);
      expect(emptyRebuilt.isSelectionValid(corpus: corpus), isFalse);

      // 4. copyWith con verseKeys y clearVerseKeys
      final cleared = discontRebuilt.copyWith(clearVerseKeys: true);
      expect(cleared.verseKeys, isNull);
      expect(cleared.isHistoricalContinuousRange, isTrue);
    });
  });
}
