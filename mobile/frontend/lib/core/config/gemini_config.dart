abstract final class GeminiConfig {
  static const apiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const model = String.fromEnvironment(
    'GEMINI_MODEL',
    defaultValue: 'gemini-3.5-flash-lite',
  );
  static const apiBaseUrl = 'https://generativelanguage.googleapis.com/v1beta';
  static const connectTimeout = Duration(seconds: 15);
  static const sendTimeout = Duration(seconds: 30);
  static const receiveTimeout = Duration(seconds: 60);
}
