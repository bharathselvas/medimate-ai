import 'package:timezone/timezone.dart' as timezone;

import '../../reminders/data/profile_time.dart' as profile_time;
import 'schedule_repository_exception.dart';

const scheduleWeekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];

const maxDoseGenerationDays = 366;

class ValidatedScheduleFields {
  const ValidatedScheduleFields({
    required this.scheduledTime,
    required this.doseQuantityMilliunits,
    required this.doseUnit,
    required this.daysOfWeek,
    required this.startDate,
    required this.endDate,
    required this.isActive,
  });

  final String scheduledTime;
  final int doseQuantityMilliunits;
  final String doseUnit;
  final int daysOfWeek;
  final String startDate;
  final String? endDate;
  final bool? isActive;
}

class ScheduleRecurrenceService {
  const ScheduleRecurrenceService();

  ValidatedScheduleFields validateScheduleInput(
    Map<String, dynamic> values, {
    bool includeActive = false,
  }) {
    final time = _validatedTime(values['scheduled_time']);
    final quantity = _validatedQuantity(values['dose_quantity']);
    final unit = values['dose_unit'];
    if (unit is! String || unit.trim().isEmpty || unit.trim().length > 50) {
      _invalid('Enter a dose unit between 1 and 50 characters.');
    }

    final days = values['recurrence_days'];
    if (days is! List || days.isEmpty || days.length > 7) {
      _invalid('Select one or more weekdays.');
    }
    var daysOfWeek = 0;
    for (final item in days) {
      if (item is! String) _invalid('Choose valid recurrence weekdays.');
      final index = scheduleWeekdays.indexOf(item.toLowerCase());
      if (index < 0 || daysOfWeek & (1 << index) != 0) {
        _invalid('Recurrence weekdays must be valid and unique.');
      }
      daysOfWeek |= 1 << index;
    }

    final startDate = _validatedDate(values['start_date'], 'Start date');
    final endDate = values['end_date'] == null
        ? null
        : _validatedDate(values['end_date'], 'End date');
    if (endDate != null && endDate.compareTo(startDate) < 0) {
      _invalid('End date cannot be earlier than start date.');
    }
    final Object? rawIsActive = includeActive
        ? values.containsKey('is_active')
              ? values['is_active']
              : true
        : null;
    if (includeActive && rawIsActive is! bool) {
      _invalid('Schedule active state must be true or false.');
    }

    return ValidatedScheduleFields(
      scheduledTime: time,
      doseQuantityMilliunits: quantity,
      doseUnit: unit.trim(),
      daysOfWeek: daysOfWeek,
      startDate: startDate,
      endDate: endDate,
      isActive: rawIsActive as bool?,
    );
  }

  Iterable<DateTime> occurrenceDates({
    required DateTime startDate,
    required DateTime endDate,
    required DateTime scheduleStart,
    DateTime? scheduleEnd,
    required int daysOfWeek,
  }) sync* {
    final requestedStart = _dateOnly(startDate);
    final scheduleFirst = _dateOnly(scheduleStart);
    final first = requestedStart.isAfter(scheduleFirst)
        ? requestedStart
        : scheduleFirst;
    final lastRequested = _dateOnly(endDate);
    final scheduleLast = scheduleEnd == null ? null : _dateOnly(scheduleEnd);
    final last = scheduleLast == null || lastRequested.isBefore(scheduleLast)
        ? lastRequested
        : scheduleLast;
    if (last.isBefore(first)) return;
    for (
      var day = first;
      !day.isAfter(last);
      day = day.add(const Duration(days: 1))
    ) {
      if (daysOfWeek & (1 << (day.weekday - 1)) != 0) yield day;
    }
  }

  DateTime localWallTimeToUtc(
    DateTime localDate,
    String scheduledTime,
    String timezoneName,
  ) {
    final parsed = _parseTime(scheduledTime);
    final localAsUtc = DateTime.utc(
      localDate.year,
      localDate.month,
      localDate.day,
      parsed.$1,
      parsed.$2,
      parsed.$3,
    );
    final timezone.Location location;
    try {
      location = profile_time.timezoneLocation(timezoneName);
    } on Exception {
      throw const ScheduleRepositoryException(
        ScheduleRepositoryError.invalidTimezone,
        'The profile timezone is invalid. Update it in Profile settings.',
      );
    }

    final offsets = <Duration>{};
    const probes = [
      -48,
      -36,
      -24,
      -12,
      -6,
      -3,
      -2,
      -1,
      0,
      1,
      2,
      3,
      6,
      12,
      24,
      36,
      48,
    ];
    for (final hours in probes) {
      final probe = localAsUtc.add(Duration(hours: hours));
      offsets.add(timezone.TZDateTime.from(probe, location).timeZoneOffset);
    }
    for (var minutes = -180; minutes <= 180; minutes += 30) {
      final probe = localAsUtc.add(Duration(minutes: minutes));
      offsets.add(timezone.TZDateTime.from(probe, location).timeZoneOffset);
    }
    final candidates = <DateTime>[];
    for (final offset in offsets) {
      final candidate = localAsUtc.subtract(offset);
      final local = timezone.TZDateTime.from(candidate, location);
      if (_sameWallTime(local, localDate, parsed) &&
          !candidates.contains(candidate)) {
        candidates.add(candidate);
      }
    }
    if (candidates.isEmpty) {
      throw ScheduleRepositoryException(
        ScheduleRepositoryError.nonexistentLocalTime,
        'Scheduled local time ${_dateText(localDate)} ${_timeText(parsed)} '
        'does not exist in $timezoneName because of a daylight-saving change.',
      );
    }
    candidates.sort();
    return candidates.first;
  }

