import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../medications/data/medication_repository.dart';
import '../../medications/data/schedule_repository.dart';
import 'prescription_errors.dart';
import 'prescription_image_storage.dart';
import 'prescription_image_preparer.dart';
import 'prescription_models.dart';
import 'prescription_ocr_errors.dart';
import 'prescription_ocr_models.dart';

const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];
const _itemFields = {
  'medicine_name',
  'brand_name',
  'generic_name',
  'active_ingredients',
  'strength',
  'dosage',
  'dosage_unit',
  'dosage_form',
  'route',
  'frequency',
  'duration_days',
  'duration_text',
  'timing',
  'food_instructions',
  'route_text',
  'instructions',
  'source_text',
  'verification_status',
  'ambiguous_fields',
  'schedule_time',
  'schedule_days',
};

class PrescriptionRepository {
  PrescriptionRepository(
    this._database, {
    required this.medications,
    required this.schedules,
    PrescriptionImageStorage? imageStorage,
  }) : _images = imageStorage ?? AppPrivatePrescriptionImageStorage(_database);

  final Future<AppDatabase> _database;
  final MedicationRepository medications;
  final ScheduleRepository schedules;
  final PrescriptionImageStorage _images;

  Future<PrescriptionRecord> save({
    required Uint8List bytes,
    required String filename,
  }) async {
    if (bytes.isEmpty || bytes.length > maxPrescriptionImageBytes) {
      _invalid('Choose an image larger than 0 bytes and no larger than 25 MB.');
    }
    final normalizedFilename = filename.trim();
    if (normalizedFilename.isEmpty || normalizedFilename.length > 255) {
      _invalid('The prescription filename must use 1 to 255 characters.');
    }

    final relativePath = await _images.save(bytes);
    final database = await _database;
    final now = _timestamp();
    late final int id;
    try {
      id = await database.transaction((transaction) async {
        final prescriptionId = await transaction.insert('prescriptions', {
          'image_path': relativePath,
          'original_filename': normalizedFilename,
          'status': 'pending_review',
          'extraction_status': 'not_started',
          'uploaded_at': now,
          'updated_at': now,
        });
        await transaction.insert('prescription_items', {
          'prescription_id': prescriptionId,
          'verification_status': 'needs_review',
          'created_at': now,
          'updated_at': now,
        });
        return prescriptionId;
      });
    } on Exception catch (error, stackTrace) {
      await _images.delete(relativePath);
      Error.throwWithStackTrace(error, stackTrace);
    }
    return get(id);
  }

  Future<Uint8List> readImage(int prescriptionId) async {
    final record = await get(prescriptionId);
    final imagePath = record.imagePath;
    if (!record.imageAvailable || imagePath == null) {
      throw const PrescriptionRepositoryException(
        PrescriptionRepositoryError.unavailableImage,
        'The saved prescription image is missing. Choose a new image to retry OCR.',
      );
    }
    try {
      final bytes = await File(imagePath).readAsBytes();
      if (bytes.isEmpty || bytes.length > maxPrescriptionImageBytes) {
        throw const PrescriptionRepositoryException(
          PrescriptionRepositoryError.unavailableImage,
          'The saved prescription image is unreadable or larger than 25 MB.',
        );
      }
      return bytes;
    } on PrescriptionRepositoryException {
      rethrow;
    } on FileSystemException {
      throw const PrescriptionRepositoryException(
        PrescriptionRepositoryError.unavailableImage,
        'The saved prescription image could not be read. Choose a new image to retry OCR.',
      );
    }
  }

  Future<List<PrescriptionSummary>> list({
    bool includeArchived = true,
    String? search,
    String? status,
  }) async {
    final database = await _database;
    final terms = <String>[];
    final arguments = <Object?>[];
    if (!includeArchived) terms.add('p.archived_at IS NULL');
    final normalizedSearch = search?.trim();
    if (normalizedSearch != null && normalizedSearch.isNotEmpty) {
      terms.add('instr(lower(p.original_filename), lower(?)) > 0');
      arguments.add(normalizedSearch);
    }
    if (status != null) {
      if (!{
        'pending_review',
        'reviewed',
        'confirmed',
        'rejected',
      }.contains(status)) {
        _invalid('Choose a valid prescription status filter.');
      }
      terms.add('p.status = ?');
      arguments.add(status);
    }
    final rows = await (await database.database).rawQuery('''
      SELECT p.*, COUNT(i.id) AS item_count
      FROM prescriptions p
      LEFT JOIN prescription_items i ON i.prescription_id = p.id
      ${terms.isEmpty ? '' : 'WHERE ${terms.join(' AND ')}'}
      GROUP BY p.id
      ORDER BY p.uploaded_at DESC, p.id DESC
    ''', arguments);
    return rows.map(_summaryFromRow).toList();
  }

