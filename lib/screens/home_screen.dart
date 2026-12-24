import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../approvals/approval_screen.dart';
import '../attendance/attendance_calendar_screen.dart';
import '../attendance/attendance_details_screen.dart';
import '../attendance/attendance_view.dart';
import '../attendance/day_tracking.dart';
import '../attendance/field_day.dart';
import '../auth/auth_service.dart';
import '../core/app_icons.dart';
import '../core/app_settings.dart';
import '../customers/customer_screen.dart';
import '../core/config.dart';
import '../core/theme.dart';
import '../home/sales_role.dart';
import '../home/story_header.dart';
import '../hr/directory_screen.dart';
import '../hr/holiday_screen.dart';
import '../hr/payroll_dashboard_screen.dart';
import '../hr/pending_approval_screen.dart';
import '../hr/daily_attendance_screen.dart';
import '../rtm/outlet_screen.dart';
import '../rtm/collection_screen.dart';
import '../rtm/delivery_screen.dart';
import '../rtm/retail_order_screen.dart';
import '../hr/hr_payroll_screen.dart';
import '../hr/leave_screen.dart';
import '../hr/movement_screen.dart';
import '../hr/notice_screen.dart';
import '../hr/registration_screen.dart';
import '../hr/visit_screen.dart';
import '../profile/profile_screen.dart';
import '../profile/profile_photo.dart';
import 'coming_soon_screen.dart';
import '../sales/delivery_screen.dart';
import '../sales/advance_screen.dart';
import '../sales/collection_screen.dart';
import '../sales/return_screen.dart';
import '../access/access_screen.dart';
import '../accounts/accounts_dashboard_api.dart';
import '../accounts/accounts_dashboard_screen.dart';
import '../core/money.dart';
import '../accounts/daily_summary_screen.dart';
import '../accounts/expense_screen.dart';
import '../hr/workspace_access.dart';
import '../rtm/rtm_dashboard_screen.dart';
import '../rtm/rtm_reports_screen.dart';
import '../rtm/outlet_scan.dart';
import '../inventory/adjustment_screen.dart';
import '../inventory/gate_screen.dart';
import '../inventory/inventory_dashboard_screen.dart';
import '../inventory/inventory_report_screen.dart';
import '../inventory/purchases_screen.dart';
import '../inventory/store_issue_screen.dart';
import '../inventory/store_requisition_screen.dart';
import '../inventory/transfer_report_screen.dart';
import '../inventory/transfer_request_screen.dart';
import '../inventory/transfer_screen.dart';
import '../items/item_screen.dart';
import '../purchase/requisition_screen.dart';
import '../purchase/po_screen.dart';
import '../purchase/receive_screen.dart';
import '../purchase/return_screen.dart';
import '../purchase/payment_screen.dart';
import '../sales/aging_screen.dart';
import '../sales/gallery_screen.dart';
import '../sales/party_due_screen.dart';
import '../sales/analytics_screen.dart';
import '../sales/report_screen.dart';
import '../sales/target_report_screen.dart';
import '../notifications/notification_api.dart';
import '../notifications/notification_screen.dart';
import '../notifications/push_service.dart';
import '../sales/order_screen.dart';
import '../sales/quotation_screen.dart';
import '../sales/sales_dashboard_screen.dart';
import '../settings/company_screen.dart';
import '../settings/settings_screen.dart';
import '../widgets/logo_refresh.dart';
import '../widgets/menu_list.dart' show menuGrid;
import 'all_reports_screen.dart';
import 'erp_menu.dart';

part 'home_view.dart';
part 'more_tab.dart';

/// The tabs in the bottom bar.
enum _Tab { home, sales, hr, more }

/// What a feature that isn't built yet will do.
const _about = {
  'Attendance': 'Day In and Day Out with your location, and see your attendance.',
  'Retail Order': "Take orders at your route's outlets.",
  'Collection': 'Collect money from outlets against their dues.',
  'Route to Market': "Today's route, outlets, visits, orders, deliveries and collections.",
  'HR': 'Leave, payslips and your HR records.',
  'Approvals': 'Approve or reject requests waiting for you.',
  'Notifications': 'Alerts about your orders, approvals and routes.',
  'Sales': 'Your sales orders, deliveries, collections and targets.',
  'Expense': 'Your expenses and advances, and their approvals.',
};

