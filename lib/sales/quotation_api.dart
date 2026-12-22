import 'dart:convert';
import 'dart:math' as math;

import '../core/database.dart';
import '../rtm/order_api.dart' show officeSerialCode;
import 'sales_access.dart';
import 'sales_pricing.dart';

export 'sales_access.dart' show SalesException, SalesScope;
export 'sales_pricing.dart' show ResolvedPrice, round2;

/// Sales › Sales Quotation, ported from the ERP's quotation service
/// (features/sales/quotations: quotation.service.ts, quotation.schema.ts, lib/totals.ts) and
/// the pricing it uses (features/sales/pricing: pricing.service.ts, lib/offers.ts), so a
/// quotation saved here is the one the website would save: same rates, offers, minimum
/// prices, totals and `SQ-<office><YY><MM><00001>` number, waiting for approval (Pending).
class QuotationApi {
  QuotationApi(this.db, {required this.userId, Query? query, this.now}) : _access = SalesAccess(db, userId: userId, query: query),
        _tx = query;
  final Database db;
  final String userId;
  final SalesAccess _access;

  /// A transaction the caller runs this in (the check tool rolls one back); saves open their own otherwise.
  final Query? _tx;

  /// A fixed "now" for checks; the clock otherwise.
  final DateTime? now;

  static const page = '/sales/quotations';

  /// Rows the list returns, as the ERP's LIST_LIMIT.
  static const listLimit = 500;

  /// Customers the picker shows at once (the ERP's CUSTOMER_PAGE); typing narrows the rest.
  static const customerPage = 50;

  /// Days a new quotation stays valid by default.
  static const validityDays = 30;
  static const types = ['Special Price', 'Contract'];
  static const maxTerms = 50;
  static const maxLines = 200;
  static const maxAmount = 999999999999.0;

