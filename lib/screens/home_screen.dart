import 'dart:async';
import 'dart:math' as math;

import 'package:curved_labeled_navigation_bar/curved_navigation_bar.dart';
import 'package:curved_labeled_navigation_bar/curved_navigation_bar_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../approvals/approval_screen.dart';
import '../attendance/attendance_calendar_screen.dart';
import '../attendance/attendance_details_screen.dart';
import '../attendance/attendance_view.dart';
import '../auth/auth_service.dart';
import '../core/app_settings.dart';
import '../core/config.dart';
import '../core/theme.dart';
import '../hr/directory_screen.dart';
import '../hr/holiday_screen.dart';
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
import '../accounts/accounts_dashboard_screen.dart';
import '../accounts/daily_summary_screen.dart';
import '../accounts/expense_screen.dart';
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
import '../notifications/notification_screen.dart';
import '../sales/order_screen.dart';
import '../sales/quotation_screen.dart';
import '../sales/sales_dashboard_screen.dart';
import '../settings/company_screen.dart';
import '../settings/settings_screen.dart';
import '../widgets/logo_refresh.dart';
import 'all_reports_screen.dart';
import 'erp_menu.dart';

part 'more_tab.dart';

/// The tabs in the bottom bar.
enum _Tab { home, sales, expense, more }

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
    StartPage.expense => _Tab.expense,
    StartPage.more => _Tab.more,
  };

  /// Pinned pages ("Module|Page"), shown on Home and More. Kept on this phone, per user.
  List<String> _pins = defaultPins;

  /// What this login may open; the menus leave out the rest.
  Set<String>? get _opens => widget.auth.user?.opens;

  String get _pinsKey => 'home.pins.${widget.auth.user!.id}';

  @override
  void initState() {
    super.initState();
    // The photo set on the ERP website or another phone.
    unawaited(ProfilePhotos.sync(widget.auth.db, widget.auth.user!.id));
    unawaited(_loadPins());
  }

  Future<void> _loadPins() async {
    try {
      final saved = await _storage.read(key: _pinsKey);
      if (saved == null || !mounted) return;
      setState(() => _pins = saved.isEmpty ? [] : saved.split(',').where((k) => findPin(k) != null).toList());
    } catch (_) {
      // Unreadable storage: keep the defaults.
    }
  }

  Future<void> _savePins(List<String> pins) async {
    setState(() => _pins = pins);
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
    unawaited(_savePins(pinned ? [..._pins.where((k) => k != key)] : [..._pins, key]));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(pinned ? '${page.title} unpinned' : '${page.title} pinned to Home'), behavior: SnackBarBehavior.floating));
  }

  Future<void> _editPins() async {
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _ManagePins(selected: _pins, opens: _opens),
    );
    if (picked != null && mounted) await _savePins(picked);
  }

  void _go(_Tab tab) => setState(() => _tab = tab);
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
        case 'Outlet Setup':
          OutletListScreen.open(context, auth);
        case 'Retail Order':
          RetailOrderScreen.open(context, auth);
        case 'Retail Collection':
          RetailCollectionScreen.open(context, auth);
        case 'Retail Delivery':
          RetailDeliveryScreen.open(context, auth);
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
    'hr' => _openModule(erpHr),
    'rtm' => _openModule(erpRtm),
    'settings' => _openSettings(),
    _ => ComingSoonScreen.open(context, title: a.title, icon: a.icon, about: a.about),
  };

  Widget _body() => switch (_tab) {
    _Tab.home => _Home(key: const ValueKey(_Tab.home), auth: widget.auth, pins: pinsFor(_pins, _opens), onMenu: _openDrawer, onProfile: _openProfile, onPage: _openPage, onManagePins: _editPins, onAction: _action, onSoon: _soon),
    _Tab.sales => AnnotatedRegion<SystemUiOverlayStyle>(
      key: const ValueKey(_Tab.sales),
      value: SystemUiOverlayStyle.dark,
      child: _SalesTab(opens: _opens, onRtm: () => _openModule(erpRtm), onPage: _openPage, onRefresh: widget.auth.refreshUser),
    ),
    _Tab.expense => AnnotatedRegion<SystemUiOverlayStyle>(key: const ValueKey(_Tab.expense), value: SystemUiOverlayStyle.dark, child: _ExpenseTab(auth: widget.auth, onRefresh: widget.auth.refreshUser)),
    _Tab.more => AnnotatedRegion<SystemUiOverlayStyle>(
      key: const ValueKey(_Tab.more),
      value: SystemUiOverlayStyle.dark,
      child: _MoreTab(opens: _opens, pins: pinsFor(_pins, _opens), onPage: _openPage, onModule: _openModule, onTogglePin: _togglePin, onEditPins: _editPins, onSettings: _openSettings, onSignOut: () => _confirmSignOut(context, widget.auth), onRefresh: () => Future.wait([widget.auth.refreshUser(), _loadPins()])),
    ),
  };

  /// The + button: the screen dims and quick actions rise above a close (×) button.
  Future<void> _create() async {
    final action = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: const Color(0x990F172A),
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (dialog, _, _) => const _QuickActions(),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    );
    if (!mounted) return;
    if (action == 'check-in') await CheckInScreen.open(context, widget.auth);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffold,
      drawer: _SideMenu(auth: widget.auth, onProfile: _openProfile, onSettings: _openSettings, onPage: _openPage, onSignOut: () => _confirmSignOut(context, widget.auth)),
      body: AnimatedSwitcher(duration: const Duration(milliseconds: 260), switchInCurve: Curves.easeOutCubic, switchOutCurve: Curves.easeInCubic, child: _body()),
      bottomNavigationBar: _CurvedBar(tab: _tab, onTab: _go, onCreate: _create),
    );
  }
}

