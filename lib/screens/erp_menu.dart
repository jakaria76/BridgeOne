import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../hr/workspace_access.dart';

/// The ERP's Multilayer Approval. Whoever approves something has it too (AuthService).
const approvalsPage = '/approvals';

/// A page of a module, as the sidebar lists it.
class ErpPage {
  const ErpPage(this.title, this.icon, [this.about, this.access]);
  final String title;
  final IconData icon;

  /// What the page does, shown while it is not in the app yet.
  final String? about;

  /// The ERP pages whose View opens it (any of them).
  final List<String>? access;
}

/// A module in the sidebar, with its pages in order.
class ErpModule {
  const ErpModule(this.title, this.icon, this.color, this.pages);
  final String title;
  final IconData icon;
  final Color color;
  final List<ErpPage> pages;
}

const erpPurchase = ErpModule('Purchase', Icons.shopping_cart_rounded, AppColors.violet, [
  ErpPage('Purchase Requisition', Icons.assignment_outlined, 'Request items to buy, for approval.', ['/purchase/requisitions']),
  ErpPage('Purchase Order', Icons.receipt_long_outlined, 'Orders placed with suppliers.', ['/purchase/orders']),
  ErpPage('Purchase Receive', Icons.move_to_inbox_outlined, 'Goods received against purchase orders.', ['/purchase/receive']),
  ErpPage('Purchase Return', Icons.assignment_return_outlined, 'Goods sent back to suppliers.', ['/purchase/returns']),
  ErpPage('Purchase Payment', Icons.payments_outlined, 'Payments made to suppliers.', ['/purchase/supplier-payments']),
]);

const erpSales = ErpModule('Sales', Icons.bar_chart_rounded, AppColors.accent, [
  ErpPage('Sales Dashboard', Icons.dashboard_outlined, 'Sales, collections and dues at a glance.', ['/sales/dashboard']),
  ErpPage('Sales Quotation', Icons.request_quote_outlined, 'Price offers sent to customers.', ['/sales/quotations']),
  ErpPage('Sales Order', Icons.receipt_long_outlined, 'Orders from customers.', ['/sales/orders']),
  ErpPage('Sales Delivery', Icons.local_shipping_outlined, 'Goods delivered against sales orders.', ['/sales/deliveries']),
  ErpPage('Sales Return', Icons.assignment_return_outlined, 'Goods returned by customers.', ['/sales/returns']),
  ErpPage('Sales Collection', Icons.payments_outlined, 'Money collected from customers against their dues.', ['/sales/collections']),
  ErpPage('Advance Collection', Icons.savings_outlined, 'Money taken from customers in advance.', ['/sales/collections']),
  ErpPage('Sales Target', Icons.flag_outlined, 'Sales targets and how much is achieved.', ['/sales/targets']),
  ErpPage('Product Gallery', Icons.photo_library_outlined, 'Products with their pictures and prices.', ['/sales/orders']),
  ErpPage('Item List', Icons.list_alt_rounded, 'Items you can sell.', ['/configuration/entity-master-data/item-profile']),
  ErpPage('Sales Report', Icons.summarize_outlined, 'Sales reports.', ['/sales/reports']),
  ErpPage('Sales Analytics', Icons.insights_outlined, 'Sales trends by customer, item and period.', ['/sales/reports']),
]);

const erpAccount = ErpModule('Account', Icons.account_balance_rounded, Color(0xFFF59E0B), [
  ErpPage('Accounts Dashboard', Icons.dashboard_outlined, 'Cash, bank, receivables and payables at a glance.', ['/accounts']),
  ErpPage('Daily Summary Report', Icons.today_outlined, "The day's sales, collections, expenses and balances.", ['/accounts/other-reports']),
  ErpPage('Expense & Advance', Icons.receipt_outlined, 'Expenses and advances.', ['/accounts/expenses']),
  ErpPage('Customer Due', Icons.person_search_outlined, 'What each customer owes.', ['/sales/reports']),
  ErpPage('Sales Ageing', Icons.hourglass_bottom_rounded, 'Customer dues by how long they are outstanding.', ['/sales/reports']),
]);

