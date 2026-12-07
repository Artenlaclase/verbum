import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verbum/core/providers/app_providers.dart';
import 'package:verbum/core/providers/auth_providers.dart';
import 'package:verbum/features/bible/data/search_history_repository.dart';
import 'package:verbum/features/bible/presentation/search_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SearchHistoryRepository - Pruebas unitarias', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({
        'unrelated_existing_key': 'preserve_me',
      });
    });

    test('Guarda como máximo las últimas 30 búsquedas y descarta las más antiguas', () async {
      final repo = SearchHistoryRepository();
      for (int i = 1; i <= 35; i++) {
        await repo.addQuery('consulta $i', uid: 'uid_alice');
      }

      // Simular reinicio creando una nueva instancia del repositorio
      final reloadedRepo = SearchHistoryRepository();
      final history = await reloadedRepo.getHistory(uid: 'uid_alice');

      expect(history.length, equals(SearchHistoryRepository.maxItems));
      expect(history.first, equals('consulta 35'));
      expect(history.last, equals('consulta 6'));
      expect(history.contains('consulta 1'), isFalse);
      expect(history.contains('consulta 5'), isFalse);
    });

    test('Evita duplicados (case-insensitive y espacios) y promueve la repetida al inicio', () async {
      final repo = SearchHistoryRepository();
      await repo.addQuery('Jn 3:16', uid: 'uid_alice');
      await repo.addQuery('Salmo 23', uid: 'uid_alice');
      await repo.addQuery('  jn   3:16  ', uid: 'uid_alice');
      await repo.addQuery('   ', uid: 'uid_alice');

      final history = await repo.getHistory(uid: 'uid_alice');
      expect(history, equals(['jn 3:16', 'Salmo 23']));
    });

    test('Aísla estrictamente por UID y sesión anónima, y permite eliminar y limpiar sin afectar otros datos', () async {
      final repo = SearchHistoryRepository();
      await repo.addQuery('Paz', uid: 'uid_alice');
      await repo.addQuery('Amor', uid: 'uid_alice');
      await repo.addQuery('Esperanza', uid: 'uid_bob');
      await repo.addQuery('Luz', uid: null);

      expect(await repo.getHistory(uid: 'uid_alice'), equals(['Amor', 'Paz']));
      expect(await repo.getHistory(uid: 'uid_bob'), equals(['Esperanza']));
      expect(await repo.getHistory(uid: null), equals(['Luz']));

      // Eliminar individualmente en uid_alice
      final afterRemove = await repo.removeQuery('Amor', uid: 'uid_alice');
      expect(afterRemove, equals(['Paz']));
      expect(await repo.getHistory(uid: 'uid_bob'), equals(['Esperanza']));

      // Limpiar uid_alice no afecta a uid_bob, anon ni otras claves de SharedPreferences
      await repo.clearHistory(uid: 'uid_alice');
      expect(await repo.getHistory(uid: 'uid_alice'), isEmpty);
      expect(await repo.getHistory(uid: 'uid_bob'), equals(['Esperanza']));
      expect(await repo.getHistory(uid: null), equals(['Luz']));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('unrelated_existing_key'), equals('preserve_me'));
    });
  });

  group('SearchScreen - Pruebas de widgets de historial persistente', () {
    testWidgets('Muestra búsquedas recientes al abrir, repite búsqueda y persiste tras recargar', (tester) async {
      SharedPreferences.setMockInitialValues({
        SearchHistoryRepository.storageKeyForUid('uid_alice'): [
          'Salmos 23:1',
          'misericordia',
        ],
      });

      Widget buildApp() {
        return ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            searchHistoryScopeUidProvider.overrideWithValue('uid_alice'),
          ],
          child: const MaterialApp(
            home: SearchScreen(),
          ),
        );
      }

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      // 1. Al abrir muestra las búsquedas recientes persistidas
      expect(find.text('Búsquedas recientes'), findsOneWidget);
      expect(find.text('Salmos 23:1'), findsOneWidget);
      expect(find.text('misericordia'), findsOneWidget);

      // 2. Tocar una búsqueda reciente repite la búsqueda por cita y muestra resultados reales
      await tester.tap(find.text('Salmos 23:1'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('JEHOVÁ es mi pastor'), findsWidgets);

      // 3. Limpiar campo vuelve a mostrar búsquedas recientes y permite buscar texto libre
      await tester.tap(find.byIcon(Icons.clear_rounded));
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'pastor');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      for (int i = 0; i < 20 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('versículo'), findsWidgets);

      // 4. Simular recarga completa con nuevo ProviderScope -> historial persiste con 'pastor' primero
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      expect(find.text('Búsquedas recientes'), findsOneWidget);
      expect(find.text('pastor'), findsOneWidget);
      expect(find.text('Salmos 23:1'), findsOneWidget);
    });

    testWidgets('Permite eliminar individualmente y limpiar historial con confirmación', (tester) async {
      SharedPreferences.setMockInitialValues({
        SearchHistoryRepository.storageKeyForUid(null): [
          'Jn 3:16',
          'Salmo 23',
          'esperanza',
        ],
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => const Stream.empty()),
            searchHistoryScopeUidProvider.overrideWithValue(null),
          ],
          child: const MaterialApp(
            home: SearchScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Búsquedas recientes'), findsOneWidget);
      expect(find.text('esperanza'), findsOneWidget);

      // 1. Eliminar búsqueda individual ('esperanza' es la 3ª en la lista)
      final deleteButtons = find.byTooltip('Eliminar búsqueda');
      expect(deleteButtons, findsNWidgets(3));
      await tester.tap(deleteButtons.at(2));
      await tester.pumpAndSettle();

      expect(find.text('esperanza'), findsNothing);
      expect(find.text('Jn 3:16'), findsWidgets);

      // 2. Pulsar «Limpiar» y cancelar -> conserva las búsquedas restantes
      await tester.tap(find.text('Limpiar'));
      await tester.pumpAndSettle();

      expect(find.text('Limpiar historial de búsquedas'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(find.text('Búsquedas recientes'), findsOneWidget);
      expect(find.byTooltip('Eliminar búsqueda'), findsNWidgets(2));

      // 3. Pulsar «Limpiar» y confirmar -> vacía el historial y muestra estado vacío original
      await tester.tap(find.text('Limpiar'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Limpiar'));
      await tester.pumpAndSettle();

      expect(find.text('Búsquedas recientes'), findsNothing);
      expect(find.text('Escribe una palabra o cita bíblica'), findsOneWidget);
    });
  });
}