// ── Curved bottom bar ───────────────────────────────────────────────────────

/// One slot in the curved bar. [tab] is null for "Create", which opens a sheet instead.
class _Slot {
  const _Slot(this.label, this.icon, this.selectedIcon, [this.tab]);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final _Tab? tab;
}

const _slots = [_Slot('Dashboard', Icons.home_outlined, Icons.home_rounded, _Tab.home), _Slot('Sales', Icons.storefront_outlined, Icons.storefront_rounded, _Tab.sales), _Slot('Create', Icons.add_rounded, Icons.add_rounded), _Slot('Expense', Icons.description_outlined, Icons.description_rounded, _Tab.expense), _Slot('More', Icons.apps_rounded, Icons.apps_rounded, _Tab.more)];

/// The curved, labelled bottom bar (curved_labeled_navigation_bar): the selected tab's icon
/// rises into a blue circle in the curve. The package has a fixed height, so the phone's own
/// navigation inset (3-button bar or gesture bar) is added below it here.
class _CurvedBar extends StatelessWidget {
  const _CurvedBar({required this.tab, required this.onTab, required this.onCreate});
  final _Tab tab;
  final ValueChanged<_Tab> onTab;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final index = _slots.indexWhere((s) => s.tab == tab);
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        boxShadow: [BoxShadow(color: Color(0x140F172A), blurRadius: 20, offset: Offset(0, -4))],
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: inset),
        child: CurvedNavigationBar(
          index: index,
          height: 72,
          color: AppColors.surface,
          backgroundColor: AppColors.canvas,
          buttonBackgroundColor: AppColors.accent,
          animationCurve: Curves.easeOutCubic,
          animationDuration: const Duration(milliseconds: 420),
          iconPadding: 13,
          // "Create" opens its sheet and leaves the selected tab where it is.
          letIndexChange: (i) {
            final slot = _slots[i];
            if (slot.tab == null) {
              onCreate();
              return false;
            }
            return true;
          },
          onTap: (i) => onTab(_slots[i].tab!),
          items: [
            for (final (i, s) in _slots.indexed)
              CurvedNavigationBarItem(
                child: Semantics(
                  label: s.label,
                  selected: i == index,
                  button: true,
                  child: Icon(i == index ? s.selectedIcon : s.icon, size: s.tab == null ? 28 : 24, color: i == index ? Colors.white : (s.tab == null ? AppColors.accent : AppColors.inkMuted)),
                ),
                label: s.label,
                labelStyle: TextStyle(fontSize: 12, fontWeight: i == index ? FontWeight.w700 : FontWeight.w500, color: i == index ? AppColors.accent : AppColors.inkMuted),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the + button offers, over a dimmed screen. The × sits where the + was;
/// a tap anywhere else closes it too. Pops the chosen action's id.
class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: inset + 23,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 380),
                curve: Curves.easeOutBack,
                builder: (_, t, child) => Opacity(
                  opacity: t.clamp(0, 1),
                  child: Transform.translate(
                    offset: Offset(0, 40 * (1 - t)),
                    child: Transform.scale(scale: 0.7 + 0.3 * t, child: child),
                  ),
                ),
                child: Semantics(
                  button: true,
                  label: 'Day In',
                  child: GestureDetector(
                    onTap: () => Navigator.pop(context, 'check-in'),
                    child: Column(
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: AppColors.orange,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 3),
                            boxShadow: [BoxShadow(color: AppColors.orange.withValues(alpha: 0.45), blurRadius: 22, offset: const Offset(0, 8))],
                          ),
                          child: const Icon(Icons.location_on_rounded, color: Colors.white, size: 34),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Day In',
                          style: TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600, decoration: TextDecoration.none),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 34),
              Material(
                color: AppColors.accent,
                shape: const CircleBorder(),
                elevation: 4,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.pop(context),
                  child: const SizedBox(
                    width: 56,
                    height: 56,
                    child: Icon(Icons.close_rounded, color: Colors.white, size: 28, semanticLabel: 'Close'),
                  ),
                ),
              ),
            ],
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
        for (final (m, pages) in menuFor(user.opens)) _MenuGroup(icon: m.icon, color: m.color, title: m.title, options: [for (final page in pages) (page.title, page.icon, then(() => onPage(m, page)))]),
        const _Section('Account'),
        _MenuTile(icon: Icons.person_outline, title: 'My profile', onTap: then(onProfile)),
        _MenuTile(icon: Icons.lock_outline, title: 'Change password', onTap: then(() => ChangePasswordScreen.open(context, auth))),
        _MenuTile(icon: Icons.account_tree_outlined, title: 'Company', trailing: company, onTap: then(() => ChangeBranchScreen.open(context, auth))),
        const _Section('App'),
        _MenuTile(icon: Icons.settings_outlined, title: 'Settings', onTap: then(onSettings)),
        _MenuTile(icon: Icons.notifications_none_rounded, title: 'Notifications', onTap: then(() => NotificationScreen.open(context, auth))),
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
  const _MenuTile({required this.icon, required this.title, required this.onTap, this.trailing});
  final IconData icon;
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
                SizedBox(width: 36, child: Icon(icon, color: AppColors.inkSoft, size: 22)),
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

