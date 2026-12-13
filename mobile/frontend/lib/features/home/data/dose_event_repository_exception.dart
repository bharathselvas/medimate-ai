enum DoseEventRepositoryError {
  eventNotFound,
  invalidRange,
  rangeTooLarge,
  unsupportedStatus,
  invalidActualTakenAt,
  eventCancelled,
}

class DoseEventRepositoryException implements Exception {
  const DoseEventRepositoryException(this.code, this.message);

  final DoseEventRepositoryError code;
  final String message;

  @override
  String toString() => message;
}
