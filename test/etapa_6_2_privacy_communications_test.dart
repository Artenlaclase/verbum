import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/features/admin/data/admin_providers.dart';
import 'package:verbum/features/admin/models/admin_models.dart';
import 'package:verbum/features/admin/presentation/admin_panel_screen.dart';
import 'package:verbum/features/auth/presentation/auth_screen.dart';
import 'package:verbum/features/home/presentation/home_screen.dart';
import 'package:verbum/features/legal/data/consent_service.dart';
import 'package:verbum/features/legal/models/legal_documents.dart';
import 'package:verbum/features/legal/presentation/legal_document_screen.dart';
import 'package:verbum/features/legal/presentation/my_communications_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Etapa 6.2 — Documentos legales públicos (Chile)', () {
    test('Existen exactamente 5 documentos públicos con referencias legales chilenas y marcadores pendientes', () {
      expect(LegalDocumentType.values.length, 5);
      for (final type in LegalDocumentType.values) {
        final doc = LegalDocumentsCatalog.get(type);
        expect(doc.type.title, isNotEmpty);
        expect(doc.version, LegalDocumentVersions.currentVersion);
        expect(doc.sections, isNotEmpty);
      }

      final privacy = LegalDocumentsCatalog.get(LegalDocumentType.privacy);
      final privacyText =
          '${privacy.subtitle}\n${privacy.sections.map((s) => '${s.heading}\n${s.body}').join('\n')}';
      expect(privacyText, contains('19.628'));
      expect(privacyText, contains('21.719'));
      expect(privacyText, contains('[PENDIENTE DE REVISIÓN LEGAL'));
      expect(privacyText.toLowerCase(), contains('creencias religiosas'));

      final terms = LegalDocumentsCatalog.get(LegalDocumentType.terms);
      final termsText =
          '${terms.subtitle}\n${terms.sections.map((s) => '${s.heading}\n${s.body}').join('\n')}';
      expect(termsText, contains('19.496'));
    });

    testWidgets('LegalDocumentScreen se muestra en modo claro y oscuro sin login ni overflow',
        (tester) async {
      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const LegalDocumentScreen(
              documentType: LegalDocumentType.privacy,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Política de privacidad'), findsWidgets);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('Etapa 6.2 — Registro con casillas inicialmente desmarcadas', () {
    testWidgets('En modo registro las 3 casillas inician desmarcadas y bloquea sin Términos/Privacidad',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AuthScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cambiar a modo Registro
      final regBtn = find.text('Regístrate');
      await tester.ensureVisible(regBtn);
      await tester.tap(regBtn);
      await tester.pumpAndSettle();

      final termsCb = tester.widget<Checkbox>(
        find.byKey(const ValueKey('auth_terms_checkbox')),
      );
      final privacyCb = tester.widget<Checkbox>(
        find.byKey(const ValueKey('auth_privacy_checkbox')),
      );
      final newsletterCb = tester.widget<Checkbox>(
        find.byKey(const ValueKey('auth_newsletter_checkbox')),
      );
      expect(termsCb.value, isFalse);
      expect(privacyCb.value, isFalse);
      expect(newsletterCb.value, isFalse);

      // Llenar correo y contraseña válidos pero sin marcar casillas obligatorias
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(1), 'nuevo@ejemplo.cl');
      await tester.enterText(fields.at(2), 'Clave1234!');

      final createBtn = find.widgetWithText(ElevatedButton, 'Crear Cuenta');
      await tester.ensureVisible(createBtn);
      await tester.tap(createBtn);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Debes aceptar los Términos y condiciones'),
        findsOneWidget,
      );
    });

    testWidgets('En modo registro también bloquea registro con Google sin Términos/Privacidad',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AuthScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final regBtn = find.text('Regístrate');
      await tester.ensureVisible(regBtn);
      await tester.tap(regBtn);
      await tester.pumpAndSettle();

      final googleBtn = find.textContaining('Google');
      await tester.ensureVisible(googleBtn);
      await tester.tap(googleBtn);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Debes aceptar los Términos y condiciones'),
        findsOneWidget,
      );
    });
  });

  group('Etapa 6.2 — Perfil: Mis comunicaciones, cuentas existentes y derechos', () {
    testWidgets('Cuenta existente muestra aviso no bloqueante y jamás autoinscribe al boletín',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      bool? lastToggled;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: MyCommunicationsScreen(
              onNewsletterToggled: (v) async => lastToggled = v,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Aviso para cuenta existente sin aceptación previa
      expect(find.textContaining('Actualización de condiciones'), findsOneWidget);
      final switchTile = tester.widget<SwitchListTile>(
        find.byType(SwitchListTile),
      );
      expect(switchTile.value, isFalse);

      // Aceptar ambas casillas obligatorias: el boletín debe seguir en false
      await tester.tap(find.text('Acepto los Términos y condiciones'));
      await tester.tap(find.text('He leído la Política de privacidad'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar aceptación'));
      await tester.pumpAndSettle();

      final saved = await ConsentPreferencesStore.load(uid: null);
      expect(saved.hasAcceptedCurrentLegal, isTrue);
      expect(saved.newsletterOptIn, isFalse);

      // Activar boletín voluntariamente
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(lastToggled, isTrue);
      final updated = await ConsentPreferencesStore.load(uid: null);
      expect(updated.newsletterOptIn, isTrue);

      // Verificar presencia de los 5 documentos legales y opciones de exportación/eliminación
      expect(find.text('Términos y condiciones'), findsOneWidget);
      expect(find.text('Política de privacidad'), findsOneWidget);
      expect(find.text('Política de comunicaciones'), findsOneWidget);
      expect(find.text('Normas de la comunidad'), findsOneWidget);
      expect(find.text('Condiciones de colaboración'), findsOneWidget);
      expect(find.textContaining('Exportar'), findsWidgets);
      expect(find.textContaining('eliminación'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('Etapa 6.2 — Baja sin iniciar sesión (?unsub=)', () {
    testWidgets('HomeScreen procesa ?unsub=<token> sin exigir login ni bloquear lectura',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: HomeScreen(
              initialDeepLinkUri: Uri.parse(
                'https://verbum-v1.vercel.app/?unsub=demo_signed_token_123',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        find.textContaining('Tu baja del Boletín de la comunidad ha sido registrada'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Etapa 6.2 — Panel Administrativo: Comunicaciones de la comunidad', () {
    testWidgets('Módulo Comunicaciones muestra suscriptores, bajas, borrador y vista previa sin overflow',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final sampleData = AdminPanelData(
        stats: const AdminDashboardStats(
          authorizedSubscribersCount: 14,
          unsubscribedCount: 3,
        ),
        campaigns: [
          AdminCampaignSummary(
            id: 'camp_1',
            subject: 'Boletín de prueba inicial',
            bodyText: 'Contenido informativo sin presión comercial.',
            status: 'sent_simulated',
            deliveredCount: 14,
            skippedUnsubscribedCount: 3,
            createdAt: DateTime(2026, 12, 9),
          ),
        ],
      );

      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              adminRoleProvider.overrideWith((_) async => AdminRole.admin),
              adminPanelDataProvider.overrideWith((_) async => sampleData),
            ],
            child: MaterialApp(
              theme: theme,
              home: AdminPanelScreen(key: UniqueKey()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Comunicaciones'));
        await tester.pumpAndSettle();

        expect(find.text('Comunicaciones de la comunidad'), findsOneWidget);
        expect(find.text('Suscriptores autorizados'), findsOneWidget);
        expect(find.text('Bajas registradas'), findsOneWidget);
        expect(find.text('Boletín de prueba inicial'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('admin_bulletin_subject_field')),
          'Borrador navideño ecuménico',
        );
        await tester.enterText(
          find.byKey(const ValueKey('admin_bulletin_body_field')),
          'Compartimos lecturas de adviento y novedades técnicas de Verbum.',
        );
        final saveBtn = find.byKey(const ValueKey('admin_save_draft_button'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(find.text('Borrador navideño ecuménico'), findsWidgets);

        final previewBtn =
            find.byKey(const ValueKey('admin_preview_bulletin_button'));
        await tester.ensureVisible(previewBtn);
        await tester.tap(previewBtn);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('VISTA PREVIA (ENVÍO SIMULADO DE PRUEBAS)'),
          findsOneWidget,
        );
        expect(find.textContaining('?unsub='), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