/// Home after sign-in: a sidebar, the selected tab, and a curved bottom bar with a centre button.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.auth});
  final AuthService auth;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _storage = FlutterSecureStorage();
  final _scaffold = GlobalKey<ScaffoldState>();
  _Tab _tab = switch (AppSettings.instance.startPage) {
    StartPage.home => _Tab.home,
    StartPage.sales => _Tab.sales,
    StartPage.hr => _Tab.hr,
    StartPage.more => _Tab.more,
  };

  /// The pages the user pinned ("Module|Page"), kept on this phone per user; null until they pick.
  List<String>? _saved;

  /// SR, TSM, DSM or NSM: picks the pages Quick Access starts with.
  SalesRole? _role;

  /// Pinned pages, shown on Home and More: the user's own, else the ones for their role.
  List<String> get _pins => _saved ?? startPins(_role, _opens);

  /// What this login may open; the menus leave out the rest.
  Set<String>? get _opens => widget.auth.user?.opens;

  String get _pinsKey => 'home.pins.${widget.auth.user!.id}';

  @override
  void initState() {
    super.initState();
    // The photo set on the ERP website or another phone.
    unawaited(ProfilePhotos.sync(widget.auth.db, widget.auth.user!.id));
    unawaited(_loadPins());
    unawaited(_syncTracking());
    unawaited(_registerPush());
  }

  /// Push notifications for this login on this phone; a tapped push opens the Notifications page.
  Future<void> _registerPush() async {
    final auth = widget.auth;
    await PushService.register(
      auth.db,
      auth.user!.id,
      onOpen: (data) {
        if (mounted && data['tab'] != null) unawaited(NotificationScreen.open(context, auth, openKey: data['key'] as String?));
      },
    );
  }

  /// After the phone restarts, or the app was closed, the tracking service is gone: start it
  /// again if today is Day In without Day Out (and stop a day left over from yesterday).
  Future<void> _syncTracking() async {
    final auth = widget.auth;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || !auth.db.configured || !seesAny(_opens, attendancePages)) return;
    try {
      final day = await FieldDayApi(auth.db, userId: auth.user!.id, userName: auth.user!.name, deviceId: null).today();
      await DayTracking.sync(auth.db, day);
    } catch (e) {
      debugPrint('Day tracking on start: $e');
    }
  }

  String get _roleKey => 'home.role.${widget.auth.user!.id}';

  Future<void> _loadPins() async {
    String? saved;
    try {
      saved = await _storage.read(key: _pinsKey);
      // The role found last time, so Quick Access does not change once the role is looked up.
      final known = SalesRole.values.asNameMap()[await _storage.read(key: _roleKey) ?? ''];
      if (!mounted) return;
      setState(() {
        if (saved != null) _saved = saved.isEmpty ? [] : saved.split(',').where((k) => findPin(k) != null).toList();
        _role ??= known;
      });
    } catch (_) {
      // Unreadable storage: keep the defaults.
    }
    if (saved != null || !widget.auth.db.configured) return;
    try {
      final role = await loadSalesRole(widget.auth.db, widget.auth.user!.id);
      if (!mounted) return;
      setState(() => _role = role);
      await _storage.write(key: _roleKey, value: role?.name ?? '');
    } catch (e) {
      debugPrint('Sales role: $e');
    }
  }

  Future<void> _savePins(List<String> pins) async {
    setState(() => _saved = pins);
    try {
      await _storage.write(key: _pinsKey, value: pins.join(','));
    } catch (_) {
      // Shown for now; picked again next time.
    }
  }

  /// Long-press on a page: pin it, or unpin it.
  void _togglePin(ErpModule module, ErpPage page) {
    final key = pinKey(module, page);
    final pinned = _pins.contains(key);
    if (!pinned && pinsFor(_pins, _opens).length >= maxPins) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Quick Access holds $maxPins. Remove one first.'), behavior: SnackBarBehavior.floating));
      return;
    }
    unawaited(_savePins(pinned ? [..._pins.where((k) => k != key)] : [..._pins, key]));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(pinned ? '${page.title} unpinned' : '${page.title} pinned to Home'), behavior: SnackBarBehavior.floating));
  }

  /// Menu's Edit: the pins this login sees, in order; pins it may not open now are kept after them.
  void _setShownPins(List<String> shown) {
    final hidden = [for (final k in _pins) if (!pinsFor(_pins, _opens).contains(k)) k];
    unawaited(_savePins([...shown, ...hidden]));
  }

  Future<void> _editPins() async {
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _ManagePins(selected: _pins, start: startPins(_role, _opens), opens: _opens),
    );
    if (picked != null && mounted) await _savePins(picked);
  }

  /// Sales, Expense and Create (Day In) are in the bar only for a login with a page in them.
  bool _shows(_Tab? tab) => switch (tab) {
    _Tab.sales => _SalesTab.itemsFor(_opens).isNotEmpty,
    _Tab.hr => pagesFor(erpHr, _opens).isNotEmpty,
    null => _createActions.isNotEmpty,
    _ => true,
  };

  /// The selected tab, or Home when this login does not have it.
  _Tab get _current => _shows(_tab) ? _tab : _Tab.home;

  void _go(_Tab tab) => setState(() => _tab = tab);

  /// Home's Manage: the Menu tab, where Quick Access is edited.
  void _manageQuickAccess() => _go(_Tab.more);
  void _openDrawer() => _scaffold.currentState?.openDrawer();
  void _openSettings() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (page) => SettingsScreen(
        auth: widget.auth,
        pinCount: () => pinsFor(_pins, _opens).length,
        onEditPins: _editPins,
        onProfile: _openProfile,
        onSignOut: () {
          Navigator.of(page).pop();
          _confirmSignOut(context, widget.auth);
        },
      ),
    ),
  );
  void _soon(String title, IconData icon) => ComingSoonScreen.open(context, title: title, icon: icon, about: _about[title]!);
  void _openProfile() => ProfileScreen.open(context, widget.auth, onSignOut: () => _confirmSignOut(context, widget.auth));

  /// Any page of any module: those the app has open; the rest say what is coming.
  void _openPage(ErpModule module, ErpPage page) {
    final auth = widget.auth;
    if (module == erpHr) {
      switch (page.title) {
        case 'Payroll Dashboard':
          PayrollDashboardScreen.open(context, auth);
        case 'Pending Approval':
          PendingApprovalScreen.open(context, auth);
        case 'Attendance':
          AttendanceDetailsScreen.open(context, auth);
        case 'Daily Attendance':
          DailyAttendanceScreen.open(context, auth);
        case 'Attendance Calendar':
          AttendanceCalendarScreen.open(context, auth);
        case 'Remote Attendance':
          CheckInScreen.open(context, auth);
        case 'Leave Application':
          LeaveApplicationScreen.open(context, auth);
        case 'Movement Application':
          MovementApplicationScreen.open(context, auth);
        case 'Employee Directory':
          DirectoryScreen.open(context, auth);
        case 'Visit Tracker':
          VisitTrackerScreen.open(context, auth);
        case 'Notice Board':
          NoticeBoardScreen.open(context, auth);
        case 'Location & Device':
          RegistrationScreen.open(context, auth);
        case 'HR & Payroll':
          HrPayrollScreen.open(context, auth);
        case 'Holidays & Policy':
          HolidayPolicyScreen.open(context, auth);
        case 'My Profile':
          _openProfile();
        default:
          _openSoonPage(context, module.title, page);
      }
      return;
    }
    if (module == erpRtm) {
      switch (page.title) {
        case 'RTM Dashboard':
          _openRtmDashboard();
        case 'Outlet Setup':
          OutletListScreen.open(context, auth);
        case 'Retail Order':
          RetailOrderScreen.open(context, auth);
        case 'Retail Collection':
          RetailCollectionScreen.open(context, auth);
        case 'Retail Delivery':
          RetailDeliveryScreen.open(context, auth);
        case 'RTM Sales Analytics':
          RtmSalesAnalyticsScreen.open(context, auth);
        case 'Distributor Stock':
          RtmStockReportScreen.open(context, auth);
        default:
          _openSoonPage(context, module.title, page);
      }
      return;
    }
    if (module == erpSales && page.title == 'Sales Quotation') {
      QuotationListScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Sales Order') {
      OrderListScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Sales Delivery') {
      DeliveryListScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Sales Return') {
      ReturnListScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Sales Collection') {
      CollectionListScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Advance Collection') {
      AdvanceListScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Sales Target') {
      TargetReportScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Product Gallery') {
      ProductGalleryScreen.open(context, auth);
      return;
    }
    if (page.title == 'Item List' || page.title == 'Item Master') {
      ItemListScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Sales Analytics') {
      SalesAnalyticsScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Sales Report') {
      SalesReportListScreen.open(context, auth);
      return;
    }
    if (page.title == 'Daily Summary Report') {
      DailySummaryScreen.open(context, auth);
      return;
    }
    if (page.title == 'Expense & Advance') {
      _openExpense();
      return;
    }
    if (page.title == 'Sales Ageing') {
      SalesAgingScreen.open(context, auth);
      return;
    }
    if (page.title == 'Purchase Payment') {
      SupplierPaymentScreen.open(context, auth);
      return;
    }
    if (page.title == 'Purchase Return') {
      PurchaseReturnListScreen.open(context, auth);
      return;
    }
    if (module == erpInventory && page.title == 'Purchase Receive') {
      PurchasesScreen.open(context, auth);
      return;
    }
    if (page.title == 'Purchase Receive') {
      ReceiveListScreen.open(context, auth);
      return;
    }
    if (page.title == 'Purchase Order') {
      PurchaseOrderListScreen.open(context, auth);
      return;
    }
    if (page.title == 'Purchase Requisition') {
      RequisitionListScreen.open(context, auth);
      return;
    }
    if (page.title == 'Customer Due') {
      PartyDueScreen.open(context, auth);
      return;
    }
    if (page.title == 'Inventory Dashboard') {
      InventoryDashboardScreen.open(context, auth);
      return;
    }
    if (page.title == 'Inventory Report') {
      InventoryReportListScreen.open(context, auth);
      return;
    }
    if (page.title == 'Transfer Request') {
      TransferRequestScreen.open(context, auth);
      return;
    }
    if (page.title == 'Transfer') {
      TransferScreen.open(context, auth);
      return;
    }
    if (page.title == 'Store Requisition') {
      StoreRequisitionScreen.open(context, auth);
      return;
    }
    if (page.title == 'All Reports') {
      AllReportsScreen.open(context, auth);
      return;
    }
    if (page.title == 'Customer Profile') {
      CustomerListScreen.open(context, auth);
      return;
    }
    if (page.title == 'Team Access') {
      TeamAccessScreen.open(context, auth);
      return;
    }
    if (page.title == 'Transfer Report') {
      TransferReportScreen.open(context, auth);
      return;
    }
    if (page.title == 'Stock Adjustment') {
      AdjustmentScreen.open(context, auth);
      return;
    }
    if (page.title == 'Gate In Out') {
      GateScreen.open(context, auth);
      return;
    }
    if (page.title == 'Store Issue') {
      StoreIssueScreen.open(context, auth);
      return;
    }
    if (page.title == 'Accounts Dashboard') {
      AccountsDashboardScreen.open(context, auth);
      return;
    }
    if (module == erpSales && page.title == 'Sales Dashboard') {
      SalesDashboardScreen.open(context, auth);
      return;
    }
    if (module == erpApprovals) {
      MultiLayerApprovalScreen.open(context, auth);
      return;
    }
    _openSoonPage(context, module.title, page);
  }

  /// RTM Dashboard, with shortcuts to the RTM pages and Day In this login may open.
  /// RTM Dashboard with every Quick Access tile; one the login may not open shows locked.
  void _openRtmDashboard() {
    final auth = widget.auth;
    RtmShortcut tile(String title, IconData icon, Color color, List<String>? access, VoidCallback open) => (title: title, icon: icon, color: color, onTap: seesAny(_opens, access) ? open : null);
    RtmDashboardScreen.open(context, auth, shortcuts: [
      tile('Attendance', Icons.event_available_rounded, AppColors.orange, attendancePages, () => CheckInScreen.open(context, auth)),
      tile('Retail Order', Icons.shopping_bag_rounded, AppColors.accent, ['/rtm/retail-order'], () => RetailOrderScreen.open(context, auth)),
      tile('Delivery', Icons.local_shipping_rounded, AppColors.success, ['/rtm/delivery'], () => RetailDeliveryScreen.open(context, auth)),
      tile('Collection', Icons.payments_rounded, AppColors.teal, ['/rtm/collection'], () => RetailCollectionScreen.open(context, auth)),
      tile('Scan QR', Icons.qr_code_scanner_rounded, const Color(0xFF0F766E), const ['/rtm/retail-order', '/rtm/delivery', '/rtm/collection', '/rtm/outlet-setup'], () => OutletScan.start(context, auth, (
            order: seesAny(_opens, const ['/rtm/retail-order']),
            delivery: seesAny(_opens, const ['/rtm/delivery']),
            collection: seesAny(_opens, const ['/rtm/collection']),
            details: seesAny(_opens, const ['/rtm/outlet-setup']),
          ))),
      tile('Outlet Report', Icons.bar_chart_rounded, AppColors.violet, ['/rtm/sales-analytics'], () => RtmOutletReportScreen.open(context, auth)),
      tile('Order Report', Icons.receipt_long_rounded, const Color(0xFF0EA5E9), ['/rtm/retail-order'], () => RtmOrderReportScreen.open(context, auth)),
      tile('Outlet', Icons.storefront_rounded, AppColors.violet, ['/rtm/outlet-setup'], () => OutletListScreen.open(context, auth)),
      tile('Expense/TA-DA', Icons.receipt_rounded, AppColors.orange, _tileAccess['expense'], _openExpense),
      tile('Stock Report', Icons.inventory_2_rounded, AppColors.success, ['/rtm/distributor-stock'], () => RtmStockReportScreen.open(context, auth)),
      tile('Sales Analytics', Icons.insights_rounded, AppColors.violet, ['/rtm/sales-analytics'], () => RtmSalesAnalyticsScreen.open(context, auth)),
      tile('Day Closing', Icons.edit_note_rounded, AppColors.orange, attendancePages, () => CheckInScreen.open(context, auth)),
    ]);
  }


  /// A module's pages, as cards; a long press pins a page.
  void _openModule(ErpModule module) {
    final pages = pagesFor(module, _opens);
    _CardListScreen.open(context, title: module.title, items: [for (final p in pages) (p.title, p.icon, module.color)], onTap: (i) => _openPage(module, pages[i]), onLongPress: (i) => _togglePin(module, pages[i]), onRefresh: widget.auth.refreshUser);
  }

  /// Expense: a page with Expense and Advance, as the Expense tab shows them.
  void _openExpense() => _CardListScreen.open(
    context,
    title: 'Expense',
    items: [for (final e in _expenseItems) (e.title, e.icon, e.color)],
    onTap: (i) => ExpenseListScreen.open(context, widget.auth, advance: i == 1),
    onRefresh: widget.auth.refreshUser,
  );

  /// A tile of All Menu on the home page.
  void _action(_Action a) => switch (a.id) {
    'contact' => DirectoryScreen.open(context, widget.auth),
    'expense' => _openExpense(),
    'product-gallery' => ProductGalleryScreen.open(context, widget.auth),
    'inventory-report' => InventoryReportListScreen.open(context, widget.auth),
    'sales-report' => SalesReportListScreen.open(context, widget.auth),
    'hr' => _openModule(erpHr),
    'rtm' => seesAny(_opens, erpRtm.pages.first.access) ? _openRtmDashboard() : _openModule(erpRtm),
    'settings' => _openSettings(),
    _ => ComingSoonScreen.open(context, title: a.title, icon: a.icon, about: a.about),
  };

  Widget _body() => switch (_current) {
    _Tab.home => _Home(key: const ValueKey(_Tab.home), auth: widget.auth, pins: pinsFor(_pins, _opens), onMenu: _openDrawer, onProfile: _openProfile, onPage: _openPage, onManagePins: _manageQuickAccess, onAction: _action, onSoon: _soon),
    _Tab.sales => AnnotatedRegion<SystemUiOverlayStyle>(
      key: const ValueKey(_Tab.sales),
      value: SystemUiOverlayStyle.dark,
      child: _SalesTab(opens: _opens, onRtm: () => _openModule(erpRtm), onPage: _openPage, onRefresh: widget.auth.refreshUser),
    ),
    _Tab.hr => AnnotatedRegion<SystemUiOverlayStyle>(
      key: const ValueKey(_Tab.hr),
      value: SystemUiOverlayStyle.dark,
      child: _HrTab(pages: pagesFor(erpHr, _opens), onPage: (p) => _openPage(erpHr, p), onRefresh: widget.auth.refreshUser),
    ),
    _Tab.more => AnnotatedRegion<SystemUiOverlayStyle>(
      key: const ValueKey(_Tab.more),
      value: SystemUiOverlayStyle.dark,
      child: _MoreTab(auth: widget.auth, opens: _opens, pins: pinsFor(_pins, _opens), onPage: _openPage, onTogglePin: _togglePin, onSetPins: _setShownPins, onProfile: _openProfile, onSettings: _openSettings, onSignOut: () => _confirmSignOut(context, widget.auth), onRefresh: () => Future.wait([widget.auth.refreshUser(), _loadPins()])),
    ),
  };

  /// What the + button offers this login: Day In, Retail Order, Outlet Setup.
  ({_CreateAction? left, _CreateAction? centre, _CreateAction? right}) get _createChoices => (
    centre: seesAny(_opens, attendancePages) ? _dayIn : null,
    left: seesAny(_opens, const ['/rtm/retail-order']) ? _retailOrder : null,
    right: seesAny(_opens, const ['/rtm/outlet-setup']) ? _outletSetup : null,
  );

  List<_CreateAction> get _createActions => [?_createChoices.left, ?_createChoices.centre, ?_createChoices.right];

  /// The + button: the screen dims and quick actions rise above a close (×) button.
  Future<void> _create() async {
    final choices = _createChoices;
    final action = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: const Color(0x990F172A),
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (dialog, _, _) => _QuickActions(left: choices.left, centre: choices.centre, right: choices.right),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'check-in':
        await CheckInScreen.open(context, widget.auth);
      case 'retail-order':
        await RetailOrderScreen.open(context, widget.auth);
      case 'outlet-setup':
        await OutletListScreen.open(context, widget.auth);
    }
  }

  @override
  Widget build(BuildContext context) {
    final slots = [for (final s in _slots) if (_shows(s.tab)) s];
    return Scaffold(
      extendBody: true,
      key: _scaffold,
      drawer: _SideMenu(auth: widget.auth, onProfile: _openProfile, onSettings: _openSettings, onPage: _openPage, onSignOut: () => _confirmSignOut(context, widget.auth)),
      body: AnimatedSwitcher(duration: const Duration(milliseconds: 260), switchInCurve: Curves.easeOutCubic, switchOutCurve: Curves.easeInCubic, child: _body()),
      bottomNavigationBar: _FloatingBar(key: ValueKey(slots.length), slots: slots, tab: _current, onTab: _go, onCreate: _create),
    );
  }
}

