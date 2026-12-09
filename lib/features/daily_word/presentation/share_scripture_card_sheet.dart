import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../../../core/config/app_config.dart';
import '../../../core/services/share_service.dart';
import '../../../core/services/web_share_helper.dart';
import '../../../core/theme/app_theme.dart';
import '../models/daily_word.dart';
import 'floral_botanical_artwork.dart';

/// Hoja modal con tarjeta bíblica editorial floral para compartir (100% offline).
/// Permite alternar vista previa en modo Claro (marfil/dorado) u Oscuro (carbón/dorado),
/// exportar/compartir tarjeta PNG con dirección web y enlace activo, copiar el pasaje
/// formateado o abrir las opciones de [ShareService].
Future<void> showShareScriptureCardSheet({
  required BuildContext context,
  required DailyWordPassage passage,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _ShareScriptureCardSheet(passage: passage),
  );
}

class _ShareScriptureCardSheet extends StatefulWidget {
  final DailyWordPassage passage;

  const _ShareScriptureCardSheet({required this.passage});

  @override
  State<_ShareScriptureCardSheet> createState() =>
      _ShareScriptureCardSheetState();
}

class _ShareScriptureCardSheetState extends State<_ShareScriptureCardSheet> {
  final GlobalKey _cardBoundaryKey = GlobalKey();
  bool _previewDark = true;
  bool _initialized = false;
  bool _isExportingPng = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _previewDark = Theme.of(context).brightness == Brightness.dark;
      _initialized = true;
    }
  }

  String get _shareUrl => AppConfig.buildPassageDeepLink(
        bookId: widget.passage.entry.libroId,
        chapter: widget.passage.entry.capitulo,
        verse: widget.passage.entry.versiculoInicio,
        edition: 'RVR09',
      );

  String get _formattedText => ShareService.formatSharedPassage(
        reference: widget.passage.reference,
        text: widget.passage.text,
        version: 'RVR09',
        bookId: widget.passage.entry.libroId,
        chapter: widget.passage.entry.capitulo,
        verse: widget.passage.entry.versiculoInicio,
      );

  Future<void> _handleSharePng() async {
    if (_isExportingPng) return;
    setState(() => _isExportingPng = true);
    try {
      final boundary = _cardBoundaryKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('No se pudo renderizar la tarjeta PNG.');
      }

      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('No se pudieron generar los bytes PNG.');
      }
      final pngBytes = byteData.buffer.asUint8List();
      final styleSuffix = _previewDark ? 'oscuro' : 'marfil';
      final fileName =
          'verbum_${widget.passage.entry.libroId}_${widget.passage.entry.capitulo}_$styleSuffix.png';

      final result = await shareOrDownloadScripturePng(
        pngBytes: pngBytes,
        fileName: fileName,
        title: 'Verbum — ${widget.passage.reference}',
        text: _formattedText,
        url: _shareUrl,
      );

      if (result != ShareCardDeliveryResult.sharedImageAndLink) {
        await Clipboard.setData(ClipboardData(text: _formattedText));
      }

      if (!mounted) return;
      final message = switch (result) {
        ShareCardDeliveryResult.sharedImageAndLink =>
          'Tarjeta PNG compartida con enlace de Verbum',
        ShareCardDeliveryResult.downloadedPngAndCopiedLink =>
          'Tarjeta PNG descargada y enlace de Verbum copiado',
        ShareCardDeliveryResult.copiedLinkFallback =>
          'Texto y enlace público de Verbum copiados al portapapeles',
      };
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (_) {
      if (!mounted) return;
      await Clipboard.setData(ClipboardData(text: _formattedText));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo generar la imagen; se copió el pasaje con enlace.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExportingPng = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cardBg = _previewDark ? AppTheme.darkBg : AppTheme.lightBg;
    final cardSurface = _previewDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final textColor = _previewDark ? AppTheme.ivoryText : AppTheme.lightInk;
    final gold = _previewDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final muted = _previewDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Tarjeta bíblica para compartir',
                    style: AppTheme.uiStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Cerrar',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Selector de estilo de tarjeta (Claro / Oscuro)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Estilo oscuro'),
                  selected: _previewDark,
                  onSelected: (_) => setState(() => _previewDark = true),
                ),
                ChoiceChip(
                  label: const Text('Estilo marfil'),
                  selected: !_previewDark,
                  onSelected: (_) => setState(() => _previewDark = false),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Vista previa exportable a PNG (incluye dirección web en ambos estilos)
            RepaintBoundary(
              key: _cardBoundaryKey,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [cardSurface, cardBg],
                    ),
                    border: Border.all(
                      color: gold.withValues(alpha: 0.45),
                      width: 1.3,
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: FloralBotanicalBackground(
                          isDark: _previewDark,
                          intensity: 1.15,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'VERBUM · ${widget.passage.theme.label.toUpperCase()}',
                              style: AppTheme.uiStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.6,
                                color: gold,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '«${widget.passage.text}»',
                              style: AppTheme.scriptureStyle(
                                fontSize: 19,
                                height: 1.65,
                                color: textColor,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '— ${widget.passage.reference} (RVR09)',
                              style: AppTheme.uiStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: gold,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Divider(
                              height: 1,
                              color: gold.withValues(alpha: 0.25),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              runSpacing: 4,
                              children: [
                                Text(
                                  AppConfig.shareBrandLine,
                                  style: AppTheme.uiStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: muted,
                                  ),
                                ),
                                Text(
                                  AppConfig.publicDisplayHost,
                                  style: AppTheme.uiStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: gold,
                                  ),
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
            ),
            const SizedBox(height: 18),

            // Acciones de compartir
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  onPressed: _isExportingPng ? null : _handleSharePng,
                  icon: _isExportingPng
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.image_outlined, size: 18),
                  label: const Text('Compartir PNG'),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _formattedText));
                    if (!context.mounted) return;
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Pasaje copiado con enlace de Verbum'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copiar texto'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    ShareService.shareVerse(
                      context: context,
                      reference: widget.passage.reference,
                      text: widget.passage.text,
                      bookId: widget.passage.entry.libroId,
                      chapter: widget.passage.entry.capitulo,
                      verse: widget.passage.entry.versiculoInicio,
                    );
                  },
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: const Text('Más opciones'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
