import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/utils/legacy_verse_id_resolver.dart';
import 'package:verbum/core/utils/verse_identity.dart';

void main() {
  late BibleCorpusIndex rvr09Corpus;
  late LegacyVerseIdResolver resolver;

  setUpAll(() {
    rvr09Corpus = BibleCorpusIndex.fromDirectory(
      Directory('assets/bible/books'),
      editionCode: VerseIdentity.defaultEditionCode,
    );
    resolver = LegacyVerseIdResolver(corpus: rvr09Corpus);
  });

  group('BibleCorpusIndex - Corpus RVR09 real', () {
    test('Carga los 66 libros y los 31.084 versículos reales de RVR09', () {
      expect(rvr09Corpus.editionCode, equals('RVR09'));
      expect(rvr09Corpus.totalVerses, equals(31084));
      expect(rvr09Corpus.containsVerse(1, 1, 1), isTrue);
      expect(rvr09Corpus.containsVerse(19, 119, 176), isTrue);
      expect(rvr09Corpus.containsVerse(20, 19, 176), isFalse);
      expect(rvr09Corpus.containsVerse(1, 1, 99), isFalse);
    });
  });

  group('LegacyVerseIdResolver - Clasificación valid y unambiguous', () {
    test('Clasifica como valid registros v2 con canonicalKey o schemaVersion=2 explícito', () {
      final fromKey = resolver.resolve(
        const LegacyVerseRecord(canonicalKey: 'RVR09:43:3:16'),
      );
      expect(fromKey.status, equals(VerseResolutionStatus.valid));
      expect(fromKey.resolved?.canonicalKey, equals('RVR09:43:3:16'));
      expect(fromKey.resolved?.numericId, equals(43003016));
      expect(fromKey.resolved?.schemaVersion, equals(2));

      final fromExplicitV2 = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 19101001,
          editionCode: 'RVR09',
          schemaVersion: 2,
        ),
      );
      expect(fromExplicitV2.status, equals(VerseResolutionStatus.valid));
      expect(fromExplicitV2.resolved?.canonicalKey, equals('RVR09:19:101:1'));
    });

    test('Resuelve como unambiguous IDs históricos v1 sin colisión, desborde Salmos 132–150 y desambiguación por corpus', () {
      // Génesis 1:1 en v1 (101001)
      final gen1 = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 101001,
          editionCode: 'RVR09',
          schemaVersion: 1,
        ),
      );
      expect(gen1.status, equals(VerseResolutionStatus.unambiguous));
      expect(gen1.resolved?.canonicalKey, equals('RVR09:1:1:1'));
      expect(gen1.resolved?.numericId, equals(1001001));
      expect(gen1.resolved?.schemaVersion, equals(2));

      // Desborde Salmos 150:6 en v1 (2050006)
      final psalm150 = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2050006,
          editionCode: 'RVR09',
          schemaVersion: 1,
        ),
      );
      expect(psalm150.status, equals(VerseResolutionStatus.unambiguous));
      expect(psalm150.resolved?.canonicalKey, equals('RVR09:19:150:6'));

      // 2019176 cae en rango aritmético ambiguo, pero Proverbios 19:176 NO existe en RVR09;
      // solo Salmos 119:176 existe en el corpus real.
      expect(VerseIdentity.isLegacyIdAmbiguous(2019176), isTrue);
      final psalm119 = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2019176,
          editionCode: 'RVR09',
          schemaVersion: 1,
        ),
      );
      expect(psalm119.status, equals(VerseResolutionStatus.unambiguous));
      expect(psalm119.resolved?.canonicalKey, equals('RVR09:19:119:176'));
      expect(psalm119.resolutionSource, equals('legacy_corpus_disambiguation'));
    });

    test('Usa metadatos existentes (referencia, libroId, libroNombre, textoSnapshot) para desambiguar colisiones v1', () {
      // 2001001 + referencia Salmos 101:1
      final byRefPsalm = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2001001,
          editionCode: 'RVR09',
          schemaVersion: 1,
          referencia: 'Salmos 101:1',
        ),
      );
      expect(byRefPsalm.status, equals(VerseResolutionStatus.unambiguous));
      expect(byRefPsalm.resolved?.canonicalKey, equals('RVR09:19:101:1'));

      // 2001001 + referencia abreviada Prov 1:1
      final byRefProv = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2001001,
          editionCode: 'RVR09',
          schemaVersion: 1,
          referencia: 'Prov 1:1',
        ),
      );
      expect(byRefProv.status, equals(VerseResolutionStatus.unambiguous));
      expect(byRefProv.resolved?.canonicalKey, equals('RVR09:20:1:1'));

      // 2001001 + libroId explícito
      final byLibroId = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2001001,
          editionCode: 'RVR09',
          schemaVersion: 1,
          libroId: 20,
        ),
      );
      expect(byLibroId.status, equals(VerseResolutionStatus.unambiguous));
      expect(byLibroId.resolved?.canonicalKey, equals('RVR09:20:1:1'));

      // 2001001 + libroNombre
      final byBookName = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2001001,
          editionCode: 'RVR09',
          schemaVersion: 1,
          libroNombre: 'Salmos',
        ),
      );
      expect(byBookName.status, equals(VerseResolutionStatus.unambiguous));
      expect(byBookName.resolved?.canonicalKey, equals('RVR09:19:101:1'));

      // 2001001 + textoSnapshot real de Proverbios 1:1
      final prov1Text = rvr09Corpus.getVerseText(20, 1, 1);
      expect(prov1Text, isNotNull);
      final byText = resolver.resolve(
        LegacyVerseRecord(
          versiculoId: 2001001,
          editionCode: 'RVR09',
          schemaVersion: 1,
          textoSnapshot: prov1Text,
        ),
      );
      expect(byText.status, equals(VerseResolutionStatus.unambiguous));
      expect(byText.resolved?.canonicalKey, equals('RVR09:20:1:1'));
    });
  });

  group('LegacyVerseIdResolver - Ambigüedad y no-deducción de versión', () {
    test('Nunca asigna automáticamente las 408 colisiones reales de Salmos 101–131 vs Proverbios 1–31 sin metadatos', () {
      int ambiguousCount = 0;

      for (int capProv = 1; capProv <= 31; capProv++) {
        final capPsalm = 100 + capProv;
        for (int v = 1; v <= 176; v++) {
          final existsPsalm = rvr09Corpus.containsVerse(19, capPsalm, v);
          final existsProv = rvr09Corpus.containsVerse(20, capProv, v);
          if (!existsPsalm || !existsProv) continue;

          final legacyId = (20 * 100000) + (capProv * 1000) + v;
          final res = resolver.resolve(
            LegacyVerseRecord(
              versiculoId: legacyId,
              editionCode: 'RVR09',
              schemaVersion: 1,
            ),
          );

          expect(res.status, equals(VerseResolutionStatus.ambiguous));
          expect(res.resolved, isNull);
          expect(res.candidates.length, equals(2));
          expect(
            res.candidates.map((c) => c.canonicalKey).toSet(),
            equals({'RVR09:19:$capPsalm:$v', 'RVR09:20:$capProv:$v'}),
          );
          ambiguousCount++;
        }
      }

      expect(ambiguousCount, equals(408));
    });

    test('No deduce schemaVersion ni editionCode solo por el ID numérico', () {
      // 1001001 sin schemaVersion: podría ser 2 Samuel 1:1 (v1) o Génesis 1:1 (v2)
      final overlapV1V2 = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 1001001,
          editionCode: 'RVR09',
        ),
      );
      expect(overlapV1V2.status, equals(VerseResolutionStatus.ambiguous));
      expect(overlapV1V2.resolved, isNull);
      expect(overlapV1V2.candidates.length, equals(2));

      // 43003016 sin schemaVersion: aunque solo decodifica en v2, NO se deduce versión por el entero
      final v2OnlyNumberNoVersion = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 43003016,
          editionCode: 'RVR09',
        ),
      );
      expect(v2OnlyNumberNoVersion.status, equals(VerseResolutionStatus.ambiguous));
      expect(v2OnlyNumberNoVersion.resolved, isNull);

      // 101001 sin schemaVersion: tampoco se deduce versión solo por el número
      final v1OnlyNumberNoVersion = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 101001,
          editionCode: 'RVR09',
        ),
      );
      expect(v1OnlyNumberNoVersion.status, equals(VerseResolutionStatus.ambiguous));
      expect(v1OnlyNumberNoVersion.resolved, isNull);

      // Sin editionCode: no se deduce RVR09 solo por el ID numérico
      final noEdition = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 101001,
          schemaVersion: 1,
        ),
      );
      expect(noEdition.status, equals(VerseResolutionStatus.ambiguous));
      expect(noEdition.resolved, isNull);
    });
  });

  group('LegacyVerseIdResolver - Registros inválidos y contradicciones', () {
    test('Clasifica como invalid IDs inexistentes en corpus, corruptos o contradictorios con metadatos', () {
      // Versículo inexistente en RVR09 (Génesis 1:99)
      final nonexistent = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 101099,
          editionCode: 'RVR09',
          schemaVersion: 1,
        ),
      );
      expect(nonexistent.status, equals(VerseResolutionStatus.invalid));
      expect(nonexistent.resolved, isNull);

      // Contradicción entre versiculoId (Sal 101:1 / Prov 1:1) y referencia (Juan 3:16)
      final mismatch = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2001001,
          editionCode: 'RVR09',
          schemaVersion: 1,
          referencia: 'Juan 3:16',
        ),
      );
      expect(mismatch.status, equals(VerseResolutionStatus.invalid));
      expect(mismatch.resolved, isNull);

      // Contradicción entre canonicalKey y versiculoId
      final keyMismatch = resolver.resolve(
        const LegacyVerseRecord(
          canonicalKey: 'RVR09:1:1:1',
          versiculoId: 43003016,
        ),
      );
      expect(keyMismatch.status, equals(VerseResolutionStatus.invalid));

      // schemaVersion no soportado
      final badSchema = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 101001,
          editionCode: 'RVR09',
          schemaVersion: 99,
        ),
      );
      expect(badSchema.status, equals(VerseResolutionStatus.invalid));

      // Registro vacío
      final empty = resolver.resolve(const LegacyVerseRecord());
      expect(empty.status, equals(VerseResolutionStatus.invalid));
    });
  });

  group('LegacyVerseIdResolver - Idempotencia', () {
    test('Re-resolver un registro ya resuelto siempre produce valid con la misma VerseIdentity', () {
      // 1. Desde registro histórico inequívoco
      final first = resolver.resolve(
        const LegacyVerseRecord(
          versiculoId: 2001001,
          editionCode: 'RVR09',
          schemaVersion: 1,
          referencia: 'Proverbios 1:1',
        ),
      );
      expect(first.status, equals(VerseResolutionStatus.unambiguous));
      expect(first.resolved?.canonicalKey, equals('RVR09:20:1:1'));

      // 2. Convertir a registro v2 y volver a resolver
      final normalizedRecord = first.toResolvedRecord(referencia: 'Proverbios 1:1')!;
      final second = resolver.resolve(normalizedRecord);
      expect(second.status, equals(VerseResolutionStatus.valid));
      expect(second.resolved, equals(first.resolved));

      // 3. Tercera resolución: exactamente igual
      final third = resolver.resolve(second.toResolvedRecord(referencia: 'Proverbios 1:1')!);
      expect(third.status, equals(VerseResolutionStatus.valid));
      expect(third.resolved, equals(first.resolved));
      expect(third.resolved?.numericId, equals(20001001));
    });

    test('Re-evaluar un registro ambiguo es determinista e idempotente (nunca asigna)', () {
      const ambiguousRecord = LegacyVerseRecord(
        versiculoId: 2001001,
        editionCode: 'RVR09',
        schemaVersion: 1,
      );

      final r1 = resolver.resolve(ambiguousRecord);
      final r2 = resolver.resolve(ambiguousRecord);

      expect(r1.status, equals(VerseResolutionStatus.ambiguous));
      expect(r2.status, equals(VerseResolutionStatus.ambiguous));
      expect(r1.resolved, isNull);
      expect(r2.resolved, isNull);
      expect(r1.candidates, equals(r2.candidates));
    });
  });
}