// ── Bottom bar ───────────────────────────────────────────────────────

/// One slot in the bottom bar. [tab] is null for "Create", which opens a sheet instead.
class _Slot {
  const _Slot(this.label, this.icon, this.selectedIcon, this.colors, [this.tab]);
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// The icon's gradient, light to deep.
  final List<Color> colors;
  final _Tab? tab;
}

const _slots = [
  _Slot('Home', Icons.home_rounded, Icons.home_rounded, [Color(0xFF60A5FA), Color(0xFF2563EB)], _Tab.home),
  _Slot('Sales', Icons.storefront_rounded, Icons.storefront_rounded, [Color(0xFFFBBF24), Color(0xFFEA580C)], _Tab.sales),
  _Slot('Create', Icons.add_rounded, Icons.add_rounded, [Color(0xFF60A5FA), Color(0xFF2563EB)]),
  _Slot('HR', Icons.groups_rounded, Icons.groups_rounded, [Color(0xFFA78BFA), Color(0xFF7C3AED)], _Tab.hr),
  _Slot('Menu', Icons.apps_rounded, Icons.apps_rounded, [Color(0xFFF472B6), Color(0xFFDB2777)], _Tab.more),
];

/// One choice of the + button.
typedef _CreateAction = ({String id, String label, IconData icon, List<Color> colors});

