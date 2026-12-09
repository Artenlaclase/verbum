import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/theme/app_theme.dart';
import '../data/daily_word_service.dart';
import '../models/daily_word.dart';
import 'floral_botanical_artwork.dart';

final dailyWordServiceProvider = Provider<DailyWordService>((ref) {
  final bibleRepo = ref.watch(bibleRepositoryProvider);
  return DailyWordService(bibleRepository: bibleRepo);
});

/// Sección protagonista unificada «Guía bíblica para tu día» (Etapa 2.9 / Bloque 5B).
///
/// - Unifica «Palabra para hoy» y «Guía bíblica para tu día» sin duplicidades.
/// - Gratuita, 100% offline y ecuménica, alimentada por 120 pasajes del corpus RVR09.
/// - Conserva un pasaje diario estable y permite cambiarlo mediante los 5 temas
///   exactos (Amor, Dinero y trabajo, Salud, Amistad y armonía, Paz) o «Al azar».
/// - Composición floral protagonista (sin cruz) con alta legibilidad en modo claro y oscuro.
/// - Integra acciones de Leer, Guardar y Compartir.
class DailyWordCard extends ConsumerStatefulWidget {
  final ValueChanged<DailyWordPassage> onReadInContext;
  final Future<void> Function(DailyWordPassage passage) onSaveToRelicario;
  final ValueChanged<DailyWordPassage>? onShare;
  final DateTime? initialDate;

  const DailyWordCard({
    super.key,
    required this.onReadInContext,
    required this.onSaveToRelicario,
    this.onShare,
    this.initialDate,
  });

  @override
  ConsumerState<DailyWordCard> createState() => _DailyWordCardState();
}

