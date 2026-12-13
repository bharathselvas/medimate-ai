enum MedicationRepositoryError {
  invalidInput,
  notFound,
  unsupportedStatus,
  deletionNotPermitted,
}

class MedicationRepositoryException implements Exception {
  const MedicationRepositoryException(this.error, this.message);

  final MedicationRepositoryError error;
  final String message;

  @override
  String toString() => message;
}
