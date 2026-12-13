import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';
import 'package:medimate_ai/core/theme/app_theme.dart';
import 'package:medimate_ai/features/home/data/dose_event.dart';
import 'package:medimate_ai/features/medications/data/medication.dart';
import 'package:medimate_ai/features/medications/data/medication_management_models.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/medication_repository_exception.dart';
import 'package:medimate_ai/features/medications/presentation/medication_detail_screen.dart';
import 'package:medimate_ai/features/medications/presentation/medication_form_screen.dart';
import 'package:medimate_ai/features/medications/presentation/medications_screen.dart';
import 'package:medimate_ai/features/medications/providers.dart';

import 'support/fixture_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MemoryMedicationRepository repository;
  late FixtureAdapter adapter;

  setUp(() {
    repository = _MemoryMedicationRepository();
    adapter = FixtureAdapter({});
  });

  testWidgets('search and status filters show local medication records', (
    tester,
  ) async {
    _setMobileSize(tester);
    repository.medications.addAll([
      _medication(
        id: 1,
        name: 'Alpha example',
        genericName: 'Example ingredient',
      ),
      _medication(id: 2, name: 'Beta example', status: 'paused'),
    ]);
    await _pumpScreen(tester, repository, adapter);

    expect(find.byKey(const Key('medication-1')), findsOneWidget);
    expect(find.byKey(const Key('medication-2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('filter-paused')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('medication-1')), findsNothing);
    expect(find.byKey(const Key('medication-2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('filter-all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'EXAMPLE INGREDIENT');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('medication-1')), findsOneWidget);
    expect(find.byKey(const Key('medication-2')), findsNothing);
    expect(adapter.requests, isEmpty);
    _resetMobileSize(tester);
  });

  testWidgets('empty list and local medication details render accurately', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _pumpScreen(tester, repository, adapter);
    expect(find.text('No medicines yet'), findsOneWidget);

    repository.medications.add(_medication(id: 1, name: 'Offline medicine'));
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpScreen(
      tester,
      repository,
      adapter,
      initialLocation: '/medicines/1',
    );
    expect(find.text('Offline medicine'), findsOneWidget);
    expect(find.text('Stock and refill'), findsOneWidget);
    expect(
      find.text('Identity review results are saved on this device.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('add-schedule')), findsOneWidget);
    expect(adapter.requests, isEmpty);
    _resetMobileSize(tester);
  });

  testWidgets('add medicine validates and saves locally without HTTP', (
    tester,
  ) async {
    _setMobileSize(tester);
    await _pumpScreen(tester, repository, adapter);
    await tester.tap(find.byKey(const Key('add-medication')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('save-medication')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a medicine name'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('medicine-name')),
      'Synthetic test medication',
    );
    await tester.tap(find.byKey(const Key('medicine-more-details')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('medicine-dosage')), '1.2345');
    await tester.tap(find.byKey(const Key('save-medication')));
    await tester.pumpAndSettle();
    expect(find.text('Use up to 3 decimal places'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('medicine-dosage')), '1.25');
    await tester.tap(find.byKey(const Key('save-medication')));
    await tester.pumpAndSettle();
    expect(find.text('Medicine added'), findsOneWidget);
    expect(repository.medications.single.name, 'Synthetic test medication');
    expect(repository.medications.single.dosage, '1.25');
    expect(adapter.requests, isEmpty);
    _resetMobileSize(tester);
  });

  testWidgets('edit and status transitions update local records without HTTP', (
    tester,
  ) async {
    _setMobileSize(tester);
    repository.medications.add(
      _medication(id: 1, name: 'Synthetic medication', status: 'active'),
    );
    await _pumpScreen(tester, repository, adapter);
    await tester.tap(find.byKey(const Key('medication-1')));
    await tester.pumpAndSettle();
    expect(find.text('Medication information'), findsOneWidget);

    await tester.tap(find.byTooltip('Edit medicine'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('medicine-name')),
      'Updated synthetic example',
    );
    await tester.tap(find.byKey(const Key('save-medication')));
    await tester.pumpAndSettle();
    expect(repository.medications.single.name, 'Updated synthetic example');
    expect(adapter.requests, isEmpty);

    await tester.tap(find.byTooltip('Change medication status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paused'));
    await tester.pumpAndSettle();
    expect(find.textContaining('History stays unchanged'), findsOneWidget);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(repository.medications.single.status, 'paused');
    expect(repository.medications.single.discontinuedAt, isNull);
    expect(adapter.requests, isEmpty);
    _resetMobileSize(tester);
  });
}

Future<void> _pumpScreen(
  WidgetTester tester,
  _MemoryMedicationRepository repository,
  FixtureAdapter adapter, {
  String initialLocation = '/medicines',
}) async {
  final dio = Dio(BaseOptions(baseUrl: 'https://fixture.test'))
    ..httpClientAdapter = adapter;
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/medicines',
        builder: (context, state) => const MedicationsScreen(),
      ),
      GoRoute(
        path: '/medicines/new',
        builder: (context, state) => const MedicationFormScreen(),
      ),
      GoRoute(
        path: '/medicines/:medicationId/edit',
        builder: (context, state) => MedicationFormScreen(
          medicationId: int.parse(state.pathParameters['medicationId']!),
          initialMedication: state.extra is Medication
              ? state.extra! as Medication
              : null,
        ),
      ),
      GoRoute(
        path: '/medicines/:medicationId',
        builder: (context, state) => MedicationDetailScreen(
          medicationId: int.parse(state.pathParameters['medicationId']!),
        ),
      ),
    ],
  );
  addTearDown(() {
    router.dispose();
    dio.close(force: true);
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        medicationRepositoryProvider.overrideWithValue(repository),
        medicationDetailsProvider(1).overrideWith(
          (ref) async => _medicationDetails(await repository.get(1)),
        ),
      ],
      child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

MedicationDetails _medicationDetails(Medication medication) =>
    MedicationDetails(
      medication: medication,
      schedules: const [],
      doseEvents: const [],
      stock: MedicationStock(
        medicationId: medication.id,
        medicineName: medication.name,
        stockStatus: 'unavailable',
      ),
      stockTransactions: const [],
      identity: MedicationIdentityResult.notAttempted(medication.name),
    );

class _MemoryMedicationRepository implements MedicationRepository {
  final List<Medication> medications = [];
  int _nextId = 1;

  @override
  Future<List<Medication>> list({String? status, String? search}) async {
    final normalizedSearch = search?.trim().toLowerCase();
    return medications.where((medication) {
      final matchesStatus = status == null || medication.status == status;
      final matchesSearch =
          normalizedSearch == null ||
          normalizedSearch.isEmpty ||
          medication.name.toLowerCase().contains(normalizedSearch) ||
          (medication.genericName?.toLowerCase().contains(normalizedSearch) ??
              false);
      return matchesStatus && matchesSearch;
    }).toList();
  }

  @override
  Future<Medication> get(int medicationId) async => medications.singleWhere(
    (medication) => medication.id == medicationId,
    orElse: () => throw const MedicationRepositoryException(
      MedicationRepositoryError.notFound,
      'Medication not found.',
    ),
  );

  @override
  Future<Medication> create(Map<String, dynamic> values) async {
    final status = values['status'] as String? ?? 'active';
    final medication = _fromValues(
      values,
      id: _nextId++,
      status: status,
      discontinuedAt: status == 'discontinued' ? DateTime.now().toUtc() : null,
    );
    medications.add(medication);
    return medication;
  }

  @override
  Future<int> createInTransaction(
    Transaction transaction,
    Map<String, dynamic> values,
  ) => throw UnimplementedError();

  @override
  Future<Medication> update(
    int medicationId,
    Map<String, dynamic> values,
  ) async {
    final current = await get(medicationId);
    final updated = _fromValues(
      {..._values(current), ...values},
      id: medicationId,
      status: current.status,
      discontinuedAt: current.discontinuedAt,
      createdAt: current.createdAt,
    );
    medications[medications.indexOf(current)] = updated;
    return updated;
  }

  @override
  Future<Medication> changeStatus(int medicationId, String status) async {
    final current = await get(medicationId);
    final discontinuedAt = status == 'discontinued'
        ? current.status == status && current.discontinuedAt != null
              ? current.discontinuedAt
              : DateTime.now().toUtc()
        : null;
    final updated = Medication(
      id: current.id,
      name: current.name,
      genericName: current.genericName,
      activeIngredients: current.activeIngredients,
      strength: current.strength,
      dosage: current.dosage,
      dosageUnit: current.dosageUnit,
      route: current.route,
      frequency: current.frequency,
      instructions: current.instructions,
      startDate: current.startDate,
      endDate: current.endDate,
      status: status,
      createdAt: current.createdAt,
      updatedAt: DateTime.now().toUtc(),
      discontinuedAt: discontinuedAt,
    );
    medications[medications.indexOf(current)] = updated;
    return updated;
  }

  @override
  Future<void> delete(int medicationId) async {
    await get(medicationId);
    throw const MedicationRepositoryException(
      MedicationRepositoryError.deletionNotPermitted,
      'Medicines cannot be permanently deleted.',
    );
  }

  @override
  Future<MedicationDetails> details(int medicationId) async {
    final medication = await get(medicationId);
    return MedicationDetails(
      medication: medication,
      schedules: const [],
      doseEvents: const <DoseEvent>[],
      stock: MedicationStock(
        medicationId: medication.id,
        medicineName: medication.name,
        stockStatus: 'unavailable',
      ),
      stockTransactions: const [],
      identity: MedicationIdentityResult.notAttempted(medication.name),
    );
  }

  Medication _fromValues(
    Map<String, dynamic> values, {
    required int id,
    required String status,
    required DateTime? discontinuedAt,
    DateTime? createdAt,
  }) {
    final now = DateTime.now().toUtc();
    final ingredients = values['active_ingredients'];
    return Medication(
      id: id,
      name: values['medicine_name'] as String,
      genericName: values['generic_name'] as String?,
      activeIngredients: ingredients is List
          ? ingredients
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList()
          : null,
      strength: values['strength'] as String?,
      dosage: values['dosage']?.toString(),
      dosageUnit: values['dosage_unit'] as String?,
      route: values['route'] as String?,
      frequency: values['frequency'] as String?,
      instructions: values['instructions'] as String? ?? '',
      startDate: _date(values['start_date']),
      endDate: _date(values['end_date']),
      status: status,
      createdAt: createdAt ?? now,
      updatedAt: now,
      discontinuedAt: discontinuedAt,
    );
  }

  Map<String, dynamic> _values(Medication medication) => {
    'medicine_name': medication.name,
    'generic_name': medication.genericName,
    'active_ingredients': medication.activeIngredients,
    'strength': medication.strength,
    'dosage': medication.dosage,
    'dosage_unit': medication.dosageUnit,
    'route': medication.route,
    'frequency': medication.frequency,
    'instructions': medication.instructions,
    'start_date': medication.startDate?.toIso8601String().substring(0, 10),
    'end_date': medication.endDate?.toIso8601String().substring(0, 10),
  };

  DateTime? _date(Object? value) {
    if (value is DateTime) return value;
    return value is String ? DateTime.tryParse(value) : null;
  }
}

Medication _medication({
  required int id,
  required String name,
  String status = 'active',
  String? genericName,
}) => Medication(
  id: id,
  name: name,
  genericName: genericName,
  status: status,
  instructions: '',
);

void _setMobileSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
}

void _resetMobileSize(WidgetTester tester) {
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}