  Future<PrescriptionRecord> get(int prescriptionId) async {
    final database = await _database;
    final db = await database.database;
    final rows = await db.query(
      'prescriptions',
      where: 'id = ?',
      whereArgs: [prescriptionId],
      limit: 1,
    );
    if (rows.isEmpty) _notFound();
    final itemRows = await db.query(
      'prescription_items',
      where: 'prescription_id = ?',
      whereArgs: [prescriptionId],
      orderBy: 'id',
    );
    final row = rows.single;
    final storedPath = row['image_path']! as String;
    final imagePath = await _images.resolve(storedPath);
    return PrescriptionRecord(
      id: row['id']! as int,
      status: row['status']! as String,
      extractionStatus: row['extraction_status']! as String,
      originalFilename: row['original_filename']! as String,
      imagePath: imagePath,
      imageAvailable: imagePath != null,
      extractedText: row['extracted_text'] as String?,
      uploadedAt: _dateTime(row['uploaded_at'] as String?),
      processedAt: _dateTime(row['processed_at'] as String?),
      updatedAt: _dateTime(row['updated_at'] as String?),
      archivedAt: _dateTime(row['archived_at'] as String?),
      doctorName: row['doctor_name'] as String?,
      prescriptionDate: _date(row['prescription_date'] as String?),
      healthcareFacility: row['healthcare_facility'] as String?,
      notes: row['notes'] as String?,
      ambiguousFields: _jsonStrings(row['ambiguous_fields'] as String?),
      items: itemRows.map(_itemFromRow).toList(),
    );
  }

  Future<PrescriptionItem> reviewItem(
    int prescriptionId,
    int itemId, {
    required Map<String, dynamic> values,
  }) async {
    if (values.keys.any((key) => !_itemFields.contains(key))) {
      _invalid('The reviewed medicine contains unsupported fields.');
    }
    final normalized = _normalizeItem(values);
    final database = await _database;
    await database.transaction((transaction) async {
      final prescription = await _prescriptionInTransaction(
        transaction,
        prescriptionId,
      );
      if (prescription['status'] == 'confirmed' ||
          prescription['status'] == 'rejected') {
        _invalidState();
      }
      final items = await transaction.query(
        'prescription_items',
        where: 'id = ? AND prescription_id = ?',
        whereArgs: [itemId, prescriptionId],
        limit: 1,
      );
      if (items.isEmpty) _notFound();
      if (items.single['medication_id'] != null) _confirmed();
      await transaction.update(
        'prescription_items',
        {...normalized, 'user_corrected': 1, 'updated_at': _timestamp()},
        where: 'id = ?',
        whereArgs: [itemId],
      );
      await _refreshReviewStatus(transaction, prescriptionId);
    });
    final updated = await get(prescriptionId);
    return updated.items.singleWhere((item) => item.id == itemId);
  }

  Future<int> addItem(int prescriptionId) async {
    final database = await _database;
    return database.transaction((transaction) async {
      final prescription = await _prescriptionInTransaction(
        transaction,
        prescriptionId,
      );
      if (prescription['status'] == 'confirmed' ||
          prescription['status'] == 'rejected') {
        _invalidState();
      }
      final now = _timestamp();
      final id = await transaction.insert('prescription_items', {
        'prescription_id': prescriptionId,
        'verification_status': 'needs_review',
        'created_at': now,
        'updated_at': now,
      });
      await transaction.update(
        'prescriptions',
        {'status': 'pending_review', 'updated_at': now},
        where: 'id = ?',
        whereArgs: [prescriptionId],
      );
      return id;
    });
  }

