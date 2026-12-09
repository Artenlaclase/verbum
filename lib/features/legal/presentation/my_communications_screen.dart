import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/theme/app_theme.dart';
import '../data/consent_service.dart';
import '../models/legal_documents.dart';
import 'legal_document_screen.dart';

/// Pantalla «Mis comunicaciones y privacidad» en Perfil (Etapa 6.2).
///
/// - Activa o desactiva el Boletín de la comunidad (voluntario, separado de avisos esenciales).
/// - Permite consultar los 5 documentos legales públicos.
/// - Permite exportar datos personales en JSON y solicitar eliminación de cuenta.
/// - Permite a cuentas existentes aceptar las condiciones vigentes sin suscribirse al boletín.
class MyCommunicationsScreen extends ConsumerStatefulWidget {
  final Future<void> Function(bool subscribed)? onNewsletterToggled;
  final Future<void> Function()? onAccountDeletionRequested;

  const MyCommunicationsScreen({
    super.key,
    this.onNewsletterToggled,
    this.onAccountDeletionRequested,
  });

  @override
  ConsumerState<MyCommunicationsScreen> createState() =>
      _MyCommunicationsScreenState();
}

class _MyCommunicationsScreenState
    extends ConsumerState<MyCommunicationsScreen> {
  UserConsentState _consent = const UserConsentState();
  bool _loading = true;
  bool _pendingTermsAccept = false;
  bool _pendingPrivacyRead = false;

  String? _currentUid() {
    try {
      return AuthService.instance.uid;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loaded = await ConsentPreferencesStore.load(uid: _currentUid());
    if (!mounted) return;
    setState(() {
      _consent = loaded;
      _loading = false;
    });
  }

  Future<void> _toggleNewsletter(bool value) async {
    final updated = _consent.copyWith(
      newsletterOptIn: value,
      updatedAt: DateTime.now(),
    );
    setState(() => _consent = updated);
    await ConsentPreferencesStore.save(uid: _currentUid(), state: updated);
    await widget.onNewsletterToggled?.call(value);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          value
              ? 'Boletín de la comunidad activado. Puedes desactivarlo cuando desees.'
              : 'Boletín de la comunidad desactivado con efecto inmediato.',
        ),
      ),
    );
  }

  Future<void> _acceptExistingAccountLegal() async {
    if (!_pendingTermsAccept || !_pendingPrivacyRead) return;
    final updated = _consent.copyWith(
      acceptedTerms: true,
      readPrivacy: true,
      documentsVersion: LegalDocumentVersions.currentVersion,
      updatedAt: DateTime.now(),
      // Nunca suscribir automáticamente al boletín al actualizar condiciones
      newsletterOptIn: _consent.newsletterOptIn,
    );
    setState(() => _consent = updated);
    await ConsentPreferencesStore.save(uid: _currentUid(), state: updated);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Condiciones vigentes registradas. Tu preferencia del boletín no fue modificada.',
        ),
      ),
    );
  }

  Future<void> _exportMyData() async {
    final passages = ref.read(savedPassagesProvider).asData?.value ?? const [];
    final payload = const JsonEncoder.withIndent('  ').convert({
      'app': 'Verbum 2.0',
      'exportedAt': DateTime.now().toIso8601String(),
      'consent': _consent.toMap(),
      'passagesCount': passages.length,
      'passages': passages.map((p) => p.toMap()).toList(),
    });
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tus datos personales y consentimientos fueron copiados en JSON'),
      ),
    );
  }

  Future<void> _requestAccountDeletion() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Solicitar eliminación de cuenta'),
        content: const Text(
          'Esta solicitud inicia el proceso formal de eliminación de tu cuenta '
          'conforme a la Ley 19.628 / Ley 21.719. Te recomendamos exportar tus '
          'datos primero. Ningún registro se elimina sin esta confirmación.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar solicitud'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    final updated = _consent.copyWith(
      deletionRequested: true,
      updatedAt: DateTime.now(),
    );
    setState(() => _consent = updated);
    await ConsentPreferencesStore.save(uid: _currentUid(), state: updated);
    await widget.onAccountDeletionRequested?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Solicitud de eliminación registrada. Recibirás confirmación en tu correo esencial.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppTheme.darkSurface : AppTheme.lightSurface;
    final primaryText = isDark ? AppTheme.ivoryText : AppTheme.lightInk;
    final secondaryText = isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final sage = isDark ? AppTheme.sageAccent : AppTheme.lightSage;

    return Scaffold(
      appBar: AppBar(title: const Text('Mis comunicaciones y privacidad')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                    children: [
                      // Aviso no invasivo para cuentas existentes sin aceptación v2026.1
                      if (!_consent.hasAcceptedCurrentLegal) ...[
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: gold.withValues(alpha: 0.4)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Actualización de condiciones (v${LegalDocumentVersions.currentVersion})',
                                style: AppTheme.uiStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: gold,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Si ya tenías cuenta en Verbum, te invitamos a revisar y aceptar '
                                'las condiciones vigentes. Tus datos no se eliminan, la lectura '
                                'gratuita no se interrumpe y nunca te suscribimos automáticamente al boletín.',
                                style: AppTheme.uiStyle(
                                  fontSize: 12.5,
                                  height: 1.45,
                                  color: secondaryText,
                                ),
                              ),
                              const SizedBox(height: 8),
                              CheckboxListTile(
                                value: _pendingTermsAccept,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity: ListTileControlAffinity.leading,
                                title: const Text('Acepto los Términos y condiciones'),
                                onChanged: (v) =>
                                    setState(() => _pendingTermsAccept = v ?? false),
                              ),
                              CheckboxListTile(
                                value: _pendingPrivacyRead,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity: ListTileControlAffinity.leading,
                                title: const Text('He leído la Política de privacidad'),
                                onChanged: (v) =>
                                    setState(() => _pendingPrivacyRead = v ?? false),
                              ),
                              const SizedBox(height: 6),
                              FilledButton(
                                onPressed: (_pendingTermsAccept && _pendingPrivacyRead)
                                    ? _acceptExistingAccountLegal
                                    : null,
                                child: const Text('Confirmar aceptación'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Preferencia del Boletín de la comunidad (separado de correos esenciales)
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: sage.withValues(alpha: 0.35)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                'Boletín de la comunidad',
                                style: AppTheme.uiStyle(
                                  fontWeight: FontWeight.w700,
                                  color: primaryText,
                                ),
                              ),
                              subtitle: Text(
                                'Voluntario y desactivado por defecto. Nunca usamos tus notas, '
                                'subrayados ni creencias religiosas para segmentar comunicaciones.',
                                style: AppTheme.uiStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: secondaryText,
                                ),
                              ),
                              value: _consent.newsletterOptIn,
                              onChanged: _toggleNewsletter,
                            ),
                            const Divider(height: 16),
                            Text(
                              'Comunicaciones esenciales: los correos de seguridad de cuenta '
                              'y confirmaciones/vencimientos de colaboración funcionan de manera '
                              'independiente del boletín voluntario.',
                              style: AppTheme.uiStyle(
                                fontSize: 12,
                                height: 1.45,
                                color: secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 5 Documentos legales públicos
                      Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                          side: BorderSide(
                            color: primaryText.withValues(alpha: 0.1),
                          ),
                        ),
                        child: Column(
                          children: LegalDocumentType.values.map((docType) {
                            return ListTile(
                              leading: Icon(Icons.description_outlined, color: gold),
                              title: Text(docType.title),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => LegalDocumentScreen(
                                      documentType: docType,
                                    ),
                                  ),
                                );
                              },
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Exportación y eliminación de cuenta (ARCO+)
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: primaryText.withValues(alpha: 0.1),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Tus datos personales',
                              style: AppTheme.uiStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: primaryText,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _exportMyData,
                                  icon: const Icon(Icons.download_outlined, size: 18),
                                  label: const Text('Exportar datos'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _consent.deletionRequested
                                      ? null
                                      : _requestAccountDeletion,
                                  icon: const Icon(Icons.delete_forever_outlined, size: 18),
                                  label: Text(
                                    _consent.deletionRequested
                                        ? 'Eliminación solicitada'
                                        : 'Solicitar eliminación de cuenta',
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
    );
  }
}
