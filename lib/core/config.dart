/// Where the app finds the Bridge One ERP.
///
/// Default: the ERP dev server on this office PC (same Wi-Fi). For another address build with
///   flutter run --dart-define=ERP_URL=https://erp.example.com
/// (Android emulator on the same PC: --dart-define=ERP_URL=http://10.0.2.2:3000).
class AppConfig {
  static const erpUrl = String.fromEnvironment('ERP_URL', defaultValue: 'http://192.168.0.113:3000');

  /// Shown on the login screen; keep in step with `version:` in pubspec.yaml.
  static const version = '1.0.0';
}
