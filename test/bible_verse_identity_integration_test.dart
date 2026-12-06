import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/bible/models/bible_verse.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BibleRepository repo;

  setUp(() {
    repo = BibleRepository();
  });

  group('Integración VerseIdentity en BibleVerse y BibleRepository', () {
    test('Lectura por capítulo separa Salmos 101:1 y Proverbios 1:1 conservando temporalmente el ID legado', () async {
      final psalm101Verses = await repo.getVerses(19, 101);
      final prov1Verses = await repo.getVerses(20, 1);

      expect(psalm101Verses, isNotEmpty);
      expect(prov1Verses, isNotEmpty);

      final psalm101v1 = psalm101Verses.firstWhere((v) => v.numero == 1);
      final prov1v1 = prov1Verses.firstWhere((v) => v.numero == 1);

      // Identidad centralizada v2 completamente separada
      expect(psalm101v1.canonicalKey, equals('RVR09:19:101:1'));
      expect(prov1v1.canonicalKey, equals('RVR09:20:1:1'));
      expect(psalm101v1.canonicalKey, isNot(equals(prov1v1.canonicalKey)));

      expect(psalm101v1.numericId, equals(19101001));
      expect(prov1v1.numericId, equals(20001001));
      expect(psalm101v1.numericId, isNot(equals(prov1v1.numericId)));

      expect(psalm101v1.editionCode, equals('RVR09'));
      expect(prov1v1.editionCode, equals('RVR09'));
      expect(psalm101v1.schemaVersion, equals(VerseIdentity.currentSchemaVersion));
      expect(prov1v1.schemaVersion, equals(VerseIdentity.currentSchemaVersion));

      // Compatibilidad temporal: id legado conservado sin modificar repositorios persistidos
      expect(psalm101v1.id, equals(2001001));
      expect(prov1v1.id, equals(2001001));
      expect(psalm101v1.id, equals(psalm101v1.legacyId));
      expect(prov1v1.id, equals(prov1v1.legacyId));
    });

    test('Búsqueda por cita y por texto libre entrega BibleVerse con VerseIdentity completa', () async {
      // 1. Búsqueda por cita en el par de colisión Salmos 101:1 y Proverbios 1:1
      final resPsalm = await repo.searchVerses('Salmos 101:1');
      final resProv = await repo.searchVerses('Proverbios 1:1');

      expect(resPsalm.length, equals(1));
      expect(resProv.length, equals(1));
      expect(resPsalm.first.canonicalKey, equals('RVR09:19:101:1'));
      expect(resProv.first.canonicalKey, equals('RVR09:20:1:1'));
      expect(resPsalm.first.numericId, equals(19101001));
      expect(resProv.first.numericId, equals(20001001));
      expect(resPsalm.first.id, equals(2001001));
      expect(resProv.first.id, equals(2001001));

      // 2. Búsqueda por texto libre en los 66 libros JSON reales
      final textMatches = await repo.searchVerses('en el principio crio Dios');
      expect(textMatches, isNotEmpty);
      final gen1v1 = textMatches.firstWhere(
        (v) => v.libroId == 1 && v.capitulo == 1 && v.numero == 1,
      );
      expect(gen1v1.canonicalKey, equals('RVR09:1:1:1'));
      expect(gen1v1.numericId, equals(1001001));
      expect(gen1v1.id, equals(101001));
      expect(gen1v1.schemaVersion, equals(2));
    });

    test('Flujo de Modo Corrido (Salmos 150 -> Proverbios 1) mantiene claves canónicas y numericId únicos', () async {
      // Secuencia exacta que carga ContinuousReaderScreen al cruzar de Salmos 150 a Proverbios 1
      final psalm150 = await repo.getVerses(19, 150);
      final prov1 = await repo.getVerses(20, 1);

      expect(psalm150.length, equals(6));
      expect(prov1.length, equals(33));

      final combined = [...psalm150, ...prov1];
      final canonicalKeys = combined.map((v) => v.canonicalKey).toSet();
      final numericIds = combined.map((v) => v.numericId).toSet();

      expect(canonicalKeys.length, equals(combined.length));
      expect(numericIds.length, equals(combined.length));
      for (final v in combined) {
        expect(v.schemaVersion, equals(VerseIdentity.currentSchemaVersion));
        expect(v.editionCode, equals('RVR09'));
        expect(v.id, equals(v.legacyId));
      }
    });

    test('BibleVerse.toMap conserva el esquema SQLite actual y fromMap reconstruye VerseIdentity', () {
      final identity = VerseIdentity(
        editionCode: 'RVR09',
        libroId: 19,
        capitulo: 101,
        versiculo: 1,
      );
      final verse = BibleVerse.withIdentity(
        identity: identity,
        texto: 'MISERICORDIA y juicio cantaré...',
        libroNombre: 'Salmos',
        libroAbreviatura: 'Sal',
      );

      final map = verse.toMap();
      expect(map.keys.toSet(), equals({'id', 'libro_id', 'capitulo', 'numero', 'texto'}));
      expect(map['id'], equals(2001001));

      final restored = BibleVerse.fromMap(map);
      expect(restored.id, equals(2001001));
      expect(restored.canonicalKey, equals('RVR09:19:101:1'));
      expect(restored.numericId, equals(19101001));
      expect(restored.schemaVersion, equals(VerseIdentity.currentSchemaVersion));
      expect(restored.editionCode, equals('RVR09'));
    });
  });
}