  (DateTime, DateTime) localDateRangeToUtc(
    DateTime startDate,
    DateTime endDate,
    String timezoneName,
  ) {
    final start = _firstInstantOfLocalDate(startDate, timezoneName);
    final end = _firstInstantOfLocalDate(
      _dateOnly(endDate).add(const Duration(days: 1)),
      timezoneName,
    );
    return (start, end);
  }

  DateTime _firstInstantOfLocalDate(DateTime date, String timezoneName) {
    final day = _dateOnly(date);
    for (var minute = 0; minute < 24 * 60; minute++) {
      final wall = day.add(Duration(minutes: minute));
      try {
        return localWallTimeToUtc(
          wall,
          _timeText((wall.hour, wall.minute, 0)),
          timezoneName,
        );
      } on ScheduleRepositoryException catch (error) {
        if (error.code != ScheduleRepositoryError.nonexistentLocalTime) rethrow;
      }
    }
    throw ScheduleRepositoryException(
      ScheduleRepositoryError.invalidTimezone,
      'No valid local time exists on ${_dateText(day)} in $timezoneName.',
    );
  }

  static DateTime _dateOnly(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  static String _validatedDate(Object? value, String label) {
    if (value is DateTime) return _dateText(value);
    if (value is String) {
      final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
      if (match != null) {
        final date = DateTime(
          int.parse(match[1]!),
          int.parse(match[2]!),
          int.parse(match[3]!),
        );
        if (_dateText(date) == value) return value;
      }
    }
    _invalid('$label must be a valid calendar date.');
  }

  static String _validatedTime(Object? value) {
    if (value is! String) _invalid('Choose a valid schedule time.');
    final time = _parseTime(value);
    return _timeText(time);
  }

  static (int, int, int) _parseTime(String value) {
    final match = RegExp(r'^(\d{2}):(\d{2})(?::(\d{2}))?$').firstMatch(value);
    if (match == null) _invalid('Choose a valid schedule time.');
    final hour = int.parse(match[1]!);
    final minute = int.parse(match[2]!);
    final second = int.parse(match[3] ?? '0');
    if (hour > 23 || minute > 59 || second > 59) {
      _invalid('Choose a valid schedule time.');
    }
    return (hour, minute, second);
  }

  static int _validatedQuantity(Object? value) {
    if (value is! String && value is! num) {
      _invalid('Enter a valid dose amount.');
    }
    final text = value.toString().trim();
    final match = RegExp(r'^(\d+)(?:\.(\d{1,3}))?$').firstMatch(text);
    if (match == null) {
      _invalid('Dose amount must be positive with no more than 3 decimals.');
    }
    final whole = match[1]!.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final fraction = match[2] ?? '';
    if (whole.length + fraction.length > 10) {
      _invalid('Dose amount exceeds the supported precision.');
    }
    final milliunits =
        BigInt.parse(whole) * BigInt.from(1000) +
        BigInt.parse(fraction.padRight(3, '0'));
    if (milliunits <= BigInt.zero || milliunits > BigInt.from(9999999999)) {
      _invalid('Enter a dose amount greater than zero.');
    }
    return milliunits.toInt();
  }

  static String _dateText(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static String _timeText((int, int, int) value) =>
      '${value.$1.toString().padLeft(2, '0')}:'
      '${value.$2.toString().padLeft(2, '0')}:'
      '${value.$3.toString().padLeft(2, '0')}';

  static bool _sameWallTime(
    DateTime local,
    DateTime date,
    (int, int, int) time,
  ) =>
      local.year == date.year &&
      local.month == date.month &&
      local.day == date.day &&
      local.hour == time.$1 &&
      local.minute == time.$2 &&
      local.second == time.$3;

  static Never _invalid(String message) => throw ScheduleRepositoryException(
    ScheduleRepositoryError.invalidInput,
    message,
  );
}