const _dayIn = (id: 'check-in', label: 'Day In', icon: Icons.fingerprint_rounded, colors: [Color(0xFF34D399), Color(0xFF059669)]);
const _retailOrder = (id: 'retail-order', label: 'Retail Order', icon: Icons.shopping_bag_rounded, colors: [Color(0xFF60A5FA), Color(0xFF2563EB)]);
const _outletSetup = (id: 'outlet-setup', label: 'Outlet Setup', icon: Icons.storefront_rounded, colors: [Color(0xFFF472B6), Color(0xFFC026D3)]);

/// What the + button offers, over a dimmed screen: Day In in the middle, raised, with Retail
/// Order and Outlet Setup on either side. The × sits where the + was; a tap anywhere else
/// closes it too. Pops the chosen action's id.
class _QuickActions extends StatelessWidget {
  const _QuickActions({this.left, this.centre, this.right});
  final _CreateAction? left, centre, right;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    final width = MediaQuery.sizeOf(context).width;
    // The × centre, then each choice's centre from it.
    final base = inset + _createCentre;
    Widget choice(_CreateAction a, double dx, double rise, int order) => Positioned(
      left: width / 2 + dx - 60,
      width: 120,
      bottom: base + rise - 32,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: 360 + order * 60),
        curve: Curves.easeOutBack,
        builder: (_, t, child) => Opacity(
          opacity: t.clamp(0, 1),
          child: Transform.translate(
            offset: Offset(-dx * (1 - t), rise * (1 - t)),
            child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
          ),
        ),
        child: Semantics(
          button: true,
          label: a.label,
          child: GestureDetector(
            onTap: () => Navigator.pop(context, a.id),
            child: ExcludeSemantics(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(center: const Alignment(-0.3, -0.4), radius: 0.95, colors: [Color.lerp(a.colors.first, Colors.white, 0.25)!, ...a.colors]),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 3),
                      boxShadow: [BoxShadow(color: a.colors.last.withValues(alpha: 0.5), blurRadius: 20, offset: const Offset(0, 8))],
                    ),
                    child: Icon(a.icon, color: Colors.white, size: 30),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    a.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, decoration: TextDecoration.none, shadows: [Shadow(color: Color(0x66000000), blurRadius: 6)]),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return Stack(
      children: [
        if (left case final a?) choice(a, -112, 96, 1),
        if (centre case final a?) choice(a, 0, 150, 0),
        if (right case final a?) choice(a, 112, 96, 2),
        Positioned(
          left: width / 2 - 28,
          bottom: base - 28,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: Ink(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const RadialGradient(center: Alignment(-0.3, -0.4), radius: 0.95, colors: [Color(0xFFFCA5A5), Color(0xFFF87171), Color(0xFFDC2626)]),
                border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 2.5),
                boxShadow: [BoxShadow(color: const Color(0xFFDC2626).withValues(alpha: 0.45), blurRadius: 18, offset: const Offset(0, 7))],
              ),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => Navigator.pop(context),
                child: const Icon(Icons.close_rounded, color: Colors.white, size: 28, semanticLabel: 'Close'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Sidebar ─────────────────────────────────────────────────────────────────

class _SideMenu extends StatelessWidget {
  const _SideMenu({required this.auth, required this.onProfile, required this.onSettings, required this.onPage, required this.onSignOut});
  final AuthService auth;
  final VoidCallback onProfile;
  final VoidCallback onSettings;
  final void Function(ErpModule module, ErpPage page) onPage;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final user = auth.user!;
    final width = math.min(340.0, MediaQuery.sizeOf(context).width * 0.86);
    final company = user.company ?? user.businessUnit;
    final subtitle = [user.designation, user.employeeCode].whereType<String>().where((s) => s.isNotEmpty).join('  ·  ');

    // Close the sidebar first, then act.
    VoidCallback then(VoidCallback action) => () {
      Navigator.pop(context);
      action();
    };

    return Drawer(
      width: width,
      backgroundColor: AppColors.canvas,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(24))),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Who is signed in.
          Container(
            color: AppColors.surface,
            padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 16, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ProfileAvatar(
                      userId: user.id,
                      initials: user.initials,
                      gender: user.gender,
                      size: 56,
                      background: const LinearGradient(colors: [AppColors.accent, AppColors.accentStrong]),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user.employeeName ?? user.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.ink, height: 1.25),
                          ),
                          if (subtitle.isNotEmpty) ...[const SizedBox(height: 3), Text(subtitle, style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted))],
                        ],
                      ),
                    ),
                  ],
                ),
                if (company != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.canvas,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.apartment_rounded, color: AppColors.accent, size: 22),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Company', style: TextStyle(fontSize: 12, color: AppColors.inkMuted)),
                              Text(
                                company,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView(
              // Opens where it was left.
              key: const PageStorageKey('sidebar'),
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
              children: [_ModuleMenu(auth: auth, onSettings: onSettings, onPage: onPage, onProfile: onProfile)],
            ),
          ),
          const Divider(),
          // Sign out sits above the phone's own navigation bar.
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 20, 6),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: then(onSignOut),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      minimumSize: const Size(44, 44),
                      textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
                    ),
                    icon: const Icon(Icons.logout_rounded, size: 22),
                    label: const Text('Sign out'),
                  ),
                  const Spacer(),
                  const Text('v${AppConfig.version}', style: TextStyle(color: AppColors.inkMuted, fontSize: 12.5)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The modules and the account rows of the sidebar.
class _ModuleMenu extends StatelessWidget {
  const _ModuleMenu({required this.auth, required this.onSettings, required this.onPage, required this.onProfile});
  final AuthService auth;
  final VoidCallback onSettings;
  final void Function(ErpModule module, ErpPage page) onPage;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) {
    final user = auth.user!;
    final company = user.company ?? user.businessUnit;

    // Close the sidebar first, then act.
    VoidCallback then(VoidCallback action) => () {
      Navigator.pop(context);
      action();
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Section('Modules'),
        for (final (m, pages) in menuFor(user.opens)) _MenuGroup(id: '${user.id}/${m.title}', icon: m.icon, color: m.color, title: m.title, options: [for (final page in pages) (page.title, page.icon, then(() => onPage(m, page)))]),
        const _Section('Account'),
        // The team's icons (assets/app_icons), as on the Menu tab.
        _MenuTile(icon: Icons.person_outline, iconTitle: 'My Profile Account', color: const Color(0xFF3B82F6), title: 'My profile', onTap: then(onProfile)),
        _MenuTile(icon: Icons.lock_outline, iconTitle: 'Change Password', color: const Color(0xFFF59E0B), title: 'Change password', onTap: then(() => ChangePasswordScreen.open(context, auth))),
        _MenuTile(icon: Icons.account_tree_outlined, iconTitle: 'Branches', color: const Color(0xFF0D9488), title: 'Company', trailing: company, onTap: then(() => ChangeBranchScreen.open(context, auth))),
        const _Section('App'),
        _MenuTile(icon: Icons.settings_outlined, iconTitle: 'Settings', color: const Color(0xFF64748B), title: 'Settings', onTap: then(onSettings)),
        _MenuTile(icon: Icons.notifications_none_rounded, iconTitle: 'Notifications', color: const Color(0xFFEC4899), title: 'Notifications', onTap: then(() => NotificationScreen.open(context, auth))),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: AppColors.inkMuted),
    ),
  );
}