/// A module in the sidebar that opens in place to show its options.
class _MenuGroup extends StatefulWidget {
  const _MenuGroup({required this.icon, required this.color, required this.title, required this.options});
  final IconData icon;
  final Color color;
  final String title;
  final List<(String title, IconData icon, VoidCallback onTap)> options;

  @override
  State<_MenuGroup> createState() => _MenuGroupState();
}

class _MenuGroupState extends State<_MenuGroup> {
  bool _open = false;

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
                  onTap: () => setState(() => _open = !_open),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 50),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(color: widget.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
                          child: Icon(widget.icon, color: widget.color, size: 21),
                        ),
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
                                    Icon(icon, size: 20, color: AppColors.inkMuted),
                                    const SizedBox(width: 14),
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
  _Action('crm', 'CRM', 'Customers & leads', Icons.groups_rounded, AppColors.accent, 'Customers, leads and follow-ups.'),
  _Action('hr', 'HR', 'People & payroll', Icons.diversity_3_rounded, AppColors.violet, 'Leave, payslips and your HR records.'),
  _Action('settings', 'Settings', 'App settings', Icons.settings_rounded, AppColors.success, 'How the app looks and works.'),
];

/// What opens an All Menu tile; the tiles not named are open to every login.
final _tileAccess = <String, List<String>>{
  'sales-report': ['/sales/reports'],
  'inventory-report': ['/inventory/inventory-reports'],
  'product-gallery': ['/sales/orders'],
  'rtm': [for (final p in erpRtm.pages) ...?p.access],
};

class _Home extends StatefulWidget {
  const _Home({super.key, required this.auth, required this.pins, required this.onMenu, required this.onProfile, required this.onPage, required this.onManagePins, required this.onAction, required this.onSoon});
  final AuthService auth;
  final List<String> pins;
  final VoidCallback onMenu;
  final VoidCallback onProfile;
  final void Function(ErpModule module, ErpPage page) onPage;
  final VoidCallback onManagePins;
  final ValueChanged<_Action> onAction;
  final void Function(String title, IconData icon) onSoon;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  late DateTime _now = DateTime.now();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  /// Pull to refresh: the user's name, office and photo again from the ERP.
  Future<void> _refresh() async {
    final auth = widget.auth;
    await Future.wait([auth.refreshUser(), ProfilePhotos.sync(auth.db, auth.user!.id)]);
    if (mounted) setState(() => _now = DateTime.now());
  }

  void _openPin(_Action a) {
    final (m, p) = findPin(a.id)!;
    widget.onPage(m, p);
  }

