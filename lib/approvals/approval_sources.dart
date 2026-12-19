/// The document types of the ERP's Multilayer Approval (features/approvals/server/summary.service.ts):
/// each one's pending documents, as one SELECT that yields
/// `id, reference, "createdAt", unit, amount` (and, for a document approved through another
/// pipeline, `"stageFeature", "stageDoc", "stageUnit", "stageAmount"`).
///
/// Every query filters on `@units` (the business units the login may use) and returns the oldest
/// first. Status columns are compared normalised ("Pending", "PENDING", "Pending Approval" …).
class ApprovalSource {
  const ApprovalSource({required this.id, required this.module, required this.label, required this.href, required this.feature, required this.pending, required this.select, this.approveKeys, this.decidable = false, this.production = false, this.pipelineOnly = false});
  final String id;
  final String module;
  final String label;

  /// The ERP page: its Approve permission decides who may approve here.
  final String href;

  /// Approval Setup feature name (null: no pipeline, single layer).
  final String? feature;

  /// Pending statuses, normalised (upper case, `_` for spaces).
  final List<String> pending;

  /// `SELECT … FROM … WHERE <scope> AND $_pending` (without ORDER BY / LIMIT).
  final String select;

  /// Pages whose Approve lets one decide (default: [href]).
  final List<String>? approveKeys;

  /// Whether the app can approve or reject it (otherwise it is decided in the ERP).
  final bool decidable;

  /// Production orders keep their own stages (production_order_approvals).
  final bool production;

  /// The ERP has no page for it: only the approvers its pipeline names (or the master) decide.
  final bool pipelineOnly;

  List<String> get approvePages => approveKeys ?? [href];
}

/// `status` of alias `t` (or [column]) is one of `@pending`.
String _isPending([String column = 't.status']) => "upper(regexp_replace(trim($column::text), '[[:space:]-]+', '_', 'g')) = ANY(@pending::text[])";

const _inUnits = 't."businessUnitId"::text = ANY(@units::text[])';
const _officeInUnits = 't."officeId" IN (SELECT id FROM offices WHERE "businessUnitId"::text = ANY(@units::text[]))';
const _employeeInUnits = 'o."businessUnitId"::text = ANY(@units::text[])';

String _simple(String table, String reference, {String? amount, String extra = '', String status = 't.status'}) =>
    'SELECT t.id::text AS id, $reference AS reference, t."createdAt", t."businessUnitId"::text AS unit, ${amount ?? 'NULL'}::float8 AS amount FROM $table t WHERE $_inUnits $extra AND ${_isPending(status)}';

String _employee(String table, String reference) => '''SELECT t.id::text AS id, e."employeeCode" || ' — ' || e.name $reference AS reference, t."createdAt", o."businessUnitId"::text AS unit, NULL::float8 AS amount
       FROM $table t JOIN employees e ON e.id = t."employeeId" JOIN offices o ON o.id = e."officeId" WHERE $_employeeInUnits AND ${_isPending()}''';

String _inventory(String type) => _simple('inventory_documents', 't.number', extra: "AND t.type::text = '$type'");

