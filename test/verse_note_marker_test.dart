import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/providers/auth_providers.dart';
import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/core/utils/verse_identity.dart';
import 'package:verbum/features/bible/data/bible_repository.dart';
import 'package:verbum/features/bible/models/bible_book.dart';
import 'package:verbum/features/bible/models/bible_verse.dart';
import 'package:verbum/features/bible/presentation/chapter_reader_screen.dart';
import 'package:verbum/features/bible/presentation/continuous_reader_screen.dart';
import 'package:verbum/features/bible/presentation/widgets/verse_note_marker.dart';
import 'package:verbum/features/bible/presentation/widgets/verse_notes_sheet.dart';
import 'package:verbum/features/profile/data/profile_repository.dart';
import 'package:verbum/features/profile/models/bookmark.dart';
import 'package:verbum/features/profile/models/user_annotation.dart';
import 'package:verbum/features/profile/models/user_profile.dart';

class _FakeBibleRepository extends BibleRepository {
  final List<BibleBook> books;
  final Map<String, List<BibleVerse>> chapters;

  _FakeBibleRepository({required this.books, required this.chapters});

  @override
  Future<List<BibleBook>> getBooks({String? testamento}) async => books;

  @override
  Future<BibleBook?> getBookById(int id) async {
    for (final b in books) {
      if (b.id == id) return b;
    }
    return null;
  }

  @override
  Future<List<BibleVerse>> getVerses(int libroId, int capitulo) async {
    return chapters['$libroId:$capitulo'] ?? const [];
  }
}

class _CountingInMemoryProfileRepository extends ProfileRepository {
  final List<UserNote> _notes;
  int getAllNotesCalls = 0;
  int getNotesForVerseCalls = 0;
  int _nextId = 100;

  _CountingInMemoryProfileRepository(List<UserNote> initialNotes)
      : _notes = List<UserNote>.from(initialNotes),
        super(isAuthenticatedOverride: true, uidOverride: 'uid_marker_test');

  @override
  Future<UserProfile> getProfile() async => UserProfile(
        id: 1,
        nombre: 'Alice Test',
        avatar: '✝️',
        fechaCreacion: DateTime.utc(2026, 1, 1),
        preferencias: {'fontSize': 18.0},
      );

  @override
  Future<List<UserHighlight>> getHighlightsForChapter(
    int libroId,
    int capitulo, {
    String editionCode = VerseIdentity.defaultEditionCode,
  }) async =>
      const [];

  @override
  Future<void> saveBookmark(Bookmark bookmark) async {}

  @override
  Future<void> logReading({
    required int libroId,
    required int capitulo,
    int? versiculoInicio,
    int? versiculoFin,
  }) async {}

  @override
  Future<List<UserNote>> getAllNotes({String? editionCode}) async {
    getAllNotesCalls++;
    return List<UserNote>.from(_notes);
  }

  @override
  Future<List<UserNote>> getNotesForVerse(VerseIdentity identity) async {
    getNotesForVerseCalls++;
    return _notes
        .where((n) => n.canonicalKey == identity.canonicalKey)
        .toList();
  }

  @override
  Future<String> addNote(
    int versiculoId,
    String contenido, {
    VerseIdentity? identity,
    String? remoteIdOverride,
  }) async {
    final id = _nextId++;
    final remoteId =
        (remoteIdOverride != null && remoteIdOverride.trim().isNotEmpty)
            ? remoteIdOverride.trim()
            : 'note_remote_$id';
    final now = DateTime.now();
    final created = identity != null
        ? UserNote.withIdentity(
            id: id,
            remoteId: remoteId,
            identity: identity,
            contenido: contenido,
            fechaCreacion: now,
            fechaModificacion: now,
          )
        : UserNote(
            id: id,
            remoteId: remoteId,
            versiculoId: versiculoId,
            contenido: contenido,
            fechaCreacion: now,
            fechaModificacion: now,
          );
    _notes.insert(0, created);
    return remoteId;
  }

  @override
  Future<void> updateNote({
    required String remoteId,
    required VerseIdentity identity,
    required String contenido,
  }) async {
    final idx = _notes.indexWhere((n) => n.remoteId == remoteId);
    if (idx < 0) return;
    final old = _notes[idx];
    _notes[idx] = UserNote.withIdentity(
      id: old.id,
      remoteId: old.remoteId,
      identity: identity,
      contenido: contenido,
      fechaCreacion: old.fechaCreacion,
      fechaModificacion: DateTime.now(),
    );
  }

  @override
  Future<void> deleteNote({
    required String remoteId,
    required VerseIdentity identity,
  }) async {
    _notes.removeWhere((n) => n.remoteId == remoteId);
  }
}