const erpInventory = ErpModule('Inventory', Icons.view_in_ar_rounded, AppColors.success, [
  ErpPage('Inventory Dashboard', Icons.dashboard_outlined, 'Stock levels and movements at a glance.', ['/inventory']),
  ErpPage('Inventory Report', Icons.summarize_outlined, 'Stock and movement reports.', ['/inventory/inventory-reports']),
  ErpPage('Purchase Receive', Icons.move_to_inbox_outlined, 'Goods received against purchase orders.', ['/purchase/receive']),
  ErpPage('Item Master', Icons.category_outlined, 'Items with their units, categories and prices.', ['/configuration/entity-master-data/item-profile']),
  ErpPage('Transfer Request', Icons.outbox_outlined, 'Request stock from another warehouse.', ['/inventory/transfer-request']),
  ErpPage('Transfer', Icons.swap_horiz_rounded, 'Stock moved between warehouses.', ['/inventory/transfer']),
  ErpPage('Store Requisition', Icons.assignment_outlined, 'Request items from the store.', ['/inventory/store-requisition']),
  ErpPage('Store Issue', Icons.unarchive_outlined, 'Items issued from the store.', ['/inventory/store-issue']),
  ErpPage('Gate In Out', Icons.door_sliding_outlined, 'Goods passing the gate.', ['/inventory/gate-in-out']),
  ErpPage('Stock Adjustment', Icons.tune_rounded, 'Stock corrected after counts, damage or expiry.', ['/inventory/stock-adjustment']),
  ErpPage('Transfer Report', Icons.description_outlined, 'Transfers between warehouses.', ['/inventory/transfer-report']),
]);

const erpConfiguration = ErpModule('Configuration', Icons.settings_rounded, Color(0xFF64748B), [
  ErpPage('Team Access', Icons.admin_panel_settings_outlined, 'Who in your team can use which pages.', ['/configuration/security/permission-group']),
  ErpPage('Customer Profile', Icons.people_outline_rounded, 'Customers with their contacts and addresses.', ['/configuration/entity-master-data/customer-profile']),
]);

const erpRtm = ErpModule('Route to Market', Icons.local_shipping_rounded, Color(0xFFDB2777), [
  ErpPage('RTM Dashboard', Icons.dashboard_outlined, "Today's route, outlets, visits, orders, deliveries and collections.", ['/rtm/dashboard']),
  ErpPage('Retail Order', Icons.shopping_cart_outlined, null, ['/rtm/retail-order']),
  ErpPage('Retail Collection', Icons.payments_outlined, null, ['/rtm/collection']),
  ErpPage('Retail Delivery', Icons.local_shipping_outlined, null, ['/rtm/delivery']),
  ErpPage('Outlet Setup', Icons.storefront_outlined, null, ['/rtm/outlet-setup']),
  ErpPage('RTM Sales Analytics', Icons.insights_outlined, null, ['/rtm/sales-analytics']),
  ErpPage('Distributor Stock', Icons.inventory_2_outlined, null, ['/rtm/distributor-stock']),
]);

const erpReports = ErpModule('Reports', Icons.insert_chart_rounded, Color(0xFFA855F7), [
  ErpPage('All Reports', Icons.summarize_outlined, 'Every report of every module in one place.', ['/sales/reports', '/inventory/inventory-reports']),
]);

const erpApprovals = ErpModule('Approvals', Icons.check_rounded, AppColors.teal, [
  ErpPage('Multi-layer approvals', Icons.layers_outlined, null, [approvalsPage]),
]);

