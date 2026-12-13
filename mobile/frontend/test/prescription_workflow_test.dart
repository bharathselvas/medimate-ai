import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:medimate_ai/core/database/app_database.dart';
import 'package:medimate_ai/features/medications/data/medication_repository.dart';
import 'package:medimate_ai/features/medications/data/schedule_repository.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_image_picker.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_image_storage.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_models.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_ocr_models.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_ocr_service.dart';
import 'package:medimate_ai/features/prescriptions/data/prescription_repository.dart';
import 'package:medimate_ai/features/prescriptions/presentation/prescription_history_screen.dart';
import 'package:medimate_ai/features/prescriptions/presentation/prescription_review_screen.dart';
import 'package:medimate_ai/features/prescriptions/presentation/prescription_scan_screen.dart';
import 'package:medimate_ai/features/prescriptions/providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory directory;
  late AppDatabase database;
  late PrescriptionRepository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('prescriptions-test-');
    database = await AppDatabase.open(
      factory: databaseFactoryFfi,
      databasePath: '${directory.path}/medimate.sqlite',
    );
    repository = _repository(database, directory);
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  testWidgets('image-picker permission denial is shown locally', (
    tester,
  ) async {
    final picker = _FakeImagePicker(
      null,
      error: PlatformException(code: 'camera_access_denied'),
    );
    final adapter = _NoRequestAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://fixture.test'))
      ..httpClientAdapter = adapter;
    await tester.pumpWidget(_scanApp(repository, picker, dio));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prescription-camera')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Camera access was denied'), findsOneWidget);
    expect(adapter.requestCount, 0);
    dio.close(force: true);
  });

  testWidgets('prescription OCR requires affirmative upload consent', (
    tester,
  ) async {
    final picker = _FakeImagePicker(
      PrescriptionImageFile(
        name: 'prescription.png',
        file: XFile.fromData(_pngBytes(), name: 'prescription.png'),
      ),
    );
    final adapter = _NoRequestAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://fixture.test'))
      ..httpClientAdapter = adapter;
    await tester.pumpWidget(_scanApp(repository, picker, dio));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('prescription-gallery')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prescription-gallery')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('prescription-save')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('prescription-save')));
    await tester.pumpAndSettle();

    expect(find.text('Send prescription image to Gemini?'), findsOneWidget);
    expect(
      find.textContaining('may contain your name and health information'),
      findsOneWidget,
    );
    expect(adapter.requestCount, 0);

    await tester.tap(find.text('Keep it on this device'));
    await tester.pumpAndSettle();

    expect(await tester.runAsync(() => repository.list()), isEmpty);
    expect(adapter.requestCount, 0);
    dio.close(force: true);
  });

  testWidgets('prescription history reads local records without HTTP', (
    tester,
  ) async {
    await tester.runAsync(() => _save(repository));
    final summaries = (await tester.runAsync(() => repository.list()))!;
    final adapter = _NoRequestAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://fixture.test'))
      ..httpClientAdapter = adapter;
    await tester.pumpWidget(_historyApp(summaries, dio));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('source.png'), findsOneWidget);
    expect(find.textContaining('OCR not run'), findsOneWidget);
    expect(adapter.requestCount, 0);
    dio.close(force: true);
  });

  test(
    'saves image, reads metadata and handles a missing image gracefully',
    () async {
      final record = await _save(repository);
      expect(record.status, 'pending_review');
      expect(record.extractionStatus, 'not_started');
      expect(record.imageAvailable, isTrue);
      expect(record.items, hasLength(1));
      expect(await repository.readImage(record.id), _pngBytes());
      expect((await repository.list()).single.originalFilename, 'source.png');
      final metadata = await repository.updateMetadata(
        record.id,
        doctorName: 'Dr Example',
        healthcareFacility: 'Community Clinic',
        prescriptionDate: DateTime(2026, 1, 2),
        notes: 'Review dosage with the prescriber.',
      );
      expect(metadata.doctorName, 'Dr Example');
      expect(metadata.healthcareFacility, 'Community Clinic');
      expect(metadata.prescriptionDate, DateTime(2026, 1, 2));
      expect(metadata.notes, 'Review dosage with the prescriber.');

      await File(record.imagePath!).delete();
      final missing = await repository.get(record.id);
      expect(missing.imageAvailable, isFalse);
      expect(missing.imagePath, isNull);
    },
  );

  test('supports prescription detail, search, archive and restore', () async {
    final record = await _save(repository);
    expect((await repository.list(search: 'SOURCE')).length, 1);
    expect((await repository.list(search: 'absent')), isEmpty);

    final archived = await repository.archive(record.id);
    expect(archived.archivedAt, isNotNull);
    expect(await repository.list(includeArchived: false), isEmpty);
    final restored = await repository.restore(record.id);
    expect(restored.archivedAt, isNull);
    expect((await repository.list(includeArchived: false)).length, 1);
  });

  test('deletes only unconfirmed local prescription records', () async {
    final pending = await _save(repository);
    final imageFile = File(pending.imagePath!);
    await repository.delete(pending.id);
    expect(await repository.list(), isEmpty);
    expect(await imageFile.exists(), isFalse);

    final confirmed = await _save(repository);
    await repository.reviewItem(
      confirmed.id,
      confirmed.items.single.id,
      values: _verifiedValues(name: 'Test medicine'),
    );
    await repository.confirm(confirmed.id);
    await expectLater(
      repository.delete(confirmed.id),
      throwsA(isA<Exception>()),
    );
    expect((await repository.get(confirmed.id)).status, 'confirmed');
  });

  test('manual review can be corrected before confirmation', () async {
    final record = await _save(repository);
    final item = record.items.single;
    final reviewed = await repository.reviewItem(
      record.id,
      item.id,
      values: _verifiedValues(name: 'First name'),
    );
    expect(reviewed.verificationStatus, 'verified');
    expect((await repository.get(record.id)).status, 'reviewed');

    final corrected = await repository.reviewItem(
      record.id,
      item.id,
      values: _verifiedValues(name: 'Corrected name'),
    );
    expect(corrected.medicineName, 'Corrected name');
    expect(corrected.userCorrected, isTrue);
  });

  test(
    'saves OCR items locally without confirming or inferring schedules',
    () async {
      final record = await _save(repository);
      await repository.beginExtraction(record.id);
      final extracted = await repository.saveExtractionResult(
        record.id,
        const PrescriptionExtraction(
          rawText: 'Medicine A 10 mg and Medicine B',
          doctorName: 'Dr Example',
          medicines: [
            PrescriptionMedicineExtraction(
              medicineName: 'Medicine A',
              strength: '10 mg',
              dosage: '1',
              dosageUnit: 'tablet',
              dosageForm: 'tablet',
              frequency: 'Once daily',
              ambiguousFields: [],
            ),
            PrescriptionMedicineExtraction(
              medicineName: 'Medicine B',
              ambiguousFields: ['dosage'],
            ),
          ],
        ),
      );

      expect(extracted.extractionStatus, 'completed');
      expect(extracted.extractedText, 'Medicine A 10 mg and Medicine B');
      expect(extracted.doctorName, 'Dr Example');
      expect(extracted.items, hasLength(2));
      expect(extracted.items.first.verificationStatus, 'needs_review');
      expect(extracted.items.first.dosageForm, 'tablet');
      expect(extracted.items.first.scheduleTime, isNull);
      expect(extracted.items[1].dosage, isNull);
      expect(extracted.items[1].ambiguousFields, contains('dosage'));
      expect(await (await database.database).query('medications'), isEmpty);
      expect(await (await database.database).query('schedules'), isEmpty);
    },
  );

  test(
    'OCR retry reuses record and preserves manual edits and metadata',
    () async {
      final record = await _save(repository);
      await repository.updateMetadata(
        record.id,
        doctorName: 'Manually entered doctor',
        healthcareFacility: null,
        prescriptionDate: null,
        notes: null,
      );
      await repository.beginExtraction(record.id);
      await repository.markExtractionFailed(record.id);
      await repository.beginExtraction(record.id);
      final firstExtraction = await repository.saveExtractionResult(
        record.id,
        const PrescriptionExtraction(
          rawText: 'First OCR',
          doctorName: 'OCR doctor',
          medicines: [PrescriptionMedicineExtraction(medicineName: 'Medicine')],
        ),
      );
      expect(firstExtraction.id, record.id);
      expect(firstExtraction.doctorName, 'Manually entered doctor');

      await expectLater(
        repository.beginExtraction(record.id),
        throwsA(isA<Exception>()),
      );
      final unchanged = await repository.get(record.id);
      expect(unchanged.items, hasLength(1));
      expect(unchanged.items.single.medicineName, 'Medicine');
      expect(unchanged.extractedText, 'First OCR');
    },
  );

  test(
    'failed OCR cannot overwrite manually entered medicine details',
    () async {
      final record = await _save(repository);
      await repository.beginExtraction(record.id);
      await repository.markExtractionFailed(record.id);
      final manual = await repository.reviewItem(
        record.id,
        record.items.single.id,
        values: {
          'medicine_name': 'Manually entered medicine',
          'verification_status': 'needs_review',
          'ambiguous_fields': <String>[],
        },
      );

      await expectLater(
        repository.beginExtraction(record.id),
        throwsA(isA<Exception>()),
      );
      final unchanged = await repository.get(record.id);
      expect(unchanged.items.single.id, manual.id);
      expect(unchanged.items.single.medicineName, 'Manually entered medicine');
      expect(unchanged.items.single.userCorrected, isTrue);
      expect(unchanged.extractionStatus, 'failed');
    },
  );

  test(
    'confirmation atomically links medication and explicit schedule',
    () async {
      final record = await _save(repository);
      await repository.reviewItem(
        record.id,
        record.items.single.id,
        values: _verifiedValues(name: 'Test medicine', withSchedule: true),
      );

      final confirmed = await repository.confirm(record.id);
      final medicationId = confirmed.items.single.medicationId;
      expect(confirmed.status, 'confirmed');
      expect(medicationId, isNotNull);
      expect(
        await (await database.database).query('medications'),
        hasLength(1),
      );
      expect(
        await (await database.database).query(
          'prescription_items',
          columns: ['medication_id'],
          where: 'prescription_id = ?',
          whereArgs: [record.id],
        ),
        [
          {'medication_id': medicationId},
        ],
      );
      final schedules = await (await database.database).query(
        'schedules',
        where: 'medication_id = ?',
        whereArgs: [medicationId],
      );
      expect(schedules, hasLength(1));
    },
  );

  test(
    'repeated confirmation does not duplicate medication or schedule',
    () async {
      final record = await _save(repository);
      await repository.reviewItem(
        record.id,
        record.items.single.id,
        values: _verifiedValues(name: 'Test medicine', withSchedule: true),
      );
      final first = await repository.confirm(record.id);
      final second = await repository.confirm(record.id);
      expect(second.items.single.medicationId, first.items.single.medicationId);
      expect(
        await (await database.database).query('medications'),
        hasLength(1),
      );
      expect(await (await database.database).query('schedules'), hasLength(1));
    },
  );

  test(
    'confirmation failure rolls back medication and prescription changes',
    () async {
      final record = await _save(repository);
      await repository.reviewItem(
        record.id,
        record.items.single.id,
        values: _verifiedValues(
          name: 'Test medicine',
          withSchedule: true,
          dose: null,
          unit: null,
        ),
      );
      await expectLater(repository.confirm(record.id), throwsException);

      expect(await (await database.database).query('medications'), isEmpty);
      final unchanged = await repository.get(record.id);
      expect(unchanged.status, 'reviewed');
      expect(unchanged.items.single.medicationId, isNull);
    },
  );

  test('cannot confirm before every item is reviewed', () async {
    final record = await _save(repository);
    await expectLater(repository.confirm(record.id), throwsA(isA<Exception>()));
    expect(await (await database.database).query('medications'), isEmpty);
  });

  test(
    'prescription tables migrate from schema version four without data loss',
    () async {
      final oldPath = '${directory.path}/schema-four.sqlite';
      final oldDatabase = await databaseFactoryFfi.openDatabase(
        oldPath,
        options: OpenDatabaseOptions(
          version: 4,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE profile (
              id INTEGER PRIMARY KEY,
              full_name TEXT
            )
          ''');
            await db.insert('profile', {'id': 1, 'full_name': 'Existing user'});
            await db.execute('''
            CREATE TABLE medications (
              id INTEGER PRIMARY KEY,
              medicine_name TEXT NOT NULL
            )
          ''');
            await db.insert('medications', {
              'id': 17,
              'medicine_name': 'Existing medicine',
            });
          },
        ),
      );
      await oldDatabase.close();

      final upgraded = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: oldPath,
      );
      addTearDown(upgraded.close);
      final db = await upgraded.database;
      expect(await db.getVersion(), appDatabaseVersion);
      expect((await db.query('profile')).single['full_name'], 'Existing user');
      expect(
        (await db.query('medications')).single['medicine_name'],
        'Existing medicine',
      );
      expect(await db.query('prescriptions'), isEmpty);
      expect(await db.query('prescription_items'), isEmpty);
    },
  );

  test(
    'schema v5 migration adds OCR columns without losing prescription data',
    () async {
      final oldPath = '${directory.path}/schema-five.sqlite';
      final oldDatabase = await databaseFactoryFfi.openDatabase(
        oldPath,
        options: OpenDatabaseOptions(
          version: 5,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE prescriptions (
              id INTEGER PRIMARY KEY,
              image_path TEXT NOT NULL,
              original_filename TEXT NOT NULL,
              status TEXT NOT NULL,
              extraction_status TEXT NOT NULL
            )
          ''');
            await db.execute('''
            CREATE TABLE medications (
              id INTEGER PRIMARY KEY,
              medicine_name TEXT NOT NULL
            )
          ''');
            await db.execute('''
            CREATE TABLE prescription_items (
              id INTEGER PRIMARY KEY,
              medicine_name TEXT
            )
          ''');
            await db.insert('prescriptions', {
              'id': 42,
              'image_path': 'local/42.png',
              'original_filename': 'legacy.png',
              'status': 'pending_review',
              'extraction_status': 'not_started',
            });
            await db.insert('medications', {
              'id': 17,
              'medicine_name': 'Existing medicine',
            });
            await db.insert('prescription_items', {
              'id': 8,
              'medicine_name': 'Existing item',
            });
          },
        ),
      );
      await oldDatabase.close();

      final upgraded = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: oldPath,
      );
      addTearDown(upgraded.close);
      final db = await upgraded.database;
      expect(await db.getVersion(), appDatabaseVersion);
      expect(
        (await db.query('prescriptions')).single['metadata_user_corrected'],
        0,
      );
      expect(
        (await db.query('medications')).single['medicine_name'],
        'Existing medicine',
      );
      expect(
        (await db.query('prescription_items')).single['medicine_name'],
        'Existing item',
      );
      expect(
        (await db.query('prescriptions')).single['original_filename'],
        'legacy.png',
      );
    },
  );

  test(
    'schema v9 migration adds expanded OCR fields without data loss',
    () async {
      final oldPath = '${directory.path}/schema-nine.sqlite';
      final oldDatabase = await databaseFactoryFfi.openDatabase(
        oldPath,
        options: OpenDatabaseOptions(
          version: 9,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE prescription_items (
              id INTEGER PRIMARY KEY,
              medicine_name TEXT
            )
          ''');
            await db.insert('prescription_items', {
              'id': 8,
              'medicine_name': 'Legacy medicine',
            });
          },
        ),
      );
      await oldDatabase.close();

      final upgraded = await AppDatabase.open(
        factory: databaseFactoryFfi,
        databasePath: oldPath,
      );
      addTearDown(upgraded.close);
      final db = await upgraded.database;
      expect(await db.getVersion(), appDatabaseVersion);
      final columns = (await db.rawQuery(
        'PRAGMA table_info(prescription_items)',
      )).map((row) => row['name']).toSet();
      expect(
        columns,
        containsAll([
          'brand_name',
          'duration_text',
          'timing',
          'food_instructions',
          'route_text',
          'source_text',
        ]),
      );
      expect(
        (await db.query('prescription_items')).single['medicine_name'],
        'Legacy medicine',
      );
    },
  );

  test('mocked OCR persists extraction without confirming it', () async {
    final adapter = _GeminiResponseAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final ocrService = PrescriptionOcrService(
      dio: dio,
      apiKey: 'test-key-not-a-real-secret',
      model: 'gemini-test',
    );
    final saved = await _save(repository);
    await repository.beginExtraction(saved.id);
    final image = await repository.readImage(saved.id);
    final extraction = await ocrService.extract(image);
    final record = await repository.saveExtractionResult(saved.id, extraction);

    expect(record.extractionStatus, 'completed');
    expect(record.status, 'pending_review');
    expect(record.items.single.medicineName, 'Test medicine');
    expect(record.items.single.verificationStatus, 'needs_review');
    expect(await (await database.database).query('medications'), isEmpty);
    expect(await (await database.database).query('schedules'), isEmpty);
    expect(adapter.requestCount, 1);
    dio.close(force: true);
  });
}

PrescriptionRepository _repository(AppDatabase database, Directory directory) {
  final dbFuture = Future.value(database);
  return PrescriptionRepository(
    dbFuture,
    medications: MedicationRepository(dbFuture),
    schedules: ScheduleRepository(dbFuture),
    imageStorage: AppPrivatePrescriptionImageStorage(
      dbFuture,
      directory: Directory('${directory.path}/private-images'),
    ),
  );
}

Future<PrescriptionRecord> _save(PrescriptionRepository repository) =>
    repository.save(bytes: _pngBytes(), filename: 'source.png');

Map<String, dynamic> _verifiedValues({
  required String name,
  bool withSchedule = false,
  String? dose = '1',
  String? unit = 'tablet',
}) => {
  'medicine_name': name,
  'dosage': dose,
  'dosage_unit': unit,
  'route': 'oral',
  'frequency': 'Once daily',
  'verification_status': 'verified',
  'ambiguous_fields': <String>[],
  if (withSchedule) 'schedule_time': '08:00',
  if (withSchedule) 'schedule_days': ['monday', 'wednesday'],
};

Widget _scanApp(
  PrescriptionRepository repository,
  _FakeImagePicker picker,
  Dio dio,
) {
  final router = GoRouter(
    initialLocation: '/prescriptions/scan',
    routes: [
      GoRoute(
        path: '/prescriptions/scan',
        builder: (_, _) => const PrescriptionScanScreen(),
      ),
      GoRoute(
        path: '/prescriptions/:id/review',
        builder: (_, state) => PrescriptionReviewScreen(
          prescriptionId: int.parse(state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: '/prescriptions',
        builder: (_, _) => const PrescriptionHistoryScreen(),
      ),
      GoRoute(path: '/medicines', builder: (_, _) => const SizedBox()),
    ],
  );
  return ProviderScope(
    overrides: [
      prescriptionRepositoryProvider.overrideWithValue(repository),
      prescriptionImagePickerProvider.overrideWithValue(picker),
      prescriptionOcrServiceProvider.overrideWithValue(
        PrescriptionOcrService(
          dio: dio,
          apiKey: 'test-key-not-a-real-secret',
          model: 'gemini-test',
        ),
      ),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

Widget _historyApp(List<PrescriptionSummary> summaries, Dio dio) =>
    ProviderScope(
      overrides: [
        prescriptionHistoryProvider.overrideWith((ref) async => summaries),
      ],
      child: const MaterialApp(home: PrescriptionHistoryScreen()),
    );

Uint8List _pngBytes() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4////fwAJ+wP9KobjigAAAABJRU5ErkJggg==',
);

class _FakeImagePicker implements PrescriptionImagePicker {
  _FakeImagePicker(this.result, {this.error});

  final PrescriptionImageFile? result;
  final PlatformException? error;
  final List<PrescriptionImageSource> calls = [];

  @override
  Future<PrescriptionImageFile?> pick(PrescriptionImageSource source) async {
    calls.add(source);
    if (error case final pickerError?) throw pickerError;
    return result;
  }
}

class _NoRequestAdapter implements HttpClientAdapter {
  int requestCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    throw StateError(
      'Unexpected HTTP request: ${options.method} ${options.path}',
    );
  }

  @override
  void close({bool force = false}) {}
}

class _GeminiResponseAdapter implements HttpClientAdapter {
  int requestCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    return ResponseBody.fromString(
      jsonEncode({
        'candidates': [
          {
            'finishReason': 'STOP',
            'content': {
              'parts': [
                {
                  'text': jsonEncode({
                    'raw_text': 'Test medicine',
                    'medicines': [
                      {
                        'medicine_name': 'Test medicine',
                        'ambiguous_fields': <String>[],
                      },
                    ],
                  }),
                },
              ],
            },
          },
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
