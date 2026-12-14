/// Build-time configuration. Switch with --dart-define:
///   flutter run --dart-define=API_MODE=mock                       (default)
///   flutter run --dart-define=API_MODE=real --dart-define=API_BASE_URL=https://host/api/v1
class AppConfig {
  AppConfig._();

  static const String apiMode =
      String.fromEnvironment('API_MODE', defaultValue: 'real');
  static const String apiBaseUrl = String.fromEnvironment('API_BASE_URL',
      defaultValue: 'http://localhost:3000/api/v1');

  static bool get useMock => apiMode != 'real';

  // Role-specific screens are not production-ready. Keep disabled by default;
  // they may only be enabled in mock/demo builds until each route is verified.
  static const bool roleSpecificPortalsEnabled = bool.fromEnvironment(
    'FEATURE_ROLE_SPECIFIC_PORTALS',
    defaultValue: false,
  );
  static bool get brandScreensEnabled =>
      useMock && roleSpecificPortalsEnabled;

  // Role-specific screens are not production-ready. Keep disabled by default;
  // they may only be enabled in mock/demo builds until each route is verified.
  static const bool roleSpecificPortalsEnabled = bool.fromEnvironment(
    'FEATURE_ROLE_SPECIFIC_PORTALS',
    defaultValue: false,
  );
  static bool get brandScreensEnabled =>
      useMock && roleSpecificPortalsEnabled;

  // Safety-gated modules remain hidden unless explicitly enabled at build time.
  static const bool financeEnabled = bool.fromEnvironment('FEATURE_FINANCE', defaultValue: false);
  static const bool riskPoolEnabled = bool.fromEnvironment('FEATURE_RISK_POOL', defaultValue: false);
  static const bool eInvoicingEnabled = bool.fromEnvironment('FEATURE_EINVOICING', defaultValue: false);

  /// Phone numbers are sent to the API as E.164: country code + 10 digits.
  static const String defaultCountryCode = '+91';
  static const int phoneDigits = 10;
  static const int otpDigits = 6;

  /// The OTP accepted by the mock API. Never used in real mode.
  static const String mockOtp = '123456';

  static const List<String> supportedLanguages = ['te', 'hi', 'en'];
  static const String defaultLanguage = 'en';
}
