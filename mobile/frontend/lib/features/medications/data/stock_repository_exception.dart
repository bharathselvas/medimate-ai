enum StockRepositoryError {
  medicationNotFound,
  invalidInput,
  unitConflict,
  initialStockAlreadyRecorded,
  negativeBalance,
  missingStockUnit,
  doseUnitConflict,
  insufficientStock,
}

class StockRepositoryException implements Exception {
  const StockRepositoryException(this.code, this.message);

  final StockRepositoryError code;
  final String message;

  @override
  String toString() => message;
}
