/// What the details page of each category shows, read from the ERP's own tables: who made the
/// document, its fields, its amounts, its lines and its files.
enum FieldKind { text, date, money, number }

class DocField {
  const DocField(this.label, this.sql, [this.kind = FieldKind.text]);
  final String label;
  final String sql;
  final FieldKind kind;
}

class DocSpec {
  const DocSpec(this.table, {this.by = _creator, this.fields = const [], this.amounts = const [], this.lines, this.linesTitle = 'Items', this.files});
  final String table;

  /// SQL of who made it (a name, or a user id that is looked up).
  final String by;
  final List<DocField> fields;
  final List<DocField> amounts;

  /// `SELECT title, sub, label, amount` of the document's lines, for `@id`.
  final String? lines;
  final String linesTitle;

  /// `SELECT name, mime, key` of the document's files, for `@id`.
  final String? files;
}

const _d = FieldKind.date, _m = FieldKind.money, _n = FieldKind.number;

/// "createdBy" holds a user id on some documents and a name on others.
const _creator = '''coalesce((SELECT u.name FROM users u WHERE u.id::text = t."createdBy"), t."createdBy")''';
const _employee = '''(SELECT e.name FROM employees e WHERE e.id = t."employeeId")''';
const _office = DocField('Office Name', '(SELECT f.name FROM offices f WHERE f.id = t."officeId")');
const _employeeOffice = DocField('Office Name', '(SELECT f.name FROM employees e JOIN offices f ON f.id = e."officeId" WHERE e.id = t."employeeId")');
const _employeeCode = DocField('Employee ID', '(SELECT e."employeeCode" FROM employees e WHERE e.id = t."employeeId")');
const _warehouse = DocField('Warehouse', '(SELECT w.name FROM warehouses w WHERE w.id = t."warehouseId")');
const _supplier = DocField('Supplier', '(SELECT s.name FROM suppliers s WHERE s.id = t."supplierId")');
const _customer = DocField('Customer', '''(SELECT c.code || ' - ' || c.name FROM customers c WHERE c.id = t."customerId")''');

/// The purchase history the ERP keeps in the notes ("[2026-12-05 … SUBMITTED by …]") left out.
const _notes = DocField('Remarks', r'''trim(regexp_replace(t.notes, '(^|\n)\[[^\n]*', '', 'g'))''');

/// Quantity without trailing zeros.
String _qty(String column) => "trim_scale($column::numeric)::text";

/// Lines that carry the item's code and name.
String _named(String table, String parent, String qty, String uom, String rate, String amount, {String sub = 'l.remarks'}) =>
    '''SELECT l."itemCode" || ' - ' || l."itemName" AS title, $sub AS sub, ${_qty(qty)} || ' ' || coalesce($uom, '') || ' × ' || to_char($rate, 'FM999,999,999,990.00') AS label, ($amount)::float8 AS amount
         FROM $table l WHERE l."$parent" = @id::uuid ORDER BY l."lineNo"''';

/// Lines that carry only the item's id.
String _items(String table, String parent, {String label = '', String amount = 'NULL', String sub = 'NULL'}) =>
    '''SELECT i.code || ' - ' || i.name AS title, $sub AS sub, ${label.isEmpty ? "${_qty('l.qty')} || ' ' || coalesce(i.uom, '')" : label} AS label, ($amount)::float8 AS amount
         FROM $table l JOIN items i ON i.id = l."itemId" WHERE l."$parent" = @id::uuid ORDER BY l."lineNo"''';

String _qtyRate(String uom) => "${_qty('l.qty')} || ' ' || coalesce($uom, '') || ' × ' || to_char(l.rate, 'FM999,999,999,990.00')";

const _accountsFile = '''SELECT a."originalName" AS name, a."mimeType" AS mime, a."storageKey" AS key FROM accounts_attachments a JOIN''';

