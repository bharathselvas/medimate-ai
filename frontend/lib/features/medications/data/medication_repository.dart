import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../home/data/dose_event.dart';
import '../../home/data/dose_event_cancellation.dart';
import 'medication.dart';
import 'medication_management_models.dart';
import 'medication_repository_exception.dart';

const medicationStatuses = {'active', 'paused', 'completed', 'discontinued'};

const _allowedFields = {
  'medicine_name',
  'generic_name',
  'active_ingredients',
  'strength',
  'dosage',
  'dosage_unit',
  'dosage_form',
  'route',
  'frequency',
  'instructions',
  'start_date',
  'end_date',
};

class MedicationRepository {
  const MedicationRepository(this._database);

  final Future<AppDatabase> _database;

  Future<List<Medication>> list({String? status, String? search}) async {
    if (status != null && !medicationStatuses.contains(status)) {
      _invalid('Choose a supported medication status.');
    }
    final database = await _database;
    final rows = await (await database.database).query(
      'medications',
      where: status == null ? null : 'status = ?',
      whereArgs: status == null ? null : [status],
      orderBy: 'id',
    );
    final items = rows.map(_fromRow).toList();
    final normalizedSearch = search?.trim().toLowerCase();
    if (normalizedSearch == null || normalizedSearch.isEmpty) return items;
    return items.where((medication) {
      return medication.name.toLowerCase().contains(normalizedSearch) ||
          (medication.genericName?.toLowerCase().contains(normalizedSearch) ??
              false);
    }).toList();
  }

  Future<Medication> get(int medicationId) async {
    final database = await _database;
    final rows = await (await database.database).query(
      'medications',
      where: 'id = ?',
      whereArgs: [medicationId],
      limit: 1,
    );
    if (rows.isEmpty) _notFound();
    return _fromRow(rows.single);
  }

  Future<Medication> create(Map<String, dynamic> values) async {
    final database = await _database;
    final id = await database.transaction(
      (transaction) => createInTransaction(transaction, values),
    );
    return get(id);
  }

  Future<int> createInTransaction(
    Transaction transaction,
    Map<String, dynamic> values,
  ) async {
    _validateFields(values, allowStatus: true);
    final fields = _normalize(values);
    final status = values['status'] ?? 'active';
    if (status is! String || !medicationStatuses.contains(status)) {
      throw const MedicationRepositoryException(
        MedicationRepositoryError.unsupportedStatus,
        'Choose a supported medication status.',
      );
    }

    final now = _timestamp();
    final discontinuedAt = status == 'discontinued' ? now : null;
    return transaction.insert('medications', {
      ...fields,
      'status': status,
      'created_at': now,
      'updated_at': now,
      'discontinued_at': discontinuedAt,
    });
  }

