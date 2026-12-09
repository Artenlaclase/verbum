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

enum _GuideMenuOption {
  amor,
  dineroTrabajo,
  salud,
  amistadArmonia,
  paz,
  alAzar,
}

/// Sección protagonista unificada y simplificada «Guía bíblica para tu día» (Etapa 2.9 / Bloque 5C).
///
/// - Mantiene la frase bíblica en tipografía serif grande y la composición floral offline (sin cruz).
/// - Reemplaza los chips visibles por un control compacto «Temas» con menú desplegable
///   (Amor, Dinero y trabajo, Salud, Amistad y armonía, Paz y Al azar).
/// - Deja visibles únicamente las 3 acciones principales: Leer, Guardar y Compartir.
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

  void _onMenuSelected(_GuideMenuOption option) {
    switch (option) {
      case _GuideMenuOption.amor:
        _selectTheme(DailyWordTheme.amor);
        break;
      case _GuideMenuOption.dineroTrabajo:
        _selectTheme(DailyWordTheme.dineroTrabajo);
        break;
      case _GuideMenuOption.salud:
        _selectTheme(DailyWordTheme.salud);
        break;
      case _GuideMenuOption.amistadArmonia:
        _selectTheme(DailyWordTheme.amistadArmonia);
        break;
      case _GuideMenuOption.paz:
        _selectTheme(DailyWordTheme.paz);
        break;
      case _GuideMenuOption.alAzar:
        _loadRandom();
        break;
    }
  }

  _GuideMenuOption _optionForTheme(DailyWordTheme theme) {
    switch (theme) {
      case DailyWordTheme.amor:
        return _GuideMenuOption.amor;
      case DailyWordTheme.dineroTrabajo:
        return _GuideMenuOption.dineroTrabajo;
      case DailyWordTheme.salud:
        return _GuideMenuOption.salud;
      case DailyWordTheme.amistadArmonia:
        return _GuideMenuOption.amistadArmonia;
      case DailyWordTheme.paz:
        return _GuideMenuOption.paz;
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
                    // Encabezado limpio con control compacto «Temas»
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
                        PopupMenuButton<_GuideMenuOption>(
                          tooltip: 'Elegir tema o pasaje al azar',
                          enabled: !_isLoading,
                          onSelected: _onMenuSelected,
                          color: surfaceColor,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: goldColor.withValues(alpha: 0.3),
                            ),
                          ),
                          itemBuilder: (context) => [
                            ...DailyWordTheme.values.map((t) {
                              final selected =
                                  _selectedTheme == t && !_isRandomMode;
                              return PopupMenuItem<_GuideMenuOption>(
                                value: _optionForTheme(t),
                                child: Row(
                                  children: [
                                    Icon(
                                      t.icon,
                                      size: 17,
                                      color: selected ? goldColor : sageColor,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        t.label,
                                        style: AppTheme.uiStyle(
                                          fontSize: 13.5,
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: selected
                                              ? goldColor
                                              : primaryTextColor,
                                        ),
                                      ),
                                    ),
                                    if (selected)
                                      Icon(
                                        Icons.check_rounded,
                                        size: 16,
                                        color: goldColor,
                                      ),
                                  ],
                                ),
                              );
                            }),
                            const PopupMenuDivider(height: 8),
                            PopupMenuItem<_GuideMenuOption>(
                              value: _GuideMenuOption.alAzar,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.shuffle_rounded,
                                    size: 17,
                                    color:
                                        _isRandomMode ? goldColor : sageColor,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Al azar',
                                      style: AppTheme.uiStyle(
                                        fontSize: 13.5,
                                        fontWeight: _isRandomMode
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                        color: _isRandomMode
                                            ? goldColor
                                            : primaryTextColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: surfaceColor.withValues(
                                alpha: isDark ? 0.78 : 0.9,
                              ),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: goldColor.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.tune_rounded,
                                  size: 14,
                                  color: goldColor,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Temas',
                                  style: AppTheme.uiStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: goldColor,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: goldColor,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    if (_passage != null) ...[
                      const SizedBox(height: 10),
                      GestureDetector(
                        onTap: _passage!.isDailyDefault
                            ? null
                            : _loadDailyDefault,
                        child: Text(
                          _passage!.isDailyDefault
                              ? 'Pasaje de hoy · ${_passage!.theme.label}'
                              : _isRandomMode
                                  ? 'Al azar · ${_passage!.theme.label} · Toca para volver a hoy'
                                  : '${_passage!.theme.label} · Toca para volver a hoy',
                          style: AppTheme.uiStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: sageColor,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),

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
                    const SizedBox(height: 16),

                    // Solo 3 acciones principales visibles: Leer, Guardar y Compartir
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
