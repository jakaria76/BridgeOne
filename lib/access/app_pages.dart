import 'access_pages.dart';

/// Account as this app uses it: the pages of its Account menu, then what its approvals ask for.
/// The keys stay the ERP's own: the ERP refuses to save a person holding a key it does not know.
const appAccountPages = <AccessPage>[
  (key: '/accounts', label: 'Accounts Dashboard', card: null),
  (key: '/accounts/other-reports', label: 'Daily Summary Report', card: 'Other Reports on the website'),
  (key: '/accounts/expenses', label: 'Expense & Advance', card: null),
  (key: '/sales/reports', label: 'Customer Due & Sales Ageing', card: 'Same permission as Sales Report'),
  (key: '/accounts/journal', label: 'Journal Voucher', card: 'For Multi-layer approvals'),
  (key: '/accounts/fund-transfers', label: 'Fund Transfer', card: 'For Multi-layer approvals'),
  (key: '/accounts/budget', label: 'Budget', card: 'For Multi-layer approvals'),
];

/// Sales as this app uses it, in the order of its Sales menu. Pages that open with one ERP
/// permission are one line.
const appSalesPages = <AccessPage>[
  (key: '/sales/dashboard', label: 'Sales Dashboard', card: null),
  (key: '/sales/quotations', label: 'Sales Quotation', card: null),
  (key: '/sales/orders', label: 'Sales Order & Product Gallery', card: null),
  (key: '/sales/deliveries', label: 'Sales Delivery', card: null),
  (key: '/sales/returns', label: 'Sales Return', card: null),
  (key: '/sales/collections', label: 'Sales Collection & Advance Collection', card: null),
  (key: '/sales/targets', label: 'Sales Target', card: null),
  (key: '/configuration/entity-master-data/item-profile', label: 'Item List', card: 'Same permission as Item Profile and Item Master'),
  (key: '/sales/reports', label: 'Sales Report & Analytics', card: 'Also opens Customer Due and Sales Ageing'),
];

/// RTM as this app uses it: the pages of its Route to Market menu, then what its approvals ask for.
const appRtmPages = <AccessPage>[
  (key: '/rtm/dashboard', label: 'RTM Dashboard', card: null),
  (key: '/rtm/retail-order', label: 'Retail Order', card: null),
  (key: '/rtm/collection', label: 'Retail Collection', card: null),
  (key: '/rtm/delivery', label: 'Retail Delivery', card: null),
  (key: '/rtm/outlet-setup', label: 'Outlet Setup', card: null),
  (key: '/rtm/distributor-stock-transfer-request', label: 'Distributor Stock Transfer', card: 'For Multi-layer approvals'),
  (key: '/rtm/distributor-stock-adjustment', label: 'Distributor Stock Adjustment', card: 'For Multi-layer approvals'),
  (key: '/rtm/tour-plan-setup', label: 'Tour Plan', card: 'For Multi-layer approvals'),
  (key: '/rtm/sales-layer-transfer', label: 'Sales Layer Transfer', card: 'For Multi-layer approvals'),
];

/// Purchase as this app uses it: the pages of its Purchase menu, which its approvals ask for too.
const appPurchasePages = <AccessPage>[
  (key: '/purchase/requisitions', label: 'Purchase Requisition', card: null),
  (key: '/purchase/orders', label: 'Purchase Order', card: null),
  (key: '/purchase/receive', label: 'Purchase Receive', card: 'Also opens Purchase Receive in Inventory'),
  (key: '/purchase/returns', label: 'Purchase Return', card: null),
  (key: '/purchase/supplier-payments', label: 'Purchase Payment', card: null),
];

/// Production has no pages in this app, but its access is given here too: all of the ERP's pages.
/// Only its orders show in the app, in the approvals (View and Approve).
const appProductionPages = <AccessPage>[
  (key: '/production/bill-of-materials', label: 'Bill Of Material', card: 'Only on the website'),
  (key: '/production/orders', label: 'Production Order', card: 'On the website, and for Multi-layer approvals'),
  (key: '/production/entries', label: 'Production Entry', card: 'Only on the website'),
  (key: '/production/dashboard', label: 'Production Dashboard', card: 'Only on the website'),
  (key: '/production/reports', label: 'Production Report', card: 'Only on the website'),
  (key: '/production/work-centers', label: 'Work Center', card: 'Only on the website'),
];

