import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/utils/verse_identity.dart';

void main() {
  group('VerseIdentity - Unicidad completa de los 66 libros RVR09', () {
    test('Genera 31.084 numericId y 31.084 canonicalKey únicos (0 colisiones) en los 66 libros', () {
      final numericIds = <int>{};
      final canonicalKeys = <String>{};
      int totalVerses = 0;

      for (int libroId = 1; libroId <= 66; libroId++) {
        final file = File('assets/bible/books/$libroId.json');
        expect(file.existsSync(), isTrue, reason: 'Debe existir assets/bible/books/$libroId.json');
        final raw = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        final chapters = (raw['chapters'] as Map<String, dynamic>?) ?? raw;

        for (final entry in chapters.entries) {
          final cap = int.tryParse(entry.key);
          if (cap == null) continue;

          final versesObj = entry.value;
          final Iterable<int> verseNums;
          if (versesObj is List) {
            verseNums = List.generate(versesObj.length, (i) => i + 1);
          } else if (versesObj is Map) {
            verseNums = versesObj.keys.map((k) => int.parse(k.toString()));
          } else {
            continue;
          }

          for (final v in verseNums) {
            totalVerses++;
            final identity = VerseIdentity(
              editionCode: VerseIdentity.defaultEditionCode,
              libroId: libroId,
              capitulo: cap,
              versiculo: v,
            );
            expect(identity.schemaVersion, equals(VerseIdentity.currentSchemaVersion));
            expect(
              numericIds.add(identity.numericId),
              isTrue,
              reason: 'Colisión numérica inesperada en ${identity.canonicalKey}',
            );
            expect(
              canonicalKeys.add(identity.canonicalKey),
              isTrue,
              reason: 'Colisión de clave canónica inesperada en ${identity.canonicalKey}',
            );
          }
        }
      }

      expect(totalVerses, equals(31084));
      expect(numericIds.length, equals(31084));
      expect(canonicalKeys.length, equals(31084));
    });
  });

  group('VerseIdentity - Separación de ediciones, parseo y detección de legados ambiguos', () {
    test('Separa inequívocamente Salmos 101:1 y Proverbios 1:1', () {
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

      expect(psalm101.numericId, equals(19101001));
      expect(prov1.numericId, equals(20001001));
      expect(psalm101.numericId, isNot(equals(prov1.numericId)));
      expect(psalm101.canonicalKey, equals('RVR09:19:101:1'));
      expect(prov1.canonicalKey, equals('RVR09:20:1:1'));

      // Ambos tenían el mismo ID legado v1 (2001001)
      expect(psalm101.legacyNumericId, equals(2001001));
      expect(prov1.legacyNumericId, equals(2001001));
    });

    test('Separa ediciones bíblicas distintas y exige código de edición obligatorio', () {
      final rvr = VerseIdentity(editionCode: 'rvr09', libroId: 43, capitulo: 3, versiculo: 16);
      final kjv = VerseIdentity(editionCode: 'KJV', libroId: 43, capitulo: 3, versiculo: 16);

      expect(rvr.canonicalKey, equals('RVR09:43:3:16'));
      expect(kjv.canonicalKey, equals('KJV:43:3:16'));
      expect(rvr, isNot(equals(kjv)));
      expect(rvr.remoteDocId('hl'), equals('hl_RVR09_43_3_16'));
      expect(kjv.remoteDocId('hl'), equals('hl_KJV_43_3_16'));

      expect(
        () => VerseIdentity(editionCode: '   ', libroId: 1, capitulo: 1, versiculo: 1),
        throwsArgumentError,
      );
    });

    test('Parseo ida y vuelta de canonicalKey y fromNumericId', () {
      final original = VerseIdentity(editionCode: 'RVR09', libroId: 19, capitulo: 119, versiculo: 176);
      final fromKey = VerseIdentity.parseCanonicalKey(original.canonicalKey);
      final fromId = VerseIdentity.fromNumericId(original.numericId, editionCode: 'RVR09');

      expect(fromKey, equals(original));
      expect(fromId, equals(original));
    });

    test('Detecta identificadores históricos ambiguos (Salmos 101–131 vs Proverbios 1–31) y desborde 132–150', () {
      // 2001001 es ambiguo (Sal 101:1 y Prov 1:1)
      expect(VerseIdentity.isLegacyIdAmbiguous(2001001), isTrue);
      final candidates = VerseIdentity.decodeLegacyCandidates(2001001);
      expect(candidates.length, equals(2));
      expect(candidates[0].canonicalKey, equals('RVR09:19:101:1'));
      expect(candidates[1].canonicalKey, equals('RVR09:20:1:1'));

      // 2031003 es ambiguo (Sal 131:3 y Prov 31:3)
      expect(VerseIdentity.isLegacyIdAmbiguous(2031003), isTrue);

      // 2050006 corresponde al desborde unívoco de Salmos 150:6
      expect(VerseIdentity.isLegacyIdAmbiguous(2050006), isFalse);
      expect(VerseIdentity.isLegacyIdPsalmsOverflow(2050006), isTrue);
      final overflow = VerseIdentity.decodeLegacyCandidates(2050006);
      expect(overflow.length, equals(1));
      expect(overflow.first.canonicalKey, equals('RVR09:19:150:6'));

      // 101001 (Génesis 1:1) no es ambiguo
      expect(VerseIdentity.isLegacyIdAmbiguous(101001), isFalse);
      final gen = VerseIdentity.decodeLegacyCandidates(101001);
      expect(gen.length, equals(1));
      expect(gen.first.canonicalKey, equals('RVR09:1:1:1'));
    });
  });
}
