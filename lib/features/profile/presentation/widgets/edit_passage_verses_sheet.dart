import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/providers/app_providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/verse_identity.dart';
import '../../../bible/models/bible_verse.dart';
import '../../../bible/presentation/widgets/passage_range_helper.dart';
import '../../models/saved_passage.dart';

const bool _kUseFirebaseEmulator =
    bool.fromEnvironment('USE_FIREBASE_EMULATOR', defaultValue: false);

/// Hoja modal compartida para activar o retirar versículos individuales dentro
/// de un [SavedPassage] agrupado, conservando `remoteId`, título, etiqueta y notas.
class EditPassageVersesSheet extends ConsumerStatefulWidget {
  final SavedPassage passage;

  /// Margen inferior adicional opcional (por ejemplo en pruebas que simulan el
  /// aviso inferior fijo de Firebase Auth Emulator en Web).
  final double? bottomOverlayInset;

  const EditPassageVersesSheet({
    super.key,
    required this.passage,
    this.bottomOverlayInset,
  });

  @override
  ConsumerState<EditPassageVersesSheet> createState() =>
      _EditPassageVersesSheetState();
}

class _EditPassageVersesSheetState
    extends ConsumerState<EditPassageVersesSheet> {
  List<BibleVerse> _verses = const [];
  final Set<String> _selectedKeys = <String>{};
  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPassageVerses();
  }

  Future<void> _loadPassageVerses() async {
    try {
      final bibleRepo = ref.read(bibleRepositoryProvider);
      final passage = widget.passage;
      final loaded = <BibleVerse>[];

      if (passage.verseKeys != null && passage.verseKeys!.isNotEmpty) {
        final identities =
            passage.verseKeys!.map(VerseIdentity.parseCanonicalKey).toList();
        final chapters = identities.map((id) => id.capitulo).toSet().toList()
          ..sort();
        final byKey = <String, BibleVerse>{};
        for (final cap in chapters) {
          final capVerses = await bibleRepo.getVerses(passage.libroId, cap);
          for (final v in capVerses) {
            byKey[v.canonicalKey] = v;
          }
        }
        for (final id in identities) {
          final match = byKey[id.canonicalKey];
          if (match != null) {
            loaded.add(match);
          }
        }
      } else {
        final start = passage.startIdentity;
        final end = passage.endIdentity;
        final startPos = (start.capitulo * 1000) + start.versiculo;
        final endPos = (end.capitulo * 1000) + end.versiculo;
        for (int cap = start.capitulo; cap <= end.capitulo; cap++) {
          final capVerses = await bibleRepo.getVerses(passage.libroId, cap);
          for (final v in capVerses) {
            final pos = (v.capitulo * 1000) + v.numero;
            if (pos >= startPos && pos <= endPos) {
              loaded.add(v);
            }
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _verses = loaded;
        _selectedKeys
          ..clear()
          ..addAll(loaded.map((v) => v.canonicalKey));
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudieron cargar los versículos del pasaje: $e';
        _isLoading = false;
      });
    }
  }

  String _previewReference() {
    if (_selectedKeys.isEmpty) {
      return 'Ningún versículo seleccionado';
    }
    final selectedIdentities = _verses
        .where((v) => _selectedKeys.contains(v.canonicalKey))
        .map((v) => v.identity)
        .toList();
    if (selectedIdentities.isEmpty) {
      return widget.passage.referenciaCompleta;
    }
    final first = _verses.first;
    final bookLabel = first.libroAbreviatura ??
        first.libroNombre ??
        widget.passage.referenciaInicio.split(' ').first;
    return SavedPassage.formatReferenceForIdentities(
      selectedIdentities,
      bookLabel: bookLabel,
    );
  }

  Future<void> _handleSave() async {
    if (_isSaving) return;

    final removedKeys = _verses
        .where((v) => !_selectedKeys.contains(v.canonicalKey))
        .map((v) => v.canonicalKey)
        .toList();

    // Si no hubo cambios, cerrar limpiamente sin escribir
    if (removedKeys.isEmpty && _selectedKeys.length == _verses.length) {
      if (mounted) Navigator.pop(context, false);
      return;
    }

    // Si se quitaron todos los versículos, pedir confirmación explícita de borrado completo
    if (_selectedKeys.isEmpty) {
      final confirmDelete = await showDialog<bool>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: const Text('¿Eliminar el pasaje completo?'),
          content: Text(
            'Al retirar todos los versículos de "${widget.passage.referenciaCompleta}", '
            'el pasaje completo se eliminará de tu Relicario. Tus notas personales permanecerán intactas.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Eliminar pasaje'),
            ),
          ],
        ),
      );

      if (confirmDelete != true) return;
      setState(() => _isSaving = true);
      try {
        final repo = ref.read(profileRepositoryProvider);
        await repo.deleteSavedPassage(
          widget.passage.id ?? 0,
          remoteId: widget.passage.remoteId,
        );
        ref.invalidate(savedPassagesProvider);
        ref.invalidate(readingStatsProvider);
        if (!mounted) return;
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pasaje eliminado del Relicario')),
        );
      } finally {
        if (mounted) setState(() => _isSaving = false);
      }
      return;
    }

    setState(() => _isSaving = true);
    try {
      final textsByKey = <String, String>{
        for (final v in _verses) v.canonicalKey: v.texto,
      };
      final first = _verses.first;
      final bookLabel = first.libroAbreviatura ?? first.libroNombre;

      final updated = widget.passage.removeVerses(
        removedKeys,
        verseTextsByKey: textsByKey,
        bookLabel: bookLabel,
      );
      if (updated == null) return;

      final repo = ref.read(profileRepositoryProvider);
      await repo.updateSavedPassage(updated);
      ref.invalidate(savedPassagesProvider);
      ref.invalidate(readingStatsProvider);

      if (!mounted) return;
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Versículos actualizados (${updated.referenciaCompleta})'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo actualizar el pasaje: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final maxHeight = media.size.height * 0.85;

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth =
              constraints.maxWidth.isFinite ? constraints.maxWidth : media.size.width;
          final effectiveBottomClearance = widget.bottomOverlayInset ??
              ((kIsWeb && _kUseFirebaseEmulator)
                  ? VerseSelectionBar.defaultEmulatorBannerClearance(
                      maxWidth: availableWidth,
                    )
                  : 0.0);

          return Center(
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 640,
                maxHeight: maxHeight,
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  14 + effectiveBottomClearance,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Encabezado
                    Row(
                      children: [
                        const Icon(
                          Icons.checklist_rounded,
                          color: AppTheme.primaryGold,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Editar versículos',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 20),
                          tooltip: 'Cerrar',
                          onPressed: _isSaving ? null : () => Navigator.pop(context, false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _isLoading
                          ? widget.passage.referenciaCompleta
                          : '${_previewReference()} · ${_selectedKeys.length} de ${_verses.length} seleccionados',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: (!_isLoading && _selectedKeys.isEmpty)
                            ? Colors.redAccent
                            : AppTheme.primaryGold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Divider(height: 1),

                    // Lista de versículos
                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: _verses.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final verse = _verses[index];
                            final isChecked =
                                _selectedKeys.contains(verse.canonicalKey);
                            return CheckboxListTile(
                              value: isChecked,
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              activeColor: AppTheme.primaryGold,
                              title: Text(
                                '${verse.capitulo}:${verse.numero} ${verse.texto}',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.45,
                                  decoration: isChecked
                                      ? null
                                      : TextDecoration.lineThrough,
                                  color: isChecked
                                      ? theme.textTheme.bodyLarge?.color
                                      : Colors.grey,
                                ),
                              ),
                              onChanged: _isSaving
                                  ? null
                                  : (checked) {
                                      setState(() {
                                        if (checked == true) {
                                          _selectedKeys.add(verse.canonicalKey);
                                        } else {
                                          _selectedKeys
                                              .remove(verse.canonicalKey);
                                        }
                                      });
                                    },
                            );
                          },
                        ),
                      ),

                    const Divider(height: 1),
                    const SizedBox(height: 10),

                    // Acciones (Wrap responsive para evitar overflow en 375px y despejadas sobre aviso Emulator)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: _isSaving
                              ? null
                              : () => Navigator.pop(context, false),
                          child: const Text('Cancelar'),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _selectedKeys.isEmpty
                                ? Colors.redAccent
                                : AppTheme.primaryGold,
                            foregroundColor: _selectedKeys.isEmpty
                                ? Colors.white
                                : Colors.black,
                          ),
                          onPressed: (_isLoading || _error != null || _isSaving)
                              ? null
                              : _handleSave,
                          icon: Icon(
                            _selectedKeys.isEmpty
                                ? Icons.delete_outline_rounded
                                : Icons.check_rounded,
                            size: 16,
                          ),
                          label: const Text('Guardar cambios'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