final _inventory = DocSpec(
  'inventory_documents',
  fields: const [
    DocField('Transaction Date', 't."docDate"', _d),
    DocField('Expected Date', 't."expectedDate"', _d),
    DocField('From Warehouse', '''(SELECT f.name || ' · ' || w.name FROM warehouses w JOIN offices f ON f.id = w."officeId" WHERE w.id = t."warehouseId")'''),
    DocField('To Warehouse', '''(SELECT f.name || ' · ' || w.name FROM warehouses w JOIN offices f ON f.id = w."officeId" WHERE w.id = t."toWarehouseId")'''),
    DocField('Type', 't.subtype::text'),
    DocField('Person', 't."partyName"'),
    DocField('Reference', 't.reference'),
    DocField('Remarks', 't.remarks'),
  ],
  lines: _items('inventory_document_lines', 'documentId', sub: 'l.remarks'),
  files: '''$_accountsFile inventory_documents t ON a.id::text = t.meta->>'attachment' WHERE t.id = @id::uuid''',
);

/// The details of every category, by [ApprovalSource.id].
final approvalSpecs = <String, DocSpec>{
  // ── Purchase ──
  'purchase-requisition': DocSpec(
    'purchase_requisitions',
    by: 't."requestedBy"',
    fields: const [DocField('Requisition Date', 't."requisitionDate"', _d), DocField('Required Date', 't."requiredDate"', _d), _office, _warehouse, DocField('Department', 't.department'), DocField('Priority', 't.priority::text'), _notes],
    amounts: const [DocField('Estimated Amount', 't."totalEstimated"', _m)],
    lines: _named('purchase_requisition_lines', 'requisitionId', 'l.quantity', 'l.uom', 'l."estimatedUnitPrice"', 'l."lineTotal"'),
  ),
  'purchase-order': DocSpec(
    'purchase_orders',
    fields: const [DocField('Order Date', 't."orderDate"', _d), DocField('Delivery Date', 't."expectedDeliveryDate"', _d), _supplier, _office, _warehouse, DocField('Reference', 't."referenceNumber"'), DocField('Payment Terms', 't."paymentTerms"'), DocField('Delivery Terms', 't."deliveryTerms"'), _notes],
    amounts: const [DocField('Subtotal', 't.subtotal', _m), DocField('Total Amount', 't."totalAmount"', _m)],
    lines: _named('purchase_order_lines', 'orderId', 'l.quantity', 'l.uom', 'l."unitPrice"', 'l."lineTotal"'),
  ),
  'goods-receipt': DocSpec(
    'goods_receipts',
    by: 't."receivedBy"',
    fields: const [DocField('Receive Date', 't."receiveDate"', _d), DocField('Purchase Order', '(SELECT p.number FROM purchase_orders p WHERE p.id = t."orderId")'), _supplier, _office, _warehouse, DocField('Challan No', 't."challanNumber"'), DocField('Supplier Invoice', 't."supplierInvoiceNumber"'), DocField('Remarks', 't.remarks')],
    amounts: const [DocField('Received Qty', 't."totalReceivedQty"', _n), DocField('Total Amount', 't."totalAmount"', _m)],
    lines: _named('goods_receipt_lines', 'receiptId', 'l."acceptedQty"', 'l.uom', 'l."unitPrice"', 'l."lineTotal"'),
  ),
  'purchase-return': DocSpec(
    'purchase_returns',
    fields: const [DocField('Return Date', 't."returnDate"', _d), DocField('Goods Receipt', '(SELECT g.number FROM goods_receipts g WHERE g.id = t."receiptId")'), _supplier, _office, _warehouse, DocField('Reason', 't.reason')],
    amounts: const [DocField('Return Qty', 't."totalQty"', _n), DocField('Total Amount', 't."totalAmount"', _m)],
    lines: _named('purchase_return_lines', 'returnId', 'l.qty', 'l.uom', 'l."unitPrice"', 'l.amount', sub: 'l.reason'),
  ),
  'supplier-bill': const DocSpec(
    'supplier_bills',
    fields: [DocField('Bill Date', 't."billDate"', _d), DocField('Due Date', 't."dueDate"', _d), _supplier, DocField('Goods Receipt', '(SELECT g.number FROM goods_receipts g WHERE g.id = t."receiptId")'), DocField('Remarks', 't.remarks')],
    amounts: [DocField('Bill Amount', 't.amount', _m)],
  ),
  'supplier-payment': const DocSpec(
    'supplier_payments',
    fields: [DocField('Payment Date', 't."paymentDate"', _d), DocField('Payment Method', 't.method::text'), _supplier, _office, DocField('Reference', 't."referenceNumber"'), DocField('Remarks', 't.remarks')],
    amounts: [DocField('Payment Amount', 't.amount', _m)],
  ),
  // ── Sales ──
  'sales-order': DocSpec(
    'sales_orders',
    fields: const [DocField('Order Date', 't."orderDate"', _d), DocField('Payment Method', 't."paymentMethod"::text'), _customer, _office, DocField('Sales Person', '(SELECT p.name FROM sales_persons p WHERE p.id = t."salesPersonId")'), DocField('Shipping Address', 't."shippingAddress"'), DocField('Remarks', 't.remarks')],
    amounts: const [DocField('Discount', 't."discountAmount"', _m), DocField('Total Amount', 't."salesTotal"', _m)],
    lines: _items('sales_order_lines', 'orderId', label: "${_qty('l.qty')} || ' ' || coalesce(l.uom, '') || ' × ' || to_char(l.\"unitPrice\", 'FM999,999,999,990.00')", amount: 'l."lineTotal"'),
  ),
  'sales-return': DocSpec(
    'sales_returns',
    fields: const [DocField('Return Date', 't."returnDate"', _d), DocField('Delivery', '(SELECT d.number FROM sales_deliveries d WHERE d.id = t."deliveryId")'), _customer, _office, _warehouse, DocField('Reason', 't.reason'), DocField('Remarks', 't.remarks')],
    amounts: const [DocField('Return Qty', 't."totalQty"', _n), DocField('Total Amount', 't."totalAmount"', _m)],
    lines: _items('sales_return_lines', 'returnId', label: _qtyRate('l.uom'), amount: 'l.amount', sub: 'l.reason'),
  ),
  // ── Inventory ──
  'stock-adjustment': _inventory,
  'transfer-request': _inventory,
  'store-requisition': _inventory,
  'item-conversion': _inventory,
  // ── Asset Management ──
  'asset-requisition': const DocSpec(
    'asset_requisitions',
    by: 't."requestedByName"',
    fields: [DocField('Required Date', 't."requiredDate"', _d), DocField('Priority', 't.priority::text'), _office, DocField('Department', 't.department'), DocField('Item', 't."itemName"'), DocField('Quantity', 't.quantity', _n), DocField('Specification', 't.specification'), DocField('Purpose', 't.purpose')],
    amounts: [DocField('Estimated Budget', 't."estimatedBudget"', _m)],
  ),
  'asset-purchase-order': DocSpec(
    'asset_purchase_orders',
    fields: const [DocField('Order Date', 't."orderDate"', _d), DocField('Delivery Date', 't."expectedDeliveryDate"', _d), DocField('Supplier', 't."supplierName"'), DocField('Office Name', 't."officeName"'), DocField('Payment Terms', 't."paymentTerms"'), DocField('Remarks', 't.remarks')],
    amounts: const [DocField('Subtotal', 't.subtotal', _m), DocField('Total Amount', 't."totalAmount"', _m)],
    lines: '''SELECT l."itemName" AS title, l.specification AS sub, ${_qty('l.quantity')} || ' × ' || to_char(l."unitPrice", 'FM999,999,999,990.00') AS label, l."lineTotal"::float8 AS amount FROM asset_purchase_order_lines l WHERE l."orderId" = @id::uuid''',
  ),
  'asset-transfer': const DocSpec(
    'asset_transfers',
    fields: [
      DocField('Transfer Date', 't."transferDate"', _d),
      DocField('Transfer Type', 't."transferType"::text'),
      DocField('Asset', '''(SELECT a."assetTag" || ' - ' || a."assetName" FROM assets a WHERE a.id = t."assetId")'''),
      DocField('From Office', '(SELECT f.name FROM offices f WHERE f.id = t."fromOfficeId")'),
      DocField('To Office', '(SELECT f.name FROM offices f WHERE f.id = t."toOfficeId")'),
      DocField('From Employee', 't."fromEmployeeName"'),
      DocField('To Employee', 't."toEmployeeName"'),
      DocField('Reason', 't.reason'),
    ],
  ),
  'asset-capitalization': const DocSpec(
    'asset_capitalizations',
    fields: [DocField('Capitalization Date', 't."capitalizationDate"', _d), DocField('Asset Tag', 't."assetTag"'), DocField('Asset', 't."assetName"'), DocField('Remarks', 't.remarks')],
    amounts: [DocField('Acquisition Cost', 't."acquisitionCost"', _m), DocField('Capitalized Value', 't."capitalizedValue"', _m)],
  ),
  'asset-revaluation': const DocSpec(
    'asset_valuations',
    fields: [DocField('Valuation Date', 't."valuationDate"', _d), DocField('Valuation Type', 't."valuationType"::text'), DocField('Asset', '''t."assetTag" || ' - ' || t."assetName"'''), DocField('Valuer', 't."valuerName"'), DocField('Remarks', 't.remarks')],
    amounts: [DocField('Previous Value', 't."previousNbv"', _m), DocField('New Value', 't."newValue"', _m)],
  ),
  'asset-disposal': const DocSpec(
    'asset_disposals',
    fields: [DocField('Disposal Date', 't."disposalDate"', _d), DocField('Method', 't."disposalMethod"::text'), DocField('Asset', '''t."assetTag" || ' - ' || t."assetName"'''), DocField('Buyer', 't."buyerName"'), DocField('Reason', 't."disposalReason"')],
    amounts: [DocField('Book Value', 't."netBookValue"', _m), DocField('Sale Proceeds', 't."saleProceeds"', _m)],
  ),
  'asset-maintenance': const DocSpec(
    'asset_maintenance',
    fields: [DocField('Scheduled Date', 't."scheduledDate"', _d), DocField('Type', 't."maintenanceType"::text'), DocField('Asset', '''t."assetTag" || ' - ' || t."assetName"'''), DocField('Vendor', 't."serviceVendor"'), DocField('Technician', 't."assignedTechnician"'), DocField('Problem', 't."problemDescription"')],
    amounts: [DocField('Labour Cost', 't."laborCost"', _m), DocField('Total Cost', 't."totalCost"', _m)],
  ),
  // ── Production ──
  'production-order': DocSpec(
    'production_orders',
    fields: const [DocField('Order Date', 't."orderDate"', _d), DocField('Production Date', 't."productionDate"', _d), DocField('Product', '''(SELECT i.code || ' - ' || i.name FROM items i WHERE i.id = t."itemId")'''), _customer, _office, _warehouse, DocField('Narration', 't.narration')],
    amounts: const [DocField('Order Qty', 't."orderQty"', _n), DocField('Unit Cost', 't."unitCost"', _m)],
    lines: _items('production_order_materials', 'orderId', label: "${_qty('l."requiredQty"')} || ' ' || coalesce(l.uom, '')"),
    linesTitle: 'Materials',
  ),
  // ── Accounts ──
  'journal-voucher': const DocSpec(
    'journal_vouchers',
    by: '''coalesce((SELECT u.name FROM sales_collections c JOIN users u ON u.id::text = c."createdBy" WHERE t."sourceType" = 'SALES_COLLECTION' AND c.id = t."sourceId"), t."preparedBy", t."createdBy")''',
    fields: [
      DocField('Transaction Date', 't."transactionDate"', _d),
      DocField('Transaction Type', '''coalesce((SELECT CASE WHEN c."voucherType"::text = 'CASH_RECEIVE' THEN 'Cash Receive Voucher' ELSE 'Bank Receive Voucher' END FROM sales_collections c WHERE t."sourceType" = 'SALES_COLLECTION' AND c.id = t."sourceId"), t."transType", t."journalType")'''),
      DocField('Office Name', 't."officeName"'),
      DocField('Reference', 't."referenceNumber"'),
      DocField('Employee', 't."employeeName"'),
      DocField('Project', 't."projectName"'),
      DocField('Narration', 't.narration'),
    ],
    amounts: [DocField('Debit', 't."totalDebit"', _m), DocField('Credit', 't."totalCredit"', _m)],
    lines: '''SELECT concat_ws(' - ', nullif(l."accountCode", ''), l."accountName") AS title, coalesce(l."partnerName", l.narration) AS sub, CASE WHEN l.debit > 0 THEN 'Debit' ELSE 'Credit' END AS label,
                     (CASE WHEN l.debit > 0 THEN l.debit ELSE l.credit END)::float8 AS amount
                FROM journal_voucher_lines l WHERE l."voucherId" = @id::uuid ORDER BY l.debit > 0 DESC, l."lineNo"''',
    linesTitle: 'Journal Details',
    files: '''$_accountsFile journal_vouchers t ON a.id = t."attachmentId" WHERE t.id = @id::uuid
              UNION ALL
              SELECT a."originalName", a."mimeType", a."storageKey" FROM sales_collection_attachments a JOIN journal_vouchers t ON t."sourceType" = 'SALES_COLLECTION' AND a."collectionId" = t."sourceId" WHERE t.id = @id::uuid''',
  ),
  'expense': const DocSpec(
    'expense_records',
    by: 't."employeeName"',
    fields: [DocField('Expense Date', 't.date', _d), DocField('Expense Type', 't."expenseType"'), DocField('Office Name', 't."officeName"'), DocField('Payee', 't."payeeName"'), DocField('Payment Method', 't."paymentMethod"'), DocField('Reference', 't."referenceNumber"'), DocField('Description', 't.description')],
    amounts: [DocField('Expense Amount', 't.amount', _m)],
    lines: '''SELECT concat_ws(' - ', nullif(l."accountCode", ''), l."accountName") AS title, l.remarks AS sub, l."subGl" AS label, l.amount::float8 AS amount FROM expense_lines l WHERE l."expenseId" = @id::uuid ORDER BY l."lineNo"''',
    linesTitle: 'Expense Details',
    files: '$_accountsFile expense_records t ON a.id = t."attachmentId" WHERE t.id = @id::uuid',
  ),
  'fund-transfer': const DocSpec(
    'fund_transfers',
    by: 't."responsiblePerson"',
    fields: [DocField('Request Date', 't."requestDate"', _d), DocField('Expected Date', 't."expectedDate"', _d), DocField('From Office', 't."fromOfficeName"'), DocField('From Account', 't."fromAccountName"'), DocField('To Office', 't."toOfficeName"'), DocField('To Account', 't."toAccountName"'), DocField('Purpose', 't.purpose')],
    amounts: [DocField('Requested Amount', 't."requestedAmount"', _m)],
  ),
  'budget': const DocSpec(
    'budgets',
    fields: [DocField('Budget Year', 't."budgetYear"::text'), DocField('Budget Type', 't."budgetType"'), DocField('Office Name', 't."officeName"'), DocField('Cost Center', 't."costCenterName"'), DocField('Remarks', 't.remarks')],
    amounts: [DocField('Total Budget', 't."totalBudgetAmount"', _m)],
    lines: '''SELECT concat_ws(' - ', nullif(l."accountCode", ''), l."accountName") AS title, l.remarks AS sub, l."costCenterName" AS label, l."allocatedAmount"::float8 AS amount FROM budget_lines l WHERE l."budgetId" = @id::uuid''',
    linesTitle: 'Budget Details',
  ),
  // ── HR & Payroll ──
  'attendance-location': const DocSpec(
    'employee_attendance_locations',
    by: _employee,
    fields: [_employeeCode, DocField('Radius', '''t."radiusM" || ' m' '''), _employeeOffice, DocField('Location', 't.name'), DocField('Home Office', '''CASE WHEN t."isHomeOffice" THEN 'Yes' ELSE 'No' END''')],
  ),
  'attendance-device': const DocSpec('employee_devices', by: _employee, fields: [_employeeCode, DocField('Platform', 't.platform'), _employeeOffice, DocField('Phone', 't."deviceName"'), DocField('Device ID', 't."deviceId"')]),
  'employee-leave': const DocSpec(
    'leave_applications',
    by: _employee,
    fields: [DocField('From Date', 't."fromDate"', _d), DocField('To Date', 't."toDate"', _d), _employeeCode, _employeeOffice, DocField('Leave Type', 't."leaveType"'), DocField('Days', 't.days', _n), DocField('Location', 't.location'), DocField('Reason', 't.reason')],
  ),
  'employee-movement': const DocSpec(
    'movement_applications',
    by: _employee,
    fields: [DocField('From Date', 't."fromDate"', _d), DocField('To Date', 't."toDate"', _d), _employeeCode, _employeeOffice, DocField('Movement Type', 't."movementType"'), DocField('Time', '''t."startTime" || ' - ' || t."endTime"'''), DocField('Location', 't.location'), DocField('Reason', 't.reason')],
  ),
  'employee-attendance': const DocSpec(
    'attendance_adjustments',
    by: _employee,
    fields: [DocField('Attendance Date', 't.date', _d), _employeeCode, _employeeOffice, DocField('Original Status', 't."originalStatus"'), DocField('Requested Status', 't."requestedStatus"'), DocField('In Time', 't."inTime"'), DocField('Out Time', 't."outTime"'), DocField('Remarks', 't.remarks')],
  ),
  'overtime': const DocSpec('overtime_entries', by: _employee, fields: [DocField('Date', 't.date', _d), _employeeCode, _employeeOffice, DocField('Overtime Minutes', 't.minutes', _n), DocField('In Time', 't."inTime"'), DocField('Out Time', 't."outTime"'), DocField('Reason', 't.reason')]),
  'salary-sheet': const DocSpec(
    'payroll_batches',
    by: 't."createdByName"',
    fields: [DocField('From Date', 't."fromDate"', _d), DocField('To Date', 't."toDate"', _d), _office, DocField('Salary Type', 't."salaryType"'), DocField('Month', 't.month'), DocField('Employees', 't."employeeCount"', _n), DocField('Description', 't.description')],
    amounts: [DocField('Total Gross', 't."totalGross"', _m), DocField('Total Net', 't."totalNet"', _m)],
    lines: '''SELECT l."employeeCode" || ' - ' || l."employeeName" AS title, l.designation AS sub, 'Net Payable' AS label, l."netPayable"::float8 AS amount FROM payroll_batch_lines l WHERE l."batchId" = @id::uuid ORDER BY l.sl''',
    linesTitle: 'Employees',
  ),
  'bonus': const DocSpec(
    'bonus_runs',
    by: 't."createdByName"',
    fields: [DocField('Bonus Date', 't."bonusDate"', _d), DocField('Policy', 't."policyName"'), _office, DocField('Employees', 't."employeeCount"', _n)],
    amounts: [DocField('Total Amount', 't."totalAmount"', _m)],
    lines: '''SELECT l."employeeCode" || ' - ' || l."employeeName" AS title, l."officeName" AS sub, 'Bonus' AS label, l.amount::float8 AS amount FROM bonus_lines l WHERE l."bonusRunId" = @id::uuid ORDER BY l."employeeName"''',
    linesTitle: 'Employees',
  ),
  'salary-increment': const DocSpec(
    'salary_increments',
    by: 't."createdByName"',
    fields: [DocField('Effective Date', 't."effectiveDate"', _d), DocField('Increment Type', 't."incrementType"::text'), DocField('Employee', _employee), _employeeOffice, DocField('Remarks', 't.remarks')],
    amounts: [DocField('Previous Gross', 't."previousGross"', _m), DocField('New Gross', 't."newGross"', _m)],
  ),
  // ── RTM ──
  'rtm-outlet': const DocSpec(
    'rtm_outlets',
    fields: [
      DocField('Owner', 't."ownerName"'),
      DocField('Phone', 't.phone'),
      DocField('Outlet', 't.name'),
      DocField('Address', 't.address'),
      DocField('Distributor', '(SELECT c.name FROM customers c WHERE c.id = t."distributorId")'),
      DocField('Route', '(SELECT a.name FROM sales_areas a WHERE a.id = t."routeId")'),
      DocField('Channel', '(SELECT c.name FROM rtm_channels c WHERE c.id = t."channelId")'),
    ],
    amounts: [DocField('Credit Limit', 't."creditLimit"', _m)],
  ),
  'rtm-stock-transfer': DocSpec(
    'rtm_stock_transfers',
    by: 't."requestedBy"',
    fields: const [DocField('Request Date', 't."requestDate"', _d), DocField('From Distributor', '(SELECT c.name FROM customers c WHERE c.id = t."fromDistributorId")'), DocField('To Distributor', '(SELECT c.name FROM customers c WHERE c.id = t."toDistributorId")'), DocField('Remarks', 't.remarks')],
    lines: _items('rtm_stock_transfer_lines', 'transferId'),
  ),
  'rtm-stock-adjustment': DocSpec(
    'rtm_stock_adjustments',
    fields: const [DocField('Adjustment Date', 't."adjustDate"', _d), DocField('Distributor', '(SELECT c.name FROM customers c WHERE c.id = t."distributorId")'), DocField('Reason', 't.reason'), DocField('Remarks', 't.remarks')],
    lines: _items('rtm_stock_adjustment_lines', 'adjustmentId', label: _qtyRate('i.uom'), amount: 'l.qty * l.rate', sub: 'l.remarks'),
  ),
  'rtm-tour-plan': const DocSpec(
    'rtm_tour_plans',
    by: _employee,
    fields: [DocField('Plan Date', 't."planDate"', _d), DocField('Time', '''concat_ws(' - ', t."startTime", t."endTime")'''), DocField('Route', '(SELECT a.name FROM sales_areas a WHERE a.id = t."routeId")'), DocField('Distributor', '(SELECT c.name FROM customers c WHERE c.id = t."distributorId")'), DocField('Activity', 't.activity'), DocField('Purpose', 't.purpose'), DocField('Remarks', 't.remarks')],
  ),
  'rtm-layer-transfer': const DocSpec(
    'rtm_layer_transfers',
    by: 't."requestedBy"',
    fields: [
      DocField('Transfer Date', 't."transferDate"', _d),
      DocField('Type', 't.type::text'),
      DocField('Employee', _employee),
      DocField('From', '(SELECT n.name FROM sales_territory_nodes n WHERE n.id = t."sourceNodeId")'),
      DocField('To', '(SELECT n.name FROM sales_territory_nodes n WHERE n.id = t."destinationNodeId")'),
      DocField('Remarks', 't.remarks'),
    ],
  ),
};

