import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/share_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/liturgical_colors.dart';
import '../../auth/presentation/auth_screen.dart';
import '../../profile/data/profile_repository.dart';
import '../../profile/models/saved_passage.dart';
import '../models/bible_book.dart';
import '../models/bible_verse.dart';
import 'widgets/passage_range_helper.dart';
import 'widgets/verse_note_marker.dart';
import 'widgets/verse_notes_sheet.dart';
import 'continuous_reader_screen.dart';

class ChapterReaderScreen extends ConsumerStatefulWidget {
  final BibleBook book;
  final int chapter;
  final int? initialVerse;

  const ChapterReaderScreen({
    super.key,
    required this.book,
    required this.chapter,
    this.initialVerse,
  });

  @override
  ConsumerState<ChapterReaderScreen> createState() => _ChapterReaderScreenState();
}

class _ChapterReaderScreenState extends ConsumerState<ChapterReaderScreen> {
  late int _currentChapter;
  int? _focusedVerseNumber;
  final Map<int, GlobalKey> _verseKeys = {};
  List<BibleVerse> _verses = [];
  bool _isLoading = true;
  double _fontSize = 18.0;
  Map<String, String> _highlights = {}; // canonicalKey -> hex color
  BibleVerse? _rangeAnchor;
  VerseRangeSelection? _activeRange;

  void _startRangeSelection(BibleVerse verse) {
    final range = VerseRangeSelection.build(
      availableVerses: _verses,
      anchor: verse,
      target: verse,
    );
    if (range == null) return;
    setState(() {
      _rangeAnchor = verse;
      _activeRange = range;
    });
  }

  void _extendRangeSelection(BibleVerse target) {
    final anchor = _rangeAnchor;
    if (anchor == null) return;
    final range = VerseRangeSelection.build(
      availableVerses: _verses,
      anchor: anchor,
      target: target,
    );
    if (range != null) {
      setState(() => _activeRange = range);
    }
  }