class _DailyWordCardState extends ConsumerState<DailyWordCard> {
  DailyWordPassage? _passage;
  DailyWordTheme? _selectedTheme;
  bool _isRandomMode = false;
  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDailyDefault();
  }

  Future<void> _loadDailyDefault() async {
    setState(() {
      _isLoading = true;
      _selectedTheme = null;
      _isRandomMode = false;
      _error = null;
    });
    try {
      final service = ref.read(dailyWordServiceProvider);
      final resolved = await service.getDailyPassage(date: widget.initialDate);
      if (!mounted) return;
      setState(() {
        _passage = resolved;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar el pasaje del día.';
        _isLoading = false;
      });
    }
  }

  Future<void> _selectTheme(DailyWordTheme theme) async {
    if (_selectedTheme == theme && !_isRandomMode) {
      await _loadDailyDefault();
      return;
    }
    setState(() {
      _isLoading = true;
      _selectedTheme = theme;
      _isRandomMode = false;
      _error = null;
    });
    try {
      final service = ref.read(dailyWordServiceProvider);
      final resolved = await service.getPassageForTheme(
        theme,
        date: widget.initialDate,
      );
      if (!mounted) return;
      setState(() {
        _passage = resolved;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar el pasaje temático.';
        _isLoading = false;
      });
    }
  }

  Future<void> _loadRandom() async {
    setState(() {
      _isLoading = true;
      _isRandomMode = true;
      _error = null;
    });
    try {
      final service = ref.read(dailyWordServiceProvider);
      final resolved = await service.getRandomPassage(
        theme: _selectedTheme,
        excludeId: _passage?.entry.id,
        date: widget.initialDate,
      );
      if (!mounted) return;
      setState(() {
        _passage = resolved;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar un pasaje al azar.';
        _isLoading = false;
      });
    }
  }

  Future<void> _handleSave() async {
    final passage = _passage;
    if (passage == null || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      await widget.onSaveToRelicario(passage);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final secondarySurface =
        isDark ? AppTheme.darkBg : const Color(0xFFFDF8EC);
    final primaryTextColor = isDark ? AppTheme.ivoryText : AppTheme.lightInk;
    final secondaryTextColor =
        isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;
    final goldColor = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final sageColor = isDark ? AppTheme.sageAccent : AppTheme.lightSage;

    return Semantics(
      container: true,
      label: 'Guía bíblica para tu día',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [surfaceColor, secondarySurface],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: goldColor.withValues(alpha: isDark ? 0.38 : 0.42),
              width: 1.25,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.07),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Stack(
            children: [
              // Composición floral protagonista (100% offline, sin cruz)
              Positioned.fill(
                child: FloralBotanicalBackground(
                  isDark: isDark,
                  intensity: 1.15,
                ),
              ),
              // Velo sutil central para garantizar contraste de la cita bíblica
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.center,
                      radius: 0.92,
                      colors: [
                        surfaceColor.withValues(alpha: isDark ? 0.62 : 0.68),
                        surfaceColor.withValues(alpha: isDark ? 0.14 : 0.18),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Encabezado editorial unificado
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.local_florist_rounded,
                              color: goldColor,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'GUÍA BÍBLICA PARA TU DÍA',
                                style: AppTheme.uiStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.4,
                                  color: goldColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (_passage != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: sageColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: sageColor.withValues(alpha: 0.42),
                                  ),
                                ),
                                child: Text(
                                  _passage!.isDailyDefault
                                      ? 'Pasaje de hoy · ${_passage!.theme.label}'
                                      : _isRandomMode
                                          ? 'Al azar · ${_passage!.theme.label}'
                                          : _passage!.theme.label,
                                  style: AppTheme.uiStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: sageColor,
                                  ),
                                ),
                              ),
                            if (_passage != null && !_passage!.isDailyDefault)
                              Semantics(
                                button: true,
                                label: 'Volver al pasaje de hoy',
                                child: InkWell(
                                  onTap: _loadDailyDefault,
                                  borderRadius: BorderRadius.circular(20),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      'Hoy',
                                      style: AppTheme.uiStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: goldColor,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),

                    // Frase bíblica protagonista: tipografía serif grande y elegante
                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 34),
                        child: Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.primaryGold,
                            ),
                          ),
                        ),
                      )
                    else if (_error != null || _passage == null)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _error ?? 'No hay pasaje disponible.',
                            style: AppTheme.uiStyle(color: secondaryTextColor),
                          ),
                          const SizedBox(height: 10),
                          TextButton.icon(
                            onPressed: _loadDailyDefault,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Reintentar'),
                          ),
                        ],
                      )
                    else ...[
                      Container(
                        padding: const EdgeInsets.only(left: 16),
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: goldColor.withValues(alpha: 0.8),
                              width: 2.8,
                            ),
                          ),
                        ),
                        child: Text(
                          '«${_passage!.text}»',
                          style: AppTheme.scriptureStyle(
                            fontSize: 21,
                            height: 1.64,
                            color: primaryTextColor,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text(
                            '— ${_passage!.reference} (RVR09)',
                            style: AppTheme.uiStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: goldColor,
                            ),
                          ),
                          Text(
                            _passage!.entry.reflectionPrompt,
                            style: AppTheme.uiStyle(
                              fontSize: 12.5,
                              color: secondaryTextColor,
                            ),
                          ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 20),
                    Divider(
                      height: 1,
                      color: goldColor.withValues(alpha: isDark ? 0.18 : 0.22),
                    ),
                    const SizedBox(height: 14),

                    // Exactamente 5 temas + opción «Al azar»
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ...DailyWordTheme.values.map((t) {
                          final isSelected = _selectedTheme == t;
                          return ChoiceChip(
                            avatar: Icon(
                              t.icon,
                              size: 15,
                              color: isSelected ? goldColor : sageColor,
                            ),
                            label: Text(t.label),
                            selected: isSelected,
                            onSelected: (_) => _selectTheme(t),
                            showCheckmark: false,
                            backgroundColor: surfaceColor.withValues(
                              alpha: isDark ? 0.78 : 0.88,
                            ),
                            selectedColor: goldColor.withValues(alpha: 0.18),
                            side: BorderSide(
                              color: isSelected
                                  ? goldColor.withValues(alpha: 0.75)
                                  : primaryTextColor.withValues(alpha: 0.14),
                            ),
                            labelStyle: AppTheme.uiStyle(
                              fontSize: 12.5,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isSelected ? goldColor : primaryTextColor,
                            ),
                          );
                        }),
                        ActionChip(
                          avatar: Icon(
                            Icons.shuffle_rounded,
                            size: 15,
                            color: _isRandomMode ? goldColor : sageColor,
                          ),
                          label: const Text('Al azar'),
                          onPressed: _isLoading ? null : _loadRandom,
                          backgroundColor: _isRandomMode
                              ? goldColor.withValues(alpha: 0.18)
                              : surfaceColor.withValues(
                                  alpha: isDark ? 0.78 : 0.88,
                                ),
                          side: BorderSide(
                            color: _isRandomMode
                                ? goldColor.withValues(alpha: 0.75)
                                : sageColor.withValues(alpha: 0.45),
                          ),
                          labelStyle: AppTheme.uiStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _isRandomMode ? goldColor : sageColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Acciones: Leer, Guardar y Compartir (responsive Wrap)
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          onPressed: _passage == null
                              ? null
                              : () => widget.onReadInContext(_passage!),
                          icon: const Icon(Icons.menu_book_rounded, size: 18),
                          label: const Text('Leer'),
                        ),
                        OutlinedButton.icon(
                          onPressed:
                              (_passage == null || _isSaving) ? null : _handleSave,
                          icon: _isSaving
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.bookmark_add_outlined, size: 18),
                          label: const Text('Guardar'),
                        ),
                        if (widget.onShare != null)
                          OutlinedButton.icon(
                            onPressed: _passage == null
                                ? null
                                : () => widget.onShare!(_passage!),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: sageColor,
                              side: BorderSide(
                                color: sageColor.withValues(alpha: 0.55),
                              ),
                            ),
                            icon: const Icon(Icons.share_rounded, size: 18),
                            label: const Text('Compartir'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