  @override
  Widget build(BuildContext context) {
    final quick = [for (final key in widget.pins) _pinAction(key)];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: DecoratedBox(
        decoration: const BoxDecoration(gradient: _pageGradient),
        child: Column(
          children: [
            _HomeHeader(auth: widget.auth, now: _now, onMenu: widget.onMenu, onProfile: widget.onProfile, onBell: () => NotificationScreen.open(context, widget.auth)),
            Expanded(
              child: LogoRefresh(
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 32),
                  children: [
                    _SectionTitle(
                      'Quick Actions',
                      action: TextButton(
                        onPressed: widget.onManagePins,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                          foregroundColor: AppColors.accentStrong,
                          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                        child: const Text('Manage'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (quick.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text('No quick actions. Tap Manage to add some.', style: TextStyle(color: AppColors.inkMuted.withValues(alpha: 0.9))),
                      )
                    else
                      _TileGrid(actions: quick, onTap: _openPin, delay: 60),
                    const SizedBox(height: 26),
                    const _SectionTitle('All Menu'),
                    const SizedBox(height: 14),
                    _TileGrid(actions: [for (final a in _allMenu) if (seesAny(widget.auth.user?.opens, _tileAccess[a.id])) a], onTap: widget.onAction, delay: 160),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The blue band at the top: menu, company, notifications, and who is signed in.
class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.auth, required this.now, required this.onMenu, required this.onProfile, required this.onBell});
  final AuthService auth;
  final DateTime now;
  final VoidCallback onMenu;
  final VoidCallback onProfile;
  final VoidCallback onBell;

  @override
  Widget build(BuildContext context) {
    final user = auth.user!;
    final company = user.businessUnit ?? user.company ?? 'Bridge One';
    final address = user.officeAddress ?? user.office;
    final white = Colors.white.withValues(alpha: 0.92);
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3346E0), Color(0xFF5B3EE6)]),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(18)),
        boxShadow: [BoxShadow(color: Color(0x333346E0), blurRadius: 18, offset: Offset(0, 6))],
      ),
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
            child: Row(
              children: [
                _GlassButton(icon: Icons.menu_rounded, label: 'Menu', onTap: onMenu),
                const SizedBox(width: 14),
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.apartment_rounded, color: AppColors.accentStrong, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    company,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white),
                  ),
                ),
                const SizedBox(width: 8),
                _GlassButton(icon: Icons.notifications_none_rounded, label: 'Notifications', onTap: onBell),
              ],
            ),
          ),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.18)),
          Semantics(
            button: true,
            label: 'Profile',
            child: InkWell(
              onTap: onProfile,
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 18),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      child: ProfileAvatar(
                        userId: user.id,
                        initials: user.initials,
                        size: 70,
                        background: const LinearGradient(colors: [AppColors.accentSoft, AppColors.accentSoft]),
                        foreground: AppColors.accentStrong,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user.employeeName ?? user.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                          const SizedBox(height: 2),
                          Text(user.phone, style: TextStyle(fontSize: 15, color: white)),
                          if (address != null && address.isNotEmpty)
                            Text(
                              address,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14.5, color: white),
                            ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Icon(_greetingIcon(now), size: 17, color: white),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  '${_greeting(now)}  ·  ${_shortDate(now)}  ·  ${_time(now)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 14.5, color: white),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 30),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A see-through square button on the blue header.
class _GlassButton extends StatelessWidget {
  const _GlassButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withValues(alpha: 0.16),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
    ),
    child: InkWell(
      customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onTap: onTap,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Icon(icon, color: Colors.white, size: 26, semanticLabel: label),
      ),
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          text,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.ink),
        ),
      ),
      ?action,
    ],
  );
}

