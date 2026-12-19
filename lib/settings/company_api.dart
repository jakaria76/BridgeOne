import 'dart:math';
import 'dart:typed_data';

import '../core/cloudinary.dart';
import '../core/config.dart';
import '../core/database.dart';
import '../sales/sales_access.dart';

/// Something on the Company profile or Change Branch page that could not be done, with the message to show.
class CompanyException implements Exception {
  CompanyException(this.message);
  final String message;
  @override
  String toString() => message;
}

class CompanyInfo {
  const CompanyInfo({required this.id, required this.name, required this.address, required this.email});
  final String id, name, address, email;
}

class UnitInfo {
  const UnitInfo({required this.id, required this.name, required this.address, required this.contact, required this.email, required this.dateFormat});
  final String id, name, address, contact, email, dateFormat;
}

class OfficeInfo {
  const OfficeInfo({required this.id, required this.name, required this.address, this.email, this.phone, this.bin, this.logoKey});
  final String id, name, address;
  final String? email, phone, bin, logoKey;
}

class CompanyProfile {
  const CompanyProfile({required this.company, required this.unit, required this.offices, required this.mayEditCompany, required this.mayEditUnit});
  final CompanyInfo company;
  final UnitInfo unit;
  final List<OfficeInfo> offices;

  /// Edit on the ERP's Company Profile page (the company) and Business Units page (unit and offices).
  final bool mayEditCompany, mayEditUnit;
}

/// A business unit the login may work in.
typedef Branch = ({String id, String name, String email});

/// Configuration › Business Config of the ERP, ported from its company.service,
/// business-unit.service, office.service and office-asset.service: anyone signed in may read,
/// Edit on the page is needed to save, with the ERP's field rules and audit-log rows.
class CompanyApi {
  CompanyApi(this.db, {required this.userId, required this.userName, this.store, Query? query})
      : _query = query,
        _access = SalesAccess(db, userId: userId, query: query);
  final Database db;
  final String userId, userName;

  /// Where logos are kept; null when not set up.
  final CloudinaryStore? store;
  final Query? _query;
  final SalesAccess _access;

  static const _companyPage = '/configuration/business-config/company-profile';
  static const _unitPage = '/configuration/business-config/business-units';