  Future<Medication> update(
    int medicationId,
    Map<String, dynamic> values,
  ) async {
    _validateFields(values, allowStatus: false);
    final database = await _database;
    final now = _timestamp();
    return database.transaction((transaction) async {
      final rows = await transaction.query(
        'medications',
        where: 'id = ?',
        whereArgs: [medicationId],
        limit: 1,
      );
      if (rows.isEmpty) _notFound();
      final current = _fromRow(rows.single);
      final fields = _normalize(values, existing: current);
      final dateBoundsChanged =
          _dateTextValue(fields['start_date']) !=
              _dateTextValue(current.startDate) ||
          _dateTextValue(fields['end_date']) != _dateTextValue(current.endDate);
      await transaction.update(
        'medications',
        {...fields, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [medicationId],
      );
      if (dateBoundsChanged) {
        await cancelFutureScheduledDoseEvents(
          transaction,
          medicationId: medicationId,
          recordedAt: now,
        );
      }
      final updated = await transaction.query(
        'medications',
        where: 'id = ?',
        whereArgs: [medicationId],
        limit: 1,
      );
      return _fromRow(updated.single);
    });
  }

  Future<Medication> changeStatus(int medicationId, String status) async {
    if (!medicationStatuses.contains(status)) {
      throw const MedicationRepositoryException(
        MedicationRepositoryError.unsupportedStatus,
        'Choose a supported medication status.',
      );
    }
    final database = await _database;
    final now = _timestamp();
    return database.transaction((transaction) async {
      final rows = await transaction.query(
        'medications',
        where: 'id = ?',
        whereArgs: [medicationId],
        limit: 1,
      );
      if (rows.isEmpty) _notFound();
      final current = _fromRow(rows.single);
      final discontinuedAt = status == 'discontinued'
          ? current.status == 'discontinued' && current.discontinuedAt != null
                ? current.discontinuedAt!.toUtc().toIso8601String()
                : now
          : null;
      await transaction.update(
        'medications',
        {
          'status': status,
          'discontinued_at': discontinuedAt,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [medicationId],
      );
      if (status != 'active') {
        await cancelFutureScheduledDoseEvents(
          transaction,
          medicationId: medicationId,
          recordedAt: now,
        );
      }
      final updated = await transaction.query(
        'medications',
        where: 'id = ?',
        whereArgs: [medicationId],
        limit: 1,
      );
      return _fromRow(updated.single);
    });
  }

  Future<void> delete(int medicationId) async {
    await get(medicationId);
    throw const MedicationRepositoryException(
      MedicationRepositoryError.deletionNotPermitted,
      'Medicines cannot be permanently deleted. Mark this medicine discontinued to preserve its history.',
    );
  }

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

  static Medication _fromRow(Map<String, Object?> row) {
    final ingredientsJson = row['active_ingredients'] as String?;
    final Object? ingredientsData = ingredientsJson == null
        ? null
        : jsonDecode(ingredientsJson);
    final ingredients = ingredientsData is List
        ? ingredientsData
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList()
        : null;
    return Medication(
      id: row['id']! as int,
      name: row['medicine_name']! as String,
      genericName: row['generic_name'] as String?,
      activeIngredients: ingredients,
      strength: row['strength'] as String?,
      dosage: _dosageText(row['dosage_milliunits'] as int?),
      dosageUnit: row['dosage_unit'] as String?,
      dosageForm: row['dosage_form'] as String?,
      route: row['route'] as String?,
      frequency: row['frequency'] as String?,
      instructions: row['instructions']! as String,
      startDate: _date(row['start_date'] as String?),
      endDate: _date(row['end_date'] as String?),
      status: row['status']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
      updatedAt: DateTime.parse(row['updated_at']! as String),
      discontinuedAt: _dateTime(row['discontinued_at'] as String?),
    );
  }

  static Map<String, Object?> _normalize(
    Map<String, dynamic> values, {
    Medication? existing,
  }) {
    final name = _requiredText(
      _value(values, 'medicine_name', existing?.name),
      'Medicine name',
      maxLength: 200,
    );
    final genericName = _optionalText(
      _value(values, 'generic_name', existing?.genericName),
      'Generic name',
      maxLength: 200,
    );
    final strength = _optionalText(
      _value(values, 'strength', existing?.strength),
      'Strength',
      maxLength: 100,
    );
    final dosageUnit = _optionalText(
      _value(values, 'dosage_unit', existing?.dosageUnit),
      'Dose unit',
      maxLength: 50,
    );
    final dosageForm = _optionalText(
      _value(values, 'dosage_form', existing?.dosageForm),
      'Dosage form',
      maxLength: 100,
    );
    final frequency = _optionalText(
      _value(values, 'frequency', existing?.frequency),
      'Frequency',
      maxLength: 200,
    );
    final rawRoute = _value(values, 'route', existing?.route);
    final route = rawRoute == null
        ? null
        : rawRoute is String
        ? rawRoute.trim().toLowerCase()
        : _invalid('Route must be text.');
    if (route != null &&
        !const {
          'oral',
          'topical',
          'inhalation',
          'injection',
          'other',
        }.contains(route)) {
      _invalid('Choose a supported medication route.');
    }

    final rawIngredients = _value(
      values,
      'active_ingredients',
      existing?.activeIngredients,
    );
    String? ingredientsJson;
    if (rawIngredients != null) {
      if (rawIngredients is! List || rawIngredients.length > 100) {
        _invalid('Medication ingredients must be a list of at most 100 items.');
      }
      final ingredients = <Map<String, dynamic>>[];
      for (final item in rawIngredients) {
        if (item is! Map || item.keys.any((key) => key is! String)) {
          _invalid('Each medication ingredient must be a named record.');
        }
        ingredients.add(Map<String, dynamic>.from(item));
      }
      try {
        ingredientsJson = jsonEncode(ingredients);
      } on JsonUnsupportedObjectError {
        _invalid('Medication ingredients contain unsupported values.');
      }
      if (ingredientsJson.length > 100000) {
        _invalid('Medication ingredient details are too large.');
      }
    }

    final rawInstructions = _value(
      values,
      'instructions',
      existing?.instructions ?? '',
    );
    if (rawInstructions is! String || rawInstructions.length > 5000) {
      _invalid('Instructions must be text using at most 5000 characters.');
    }
    final dosage = _dosageMilliunits(
      _value(values, 'dosage', existing?.dosage),
    );
    final startDate = _dateInput(
      _value(values, 'start_date', existing?.startDate),
      'Start date',
    );
    final endDate = _dateInput(
      _value(values, 'end_date', existing?.endDate),
      'End date',
    );
    if (startDate != null &&
        endDate != null &&
        endDate.compareTo(startDate) < 0) {
      _invalid('End date cannot be earlier than start date.');
    }

    return {
      'medicine_name': name,
      'generic_name': genericName,
      'active_ingredients': ingredientsJson,
      'strength': strength,
      'dosage_milliunits': dosage,
      'dosage_unit': dosageUnit,
      'dosage_form': dosageForm,
      'route': route,
      'frequency': frequency,
      'instructions': rawInstructions.trim(),
      'start_date': startDate,
      'end_date': endDate,
    };
  }

  static void _validateFields(
    Map<String, dynamic> values, {
    required bool allowStatus,
  }) {
    final permitted = allowStatus
        ? {..._allowedFields, 'status'}
        : _allowedFields;
    if (values.keys.any((key) => !permitted.contains(key))) {
      _invalid('The medication contains unsupported fields.');
    }
    if (!allowStatus && values.containsKey('status')) {
      _invalid('Change medication status using the status action.');
    }
    if (allowStatus &&
        values.containsKey('status') &&
        values['status'] is! String) {
      _invalid('Medication status must be text.');
    }
  }

  static Object? _value(
    Map<String, dynamic> values,
    String key,
    Object? existingValue,
  ) => values.containsKey(key) ? values[key] : existingValue;

  static String _requiredText(
    Object? value,
    String label, {
    required int maxLength,
  }) {
    if (value is! String) _invalid('$label must be text.');
    final normalized = value.trim();
    if (normalized.isEmpty || normalized.length > maxLength) {
      _invalid('$label must use 1 to $maxLength characters.');
    }
    return normalized;
  }

  static String? _optionalText(
    Object? value,
    String label, {
    required int maxLength,
  }) {
    if (value == null) return null;
    if (value is! String) _invalid('$label must be text.');
    final normalized = value.trim();
    if (normalized.isEmpty || normalized.length > maxLength) {
      _invalid('$label must use 1 to $maxLength characters when provided.');
    }
    return normalized;
  }

  static int? _dosageMilliunits(Object? value) {
    if (value == null) return null;
    if (value is! String && value is! int) {
      _invalid('Dose amount must be a decimal string or integer.');
    }
    final input = value.toString().trim();
    final match = RegExp(r'^(\d{1,7})(?:\.(\d{1,3}))?$').firstMatch(input);
    if (match == null) {
      _invalid('Dose amount must be positive with at most 3 decimal places.');
    }
    final whole = int.parse(match[1]!);
    final fraction = int.parse((match[2] ?? '').padRight(3, '0'));
    final milliunits = whole * 1000 + fraction;
    if (milliunits <= 0 || milliunits > 9999999999) {
      _invalid('Dose amount must be positive and within the supported range.');
    }
    return milliunits;
  }

  static String? _dosageText(int? milliunits) {
    if (milliunits == null) return null;
    final whole = milliunits ~/ 1000;
    final fractional = milliunits % 1000;
    if (fractional == 0) return '$whole';
    final fraction = fractional
        .toString()
        .padLeft(3, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '$whole.$fraction';
  }

  static String? _dateInput(Object? value, String label) {
    if (value == null) return null;
    if (value is DateTime) return _dateOnly(value);
    if (value is! String) _invalid('$label must be a date.');
    final normalized = value.trim();
    if (normalized.isEmpty) return null;
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(normalized);
    if (match == null) _invalid('Enter a valid $label.');
    final parsed = DateTime(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
    if (_dateOnly(parsed) != normalized) _invalid('Enter a valid $label.');
    return normalized;
  }

  static String _dateOnly(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static DateTime? _date(String? value) =>
      value == null ? null : DateTime.parse(value);

  static DateTime? _dateTime(String? value) =>
      value == null ? null : DateTime.parse(value).toUtc();

  static String? _dateTextValue(Object? value) {
    if (value == null) return null;
    if (value is DateTime) {
      return '${value.year.toString().padLeft(4, '0')}-'
          '${value.month.toString().padLeft(2, '0')}-'
          '${value.day.toString().padLeft(2, '0')}';
    }
    return value.toString();
  }

  static String _timestamp() => DateTime.now().toUtc().toIso8601String();

  static Never _invalid(String message) => throw MedicationRepositoryException(
    MedicationRepositoryError.invalidInput,
    message,
  );

  static Never _notFound() => throw const MedicationRepositoryException(
    MedicationRepositoryError.notFound,
    'Medication not found.',
  );
}