  Future<void> beginExtraction(int prescriptionId) async {
    final database = await _database;
    await database.transaction((transaction) async {
      final prescription = await _prescriptionInTransaction(
        transaction,
        prescriptionId,
      );
      if (prescription['status'] != 'pending_review' ||
          prescription['archived_at'] != null) {
        _invalidState();
      }
      if (prescription['extraction_status'] == 'completed') {
        throw const PrescriptionOcrException(
          PrescriptionOcrError.extractionComplete,
          'OCR is already complete. Review or edit the extracted items instead.',
        );
      }
      final items = await transaction.query(
        'prescription_items',
        where: 'prescription_id = ?',
        whereArgs: [prescriptionId],
      );
      if (items.any(_hasManualItemData)) {
        throw const PrescriptionOcrException(
          PrescriptionOcrError.manualDataPresent,
          'OCR retry was stopped because medicine details were manually edited. Your edits were kept.',
        );
      }
      await transaction.update(
        'prescriptions',
        {
          'extraction_status': 'pending',
          'processed_at': null,
          'updated_at': _timestamp(),
        },
        where: 'id = ?',
        whereArgs: [prescriptionId],
      );
    });
  }

  Future<void> markExtractionFailed(int prescriptionId) async {
    final database = await _database;
    await (await database.database).update(
      'prescriptions',
      {
        'extraction_status': 'failed',
        'processed_at': _timestamp(),
        'updated_at': _timestamp(),
      },
      where: "id = ? AND extraction_status = 'pending'",
      whereArgs: [prescriptionId],
    );
  }