  /// The ERP's item types (Item Profile).
  static const itemTypes = ['Raw Material', 'Packaging Material', 'Semi-Finished Goods', 'Finished Goods', 'Trading Goods', 'Consumables', 'Spare Parts', 'Asset', 'Service'];

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: page, title: 'Sales Quotation');

  // ── List and detail ────────────────────────────────────────────────────────

  /// The quotations this login may see, newest first (the ERP's listQuotations).
  Future<List<QuotationRow>> list(SalesScope scope, {String search = '', String? status}) => SalesAccess.guard(() async {
    final p = <String, Object?>{'unit': scope.unit.id, 'today': _day(today), 'offices': scope.officeAccess, 'search': '%${search.trim()}%', ...scope.areaParams};
    final filters = <String>[
      if (scope.officeAccess != null) 'q."officeId"::text = ANY(@offices::text[])',
      if (status == 'EXPIRED') 'q.status::text = \'SUBMITTED\' AND q."validTill" < @today::date',
      if (status == 'SUBMITTED') 'q.status::text = \'SUBMITTED\' AND q."validTill" >= @today::date',
      if (status != null && status != 'EXPIRED' && status != 'SUBMITTED') 'q.status::text = @status',
      if (search.trim().isNotEmpty) '(q.number ILIKE @search OR q."contactMobile" ILIKE @search OR q.subject ILIKE @search OR c.name ILIKE @search OR c.code ILIKE @search)',
    ];
    if (status != null) p['status'] = status;
    final rows = await _access.q(
      '''
      SELECT q.id::text AS id, q.number, q.status::text AS status, o.name AS office, c.name AS customer, c.code,
             COALESCE(NULLIF(q."contactMobile", ''), c.phone) AS mobile, q."quotationDate"::text AS date, q."validTill"::text AS "validTill", q."grandTotal"::float8 AS total
        FROM sales_quotations q JOIN customers c ON c.id = q."customerId" JOIN offices o ON o.id = q."officeId"
       WHERE q."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')} ${filters.map((f) => 'AND $f').join(' ')}
       ORDER BY q."quotationDate" DESC, q.number DESC
       LIMIT $listLimit''',
      p,
    );
    return [
      for (final r in rows)
        QuotationRow(
          id: r['id'] as String,
          number: r['number'] as String,
          status: displayStatus(r['status'] as String, r['validTill'] as String, _day(today)),
          office: r['office'] as String,
          customer: r['customer'] as String,
          customerCode: r['code'] as String,
          mobile: r['mobile'] as String?,
          date: DateTime.parse(r['date'] as String),
          validTill: DateTime.parse(r['validTill'] as String),
          total: (r['total'] as num).toDouble(),
        ),
    ];
  });

  /// One quotation with its lines (the ERP's getQuotation); null if this login may not see it.
  Future<QuotationDetail?> detail(SalesScope scope, String id) => SalesAccess.guard(() async {
    final h = await _access.one(
      '''
      SELECT q.id::text AS id, q.number, q.status::text AS status, q."officeId"::text AS "officeId", o.name AS office, c.name AS customer, c.code,
             q."quotationDate"::text AS date, q."validTill"::text AS "validTill", q."contactMobile" AS mobile, q."billingAddress" AS address,
             q."billingContactPerson" AS person, q."billingContactNo" AS "contactNo", q."quotationType" AS type, q."remarksBody"::text AS "remarksBody", q."remarksFooter"::text AS "remarksFooter",
             q.subject, q.reference, q."includingVat", q."termsList"::text AS terms, q."lostReason",
             q."totalQty"::float8 AS qty, q."subTotal"::float8 AS sub, q."discountAmount"::float8 AS disc, q."vatAmount"::float8 AS vat, q."aitAmount"::float8 AS ait, q."grandTotal"::float8 AS total
        FROM sales_quotations q JOIN customers c ON c.id = q."customerId" JOIN offices o ON o.id = q."officeId"
       WHERE q.id = @id::uuid AND q."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}''',
      {'id': id, 'unit': scope.unit.id, ...scope.areaParams},
    );
    if (h == null || !scope.canSeeOffice(h['officeId'] as String)) return null;
    final lines = await _access.q(
      '''
      SELECT i.code, i.name, l.description, l.uom, l.qty::float8 AS qty, l.rate::float8 AS rate, l."discountPercent"::float8 AS "discountPercent",
             l."discountAmount"::float8 AS "discountAmount", l."vatPercent"::float8 AS "vatPercent", l."vatAmount"::float8 AS "vatAmount",
             l."aitPercent"::float8 AS "aitPercent", l."aitAmount"::float8 AS "aitAmount", l.amount::float8 AS amount, l.warranty
        FROM sales_quotation_lines l JOIN items i ON i.id = l."itemId" WHERE l."quotationId" = @id::uuid ORDER BY l."lineNo"''',
      {'id': id},
    );
    return QuotationDetail(
      id: h['id'] as String,
      number: h['number'] as String,
      status: displayStatus(h['status'] as String, h['validTill'] as String, _day(today)),
      office: h['office'] as String,
      customer: h['customer'] as String,
      customerCode: h['code'] as String,
      date: DateTime.parse(h['date'] as String),
      validTill: DateTime.parse(h['validTill'] as String),
      mobile: h['mobile'] as String?,
      address: h['address'] as String?,
      contactPerson: h['person'] as String?,
      contactNo: h['contactNo'] as String?,
      type: h['type'] as String? ?? '',
      remarksBody: plainText(h['remarksBody'] as String?),
      remarksFooter: plainText(h['remarksFooter'] as String?),
      subject: h['subject'] as String?,
      reference: h['reference'] as String?,
      includingVat: h['includingVat'] == true,
      terms: _terms(h['terms'] as String?),
      lostReason: h['lostReason'] as String?,
      totalQty: (h['qty'] as num).toDouble(),
      subTotal: (h['sub'] as num).toDouble(),
      discount: (h['disc'] as num).toDouble(),
      vat: (h['vat'] as num).toDouble(),
      ait: (h['ait'] as num).toDouble(),
      total: (h['total'] as num).toDouble(),
      lines: [
        for (final l in lines)
          SavedLine(
            code: l['code'] as String,
            name: l['name'] as String,
            description: l['description'] as String?,
            uom: l['uom'] as String,
            qty: (l['qty'] as num).toDouble(),
            rate: (l['rate'] as num).toDouble(),
            discountPercent: (l['discountPercent'] as num).toDouble(),
            vatPercent: (l['vatPercent'] as num).toDouble(),
            aitPercent: (l['aitPercent'] as num).toDouble(),
            amount: (l['amount'] as num).toDouble(),
            warranty: l['warranty'] as String?,
          ),
      ],
    );
  });

  /// Typed text as the ERP's rich-text document (a paragraph for each line); null when empty.
  static String? richText(String text) {
    if (text.trim().isEmpty) return null;
    return jsonEncode({
      'type': 'doc',
      'content': [
        for (final line in text.trim().split(RegExp(r'\r?\n')))
          {
            'type': 'paragraph',
            if (line.isNotEmpty) 'content': [{'type': 'text', 'text': line}],
          },
      ],
    });
  }

  /// The words of a rich-text document written in the ERP or here, each block on its own line.
  static String plainText(String? json) {
    if (json == null) return '';
    final lines = <String>[];
    var current = '';
    void flush() {
      if (current.trim().isNotEmpty) lines.add(current.trim());
      current = '';
    }

    void walk(Object? node) {
      if (node is! Map) return;
      if (node['type'] == 'text') {
        current += '${node['text'] ?? ''}';
        return;
      }
      if (node['type'] == 'tableCell' || node['type'] == 'tableHeader') {
        if (current.isNotEmpty) current += '  ';
        for (final cell in (node['content'] as List?) ?? const []) {
          for (final child in (cell is Map ? cell['content'] as List? : null) ?? const []) {
            walk(child);
          }
        }
        return;
      }
      if (node['type'] == 'listItem') {
        flush();
        current = '• ';
        final content = (node['content'] as List?) ?? const [];
        for (final (i, child) in content.indexed) {
          // The first paragraph stays on the bullet's line.
          if (i == 0 && child is Map && child['type'] == 'paragraph') {
            ((child['content'] as List?) ?? const []).forEach(walk);
          } else {
            walk(child);
          }
        }
        flush();
        return;
      }
      flush();
      ((node['content'] as List?) ?? const []).forEach(walk);
      if (node['type'] != 'hardBreak') flush();
    }

    walk(jsonDecode(json));
    flush();
    return lines.join('\n');
  }

  static List<QuotationTerm> _terms(String? json) {
    if (json == null) return const [];
    final value = jsonDecode(json);
    if (value is! List) return const [];
    return [
      for (final t in value)
        if (t is Map && t['text'] is String && (t['text'] as String).trim().isNotEmpty) QuotationTerm(text: (t['text'] as String).trim(), optional: t['optional'] == true),
    ];
  }

  // ── Form masters ───────────────────────────────────────────────────────────

  /// Active customers of the unit in this login's sales area, A–Z: the first [customerPage],
  /// or those whose name, code or phone has [search] (the ERP's customer picker).
  Future<List<QuotationCustomer>> customers(SalesScope scope, {String search = ''}) => _customers(scope, search: search);

  /// One customer as the picker gives it; null when it is off or outside this login's sales area.
  Future<QuotationCustomer?> customer(SalesScope scope, String id) async => (await _customers(scope, id: id)).firstOrNull;

  /// The customer's saved shipping addresses, the default first.
  Future<List<QuotationShipping>> shippingAddresses(SalesScope scope, String customerId) => SalesAccess.guard(() async {
    final rows = await _access.q(
      '''
      SELECT a.label, a.address, a."contactPerson", a."contactNo"
        FROM customer_addresses a JOIN customers c ON c.id = a."customerId"
       WHERE a."customerId" = @id::uuid AND c."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}
       ORDER BY a."isDefault" DESC, a."sortOrder"''',
      {'id': customerId, 'unit': scope.unit.id, ...scope.areaParams},
    );
    return [
      for (final r in rows)
        (label: r['label'] as String? ?? '', address: r['address'] as String, contact: [r['contactPerson'], r['contactNo']].whereType<String>().where((v) => v.trim().isNotEmpty).join(' · ')),
    ];
  });

  Future<List<QuotationCustomer>> _customers(SalesScope scope, {String search = '', String? id}) => SalesAccess.guard(() async {
    final term = search.trim();
    final rows = await _access.q(
      '''
      SELECT c.id::text AS id, c.code, c.name, c.phone, COALESCE(NULLIF(TRIM(c."billingContactNo"), ''), c.phone) AS "contactNo", c.address, c."contactPerson"
        FROM customers c
       WHERE c."businessUnitId" = @unit::uuid AND c."isActive" AND ${scope.areaSql('c')}
             ${id == null ? '' : 'AND c.id = @id::uuid'}
             ${term.isEmpty ? '' : 'AND (c.name ILIKE @term OR c.code ILIKE @term OR c.phone ILIKE @term)'}
       ORDER BY c.name LIMIT $customerPage''',
      {'unit': scope.unit.id, if (term.isNotEmpty) 'term': '%$term%', 'id': ?id, ...scope.areaParams},
    );
    return [
      for (final r in rows)
        QuotationCustomer(
          id: r['id'] as String,
          code: r['code'] as String,
          name: r['name'] as String,
          phone: r['phone'] as String?,
          contactNo: r['contactNo'] as String?,
          address: r['address'] as String?,
          contactPerson: r['contactPerson'] as String?,
        ),
    ];
  });

  /// Items that can be sold, with their category and sub category (level 1 and 2), and the
  /// categories for the filters; plus the unit's default quotation terms.
  Future<QuotationMasters> masters(SalesScope scope) => SalesAccess.guard(() async {
    final unit = {'unit': scope.unit.id};
    final categories = await _access.q('SELECT id::text AS id, "parentId"::text AS parent, level, name FROM item_categories WHERE "businessUnitId" = @unit::uuid ORDER BY name', unit);
    final byId = {for (final c in categories) c['id'] as String: c};
    ({String? category, String? subCategory}) place(String? id) {
      String? l1, l2;
      var node = id == null ? null : byId[id];
      for (var depth = 0; node != null && depth < 10; depth++) {
        if (node['level'] == 1) l1 = node['id'] as String;
        if (node['level'] == 2) l2 = node['id'] as String;
        node = node['parent'] == null ? null : byId[node['parent']];
      }
      return (category: l1, subCategory: l2);
    }

    final items = await _access.q(
      '''
      SELECT id::text AS id, code, name, uom, "itemType", "categoryId"::text AS category, "salesRate"::float8 AS rate, "vatPercent"::float8 AS vat
        FROM items WHERE "businessUnitId" = @unit::uuid AND "isActive" AND "canBeSold" ORDER BY name''',
      unit,
    );
    final terms = await _access.q(
      '''
      SELECT t.content FROM terms_conditions t
       WHERE t."businessUnitId" = @unit::uuid AND t.domain::text = 'SALES' AND t."isDefault"
         AND EXISTS (SELECT 1 FROM term_applicability a WHERE a."termId" = t.id AND a."documentType"::text = 'SALES_QUOTATION')
       ORDER BY t."sortOrder"''',
      unit,
    );
    return QuotationMasters(
      items: [
        for (final i in items)
          () {
            final at = place(i['category'] as String?);
            return QuotationItem(
              id: i['id'] as String,
              code: i['code'] as String,
              name: i['name'] as String,
              uom: i['uom'] as String,
              itemType: i['itemType'] as String?,
              category: at.category,
              subCategory: at.subCategory,
              salesRate: (i['rate'] as num).toDouble(),
              vatPercent: (i['vat'] as num).toDouble(),
            );
          }(),
      ],
      categories: [for (final c in categories) if (c['level'] == 1) (id: c['id'] as String, name: c['name'] as String, parent: null)],
      subCategories: [for (final c in categories) if (c['level'] == 2) (id: c['id'] as String, name: c['name'] as String, parent: c['parent'] as String?)],
      itemTypes: {...itemTypes, for (final i in items) if (i['itemType'] case final String t when t.isNotEmpty) t}.toList(),
      // Each default term is one line; a numbered one loses its number (the ERP's parseTerms).
      terms: [
        for (final t in terms)
          for (final line in (t['content'] as String).split(RegExp(r'\r?\n')))
            if (line.replaceFirst(RegExp(r'^\s*\d+[.)]\s*'), '').trim() case final text when text.isNotEmpty) QuotationTerm(text: text),
      ],
    );
  });

  /// The item's stock in the office's warehouses (sum of the stock ledger); null when this
  /// login's "Hide Stock In Sales" is on.
  Future<double?> stock(SalesScope scope, String officeId, String itemId) => SalesAccess.guard(() async {
    if (scope.hideStock) return null;
    final r = await _access.one(
      'SELECT COALESCE(SUM(s.qty), 0)::float8 AS qty FROM stock_entries s JOIN warehouses w ON w.id = s."warehouseId" WHERE w."officeId" = @office::uuid AND s."itemId" = @item::uuid',
      {'office': officeId, 'item': itemId},
    );
    return round3((r!['qty'] as num).toDouble());
  });

  /// The customer's Sales Config rate for each item at its quantity (customer → customer group
  /// → standard price → price type → sales rate), with the item's VAT and AIT.
  Future<Map<String, ResolvedPrice>> rates(SalesScope scope, {required String officeId, required String customerId, required Map<String, double> qtyOf}) =>
      SalesAccess.guard(() async {
        final pricing = SalesPricing(_access.q);
        final cs = await pricing.customer(scope.unit.id, customerId);
        return pricing.prices(unit: scope.unit.id, officeId: officeId, customerId: customerId, cs: cs, date: today, qtyOf: qtyOf);
      });

  // ── Save ───────────────────────────────────────────────────────────────────

  /// What saving [input] would store: offers applied (best discount, free lines), minimum
  /// prices checked, totals worked out. Throws a [SalesException] the way the ERP would.
  Future<PreparedQuotation> preview(SalesScope scope, QuotationInput input) => SalesAccess.guard(() => _prepare(_access.q, scope, input));

  /// Saves a new quotation as Pending (the ERP's createQuotation) and returns its number.
  Future<({String id, String number})> create(SalesScope scope, QuotationInput input) => SalesAccess.guard(() async {
    if (!scope.may('create')) throw SalesException('You do not have permission to create quotations. Ask your administrator for it.');
    final prepared = await _prepare(_access.q, scope, input);
    Future<T> inTx<T>(Future<T> Function(Query t) fn) => _tx != null ? fn(_tx) : db.inTransaction(fn);
    return inTx((t) async {
      final number = await _number(t, scope.unit.id, input.officeId, input.quotationDate);
      final h = prepared.totals;
      final id = (await t(
        '''
        INSERT INTO sales_quotations (id, "businessUnitId", "officeId", number, "customerId", "salesPersonId", "quotationDate", "validTill", status,
               "contactMobile", "billingAddress", "billingContactPerson", "billingContactNo", reference, subject, "quotationType", "includingVat",
               "remarksBody", "remarksFooter", "termsList", "totalQty", "subTotal", "discountAmount", "vatAmount", "aitAmount", "grandTotal", "createdBy", "updatedAt")
        VALUES (gen_random_uuid(), @unit::uuid, @office::uuid, @number, @customer::uuid, NULL, @date::date, @validTill::date, 'DRAFT',
               @mobile, @address, @person, @contactNo, @reference, @subject, @type, @vat,
               @remarksBody::jsonb, @remarksFooter::jsonb, @terms::jsonb, @qty, @sub, @disc, @vatAmt, @ait, @total, @by, now())
        RETURNING id::text AS id''',
        {
          'unit': scope.unit.id,
          'office': input.officeId,
          'number': number,
          'customer': input.customerId,
          'date': _day(input.quotationDate),
          'validTill': _day(input.validTill),
          'mobile': _text(input.contactMobile),
          'address': _text(input.billingAddress),
          'person': _text(input.billingContactPerson),
          'contactNo': _text(input.billingContactNo),
          'reference': _text(input.reference),
          'subject': _text(input.subject),
          'type': input.quotationType,
          'vat': input.includingVat,
          'remarksBody': richText(input.remarksBody),
          'remarksFooter': richText(input.remarksFooter),
          'terms': input.terms.isEmpty ? null : jsonEncode([for (final term in input.terms) {'text': term.text, 'optional': term.optional}]),
          'qty': h.totalQty,
          'sub': h.subTotal,
          'disc': h.discountAmount,
          'vatAmt': h.vatAmount,
          'ait': h.aitAmount,
          'total': h.grandTotal,
          'by': userId,
        },
      )).single['id'] as String;
      for (final (n, l) in prepared.lines.indexed) {
        final f = h.lines[n];
        await t(
          '''
          INSERT INTO sales_quotation_lines (id, "quotationId", "lineNo", "itemId", description, uom, qty, rate, "discountPercent", "discountAmount",
                 "vatPercent", "vatAmount", "aitPercent", "aitAmount", amount, warranty, "deliveryDate")
          VALUES (gen_random_uuid(), @q::uuid, @no, @item::uuid, @description, @uom, @qty, @rate, @discP, @disc, @vatP, @vat, @aitP, @ait, @amount, @warranty, NULL)''',
          {
            'q': id,
            'no': n + 1,
            'item': l.itemId,
            'description': _text(l.description),
            'uom': l.uom,
            'qty': l.qty,
            'rate': l.rate,
            'discP': l.discountPercent,
            'disc': f.discountAmount,
            'vatP': l.vatPercent,
            'vat': f.vatAmount,
            'aitP': l.aitPercent,
            'ait': f.aitAmount,
            'amount': f.amount,
            'warranty': _text(l.warranty),
          },
        );
      }
      return (id: id, number: number);
    });
  });

  /// The ERP's quotationInputSchema checks, with its messages.
  static String? validate(QuotationInput input) {
    if (input.officeId.isEmpty) return 'Office is required.';
    if (input.customerId.isEmpty) return 'Customer is required.';
    if (input.validTill.isBefore(input.quotationDate)) return 'Valid Till Date cannot be before the Create Date.';
    final phone = RegExp(r'^\+?[0-9()\-\s]{5,30}$');
    for (final (label, value) in [('Mobile no.', input.contactMobile), ('Billing Contact No', input.billingContactNo)]) {
      final v = value.trim();
      if (v.isNotEmpty && !phone.hasMatch(v)) return 'Enter a valid ${label.toLowerCase()}.';
    }
    for (final (label, value, max) in [
      ('Billing Address', input.billingAddress, 500),
      ('Billing Contact Person', input.billingContactPerson, 150),
      ('Reference', input.reference, 150),
      ('Subject', input.subject, 300),
    ]) {
      if (value.trim().length > max) return '$label must be at most $max characters.';
    }
    if (!types.contains(input.quotationType)) return 'Select a quotation type from the list.';
    if (input.terms.length > maxTerms) return 'At most $maxTerms terms.';
    if (input.terms.any((t) => t.text.length > 1000)) return 'A term can be at most 1000 characters.';
    if (input.lines.isEmpty) return 'At least one item is required in the quotation.';
    if (input.lines.length > maxLines) return 'At most $maxLines items.';
    for (final l in input.lines) {
      final e = validateLine(l);
      if (e != null) return e;
    }
    return null;
  }

  /// The checks on one line (the ERP's quotationLineSchema).
  static String? validateLine(QuotationLineInput l) {
    if (!(l.qty > 0)) return 'Qty must be more than 0.';
    if (l.qty > maxAmount) return 'Qty is too large.';
    if (!(l.rate > 0)) return 'Unit Price must be more than 0.';
    if (l.rate > maxAmount) return 'Unit Price is too large.';
    for (final (label, v) in [('Discount %', l.discountPercent), ('VAT %', l.vatPercent), ('AIT %', l.aitPercent)]) {
      if (v < 0) return '$label cannot be negative.';
      if (v > 100) return '$label can be at most 100.';
    }
    if (l.warranty.trim().length > 100) return 'Warranty must be at most 100 characters.';
    return null;
  }

  /// Checks office, customer and items, applies Sales Config offers and minimum prices, and
  /// works out the stored lines and totals (the ERP's prepare).
  Future<PreparedQuotation> _prepare(Query q, SalesScope scope, QuotationInput input) async {
    final invalid = validate(input);
    if (invalid != null) throw SalesException(invalid);
    final unit = scope.unit.id;
    if (!scope.canSeeOffice(input.officeId) || !scope.offices.any((o) => o.id == input.officeId)) throw SalesException('Office not found.');

    final customer = (await q('SELECT c."isActive" FROM customers c WHERE c.id = @id::uuid AND c."businessUnitId" = @unit::uuid AND ${scope.areaSql('c')}', {'id': input.customerId, 'unit': unit, ...scope.areaParams})).firstOrNull;
    if (customer == null) throw SalesException('Customer does not belong to the office\'s business unit.');
    if (customer['isActive'] != true) throw SalesException('Customer is disabled.');

    final itemIds = {for (final l in input.lines) l.itemId}.toList();
    final items = {
      for (final i in await q('SELECT id::text AS id, uom, "isActive", code, name FROM items WHERE id::text = ANY(@ids::text[]) AND "businessUnitId" = @unit::uuid', {'ids': itemIds, 'unit': unit})) i['id'] as String: i,
    };
    for (final id in itemIds) {
      final i = items[id];
      if (i == null) throw SalesException('An item does not belong to the office\'s business unit.');
      if (i['isActive'] != true) throw SalesException('A selected item is disabled.');
    }

    // Sales Config: offer discounts and free items; minimum sales price.
    final pricing = SalesPricing(q);
    final cs = await pricing.customer(unit, input.customerId);
    // Quotations take item offers only; a Special Discount is an order's invoice discount.
    final rules = [for (final r in (await pricing.offers(unit, cs, input.quotationDate)).rules) if (r.kind != 'SPECIAL_DISCOUNT') r];
    final candidates = computeOffers(rules, const []).freeItemIds;
    final isOfferLine = [for (final l in input.lines) l.discountPercent >= 100 && candidates.contains(l.itemId)];
    final paid = [
      for (final (n, l) in input.lines.indexed)
        if (!isOfferLine[n]) l,
    ];
    final offers = computeOffers(rules, [for (final l in paid) (itemId: l.itemId, qty: l.qty, unitPrice: l.rate, discountPercent: l.discountPercent)]);
    final qtyOf = <String, double>{};
    for (final l in paid) {
      qtyOf[l.itemId] = (qtyOf[l.itemId] ?? 0) + l.qty;
    }
    for (final f in offers.free) {
      qtyOf[f.itemId] = qtyOf[f.itemId] ?? 0;
    }
    final prices = await pricing.prices(unit: unit, officeId: input.officeId, customerId: input.customerId, cs: cs, date: input.quotationDate, qtyOf: qtyOf);
    final offerPercent = {for (final d in offers.discounts) d.itemId: d.percent};
    final paidLines = [for (final l in paid) l.copyWith(discountPercent: math.max(l.discountPercent, offerPercent[l.itemId] ?? 0))];

    for (final l in paidLines) {
      final min = prices[l.itemId]?.minSalesPrice;
      if (l.discountPercent < 100 && min != null && l.rate + 1e-9 < min) {
        final i = items[l.itemId]!;
        throw SalesException('${i['code']} - ${i['name']}: unit price ${_plain(l.rate)} is below the minimum sales price ${_plain(min)} (Standard Price Setup).');
      }
    }

    final freeIds = [for (final f in offers.free) if (!items.containsKey(f.itemId)) f.itemId];
    if (freeIds.isNotEmpty) {
      for (final i in await q('SELECT id::text AS id, uom, "isActive", code, name FROM items WHERE id::text = ANY(@ids::text[]) AND "businessUnitId" = @unit::uuid', {'ids': freeIds, 'unit': unit})) {
        items[i['id'] as String] = i;
      }
    }
    final freeLines = [
      for (final f in offers.free)
        if (items[f.itemId]?['isActive'] == true)
          QuotationLineInput(
            itemId: f.itemId,
            description: 'Free (${f.offerName})'.length > 500 ? 'Free (${f.offerName})'.substring(0, 500) : 'Free (${f.offerName})',
            qty: f.qty,
            rate: prices[f.itemId]?.rate ?? 0,
            discountPercent: 100,
          ),
    ];
    final lines = [
      for (final l in [...paidLines, ...freeLines])
        PreparedLine(
          itemId: l.itemId,
          code: items[l.itemId]!['code'] as String,
          name: items[l.itemId]!['name'] as String,
          uom: items[l.itemId]!['uom'] as String,
          description: l.description,
          qty: l.qty,
          rate: l.rate,
          discountPercent: l.discountPercent,
          vatPercent: l.vatPercent,
          aitPercent: l.aitPercent,
          warranty: l.warranty,
          free: freeLines.contains(l),
        ),
    ];
    return PreparedQuotation(lines: lines, totals: quotationTotals(lines, includingVat: input.includingVat), offerDiscounts: offers.discounts);
  }

  /// `SQ-<office><YY><MM><00001>`: one counter per office and month (the ERP's
  /// officeDocumentNumber → issueMonthlySequenceNumber), inside the saving transaction.
  Future<String> _number(Query t, String unit, String officeId, DateTime date) async {
    final office = (await t('SELECT code, name FROM offices WHERE id = @id::uuid', {'id': officeId})).firstOrNull;
    final code = (office?['code'] as String?)?.trim() ?? '';
    final officeCode = officeSerialCode(code.isEmpty ? (office?['name'] as String?) : code);
    final seq = await t(
      '''
      INSERT INTO document_sequences ("businessUnitId", "docType", year, "lastNumber", "updatedAt") VALUES (@unit::uuid, @type, @period, 1, now())
      ON CONFLICT ("businessUnitId", "docType", year) DO UPDATE SET "lastNumber" = document_sequences."lastNumber" + 1, "updatedAt" = now()
      RETURNING "lastNumber"''',
      {'unit': unit, 'type': 'SALES_QUOTATION_$officeCode', 'period': date.year * 100 + date.month},
    );
    final yy = (date.year % 100).toString().padLeft(2, '0'), mm = date.month.toString().padLeft(2, '0');
    return 'SQ-$officeCode$yy$mm${(seq.single['lastNumber'] as int).toString().padLeft(5, '0')}';
  }
}