const approvalSources = <ApprovalSource>[
  // ── Purchase ──
  ApprovalSource(id: 'purchase-requisition', module: 'Purchase', label: 'Purchase Requisition', href: '/purchase/requisitions', feature: 'Purchase Requisition', pending: ['PENDING'], select: r'PR', decidable: true),
  ApprovalSource(id: 'purchase-order', module: 'Purchase', label: 'Purchase Order', href: '/purchase/orders', feature: 'Purchase Order', pending: ['PENDING'], select: r'PO', decidable: true),
  ApprovalSource(id: 'goods-receipt', module: 'Purchase', label: 'Goods Receipt', href: '/purchase/receive', feature: 'Goods Receipt', pending: ['DRAFT'], select: r'GR'),
  ApprovalSource(id: 'purchase-return', module: 'Purchase', label: 'Purchase Return', href: '/purchase/returns', feature: 'Purchase Return', pending: ['SUBMITTED'], select: r'PRET'),
  ApprovalSource(id: 'supplier-bill', module: 'Purchase', label: 'Supplier Bill', href: '/purchase/supplier-payments', feature: 'Payment Approval', pending: ['PENDING'], select: r'SB'),
  ApprovalSource(id: 'supplier-payment', module: 'Purchase', label: 'Supplier Payment', href: '/purchase/supplier-payments', feature: 'Payment Approval', pending: ['DRAFT'], select: r'SP'),
  // ── Sales ──
  ApprovalSource(id: 'sales-order', module: 'Sales', label: 'Sales Order', href: '/sales/orders', feature: 'Sales Order', pending: ['PENDING_APPROVAL'], select: r'SO', decidable: true),
  ApprovalSource(id: 'sales-return', module: 'Sales', label: 'Sales Return', href: '/sales/returns', feature: 'Sales Return', pending: ['DRAFT'], select: r'SR'),
  // ── Inventory ──
  ApprovalSource(id: 'stock-adjustment', module: 'Inventory', label: 'Stock Adjustment', href: '/inventory/stock-adjustment', feature: 'Stock Adjustment', pending: ['PENDING'], select: r'INV:STOCK_UPDATE'),
  ApprovalSource(id: 'transfer-request', module: 'Inventory', label: 'Transfer Request', href: '/inventory/transfer-request', feature: 'Transfer Request', pending: ['PENDING'], select: r'INV:TRANSFER_REQUEST', decidable: true),
  ApprovalSource(id: 'store-requisition', module: 'Inventory', label: 'Store Requisition', href: '/inventory/store-requisition', feature: 'Store Requisition', pending: ['PENDING'], select: r'INV:STORE_REQUISITION', decidable: true),
  ApprovalSource(id: 'item-conversion', module: 'Inventory', label: 'Item Stock Conversion', href: '/inventory/item-stock-conversion', feature: 'Inventory Item Conversion', pending: ['PENDING'], select: r'INV:CONVERSION'),
  // ── Asset Management ──
  ApprovalSource(id: 'asset-requisition', module: 'Asset Management', label: 'Asset Requisition', href: '/assets/requisitions', feature: 'Asset Requisition', pending: ['PENDING'], select: r'AREQ'),
  ApprovalSource(id: 'asset-purchase-order', module: 'Asset Management', label: 'Asset Purchase Order', href: '/assets/purchase-orders', feature: 'Asset Purchase Order', pending: ['PENDING'], select: r'APO'),
  ApprovalSource(id: 'asset-transfer', module: 'Asset Management', label: 'Asset Transfer', href: '/assets/transfers', feature: 'Asset Transfer', pending: ['PENDING_APPROVAL'], select: r'ATR'),
  ApprovalSource(id: 'asset-capitalization', module: 'Asset Management', label: 'Asset Capitalization', href: '/assets/capitalization', feature: 'Asset Capitalization', pending: ['PENDING_APPROVAL'], select: r'ACAP'),
  ApprovalSource(id: 'asset-revaluation', module: 'Asset Management', label: 'Asset Revaluation', href: '/assets/revaluation', feature: 'Asset Revaluation', pending: ['PENDING_APPROVAL'], select: r'AREV'),
  ApprovalSource(id: 'asset-disposal', module: 'Asset Management', label: 'Asset Disposal', href: '/assets/disposal', feature: 'Asset Disposal', pending: ['PENDING_APPROVAL'], select: r'ADIS'),
  ApprovalSource(id: 'asset-maintenance', module: 'Asset Management', label: 'Asset Maintenance', href: '/assets/maintenance', feature: 'Asset Maintenance', pending: ['PENDING_APPROVAL'], select: r'AMNT'),
  // ── Production ──
  ApprovalSource(id: 'production-order', module: 'Production', label: 'Production Order', href: '/production/orders', feature: 'Production Order', pending: ['PENDING_APPROVAL'], select: r'PROD', production: true),
  // ── Accounts ──
  ApprovalSource(id: 'journal-voucher', module: 'Accounts', label: 'Journal Voucher', href: '/accounts/journal', feature: 'Journal Voucher', pending: ['PENDING'], select: r'JV', decidable: true),
  ApprovalSource(id: 'expense', module: 'Accounts', label: 'Expense', href: '/accounts/expenses', feature: 'Expense', pending: ['PENDING'], select: r'EXP'),
  ApprovalSource(id: 'fund-transfer', module: 'Accounts', label: 'Fund Transfer', href: '/accounts/fund-transfers', feature: 'Fund Transfer', pending: ['SUBMITTED', 'PENDING_APPROVAL', 'PENDING'], select: r'FT'),
  ApprovalSource(id: 'budget', module: 'Accounts', label: 'Budget', href: '/accounts/budget', feature: null, pending: ['SUBMITTED', 'PENDING'], select: r'BUD'),
  // ── HR & Payroll ──
  ApprovalSource(id: 'attendance-location', module: 'HR & Payroll', label: 'Attendance Register Location', href: '', feature: 'Attendance Register Location', pending: ['PENDING'], select: r'PLACE', decidable: true, pipelineOnly: true),
  ApprovalSource(id: 'attendance-device', module: 'HR & Payroll', label: 'Attendance Register Device', href: '', feature: 'Attendance Register Device', pending: ['PENDING'], select: r'PHONE', decidable: true, pipelineOnly: true),
  ApprovalSource(
    id: 'employee-leave',
    module: 'HR & Payroll',
    label: 'Employee Leave',
    href: '/hrm/self-service/leave-movement',
    feature: 'Employee Leave',
    pending: ['PENDING'],
    select: r'LEAVE',
    approveKeys: ['/hrm/self-service/leave-movement', '/hrm/governance/pending-approval'],
    decidable: true,
  ),
  ApprovalSource(
    id: 'employee-movement',
    module: 'HR & Payroll',
    label: 'Employee Movement',
    href: '/hrm/self-service/leave-movement',
    feature: 'Employee Movement',
    pending: ['PENDING'],
    select: r'MOVE',
    approveKeys: ['/hrm/self-service/leave-movement', '/hrm/governance/pending-approval'],
    decidable: true,
  ),
  ApprovalSource(id: 'employee-attendance', module: 'HR & Payroll', label: 'Employee Attendance', href: '/hrm/governance/pending-approval', feature: 'Employee Attendance', pending: ['PENDING'], select: r'ATT', decidable: true),
  ApprovalSource(id: 'overtime', module: 'HR & Payroll', label: 'Overtime', href: '/hrm/overtime', feature: 'Overtime', pending: ['PENDING'], select: r'OT'),
  ApprovalSource(id: 'salary-sheet', module: 'HR & Payroll', label: 'Salary Sheet', href: '/hrm/payroll', feature: 'Salary Sheet', pending: ['UNDER_PROCESSING'], select: r'PAY'),
  ApprovalSource(id: 'bonus', module: 'HR & Payroll', label: 'Bonus', href: '/hrm/compensation/bonus', feature: 'Bonus', pending: ['PENDING'], select: r'BONUS'),
  ApprovalSource(id: 'salary-increment', module: 'HR & Payroll', label: 'Salary Increment', href: '/hrm/talent/increment', feature: 'Salary Increment', pending: ['PENDING'], select: r'INC'),
  // ── RTM ──
  ApprovalSource(id: 'rtm-outlet', module: 'RTM', label: 'Outlet Setup', href: '/rtm/outlet-setup', feature: 'Outlet Setup Approval', pending: ['PENDING'], select: r'OUTLET', decidable: true),
  ApprovalSource(id: 'rtm-stock-transfer', module: 'RTM', label: 'Distributor Stock Transfer', href: '/rtm/distributor-stock-transfer-request', feature: 'Distributor Stock Transfer', pending: ['PENDING'], select: r'RST'),
  ApprovalSource(id: 'rtm-stock-adjustment', module: 'RTM', label: 'Distributor Stock Adjustment', href: '/rtm/distributor-stock-adjustment', feature: 'Distributor Stock Adjustment', pending: ['PENDING'], select: r'RSA'),
  ApprovalSource(id: 'rtm-tour-plan', module: 'RTM', label: 'Tour Plan', href: '/rtm/tour-plan-setup', feature: 'Tour Plan', pending: ['PENDING'], select: r'TOUR'),
  ApprovalSource(id: 'rtm-layer-transfer', module: 'RTM', label: 'Sales Layer Transfer', href: '/rtm/sales-layer-transfer', feature: 'Sales Layer Transfer', pending: ['PENDING'], select: r'SLT'),
];

