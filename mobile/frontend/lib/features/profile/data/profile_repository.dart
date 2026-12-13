import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../reminders/data/profile_time.dart';
import 'profile_models.dart';
import 'profile_repository_exception.dart';

class ProfileRepository {
  const ProfileRepository(this._database);

  final Future<AppDatabase> _database;

  Future<ProfileOverview> load() async {
    return ProfileOverview(
      profile: await profile(),
      allergies: await allergies(),
      conditions: await conditions(),
    );
  }

  Future<HealthProfile?> profile() async {
    final database = await _database;
    final rows = await (await database.database).query(
      'profile',
      where: 'id = ?',
      whereArgs: [1],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _profileFromRow(rows.single);
  }

  Future<List<AllergyRecord>> allergies() async {
    final database = await _database;
    final rows = await (await database.database).query(
      'allergies',
      orderBy: 'id',
    );
    return rows.map(_allergyFromRow).toList();
  }

  Future<List<ConditionRecord>> conditions() async {
    final database = await _database;
    final rows = await (await database.database).query(
      'conditions',
      orderBy: 'id',
    );
    return rows.map(_conditionFromRow).toList();
  }

  Future<String> timezone() async => (await profile())?.timezone ?? 'UTC';

  Future<HealthProfile> saveProfile({
    String? fullName,
    String? dateOfBirth,
    String? sex,
    required String timezone,
  }) async {
    final name = _optionalText(fullName);
    final normalizedSex = _optionalText(sex);
    final normalizedTimezone = timezone.trim();
    if (name != null && name.length > 200 ||
        normalizedSex != null && normalizedSex.length > 50 ||
        normalizedTimezone.isEmpty ||
        normalizedTimezone.length > 64) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Please check the entered values and try again.',
      );
    }

