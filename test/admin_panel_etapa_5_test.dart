import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/features/admin/data/admin_providers.dart';
import 'package:verbum/features/admin/models/admin_models.dart';
import 'package:verbum/features/admin/presentation/admin_panel_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Etapa 5 — Panel de Administración privado, seguro y responsive', () {
    test('AdminRole.fromClaims aplica política fail-closed estricta', () {
      expect(AdminRole.fromClaims(null), equals(AdminRole.none));
      expect(AdminRole.fromClaims({'role': 'user'}), equals(AdminRole.none));
      expect(
        AdminRole.fromClaims({'role': 'admin', 'revoked': true}),
        equals(AdminRole.none),
      );
      expect(
        AdminRole.fromClaims({'role': 'moderator'}),
        equals(AdminRole.moderator),
      );
      expect(AdminRole.fromClaims({'role': 'admin'}), equals(AdminRole.admin));
    });

    testWidgets('Bloquea acceso a usuarios sin rol admin/moderador sin filtrar datos', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            adminRoleProvider.overrideWith((ref) async => AdminRole.none),
            adminPanelDataProvider.overrideWith(
              (ref) async => const AdminPanelData(
                stats: AdminDashboardStats(totalMembers: 999),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AdminPanelScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Acceso restringido'), findsOneWidget);
      expect(find.text('999'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Renderiza los 7 módulos en modo oscuro y claro (320px x 1.5x y 1440px) sin overflow y ejecuta moderación',
      (tester) async {
        String? moderatedId;
        String? moderatedResolution;

        final sampleData = AdminPanelData(
          stats: const AdminDashboardStats(
            totalMembers: 42,
            caminoAbiertoCount: 35,
            activeCustodiosCount: 6,
            gracePeriodCount: 1,
            totalVerifiedClp: 47840,
            openReportsCount: 1,
            paymentProviderMode: 'flow_simulated',
            isSimulatedProvider: true,
          ),
          users: [
            AdminUserSummary(
              uid: 'uid_u1',
              displayName: 'Lector 1',
              tier: 'custodio',
              status: 'active',
              planId: 'custodio_monthly_clp',
              validUntil: DateTime(2027, 1, 9),
            ),
          ],
          transactions: [
            AdminTransactionSummary(
              id: 'VBM-M-001',
              uid: 'uid_u1',
              planId: 'custodio_monthly_clp',
              amountClp: 2990,
              status: 'paid',
              provider: 'flow_simulated',
              isSimulated: true,
              createdAt: DateTime(2026, 12, 9),
            ),
          ],
          reports: [
            AdminModerationReport(
              id: 'rep_001',
              topicId: 'topic_10',
              reporterUid: 'uid_u2',
              reason: 'Contenido fuera de tema',
              status: 'open',
              createdAt: DateTime(2026, 12, 9),
            ),
          ],
          incidents: [
            AdminSystemIncident(
              id: 'inc_01',
              severity: 'info',
              subsystem: 'flow',
              summary: 'Modo simulado activo en pruebas',
              createdAt: DateTime(2026, 12, 9),
            ),
          ],
          auditLogs: [
            AdminAuditLogEntry(
              id: 'aud_01',
              actorUid: 'admin_1',
              actorRole: 'admin',
              action: 'grant_custodio',
              targetType: 'user_entitlement',
              targetId: 'uid_u1',
              reason: 'Comprobante verificado',
              authorizationRef: 'ACTA-01',
              createdAt: DateTime(2026, 12, 9),
            ),
          ],
        );

        Future<void> pumpPanel(Size size, double scale, ThemeData theme) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            ProviderScope(
              key: UniqueKey(),
              overrides: [
                adminRoleProvider.overrideWith((ref) async => AdminRole.admin),
                adminPanelDataProvider.overrideWith((ref) async => sampleData),
              ],
              child: MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: AdminPanelScreen(
                    onModerateReport: (id, res) async {
                      moderatedId = id;
                      moderatedResolution = res;
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        // 1. Móvil extremo 320px x 1.5x en modo claro -> 0 overflow
        await pumpPanel(const Size(320, 900), 1.5, AppTheme.lightTheme);
        expect(tester.takeException(), isNull);
        expect(find.text('Resumen general'), findsOneWidget);
        expect(find.text('42'), findsOneWidget);

        // 2. Desktop 1440px en modo oscuro -> recorrer los 7 módulos
        await pumpPanel(const Size(1440, 900), 1.0, AppTheme.darkTheme);
        expect(tester.takeException(), isNull);
        expect(find.text('\$47.840 CLP'), findsOneWidget);

        await tester.tap(find.text('Usuarios'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Privacidad garantizada'), findsOneWidget);

        await tester.tap(find.text('Transacciones'));
        await tester.pumpAndSettle();
        expect(find.textContaining('VBM-M-001'), findsOneWidget);

        await tester.tap(find.text('Moderación'));
        await tester.pumpAndSettle();
        expect(find.text('Resolver'), findsOneWidget);
        await tester.tap(find.text('Resolver'));
        await tester.pumpAndSettle();
        expect(moderatedId, equals('rep_001'));
        expect(moderatedResolution, equals('resolved'));

        await tester.tap(find.text('Editorial (120)'));
        await tester.pumpAndSettle();
        expect(find.textContaining('120 pasajes RVR09'), findsOneWidget);

        await tester.tap(find.text('Sistema'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Cobros reales en producción: DESACTIVADOS'), findsOneWidget);
        expect(find.textContaining('Comunidad Verbum: DESACTIVADA'), findsOneWidget);

        await tester.tap(find.text('Auditoría'));
        await tester.pumpAndSettle();
        expect(find.textContaining('ACTA-01'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