/// The SELECT of a source (by its key in [approvalSources]).
String sourceSql(ApprovalSource s) {
  final key = s.select;
  if (key.startsWith('INV:')) return _inventory(key.substring(4));
  return switch (key) {
    'PR' => _simple('purchase_requisitions', 't.number', amount: 't."totalEstimated"'),
    'PO' => _simple('purchase_orders', 't.number', amount: 't."totalAmount"'),
    'GR' => _simple('goods_receipts', 't.number', amount: 't."totalAmount"'),
    'PRET' => _simple('purchase_returns', 't.number', amount: 't."totalAmount"'),
    'SB' => _simple('supplier_bills', 't.number', amount: 't.amount'),
    'SP' => _simple('supplier_payments', 't.number', amount: 't.amount'),
    'SO' => _simple('sales_orders', 't.number', amount: 't."salesTotal"'),
    'SR' => _simple('sales_returns', 't.number', amount: 't."totalAmount"'),
    'AREQ' => _simple('asset_requisitions', '''t."requisitionNo" || ' — ' || t."itemName"''', amount: 't."estimatedBudget"'),
    'APO' => _simple('asset_purchase_orders', '''t."poNumber" || ' — ' || t."supplierName"''', amount: 't."totalAmount"'),
    'ATR' => _simple('asset_transfers', '''t."transferNo" || ' — ' || t."transferType"::text''', amount: '(SELECT a."netBookValue" FROM assets a WHERE a.id = t."assetId")'),
    'ACAP' => _simple('asset_capitalizations', '''t."capitalizationNo" || ' — ' || t."assetName"''', amount: 't."capitalizedValue"'),
    'AREV' => _simple('asset_valuations', '''t."valuationNo" || ' — ' || t."assetName"''', amount: 'abs(t."adjustmentAmount")'),
    'ADIS' => _simple('asset_disposals', '''t."disposalNo" || ' — ' || t."assetName"''', amount: 't."netBookValue"'),
    'AMNT' => _simple('asset_maintenance', '''t."workOrderNo" || ' — ' || t."assetName"''', amount: 't."totalCost"'),
    'PROD' => _simple('production_orders', 't.number'),
    // An advance collection's voucher waits on the "Sales Collection" stages of its collection.
    'JV' =>
      '''SELECT t.id::text AS id,
                CASE WHEN t."sourceType" = 'SALES_COLLECTION' THEN t."voucherNumber" || ' — Advance ' || coalesce(t."referenceNumber", '') || ' (' || to_char(t."totalDebit", 'FM999999999990.00') || ')' ELSE t."voucherNumber" END AS reference,
                t."createdAt", (SELECT f."businessUnitId"::text FROM offices f WHERE f.id = t."officeId") AS unit, t."totalDebit"::float8 AS amount,
                CASE WHEN t."sourceType" = 'SALES_COLLECTION' AND c.id IS NOT NULL THEN 'Sales Collection' END AS "stageFeature",
                c.id::text AS "stageDoc", c."businessUnitId"::text AS "stageUnit", c.amount::float8 AS "stageAmount"
           FROM journal_vouchers t LEFT JOIN sales_collections c ON t."sourceType" = 'SALES_COLLECTION' AND c.id = t."sourceId"
          WHERE $_officeInUnits AND ${_isPending()}''',
    'EXP' => 'SELECT t.id::text AS id, t."expenseNumber" AS reference, t."createdAt", (SELECT f."businessUnitId"::text FROM offices f WHERE f.id = t."officeId") AS unit, t.amount::float8 AS amount FROM expense_records t WHERE $_officeInUnits AND ${_isPending()}',
    'FT' =>
      '''SELECT t.id::text AS id, t."transferNumber" AS reference, t."createdAt", (SELECT f."businessUnitId"::text FROM offices f WHERE f.id = t."fromOfficeId") AS unit, t."requestedAmount"::float8 AS amount FROM fund_transfers t
          WHERE (t."fromOfficeId" IN (SELECT id FROM offices WHERE "businessUnitId"::text = ANY(@units::text[])) OR t."toOfficeId" IN (SELECT id FROM offices WHERE "businessUnitId"::text = ANY(@units::text[]))) AND ${_isPending()}''',
    'BUD' =>
      '''SELECT t.id::text AS id, t."budgetCode" || ' — ' || t."budgetName" AS reference, t."createdAt", NULL::text AS unit, NULL::float8 AS amount FROM budgets t
          WHERE $_officeInUnits AND ${_isPending('t."approvalStatus"')}''',
    'PLACE' => _employee('employee_attendance_locations', "|| ' · ' || t.name || ' (within ' || t.\"radiusM\" || ' m)'"),
    'PHONE' => _employee('employee_devices', "|| ' · ' || t.\"deviceName\""),
    'LEAVE' => _employee('leave_applications', "|| ' · ' || t.\"leaveType\""),
    'MOVE' => _employee('movement_applications', ''),
    'ATT' => _employee('attendance_adjustments', "|| ' · ' || to_char(t.date, 'YYYY-MM-DD')"),
    'OT' =>
      '''SELECT t.id::text AS id, e."employeeCode" || ' — ' || e.name AS reference, t."createdAt", (SELECT f."businessUnitId"::text FROM offices f WHERE f.id = t."officeId") AS unit, NULL::float8 AS amount
           FROM overtime_entries t JOIN employees e ON e.id = t."employeeId" JOIN offices o ON o.id = e."officeId" WHERE $_employeeInUnits AND ${_isPending()}''',
    'PAY' =>
      '''SELECT t.id::text AS id, t.reference || ' · ' || coalesce(f.name, '') || ' · ' || t.month AS reference, t."createdAt", t."businessUnitId"::text AS unit, t."totalNet"::float8 AS amount
           FROM payroll_batches t LEFT JOIN offices f ON f.id = t."officeId" WHERE $_inUnits AND ${_isPending()}''',
    'BONUS' =>
      '''SELECT t.id::text AS id, t.name AS reference, t."createdAt", (SELECT f."businessUnitId"::text FROM offices f WHERE f.id = t."officeId") AS unit, t."totalAmount"::float8 AS amount FROM bonus_runs t
          WHERE (t."officeId" IS NULL OR $_officeInUnits) AND ${_isPending()}''',
    'INC' => _employee('salary_increments', "|| ' · ' || t.\"incrementType\"::text"),
    'OUTLET' => _simple('rtm_outlets', '''t.code || ' · ' || t.name''', status: 't."approvalStatus"'),
    'RST' => _simple('rtm_stock_transfers', 't.number'),
    'RSA' => _simple('rtm_stock_adjustments', 't.number'),
    'TOUR' =>
      '''SELECT t.id::text AS id, e."employeeCode" || ' — ' || e.name AS reference, t."createdAt", t."businessUnitId"::text AS unit, NULL::float8 AS amount
           FROM rtm_tour_plans t JOIN employees e ON e.id = t."employeeId" WHERE $_inUnits AND ${_isPending()}''',
    'SLT' => _simple('rtm_layer_transfers', 't.number'),
    _ => throw ArgumentError('Unknown approval source $key'),
  };
}

/// One query for the pending documents of [sources]: each source's oldest [take], tagged with
/// its id in `source`, in one round trip.
String unionSql(List<ApprovalSource> sources, int take) => [
  for (final (i, s) in sources.indexed)
    '''(SELECT '${s.id}' AS source, x.id, x.reference, x."createdAt", x.unit, x.amount, ${s.select == 'JV' ? 'x."stageFeature", x."stageDoc", x."stageUnit", x."stageAmount"' : 'NULL::text AS "stageFeature", NULL::text AS "stageDoc", NULL::text AS "stageUnit", NULL::float8 AS "stageAmount"'}
        FROM (${sourceSql(s).replaceAll('@pending', '@pending$i')}) x ORDER BY x."createdAt" LIMIT $take)''',
].join('\nUNION ALL\n');
