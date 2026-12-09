import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/providers/auth_providers.dart';
import '../../../core/services/share_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/presentation/auth_screen.dart';
import '../../bible/data/bible_initial_data.dart';
import '../../bible/presentation/chapter_reader_screen.dart';
import '../../bible/presentation/search_screen.dart';
import '../models/saved_passage.dart';
import 'my_notes_screen.dart';
import 'widgets/edit_passage_verses_sheet.dart';


class SavedPassagesScreen extends ConsumerWidget {
  const SavedPassagesScreen({super.key});

  /// Navega directamente al libro y capítulo exactos del pasaje usando su identidad canónica
  /// (`startIdentity`), con respaldo a búsqueda textual solo si el libro no existe en el índice.
  static void openPassageInBible(BuildContext context, SavedPassage passage) {
    final start = passage.startIdentity;
    final matchingBooks = BibleInitialData.books.where((b) => b.id == start.libroId);
    if (matchingBooks.isNotEmpty) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChapterReaderScreen(
            book: matchingBooks.first,
            chapter: start.capitulo,
          ),
        ),
      );
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SearchScreen(initialQuery: passage.referenciaInicio),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAuthenticated = ref.watch(isAuthenticatedProvider);
    final passagesAsync = ref.watch(savedPassagesProvider);
    final selectedTag = ref.watch(selectedTagFilterProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (!isAuthenticated) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: 'Volver a Inicio',
            onPressed: () {
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              } else {
                ref.read(homeTabIndexProvider.notifier).setTab(0);
              }
            },
          ),
          title: const Text('Mis Pasajes Guardados'),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.lock_person_rounded,
                  size: 64,
                  color: AppTheme.primaryGold.withValues(alpha: 0.7),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Inicia sesión para guardar tus pasajes',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Para guardar pasajes favoritos, añadir notas personales y llevar un historial de lectura, inicia sesión en tu cuenta Verbum.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, color: Colors.grey, height: 1.4),
                ),
                const SizedBox(height: 22),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGold,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: const Text(
                    'Iniciar Sesión / Crear Cuenta',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const AuthScreen()),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );
    }

    final tags = ['Todos', 'Fe', 'Oración', 'Consuelo', 'Esperanza', 'Gratitud', 'Amor', 'Paz', 'Sabiduría'];

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: 'Volver a Inicio',
            onPressed: () {
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              } else {
                ref.read(homeTabIndexProvider.notifier).setTab(0);
              }
            },
          ),
          title: const Text('Relicario'),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.bookmark_added_rounded, size: 18), text: 'Pasajes'),
              Tab(icon: Icon(Icons.sticky_note_2_outlined, size: 18), text: 'Mis notas'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            Column(
              children: [
          // Chips de filtro por etiquetas
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              itemCount: tags.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final tag = tags[index];
                final isSelected = selectedTag == tag;
                return ChoiceChip(
                  label: Text(tag),
                  selected: isSelected,
                  selectedColor: AppTheme.primaryGold.withValues(alpha: 0.2),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    color: isSelected ? AppTheme.primaryGold : null,
                  ),
                  onSelected: (_) {
                    ref.read(selectedTagFilterProvider.notifier).setTag(tag);
                  },
                );
              },
            ),
          ),
          const Divider(height: 1),

          // Lista de pasajes
          Expanded(
            child: passagesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, stack) => Center(child: Text('Error: $err')),
              data: (passages) {
                if (passages.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.bookmark_border_rounded, size: 64, color: Colors.grey.withValues(alpha: 0.4)),
                        const SizedBox(height: 12),
                        Text(
                          selectedTag == 'Todos'
                              ? 'Aún no tienes pasajes guardados'
                              : 'No hay pasajes con etiqueta "$selectedTag"',
                          style: const TextStyle(fontSize: 16, color: Colors.grey),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Toca cualquier versículo mientras lees para guardarlo aquí.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: passages.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (context, index) {
                    final p = passages[index];
                    Color cardBaseColor = AppTheme.primaryGold;
                    try {
                      cardBaseColor = Color(int.parse('0xFF${p.color.replaceAll('#', '')}'));
                    } catch (_) {}

                    return Card(
                      elevation: 1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: cardBaseColor.withValues(alpha: 0.35), width: 1.2),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Encabezado del pasaje con etiqueta y acciones
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: cardBaseColor.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          p.etiqueta,
                                          style: TextStyle(
                                            color: cardBaseColor,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        p.referenciaCompleta,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                      Text(
                                        p.editionCode,
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.share_rounded, size: 18, color: AppTheme.primaryGold),
                                      tooltip: 'Compartir',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        ShareService.shareVerse(
                                          context: context,
                                          reference: p.referenciaCompleta,
                                          text: p.textoSnapshot,
                                          version: p.editionCode,
                                          bookId: p.libroId,
                                          chapter: p.capituloInicio,
                                          verse: p.versiculoInicio,
                                        );
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined, size: 18),
                                      tooltip: 'Editar pasaje',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => _showEditPassageDialog(context, ref, p),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.copy_rounded, size: 18),
                                      tooltip: 'Copiar',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        Clipboard.setData(ClipboardData(
                                          text: ShareService.formatSharedPassage(
                                            reference: p.referenciaCompleta,
                                            text: p.textoSnapshot,
                                            version: p.editionCode,
                                            bookId: p.libroId,
                                            chapter: p.capituloInicio,
                                            verse: p.versiculoInicio,
                                          ),
                                        ));
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(content: Text('Pasaje copiado con enlace de Verbum')),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ],
                            ),

                            if (p.titulo != null && p.titulo!.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                p.titulo!,
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                            ],

                            const SizedBox(height: 8),
                            Text(
                              '"${p.textoSnapshot}"',
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.6,
                                fontStyle: FontStyle.italic,
                                color: theme.textTheme.bodyLarge?.color,
                              ),
                            ),

                            if (p.notas != null && p.notas!.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: isDark ? const Color(0xFF26292E) : const Color(0xFFF0EDE5),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  'Nota: ${p.notas}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.8),
                                  ),
                                ),
                              ),
                            ],

                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TextButton.icon(
                                  onPressed: () => _confirmDeletePassage(context, ref, p),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 16,
                                    color: Colors.redAccent,
                                  ),
                                  label: const Text(
                                    'Eliminar',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.redAccent,
                                    ),
                                  ),
                                ),
                                if (p.isRange)
                                  TextButton.icon(
                                    onPressed: () => _showEditVersesSheet(context, p),
                                    icon: const Icon(
                                      Icons.checklist_rounded,
                                      size: 15,
                                      color: AppTheme.primaryGold,
                                    ),
                                    label: const Text(
                                      'Editar versículos',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                                TextButton.icon(
                                  onPressed: () => openPassageInBible(context, p),
                                  icon: const Icon(Icons.menu_book_rounded, size: 14),
                                  label: const Text(
                                    'Abrir en la Biblia',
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
      ),
      const MyNotesListView(),
    ],
  ),
      ),
    );
  }

  void _showEditPassageDialog(
    BuildContext context,
    WidgetRef ref,
    SavedPassage passage,
  ) {
    final titleController = TextEditingController(text: passage.titulo ?? '');
    final notesController = TextEditingController(text: passage.notas ?? '');
    String selectedTag = passage.etiqueta;
    const tags = ['Fe', 'Oración', 'Consuelo', 'Esperanza', 'Gratitud', 'Amor', 'Paz', 'Sabiduría'];

    showDialog(
      context: context,
      builder: (dCtx) {
        return StatefulBuilder(
          builder: (dCtx, setDState) {
            return AlertDialog(
              title: Text('Editar ${passage.referenciaCompleta}'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: titleController,
                      decoration: const InputDecoration(
                        labelText: 'Título',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: tags.contains(selectedTag) ? selectedTag : tags.first,
                      decoration: const InputDecoration(
                        labelText: 'Etiqueta',
                        border: OutlineInputBorder(),
                      ),
                      items: tags
                          .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setDState(() => selectedTag = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Notas personales',
                        border: OutlineInputBorder(),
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
                  onPressed: () async {
                    final repo = ref.read(profileRepositoryProvider);
                    final updated = passage.copyWith(
                      titulo: titleController.text.trim().isEmpty
                          ? null
                          : titleController.text.trim(),
                      etiqueta: selectedTag,
                      notas: notesController.text.trim().isEmpty
                          ? null
                          : notesController.text.trim(),
                    );
                    await repo.updateSavedPassage(updated);
                    ref.invalidate(savedPassagesProvider);
                    if (dCtx.mounted) Navigator.pop(dCtx);
                  },
                  child: const Text('Guardar cambios'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _confirmDeletePassage(
    BuildContext context,
    WidgetRef ref,
    SavedPassage passage,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Eliminar pasaje guardado'),
        content: Text(
          '¿Deseas eliminar "${passage.referenciaCompleta}" de tu Relicario? '
          'Tus demás pasajes y notas personales permanecerán intactos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    if (passage.id == null &&
        (passage.remoteId == null || passage.remoteId!.isEmpty)) {
      return;
    }

    final repo = ref.read(profileRepositoryProvider);
    await repo.deleteSavedPassage(
      passage.id ?? 0,
      remoteId: passage.remoteId,
    );
    ref.invalidate(savedPassagesProvider);
    ref.invalidate(readingStatsProvider);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pasaje eliminado del Relicario')),
      );
    }
  }

  Future<void> _showEditVersesSheet(
    BuildContext context,
    SavedPassage passage,
  ) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => EditPassageVersesSheet(passage: passage),
    );
  }
}
