import 'prescription_ocr_errors.dart';

enum PrescriptionRepositoryError {
  invalidInput,
  notFound,
  unavailableImage,
  invalidState,
  incompleteReview,
  confirmed,
  storageFailure,
}

class PrescriptionRepositoryException implements Exception {
  const PrescriptionRepositoryException(this.code, this.message);

  final PrescriptionRepositoryError code;
  final String message;

  @override
  String toString() => message;
}

String prescriptionErrorMessage(Object error) {
  if (error is PrescriptionRepositoryException) return error.message;
  final message = error.toString().replaceFirst('Exception: ', '').trim();
  if (message.isNotEmpty && !message.startsWith('Instance of ')) {
    return message;
  }
  return 'The prescription could not be saved. Please try again.';
}

/// Whether the user can fix this by adding or correcting their Gemini key.
bool needsGeminiKey(Object error) =>
    error is PrescriptionOcrException &&
    (error.code == PrescriptionOcrError.notConfigured ||
        error.code == PrescriptionOcrError.authentication);