  static final _phone = RegExp(r'^\+?[0-9()\-\s]{5,30}$');
  static final _email = RegExp(r"^[A-Za-z0-9_+'-]+(\.[A-Za-z0-9_+'-]+)*@([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,}$");
  static final _code = RegExp(r'^[A-Za-z0-9-]+$');

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DbException catch (e) {
      throw CompanyException(e.message);
    } on SalesException catch (e) {
      throw CompanyException(e.message);
    }
  }

  Future<T> _transaction<T>(Future<T> Function(Query q) fn) => _query == null ? db.inTransaction(fn) : fn(_query);

  /// The units the login may switch to, and the one it works in.
  Future<({List<Branch> units, Branch current})> branches() => _guard(() async {
        final units = await _access.units();
        if (units.isEmpty) throw CompanyException('Your login has no branch. Ask your administrator to give you one.');
        final mails = {
          for (final r in await _access.q('SELECT id::text AS id, email FROM business_units WHERE id::text = ANY(@ids::text[])', {'ids': [for (final u in units) u.id]})) r['id']: r['email'] as String,
        };
        final all = [for (final u in units) (id: u.id, name: u.name, email: mails[u.id] ?? '')];
        final now = _access.active(units)!.id;
        return (units: all, current: all.firstWhere((u) => u.id == now));
      });

  Future<CompanyProfile> load() => _guard(() async {
        final unit = _access.active(await _access.units());
        if (unit == null) throw CompanyException('Your login has no branch. Ask your administrator to give you one.');
        final r = (await _access.q(
          '''
          SELECT c.id::text AS "companyId", c.name AS company, c.address AS "companyAddress", c.email AS "companyEmail",
                 b.name, b.address, b."contactNumber", b.email, b."dateFormat"::text AS "dateFormat"
            FROM business_units b JOIN companies c ON c.id = b."companyId" WHERE b.id = @id::uuid''',
          {'id': unit.id},
        )).single;
        final offices = await _access.q(
          '''
          SELECT o.id::text AS id, o.name, o.address, o.email, o.phone, o."binNumber", a."storageKey"
            FROM offices o LEFT JOIN office_assets a ON a."officeId" = o.id AND a.kind::text = 'BRAND_LOGO'
           WHERE o."businessUnitId" = @id::uuid ORDER BY o."createdAt"''',
          {'id': unit.id},
        );
        return CompanyProfile(
          company: CompanyInfo(id: r['companyId'] as String, name: r['company'] as String, address: r['companyAddress'] as String, email: r['companyEmail'] as String),
          unit: UnitInfo(
            id: unit.id,
            name: r['name'] as String,
            address: r['address'] as String,
            contact: r['contactNumber'] as String,
            email: r['email'] as String,
            dateFormat: switch (r['dateFormat']) {
              'MM_DD_YYYY_SLASH' => 'MM/DD/YYYY',
              'YYYY_MM_DD_DASH' => 'YYYY-MM-DD',
              'DD_MM_YYYY_DASH' => 'DD-MM-YYYY',
              _ => 'DD/MM/YYYY',
            },
          ),
          offices: [
            for (final o in offices)
              OfficeInfo(id: o['id'] as String, name: o['name'] as String, address: o['address'] as String, email: o['email'] as String?, phone: o['phone'] as String?, bin: o['binNumber'] as String?, logoKey: o['storageKey'] as String?),
          ],
          mayEditCompany: await _access.may(_companyPage, 'edit'),
          mayEditUnit: await _access.may(_unitPage, 'edit'),
        );
      });

  // ── The ERP's field rules (lib/validation/fields.ts) ──

  static String _required(String label, String value, int max) {
    final v = value.trim();
    if (v.isEmpty) throw CompanyException('$label is required.');
    if (v.length > max) throw CompanyException('$label must be at most $max characters.');
    return v;
  }

  static String? _optional(String label, String value, int max) => value.trim().isEmpty ? null : _required(label, value, max);

  static String _mail(String label, String value) {
    if (!_email.hasMatch(value)) throw CompanyException('$label: enter a valid email address.');
    return value;
  }

  static String _number(String label, String value) {
    if (!_phone.hasMatch(value)) throw CompanyException('Enter a valid ${label.toLowerCase()}.');
    return value;
  }

  /// Saves the parts that are given, all or nothing. Names, the date format, modules, terms and
  /// warehouses are not touched.
  Future<void> save({
    ({String id, String address, String email})? company,
    ({String id, String address, String contact, String email})? unit,
    ({String id, String address, String phone, String email, String bin})? office,
  }) =>
      _guard(() async {
        final writes = <(String, Map<String, Object?>, String, String)>[];
        if (company != null) {
          final address = _required('Company address', company.address, 500);
          final mail = _mail('Company mail', _required('Company mail', company.email, 254));
          await _needs(_companyPage, 'the company profile');
          writes.add(('UPDATE companies SET address = @address, email = @email, "updatedAt" = now() WHERE id = @id::uuid RETURNING id', {'id': company.id, 'address': address, 'email': mail}, 'Company Profile', '/api/configuration/company'));
        }
        if (unit != null) {
          final address = _required('Business unit address', unit.address, 500);
          final contact = _number('Business unit contact', _required('Business unit contact', unit.contact, 30));
          final mail = _mail('Business unit mail', _required('Business unit mail', unit.email, 254));
          await _needs(_unitPage, 'business units');
          writes.add((
            'UPDATE business_units SET address = @address, "contactNumber" = @contact, email = @email, "updatedAt" = now() WHERE id = @id::uuid RETURNING id',
            {'id': unit.id, 'address': address, 'contact': contact, 'email': mail},
            'Business Units',
            '/api/configuration/business-units/${unit.id}',
          ));
        }
        if (office != null) {
          final address = _required('Office address', office.address, 500);
          final phone = _optional('Office phone', office.phone, 30);
          if (phone != null) _number('Office phone', phone);
          final mail = _optional('Office email', office.email, 254);
          if (mail != null) _mail('Office email', mail);
          final bin = _optional('BIN number', office.bin, 30);
          if (bin != null && !_code.hasMatch(bin)) throw CompanyException('BIN number may contain only letters, digits and hyphens.');
          await _needs(_unitPage, 'offices');
          writes.add((
            'UPDATE offices SET address = @address, phone = @phone, email = @email, "binNumber" = @bin, "updatedAt" = now() WHERE id = @id::uuid RETURNING id',
            {'id': office.id, 'address': address, 'phone': phone, 'email': mail, 'bin': bin},
            'Offices',
            '/api/configuration/offices/${office.id}',
          ));
        }
        if (writes.isEmpty) return;
        await _transaction((q) async {
          for (final (sql, params, feature, path) in writes) {
            if ((await q(sql, params)).isEmpty) throw CompanyException('It was deleted in the ERP. Open the page again.');
            await _audit(q, feature, path);
          }
        });
      });

  /// Uploads [bytes] as the office's brand logo, the one printed on its documents, under a new
  /// name. The old file stays on Cloudinary: the app may not delete files.
  Future<void> setLogo(String officeId, Uint8List bytes) => _guard(() async {
        await _needs(_unitPage, 'offices');
        final png = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
        final jpg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
        if (!png && !jpg) throw CompanyException('Choose a JPG or PNG logo.');
        if (bytes.length > 1024 * 1024) throw CompanyException('The logo is larger than 1 MB. Choose a smaller one.');
        final store = this.store;
        if (store == null) throw CompanyException('File upload is not set up yet (Cloudinary). Ask your administrator.');
        final random = Random.secure();
        final key = 'offices/$officeId/brand_logo-${[for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}.${png ? 'png' : 'jpg'}';
        try {
          await store.put(key, bytes);
        } on CloudinaryException catch (e) {
          throw CompanyException(e.message.replaceAll('photo', 'logo'));
        }
        await _transaction((q) async {
          await q(
            '''
            INSERT INTO office_assets (id, "officeId", kind, "storageKey", "originalName", "mimeType", "sizeBytes", "updatedAt")
            VALUES (gen_random_uuid(), @office::uuid, 'BRAND_LOGO', @key, @name, @mime, @size, now())
            ON CONFLICT ("officeId", kind) DO UPDATE SET "storageKey" = EXCLUDED."storageKey", "originalName" = EXCLUDED."originalName",
              "mimeType" = EXCLUDED."mimeType", "sizeBytes" = EXCLUDED."sizeBytes", "updatedAt" = now()''',
            {'office': officeId, 'key': key, 'name': png ? 'logo.png' : 'logo.jpg', 'mime': png ? 'image/png' : 'image/jpeg', 'size': bytes.length},
          );
          await _audit(q, 'Offices', '/api/configuration/offices/$officeId/assets/brand-logo');
        });
      });

  /// The logo's picture, or null when there is none to show.
  Future<Uint8List?> logo(String key) async {
    try {
      return await store?.get(key);
    } on CloudinaryException {
      return null;
    }
  }

  Future<void> _needs(String page, String what) async {
    if (!await _access.may(page, 'edit')) throw CompanyException('You may not edit $what. Ask your administrator for it.');
  }

  /// The row the ERP's own save writes in Configuration › System Logs.
  Future<void> _audit(Query q, String feature, String path) => q(
        '''
        INSERT INTO audit_logs (id, feature, "actionType", "userId", "userName", method, path, "entityId", status, "userAgent")
        VALUES (gen_random_uuid(), @feature, 'UPDATE', @user, @name, 'PUT', @path, @entity, 200, @agent)''',
        {
          'feature': feature,
          'user': userId,
          'name': userName,
          'path': path,
          'entity': RegExp(r'[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}').firstMatch(path)?.group(0),
          'agent': 'Bridge One Mobile ${AppConfig.version}',
        },
      );
}
