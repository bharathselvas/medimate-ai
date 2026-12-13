enum PrescriptionOcrError {
  notConfigured,
  invalidImage,
  networkUnavailable,
  timedOut,
  authentication,
  quotaExceeded,
  modelUnavailable,
  blocked,
  emptyResponse,
  responseTruncated,
  providerUnavailable,
  requestRejected,
  invalidResponse,
  unreadablePrescription,
  extractionInProgress,
  extractionComplete,
  manualDataPresent,
}

class PrescriptionOcrException implements Exception {
  const PrescriptionOcrException(this.code, this.message);

  final PrescriptionOcrError code;
  final String message;

  @override
  String toString() => message;
}
