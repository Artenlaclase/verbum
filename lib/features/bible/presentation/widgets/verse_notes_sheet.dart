import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/providers/app_providers.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/liturgical_colors.dart';
import '../../../profile/models/user_annotation.dart';
import '../../models/bible_verse.dart';

/// Hoja modal compartida entre ChapterReaderScreen y ContinuousReaderScreen
/// para consultar, crear, editar y eliminar notas personales de un versículo
/// mediante `notesForVerseProvider(verse.identity)` y `remoteId` estable.
class VerseNotesSheet extends ConsumerStatefulWidget {
  final BibleVerse verse;
  final String referenceLabel;

  const VerseNotesSheet({
    super.key,
    required this.verse,
    required this.referenceLabel,
  });

  static Future<void> show(
    BuildContext context, {
    required BibleVerse verse,
    String? referenceLabel,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => VerseNotesSheet(
        verse: verse,
        referenceLabel: referenceLabel ?? verse.referencia,
      ),
    );
  }

  @override
  ConsumerState<VerseNotesSheet> createState() => _VerseNotesSheetState();
}

class _VerseNotesSheetState extends ConsumerState<VerseNotesSheet> {
  final Set<String> _deletingRemoteIds = <String>{};
  bool _isMutating = false;

  BibleVerse get verse => widget.verse;
  String get referenceLabel => widget.referenceLabel;

