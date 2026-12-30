/// Build-time configuration. Switch with --dart-define:
///   flutter run --dart-define=API_MODE=mock
///   flutter build web --release --dart-define=API_MODE=real --dart-define=API_BASE_URL=https://host/api/v1
class AppConfig {
  AppConfig._();

  static const String apiMode =
      String.fromEnvironment('API_MODE', defaultValue: 'real');
  static const String apiBaseUrl = String.fromEnvironment('API_BASE_URL',
      defaultValue: 'http://localhost:3000/api/v1');

  static bool get useMock => apiMode != 'real';
  static const bool roleSpecificPortalsEnabled = bool.fromEnvironment(
    'FEATURE_ROLE_SPECIFIC_PORTALS',
    defaultValue: false,
  );
  static bool get brandScreensEnabled => !useMock;

  static const bool financeEnabled = bool.fromEnvironment('FEATURE_FINANCE', defaultValue: false);
  static const bool riskPoolEnabled = bool.fromEnvironment('FEATURE_RISK_POOL', defaultValue: false);
  static const bool eInvoicingEnabled = bool.fromEnvironment('FEATURE_EINVOICING', defaultValue: false);

  static const String defaultCountryCode = '+91';
  static const int phoneDigits = 10;
  static const int otpDigits = 6;
  static const String mockOtp = '123456';
  static const List<String> supportedLanguages = ['te', 'hi', 'en'];
  static const String defaultLanguage = 'te';
}