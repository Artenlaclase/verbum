import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/services/entitlement_service.dart';
import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/features/collaboration/presentation/collaboration_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Etapa 4 — Ciclo de vida de colaboración, período de gracia, historial y cancelación', () {
    test('UserEntitlement evalúa active, grace_period (5 días), expired y revoked de forma fail-closed', () {
      final now = DateTime(2026, 12, 9, 12, 0);

      // 1. Activo vigente
      final active = UserEntitlement.fromMap({
        'tier': 'custodio',
        'status': 'active',
        'source': 'flow_sandbox',
        'planId': 'custodio_monthly_clp',
        'amountClp': 2990,
        'currency': 'CLP',
        'validUntil': now.add(const Duration(days: 15)).toIso8601String(),
      });
      expect(active.isCustodioAt(now), isTrue);
      expect(active.planId, equals('custodio_monthly_clp'));
      expect(active.amountClp, equals(2990));

      // 2. Período de gracia de 5 días -> activo en día 3, expirado en día 6
      final grace = UserEntitlement.fromMap({
        'tier': 'custodio',
        'status': 'grace_period',
        'source': 'flow_sandbox',
        'validUntil': now.subtract(const Duration(days: 1)).toIso8601String(),
        'graceUntil': now.add(const Duration(days: 4)).toIso8601String(),
      });
      expect(grace.isCustodioAt(now), isTrue);
      expect(grace.isCustodioAt(now.add(const Duration(days: 5))), isFalse);

      // 3. Expirado -> fail-closed (no Custodio)
      final expired = UserEntitlement.fromMap({
        'tier': 'custodio',
        'status': 'expired',
        'source': 'flow_sandbox',
        'validUntil': now.subtract(const Duration(days: 6)).toIso8601String(),
      });
      expect(expired.isCustodioAt(now), isFalse);

      // 4. Revocado -> fail-closed
      final revoked = UserEntitlement.fromMap({
        'tier': 'custodio',
        'status': 'revoked',
        'source': 'backend',
      });
      expect(revoked.isCustodioAt(now), isFalse);
    });

    test('CollaborationTransaction deserializa historial sin almacenar datos de tarjetas', () {
      final tx = CollaborationTransaction.fromMap('VBM-M-123456', {
        'planId': 'custodio_monthly_clp',
        'amountClp': 2990,
        'currency': 'CLP',
        'status': 'paid',
        'provider': 'flow_simulated',
        'createdAt': '2026-12-09T12:00:00.000Z',
      });
      expect(tx.id, equals('VBM-M-123456'));
      expect(tx.amountClp, equals(2990));
      expect(tx.status, equals('paid'));
      expect(tx.createdAt?.year, equals(2026));
    });

    testWidgets(
      '«Mi colaboración» muestra estado activo, historial de aportes y cancelación accesible sin overflow',
      (tester) async {
        var cancelInvoked = false;
        final activeEntitlement = UserEntitlement(
          tier: VerbumTier.custodio,
          status: EntitlementStatus.active,
          source: 'flow_simulated',
          planId: 'custodio_monthly_clp',
          frequency: 'monthly_recurring',
          autoRenew: true,
          subscriptionId: 'sub_test_01',
          amountClp: 2990,
          validUntil: DateTime(2027, 1, 8),
        );
        final txList = [
          CollaborationTransaction(
            id: 'VBM-M-001',
            planId: 'custodio_monthly_clp',
            amountClp: 2990,
            status: 'paid',
            provider: 'flow_simulated',
            createdAt: DateTime(2026, 12, 9),
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userEntitlementProvider.overrideWith(
                (ref) => Stream.value(activeEntitlement),
              ),
              isCustodioProvider.overrideWithValue(true),
              userTransactionsProvider.overrideWith(
                (ref) => Stream.value(txList),
              ),
              readingStatsProvider.overrideWith(
                (ref) async => {'pasajesGuardados': 7, 'anotaciones': 14},
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: CollaborationScreen(
                onCancelCollaboration: () async {
                  cancelInvoked = true;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Mi colaboración'), findsOneWidget);
        expect(find.text('Historial de aportes'), findsOneWidget);
        expect(find.text('Aporte mensual · \$2.990 CLP'), findsOneWidget);
        expect(find.text('Cancelar colaboración'), findsOneWidget);

        // Abrir diálogo de cancelación y confirmar
        await tester.tap(find.text('Cancelar colaboración'));
        await tester.pumpAndSettle();
        expect(find.text('Confirmar cancelación'), findsOneWidget);
        await tester.tap(find.text('Confirmar cancelación'));
        await tester.pumpAndSettle();

        expect(cancelInvoked, isTrue);
        expect(find.textContaining('Sin renovación'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '«Mi colaboración» muestra aviso claro de período de gracia (5 días) y de vencimiento con conservación de datos',
      (tester) async {
        // 1. Período de gracia de 5 días
        final graceEntitlement = UserEntitlement(
          tier: VerbumTier.custodio,
          status: EntitlementStatus.gracePeriod,
          source: 'flow_sandbox',
          planId: 'custodio_monthly_clp',
          validUntil: DateTime(2026, 12, 9),
          graceUntil: DateTime(2026, 12, 14),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userEntitlementProvider.overrideWith(
                (ref) => Stream.value(graceEntitlement),
              ),
              isCustodioProvider.overrideWithValue(true),
              userTransactionsProvider.overrideWith(
                (ref) => Stream.value(const <CollaborationTransaction>[]),
              ),
              readingStatsProvider.overrideWith(
                (ref) async => {'pasajesGuardados': 8, 'anotaciones': 12},
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const CollaborationScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Período de gracia (5 días)'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Colaboración vencida -> comunica conservación íntegra de datos
        final expiredEntitlement = UserEntitlement(
          tier: VerbumTier.custodio,
          status: EntitlementStatus.expired,
          source: 'flow_sandbox',
          validUntil: DateTime(2026, 12, 1),
        );

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              userEntitlementProvider.overrideWith(
                (ref) => Stream.value(expiredEntitlement),
              ),
              isCustodioProvider.overrideWithValue(false),
              userTransactionsProvider.overrideWith(
                (ref) => Stream.value(const <CollaborationTransaction>[]),
              ),
              readingStatsProvider.overrideWith(
                (ref) async => {'pasajesGuardados': 8, 'anotaciones': 12},
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const CollaborationScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Colaboración finalizada · Camino Abierto'), findsOneWidget);
        expect(
          find.textContaining('Los registros excedentes se conservan archivados sin eliminarse'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