UserNote _buildNote({
  required int id,
  required String remoteId,
  required String? canonicalKey,
  required int versiculoId,
  required String contenido,
}) {
  final now = DateTime.utc(2026, 4, 20, 12, id);
  return UserNote(
    id: id,
    remoteId: remoteId,
    versiculoId: versiculoId,
    canonicalKey: canonicalKey,
    editionCode: canonicalKey != null ? 'RVR09' : null,
    schemaVersion: canonicalKey != null ? 2 : 1,
    contenido: contenido,
    fechaCreacion: now,
    fechaModificacion: now,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('VerseNoteMarker - Icono dorado, contador y vista previa en Web', () {
    testWidgets('Muestra icono dorado para 1 nota, contador para múltiples notas y Tooltip en Web', (tester) async {
      bool tapped = false;
      final n1 = _buildNote(
        id: 1,
        remoteId: 'n1',
        canonicalKey: 'RVR09:19:23:4',
        versiculoId: 1923004,
        contenido: 'Confianza en el valle de sombra',
      );
      final n2 = _buildNote(
        id: 2,
        remoteId: 'n2',
        canonicalKey: 'RVR09:19:23:4',
        versiculoId: 1923004,
        contenido: 'Segunda reflexión personal',
      );
      final n3 = _buildNote(
        id: 3,
        remoteId: 'n3',
        canonicalKey: 'RVR09:19:23:4',
        versiculoId: 1923004,
        contenido: 'Tercera reflexión',
      );

      // 1 nota: icono dorado sin contador y Tooltip activo cuando enableHoverPreview=true
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VerseNoteMarker(
              notes: [n1],
              enableHoverPreview: true,
              onTap: () => tapped = true,
            ),
          ),
        ),
      );

      final icon = tester.widget<Icon>(find.byIcon(Icons.sticky_note_2_rounded));
      expect(icon.color, equals(AppTheme.primaryGold));
      expect(find.text('1'), findsNothing);
      final tooltipSingle = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltipSingle.message, equals('Confianza en el valle de sombra'));

      await tester.tap(find.byType(VerseNoteMarker));
      expect(tapped, isTrue);

      // 3 notas: muestra contador '3' y resumen en Tooltip
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VerseNoteMarker(
              notes: [n1, n2, n3],
              enableHoverPreview: true,
              onTap: () {},
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.sticky_note_2_rounded), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      final tooltipMulti = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(
        tooltipMulti.message,
        contains('3 notas: Confianza en el valle de sombra (+2 notas más)'),
      );
    });
  });

  group('Marcadores de notas en ChapterReaderScreen y ContinuousReaderScreen', () {
    final psalmsBook = BibleBook(
      id: 19,
      nombre: 'Salmos',
      abreviatura: 'Sal',
      testamento: 'AT',
      orden: 19,
      totalCapitulos: 150,
    );

    final psalm101Verses = [
      BibleVerse.withIdentity(
        identity: VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 101,
          versiculo: 6,
        ),
        texto: 'Mis ojos pondré en los fieles de la tierra.',
      ),
      BibleVerse.withIdentity(
        identity: VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 101,
          versiculo: 7,
        ),
        texto: 'No habitará dentro de mi casa el que hace fraude.',
      ),
    ];

    final psalm23Verses = [
      BibleVerse.withIdentity(
        identity: VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 23,
          versiculo: 1,
        ),
        texto: 'Jehová es mi pastor; nada me faltará.',
      ),
      BibleVerse.withIdentity(
        identity: VerseIdentity(
          editionCode: 'RVR09',
          libroId: 19,
          capitulo: 23,
          versiculo: 4,
        ),
        texto: 'Aunque ande en valle de sombra de muerte, no temeré mal alguno.',
      ),
    ];

    testWidgets('ChapterReaderScreen: 1 sola consulta agrupada, separa Sal 101:7 de Pr 1:7 y actualiza marcador al agregar/eliminar', (tester) async {
      final fakeBible = _FakeBibleRepository(
        books: [psalmsBook],
        chapters: {'19:101': psalm101Verses},
      );
      final fakeProfile = _CountingInMemoryProfileRepository([
        _buildNote(
          id: 1,
          remoteId: 'note_sal101_7',
          canonicalKey: 'RVR09:19:101:7',
          versiculoId: 2001007,
          contenido: 'Nota exclusiva de Salmos 101:7',
        ),
        // Nota de Proverbios 1:7 (mismo ID legado 2001007, distinta clave canónica)
        _buildNote(
          id: 2,
          remoteId: 'note_pr1_7',
          canonicalKey: 'RVR09:20:1:7',
          versiculoId: 2001007,
          contenido: 'Nota exclusiva de Proverbios 1:7',
        ),
        // Nota histórica ambigua sin canonicalKey -> no debe aparecer como marcador
        _buildNote(
          id: 3,
          remoteId: 'note_ambig',
          canonicalKey: null,
          versiculoId: 2001007,
          contenido: 'Histórica ambigua',
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bibleRepositoryProvider.overrideWithValue(fakeBible),
            profileRepositoryProvider.overrideWithValue(fakeProfile),
            authStateProvider.overrideWithValue(const AsyncData(null)),
          ],
          child: MaterialApp(
            home: ChapterReaderScreen(book: psalmsBook, chapter: 101),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Solo 1 consulta agrupada (allNotesProvider), 0 consultas individuales por versículo
      expect(fakeProfile.getAllNotesCalls, equals(1));
      expect(fakeProfile.getNotesForVerseCalls, equals(0));

      // Solo aparece 1 marcador (Salmos 101:7), sin contador y sin mezclar Proverbios 1:7 ni ambiguas
      expect(find.byType(VerseNoteMarker), findsOneWidget);
      expect(find.text('2'), findsNothing);

      // Pulsar el marcador abre VerseNotesSheet
      await tester.tap(find.byType(VerseNoteMarker));
      await tester.pumpAndSettle();

      expect(find.byType(VerseNotesSheet), findsOneWidget);
      expect(find.text('Nota exclusiva de Salmos 101:7'), findsOneWidget);
      expect(find.text('Nota exclusiva de Proverbios 1:7'), findsNothing);

      // Agregar una segunda nota desde VerseNotesSheet
      await tester.tap(find.text('Nueva'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Segunda nota en Salmos 101:7',
      );
      await tester.tap(find.text('Guardar Nota'));
      await tester.pumpAndSettle();

      // Cerrar la hoja y verificar que el marcador ahora muestra contador '2'
      Navigator.of(tester.element(find.byType(VerseNotesSheet))).pop();
      await tester.pumpAndSettle();

      expect(find.byType(VerseNoteMarker), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      // Volver a abrir y eliminar ambas notas -> el marcador desaparece reactivamente
      await tester.tap(find.byType(VerseNoteMarker));
      await tester.pumpAndSettle();

      for (int i = 0; i < 2; i++) {
        await tester.tap(find.byTooltip('Eliminar nota').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Eliminar'));
        await tester.pumpAndSettle();
      }

      Navigator.of(tester.element(find.byType(VerseNotesSheet))).pop();
      await tester.pumpAndSettle();

      expect(find.byType(VerseNoteMarker), findsNothing);
    });

    testWidgets('ContinuousReaderScreen: muestra marcador con contador en Modo Corrido y abre VerseNotesSheet', (tester) async {
      final singleChapterPsalms = BibleBook(
        id: 19,
        nombre: 'Salmos',
        abreviatura: 'Sal',
        testamento: 'AT',
        orden: 19,
        totalCapitulos: 23,
      );
      final fakeBible = _FakeBibleRepository(
        books: [singleChapterPsalms],
        chapters: {'19:23': psalm23Verses},
      );
      final fakeProfile = _CountingInMemoryProfileRepository([
        _buildNote(
          id: 10,
          remoteId: 'note_sal23_4_a',
          canonicalKey: 'RVR09:19:23:4',
          versiculoId: 1923004,
          contenido: 'Primera nota en Salmos 23:4',
        ),
        _buildNote(
          id: 11,
          remoteId: 'note_sal23_4_b',
          canonicalKey: 'RVR09:19:23:4',
          versiculoId: 1923004,
          contenido: 'Segunda nota en Salmos 23:4',
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bibleRepositoryProvider.overrideWithValue(fakeBible),
            profileRepositoryProvider.overrideWithValue(fakeProfile),
            authStateProvider.overrideWithValue(const AsyncData(null)),
          ],
          child: const MaterialApp(
            home: ContinuousReaderScreen(
              initialBookId: 19,
              initialChapter: 23,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      // 1 sola consulta agrupada, 0 consultas por versículo
      expect(fakeProfile.getAllNotesCalls, equals(1));
      expect(fakeProfile.getNotesForVerseCalls, equals(0));

      // Marcador dorado con contador '2' junto a Salmos 23:4
      expect(find.byType(VerseNoteMarker), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      // Pulsar abre VerseNotesSheet mostrando ambas notas
      await tester.tap(find.byType(VerseNoteMarker));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(VerseNotesSheet), findsOneWidget);
      expect(find.text('Primera nota en Salmos 23:4'), findsOneWidget);
      expect(find.text('Segunda nota en Salmos 23:4'), findsOneWidget);
    });
  });
}