/// Three tiles a row.
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.actions, required this.onTap, required this.delay});
  final List<_Action> actions;
  final ValueChanged<_Action> onTap;
  final int delay;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: actions.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 14, crossAxisSpacing: 14, mainAxisExtent: 112 + 52 * scale),
      itemBuilder: (_, i) => FadeIn(
        delay: Duration(milliseconds: delay + i * 35),
        child: _ActionTile(action: actions[i], onTap: () => onTap(actions[i])),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({required this.action, required this.onTap});
  final _Action action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = action.color;
    final light = Color.lerp(c, Colors.white, 0.3)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Color(0x1A0F172A), blurRadius: 14, offset: Offset(0, 6))],
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomCenter, colors: [Color.lerp(c, Colors.white, 0.84)!, Colors.white]),
        border: Border.all(color: Colors.white, width: 1.2),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 18, 8, 12),
            child: Column(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(15),
                    gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [light, c]),
                    boxShadow: [BoxShadow(color: c.withValues(alpha: 0.3), blurRadius: 10, offset: const Offset(0, 4))],
                  ),
                  child: Icon(action.icon, color: Colors.white, size: 28),
                ),
                const SizedBox(height: 12),
                Text(
                  action.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.ink, height: 1.2),
                ),
                const SizedBox(height: 3),
                Text(
                  action.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Edit pins: pick which pages Home and More keep at hand, in the order picked.
class _ManagePins extends StatefulWidget {
  const _ManagePins({required this.selected, required this.opens});
  final List<String> selected;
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
              child: Text('${pinsFor(_picked, widget.opens).length} pinned. These open from the Home screen.', style: const TextStyle(color: AppColors.inkMuted)),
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
                        onChanged: (on) => setState(() => on == true ? _picked.add(pinKey(m, p)) : _picked.remove(pinKey(m, p))),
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
                        ..addAll(defaultPins),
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
  _SalesItem('Field Collection', Icons.monetization_on_rounded, _amber, 'Money collected from customers in the field.'),
  _SalesItem('Advance Collection', Icons.bolt_rounded, _amber, 'Money taken from customers in advance.'),
  _SalesItem('Item', Icons.inventory_2_rounded, AppColors.success, 'Items you can sell, with their prices and stock.'),
  _SalesItem('RTM', Icons.storefront_rounded, _pink, ''),
];

/// The soft background the Sales tab and its pages share.
const _pageGradient = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF1ECFB), Color(0xFFF5F1F6), Color(0xFFE5EDFB)]);

/// Sales in the bottom bar: its pages as cards. RTM opens its own list.
class _SalesTab extends StatelessWidget {
  const _SalesTab({required this.opens, required this.onRtm, required this.onPage, required this.onRefresh});
  final Set<String>? opens;
  final void Function(ErpModule module, ErpPage page) onPage;
  final RefreshCallback onRefresh;
  final VoidCallback onRtm;

  static List<String>? _access(_SalesItem item) => switch (item.title) {
    'RTM' => _tileAccess['rtm'],
    'Field Collection' => const ['/sales/collections'],
    'Item' => const ['/configuration/entity-master-data/item-profile'],
    _ => erpSales.pages.where((p) => p.title == item.title).firstOrNull?.access,
  };

  void _open(BuildContext context, _SalesItem item) {
    if (item.title == 'RTM') return onRtm();
    // A built ERP page opens as from the sidebar; the rest say they are coming.
    final page = erpSales.pages.where((p) => p.title == item.title).firstOrNull;
    if (page != null) return onPage(erpSales, page);
    ComingSoonScreen.open(context, title: item.title, icon: item.icon, about: item.about);
  }

  @override
  Widget build(BuildContext context) {
    final shown = [for (final s in _salesItems) if (seesAny(opens, _access(s))) s];
    return _CardList(title: 'Sales', items: [for (final s in shown) (s.title, s.icon, s.color)], onTap: (i) => _open(context, shown[i]), onRefresh: onRefresh);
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
    final light = Color.lerp(color, Colors.white, 0.3)!;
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
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [light, color]),
                      boxShadow: [BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 3))],
                    ),
                    child: Icon(icon, color: Colors.white, size: 22),
                  ),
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

/// Expense in the bottom bar: expenses and advances as cards.
class _ExpenseTab extends StatelessWidget {
  const _ExpenseTab({required this.auth, required this.onRefresh});
  final AuthService auth;
  final RefreshCallback onRefresh;

  @override
  Widget build(BuildContext context) => _CardList(
    title: 'Expense',
    onRefresh: onRefresh,
    items: [for (final e in _expenseItems) (e.title, e.icon, e.color)],
    onTap: (i) => ExpenseListScreen.open(context, auth, advance: i == 1),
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

String _greeting(DateTime t) => t.hour < 12 ? 'Good morning' : (t.hour < 17 ? 'Good afternoon' : 'Good evening');

IconData _greetingIcon(DateTime t) => t.hour < 12 ? Icons.wb_sunny_outlined : (t.hour < 17 ? Icons.wb_cloudy_outlined : Icons.nights_stay_outlined);

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "17 Dec".
String _shortDate(DateTime t) {
  final l = t.toLocal();
  return '${l.day} ${_months[l.month - 1]}';
}

String _time(DateTime t) {
  final l = t.toLocal();
  final hour = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '$hour:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
}
