import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../profile/data/profile_repository.dart';
import '../../reminders/data/profile_time.dart' as profile_time;
import 'medication_management_models.dart';
import 'stock_repository_exception.dart';

const stockTransactionTypes = {
  'initial_stock',
  'addition',
  'dose_deduction',
  'adjustment',
  'dose_reversal',
};

const _maximumStockMilliunits = 999999999999;

class StockRepository {
  StockRepository(this._database, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Future<AppDatabase> _database;
  final DateTime Function() _clock;

  Future<MedicationStock> get(int medicationId) async {
    final timezoneName = await ProfileRepository(_database).timezone();
    final database = await _database;
    return _stockFor(await database.database, medicationId, timezoneName);
  }

  Future<List<MedicationStockTransaction>> transactions(
    int medicationId,
  ) async {
    final database = await _database;
    final executor = await database.database;
    final medication = await _medication(executor, medicationId);
    final rows = await executor.query(
      'stock_transactions',
      where: 'medication_id = ?',
      whereArgs: [medicationId],
      orderBy: 'created_at, id',
    );
    return rows
        .map(
          (row) =>
              _transactionFromRow(row, medication['stock_unit'] as String?),
        )
        .toList();
  }

  Future<MedicationStock> updateSettings(
    int medicationId, {
    required String quantityUnit,
    required String? lowStockThreshold,
  }) async {
    final unit = _validatedUnit(quantityUnit);
    final threshold =
        lowStockThreshold == null || lowStockThreshold.trim().isEmpty
        ? null
        : _parseQuantity(
            lowStockThreshold,
            allowZero: true,
            label: 'Low-stock threshold',
          );
    final database = await _database;
    final now = _timestamp(_clock());
    await database.transaction((transaction) async {
      final medication = await _medication(transaction, medicationId);
      final (count, _) = await _balanceAndCount(transaction, medicationId);
      final existingUnit = medication['stock_unit'] as String?;
      if (count > 0 &&
          existingUnit != null &&
          existingUnit.toLowerCase() != unit.toLowerCase()) {
        _throw(
          StockRepositoryError.unitConflict,
          'The stock unit cannot change after transactions are recorded.',
        );
      }
      await transaction.update(
        'medications',
        {
          'stock_unit':
              existingUnit != null &&
                  existingUnit.toLowerCase() == unit.toLowerCase()
              ? existingUnit
              : unit,
          'low_stock_threshold_milliunits': threshold,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [medicationId],
      );
    });
    return get(medicationId);
  }

  Future<MedicationStockTransaction> addTransaction(
    int medicationId, {
    required String transactionType,
    required String quantity,
    required String quantityUnit,
    String? reason,
  }) async {
    if (!const {
      'initial_stock',
      'addition',
      'adjustment',
    }.contains(transactionType)) {
      _throw(
        StockRepositoryError.invalidInput,
        'Choose a supported stock transaction type.',
      );
    }
    final unit = _validatedUnit(quantityUnit);
    final quantityMilliunits = _parseQuantity(
      quantity,
      allowNegative: transactionType == 'adjustment',
      label: 'Quantity',
    );
    if (transactionType == 'adjustment'
        ? quantityMilliunits == 0
        : quantityMilliunits <= 0) {
      _throw(
        StockRepositoryError.invalidInput,
        transactionType == 'adjustment'
            ? 'Adjustment quantity cannot be zero.'
            : 'Initial stock and additions must be positive.',
      );
    }
    final normalizedReason = reason?.trim();
    if (normalizedReason != null && normalizedReason.length > 1000) {
      _throw(
        StockRepositoryError.invalidInput,
        'Reason must be at most 1000 characters.',
      );
    }

    final database = await _database;
    final createdAt = _timestamp(_clock());
    final transactionId = await database.transaction((transaction) async {
      final medication = await _medication(transaction, medicationId);
      final (count, balance) = await _balanceAndCount(
        transaction,
        medicationId,
      );
      final existingUnit = medication['stock_unit'] as String?;
      if (existingUnit != null &&
          existingUnit.toLowerCase() != unit.toLowerCase()) {
        _throw(
          StockRepositoryError.unitConflict,
          'Transaction quantity unit must match the medication stock unit.',
        );
      }
      if (transactionType == 'initial_stock' && count > 0) {
        _throw(
          StockRepositoryError.initialStockAlreadyRecorded,
          'Initial stock can only be recorded before other stock transactions.',
        );
      }
      if (balance + quantityMilliunits < 0) {
        _throw(
          StockRepositoryError.negativeBalance,
          'Stock transaction would make stock negative.',
        );
      }
      if (existingUnit == null) {
        await transaction.update(
          'medications',
          {'stock_unit': unit, 'updated_at': createdAt},
          where: 'id = ?',
          whereArgs: [medicationId],
        );
      }
      return transaction.insert('stock_transactions', {
        'medication_id': medicationId,
        'transaction_type': transactionType == 'initial_stock'
            ? 'initial'
            : transactionType,
        'quantity_milliunits': quantityMilliunits,
        'unit': existingUnit ?? unit,
        'reason': normalizedReason?.isEmpty == true ? null : normalizedReason,
        'created_at': createdAt,
      });
    });
    final rows = await (await database.database).query(
      'stock_transactions',
      where: 'id = ?',
      whereArgs: [transactionId],
      limit: 1,
    );
    final medication = await _medication(await database.database, medicationId);
    return _transactionFromRow(
      rows.single,
      medication['stock_unit'] as String?,
    );
  }

  Future<List<MedicationStock>> lowStock() async {
    final timezoneName = await ProfileRepository(_database).timezone();
    final database = await _database;
    final executor = await database.database;
    final rows = await executor.query(
      'medications',
      where: "status NOT IN ('completed', 'discontinued')",
      orderBy: 'id',
    );
    final results = <MedicationStock>[];
    for (final row in rows) {
      final medicationId = row['id']! as int;
      final stock = await _stockFor(
        executor,
        medicationId,
        timezoneName,
        medicationRow: row,
      );
      if (stock.stockStatus == 'low' || stock.stockStatus == 'out_of_stock') {
        results.add(stock);
      }
    }
    return results;
  }

  Future<void> applyTakenDose(
    Transaction transaction, {
    required int medicationId,
    required int doseEventId,
    required int doseQuantityMilliunits,
    required String doseUnit,
    required String createdAt,
  }) async {
    final activeDeduction = await transaction.rawQuery(
      '''
      SELECT d.id
      FROM stock_transactions AS d
      LEFT JOIN stock_transactions AS r ON r.reversal_of_id = d.id
      WHERE d.dose_event_id = ?
        AND d.transaction_type = 'dose_deduction'
        AND r.id IS NULL
      ORDER BY d.id DESC
      LIMIT 1
      ''',
      [doseEventId],
    );
    if (activeDeduction.isNotEmpty) return;

    final medication = await _medication(transaction, medicationId);
    final unit = medication['stock_unit'] as String?;
    if (unit == null) {
      _throw(
        StockRepositoryError.missingStockUnit,
        'Configure a stock quantity unit before recording a dose as taken.',
      );
    }
    if (unit.toLowerCase() != doseUnit.toLowerCase()) {
      _throw(
        StockRepositoryError.doseUnitConflict,
        'Schedule dose unit does not match the medication stock unit.',
      );
    }
    final (count, balance) = await _balanceAndCount(transaction, medicationId);
    if (count == 0 || balance < doseQuantityMilliunits) {
      _throw(
        StockRepositoryError.insufficientStock,
        'Insufficient stock to record this dose as taken.',
      );
    }
    await transaction.insert('stock_transactions', {
      'medication_id': medicationId,
      'transaction_type': 'dose_deduction',
      'quantity_milliunits': doseQuantityMilliunits,
      'unit': unit,
      'reason': 'Dose event $doseEventId marked taken',
      'dose_event_id': doseEventId,
      'created_at': createdAt,
    });
  }

  Future<void> reverseTakenDose(
    Transaction transaction, {
    required int medicationId,
    required int doseEventId,
    required String createdAt,
  }) async {
    final deductions = await transaction.rawQuery(
      '''
      SELECT d.id, d.quantity_milliunits, d.unit
      FROM stock_transactions AS d
      LEFT JOIN stock_transactions AS r ON r.reversal_of_id = d.id
      WHERE d.dose_event_id = ?
        AND d.transaction_type = 'dose_deduction'
        AND r.id IS NULL
      ORDER BY d.id DESC
      LIMIT 1
      ''',
      [doseEventId],
    );
    if (deductions.isEmpty) return;
    final deduction = deductions.single;
    await transaction.insert('stock_transactions', {
      'medication_id': medicationId,
      'transaction_type': 'dose_reversal',
      'quantity_milliunits': deduction['quantity_milliunits'],
      'unit': deduction['unit'],
      'reason': 'Reversal of dose event $doseEventId deduction',
      'dose_event_id': doseEventId,
      'reversal_of_id': deduction['id'],
      'created_at': createdAt,
    });
  }

  Future<MedicationStock> _stockFor(
    DatabaseExecutor executor,
    int medicationId,
    String timezoneName, {
    Map<String, Object?>? medicationRow,
  }) async {
    final medication =
        medicationRow ?? await _medication(executor, medicationId);
    final (count, balance) = await _balanceAndCount(executor, medicationId);
    final schedules = await executor.query(
      'schedules',
      where: 'medication_id = ?',
      whereArgs: [medicationId],
    );
    final stockUnit = medication['stock_unit'] as String?;
    final threshold = medication['low_stock_threshold_milliunits'] as int?;
    final current = count == 0 ? null : balance;
    final status = count == 0
        ? 'unknown'
        : balance <= 0
        ? 'out_of_stock'
        : threshold != null && balance <= threshold
        ? 'low'
        : 'sufficient';
    final (daysRemaining, runOutDate) = _estimateConsumption(
      medication,
      schedules,
      current,
      stockUnit,
      timezoneName,
    );
    return MedicationStock(
      medicationId: medicationId,
      medicineName: medication['medicine_name']! as String,
      stockStatus: status,
      currentQuantity: current == null ? null : _quantityText(current),
      quantityUnit: stockUnit,
      lowStockThreshold: threshold == null ? null : _quantityText(threshold),
      estimatedDaysRemaining: daysRemaining,
      estimatedRunOutDate: runOutDate,
    );
  }

  (String?, DateTime?) _estimateConsumption(
    Map<String, Object?> medication,
    List<Map<String, Object?>> schedules,
    int? currentQuantity,
    String? stockUnit,
    String timezoneName,
  ) {
    if (currentQuantity == null ||
        medication['status'] != 'active' ||
        stockUnit == null) {
      return (null, null);
    }
    final today = profile_time.currentDateInTimezone(
      timezoneName,
      now: _clock().toUtc(),
    );
    final todayText = _dateText(today);
    final activeSchedules = schedules.where((schedule) {
      final startDate = schedule['start_date']! as String;
      final endDate = schedule['end_date'] as String?;
      return schedule['is_active'] == 1 &&
          startDate.compareTo(todayText) <= 0 &&
          (endDate == null || endDate.compareTo(todayText) >= 0);
    });
    var weeklyConsumption = BigInt.zero;
    for (final schedule in activeSchedules) {
      if ((schedule['dose_unit']! as String).toLowerCase() !=
          stockUnit.toLowerCase()) {
        return (null, null);
      }
      final quantity = schedule['dose_quantity_milliunits']! as int;
      final days = _bitCount(schedule['days_of_week']! as int);
      if (days == 0) return (null, null);
      weeklyConsumption += BigInt.from(quantity) * BigInt.from(days);
    }
    if (weeklyConsumption <= BigInt.zero) return (null, null);

    final amount = BigInt.from(currentQuantity);
    final daysNumerator = amount * BigInt.from(7);
    final roundedDaysMilliunits =
        (daysNumerator * BigInt.from(2000) + weeklyConsumption) ~/
        (weeklyConsumption * BigInt.from(2));
    final daysToRunOut =
        (daysNumerator + weeklyConsumption - BigInt.one) ~/ weeklyConsumption;
    final runOutDate = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).add(Duration(days: daysToRunOut.toInt()));
    return (_quantityText(roundedDaysMilliunits.toInt()), runOutDate);
  }

  static Future<Map<String, Object?>> _medication(
    DatabaseExecutor executor,
    int medicationId,
  ) async {
    final rows = await executor.query(
      'medications',
      where: 'id = ?',
      whereArgs: [medicationId],
      limit: 1,
    );
    if (rows.isEmpty) {
      _throw(StockRepositoryError.medicationNotFound, 'Medication not found.');
    }
    return rows.single;
  }

  static Future<(int, int)> _balanceAndCount(
    DatabaseExecutor executor,
    int medicationId,
  ) async {
    final rows = await executor.rawQuery(
      '''
      SELECT COUNT(*) AS transaction_count,
             COALESCE(SUM(
               CASE WHEN transaction_type = 'dose_deduction'
                 THEN -quantity_milliunits ELSE quantity_milliunits END
             ), 0) AS balance_milliunits
      FROM stock_transactions
      WHERE medication_id = ?
      ''',
      [medicationId],
    );
    return (
      rows.single['transaction_count']! as int,
      rows.single['balance_milliunits']! as int,
    );
  }

  static MedicationStockTransaction _transactionFromRow(
    Map<String, Object?> row,
    String? stockUnit,
  ) {
    final type = row['transaction_type']! as String;
    return MedicationStockTransaction(
      id: row['id']! as int,
      medicationId: row['medication_id']! as int,
      transactionType: type == 'initial' ? 'initial_stock' : type,
      quantity: _quantityText(row['quantity_milliunits']! as int),
      quantityUnit: row['unit'] as String? ?? stockUnit,
      reason: row['reason'] as String?,
      doseEventId: row['dose_event_id'] as int?,
      reversalOfId: row['reversal_of_id'] as int?,
      createdAt: DateTime.parse(row['created_at']! as String),
    );
  }

  static String _validatedUnit(String value) {
    final unit = value.trim();
    if (unit.isEmpty || unit.length > 50) {
      _throw(
        StockRepositoryError.invalidInput,
        'Quantity unit must contain between 1 and 50 characters.',
      );
    }
    return unit;
  }

  static int _parseQuantity(
    String value, {
    bool allowNegative = false,
    bool allowZero = false,
    required String label,
  }) {
    final input = value.trim();
    final pattern = allowNegative
        ? RegExp(r'^-?\d{1,9}(?:\.\d{1,3})?$')
        : RegExp(r'^\d{1,9}(?:\.\d{1,3})?$');
    final match = pattern.firstMatch(input);
    if (match == null) {
      _throw(
        StockRepositoryError.invalidInput,
        '$label must be a decimal with at most 9 integer and 3 fractional digits.',
      );
    }
    final negative = input.startsWith('-');
    final unsigned = negative ? input.substring(1) : input;
    final parts = unsigned.split('.');
    final milliunits =
        BigInt.parse(parts[0]) * BigInt.from(1000) +
        BigInt.parse(parts.length == 1 ? '0' : parts[1].padRight(3, '0'));
    if (milliunits > BigInt.from(_maximumStockMilliunits) ||
        (!allowZero && milliunits == BigInt.zero)) {
      _throw(
        StockRepositoryError.invalidInput,
        '$label must be within the supported positive quantity range.',
      );
    }
    final result = milliunits.toInt();
    return negative ? -result : result;
  }

  static String _quantityText(int milliunits) {
    final negative = milliunits < 0;
    final value = milliunits.abs();
    final whole = value ~/ 1000;
    final fraction = (value % 1000).toString().padLeft(3, '0');
    final trimmed = fraction.replaceFirst(RegExp(r'0+$'), '');
    return '${negative ? '-' : ''}$whole${trimmed.isEmpty ? '' : '.$trimmed'}';
  }

  static int _bitCount(int value) {
    var bits = value;
    var count = 0;
    while (bits != 0) {
      count += bits & 1;
      bits >>= 1;
    }
    return count;
  }

  static String _timestamp(DateTime value) => value.toUtc().toIso8601String();

  static String _dateText(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static Never _throw(StockRepositoryError code, String message) =>
      throw StockRepositoryException(code, message);
}
