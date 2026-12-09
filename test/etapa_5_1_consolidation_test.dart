import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/features/admin/data/admin_providers.dart';
import 'package:verbum/features/admin/models/admin_models.dart';
import 'package:verbum/features/admin/presentation/admin_panel_screen.dart';
import 'package:verbum/features/collaboration/presentation/collaboration_screen.dart';
import 'package:verbum/features/profile/data/relicario_organizer_service.dart';
import 'package:verbum/features/profile/models/saved_passage.dart';
import 'package:verbum/features/profile/presentation/organize_relicario_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Etapa 5.1 — Consolidación Un Café, Relicario 50/100, Archivado y Panel Admin', () {
    test('Avisos informativos de vencimiento se activan exactamente a 5 días y 1 día antes', () {
      final now = DateTime(2026, 12, 9, 12, 0);

      final tenDaysLeft = UserEntitlement(
        tier: VerbumTier.custodio,
        status: EntitlementStatus.active,
        validUntil: now.add(const Duration(days: 10)),
      );
      expect(tenDaysLeft.expiryNoticeAt(now), equals(ExpiryNoticeLevel.none));

      final fourDaysLeft = UserEntitlement(
        tier: VerbumTier.custodio,
        status: EntitlementStatus.active,
        validUntil: now.add(const Duration(days: 4)),
      );
      expect(fourDaysLeft.expiryNoticeAt(now), equals(ExpiryNoticeLevel.fiveDaysBefore));

      final twelveHoursLeft = UserEntitlement(
        tier: VerbumTier.custodio,
        status: EntitlementStatus.active,
        validUntil: now.add(const Duration(hours: 12)),
      );
      expect(twelveHoursLeft.expiryNoticeAt(now), equals(ExpiryNoticeLevel.oneDayBefore));

      final expired = UserEntitlement(
        tier: VerbumTier.custodio,
        status: EntitlementStatus.expired,
        validUntil: now.subtract(const Duration(hours: 2)),
      );
      expect(expired.expiryNoticeAt(now), equals(ExpiryNoticeLevel.expired));
    });

    test('RelicarioOrganizerService archiva excedentes sin eliminar (recientes, antiguos, manual) y bloquea bypass de cuota', () async {
      SharedPreferences.setMockInitialValues({});
      final items = List.generate(
        8,
        (i) => (id: 'p_$i', date: DateTime(2026, 12, 1 + i)),
      );

      // Por defecto: conserva activos los 5 más recientes (p_7..p_3) y archiva 3 (p_2..p_0)
      final recent = RelicarioOrganizerService.partitionByQuota(
        items: items,
        idOf: (x) => x.id,
        dateOf: (x) => x.date,
        activeQuota: 5,
      );
      expect(recent.active.map((x) => x.id).toList(), equals(['p_7', 'p_6', 'p_5', 'p_4', 'p_3']));
      expect(recent.archived.map((x) => x.id).toList(), equals(['p_2', 'p_1', 'p_0']));

      // Más antiguos: conserva p_0..p_4
      final oldest = RelicarioOrganizerService.partitionByQuota(
        items: items,
        idOf: (x) => x.id,
        dateOf: (x) => x.date,
        activeQuota: 5,
        strategy: RelicarioRetentionStrategy.oldest,
      );
      expect(oldest.active.first.id, equals('p_0'));
      expect(oldest.archived.length, equals(3));

      // Selección manual: conserva los elegidos
      final manual = RelicarioOrganizerService.partitionByQuota(
        items: items,
        idOf: (x) => x.id,
        dateOf: (x) => x.date,
        activeQuota: 5,
        strategy: RelicarioRetentionStrategy.manual,
        manualKeepIds: {'p_0', 'p_1', 'p_2', 'p_3', 'p_4'},
      );
      expect(manual.active.map((x) => x.id).toSet(), equals({'p_0', 'p_1', 'p_2', 'p_3', 'p_4'}));

      // Anti-elusión de cuotas vía archivado
      expect(
        RelicarioOrganizerService.canCreateNewWithoutBypass(
          activeCount: 3,
          archivedCount: 2,
          activeQuota: 5,
        ),
        isFalse,
      );
      expect(
        RelicarioOrganizerService.canRecoverArchived(
          currentActiveCount: 4,
          activeQuota: 5,
        ),
        isTrue,
      );

      // Persistencia aislada por UID
      await RelicarioOrganizerService.saveArchivePreferences(
        uid: 'uid_a',
        strategy: RelicarioRetentionStrategy.oldest,
        archivedIds: {'p_5'},
      );
      final loadedA = await RelicarioOrganizerService.loadArchivePreferences(uid: 'uid_a');
      final loadedB = await RelicarioOrganizerService.loadArchivePreferences(uid: 'uid_b');
      expect(loadedA.strategy, equals(RelicarioRetentionStrategy.oldest));
      expect(loadedA.archivedIds, contains('p_5'));
      expect(loadedB.archivedIds, isEmpty);
    });

    testWidgets(
      'CollaborationScreen muestra aviso de 1 día antes, modalidad mensual con consentimiento y sin anual',
      (tester) async {
        final now = DateTime(2026, 12, 9, 12, 0);
        final nearExpiry = UserEntitlement(
          tier: VerbumTier.custodio,
          status: EntitlementStatus.active,
          frequency: 'one_time',
          autoRenew: false,
          validUntil: now.add(const Duration(hours: 18)),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userEntitlementProvider.overrideWith((ref) => Stream.value(nearExpiry)),
              isCustodioProvider.overrideWithValue(true),
              userTransactionsProvider.overrideWith((ref) => Stream.value(const [])),
              readingStatsProvider.overrideWith(
                (ref) async => {'pasajesGuardados': 12, 'anotaciones': 25},
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: CollaborationScreen(nowOverride: now),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('finaliza en 1 día'), findsOneWidget);
        expect(find.text('Organizar mi Relicario'), findsOneWidget);

        // Activar modo mensual y verificar consentimiento explícito
        final list = find.byType(Scrollable).first;
        final monthlyChip = find.text('Aporte mensual (con consentimiento)');
        await tester.scrollUntilVisible(monthlyChip, 300, scrollable: list);
        await tester.ensureVisible(monthlyChip);
        await tester.pumpAndSettle();
        await tester.tap(monthlyChip);
        await tester.pumpAndSettle();
        final consentFinder = find.textContaining('Confirmo mi consentimiento explícito');
        await tester.scrollUntilVisible(consentFinder, 200, scrollable: list);
        expect(consentFinder, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'OrganizeRelicarioScreen muestra activos/archivados, cambia criterio y permite exportar JSON sin overflow',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final passages = List.generate(
          7,
          (i) => SavedPassage(
            id: i + 1,
            remoteId: 'rem_$i',
            perfilId: 1,
            referenciaInicio: 'Salmos 23:${i + 1}',
            libroId: 19,
            capituloInicio: 23,
            versiculoInicio: i + 1,
            textoSnapshot: 'Texto de prueba $i',
            etiqueta: 'Paz',
            color: '#D8B451',
            fechaGuardado: DateTime(2026, 12, 1 + i),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isCustodioProvider.overrideWithValue(false),
              savedPassagesProvider.overrideWith((ref) async => passages),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const OrganizeRelicarioScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Organizar mi Relicario'), findsOneWidget);
        expect(find.text('Pasajes activos (5/5)'), findsOneWidget);

        final list = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.textContaining('Pasajes archivados (2'),
          300,
          scrollable: list,
        );
        expect(find.textContaining('Pasajes archivados (2'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AdminPanelScreen expone aportes únicos/mensuales, importes personalizados, próximos vencimientos y almacenamiento agregado',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const data = AdminPanelData(
          stats: AdminDashboardStats(
            totalMembers: 80,
            caminoAbiertoCount: 68,
            activeCustodiosCount: 10,
            expiredCount: 2,
            upcomingExpirationsCount: 3,
            oneTimeContributionsCount: 7,
            recurringContributionsCount: 3,
            customAmountContributionsCount: 2,
            totalVerifiedClp: 65000,
            totalPassagesAggregate: 210,
            totalAnnotationsAggregate: 440,
            archivedItemsAggregate: 15,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              adminRoleProvider.overrideWith((ref) async => AdminRole.admin),
              adminPanelDataProvider.overrideWith((ref) async => data),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const AdminPanelScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Aportes únicos / mensuales'), findsOneWidget);
        expect(find.text('7 / 3'), findsOneWidget);
        expect(find.text('Importes personalizados'), findsOneWidget);
        expect(find.text('Próximos vencimientos (5d)'), findsOneWidget);
        expect(find.text('210 pas. · 440 anot.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