/// A row in the sidebar or the create sheet.
class _MenuTile extends StatelessWidget {
  const _MenuTile({required this.icon, required this.iconTitle, required this.color, required this.title, required this.onTap, this.trailing});
  final IconData icon;

  /// The name of its icon in assets/app_icons ([icon] when there is none).
  final String iconTitle;
  final Color color;
  final String title;
  final VoidCallback onTap;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(
              children: [
                SizedBox(width: 36, child: Center(child: AppIcon(iconTitle, fallback: icon, color: color, size: 30))),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w500, color: AppColors.ink),
                  ),
                ),
                if (trailing != null)
                  Flexible(
                    child: Text(
                      trailing!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
                    ),
                  ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A module in the sidebar that opens in place to show its options, and stays open the next
/// time the sidebar is opened until it is closed.
class _MenuGroup extends StatefulWidget {
  const _MenuGroup({required this.id, required this.icon, required this.color, required this.title, required this.options});
  /// Which user's module this is, so one user's open modules do not open for another.
  final String id;
  final IconData icon;
  final Color color;
  final String title;
  final List<(String title, IconData icon, VoidCallback onTap)> options;

  @override
  State<_MenuGroup> createState() => _MenuGroupState();
}

class _MenuGroupState extends State<_MenuGroup> {
  /// The modules left open; the sidebar is built anew each time it opens.
  static final _opened = <String>{};

  bool get _open => _opened.contains(widget.id);

  void _toggle() => setState(() => _open ? _opened.remove(widget.id) : _opened.add(widget.id));

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                expanded: _open,
                child: InkWell(
                  onTap: _toggle,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 50),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        AppIcon(widget.title, fallback: widget.icon, color: widget.color, size: 34),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            widget.title,
                            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.ink),
                          ),
                        ),
                        AnimatedRotation(
                          turns: _open ? 0.5 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: const Icon(Icons.expand_more_rounded, color: AppColors.inkMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: !_open
                    ? const SizedBox(width: double.infinity)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (title, icon, onTap) in widget.options) ...[
                            const Divider(height: 1, indent: 12, endIndent: 12),
                            InkWell(
                              onTap: onTap,
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 48),
                                padding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
                                child: Row(
                                  children: [
                                    AppIcon(title, fallback: icon, color: widget.color, size: 26),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(title, style: const TextStyle(fontSize: 15, color: AppColors.inkSoft)),
                                    ),
                                    const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted, size: 22),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Home ─────────────────────────────────────────────────────────────────────

/// A tile on the home page. [about] is shown while the page is not in the app yet.
class _Action {
  const _Action(this.id, this.title, this.subtitle, this.icon, this.color, this.about);
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final String about;
}

/// A pinned page as a home tile: the page, under its module's icon and colour.
_Action _pinAction(String key) {
  final (m, p) = findPin(key)!;
  return _Action(key, p.title, m.title, m.icon, m.color, p.about ?? '');
}


const _allMenu = [
  _Action('sales-report', 'Sales Report', 'All Sales Report', Icons.bar_chart_rounded, AppColors.accent, 'Sales reports.'),
  _Action('inventory-report', 'Inventory Report', 'All Inventory', Icons.inventory_2_rounded, AppColors.success, 'Stock and movement reports.'),
  _Action('expense', 'Expense', 'All Expense', Icons.receipt_long_rounded, Color(0xFFC026D3), 'Expenses and advances.'),
  _Action('product-gallery', 'Product Gallery', 'Browse products', Icons.photo_library_rounded, AppColors.violet, 'Products with their pictures and prices.'),
  _Action('contact', 'Contact', 'Employee directory', Icons.contact_phone_rounded, AppColors.orange, 'Your colleagues and how to reach them.'),
  _Action('rtm', 'RTM', 'See RTM Dashboard', Icons.view_in_ar_rounded, Color(0xFFE11D48), "Today's route, outlets, visits, orders, deliveries and collections."),
  _Action('hr', 'HR', 'People & payroll', Icons.diversity_3_rounded, AppColors.violet, 'Leave, payslips and your HR records.'),
  _Action('settings', 'Settings', 'App settings', Icons.settings_rounded, AppColors.success, 'How the app looks and works.'),
];

/// What opens an All Menu tile; the tiles not named are open to every login.
final _tileAccess = <String, List<String>>{
  'expense': ['/accounts/expenses'],
  'sales-report': ['/sales/reports'],
  'inventory-report': ['/inventory/inventory-reports'],
  'product-gallery': ['/sales/orders'],
  'rtm': [for (final p in erpRtm.pages) ...?p.access],
  'contact': workspacePages,
  'hr': [for (final p in erpHr.pages) ...?p.access],
};

/// Edit pins: pick which pages Home and More keep at hand, in the order picked.
class _ManagePins extends StatefulWidget {
  const _ManagePins({required this.selected, required this.start, required this.opens});
  final List<String> selected;

  /// What Reset brings back: the pages for the user's role.
  final List<String> start;
  final Set<String>? opens;

  @override
  State<_ManagePins> createState() => _ManagePinsState();
}

class _ManagePinsState extends State<_ManagePins> {
  late final List<String> _picked = [...widget.selected];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                'Pinned',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('${pinsFor(_picked, widget.opens).length} of $maxPins pinned. These open from the Home screen.', style: const TextStyle(color: AppColors.inkMuted)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final (m, pages) in menuFor(widget.opens)) ...[
                    _Section(m.title),
                    for (final p in pages)
                      CheckboxListTile(
                        value: _picked.contains(pinKey(m, p)),
                        // Quick Access holds maxPins: once full, only a pinned page can be changed.
                        onChanged: _picked.contains(pinKey(m, p)) || pinsFor(_picked, widget.opens).length < maxPins
                            ? (on) => setState(() => on == true ? _picked.add(pinKey(m, p)) : _picked.remove(pinKey(m, p)))
                            : null,
                        secondary: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(color: m.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                          child: Icon(p.icon, color: m.color, size: 20),
                        ),
                        title: Text(
                          p.title,
                          style: const TextStyle(fontWeight: FontWeight.w500, color: AppColors.ink),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => setState(
                      () => _picked
                        ..clear()
                        ..addAll(widget.start),
                    ),
                    style: TextButton.styleFrom(minimumSize: const Size(44, 48)),
                    child: const Text('Reset'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, _picked),
                    style: FilledButton.styleFrom(minimumSize: const Size(120, 48)),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Sales tab ────────────────────────────────────────────────────────────────

/// A row on the Sales tab: an ERP page, coloured like its kind of work.
class _SalesItem {
  const _SalesItem(this.title, this.icon, this.color, this.about);
  final String title;
  final IconData icon;
  final Color color;
  final String about;
}

const _amber = Color(0xFFF59E0B);
const _pink = Color(0xFFE6337A);

const _salesItems = [
  _SalesItem('Sales Quotation', Icons.edit_note_rounded, AppColors.accent, 'Price offers sent to customers.'),
  _SalesItem('Sales Order', Icons.assignment_rounded, AppColors.accent, 'Orders from customers.'),
  _SalesItem('Sales Delivery', Icons.local_shipping_rounded, AppColors.success, 'Goods delivered against sales orders.'),
  _SalesItem('Sales Return', Icons.keyboard_return_rounded, AppColors.accent, 'Goods returned by customers.'),
  _SalesItem('Sales Collection', Icons.local_atm_rounded, _amber, 'Money collected from customers against their dues.'),
  _SalesItem('Advance Collection', Icons.bolt_rounded, _amber, 'Money taken from customers in advance.'),
  _SalesItem('Field Collection', Icons.monetization_on_rounded, _amber, 'Money collected from customers in the field.'),
  _SalesItem('Item List', Icons.inventory_2_rounded, AppColors.success, 'Items you can sell, with their prices and stock.'),
  _SalesItem('RTM', Icons.storefront_rounded, _pink, ''),
];

/// The soft background the Sales tab and its pages share.
const _pageGradient = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF1ECFB), Color(0xFFF5F1F6), Color(0xFFE5EDFB)]);

/// Sales in the bottom bar: its pages in one card, as a list or a grid. RTM opens its own list.
class _SalesTab extends StatelessWidget {
  const _SalesTab({required this.opens, required this.onRtm, required this.onPage, required this.onRefresh});
  final Set<String>? opens;
  final void Function(ErpModule module, ErpPage page) onPage;
  final RefreshCallback onRefresh;
  final VoidCallback onRtm;

  /// Shorter names under the icons in the grid.
  static const _gridNames = {'Sales Quotation': 'Quotation', 'Sales Order': 'Order', 'Sales Delivery': 'Delivery', 'Sales Return': 'Return', 'Advance Collection': 'Advance'};

  static List<String>? _access(_SalesItem item) => switch (item.title) {
    'RTM' => _tileAccess['rtm'],
    // Money collected from the outlets in the field: RTM's Retail Collection.
    'Field Collection' => const ['/rtm/collection'],
    _ => erpSales.pages.where((p) => p.title == item.title).firstOrNull?.access,
  };

  /// What a login that may open [opens] sees here.
  static List<_SalesItem> itemsFor(Set<String>? opens) => [for (final s in _salesItems) if (seesAny(opens, _access(s))) s];

  void _open(BuildContext context, _SalesItem item) {
    if (item.title == 'RTM') return onRtm();
    if (item.title == 'Field Collection') return onPage(erpRtm, erpRtm.pages.firstWhere((p) => p.title == 'Retail Collection'));
    // A built ERP page opens as from the sidebar; the rest say they are coming.
    final page = erpSales.pages.where((p) => p.title == item.title).firstOrNull;
    if (page != null) return onPage(erpSales, page);
    ComingSoonScreen.open(context, title: item.title, icon: item.icon, about: item.about);
  }

  @override
  Widget build(BuildContext context) {
    final shown = itemsFor(opens);
    return _PageListTab(
      title: 'Sales',
      onRefresh: onRefresh,
      rows: [
        for (final s in shown)
          _MenuRow(title: s.title, gridTitle: _gridNames[s.title], icon: s.title, fallback: s.icon, color: s.color, onTap: () => _open(context, s)),
      ],
    );
  }
}

/// A pushed page in the Sales tab's style: a module's pages, for example.
class _CardListScreen extends StatelessWidget {
  const _CardListScreen({required this.title, required this.items, required this.onTap, this.onLongPress, required this.onRefresh});
  final RefreshCallback onRefresh;
  final String title;
  final List<(String, IconData, Color)> items;
  final ValueChanged<int> onTap;
  final ValueChanged<int>? onLongPress;

  static Future<void> open(BuildContext context, {required String title, required List<(String, IconData, Color)> items, required ValueChanged<int> onTap, ValueChanged<int>? onLongPress, required RefreshCallback onRefresh}) => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => _CardListScreen(title: title, items: items, onTap: onTap, onLongPress: onLongPress, onRefresh: onRefresh),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: _CardList(title: title, items: items, onTap: onTap, onLongPress: onLongPress, onRefresh: onRefresh, back: true),
    ),
  );
}

/// A title band over a list of cards.
class _CardList extends StatelessWidget {
  const _CardList({required this.title, required this.items, required this.onTap, this.onLongPress, required this.onRefresh, this.back = false});
  final RefreshCallback onRefresh;
  final String title;
  final List<(String title, IconData icon, Color color)> items;
  final ValueChanged<int> onTap;
  final ValueChanged<int>? onLongPress;
  final bool back;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: _pageGradient),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: [Color(0xFFF7F5FD), Color(0xFFE3EEFC)]),
            ),
            padding: EdgeInsets.fromLTRB(back ? 8 : 24, MediaQuery.paddingOf(context).top + 28, 24, 28),
            child: Row(
              children: [
                if (back) ...[
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.pop(context),
                    style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                    icon: const Icon(Icons.arrow_back_rounded, color: AppColors.ink),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500, color: AppColors.ink),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: LogoRefresh(
              onRefresh: onRefresh,
              child: items.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(32),
                      children: [Text('You do not have access to any page of $title. Ask your administrator for it.', textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, height: 1.4, color: AppColors.inkMuted))],
                    )
                  : ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final (title, icon, color) = items[i];
                return FadeIn(
                  delay: Duration(milliseconds: 30 * i),
                  child: _ListCard(title: title, icon: icon, color: color, onTap: () => onTap(i), onLongPress: onLongPress == null ? null : () => onLongPress!(i)),
                );
              },
            ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A card with a coloured edge, an icon and a title.