    try {
      timezoneLocation(normalizedTimezone);
    } on Exception {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Enter a valid IANA time zone.',
      );
    }
    final birthDate = _validatedDateOnly(dateOfBirth);
    if (birthDate != null &&
        birthDate.compareTo(
              currentDateInTimezone(normalizedTimezone).toIso8601String(),
            ) >
            0) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Date of birth cannot be in the future.',
      );
    }

    final database = await _database;
    final now = _timestamp();
    await database.transaction((transaction) async {
      final existing = await transaction.query(
        'profile',
        columns: ['created_at'],
        where: 'id = ?',
        whereArgs: [1],
        limit: 1,
      );
      final values = <String, Object?>{
        'full_name': name,
        'date_of_birth': birthDate,
        'sex': normalizedSex,
        'timezone': normalizedTimezone,
        'updated_at': now,
      };
      if (existing.isEmpty) {
        await transaction.insert('profile', {
          'id': 1,
          ...values,
          'created_at': now,
        });
      } else {
        await transaction.update(
          'profile',
          values,
          where: 'id = ?',
          whereArgs: [1],
        );
      }
    });

    final saved = await profile();
    if (saved == null) {
      throw StateError('The saved profile could not be read back.');
    }
    return saved;
  }

  Future<AllergyRecord> saveAllergy({
    int? id,
    required String name,
    String? reaction,
    String? severity,
    String? notes,
  }) async {
    final normalizedName = _validatedName(name);
    final normalizedReaction = _optionalText(reaction);
    final normalizedNotes = _optionalText(notes);
    if (normalizedReaction != null && normalizedReaction.length > 500 ||
        normalizedNotes != null && normalizedNotes.length > 5000 ||
        severity != null &&
            !const {
              'mild',
              'moderate',
              'severe',
              'unknown',
            }.contains(severity)) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Please check the entered values and try again.',
      );
    }

    final database = await _database;
    final now = _timestamp();
    final recordId = await database.transaction((transaction) async {
      await _ensureUniqueName(
        transaction,
        table: 'allergies',
        normalizedName: normalizedName,
        id: id,
        duplicateError: ProfileRepositoryError.duplicateAllergy,
      );
      final values = <String, Object?>{
        'name': name.trim(),
        'normalized_name': normalizedName,
        'reaction': normalizedReaction,
        'severity': severity,
        'notes': normalizedNotes,
        'updated_at': now,
      };
      if (id == null) {
        return transaction.insert('allergies', {...values, 'created_at': now});
      }
      final count = await transaction.update(
        'allergies',
        values,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (count != 1) _recordNotFound('Allergy');
      return id;
    });
    final saved = await _allergyById(recordId);
    if (saved == null) throw StateError('The allergy could not be read back.');
    return saved;
  }

  Future<void> deleteAllergy(int id) async {
    final database = await _database;
    final count = await (await database.database).delete(
      'allergies',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count != 1) _recordNotFound('Allergy');
  }

  Future<ConditionRecord> saveCondition({
    int? id,
    required String name,
    String? notes,
    String? diagnosedDate,
  }) async {
    final normalizedName = _validatedName(name);
    final normalizedNotes = _optionalText(notes);
    if (normalizedNotes != null && normalizedNotes.length > 5000) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Please check the entered values and try again.',
      );
    }
    final diagnosis = _validatedDateOnly(diagnosedDate);
    if (diagnosis != null &&
        diagnosis.compareTo(_dateOnly(DateTime.now())) > 0) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Diagnosed date cannot be in the future.',
      );
    }

    final database = await _database;
    final now = _timestamp();
    final recordId = await database.transaction((transaction) async {
      await _ensureUniqueName(
        transaction,
        table: 'conditions',
        normalizedName: normalizedName,
        id: id,
        duplicateError: ProfileRepositoryError.duplicateCondition,
      );
      final values = <String, Object?>{
        'name': name.trim(),
        'normalized_name': normalizedName,
        'notes': normalizedNotes,
        'diagnosed_date': diagnosis,
        'updated_at': now,
      };
      if (id == null) {
        return transaction.insert('conditions', {...values, 'created_at': now});
      }
      final count = await transaction.update(
        'conditions',
        values,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (count != 1) _recordNotFound('Condition');
      return id;
    });
    final saved = await _conditionById(recordId);
    if (saved == null) {
      throw StateError('The condition could not be read back.');
    }
    return saved;
  }

  Future<void> deleteCondition(int id) async {
    final database = await _database;
    final count = await (await database.database).delete(
      'conditions',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count != 1) _recordNotFound('Condition');
  }

  Future<AllergyRecord?> _allergyById(int id) async {
    final database = await _database;
    final rows = await (await database.database).query(
      'allergies',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _allergyFromRow(rows.single);
  }

  Future<ConditionRecord?> _conditionById(int id) async {
    final database = await _database;
    final rows = await (await database.database).query(
      'conditions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _conditionFromRow(rows.single);
  }

  static Future<void> _ensureUniqueName(
    DatabaseExecutor database, {
    required String table,
    required String normalizedName,
    required int? id,
    required ProfileRepositoryError duplicateError,
  }) async {
    final rows = await database.query(
      table,
      columns: ['id'],
      where: 'normalized_name = ?${id == null ? '' : ' AND id != ?'}',
      whereArgs: id == null ? [normalizedName] : [normalizedName, id],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final recordType = table == 'allergies' ? 'allergy' : 'condition';
      throw ProfileRepositoryException(
        duplicateError,
        'A $recordType with this name already exists.',
      );
    }
    if (id != null) {
      final existing = await database.query(
        table,
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (existing.isEmpty) {
        _recordNotFound(table == 'allergies' ? 'Allergy' : 'Condition');
      }
    }
  }

  static HealthProfile _profileFromRow(Map<String, Object?> row) {
    final timezone = row['timezone']! as String;
    final birthDate = row['date_of_birth'] as String?;
    final age = birthDate == null
        ? null
        : _ageOn(DateTime.parse(birthDate), currentDateInTimezone(timezone));
    return HealthProfile(
      id: row['id']! as int,
      fullName: row['full_name'] as String?,
      dateOfBirth: birthDate,
      sex: row['sex'] as String?,
      timezone: timezone,
      age: age,
    );
  }

  static AllergyRecord _allergyFromRow(Map<String, Object?> row) =>
      AllergyRecord(
        id: row['id']! as int,
        name: row['name']! as String,
        reaction: row['reaction'] as String?,
        severity: row['severity'] as String?,
        notes: row['notes'] as String?,
      );

  static ConditionRecord _conditionFromRow(Map<String, Object?> row) =>
      ConditionRecord(
        id: row['id']! as int,
        name: row['name']! as String,
        notes: row['notes'] as String?,
        diagnosedDate: row['diagnosed_date'] as String?,
      );

  static String _validatedName(String value) {
    final name = value.trim();
    if (name.isEmpty || name.length > 200) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Enter a name using 1 to 200 characters.',
      );
    }
    return name.toLowerCase();
  }

  static String? _validatedDateOnly(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final normalized = value.trim();
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(normalized);
    if (match == null) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Enter a valid date.',
      );
    }
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      throw const ProfileRepositoryException(
        ProfileRepositoryError.invalidInput,
        'Enter a valid date.',
      );
    }
    return normalized;
  }

  static int _ageOn(DateTime birthDate, DateTime today) {
    final birthdayNotReached =
        today.month < birthDate.month ||
        today.month == birthDate.month && today.day < birthDate.day;
    return today.year - birthDate.year - (birthdayNotReached ? 1 : 0);
  }

  static String? _optionalText(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  static String _dateOnly(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static String _timestamp() => DateTime.now().toUtc().toIso8601String();

  static Never _recordNotFound(String recordType) =>
      throw ProfileRepositoryException(
        ProfileRepositoryError.recordNotFound,
        '$recordType not found.',
      );
}