  @override
  Widget build(BuildContext context) {
    final identity = verse.identity;
    final notesAsync = ref.watch(notesForVerseProvider(identity));
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.of(context).size.height * 0.72;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.sticky_note_2_outlined, color: LiturgicalColors.verde),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Mis notas en $referenceLabel',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          verse.editionCode,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.grey,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed:
                        _isMutating ? null : () => _showNoteEditorDialog(context),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Nueva'),
                  ),
                ],
              ),
              const Divider(height: 16),
              Flexible(
                child: notesAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (err, _) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 36),
                        const SizedBox(height: 8),
                        Text(
                          'No se pudieron cargar tus notas.',
                          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$err',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () => ref.invalidate(notesForVerseProvider(identity)),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                  data: (notes) {
                    if (notes.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.note_alt_outlined,
                                size: 42,
                                color: Colors.grey.withValues(alpha: 0.55),
                              ),
                              const SizedBox(height: 10),
                              const Text(
                                'Aún no tienes notas en este versículo.',
                                style: TextStyle(color: Colors.grey, fontSize: 14),
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton.icon(
                                onPressed: _isMutating
                                    ? null
                                    : () => _showNoteEditorDialog(context),
                                icon: const Icon(Icons.edit_note_rounded, size: 18),
                                label: const Text('Añadir nota'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return ListView.separated(
                      shrinkWrap: true,
                      itemCount: notes.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (ctx, index) {
                        final note = notes[index];
                        final canMutate = note.remoteId != null &&
                            note.remoteId!.trim().isNotEmpty &&
                            note.canonicalKey != null;

                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: theme.brightness == Brightness.dark
                                ? const Color(0xFF23262B)
                                : const Color(0xFFF6F2E9),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppTheme.primaryGold.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                note.contenido,
                                style: const TextStyle(fontSize: 14, height: 1.45),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _formatDate(note.fechaModificacion),
                                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                                  ),
                                  if (canMutate) ...[
                                    Builder(
                                      builder: (_) {
                                        final rid = note.remoteId!.trim();
                                        final isDeletingThis =
                                            _deletingRemoteIds.contains(rid);
                                        return Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 18,
                                              ),
                                              tooltip: 'Editar nota',
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onPressed: (_isMutating ||
                                                      isDeletingThis)
                                                  ? null
                                                  : () => _showNoteEditorDialog(
                                                        context,
                                                        existingNote: note,
                                                      ),
                                            ),
                                            IconButton(
                                              icon: isDeletingThis
                                                  ? const SizedBox(
                                                      width: 16,
                                                      height: 16,
                                                      child:
                                                          CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                    )
                                                  : const Icon(
                                                      Icons
                                                          .delete_outline_rounded,
                                                      size: 18,
                                                      color: Colors.redAccent,
                                                    ),
                                              tooltip: 'Eliminar nota',
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onPressed: (_isMutating ||
                                                      isDeletingThis)
                                                  ? null
                                                  : () => _confirmDeleteNote(
                                                        context,
                                                        note,
                                                      ),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showNoteEditorDialog(
    BuildContext context, {
    UserNote? existingNote,
  }) async {
    if (_isMutating) return;
    final isEdit = existingNote != null;
    final controller = TextEditingController(text: existingNote?.contenido ?? '');

    await showDialog<void>(
      context: context,
      builder: (dCtx) {
        bool isSaving = false;
        String? errorMessage;
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text(
              isEdit
                  ? 'Editar nota en $referenceLabel'
                  : 'Nota en $referenceLabel',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: controller,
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
                onPressed: isSaving ? null : () => Navigator.pop(dCtx),
                child: const Text('Cancelar'),
              ),
              ElevatedButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        final text = controller.text.trim();
                        if (text.isEmpty) return;
                        setDialogState(() {
                          isSaving = true;
                          errorMessage = null;
                        });
                        final profileRepo = ref.read(profileRepositoryProvider);
                        final identity = verse.identity;
                        try {
                          if (isEdit && existingNote.remoteId != null) {
                            await profileRepo.updateNote(
                              remoteId: existingNote.remoteId!,
                              identity: identity,
                              contenido: text,
                            );
                          } else {
                            await profileRepo.addNote(
                              verse.id,
                              text,
                              identity: identity,
                            );
                          }
                          ref.invalidate(notesForVerseProvider(identity));
                          ref.invalidate(allNotesProvider);
                          ref.invalidate(readingStatsProvider);
                          if (dCtx.mounted) Navigator.pop(dCtx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  isEdit ? 'Nota actualizada' : 'Nota guardada',
                                ),
                              ),
                            );
                          }
                        } catch (e) {
                          if (dCtx.mounted) {
                            setDialogState(() => errorMessage = e.toString());
                          }
                        } finally {
                          if (dCtx.mounted) {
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
                    : Text(isEdit ? 'Guardar cambios' : 'Guardar Nota'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmDeleteNote(
    BuildContext context,
    UserNote note,
  ) async {
    final remoteId = note.remoteId?.trim();
    if (remoteId == null || remoteId.isEmpty) return;
    if (_isMutating || _deletingRemoteIds.contains(remoteId)) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) {
        bool submitted = false;
        return StatefulBuilder(
          builder: (_, setDialogState) => AlertDialog(
            title: const Text('Eliminar nota'),
            content: const Text(
              '¿Deseas eliminar esta nota personal de forma permanente?',
            ),
            actions: [
              TextButton(
                onPressed: submitted ? null : () => Navigator.pop(dCtx, false),
                child: const Text('Cancelar'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white,
                ),
                onPressed: submitted
                    ? null
                    : () {
                        setDialogState(() => submitted = true);
                        Navigator.pop(dCtx, true);
                      },
                child: const Text('Eliminar'),
              ),
            ],
          ),
        );
      },
    );

    if (confirmed != true || !mounted) return;
    if (_isMutating || _deletingRemoteIds.contains(remoteId)) return;

    setState(() {
      _isMutating = true;
      _deletingRemoteIds.add(remoteId);
    });

    try {
      final profileRepo = ref.read(profileRepositoryProvider);
      final identity = verse.identity;
      await profileRepo.deleteNote(remoteId: remoteId, identity: identity);
      ref.invalidate(notesForVerseProvider(identity));
      ref.invalidate(allNotesProvider);
      ref.invalidate(readingStatsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nota eliminada')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo eliminar la nota: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _deletingRemoteIds.remove(remoteId);
          _isMutating = false;
        });
      }
    }
  }

  static String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final d = local.day.toString().padLeft(2, '0');
    final m = local.month.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$d/$m/${local.year} $h:$min';
  }
}