class _ListCard extends StatelessWidget {
  const _ListCard({required this.title, required this.icon, required this.color, required this.onTap, this.onLongPress});
  final String title;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [BoxShadow(color: Color(0x1A0F172A), blurRadius: 10, offset: Offset(0, 4))],
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF8F9FE), Color(0xFFE6ECFB)]),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Container(
              constraints: const BoxConstraints(minHeight: 62),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: color, width: 3)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 9, 12, 9),
              child: Row(
                children: [
                  AppIcon(title, fallback: icon, color: color, size: 44),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink),
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft, size: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A page that is not in the app yet says what it will do.
void _openSoonPage(BuildContext context, String moduleTitle, ErpPage page) => ComingSoonScreen.open(context, title: page.title, icon: page.icon, about: page.about ?? '${page.title} from the ERP\'s $moduleTitle module.');

// ── Expense tab ──────────────────────────────────────────────────────────────

const _expenseItems = [_SalesItem('Expense', Icons.attach_money_rounded, _amber, 'Your expenses, for approval and payment.'), _SalesItem('Advance', Icons.money_rounded, _amber, 'Money taken in advance, and how it is settled.')];

/// HR in the bottom bar: the HR pages this login may open, in one card, as a list or a grid.
class _HrTab extends StatelessWidget {
  const _HrTab({required this.pages, required this.onPage, required this.onRefresh});
  final List<ErpPage> pages;
  final ValueChanged<ErpPage> onPage;
  final RefreshCallback onRefresh;

  @override
  Widget build(BuildContext context) => _PageListTab(
    title: 'HR',
    onRefresh: onRefresh,
    rows: [
      for (final p in pages) _MenuRow(title: p.title, gridTitle: _MoreTabState._gridName(erpHr, p), icon: p.title, fallback: p.icon, color: erpHr.color, onTap: () => onPage(p)),
    ],
  );
}

Future<void> _confirmSignOut(BuildContext context, AuthService auth) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Sign out?'),
      content: const Text('You will need your phone number and password to sign in again.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.danger, minimumSize: const Size(96, 44)),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Sign out'),
        ),
      ],
    ),
  );
  if (yes == true) await auth.signOut();
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
