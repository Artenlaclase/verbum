import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/share_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/bible_verse.dart';
import 'chapter_reader_screen.dart';

class SearchScreen extends ConsumerStatefulWidget {
  final String? initialQuery;

  const SearchScreen({super.key, this.initialQuery});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  List<BibleVerse> _results = [];
  bool _isSearching = false;
  String _lastQuery = '';

  final List<String> _quickSearches = [
    'Jn 3:16',
    'Salmo 23',
    'Mateo 5:3',
    'Romanos 8:28',
    '1 Corintios 13',
    'Paz',
    'Amor',
    'Luz',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _controller.text = widget.initialQuery!;
      _performSearch(widget.initialQuery!);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _performSearch(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) {
      setState(() {
        _results = [];
        _isSearching = false;
        _lastQuery = '';
      });
      return;
    }

    setState(() {
      _isSearching = true;
      _lastQuery = clean;
    });

    // Registrar en el historial persistente (aislado por UID o sesión anónima)
    await ref.read(searchHistoryProvider.notifier).recordSearch(clean);

    final repo = ref.read(bibleRepositoryProvider);
    final list = await repo.searchVerses(clean);

    if (mounted) {
      setState(() {
        _results = list;
        _isSearching = false;
      });
    }
  }

  void _repeatSearch(String term) {
    _controller.text = term;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: term.length),
    );
    _performSearch(term);
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Limpiar historial de búsquedas'),
        content: const Text(
          '¿Deseas eliminar todas tus búsquedas recientes? Esta acción no afecta tus notas ni pasajes guardados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Limpiar'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(searchHistoryProvider.notifier).clearAll();
    }
  }

  Widget _buildEmptyOrRecentSection(bool isDark) {
    final historyAsync = ref.watch(searchHistoryProvider);
    final recent = historyAsync.asData?.value ?? const <String>[];

    if (recent.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_rounded, size: 64, color: Colors.grey.withValues(alpha: 0.4)),
            const SizedBox(height: 12),
            const Text(
              'Escribe una palabra o cita bíblica',
              style: TextStyle(color: Colors.grey, fontSize: 15),
            ),
            const SizedBox(height: 4),
            const Text(
              'Ejemplos: "Jn 3:16", "Salmo 23", "amor", "oración"',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.history_rounded, size: 18, color: AppTheme.primaryGold),
                  const SizedBox(width: 8),
                  Text(
                    'Búsquedas recientes',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ],
              ),
              TextButton.icon(
                onPressed: _confirmClearHistory,
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('Limpiar'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            itemCount: recent.length,
            separatorBuilder: (_, _) => const Divider(height: 1, indent: 48),
            itemBuilder: (context, index) {
              final term = recent[index];
              return ListTile(
                dense: true,
                leading: const Icon(Icons.history_rounded, size: 20, color: Colors.grey),
                title: Text(
                  term,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
                onTap: () => _repeatSearch(term),
                trailing: IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18, color: Colors.grey),
                  tooltip: 'Eliminar búsqueda',
                  onPressed: () {
                    ref.read(searchHistoryProvider.notifier).removeSearch(term);
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Búsqueda Bíblica'),
      ),
      body: Column(
        children: [
          // Campo de búsqueda principal
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              autofocus: widget.initialQuery == null,
              onChanged: (_) => setState(() {}),
              onSubmitted: _performSearch,
              decoration: InputDecoration(
                hintText: 'Cita (ej. Jn 3:16) o palabra (ej. paz)...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _controller.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _controller.clear();
                          _performSearch('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: isDark ? const Color(0xFF1E2024) : Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              ),
            ),
          ),

          // Sugerencias de búsqueda rápida
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _quickSearches.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final term = _quickSearches[index];
                return ActionChip(
                  label: Text(term, style: const TextStyle(fontSize: 12)),
                  backgroundColor: isDark ? const Color(0xFF26292E) : Colors.white,
                  onPressed: () {
                    _controller.text = term;
                    _performSearch(term);
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),

          // Resultados
          Expanded(
            child: _isSearching
                ? const Center(child: CircularProgressIndicator())
                : _lastQuery.isEmpty
                    ? _buildEmptyOrRecentSection(isDark)
                    : _results.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.sentiment_dissatisfied_rounded, size: 48, color: Colors.grey),
                                const SizedBox(height: 10),
                                Text(
                                  'No se encontraron versículos para "$_lastQuery"',
                                  style: const TextStyle(color: Colors.grey),
                                ),
                              ],
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                                color: isDark ? const Color(0xFF1E2024) : const Color(0xFFF7F5F0),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(Icons.auto_stories, size: 16, color: AppTheme.primaryGold),
                                        const SizedBox(width: 8),
                                        Text(
                                          '${_results.length} versículo${_results.length == 1 ? "" : "s"} encontrado${_results.length == 1 ? "" : "s"}',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: isDark ? Colors.white70 : Colors.black87,
                                          ),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      'Reina-Valera 1909',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontStyle: FontStyle.italic,
                                        color: isDark ? Colors.white38 : Colors.black45,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: ListView.separated(
                                  padding: const EdgeInsets.all(16),
                                  itemCount: _results.length,
                                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                                  itemBuilder: (context, index) {
                              final v = _results[index];
                              return Card(
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(
                                    color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
                                  ),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () async {
                                    final bibleRepo = ref.read(bibleRepositoryProvider);
                                    final book = await bibleRepo.getBookById(v.libroId);
                                    if (book != null && context.mounted) {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => ChapterReaderScreen(
                                            book: book,
                                            chapter: v.capitulo,
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(16.0),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              v.referencia,
                                              style: const TextStyle(
                                                color: AppTheme.primaryGold,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 15,
                                              ),
                                            ),
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                IconButton(
                                                  icon: const Icon(Icons.share_rounded, size: 18, color: AppTheme.primaryGold),
                                                  tooltip: 'Compartir versículo',
                                                  onPressed: () {
                                                    ShareService.shareVerse(
                                                      context: context,
                                                      reference: v.referencia,
                                                      text: v.texto,
                                                      bookId: v.libroId,
                                                      chapter: v.capitulo,
                                                      verse: v.numero,
                                                    );
                                                  },
                                                ),
                                                const Icon(Icons.arrow_forward_rounded, size: 16, color: Colors.grey),
                                              ],
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          v.texto,
                                          style: const TextStyle(fontSize: 14, height: 1.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
          ),
        ],
      ),
    );
  }
}
