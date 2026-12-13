enum ScheduleRepositoryError {
  invalidInput,
  medicationNotFound,
  scheduleNotFound,
  cannotActivate,
  invalidTimezone,
  nonexistentLocalTime,
  rangeTooLarge,
}

class ScheduleRepositoryException implements Exception {
  const ScheduleRepositoryException(this.code, this.message);

  final ScheduleRepositoryError code;
  final String message;

  @override
  String toString() => message;
}
