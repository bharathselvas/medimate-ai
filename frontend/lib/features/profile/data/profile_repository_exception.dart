enum ProfileRepositoryError {
  duplicateAllergy,
  duplicateCondition,
  invalidInput,
  recordNotFound,
}

class ProfileRepositoryException implements Exception {
  const ProfileRepositoryException(this.error, this.message);

  final ProfileRepositoryError error;
  final String message;

  @override
  String toString() => message;
}
