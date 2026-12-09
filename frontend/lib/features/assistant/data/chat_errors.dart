enum ChatError {
  notConfigured,
  invalidInput,
  conversationNotFound,
  requestConflict,
  requestInProgress,
  networkUnavailable,
  timedOut,
  authentication,
  quotaExceeded,
  providerUnavailable,
  requestRejected,
  invalidResponse,
}

class ChatException implements Exception {
  const ChatException(this.code, this.message);

  final ChatError code;
  final String message;

  @override
  String toString() => message;
}

String chatErrorMessage(Object error) {
  if (error is ChatException) return error.message;
  return 'The conversation could not be saved locally. Your draft is still available; try again.';
}
