/// Where the app finds the Bridge One ERP and its database.
///
/// Sign-in goes straight to the database. The ERP address is still used by attendance.
/// Default: the ERP dev server on this office PC (same Wi-Fi). For another address build with
///   flutter run --dart-define=ERP_URL=https://erp.example.com
/// (Android emulator on the same PC: --dart-define=ERP_URL=http://10.0.2.2:3000).
///
/// The database link (the ERP's `DATABASE_URL`) comes from `env/db.env.json`, which git ignores
/// and the app bundles as an asset (copy `db.env.example.json` to start one). A build can
/// override it with --dart-define=DATABASE_URL=...
class AppConfig {
  static const erpUrl = String.fromEnvironment('ERP_URL', defaultValue: 'http://192.168.0.113:3000');

  /// The ERP's PostgreSQL database; empty unless the build passes one (see `env/db.env.json` in main.dart).
  static const databaseUrl = String.fromEnvironment('DATABASE_URL');

  /// Shown on the login screen; keep in step with `version:` in pubspec.yaml.
  static const version = '1.0.0';
}