/// Inventory in the order of the app's Inventory menu, with the two pages there that open with
/// another module's permission, then what only the website has.
const appInventoryPages = <AccessPage>[
  (key: '/inventory', label: 'Inventory Dashboard', card: null),
  (key: '/inventory/inventory-reports', label: 'Inventory Reports', card: null),
  (key: '/purchase/receive', label: 'Purchase Receive', card: 'Same permission as Purchase Receive in Purchase'),
  (key: '/configuration/entity-master-data/item-profile', label: 'Item Master', card: 'Same permission as Item Profile and Item List'),
  (key: '/inventory/transfer-request', label: 'Transfer Request', card: null),
  (key: '/inventory/transfer', label: 'Transfer', card: null),
  (key: '/inventory/store-requisition', label: 'Store Requisition', card: null),
  (key: '/inventory/store-issue', label: 'Store Issue', card: null),
  (key: '/inventory/gate-in-out', label: 'Gate In Out', card: null),
  (key: '/inventory/stock-adjustment', label: 'Stock Adjustment', card: null),
  (key: '/inventory/transfer-report', label: 'Transfer Report', card: null),
  (key: '/inventory/item-stock-conversion', label: 'Item Stock Conversion', card: 'Only on the website'),
];

/// HRM: all of the ERP's pages. The app's own HR pages are every employee's and ask for none of
/// these; here they only decide approvals (View and Approve).
const appHrmPages = <AccessPage>[
  (key: '/hrm/workspace-analytics', label: 'HR & Payroll Dashboard', card: 'Workspace Analytics, only on the website'),
  (key: '/hrm/self-service/profile', label: 'Profile', card: 'Only on the website'),
  (key: '/hrm/self-service/leave-movement', label: 'Leave & Movement', card: 'On the website, and for Multi-layer approvals'),
  (key: '/hrm/attendance', label: 'Attendance', card: 'Only on the website'),
  (key: '/hrm/calendar-assign', label: 'Calendar Assign', card: 'Only on the website'),
  (key: '/hrm/overtime', label: 'Overtime', card: 'On the website, and for Multi-layer approvals'),
  (key: '/hrm/payroll', label: 'Payroll', card: 'On the website, and for Multi-layer approvals'),
  (key: '/hrm/payroll-report', label: 'Payroll Report', card: 'Only on the website'),
  (key: '/hrm/compensation/salary-disbursement', label: 'Salary Disbursement', card: 'Only on the website'),
  (key: '/hrm/compensation/bonus', label: 'Bonus', card: 'On the website, and for Multi-layer approvals'),
  (key: '/hrm/talent/increment', label: 'Increment', card: 'On the website, and for Multi-layer approvals'),
  (key: '/hrm/governance/pending-approval', label: 'Pending Approval', card: 'On the website, and for Multi-layer approvals'),
  (key: '/hrm/governance/settings', label: 'Settings / Policies', card: 'Only on the website'),
];

/// The modules whose access is given in the app: the ERP's, with those above as listed there.
final appModules = <AccessModule>[
  for (final m in accessModules) (id: m.id, label: m.label, pages: switch (m.id) { 'account' => appAccountPages, 'sales' => appSalesPages, 'rtm' => appRtmPages, 'purchase' => appPurchasePages, 'production' => appProductionPages, 'inventory' => appInventoryPages, 'hrm' => appHrmPages, _ => m.pages }),
];

/// The ERP's pages of each module that the app does not list; what was given on them is kept.
final websitePages = <String, Set<String>>{
  for (final (i, m) in accessModules.indexed) m.id: {for (final p in m.pages) p.key}.difference({for (final p in appModules[i].pages) p.key}),
};