  void _clearRangeSelection() {
    setState(() {
      _rangeAnchor = null;
      _activeRange = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _currentChapter = widget.chapter;
    _focusedVerseNumber = widget.initialVerse;
    _loadChapter();
  }

  Future<void> _loadChapter() async {
    setState(() => _isLoading = true);
    final repo = ref.read(bibleRepositoryProvider);
    final profileRepo = ref.read(profileRepositoryProvider);

    final verses = await repo.getVerses(widget.book.id, _currentChapter);
    final hlList = await profileRepo.getHighlightsForChapter(widget.book.id, _currentChapter);
    final hlMap = <String, String>{
      for (final h in hlList)
        if (h.canonicalKey != null && h.canonicalKey!.isNotEmpty)
          h.canonicalKey!: h.color,
    };

    // Registrar en historial de lectura
    await profileRepo.logReading(
      libroId: widget.book.id,
      capitulo: _currentChapter,
      versiculoInicio: 1,
      versiculoFin: verses.isNotEmpty ? verses.last.numero : 1,
    );

    // Invalidar estadísticas para actualizar racha
    ref.invalidate(readingStatsProvider);

    if (mounted) {
      final targetVerse = _focusedVerseNumber;
      final hasTargetVerse =
          targetVerse != null && verses.any((v) => v.numero == targetVerse);
      setState(() {
        _verses = verses;
        _highlights = hlMap;
        _rangeAnchor = null;
        _activeRange = null;
        _focusedVerseNumber = hasTargetVerse ? targetVerse : null;
        _verseKeys.clear();
        for (final v in verses) {
          _verseKeys[v.numero] = GlobalKey();
        }
        _isLoading = false;
      });
      if (hasTargetVerse) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final ctx = _verseKeys[targetVerse]?.currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(
              ctx,
              alignment: 0.22,
              duration: const Duration(milliseconds: 280),
            );
          }
        });
      }
    }
  }

  void _nextChapter() {
    if (_currentChapter < widget.book.totalCapitulos) {
      setState(() => _currentChapter++);
      _loadChapter();
    }
  }

  void _prevChapter() {
    if (_currentChapter > 1) {
      setState(() => _currentChapter--);
      _loadChapter();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final notesByKey = ref.watch(notesByCanonicalKeyProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.book.nombre} $_currentChapter'),
        actions: [
          IconButton(
            icon: const Icon(Icons.text_fields_rounded),
            tooltip: 'Ajustar tamaño',
            onPressed: _showFontDialog,
          ),
          IconButton(
            icon: const Icon(Icons.chrome_reader_mode_outlined),
            tooltip: 'Cambiar a Modo Corrido',
            onPressed: () {
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                  builder: (_) => ContinuousReaderScreen(
                    initialBookId: widget.book.id,
                    initialChapter: _currentChapter,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: _activeRange != null
          ? VerseSelectionBar(
              selection: _activeRange!,
              onCancel: _clearRangeSelection,
              onSave: () {
                final selection = _activeRange;
                if (selection == null) return;
                if (!_requireAuthForStudy('guardar pasajes favoritos')) return;
                _showSavePassageDialog(selection.start, rangeSelection: selection);
              },
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                border: Border(top: BorderSide(color: Colors.grey.withValues(alpha: 0.2))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton.filledTonal(
                    onPressed: _currentChapter > 1 ? _prevChapter : null,
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: 'Capítulo anterior',
                  ),
                  Text(
                    'Capítulo $_currentChapter de ${widget.book.totalCapitulos}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  IconButton.filledTonal(
                    onPressed: _currentChapter < widget.book.totalCapitulos ? _nextChapter : null,
                    icon: const Icon(Icons.arrow_forward_rounded),
                    tooltip: 'Capítulo siguiente',
                  ),
                ],
              ),
            ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              itemCount: _verses.length,
              itemBuilder: (context, index) {
                final verse = _verses[index];
                final highlightColorHex = _highlights[verse.canonicalKey];
                final verseNotes = notesByKey[verse.canonicalKey] ?? const [];
                final isInRange = _activeRange?.containsVerse(verse) ?? false;

                Color? highlightBg;
                if (isInRange) {
                  highlightBg = AppTheme.primaryGold.withValues(alpha: 0.24);
                } else if (highlightColorHex != null) {
                  try {
                    final cleanHex = highlightColorHex.replaceAll('#', '');
                    highlightBg = Color(int.parse('0x55$cleanHex'));
                  } catch (_) {}
                }

                final isFocusedVerse = _focusedVerseNumber == verse.numero;
                return InkWell(
                  key: _verseKeys[verse.numero],
                  onTap: () {
                    if (_activeRange != null) {
                      _extendRangeSelection(verse);
                    } else {
                      _showVerseContextMenu(verse);
                    }
                  },
                  onLongPress: () => _startRangeSelection(verse),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: highlightBg ??
                          (isFocusedVerse
                              ? AppTheme.primaryGold.withValues(
                                  alpha: isDark ? 0.16 : 0.18,
                                )
                              : null),
                      borderRadius: BorderRadius.circular(8),
                      border: isInRange || isFocusedVerse
                          ? Border.all(
                              color: AppTheme.primaryGold.withValues(alpha: 0.75),
                              width: 1.25,
                            )
                          : null,
                    ),
                    child: RichText(
                      text: TextSpan(
                        style: GoogleFonts.merriweather(
                          fontSize: _fontSize,
                          height: 1.8,
                          color: isDark ? const Color(0xFFE2DDD5) : const Color(0xFF232323),
                        ),
                        children: [
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 8.0),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Text(
                                    '${verse.numero}',
                                    style: TextStyle(
                                      fontSize: _fontSize * 0.72,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGold,
                                    ),
                                  ),
                                  if (verseNotes.isNotEmpty)
                                    VerseNoteMarker(
                                      notes: verseNotes,
                                      fontSize: _fontSize,
                                      onTap: () => VerseNotesSheet.show(
                                        context,
                                        verse: verse,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          TextSpan(text: verse.texto),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  void _showVerseContextMenu(BibleVerse verse) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      verse.referencia,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                Text(
                  '"${verse.texto}"',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontStyle: FontStyle.italic, fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                const Divider(),

                // Opciones de acción
                ListTile(
                  leading: const Icon(Icons.bookmark_add_rounded, color: AppTheme.primaryGold),
                  title: const Text('Guardar en mi perfil', style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: const Text('Guardar pasaje con etiquetas y notas'),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (!_requireAuthForStudy('guardar pasajes favoritos')) return;
                    _showSavePassageDialog(verse);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.checklist_rounded, color: AppTheme.primaryGold),
                  title: const Text('Seleccionar pasaje (rango)'),
                  subtitle: const Text('Elegir varios versículos consecutivos'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _startRangeSelection(verse);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.edit_note_rounded, color: LiturgicalColors.verde),
                  title: const Text('Añadir nota personal'),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (!_requireAuthForStudy('añadir notas personales')) return;
                    _showAddNoteDialog(verse);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.sticky_note_2_outlined, color: LiturgicalColors.verde),
                  title: const Text('Ver mis notas'),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (!_requireAuthForStudy('ver tus notas personales')) return;
                    VerseNotesSheet.show(
                      context,
                      verse: verse,
                      referenceLabel: verse.referencia,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.format_paint_rounded, color: LiturgicalColors.morado),
                  title: const Text('Subrayar versículo'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildColorDot(verse, '#FFF176', 'Amarillo'),
                      _buildColorDot(verse, '#A5D6A7', 'Verde'),
                      _buildColorDot(verse, '#90CAF9', 'Azul'),
                      _buildColorDot(verse, '#F48FB1', 'Rosa'),
                      _buildColorDot(verse, '#CE93D8', 'Morado'),
                    ],
                  ),
                ),
                if (_highlights.containsKey(verse.canonicalKey))
                  Semantics(
                    button: true,
                    label: 'Quitar subrayado',
                    child: ListTile(
                      leading: const Icon(Icons.format_color_reset_rounded, color: Colors.grey),
                      title: const Text('Quitar subrayado'),
                      onTap: () async {
                        Navigator.pop(ctx);
                        if (!_requireAuthForStudy('eliminar subrayados')) return;
                        final profileRepo = ref.read(profileRepositoryProvider);
                        try {
                          await profileRepo.removeHighlight(verse.identity);
                          ref.invalidate(readingStatsProvider);
                          if (!mounted) return;
                          setState(() {
                            _highlights.remove(verse.canonicalKey);
                          });
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Subrayado eliminado')),
                          );
                        } catch (e) {
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(e.toString())),
                          );
                        }
                      },
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.share_rounded, color: AppTheme.primaryGold),
                  title: const Text('Compartir versículo', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('WhatsApp, redes o en el Foro Verbum'),
                  onTap: () {
                    Navigator.pop(ctx);
                    ShareService.shareVerse(
                      context: context,
                      reference: verse.referencia,
                      text: verse.texto,
                      bookId: verse.libroId,
                      chapter: verse.capitulo,
                      verse: verse.numero,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: const Text('Copiar versículo'),
                  onTap: () {
                    Clipboard.setData(
                      ClipboardData(
                        text: ShareService.formatSharedPassage(
                          reference: verse.referencia,
                          text: verse.texto,
                          bookId: verse.libroId,
                          chapter: verse.capitulo,
                          verse: verse.numero,
                        ),
                      ),
                    );
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Versículo copiado con enlace de Verbum')),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  bool _requireAuthForStudy(String actionLabel) {
    if (AuthService.instance.isSignedIn) return true;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.lock_person_rounded, color: AppTheme.primaryGold),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Inicia sesión requerida',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          'Para $actionLabel y sincronizar tu estudio personal necesitas iniciar sesión en tu cuenta Verbum.',
          style: const TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGold,
              foregroundColor: Colors.black,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AuthScreen()),
              );
            },
            child: const Text(
              'Iniciar Sesión',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    return false;
  }

  Widget _buildColorDot(BibleVerse verse, String colorHex, String colorName) {
    final isSelected =
        _highlights[verse.canonicalKey]?.toUpperCase() == colorHex.toUpperCase();
    return Semantics(
      button: true,
      selected: isSelected,
      label: 'Subrayar en $colorName',
      child: Tooltip(
        message: 'Subrayar en $colorName',
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          canRequestFocus: true,
          onTap: () async {
            Navigator.pop(context);
            if (!_requireAuthForStudy('subrayar versículos')) return;
            final profileRepo = ref.read(profileRepositoryProvider);
            try {
              if (isSelected) {
                await profileRepo.removeHighlight(verse.identity);
                ref.invalidate(readingStatsProvider);
                if (!mounted) return;
                setState(() {
                  _highlights.remove(verse.canonicalKey);
                });
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Subrayado eliminado')),
                );
              } else {
                await profileRepo.addHighlight(
                  verse.id,
                  colorHex,
                  identity: verse.identity,
                );
                ref.invalidate(readingStatsProvider);
                if (!mounted) return;
                setState(() {
                  _highlights[verse.canonicalKey] = colorHex;
                });
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Versículo resaltado en $colorName')),
                );
              }
            } catch (e) {
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(e.toString())),
              );
            }
          },
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 4),
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: Color(int.parse('0xFF${colorHex.replaceAll('#', '')}')),
              shape: BoxShape.circle,
              border: Border.all(
                color: isSelected ? AppTheme.primaryGold : Colors.black26,
                width: isSelected ? 2.2 : 1.0,
              ),
            ),
            child: isSelected
                ? const Icon(Icons.check, size: 14, color: Colors.black87)
                : null,
          ),
        ),
      ),
    );
  }

  /// Diálogo oficial de "Guardar pasaje en mi perfil" (soporta versículo individual o rango consecutivo)
  void _showSavePassageDialog(
    BibleVerse verse, {
    VerseRangeSelection? rangeSelection,
  }) {
    final titleController = TextEditingController();
    final noteController = TextEditingController();
    String selectedTag = 'Fe';
    String selectedColor = '#C9A227';
    final displayRef = rangeSelection?.displayReference ?? verse.referencia;
    final displayText = rangeSelection?.combinedText ?? verse.texto;

    final tags = ['Fe', 'Oración', 'Consuelo', 'Esperanza', 'Gratitud', 'Amor', 'Paz', 'Sabiduría'];
    final colors = [
      {'hex': '#C9A227', 'name': 'Dorado'},
      {'hex': '#6A2C8F', 'name': 'Morado'},
      {'hex': '#2E7D32', 'name': 'Verde'},
      {'hex': '#B22234', 'name': 'Rojo'},
      {'hex': '#1E88E5', 'name': 'Azul'},
    ];

    showDialog(
      context: context,
      builder: (dCtx) {
        return StatefulBuilder(
          builder: (context, setDState) {
            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.bookmark_added_rounded, color: AppTheme.primaryGold),
                  const SizedBox(width: 8),
                  const Text('Guardar en mi Perfil'),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayRef,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '"$displayText"',
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.grey),
                    ),
                    const SizedBox(height: 16),

                    // Título opcional
                    TextField(
                      controller: titleController,
                      decoration: const InputDecoration(
                        labelText: 'Título personalizado (opcional)',
                        hintText: 'ej. Confianza en el Señor',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Selector de etiqueta
                    const Text('Etiqueta temática:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: tags.map((t) {
                        final isSel = selectedTag == t;
                        return ChoiceChip(
                          label: Text(t),
                          selected: isSel,
                          onSelected: (_) => setDState(() => selectedTag = t),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),

                    // Color de la tarjeta
                    const Text('Color de la tarjeta:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Row(
                      children: colors.map((c) {
                        final hex = c['hex']!;
                        final isSel = selectedColor == hex;
                        return GestureDetector(
                          onTap: () => setDState(() => selectedColor = hex),
                          child: Container(
                            margin: const EdgeInsets.only(right: 10),
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Color(int.parse('0xFF${hex.replaceAll('#', '')}')),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSel ? Colors.black : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                            child: isSel ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),

                    // Nota rápida opcional
                    TextField(
                      controller: noteController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Nota rápida o reflexión (opcional)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGold,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () async {
                    final isCustodio = ref.read(isCustodioProvider);
                    final profileRepo = ref.read(profileRepositoryProvider);
                    final maxPassages = VerbumPlanLimits.passagesLimitFor(isCustodio);
                    final existing = await profileRepo.getSavedPassages();
                    if (existing.length >= maxPassages) {
                      if (dCtx.mounted) Navigator.pop(dCtx);
                      if (mounted) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(
                            content: Text(
                              isCustodio
                                  ? 'Has alcanzado la cuota vigente de Custodio de la Palabra ($maxPassages pasajes). Puedes organizar tu Relicario desde Perfil.'
                                  : 'Has alcanzado la cuota de Camino Abierto ($maxPassages pasajes). Puedes organizar tu Relicario desde Perfil.',
                            ),
                            duration: const Duration(seconds: 4),
                          ),
                        );
                      }
                      return;
                    }

                    final passage = rangeSelection != null
                        ? rangeSelection.toSavedPassage(
                            perfilId: 1,
                            titulo: titleController.text,
                            etiqueta: selectedTag,
                            color: selectedColor,
                            notas: noteController.text,
                          )
                        : SavedPassage(
                            perfilId: 1,
                            titulo: titleController.text.trim().isNotEmpty ? titleController.text.trim() : null,
                            referenciaInicio: verse.referencia,
                            libroId: verse.libroId,
                            capituloInicio: verse.capitulo,
                            versiculoInicio: verse.numero,
                            textoSnapshot: verse.texto,
                            etiqueta: selectedTag,
                            color: selectedColor,
                            fechaGuardado: DateTime.now(),
                            notas: noteController.text.trim().isNotEmpty ? noteController.text.trim() : null,
                            editionCode: verse.editionCode,
                            schemaVersion: verse.schemaVersion,
                            canonicalStartKey: verse.canonicalKey,
                            canonicalEndKey: verse.canonicalKey,
                          );

                    try {
                      await profileRepo.savePassage(passage);
                    } on PlanLimitExceededException catch (e) {
                      if (dCtx.mounted) Navigator.pop(dCtx);
                      if (mounted) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(content: Text(e.toString())),
                        );
                      }
                      return;
                    }
                    ref.invalidate(savedPassagesProvider);
                    ref.invalidate(readingStatsProvider);
                    if (rangeSelection != null && mounted) {
                      _clearRangeSelection();
                    }

                    if (dCtx.mounted) Navigator.pop(dCtx);
                    if (mounted) {
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        SnackBar(content: Text('Pasaje guardado en tu perfil ($selectedTag)')),
                      );
                    }
                  },
                  child: const Text('Guardar'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showAddNoteDialog(BibleVerse verse) {
    final noteController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        bool isSaving = false;
        String? errorMessage;
        return StatefulBuilder(
          builder: (_, setDialogState) => AlertDialog(
            title: Text('Nota en ${verse.referencia}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: noteController,
                  enabled: !isSaving,
                  maxLines: 4,
                  autofocus: true,
                  onChanged: (_) {
                    if (errorMessage != null) {
                      setDialogState(() => errorMessage = null);
                    }
                  },
                  decoration: const InputDecoration(
                    hintText: 'Escribe tu reflexión o apunte personal...',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.redAccent.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.redAccent,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            errorMessage!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Colors.redAccent,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              ElevatedButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        final text = noteController.text.trim();
                        if (text.isEmpty) return;
                        setDialogState(() {
                          isSaving = true;
                          errorMessage = null;
                        });
                        try {
                          final profileRepo = ref.read(profileRepositoryProvider);
                          await profileRepo.addNote(
                            verse.id,
                            text,
                            identity: verse.identity,
                          );
                          ref.invalidate(notesForVerseProvider(verse.identity));
                          ref.invalidate(allNotesProvider);
                          ref.invalidate(readingStatsProvider);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Nota guardada')),
                            );
                          }
                        } catch (e) {
                          if (ctx.mounted) {
                            setDialogState(() => errorMessage = e.toString());
                          }
                        } finally {
                          if (ctx.mounted) {
                            setDialogState(() => isSaving = false);
                          }
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Guardar Nota'),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showFontDialog() {
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDState) {
            return AlertDialog(
              title: const Text('Tamaño de fuente'),
              content: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.filledTonal(
                    onPressed: () {
                      if (_fontSize > 14) {
                        setState(() => _fontSize -= 2);
                        setDState(() {});
                      }
                    },
                    icon: const Icon(Icons.remove),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text('${_fontSize.toInt()} pt', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  ),
                  IconButton.filledTonal(
                    onPressed: () {
                      if (_fontSize < 32) {
                        setState(() => _fontSize += 2);
                        setDState(() {});
                      }
                    },
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Listo')),
              ],
            );
          },
        );
      },
    );
  }
}
