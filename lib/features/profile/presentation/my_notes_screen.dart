import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/liturgical_colors.dart';
import '../../bible/data/bible_initial_data.dart';
import '../../bible/presentation/chapter_reader_screen.dart';
import '../models/user_annotation.dart';

/// Pantalla completa de «Mis notas» accesible desde Perfil.
class MyNotesScreen extends StatelessWidget {
  const MyNotesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mis notas'),
      ),
      body: const MyNotesListView(),
    );
  }
}

/// Vista reutilizable de notas personales (usada en el Relicario y en [MyNotesScreen]).
/// - Separada de las observaciones embebidas en pasajes guardados.
/// - Permite buscar, editar, eliminar y abrir el versículo correspondiente.
/// - Conserva visibles los registros históricos ambiguos etiquetados como «Pendiente de revisión».
class MyNotesListView extends ConsumerStatefulWidget {
  const MyNotesListView({super.key});

  @override
  ConsumerState<MyNotesListView> createState() => _MyNotesListViewState();
}

class _MyNotesListViewState extends ConsumerState<MyNotesListView> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  static String resolveReferenceLabel(UserNote note) {
    final id = note.identity;
    if (id != null) {
      final matches = BibleInitialData.books.where((b) => b.id == id.libroId);
      final bookName =
          matches.isNotEmpty ? matches.first.nombre : 'Libro ${id.libroId}';
      return '$bookName ${id.capitulo}:${id.versiculo}';
    }
    if (note.referencia != null && note.referencia!.trim().isNotEmpty) {
      return note.referencia!.trim();
    }
    return 'Registro histórico (ID ${note.versiculoId})';
  }

  static String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final d = local.day.toString().padLeft(2, '0');
    final m = local.month.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$d/$m/${local.year} $h:$min';
  }

  static void openNoteInBible(BuildContext context, UserNote note) {
    final id = note.identity;
    if (id == null) return;
    final matches = BibleInitialData.books.where((b) => b.id == id.libroId);
    if (matches.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChapterReaderScreen(
          book: matches.first,
          chapter: id.capitulo,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final notesAsync = ref.watch(allNotesProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Buscar por texto, referencia o edición...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      tooltip: 'Limpiar búsqueda',
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    )
                  : null,
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onChanged: (val) => setState(() => _query = val.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: notesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline_rounded, color: Colors.redAccent, size: 40),
                    const SizedBox(height: 10),
                    const Text(
                      'No se pudieron cargar tus notas personales.',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Text('$err', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () => ref.invalidate(allNotesProvider),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            ),
            data: (allNotes) {
              if (allNotes.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.sticky_note_2_outlined,
                        size: 56,
                        color: Colors.grey.withValues(alpha: 0.45),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Aún no tienes notas personales',
                        style: TextStyle(fontSize: 16, color: Colors.grey),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Toca un versículo en el lector para añadir una nota.',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ),
                );
              }

              final filtered = _query.isEmpty
                  ? allNotes
                  : allNotes.where((note) {
                      final refLabel = resolveReferenceLabel(note).toLowerCase();
                      final content = note.contenido.toLowerCase();
                      final edition = (note.editionCode ?? '').toLowerCase();
                      return content.contains(_query) ||
                          refLabel.contains(_query) ||
                          edition.contains(_query);
                    }).toList();

              if (filtered.isEmpty) {
                return const Center(
                  child: Text(
                    'No se encontraron notas con esa búsqueda.',
                    style: TextStyle(color: Colors.grey),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final note = filtered[index];
                  final identity = note.identity;
                  final isAmbiguous = identity == null;
                  final canMutate = !isAmbiguous &&
                      note.remoteId != null &&
                      note.remoteId!.trim().isNotEmpty;
                  final refLabel = resolveReferenceLabel(note);

                  return Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: isAmbiguous
                            ? Colors.amber.withValues(alpha: 0.65)
                            : AppTheme.primaryGold.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                isAmbiguous
                                    ? Icons.warning_amber_rounded
                                    : Icons.sticky_note_2_outlined,
                                size: 18,
                                color: isAmbiguous
                                    ? Colors.amber.shade700
                                    : LiturgicalColors.verde,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      refLabel,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                    if (note.editionCode != null)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isDark
                                              ? Colors.white.withValues(alpha: 0.08)
                                              : Colors.black.withValues(alpha: 0.06),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          note.editionCode!,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.grey,
                                          ),
                                        ),
                                      ),
                                    if (isAmbiguous)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.amber.withValues(alpha: 0.2),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          'Pendiente de revisión',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.amber.shade900,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (canMutate) ...[
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  tooltip: 'Editar nota',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _showEditDialog(note, refLabel),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                    color: Colors.redAccent,
                                  ),
                                  tooltip: 'Eliminar nota',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _confirmDelete(note),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            note.contenido,
                            style: const TextStyle(fontSize: 14, height: 1.5),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _formatDate(note.fechaModificacion),
                                style: const TextStyle(fontSize: 11, color: Colors.grey),
                              ),
                              if (!isAmbiguous)
                                TextButton.icon(
                                  onPressed: () => openNoteInBible(context, note),
                                  icon: const Icon(Icons.menu_book_rounded, size: 14),
                                  label: const Text(
                                    'Abrir versículo',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _showEditDialog(UserNote note, String refLabel) async {
    final identity = note.identity;
    final remoteId = note.remoteId;
    if (identity == null || remoteId == null || remoteId.trim().isEmpty) return;

    final controller = TextEditingController(text: note.contenido);
    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Editar nota en $refLabel'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          autofocus: true,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Actualiza tu nota personal...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final text = controller.text.trim();
              if (text.isEmpty) return;
              final repo = ref.read(profileRepositoryProvider);
              await repo.updateNote(
                remoteId: remoteId,
                identity: identity,
                contenido: text,
              );
              ref.invalidate(allNotesProvider);
              ref.invalidate(notesForVerseProvider(identity));
              ref.invalidate(readingStatsProvider);
              if (dCtx.mounted) Navigator.pop(dCtx);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Nota actualizada')),
                );
              }
            },
            child: const Text('Guardar cambios'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(UserNote note) async {
    final identity = note.identity;
    final remoteId = note.remoteId;
    if (identity == null || remoteId == null || remoteId.trim().isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Eliminar nota'),
        content: const Text('¿Deseas eliminar esta nota personal de forma permanente?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final repo = ref.read(profileRepositoryProvider);
    await repo.deleteNote(remoteId: remoteId, identity: identity);
    ref.invalidate(allNotesProvider);
    ref.invalidate(notesForVerseProvider(identity));
    ref.invalidate(readingStatsProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nota eliminada')),
      );
    }
  }
}
