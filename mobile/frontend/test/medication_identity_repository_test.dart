import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/medications/data/medication_related_repository.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory directory;
  late AppDatabase database;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('identity-test-');
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/identity.sqlite',
    );
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test(
    'matches a unique RxNorm product and retains provenance and ingredients',
    () async {
      final adapter = _RxNormAdapter();
      final repository = _repository(database, adapter);
      final result = await repository.lookupIdentity(
        name: 'Acetaminophen 500 MG Oral Tablet [Sample Brand]',
        strength: '500 mg',
        dosageForm: 'tablet',
        route: 'oral',
      );

      expect(result.status, 'resolved');
      expect(result.identity?.providerKey, 'rxnorm');
      expect(result.identity?.providerIdentifier, '123');
      expect(result.identity?.strength, '500mg');
      expect(result.identity?.dosageForm, 'Oral Tablet');
      expect(result.identity?.brandName, 'Sample Brand');
      expect(result.identity?.genericName, 'Acetaminophen');
      expect(result.identity?.ingredients.single.providerIdentifier, '161');
      expect(result.identity?.sourceUrl, contains('rxnav.nlm.nih.gov'));
      expect(adapter.requests, isNotEmpty);
      expect(
        adapter.requests.every(
          (request) => request.uri.host == 'rxnav.nlm.nih.gov',
        ),
        isTrue,
      );
    },
  );

  test('distinguishes strength and dosage form and does not auto-select ambiguous candidates', () async {
    final adapter = _RxNormAdapter(
      productNames: const [
        'Exampledrug 250 MG Oral Tablet',
        'Exampledrug 500 MG Oral Tablet',
        'Exampledrug 250 MG Oral Capsule',
      ],
    );
    final repository = _repository(database, adapter);

    final ambiguous = await repository.lookupIdentity(name: 'Exampledrug');
    expect(ambiguous.status, 'ambiguous');
    expect(ambiguous.identity, isNull);
    expect(ambiguous.candidates, hasLength(3));

    final exact = await repository.lookupIdentity(
      name: 'Exampledrug',
      strength: '500mg',
      dosageForm: 'tablet',
      route: 'oral',
    );
    expect(exact.status, 'resolved');
    expect(exact.identity?.canonicalName, 'Exampledrug 500 MG Oral Tablet');
  });

  test(
    'caches successful lookup locally and preserves current user-entered name',
    () async {
      final adapter = _RxNormAdapter();
      final repository = _repository(database, adapter);
      final result = await repository.lookupIdentity(
        name: 'Acetaminophen 500 MG Oral Tablet [Sample Brand]',
        strength: '500 mg',
        dosageForm: 'tablet',
        route: 'oral',
      );
      final requestCount = adapter.requests.length;
      final cached = await repository.lookupIdentity(
        name: 'Acetaminophen 500 MG Oral Tablet [Sample Brand]',
        strength: '500 mg',
        dosageForm: 'tablet',
        route: 'oral',
      );
      expect(adapter.requests, hasLength(requestCount));
      expect(
        cached.identity?.providerIdentifier,
        result.identity?.providerIdentifier,
      );

      final accepted = await repository.lookupIdentity(
        name: 'Sample Brand',
        strength: '500 mg',
        dosageForm: 'tablet',
        route: 'oral',
      );
      expect(accepted.status, 'resolved');
      final medication = await MedicationRepository(Future.value(database))
          .create({
            'medicine_name': 'Sample Brand',
            'strength': '500 mg',
            'dosage_form': 'tablet',
            'route': 'oral',
            'instructions': 'As recorded by the user',
          });
      await repository.saveResolution(medication, accepted);
      expect(
        (await MedicationRepository(Future.value(database)).get(medication.id))
            .name,
        'Sample Brand',
      );
      expect(
        (await repository.savedIdentity(medication.id)).status,
        'resolved',
      );

      await MedicationRepository(Future.value(database))
          .update(medication.id, {'medicine_name': 'Changed user label'});
      final stale = await repository.savedIdentity(medication.id);
      expect(stale.status, 'stale');
      expect(stale.identity, isNull);
    },
  );

  test(
    'reports external lookup failures without treating them as a match',
    () async {
      final adapter = _RxNormAdapter(failFirstRequest: true);
      final repository = _repository(database, adapter);
      final unavailable = await repository.lookupIdentity(name: 'Exampledrug');

      expect(unavailable.status, 'unavailable');
      expect(unavailable.identity, isNull);
      expect(
        unavailable.message,
        contains('local medicine record is unchanged'),
      );
      expect(adapter.requests.single.uri.host, 'rxnav.nlm.nih.gov');
    },
  );
}

MedicationRelatedRepository _repository(
  AppDatabase database,
  _RxNormAdapter adapter,
) {
  final dio = Dio(
    BaseOptions(
      baseUrl: rxNormApiBaseUrl,
      responseType: ResponseType.json,
      connectTimeout: const Duration(seconds: 1),
      receiveTimeout: const Duration(seconds: 1),
    ),
  )..httpClientAdapter = adapter;
  return MedicationRelatedRepository(Future.value(database), dio);
}

class _RxNormAdapter implements HttpClientAdapter {
  _RxNormAdapter({
    this.productNames = const [
      'Acetaminophen 500 MG Oral Tablet [Sample Brand]',
    ],
    this.failFirstRequest = false,
  });

  final List<String> productNames;
  final bool failFirstRequest;
  final requests = <RequestOptions>[];
  bool _failed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (failFirstRequest && !_failed) {
      _failed = true;
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }

    Object body;
    if (options.uri.path.endsWith('/drugs.json')) {
      body = {
        'drugGroup': {
          'conceptGroup': [
            {
              'tty': 'SBD',
              'conceptProperties': [
                for (var index = 0; index < productNames.length; index++)
                  {
                    'rxcui': '${123 + index}',
                    'tty': 'SBD',
                    'name': productNames[index],
                    'suppress': 'N',
                  },
              ],
            },
          ],
        },
      };
    } else if (options.uri.path.endsWith('/version.json')) {
      body = {'version': '2026-12'};
    } else if (options.uri.path.endsWith('/related.json')) {
      final type = options.queryParameters['tty'];
      final values = switch (type) {
        'IN' => [
          {'rxcui': '161', 'name': 'Acetaminophen'},
        ],
        'DF' => [
          {'rxcui': '9001', 'name': 'Oral Tablet'},
        ],
        'BN' => [
          {'rxcui': '9002', 'name': 'Sample Brand'},
        ],
        _ => <Map<String, String>>[],
      };
      body = {
        'relatedGroup': {
          'conceptGroup': [
            {'conceptProperties': values},
          ],
        },
      };
    } else {
      body = const {};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
