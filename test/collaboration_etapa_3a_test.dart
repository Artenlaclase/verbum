import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/theme/app_theme.dart';
import 'package:verbum/features/collaboration/models/collaboration_config.dart';
import 'package:verbum/features/collaboration/presentation/about_verbum_screen.dart';
import 'package:verbum/features/collaboration/presentation/collaboration_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Etapa 3A / 5.1 — Modelo de Colaboración Comunitaria «Un Café» (no invasivo)', () {
    test('Expone exactamente 2 modalidades activas, oculta Comunidad Verbum y anual, y desactiva cobros reales Flow.cl', () {
      expect(CollaborationConfig.kComunidadVerbumEnabled, isFalse);
      expect(CollaborationConfig.kFlowPaymentsEnabled, isFalse);
      expect(CollaborationConfig.kAnnualPlanVisible, isFalse);
      expect(CollaborationConfig.activeModes.length, equals(2));
      expect(
        CollaborationConfig.activeModes,
        equals([
          ActiveCollaborationMode.caminoAbierto,
          ActiveCollaborationMode.custodioDeLaPalabra,
        ]),
      );

      // Cuotas oficiales (sin concepto ilimitado)
      expect(VerbumPlanLimits.maxFreePassages, equals(5));
      expect(VerbumPlanLimits.maxFreeAnnotations, equals(10));
      expect(VerbumPlanLimits.maxCustodioPassages, equals(50));
      expect(VerbumPlanLimits.maxCustodioAnnotations, equals(100));

      // Presets Un Café ($2.990, $5.980, $8.970)
      expect(CollaborationConfig.minContributionClp, equals(2990));
      expect(
        CollaborationConfig.coffeePresets.map((p) => p.amountClp).toList(),
        equals([2990, 5980, 8970]),
      );
      expect(CollaborationConfig.isValidContributionAmount(2989), isFalse);
      expect(CollaborationConfig.isValidContributionAmount(2990), isTrue);
      expect(CollaborationConfig.isValidContributionAmount(15000), isTrue);

      expect(
        CollaborationConfig.institutionalMotto,
        equals('La Palabra permanece. La comunidad la sostiene.'),
      );
    });

    test('InactiveFlowGateway impide cobros reales mientras kFlowPaymentsEnabled sea false', () async {
      const gateway = InactiveFlowGateway();
      expect(gateway.isLiveCheckoutEnabled, isFalse);
      expect(
        () => gateway.createCheckoutSession(
          const FlowCheckoutIntent(
            uid: 'uid_test_3a',
            frequency: ContributionFrequency.oneTime,
            amountClp: 2990,
          ),
        ),
        throwsStateError,
      );
    });

    testWidgets(
      'CollaborationScreen renderiza modelo Un Café en claro y oscuro (320px x 1.5x y 1440px), sin anual ni Comunidad Verbum',
      (tester) async {
        Future<void> pumpScreen({
          required Size size,
          required double textScale,
          required ThemeData theme,
          required bool isCustodio,
        }) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            ProviderScope(
              key: UniqueKey(),
              overrides: [
                isCustodioProvider.overrideWithValue(isCustodio),
                readingStatsProvider.overrideWith(
                  (ref) async => {
                    'pasajesGuardados': 2,
                    'anotaciones': 4,
                  },
                ),
              ],
              child: MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: const CollaborationScreen(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        // 1. Modo oscuro móvil extremo 320px x 1.5x como Camino Abierto
        await pumpScreen(
          size: const Size(320, 900),
          textScale: 1.5,
          theme: AppTheme.darkTheme,
          isCustodio: false,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Colaborar con Verbum'), findsOneWidget);
        expect(find.textContaining('Comunidad Verbum'), findsNothing);
        expect(find.textContaining('Aporte anual'), findsNothing);

        final listFinder = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('1 café (\$2.990 CLP)'),
          300,
          scrollable: listFinder,
        );
        expect(find.text('1 café (\$2.990 CLP)'), findsOneWidget);
        expect(find.text('2 cafés (\$5.980 CLP)'), findsOneWidget);
        expect(find.text('3 cafés (\$8.970 CLP)'), findsOneWidget);
        expect(find.text('Importe personalizado'), findsOneWidget);
        expect(find.textContaining('Aporte anual'), findsNothing);
        expect(tester.takeException(), isNull);

        // 2. Modo claro desktop 1440px como Custodio de la Palabra
        await pumpScreen(
          size: const Size(1440, 1400),
          textScale: 1.0,
          theme: AppTheme.lightTheme,
          isCustodio: true,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Mi colaboración'), findsOneWidget);
        expect(find.text('Organizar mi Relicario'), findsOneWidget);
        expect(find.textContaining('ilimitad'), findsNothing);
      },
    );

    testWidgets('AboutVerbumScreen presenta identidad ecuménica y enlaza discretamente a Colaborar con Verbum', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isCustodioProvider.overrideWithValue(false),
            readingStatsProvider.overrideWith(
              (ref) async => {'pasajesGuardados': 0, 'anotaciones': 0},
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AboutVerbumScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Acerca de Verbum'), findsOneWidget);
      await tester.tap(find.text('Colaborar con Verbum'));
      await tester.pumpAndSettle();
      expect(find.byType(CollaborationScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