// ── Pure rules (shared by the form's live preview and saving) ─────────────────

/// One line: Base = qty × rate, Discount = Base × disc %, Taxable = Base − Discount,
/// VAT = Taxable × VAT %, AIT = Taxable × AIT %, Total = Taxable + VAT + AIT. When prices
/// include VAT the taxable amount is first taken out of them (the ERP's lineFigures).
LineFigures lineFigures(QuotationLineInput l, {required bool includingVat}) {
  final base = round2(l.qty * l.rate);
  final discount = round2(base * l.discountPercent / 100);
  final afterDiscount = base - discount;
  final taxable = includingVat ? afterDiscount / (1 + l.vatPercent / 100) : afterDiscount;
  final vat = round2(includingVat ? afterDiscount - taxable : taxable * l.vatPercent / 100);
  final ait = round2(taxable * l.aitPercent / 100);
  return LineFigures(base: base, discountAmount: discount, vatAmount: vat, aitAmount: ait, amount: round2(taxable + vat + ait));
}

/// Quotation totals: sums of the lines (the ERP's quotationTotals).
QuotationTotals quotationTotals(List<QuotationLineInput> lines, {required bool includingVat}) {
  final figures = [for (final l in lines) lineFigures(l, includingVat: includingVat)];
  double sum(double Function(LineFigures) pick) => round2(figures.fold(0.0, (t, f) => t + pick(f)));
  return QuotationTotals(
    lines: figures,
    totalQty: (lines.fold(0.0, (t, l) => t + l.qty) * 1000).roundToDouble() / 1000,
    subTotal: sum((f) => f.base),
    discountAmount: sum((f) => f.discountAmount),
    vatAmount: sum((f) => f.vatAmount),
    aitAmount: sum((f) => f.aitAmount),
    grandTotal: sum((f) => f.amount),
  );
}

