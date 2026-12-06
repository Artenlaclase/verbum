import 'dart:math';

/// Generador de identificadores únicos (UUID v4) y claves deterministas
/// sin introducir dependencias externas adicionales.
class IdGenerator {
  IdGenerator._();

  static final Random _random = Random.secure();

  /// Genera un identificador UUID v4 criptográficamente seguro.
  static String uuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // versión 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // variante RFC 4122

    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  /// Genera un identificador determinista seguro para documentos Firestore
  /// basado en una clave canónica (evita duplicados en migraciones repetidas).
  static String deterministicId(String prefix, String rawKey) {
    // FNV-1a de 64 bits (dos mitades de 32 bits) para compatibilidad web/JS y VM
    int h1 = 0x811c9dc5;
    int h2 = 0x9e3779b9;
    for (int i = 0; i < rawKey.length; i++) {
      final c = rawKey.codeUnitAt(i);
      h1 ^= c;
      h1 = (h1 * 0x01000193) & 0xffffffff;
      h2 ^= (c + i);
      h2 = (h2 * 0x85ebca6b) & 0xffffffff;
    }
    final part1 = h1.toRadixString(16).padLeft(8, '0');
    final part2 = h2.toRadixString(16).padLeft(8, '0');
    return '${prefix}_${part1}_$part2';
  }
}
