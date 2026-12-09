import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/theme/app_theme.dart';
import '../data/relicario_organizer_service.dart';
import '../models/saved_passage.dart';

/// Pantalla «Organizar mi Relicario» (Etapa 5.1) — disponible desde el primer día.
///
/// Permite:
/// - Elegir estrategia de conservación (Más recientes [por defecto], Más antiguos, Selección manual).
/// - Consultar, editar, recuperar (dentro de cuota vigente), exportar en JSON completo
///   o eliminar voluntariamente con confirmación.
/// - Archivar excedentes sin eliminación automática al vencer.
class OrganizeRelicarioScreen extends ConsumerStatefulWidget {
  final Future<void> Function(SavedPassage passage)? onDeletePassage;

  const OrganizeRelicarioScreen({super.key, this.onDeletePassage});

  @override
  ConsumerState<OrganizeRelicarioScreen> createState() =>
      _OrganizeRelicarioScreenState();
}

class _OrganizeRelicarioScreenState
    extends ConsumerState<OrganizeRelicarioScreen> {
  RelicarioRetentionStrategy _strategy = RelicarioRetentionStrategy.mostRecent;
  final Set<String> _manualKeepIds = {};
  final Set<String> _archivedIds = {};
  bool _loadedPrefs = false;

  String _passageKey(SavedPassage p) =>
      (p.remoteId != null && p.remoteId!.isNotEmpty)
          ? p.remoteId!
          : '${p.id ?? p.referenciaCompleta}';

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    String? uid;
    try {
      uid = AuthService.instance.uid;
    } catch (_) {}
    final saved = await RelicarioOrganizerService.loadArchivePreferences(uid: uid);
    if (!mounted) return;
    setState(() {
      _strategy = saved.strategy;
      _archivedIds
        ..clear()
        ..addAll(saved.archivedIds);
      _loadedPrefs = true;
    });
  }

  Future<void> _persistPrefs() async {
    String? uid;
    try {
      uid = AuthService.instance.uid;
    } catch (_) {}
    await RelicarioOrganizerService.saveArchivePreferences(
      uid: uid,
      strategy: _strategy,
      archivedIds: _archivedIds,
    );
  }

  Future<void> _exportAllJson(List<SavedPassage> passages) async {
    final jsonStr = const JsonEncoder.withIndent('  ').convert({
      'app': 'Verbum 2.0',
      'exportedAt': DateTime.now().toIso8601String(),
      'passagesCount': passages.length,
      'passages': passages.map((p) => p.toMap()).toList(),
    });
    await Clipboard.setData(ClipboardData(text: jsonStr));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Respaldo JSON completo del Relicario copiado al portapapeles'),
      ),
    );
  }

  Future<void> _confirmDeletePassage(SavedPassage passage) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar pasaje voluntariamente'),
        content: Text(
          '¿Deseas eliminar «${passage.referenciaCompleta}» de tu Relicario? '
          'Esta acción es voluntaria y no se realiza automáticamente.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (widget.onDeletePassage != null) {
      await widget.onDeletePassage!(passage);
    } else if (passage.id != null) {
      await ref.read(profileRepositoryProvider).deleteSavedPassage(
            passage.id!,
            remoteId: passage.remoteId,
          );
    }
    ref.invalidate(savedPassagesProvider);
    ref.invalidate(readingStatsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final isCustodio = ref.watch(isCustodioProvider);
    final passagesAsync = ref.watch(savedPassagesProvider);
    final passageQuota = VerbumPlanLimits.passagesLimitFor(isCustodio);
    final annotationQuota = VerbumPlanLimits.annotationsLimitFor(isCustodio);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final primaryText = isDark ? AppTheme.ivoryText : AppTheme.lightInk;
    final secondaryText = isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final sage = isDark ? AppTheme.sageAccent : AppTheme.lightSage;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Organizar mi Relicario'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: passagesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(
                child: Text('No se pudo cargar tu Relicario en este momento.'),
              ),
              data: (passages) {
                final partition = RelicarioOrganizerService.partitionByQuota<SavedPassage>(
                  items: passages,
                  idOf: _passageKey,
                  dateOf: (p) => p.updatedAt ?? p.fechaGuardado,
                  activeQuota: passageQuota,
                  strategy: _strategy,
                  manualKeepIds: _manualKeepIds,
                );

                return ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                  children: [
                    // Resumen de cuota vigente
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: gold.withValues(alpha: 0.35)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isCustodio
                                ? 'Cuota vigente (Custodio): $passageQuota pasajes · $annotationQuota anotaciones'
                                : 'Cuota vigente (Camino Abierto): $passageQuota pasajes · $annotationQuota anotaciones',
                            style: AppTheme.uiStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: gold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Si tu colaboración vence, los registros excedentes se archivan '
                            'sin eliminarse jamás. Puedes consultarlos, editarlos, exportarlos '
                            'o recuperarlos dentro de tu cuota vigente.',
                            style: AppTheme.uiStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: secondaryText,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => _exportAllJson(passages),
                                icon: const Icon(Icons.download_outlined, size: 18),
                                label: const Text('Exportar respaldo completo (JSON)'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Selector de estrategia de conservación
                    Text(
                      'Criterio de conservación activa',
                      style: AppTheme.uiStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: primaryText,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: RelicarioRetentionStrategy.values.map((s) {
                        final selected = _strategy == s;
                        return ChoiceChip(
                          label: Text(s.label),
                          selected: selected,
                          showCheckmark: false,
                          onSelected: (_) {
                            setState(() {
                              _strategy = s;
                              _archivedIds
                                ..clear()
                                ..addAll(partition.archived.map(_passageKey));
                            });
                            if (_loadedPrefs) _persistPrefs();
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 18),

                    // Activos
                    Text(
                      'Pasajes activos (${partition.active.length}/$passageQuota)',
                      style: AppTheme.uiStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: sage,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (partition.active.isEmpty)
                      Text(
                        'Aún no tienes pasajes guardados.',
                        style: AppTheme.uiStyle(color: secondaryText),
                      )
                    else
                      ...partition.active.map(
                        (p) => _PassageOrganizerTile(
                          passage: p,
                          isArchived: false,
                          isManualMode: _strategy == RelicarioRetentionStrategy.manual,
                          isManuallyKept: _manualKeepIds.contains(_passageKey(p)),
                          canRecover: false,
                          surface: surface,
                          primaryText: primaryText,
                          secondaryText: secondaryText,
                          gold: gold,
                          onToggleManual: () {
                            final key = _passageKey(p);
                            setState(() {
                              if (_manualKeepIds.contains(key)) {
                                _manualKeepIds.remove(key);
                              } else if (_manualKeepIds.length < passageQuota) {
                                _manualKeepIds.add(key);
                              }
                            });
                            _persistPrefs();
                          },
                          onRecover: null,
                          onDelete: () => _confirmDeletePassage(p),
                        ),
                      ),

                    // Archivados (conservados sin eliminar)
                    if (partition.archived.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      Text(
                        'Pasajes archivados (${partition.archived.length} · conservados sin eliminar)',
                        style: AppTheme.uiStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: gold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ...partition.archived.map((p) {
                        final canRecover = RelicarioOrganizerService.canRecoverArchived(
                          currentActiveCount: partition.active.length,
                          activeQuota: passageQuota,
                        );
                        return _PassageOrganizerTile(
                          passage: p,
                          isArchived: true,
                          isManualMode: _strategy == RelicarioRetentionStrategy.manual,
                          isManuallyKept: _manualKeepIds.contains(_passageKey(p)),
                          canRecover: canRecover,
                          surface: surface,
                          primaryText: primaryText,
                          secondaryText: secondaryText,
                          gold: gold,
                          onToggleManual: () {
                            final key = _passageKey(p);
                            setState(() {
                              if (_manualKeepIds.length < passageQuota) {
                                _manualKeepIds.add(key);
                              }
                            });
                            _persistPrefs();
                          },
                          onRecover: canRecover
                              ? () {
                                  final key = _passageKey(p);
                                  setState(() {
                                    _strategy = RelicarioRetentionStrategy.manual;
                                    _manualKeepIds.add(key);
                                    _archivedIds.remove(key);
                                  });
                                  _persistPrefs();
                                }
                              : null,
                          onDelete: () => _confirmDeletePassage(p),
                        );
                      }),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _PassageOrganizerTile extends StatelessWidget {
  final SavedPassage passage;
  final bool isArchived;
  final bool isManualMode;
  final bool isManuallyKept;
  final bool canRecover;
  final Color surface;
  final Color primaryText;
  final Color secondaryText;
  final Color gold;
  final VoidCallback onToggleManual;
  final VoidCallback? onRecover;
  final VoidCallback onDelete;

  const _PassageOrganizerTile({
    required this.passage,
    required this.isArchived,
    required this.isManualMode,
    required this.isManuallyKept,
    required this.canRecover,
    required this.surface,
    required this.primaryText,
    required this.secondaryText,
    required this.gold,
    required this.onToggleManual,
    required this.onRecover,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isArchived
              ? gold.withValues(alpha: 0.35)
              : primaryText.withValues(alpha: 0.1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                passage.referenciaCompleta,
                style: AppTheme.uiStyle(
                  fontWeight: FontWeight.w700,
                  color: gold,
                ),
              ),
              if (isArchived)
                Text(
                  'ARCHIVADO',
                  style: AppTheme.uiStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: secondaryText,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            passage.textoSnapshot,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.scriptureStyle(
              fontSize: 14,
              height: 1.45,
              color: primaryText,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (isManualMode)
                TextButton.icon(
                  onPressed: onToggleManual,
                  icon: Icon(
                    isManuallyKept
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 16,
                  ),
                  label: Text(isManuallyKept ? 'Conservado' : 'Conservar'),
                ),
              if (isArchived && onRecover != null)
                TextButton.icon(
                  onPressed: onRecover,
                  icon: const Icon(Icons.unarchive_outlined, size: 16),
                  label: const Text('Recuperar'),
                ),
              TextButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: const Text('Eliminar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
