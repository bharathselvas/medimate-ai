import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/core/theme/app_theme.dart';
import 'package:medimate_ai/features/medications/data/medication.dart';
import 'package:medimate_ai/features/medications/data/medication_management_models.dart';
import 'package:medimate_ai/features/medications/data/stock_repository.dart';
import 'package:medimate_ai/features/medications/presentation/medication_detail_screen.dart';
import 'package:medimate_ai/features/medications/providers.dart';

import 'support/fixture_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('medication details record local stock without HTTP', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    const medication = Medication(
      id: 21,
      name: 'Local stock medicine',
      status: 'active',
    );
    final repository = _MemoryStockRepository();
    final details = MedicationDetails(
      medication: medication,
      schedules: const [],
      doseEvents: const [],
      stock: MedicationStock(
        medicationId: medication.id,
        medicineName: medication.name,
        stockStatus: 'unknown',
      ),
      stockTransactions: const [],
      identity: MedicationIdentityResult.notAttempted(medication.name),
    );
    final adapter = FixtureAdapter({});
    final dio = fixtureDio(adapter.responses)..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    final router = GoRouter(
      initialLocation: '/medicines/${medication.id}',
      routes: [
        GoRoute(
          path: '/medicines/:medicationId',
          builder: (context, state) =>
              MedicationDetailScreen(medicationId: medication.id),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWithValue(repository),
          medicationDetailsProvider(medication.id).overrideWith((ref) async {
            return details.copyWith(
              stock: await repository.get(medication.id),
              stockTransactions: await repository.transactions(medication.id),
            );
          }),
        ],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Record initial stock'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Record initial stock'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stock-quantity')), '10.125');
    await tester.enterText(find.byKey(const Key('stock-unit')), 'tablet');
    await tester.tap(find.byKey(const Key('submit-stock-transaction')));
    await tester.pumpAndSettle();

    expect(repository.addCalls, 1);
    expect(repository.balance, '10.125');
    expect(find.text('10.125 tablet'), findsWidgets);
    expect(adapter.requests, isEmpty);
  });
}

class _MemoryStockRepository extends StockRepository {
  _MemoryStockRepository() : super(Completer<AppDatabase>().future);

  final List<MedicationStockTransaction> _transactions = [];
  String? balance;
  String? unit;

  @override
  Future<MedicationStock> get(int medicationId) async => MedicationStock(
    medicationId: medicationId,
    medicineName: 'Local stock medicine',
    stockStatus: balance == null ? 'unknown' : 'sufficient',
    currentQuantity: balance,
    quantityUnit: unit,
  );

  @override
  Future<List<MedicationStockTransaction>> transactions(
    int medicationId,
  ) async => List.of(_transactions);

  @override
  Future<MedicationStockTransaction> addTransaction(
    int medicationId, {
    required String transactionType,
    required String quantity,
    required String quantityUnit,
    String? reason,
  }) async {
    balance = quantity;
    unit = quantityUnit;
    final transaction = MedicationStockTransaction(
      id: 1,
      medicationId: medicationId,
      transactionType: transactionType,
      quantity: quantity,
      quantityUnit: unit,
      reason: reason,
      createdAt: DateTime.utc(2026, 12, 8),
    );
    _transactions.add(transaction);
    return transaction;
  }

  int get addCalls => _transactions.length;
}