/// Stored status → what users see: an approved quotation past its validity is Expired.
String displayStatus(String status, String validTill, String today) => status == 'SUBMITTED' && validTill.compareTo(today) < 0 ? 'EXPIRED' : status;

/// The ERP's labels (Managerium's): DRAFT = Pending, SUBMITTED = Approved, LOST = Reject.
const quotationStatusLabels = {'DRAFT': 'Pending', 'SUBMITTED': 'Approved', 'ORDERED': 'Ordered', 'LOST': 'Reject', 'CANCELLED': 'Cancelled', 'EXPIRED': 'Expired'};

String _day(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String? _text(String? v) {
  final t = v?.trim() ?? '';
  return t.isEmpty ? null : t;
}

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

// ── Types ────────────────────────────────────────────────────────────────────

class QuotationTerm {
  const QuotationTerm({required this.text, this.optional = false});
  final String text;
  final bool optional;
}

class QuotationRow {
  const QuotationRow({required this.id, required this.number, required this.status, required this.office, required this.customer, required this.customerCode, this.mobile, required this.date, required this.validTill, required this.total});
  final String id, number, status, office, customer, customerCode;
  final String? mobile;
  final DateTime date, validTill;
  final double total;
}

class SavedLine {
  const SavedLine({required this.code, required this.name, this.description, required this.uom, required this.qty, required this.rate, required this.discountPercent, required this.vatPercent, required this.aitPercent, required this.amount, this.warranty});
  final String code, name, uom;
  final String? description, warranty;
  final double qty, rate, discountPercent, vatPercent, aitPercent, amount;
}

class QuotationDetail {
  const QuotationDetail({
    required this.id,
    required this.number,
    required this.status,
    required this.office,
    required this.customer,
    required this.customerCode,
    required this.date,
    required this.validTill,
    this.mobile,
    this.address,
    this.contactPerson,
    this.contactNo,
    this.type = '',
    this.remarksBody = '',
    this.remarksFooter = '',
    this.subject,
    this.reference,
    required this.includingVat,
    required this.terms,
    this.lostReason,
    required this.totalQty,
    required this.subTotal,
    required this.discount,
    required this.vat,
    required this.ait,
    required this.total,
    required this.lines,
  });
  final String id, number, status, office, customer, customerCode;
  final DateTime date, validTill;
  final String type, remarksBody, remarksFooter;
  final String? mobile, address, contactPerson, contactNo, subject, reference, lostReason;
  final bool includingVat;
  final List<QuotationTerm> terms;
  final double totalQty, subTotal, discount, vat, ait, total;
  final List<SavedLine> lines;
}

typedef QuotationShipping = ({String label, String address, String contact});

class QuotationCustomer {
  const QuotationCustomer({required this.id, required this.code, required this.name, this.phone, this.contactNo, this.address, this.contactPerson});
  final String id, code, name;
  final String? phone, contactNo, address, contactPerson;

  /// "20062411116 - 1000 Limited-Savar (01750683604)", as the picker lists it.
  String get label => '${code.isEmpty ? '' : '$code - '}$name${phone == null || phone!.isEmpty ? '' : ' ($phone)'}';
}

class QuotationItem {
  const QuotationItem({required this.id, required this.code, required this.name, required this.uom, this.itemType, this.category, this.subCategory, required this.salesRate, required this.vatPercent});
  final String id, code, name, uom;
  final String? itemType, category, subCategory;
  final double salesRate, vatPercent;
}

typedef Category = ({String id, String name, String? parent});

class QuotationMasters {
  const QuotationMasters({required this.items, required this.categories, required this.subCategories, required this.itemTypes, required this.terms});
  final List<QuotationItem> items;
  final List<Category> categories, subCategories;
  final List<String> itemTypes;
  final List<QuotationTerm> terms;
}

class QuotationLineInput {
  const QuotationLineInput({required this.itemId, this.description, required this.qty, required this.rate, this.discountPercent = 0, this.vatPercent = 0, this.aitPercent = 0, this.warranty = ''});
  final String itemId;
  final String? description;
  final double qty, rate, discountPercent, vatPercent, aitPercent;
  final String warranty;

  QuotationLineInput copyWith({double? qty, double? rate, double? discountPercent, double? vatPercent, double? aitPercent, String? warranty}) => QuotationLineInput(
        itemId: itemId,
        description: description,
        qty: qty ?? this.qty,
        rate: rate ?? this.rate,
        discountPercent: discountPercent ?? this.discountPercent,
        vatPercent: vatPercent ?? this.vatPercent,
        aitPercent: aitPercent ?? this.aitPercent,
        warranty: warranty ?? this.warranty,
      );
}

class QuotationInput {
  const QuotationInput({
    required this.officeId,
    required this.customerId,
    required this.quotationDate,
    required this.validTill,
    this.contactMobile = '',
    this.billingAddress = '',
    this.billingContactPerson = '',
    this.billingContactNo = '',
    this.reference = '',
    this.subject = '',
    this.quotationType = 'Special Price',
    this.remarksBody = '',
    this.remarksFooter = '',
    this.includingVat = false,
    this.terms = const [],
    required this.lines,
  });
  final String officeId, customerId;
  final DateTime quotationDate, validTill;
  final String contactMobile, billingAddress, billingContactPerson, billingContactNo, reference, subject, quotationType, remarksBody, remarksFooter;
  final bool includingVat;
  final List<QuotationTerm> terms;
  final List<QuotationLineInput> lines;
}

class PreparedLine extends QuotationLineInput {
  const PreparedLine({
    required super.itemId,
    required this.code,
    required this.name,
    required this.uom,
    super.description,
    required super.qty,
    required super.rate,
    super.discountPercent,
    super.vatPercent,
    super.aitPercent,
    super.warranty,
    this.free = false,
  });
  final String code, name, uom;

  /// Free goods an offer gives.
  final bool free;
}

class PreparedQuotation {
  const PreparedQuotation({required this.lines, required this.totals, required this.offerDiscounts});
  final List<PreparedLine> lines;
  final QuotationTotals totals;
  final List<({String itemId, double percent, String offerName})> offerDiscounts;
}

class LineFigures {
  const LineFigures({required this.base, required this.discountAmount, required this.vatAmount, required this.aitAmount, required this.amount});
  final double base, discountAmount, vatAmount, aitAmount, amount;
}

class QuotationTotals {
  const QuotationTotals({required this.lines, required this.totalQty, required this.subTotal, required this.discountAmount, required this.vatAmount, required this.aitAmount, required this.grandTotal});
  final List<LineFigures> lines;
  final double totalQty, subTotal, discountAmount, vatAmount, aitAmount, grandTotal;
}