  Future<PrescriptionRecord> saveExtractionResult(
    int prescriptionId,
    PrescriptionExtraction extraction,
  ) async {
    final database = await _database;
    await database.transaction((transaction) async {
      final prescription = await _prescriptionInTransaction(
        transaction,
        prescriptionId,
      );
      if (prescription['status'] != 'pending_review' ||
          prescription['extraction_status'] != 'pending' ||
          prescription['archived_at'] != null) {
        _invalidState();
      }
      final items = await transaction.query(
        'prescription_items',
        where: 'prescription_id = ?',
        whereArgs: [prescriptionId],
      );
      if (items.any(_hasManualItemData)) {
        throw const PrescriptionOcrException(
          PrescriptionOcrError.manualDataPresent,
          'OCR results were not saved because medicine details were manually edited. Your edits were kept.',
        );
      }
      await transaction.delete(
        'prescription_items',
        where: 'prescription_id = ?',
        whereArgs: [prescriptionId],
      );
      for (final medicine in extraction.medicines) {
        final values = medicine.toDatabaseValues();
        await transaction.insert('prescription_items', {
          'prescription_id': prescriptionId,
          ...values.map((key, value) {
            if (key == 'active_ingredients' && value != null) {
              return MapEntry(key, jsonEncode(value));
            }
            if (key == 'ambiguous_fields') {
              return MapEntry(key, jsonEncode(value));
            }
            return MapEntry(key, value);
          }),
          'user_corrected': 0,
          'created_at': _timestamp(),
          'updated_at': _timestamp(),
        });
      }
      final metadataWasEdited = prescription['metadata_user_corrected'] == 1;
      final prescriptionDate = extraction.prescriptionDate;
      final ambiguousFields = metadataWasEdited
          ? prescription['ambiguous_fields']
          : jsonEncode(extraction.ambiguousFields);
      final now = _timestamp();
      await transaction.update(
        'prescriptions',
        {
          'extracted_text': extraction.rawText,
          'doctor_name': metadataWasEdited
              ? prescription['doctor_name']
              : extraction.doctorName,
          'prescription_date': metadataWasEdited
              ? prescription['prescription_date']
              : prescriptionDate == null
              ? null
              : _dateOnly(prescriptionDate),
          'healthcare_facility': metadataWasEdited
              ? prescription['healthcare_facility']
              : extraction.healthcareFacility,
          'ambiguous_fields': ambiguousFields,
          'extraction_status': 'completed',
          'status': 'pending_review',
          'processed_at': now,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [prescriptionId],
      );
    });
    return get(prescriptionId);
  }

  Future<PrescriptionRecord> updateMetadata(
    int prescriptionId, {
    required String? doctorName,
    required String? healthcareFacility,
    required DateTime? prescriptionDate,
    required String? notes,
  }) async {
    final values = {
      'doctor_name': _optionalText(doctorName, 'Doctor name', maxLength: 200),
      'healthcare_facility': _optionalText(
        healthcareFacility,
        'Healthcare facility',
        maxLength: 200,
      ),
      'prescription_date': _dateInput(prescriptionDate),
      'notes': _optionalText(notes, 'Notes', maxLength: 5000),
    };
    final database = await _database;
    await database.transaction((transaction) async {
      final prescription = await _prescriptionInTransaction(
        transaction,
        prescriptionId,
      );
      if (prescription['status'] == 'confirmed' ||
          prescription['status'] == 'rejected') {
        _invalidState();
      }
      await transaction.update(
        'prescriptions',
        {...values, 'metadata_user_corrected': 1, 'updated_at': _timestamp()},
        where: 'id = ?',
        whereArgs: [prescriptionId],
      );
    });
    return get(prescriptionId);
  }

  Future<PrescriptionRecord> confirm(int prescriptionId) async {
    final database = await _database;
    await database.transaction((transaction) async {
      final prescription = await _prescriptionInTransaction(
        transaction,
        prescriptionId,
      );
      final status = prescription['status'] as String;
      if (status == 'confirmed') return;
      if (status == 'rejected' || prescription['archived_at'] != null) {
        _invalidState();
      }
      final rows = await transaction.query(
        'prescription_items',
        where: 'prescription_id = ?',
        whereArgs: [prescriptionId],
        orderBy: 'id',
      );
      if (rows.isEmpty ||
          rows.any((item) => item['verification_status'] == 'needs_review') ||
          !rows.any((item) => item['verification_status'] == 'verified')) {
        _incompleteReview();
      }

      for (final item in rows) {
        if (item['verification_status'] == 'rejected') continue;
        if (item['medication_id'] != null) continue;
        final medicationId = await medications.createInTransaction(
          transaction,
          _medicationValues(item),
        );
        final scheduleTime = item['schedule_time'] as String?;
        final scheduleDays = item['schedule_days'] as int?;
        if (scheduleTime != null && scheduleDays != null) {
          await schedules.createInTransaction(
            transaction,
            medicationId,
            _scheduleValues(item, scheduleTime, scheduleDays),
          );
        }
        await transaction.update(
          'prescription_items',
          {'medication_id': medicationId, 'updated_at': _timestamp()},
          where: 'id = ?',
          whereArgs: [item['id']],
        );
      }
      await transaction.update(
        'prescriptions',
        {
          'status': 'confirmed',
          'processed_at': _timestamp(),
          'updated_at': _timestamp(),
        },
        where: 'id = ?',
        whereArgs: [prescriptionId],
      );
    });
    return get(prescriptionId);
  }

  Future<PrescriptionRecord> reject(int prescriptionId) async {
    final database = await _database;
    await database.transaction((transaction) async {
      final prescription = await _prescriptionInTransaction(
        transaction,
        prescriptionId,
      );
      if (prescription['status'] == 'confirmed') _confirmed();
      if (prescription['status'] == 'rejected') return;
      final now = _timestamp();
      await transaction.update(
        'prescriptions',
        {'status': 'rejected', 'updated_at': now},
        where: 'id = ?',
        whereArgs: [prescriptionId],
      );
      await transaction.update(
        'prescription_items',
        {'verification_status': 'rejected', 'updated_at': now},
        where: 'prescription_id = ? AND medication_id IS NULL',
        whereArgs: [prescriptionId],
      );
    });
    return get(prescriptionId);
  }

  Future<PrescriptionRecord> archive(int prescriptionId) async {
    return _setArchived(prescriptionId, archived: true);
  }

  Future<PrescriptionRecord> restore(int prescriptionId) async {
    return _setArchived(prescriptionId, archived: false);
  }

  Future<PrescriptionRecord> _setArchived(
    int prescriptionId, {
    required bool archived,
  }) async {
    final database = await _database;
    final changed = await (await database.database).update(
      'prescriptions',
      {
        'archived_at': archived ? _timestamp() : null,
        'updated_at': _timestamp(),
      },
      where: 'id = ?',
      whereArgs: [prescriptionId],
    );
    if (changed == 0) _notFound();
    return get(prescriptionId);
  }

  Future<void> delete(int prescriptionId) async {
    final database = await _database;
    final db = await database.database;
    final rows = await db.query(
      'prescriptions',
      columns: ['image_path'],
      where: 'id = ?',
      whereArgs: [prescriptionId],
      limit: 1,
    );
    if (rows.isEmpty) _notFound();
    final linked = await db.query(
      'prescription_items',
      columns: ['id'],
      where: 'prescription_id = ? AND medication_id IS NOT NULL',
      whereArgs: [prescriptionId],
      limit: 1,
    );
    if (linked.isNotEmpty) _confirmed();
    await db.delete(
      'prescriptions',
      where: 'id = ?',
      whereArgs: [prescriptionId],
    );
    await _images.delete(rows.single['image_path']! as String);
  }

  Future<Map<String, Object?>> _prescriptionInTransaction(
    Transaction transaction,
    int prescriptionId,
  ) async {
    final rows = await transaction.query(
      'prescriptions',
      where: 'id = ?',
      whereArgs: [prescriptionId],
      limit: 1,
    );
    if (rows.isEmpty) _notFound();
    return rows.single;
  }

  Future<void> _refreshReviewStatus(
    Transaction transaction,
    int prescriptionId,
  ) async {
    final rows = await transaction.query(
      'prescription_items',
      columns: ['verification_status'],
      where: 'prescription_id = ?',
      whereArgs: [prescriptionId],
    );
    final reviewed =
        rows.isNotEmpty &&
        rows.every((row) => row['verification_status'] != 'needs_review');
    await transaction.update(
      'prescriptions',
      {
        'status': reviewed ? 'reviewed' : 'pending_review',
        'updated_at': _timestamp(),
      },
      where: 'id = ?',
      whereArgs: [prescriptionId],
    );
  }

  static Map<String, Object?> _normalizeItem(Map<String, dynamic> values) {
    final result = <String, Object?>{};
    const textFieldLimits = {
      'medicine_name': 200,
      'brand_name': 200,
      'generic_name': 200,
      'strength': 100,
      'dosage': 200,
      'dosage_unit': 100,
      'dosage_form': 100,
      'route': 32,
      'route_text': 100,
      'frequency': 200,
      'duration_text': 200,
      'timing': 500,
      'food_instructions': 500,
      'instructions': 5000,
      'source_text': 2000,
    };
    for (final entry in textFieldLimits.entries) {
      final key = entry.key;
      if (values.containsKey(key)) {
        final value = values[key];
        if (value != null && value is! String) {
          _invalid('Prescription medicine fields must be text.');
        }
        final text = (value as String?)?.trim();
        if (text != null && text.length > entry.value) {
          _invalid(
            'Prescription $key must be no longer than ${entry.value} characters.',
          );
        }
        result[key] = text == null || text.isEmpty ? null : text;
      }
    }
    if (values.containsKey('active_ingredients')) {
      final ingredients = values['active_ingredients'];
      if (ingredients != null && ingredients is! List) {
        _invalid('Active ingredients must be a list.');
      }
      result['active_ingredients'] = ingredients == null
          ? null
          : jsonEncode(
              ingredients
                  .map(
                    (item) =>
                        item is PrescriptionIngredient ? item.toJson() : item,
                  )
                  .toList(),
            );
    }
    if (values.containsKey('duration_days')) {
      final duration = values['duration_days'];
      if (duration != null &&
          (duration is! int || duration < 1 || duration > 3650)) {
        _invalid('Duration must be between 1 and 3650 days.');
      }
      result['duration_days'] = duration;
    }
    if (values.containsKey('verification_status')) {
      final verification = values['verification_status'];
      if (verification is! String ||
          !{'needs_review', 'verified', 'rejected'}.contains(verification)) {
        _invalid('Choose a valid medicine review status.');
      }
      if (verification == 'verified') {
        final name = values['medicine_name'];
        if (name is! String || name.trim().isEmpty) {
          _invalid('Enter a medicine name before verifying this item.');
        }
      }
      result['verification_status'] = verification;
    }
    if (values.containsKey('ambiguous_fields')) {
      final fields = values['ambiguous_fields'];
      if (fields is! List || fields.any((field) => field is! String)) {
        _invalid('Uncertain fields must be a list of field names.');
      }
      result['ambiguous_fields'] = jsonEncode(fields);
    }
    if (values.containsKey('schedule_time') ||
        values.containsKey('schedule_days')) {
      final time = values['schedule_time'];
      final days = values['schedule_days'];
      if ((time == null) != (days == null)) {
        _invalid('A schedule requires both a time and selected weekdays.');
      }
      if (time != null) {
        if (time is! String || !_validTime(time)) {
          _invalid('Enter a valid daily schedule time.');
        }
        if (days is! List ||
            days.isEmpty ||
            days.any((day) => day is! String || !_weekdays.contains(day)) ||
            days.toSet().length != days.length) {
          _invalid('Choose one or more valid schedule weekdays.');
        }
        result['schedule_time'] = '${time.substring(0, 5)}:00';
        result['schedule_days'] = _weekdayMask(days.cast<String>());
      } else {
        result['schedule_time'] = null;
        result['schedule_days'] = null;
      }
    }
    return result;
  }

  static Map<String, dynamic> _medicationValues(Map<String, Object?> item) {
    final name = item['medicine_name'];
    if (name is! String || name.trim().isEmpty) {
      _invalid('Every verified medicine needs a name before confirmation.');
    }
    return {
      'medicine_name': name,
      'generic_name': item['generic_name'],
      'active_ingredients': item['active_ingredients'] == null
          ? null
          : jsonDecode(item['active_ingredients']! as String),
      'strength': item['strength'],
      'dosage': _numericDosage(item['dosage']),
      'dosage_unit': item['dosage_unit'],
      'dosage_form': item['dosage_form'],
      'route': item['route'],
      'frequency': item['frequency'],
      'instructions': item['instructions'] ?? '',
    };
  }

  static Map<String, dynamic> _scheduleValues(
    Map<String, Object?> item,
    String time,
    int daysMask,
  ) {
    final now = DateTime.now();
    final startDate =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final duration = item['duration_days'] as int?;
    final end = duration == null ? null : now.add(Duration(days: duration - 1));
    final endDate = end == null
        ? null
        : '${end.year.toString().padLeft(4, '0')}-'
              '${end.month.toString().padLeft(2, '0')}-'
              '${end.day.toString().padLeft(2, '0')}';
    final dosage = item['dosage'];
    final unit = item['dosage_unit'];
    if (dosage == null || unit == null) {
      _invalid(
        'Add a dose amount and unit before creating the reviewed schedule.',
      );
    }
    return {
      'scheduled_time': time,
      'dose_quantity': dosage,
      'dose_unit': unit,
      'recurrence_days': [
        for (var index = 0; index < _weekdays.length; index++)
          if (daysMask & (1 << index) != 0) _weekdays[index],
      ],
      'start_date': startDate,
      'end_date': endDate,
      'is_active': true,
    };
  }

  static PrescriptionSummary _summaryFromRow(Map<String, Object?> row) =>
      PrescriptionSummary(
        id: row['id']! as int,
        originalFilename: row['original_filename']! as String,
        status: row['status']! as String,
        extractionStatus: row['extraction_status']! as String,
        uploadedAt: DateTime.parse(row['uploaded_at']! as String).toUtc(),
        processedAt: _dateTime(row['processed_at'] as String?),
        archivedAt: _dateTime(row['archived_at'] as String?),
        itemCount: row['item_count']! as int,
      );

  static PrescriptionItem _itemFromRow(Map<String, Object?> row) {
    final ingredientJson = row['active_ingredients'] as String?;
    final rawScheduleDays = row['schedule_days'] as int?;
    return PrescriptionItem(
      id: row['id']! as int,
      verificationStatus: row['verification_status']! as String,
      ambiguousFields: _jsonStrings(row['ambiguous_fields'] as String?),
      userCorrected: row['user_corrected'] == 1,
      medicineName: row['medicine_name'] as String?,
      brandName: row['brand_name'] as String?,
      genericName: row['generic_name'] as String?,
      activeIngredients: ingredientJson == null
          ? null
          : (jsonDecode(ingredientJson) as List<dynamic>)
                .map(
                  (item) => PrescriptionIngredient.fromJson(
                    item as Map<String, dynamic>,
                  ),
                )
                .toList(),
      strength: row['strength'] as String?,
      dosage: row['dosage'] as String?,
      dosageUnit: row['dosage_unit'] as String?,
      dosageForm: row['dosage_form'] as String?,
      route: row['route'] as String?,
      frequency: row['frequency'] as String?,
      durationDays: row['duration_days'] as int?,
      durationText: row['duration_text'] as String?,
      timing: row['timing'] as String?,
      foodInstructions: row['food_instructions'] as String?,
      routeText: row['route_text'] as String?,
      instructions: row['instructions'] as String?,
      sourceText: row['source_text'] as String?,
      extractionConfidence: (row['extraction_confidence'] as num?)?.toDouble(),
      medicationId: row['medication_id'] as int?,
      scheduleTime: row['schedule_time'] as String?,
      scheduleDays: rawScheduleDays == null
          ? null
          : [
              for (var index = 0; index < _weekdays.length; index++)
                if (rawScheduleDays & (1 << index) != 0) _weekdays[index],
            ],
    );
  }

  static List<String> _jsonStrings(String? value) => value == null
      ? const []
      : (jsonDecode(value) as List<dynamic>).cast<String>();

  static bool _hasManualItemData(Map<String, Object?> item) =>
      item['user_corrected'] == 1 ||
      item['medication_id'] != null ||
      [
        'medicine_name',
        'brand_name',
        'generic_name',
        'active_ingredients',
        'strength',
        'dosage',
        'dosage_unit',
        'dosage_form',
        'route',
        'frequency',
        'duration_days',
        'duration_text',
        'timing',
        'food_instructions',
        'route_text',
        'instructions',
        'source_text',
        'schedule_time',
        'schedule_days',
      ].any((field) => item[field] != null);

  static String _dateOnly(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static String? _numericDosage(Object? value) {
    if (value is! String) return null;
    final normalized = value.trim();
    return RegExp(r'^\d{1,7}(?:\.\d{1,3})?$').hasMatch(normalized) &&
            double.tryParse(normalized) != null &&
            double.parse(normalized) > 0
        ? normalized
        : null;
  }

  static int _weekdayMask(List<String> days) {
    var mask = 0;
    for (final day in days) {
      mask |= 1 << _weekdays.indexOf(day);
    }
    return mask;
  }

  static bool _validTime(String value) =>
      RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(value);

  static String? _optionalText(
    String? value,
    String label, {
    required int maxLength,
  }) {
    if (value == null || value.trim().isEmpty) return null;
    final normalized = value.trim();
    if (normalized.length > maxLength) {
      _invalid('$label must be no longer than $maxLength characters.');
    }
    return normalized;
  }

  static String? _dateInput(DateTime? value) {
    if (value == null) return null;
    final dateOnly = DateTime(value.year, value.month, value.day);
    if (dateOnly != value) {
      _invalid('Enter a valid prescription date.');
    }
    return '${dateOnly.year.toString().padLeft(4, '0')}-'
        '${dateOnly.month.toString().padLeft(2, '0')}-'
        '${dateOnly.day.toString().padLeft(2, '0')}';
  }

  static DateTime? _date(String? value) =>
      value == null ? null : DateTime.tryParse(value);

  static DateTime? _dateTime(String? value) =>
      value == null ? null : DateTime.tryParse(value)?.toUtc();

  static String _timestamp() => DateTime.now().toUtc().toIso8601String();

  static Never _invalid(String message) =>
      throw PrescriptionRepositoryException(
        PrescriptionRepositoryError.invalidInput,
        message,
      );

  static Never _notFound() => throw const PrescriptionRepositoryException(
    PrescriptionRepositoryError.notFound,
    'Prescription not found.',
  );

  static Never _invalidState() => throw const PrescriptionRepositoryException(
    PrescriptionRepositoryError.invalidState,
    'This prescription is no longer available for that action.',
  );

  static Never _incompleteReview() =>
      throw const PrescriptionRepositoryException(
        PrescriptionRepositoryError.incompleteReview,
        'Verify or reject every medicine and verify at least one before confirming.',
      );

  static Never _confirmed() => throw const PrescriptionRepositoryException(
    PrescriptionRepositoryError.confirmed,
    'A confirmed prescription cannot be deleted or changed.',
  );
}