/// Who made each document of a category: `id, by` for `@ids`.
String creatorsSql(DocSpec s) => 'SELECT t.id::text AS id, ${s.by} AS by FROM ${s.table} t WHERE t.id = ANY(@ids::uuid[])';

/// The document's header, fields (`f0` …) and amounts (`a0` …), for `@id`.
String detailsSql(DocSpec s) {
  String column(DocField f, String name) => switch (f.kind) {
    FieldKind.text => '(${f.sql})::text AS $name',
    FieldKind.date => '(${f.sql})::date AS $name',
    _ => '(${f.sql})::float8 AS $name',
  };
  return 'SELECT ${[
    '${s.by} AS by',
    't."createdAt" AS created',
    for (final (i, f) in s.fields.indexed) column(f, 'f$i'),
    for (final (i, f) in s.amounts.indexed) column(f, 'a$i'),
  ].join(', ')} FROM ${s.table} t WHERE t.id = @id::uuid';
}

typedef DocValue = ({String label, String value});
typedef DocLine = ({String title, String? sub, String? label, double? amount});
typedef DocFile = ({String name, String mime, String key});

/// A pending document in full.
class ApprovalDetails {
  const ApprovalDetails({required this.createdAt, this.createdBy, this.fields = const [], this.amounts = const [], this.lines = const [], this.linesTitle = 'Items', this.files = const [], this.place});
  final String? createdBy;
  final DateTime createdAt;
  final List<DocValue> fields;
  final List<DocValue> amounts;
  final List<DocLine> lines;
  final String linesTitle;
  final List<DocFile> files;

  /// Where an Attendance Register Location is.
  final ({double latitude, double longitude, int radiusM})? place;

  double totalOf(String label) => lines.where((l) => l.label == label).fold(0, (n, l) => n + (l.amount ?? 0));
  double get total => lines.fold(0, (n, l) => n + (l.amount ?? 0));
  bool get isJournal => linesTitle == 'Journal Details';
}
