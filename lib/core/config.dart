/// Where the app finds the Bridge One ERP and its database.
///
/// Sign-in goes straight to the database. The ERP address is still used by attendance.
/// Default: the ERP dev server on this office PC (same Wi-Fi). For another address build with
///   flutter run --dart-define=ERP_URL=https://erp.example.com
/// (Android emulator on the same PC: --dart-define=ERP_URL=http://10.0.2.2:3000).
///
/// The database link (the ERP's `DATABASE_URL`) and the rest come from `.env` in the project
/// folder, which git ignores (copy `.env.example` to start one), read at build time:
///   flutter run --dart-define-from-file=.env
/// No file is bundled into the app.
class AppConfig {
  static const erpUrl = String.fromEnvironment('ERP_URL', defaultValue: 'http://192.168.0.113:3000');

  /// The ERP's PostgreSQL database; empty unless the build passes one (see `.env`).
  static const databaseUrl = String.fromEnvironment('DATABASE_URL');

  /// The database gateway (https://…), from `.env`. When set the app goes through it and holds no
  /// database password; a build for Google Play has only this.
  static const gatewayUrl = String.fromEnvironment('GATEWAY_URL');

  /// The ERP's Cloudinary upload preset (no API secret) and its public address, from `.env`.
  static const env = <String, String>{
    'CLOUDINARY_CLOUD_NAME': String.fromEnvironment('CLOUDINARY_CLOUD_NAME'),
    'CLOUDINARY_UPLOAD_PRESET': String.fromEnvironment('CLOUDINARY_UPLOAD_PRESET'),
    'CLOUDINARY_FOLDER': String.fromEnvironment('CLOUDINARY_FOLDER'),
    'ERP_PUBLIC_URL': String.fromEnvironment('ERP_PUBLIC_URL'),
  };

  /// Shown on the login screen; keep in step with `version:` in pubspec.yaml.
  static const version = '1.0.0';
}