/// HR: the employee's own pages, as on the ERP's My Workspace. Every login has those unless one is
/// denied to it; with all of them denied HR is gone, Day In included.
const erpHr = ErpModule('HR', Icons.person_rounded, Color(0xFF6366F1), [
  ErpPage('Payroll Dashboard', Icons.space_dashboard_outlined, 'Your day and service; for HR, the whole team and payroll.', workspacePages),
  ErpPage('Pending Approval', Icons.pending_actions_outlined, 'HR applications waiting for approval.', ['/hrm/governance/pending-approval']),
  ErpPage('Attendance', Icons.event_available_outlined, 'Your attendance, day by day.', attendancePages),
  ErpPage('Daily Attendance', Icons.fact_check_outlined, "Your team's attendance for a day.", ['/employee/daily-attendance']),
  ErpPage('Attendance Calendar', Icons.calendar_month_outlined, 'Your month of attendance, leave and holidays.', ['/employee/calendar']),
  ErpPage('Remote Attendance', Icons.share_location_outlined, 'Day In and Day Out with your location.', attendancePages),
  ErpPage('Leave Application', Icons.beach_access_outlined, 'Apply for leave and follow it.', leavePages),
  ErpPage('Movement Application', Icons.directions_walk_rounded, 'Ask to leave the office during work.', leavePages),
  ErpPage('Employee Directory', Icons.contacts_outlined, 'Your colleagues and how to reach them.', workspacePages),
  ErpPage('Visit Tracker', Icons.storefront_outlined, 'Your visits in the field.', attendancePages),
  ErpPage('Notice Board', Icons.campaign_outlined, 'Notices from HR.', workspacePages),
  ErpPage('Location & Device', Icons.devices_outlined, 'The phone and places you give Day In from.', attendancePages),
  ErpPage('HR & Payroll', Icons.payments_outlined, 'Your payslips and HR records.', ['/employee/payslips']),
  ErpPage('My Profile', Icons.person_outline, 'Your profile.', ['/employee/profile']),
  ErpPage('Holidays & Policy', Icons.policy_outlined, 'Holidays and HR policies.', workspacePages),
]);

/// Every module, in menu order.
const erpModules = [erpPurchase, erpSales, erpAccount, erpInventory, erpHr, erpConfiguration, erpRtm, erpApprovals, erpReports];

/// Every ERP page the menu asks about.
final menuAccess = <String>{for (final m in erpModules) for (final p in m.pages) ...?p.access};

/// Whether a login that may open [opens] (null: everything, or not known yet) sees what [access] opens.
bool seesAny(Set<String>? opens, List<String>? access) => opens == null || access == null || access.any(opens.contains);

/// The menu of a login that may open [opens]: each module with its pages, without the empty ones.
List<(ErpModule, List<ErpPage>)> menuFor(Set<String>? opens) => [
      for (final m in erpModules)
        if ([for (final p in m.pages) if (seesAny(opens, p.access)) p] case final pages when pages.isNotEmpty) (m, pages),
    ];

/// The pages of [module] such a login sees.
List<ErpPage> pagesFor(ErpModule module, Set<String>? opens) => [for (final p in module.pages) if (seesAny(opens, p.access)) p];

/// [pins] without the pages such a login may not open.
List<String> pinsFor(List<String> pins, Set<String>? opens) => [
      for (final key in pins)
        if (findPin(key) case (_, final p) when seesAny(opens, p.access)) key,
    ];

/// How a pinned page is saved: "Module|Page".
String pinKey(ErpModule module, ErpPage page) => '${module.title}|${page.title}';

/// The module and page a pin names, or null when they are gone.
(ErpModule, ErpPage)? findPin(String key) {
  for (final m in erpModules) {
    for (final p in m.pages) {
      if (pinKey(m, p) == key) return (m, p);
    }
  }
  return null;
}

/// Pins before the user picks their own.
const defaultPins = ['Sales|Sales Order', 'HR|Attendance', 'Sales|Sales Collection', 'Route to Market|Retail Order'];

/// How many pages Quick Access holds.
const maxPins = 6;
