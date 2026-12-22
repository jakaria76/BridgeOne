part of 'home_screen.dart';

// ── Home ─────────────────────────────────────────────────────────────
//
// A light page: the company and a glass pill (menu, search, notifications), the signed-in
// person on a blue card, Quick Access, this month's figures from Accounts (for a login that
// may open the Accounts Dashboard), and All Menu.

/// The home's colours.
abstract final class _Hc {
  static const card = Color(0xFFFFFFFF);
  static const raised = Color(0xFFF1F5F9);
  static const line = Color(0xFFE6EBF2);
  static const text = Color(0xFF0F172A);
  static const muted = Color(0xFF64748B);
  static const faint = Color(0xFF94A3B8);
  static const accent = Color(0xFF2563EB);
  static const green = Color(0xFF16A34A);
  static const red = Color(0xFFE11D48);
  static const amber = Color(0xFFF59E0B);
  static const violet = Color(0xFF7C3AED);
  static const pink = Color(0xFFDB2777);
  static const teal = Color(0xFF0D9488);
}

/// "৳49.2L", "৳2.6Cr", "৳8.5K", "-৳8.4L".
String _shortTaka(double v) {
  final a = v.abs();
  String one(double x) {
    final s = x.toStringAsFixed(1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  final body = a >= 1e7 ? '${one(a / 1e7)}Cr' : (a >= 1e5 ? '${one(a / 1e5)}L' : (a >= 1e3 ? '${one(a / 1e3)}K' : a.toStringAsFixed(0)));
  return '${v < 0 ? '-' : ''}৳$body';
}

/// "৳9,808,043.13".
String _fullTaka(double v) => taka(v).replaceFirst('৳ ', '৳');

String _pct(double v) => '${v.toStringAsFixed(1)}%';

const _longMonths = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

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

class _HomeState extends State<_Home> with WidgetsBindingObserver {
  late DateTime _now = DateTime.now();
  Timer? _clock;

  /// Unread notifications: the red number on the bell.
  int _unread = 0;

  /// This month's Accounts figures; null while loading, or when this login has none to see.
  AccountsDashboard? _money;
  bool _moneyLoading = false;

  bool get _seesMoney => seesAny(widget.auth.user?.opens, erpAccount.pages.first.access);

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) => setState(() => _now = DateTime.now()));
    unawaited(_loadMoney());
    unawaited(_loadUnread());
    NotificationApi.changed.addListener(_loadUnread);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _clock?.cancel();
    NotificationApi.changed.removeListener(_loadUnread);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back in the app: notifications may have come meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_loadUnread());
  }

  Future<void> _loadUnread() async {
    final user = widget.auth.user;
    if (user == null) return;
    final n = await NotificationApi(widget.auth.db, userId: user.id, userName: user.name).unread();
    if (mounted && n != _unread) setState(() => _unread = n);
  }

  Future<void> _openNotifications() async {
    await NotificationScreen.open(context, widget.auth);
    unawaited(_loadUnread());
  }

  Future<void> _loadMoney() async {
    if (!_seesMoney) return;
    final auth = widget.auth;
    setState(() => _moneyLoading = true);
    AccountsDashboard? got;
    try {
      final api = AccountsDashboardApi(auth.db, userId: auth.user!.id);
      got = await api.load(await api.scope());
    } catch (_) {
      // No access or no connection: the Accounts cards stay out.
    }
    if (mounted) {
      setState(() {
        _money = got;
        _moneyLoading = false;
      });
    }
  }

  /// Pull to refresh: the user's name, office and photo again from the ERP, and the figures.
  Future<void> _refresh() async {
    final auth = widget.auth;
    await Future.wait([auth.refreshUser(), ProfilePhotos.sync(auth.db, auth.user!.id), _loadMoney(), _loadUnread()]);
    if (mounted) setState(() => _now = DateTime.now());
  }

  void _openPin(_Action a) {
    final (m, p) = findPin(a.id)!;
    widget.onPage(m, p);
  }

  void _openAccounts() => widget.onPage(erpAccount, erpAccount.pages.first);

  Future<void> _search() async {
    final picked = await showModalBottomSheet<(ErpModule, ErpPage)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _Hc.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _MenuSearch(opens: widget.auth.user?.opens),
    );
    if (picked != null && mounted) widget.onPage(picked.$1, picked.$2);
  }

  @override
  Widget build(BuildContext context) {
    final quick = [for (final key in widget.pins) _pinAction(key)];
    final money = _money;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: _GlassBackdrop(
        child: LogoRefresh(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 8, 16, _underBar(context)),
            children: [
              _DarkTopBar(auth: widget.auth, onMenu: widget.onMenu, onSearch: _search, onBell: _openNotifications, unread: _unread),
              const SizedBox(height: 16),
              FadeIn(
                child: _ProfileCard(auth: widget.auth, now: _now, onTap: widget.onProfile),
              ),
              const SizedBox(height: 14),
              _DarkHeading('QUICK ACCESS', action: 'Manage', onAction: widget.onManagePins),
              const SizedBox(height: 4),
              _DarkCard(
                child: quick.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 14),
                        child: Text(
                          'No quick actions. Tap Manage to add some.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _Hc.muted, fontSize: 14),
                        ),
                      )
                    : _DarkGrid(actions: quick, onTap: _openPin, delay: 60),
              ),
              if (_seesMoney && (money != null || _moneyLoading)) ...[
                const SizedBox(height: 14),
                _DarkHeading('Overview', big: true, action: 'This month', onAction: _openAccounts),
                const SizedBox(height: 4),
                // Every card at once; until the figures come, grey bars where they go.
                _Wait(
                  waiting: money == null,
                  child: Builder(builder: (context) {
                    final data = money ?? _emptyDashboard(_now);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Overview(data: data, onTap: _openAccounts),
                        const SizedBox(height: 14),
                        _BalanceCard(data: data, onTap: _openAccounts),
                        const SizedBox(height: 14),
                        _TrendCard(data: data),
                        const SizedBox(height: 14),
                        _ReceivableCard(data: data, now: _now, onTap: _openAccounts),
                        const SizedBox(height: 14),
                        _MostExpenseCard(data: data, now: _now),
                      ],
                    );
                  }),
                ),
              ],
              const SizedBox(height: 16),
              const _DarkHeading('ALL MENU'),
              const SizedBox(height: 8),
              _DarkCard(
                child: _DarkGrid(
                  actions: [
                    for (final a in _allMenu)
                      if (seesAny(widget.auth.user?.opens, _tileAccess[a.id])) a,
                  ],
                  onTap: widget.onAction,
                  delay: 160,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Logo and company on the left; menu, search and notifications in a glass pill on the right.
class _DarkTopBar extends StatelessWidget {
  const _DarkTopBar({required this.auth, required this.onMenu, required this.onSearch, required this.onBell, this.unread = 0});
  final AuthService auth;
  final VoidCallback onMenu, onSearch, onBell;

  /// Unread notifications, shown in red on the bell.
  final int unread;

  @override
  Widget build(BuildContext context) {
    final user = auth.user!;
    final company = user.businessUnit ?? user.company ?? 'Bridge One';
    Widget button(IconData icon, String tip, VoidCallback tap) => IconButton(onPressed: tap, tooltip: tip, icon: Icon(icon, size: 23), color: _Hc.text, constraints: const BoxConstraints(minWidth: 44, minHeight: 44));
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _Hc.line),
          ),
          child: Image.asset(
            'assets/brand/logo.png',
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Icon(Icons.apartment_rounded, color: AppColors.accentStrong),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          // The app's name, with the business unit the login works in under it.
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'BridgeOne',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: 0.2, color: _Hc.text, height: 1.15),
              ),
              if (company != 'Bridge One')
                Text(
                  company,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _Hc.muted, height: 1.2),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: const Color(0xFFCBD5E1), width: 1.2),
            boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 14, offset: Offset(0, 4))],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [button(Icons.menu_rounded, 'Menu', onMenu), button(Icons.search_rounded, 'Search', onSearch), _Bell(unread: unread, onTap: onBell)]),
        ),
      ],
    );
  }
}

/// The signed-in person on a blue card: greeting, name, designation, ID and office.
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.auth, required this.now, required this.onTap});
  final AuthService auth;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final user = auth.user!;
    final address = user.officeAddress ?? user.office;
    final soft = Colors.white.withValues(alpha: 0.85);
    return Semantics(
      button: true,
      label: 'Profile',
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF60A5FA), Color(0xFF2563EB), Color(0xFF1E40AF)]),
          boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.35), blurRadius: 24, offset: const Offset(0, 10))],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 2),
                    ),
                    child: ProfileAvatar(
                      userId: user.id,
                      initials: user.initials,
                      size: 62,
                      background: const LinearGradient(colors: [AppColors.accentSoft, AppColors.accentSoft]),
                      foreground: AppColors.accentStrong,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${_greeting(now)},', style: TextStyle(fontSize: 13.5, color: soft)),
                        const SizedBox(height: 2),
                        Text(
                          user.employeeName ?? user.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                        if (user.designation case final d? when d.isNotEmpty)
                          Text(
                            d,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13.5, color: soft),
                          ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              user.employeeCode != null ? 'ID : ${user.employeeCode}' : user.phone,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
                            ),
                            if (address != null && address.isNotEmpty)
                              Container(
                                constraints: const BoxConstraints(maxWidth: 210),
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.55)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.location_on_outlined, size: 13, color: Colors.white),
                                    const SizedBox(width: 3),
                                    Flexible(
                                      child: Text(
                                        address,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12, color: Colors.white),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 28),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The home's page: a soft blue wash with a few blurred colour clouds that stay put while
/// the glass cards scroll over them.
class _GlassBackdrop extends StatelessWidget {
  const _GlassBackdrop({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Widget cloud(double size, Color color) => IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color.withValues(alpha: 0.32), color.withValues(alpha: 0)]),
        ),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF8FAFF), Color(0xFFEAF1FC), Color(0xFFE6EEFB)]),
          ),
        ),
        Positioned(top: -80, right: -90, child: cloud(320, const Color(0xFF60A5FA))),
        Positioned(top: 260, left: -120, child: cloud(300, const Color(0xFFA78BFA))),
        Positioned(bottom: 40, right: -80, child: cloud(300, const Color(0xFF34D399))),
        Positioned(bottom: -60, left: 20, child: cloud(260, const Color(0xFFFBBF24))),
        child,
      ],
    );
  }
}

/// A section heading: small capitals (or a bold title) with a blue link on the right.
class _DarkHeading extends StatelessWidget {
  const _DarkHeading(this.text, {this.action, this.onAction, this.big = false});
  final String text;
  final String? action;
  final VoidCallback? onAction;
  final bool big;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          text,
          style: big ? const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _Hc.text) : const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 1.4, color: _Hc.muted),
        ),
      ),
      if (action != null)
        TextButton(
          onPressed: onAction,
          style: TextButton.styleFrom(
            // Close to its heading: no extra room above and below the text.
            minimumSize: const Size(44, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            foregroundColor: _Hc.accent,
            textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [Text(action!), const Icon(Icons.chevron_right_rounded, size: 19)]),
        ),
    ],
  );
}

/// The bell of the top bar, with the unread count in a red badge (99+ at most).
class _Bell extends StatelessWidget {
  const _Bell({required this.unread, required this.onTap});
  final int unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = unread > 99 ? '99+' : '$unread';
    return IconButton(
      onPressed: onTap,
      tooltip: unread > 0 ? 'Notifications, $unread unread' : 'Notifications',
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      color: _Hc.text,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(unread > 0 ? Icons.notifications_rounded : Icons.notifications_none_rounded, size: 23),
          if (unread > 0)
            Positioned(
              top: -6,
              right: -8,
              child: Container(
                key: const Key('unread-badge'),
                constraints: const BoxConstraints(minWidth: 18),
                height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: Colors.white, width: 1.5),
                  boxShadow: const [BoxShadow(color: Color(0x40EF4444), blurRadius: 4, offset: Offset(0, 1))],
                ),
                child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800, height: 1)),
              ),
            ),
        ],
      ),
    );
  }
}

/// A white rounded card with a faint border and a soft shadow.
class _DarkCard extends StatelessWidget {
  const _DarkCard({required this.child, this.onTap, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [BoxShadow(color: Color(0x0D0F172A), blurRadius: 18, offset: Offset(0, 6))],
    ),
    child: Material(
      color: Colors.white.withValues(alpha: 0.8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.95), width: 1.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    ),
  );
}

/// Four tiles a row.
class _DarkGrid extends StatelessWidget {
  const _DarkGrid({required this.actions, required this.onTap, required this.delay});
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
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 10, crossAxisSpacing: 6, mainAxisExtent: 66 + 36 * scale),
      itemBuilder: (_, i) => FadeIn(
        delay: Duration(milliseconds: delay + i * 30),
        child: _DarkTile(action: actions[i], onTap: () => onTap(actions[i])),
      ),
    );
  }
}

/// A glossy, colourful icon over its title.
class _DarkTile extends StatelessWidget {
  const _DarkTile({required this.action, required this.onTap});
  final _Action action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(14),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          AppIcon(action.title, fallback: action.icon, color: action.color, size: 50),
          const SizedBox(height: 8),
          Text(
            action.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: _Hc.text, height: 1.2),
          ),
        ],
      ),
    ),
  );
}

/// A small rounded label: "72.7% of revenue", "↗27.3%".
class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.color = _Hc.muted, this.icon});
  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => _Wait.of(context) ? const _Bar(width: 70, height: 20, radius: 20) : Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 3)],
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
          ),
        ),
      ],
    ),
  );
}

/// Whether the Overview's figures are still on their way from the database.
class _Wait extends InheritedWidget {
  const _Wait({required this.waiting, required super.child});
  final bool waiting;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Wait>()?.waiting ?? false;

  @override
  bool updateShouldNotify(_Wait old) => old.waiting != waiting;
}

/// A soft, pulsing grey bar where a figure will go.
class _Bar extends StatefulWidget {
  const _Bar({required this.width, required this.height, this.radius = 6});
  final double width, height, radius;

  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 0.45, end: 1.0).animate(_pulse),
    child: Container(
      key: const Key('figure-waiting'),
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(color: _Hc.raised, borderRadius: BorderRadius.circular(widget.radius)),
    ),
  );
}

/// A figure: its text, or a grey bar of about its size while it is on its way.
class _Num extends StatelessWidget {
  const _Num(this.text, {required this.style, required this.width});
  final String text;
  final TextStyle style;
  final double width;

  @override
  Widget build(BuildContext context) => _Wait.of(context)
      ? Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: _Bar(width: width, height: (style.fontSize ?? 14) * 0.95))
      : Text(text, style: style);
}

/// Zeros and the last 12 months: the Overview's shape while its figures load.
AccountsDashboard _emptyDashboard(DateTime now) => AccountsDashboard(
  from: DateTime(now.year, now.month),
  to: now,
  year: now.year,
  payable: 0,
  receivable: 0,
  cashInHand: 0,
  cashAtBank: 0,
  income: 0,
  expense: 0,
  periodCashInHand: 0,
  periodCashAtBank: 0,
  opening: 0,
  receive: 0,
  payments: 0,
  closing: 0,
  ratios: const [],
  monthly: const [],
  trend: [
    for (var i = 11; i >= 0; i--)
      if (DateTime(now.year, now.month - i) case final m) (month: '${_months[m.month - 1]} ${m.year}', income: 0.0, expense: 0.0, sales: 0.0, purchase: 0.0),
  ],
);

/// Revenue, cost of sales, gross profit, expense and net profit for this month.
class _Overview extends StatelessWidget {
  const _Overview({required this.data, required this.onTap});
  final AccountsDashboard data;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rev = data.revenue, cogs = data.cogs, gross = data.grossProfit, net = data.netProfit;
    final expense = data.expense - data.cogs;
    double of(double v) => rev != 0 ? v / rev * 100 : 0;
    Widget margin(double v, String label) {
      final up = v >= 0;
      return Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _Pill(_pct(v.abs()), color: up ? _Hc.green : _Hc.red, icon: up ? Icons.trending_up_rounded : Icons.trending_down_rounded),
          Text(label, style: const TextStyle(fontSize: 12, color: _Hc.muted)),
        ],
      );
    }

    Widget pair(Widget a, Widget b) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: a),
          const SizedBox(width: 12),
          Expanded(child: b),
        ],
      ),
    );
    return Column(
      children: [
        pair(
          _FigureCard(
            title: 'Revenue',
            value: rev,
            icon: Icons.trending_up_rounded,
            color: _Hc.accent,
            onTap: onTap,
            foot: const Text('Total income this period', style: TextStyle(fontSize: 12, color: _Hc.muted)),
          ),
          _FigureCard(
            title: 'Cost of sales',
            value: cogs,
            icon: Icons.inventory_2_rounded,
            color: _Hc.amber,
            onTap: onTap,
            foot: Align(alignment: Alignment.centerLeft, child: _Pill('${_pct(of(cogs))} of revenue')),
          ),
        ),
        const SizedBox(height: 12),
        pair(
          _FigureCard(title: 'Gross profit', value: gross, icon: Icons.savings_rounded, color: _Hc.green, onTap: onTap, foot: margin(of(gross), 'Gross margin')),
          _FigureCard(
            title: 'Expense',
            value: expense,
            icon: Icons.receipt_long_rounded,
            color: _Hc.pink,
            onTap: onTap,
            foot: Align(alignment: Alignment.centerLeft, child: _Pill('${_pct(of(expense))} of revenue')),
          ),
        ),
        const SizedBox(height: 12),
        _FigureCard(title: 'Net profit', value: net, icon: Icons.account_balance_wallet_rounded, color: _Hc.violet, onTap: onTap, foot: margin(of(net), 'Net margin')),
      ],
    );
  }
}

class _FigureCard extends StatelessWidget {
  const _FigureCard({required this.title, required this.value, required this.icon, required this.color, required this.foot, required this.onTap});
  final String title;
  final double value;
  final IconData icon;
  final Color color;
  final Widget foot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _DarkCard(
    onTap: onTap,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 13.5, color: _Hc.muted, fontWeight: FontWeight.w500),
                ),
              ),
            ),
            AppIcon(title, fallback: icon, color: color, size: 40),
          ],
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: _Num(
            _fullTaka(value),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _Hc.text),
            width: 110,
          ),
        ),
        const SizedBox(height: 8),
        foot,
      ],
    ),
  );
}

/// Cash, bank and stock as on today: a ring and its legend.
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.data, required this.onTap});
  final AccountsDashboard data;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final parts = [('Cash', data.cashInHand, _Hc.green), ('Bank', data.cashAtBank, _Hc.accent), ('Inventory', data.inventory, _Hc.amber)];
    final total = parts.fold(0.0, (s, p) => s + p.$2);
    final positive = parts.fold(0.0, (s, p) => s + math.max(0, p.$2));
    return _DarkCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Balance',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _Hc.text),
          ),
          const SizedBox(height: 2),
          const Text('Cash, bank & stock · as on today', style: TextStyle(fontSize: 12.5, color: _Hc.muted)),
          const SizedBox(height: 16),
          Row(
            children: [
              SizedBox(
                width: 128,
                height: 128,
                child: CustomPaint(
                  painter: _DonutPainter([for (final p in parts) (math.max(0.0, p.$2), p.$3)]),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _Num(
                          _shortTaka(total),
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _Hc.text),
                          width: 56,
                        ),
                        const Text('total', style: TextStyle(fontSize: 11.5, color: _Hc.muted)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  children: [
                    for (final p in parts)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(color: p.$3, borderRadius: BorderRadius.circular(3)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(p.$1, style: const TextStyle(fontSize: 13.5, color: _Hc.text)),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                _Num(
                                  _shortTaka(p.$2),
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _Hc.text),
                                  width: 52,
                                ),
                                const SizedBox(height: 2),
                                _Num(_pct(positive > 0 ? math.max(0, p.$2) / positive * 100 : 0), style: const TextStyle(fontSize: 11.5, color: _Hc.muted), width: 30),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.parts);
  final List<(double, Color)> parts;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 16.0;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.shortestSide / 2 - stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = _Hc.raised);
    final total = parts.fold(0.0, (s, p) => s + p.$1);
    if (total <= 0) return;
    var start = -math.pi / 2;
    const gap = 0.035;
    for (final (v, c) in parts) {
      final sweep = v / total * math.pi * 2;
      if (sweep <= 0) continue;
      canvas.drawArc(rect, start + (sweep > gap * 2 ? gap / 2 : 0), sweep > gap * 2 ? sweep - gap : sweep, false, paint..color = c);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.parts.toString() != parts.toString();
}

/// The last 12 months of sales or expense as a line.
class _TrendCard extends StatefulWidget {
  const _TrendCard({required this.data});
  final AccountsDashboard data;

  @override
  State<_TrendCard> createState() => _TrendCardState();
}

class _TrendCardState extends State<_TrendCard> {
  /// 0 Purchase, 1 Sales, 2 Expense.
  int _series = 1;

  static const _names = ['Purchase', 'Sales', 'Expense'];
  static const _colors = [_Hc.violet, _Hc.accent, _Hc.teal];

  @override
  Widget build(BuildContext context) {
    final trend = widget.data.trend;
    if (trend.isEmpty) return const SizedBox.shrink();
    List<double> of(int s) => [for (final m in trend) s == 0 ? m.purchase : (s == 1 ? m.sales : m.expense)];
    final values = of(_series);
    double sum(List<double> v) => v.fold(0.0, (s, x) => s + x);
    final total = sum(values), purchases = sum(of(0));
    final color = _colors[_series];
    // As the ERP: purchase shows its peak month; sales and expense their share of purchase.
    final String note;
    if (_series == 0) {
      final peak = values.indexed.fold<(int, double)?>(null, (best, e) => e.$2 > 0 && (best == null || e.$2 > best.$2) ? e : best);
      note = peak == null ? 'No purchases' : 'Peak: ${_longMonths[_monthIndex(trend[peak.$1].month)]}';
    } else {
      note = purchases > 0 ? '${_pct(total / purchases * 100)} of purchase' : 'Avg ${_shortTaka(total / 12)} / month';
    }
    Widget seg(int s) {
      final on = _series == s;
      return GestureDetector(
        onTap: () => setState(() => _series = s),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: on ? _Hc.accent : Colors.transparent, borderRadius: BorderRadius.circular(20)),
          child: Text(
            _names[s],
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: on ? Colors.white : _Hc.muted),
          ),
        ),
      );
    }

    return _DarkCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_names[_series]} trend',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _Hc.text),
                    ),
                    const SizedBox(height: 2),
                    Text('Last 12 months · ${trend.first.month} – ${trend.last.month}', style: const TextStyle(fontSize: 12.5, color: _Hc.muted)),
                  ],
                ),
              ),
              const AppIcon('trend', fallback: Icons.show_chart_rounded, size: 40),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: _Hc.raised, borderRadius: BorderRadius.circular(22)),
            child: Row(
              children: [
                Expanded(child: seg(0)),
                Expanded(child: seg(1)),
                Expanded(child: seg(2)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _Num(
              _fullTaka(total),
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _Hc.text),
              width: 140,
            ),
          ),
          const SizedBox(height: 6),
          _Pill(note, color: color),
          const SizedBox(height: 16),
          SizedBox(
            height: 150,
            width: double.infinity,
            child: _Wait.of(context) ? const _Bar(width: double.infinity, height: 150, radius: 14) : CustomPaint(painter: _LinePainter(values, [for (final m in trend) m.month.split(' ').first], color)),
          ),
        ],
      ),
    );
  }
}

/// "Mar 2026" → 2.
int _monthIndex(String month) => math.max(0, _months.indexOf(month.split(' ').first));

class _LinePainter extends CustomPainter {
  _LinePainter(this.values, this.labels, this.color);
  final List<double> values;
  final List<String> labels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const labelH = 18.0, top = 30.0;
    final h = size.height - labelH - top;
    final maxV = values.fold(0.0, (m, v) => math.max(m, v));
    final minV = values.fold(0.0, (m, v) => math.min(m, v));
    final span = maxV - minV == 0 ? 1.0 : maxV - minV;
    final step = values.length > 1 ? size.width / (values.length - 1) : size.width;
    final pts = [for (var i = 0; i < values.length; i++) Offset(i * step, top + h - (values[i] - minV) / span * h)];

    final grid = Paint()
      ..color = _Hc.line
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = top + h * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i - 1], b = pts[i];
      final mid = (a.dx + b.dx) / 2;
      line.cubicTo(mid, a.dy, mid, b.dy, b.dx, b.dy);
    }
    final area = Path.from(line)
      ..lineTo(pts.last.dx, top + h)
      ..lineTo(pts.first.dx, top + h)
      ..close();
    canvas.drawPath(area, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0)]).createShader(Rect.fromLTWH(0, top, size.width, h)));
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round,
    );

    // The last month, marked and labelled.
    final last = pts.last;
    canvas.drawCircle(last, 6, Paint()..color = color.withValues(alpha: 0.3));
    canvas.drawCircle(last, 3.6, Paint()..color = Colors.white);
    final tip = TextPainter(
      text: TextSpan(
        text: _shortTaka(values.last),
        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final box = Rect.fromLTWH((last.dx - tip.width - 16).clamp(0, size.width - tip.width - 16), math.max(0, last.dy - tip.height - 18), tip.width + 16, tip.height + 8);
    canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(8)), Paint()..color = color);
    tip.paint(canvas, box.topLeft + const Offset(8, 4));

    for (var i = 0; i < labels.length; i += 2) {
      final t = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: const TextStyle(fontSize: 10.5, color: _Hc.faint),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(canvas, Offset((i * step - t.width / 2).clamp(0, size.width - t.width), size.height - t.height));
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.color != color || old.values.toString() != values.toString();
}

/// What customers owe against what is owed to suppliers.
class _ReceivableCard extends StatelessWidget {
  const _ReceivableCard({required this.data, required this.now, required this.onTap});
  final AccountsDashboard data;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rec = data.receivable, pay = data.payable;
    final r = math.max(0.0, rec), p = math.max(0.0, pay);
    final sum = r + p;
    final recShare = sum > 0 ? r / sum : 0.5;
    final net = rec - pay;
    Widget tile(String label, String value, String? sub, Color color) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: _Hc.raised, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: _Hc.muted),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: _Num(
                value,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color),
                width: 56,
              ),
            ),
            if (sub != null) ...[const SizedBox(height: 2), _Num(sub, style: const TextStyle(fontSize: 11, color: _Hc.faint), width: 40)],
          ],
        ),
      ),
    );
    return _DarkCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Receivable & payable',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _Hc.text),
          ),
          const SizedBox(height: 2),
          Text('As of ${now.day} ${_months[now.month - 1]} ${now.year}', style: const TextStyle(fontSize: 12.5, color: _Hc.muted)),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 10,
              child: Row(
                children: [
                  Expanded(
                    flex: math.max(1, (recShare * 1000).round()),
                    child: const ColoredBox(color: _Hc.green),
                  ),
                  const SizedBox(width: 3),
                  Expanded(
                    flex: math.max(1, ((1 - recShare) * 1000).round()),
                    child: const ColoredBox(color: _Hc.red),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(children: [tile('Receivable', _shortTaka(rec), _pct(recShare * 100), _Hc.green), const SizedBox(width: 8), tile('Payable', _shortTaka(pay), _pct((1 - recShare) * 100), _Hc.red), const SizedBox(width: 8), tile('Net position', _shortTaka(net), net < 0 ? 'Owe more' : 'Owed more', net < 0 ? _Hc.red : _Hc.green)]),
        ],
      ),
    );
  }
}

/// This month's biggest expense heads.
class _MostExpenseCard extends StatelessWidget {
  const _MostExpenseCard({required this.data, required this.now});
  final AccountsDashboard data;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final top = data.topExpenses.take(5).toList();
    final most = top.isEmpty ? 1.0 : math.max(1.0, top.first.amount);
    const colors = [_Hc.pink, _Hc.amber, _Hc.violet, _Hc.teal, _Hc.accent];
    return _DarkCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Most expense',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _Hc.text),
          ),
          const SizedBox(height: 2),
          Text('${_longMonths[now.month - 1]} ${now.year}', style: const TextStyle(fontSize: 12.5, color: _Hc.muted)),
          const SizedBox(height: 12),
          if (_Wait.of(context))
            for (final w in const [0.9, 0.7, 0.5])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FractionallySizedBox(widthFactor: w, child: const _Bar(width: double.infinity, height: 13)),
                    const SizedBox(height: 8),
                    const _Bar(width: double.infinity, height: 6, radius: 4),
                  ],
                ),
              )
          else if (top.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.receipt_long_outlined, color: _Hc.faint, size: 34),
                    SizedBox(height: 8),
                    Text('No expense posted this month', style: TextStyle(fontSize: 13.5, color: _Hc.muted)),
                  ],
                ),
              ),
            )
          else
            for (final (i, e) in top.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            e.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.5, color: _Hc.text),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _shortTaka(e.amount),
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: _Hc.text),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(value: (e.amount / most).clamp(0, 1), minHeight: 6, backgroundColor: _Hc.raised, color: colors[i % colors.length]),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// Search: every page this login may open, by name or module.
class _MenuSearch extends StatefulWidget {
  const _MenuSearch({required this.opens});
  final Set<String>? opens;

  @override
  State<_MenuSearch> createState() => _MenuSearchState();
}

class _MenuSearchState extends State<_MenuSearch> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final hits = [
      for (final (m, pages) in menuFor(widget.opens))
        for (final p in pages)
          if (q.isEmpty || p.title.toLowerCase().contains(q) || m.title.toLowerCase().contains(q)) (m, p),
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: _Hc.faint, borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: TextField(
                key: const Key('home-search'),
                autofocus: true,
                onChanged: (v) => setState(() => _q = v),
                style: const TextStyle(color: _Hc.text),
                cursorColor: _Hc.accent,
                decoration: InputDecoration(
                  hintText: 'Search pages',
                  hintStyle: const TextStyle(color: _Hc.faint),
                  prefixIcon: const Icon(Icons.search_rounded, color: _Hc.muted),
                  filled: true,
                  fillColor: _Hc.raised,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                ),
              ),
            ),
            Expanded(
              child: hits.isEmpty
                  ? const Center(
                      child: Text('No page matches.', style: TextStyle(color: _Hc.muted)),
                    )
                  : ListView.builder(
                      itemCount: hits.length,
                      itemBuilder: (_, i) {
                        final (m, p) = hits[i];
                        return ListTile(
                          leading: AppIcon(p.title, fallback: p.icon, color: m.color, size: 38),
                          title: Text(
                            p.title,
                            style: const TextStyle(color: _Hc.text, fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(m.title, style: const TextStyle(color: _Hc.muted)),
                          onTap: () => Navigator.pop(context, (m, p)),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Bottom bar ──────────────────────────────────────────────────────────────

/// Room to leave at the end of a page that scrolls under the bar, so its last item clears
/// the bar and the + with space to spare. The Scaffold reports the bar's height (navigation
/// inset included) as the bottom padding; the bar's own height stands in when it does not.
double _underBar(BuildContext context) => math.max(MediaQuery.paddingOf(context).bottom, _FloatingBar.height + MediaQuery.viewPaddingOf(context).bottom) + 48;

/// Where the + button's centre sits above the phone's own navigation inset; the × of the
/// quick actions lands on the same spot.
const _createCentre = 71.0;

//// A floating frosted-glass bar: the tabs, and a raised blue + sitting in a notch.
class _FloatingBar extends StatelessWidget {
  const _FloatingBar({super.key, required this.slots, required this.tab, required this.onTab, required this.onCreate});
  final List<_Slot> slots;
  final _Tab tab;
  final ValueChanged<_Tab> onTab;
  final VoidCallback onCreate;

  /// The bar's height above the phone's navigation inset, the + included.
  static const height = _barH + _lift + 12;
  static const _barH = 66.0, _lift = 22.0, _button = 58.0, _notch = 37.0;

  /// Saturation 1.6 on what the glass blurs (as frosted glass keeps colours lively).
  static const _saturate = ColorFilter.matrix([
    1.47244, -0.42912, -0.04332, 0, 0, //
    -0.12756, 1.17088, -0.04332, 0, 0, //
    -0.12756, -0.42912, 1.55668, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    final create = slots.indexWhere((s) => s.tab == null);
    const idle = Color(0xFF334155);
    final bar = Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, inset + 12),
      child: SizedBox(
        height: _barH + _lift,
        child: LayoutBuilder(
          builder: (_, c) {
            final w = c.maxWidth / slots.length;
            final centre = create < 0 ? null : w * create + w / 2;
            // The + stands this far above the bar's top edge; the notch is cut around it.
            const rise = _lift - _button / 2;
            final shape = _NotchedBar(centre: centre, radius: _notch, rise: rise);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: _barH,
                  child: CustomPaint(
                    painter: _BarShadow(shape),
                    foregroundPainter: _BarEdge(shape),
                    child: ClipPath(
                      clipper: shape,
                      // Frosted glass: what scrolls behind is blurred and its colours kept lively, under a
                      // thin white tint and a sheen at the top.
                      child: BackdropFilter(
                        filter: ui.ImageFilter.compose(outer: _saturate, inner: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24)),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withValues(alpha: 0.42), Colors.white.withValues(alpha: 0.26)]),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.center, colors: [Colors.white.withValues(alpha: 0.38), Colors.white.withValues(alpha: 0)]),
                            ),
                            child: Row(
                              children: [
                                for (final s in slots)
                                  Expanded(
                                    child: s.tab == null
                                        ? Semantics(
                                            button: true,
                                            label: s.label,
                                            child: InkWell(
                                              onTap: onCreate,
                                              child: Align(
                                                alignment: Alignment.bottomCenter,
                                                child: Padding(
                                                  padding: const EdgeInsets.only(bottom: 8),
                                                  child: ExcludeSemantics(
                                                    child: Text(
                                                      s.label,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: idle),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          )
                                        : _BarItem(slot: s, selected: s.tab == tab, idle: idle, onTap: () => onTab(s.tab!)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (centre != null)
                  Positioned(
                    top: 0,
                    left: centre - _button / 2,
                    width: _button,
                    height: _button,
                    child: GestureDetector(
                      onTap: onCreate,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const RadialGradient(center: Alignment(-0.3, -0.4), radius: 0.9, colors: [Color(0xFF7CB8FF), Color(0xFF2F7BF6), Color(0xFF1D5FE0)]),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 2.5),
                          boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.45), blurRadius: 18, offset: const Offset(0, 7))],
                        ),
                        child: const Icon(Icons.add_rounded, color: Colors.white, size: 30),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
    // Every tab scrolls under the glass.
    return bar;
  }
}

/// The bar's outline: a rounded rectangle with a round notch around the + button.
class _NotchedBar extends CustomClipper<Path> {
  const _NotchedBar({required this.centre, required this.radius, required this.rise});
  final double? centre;
  final double radius, rise;

  Path outline(Size size) {
    const r = 26.0;
    final p = Path()..moveTo(0, r);
    p.arcToPoint(const Offset(r, 0), radius: const Radius.circular(r));
    final c = centre;
    if (c != null) {
      // Where the notch's circle (centre [rise] above the edge) crosses the top edge.
      final half = math.sqrt(math.max(0, radius * radius - rise * rise));
      const ease = 10.0;
      p
        ..lineTo(c - half - ease, 0)
        ..quadraticBezierTo(c - half, 0, c - half + 1.5, 3)
        ..arcToPoint(Offset(c + half - 1.5, 3), radius: Radius.circular(radius), clockwise: false)
        ..quadraticBezierTo(c + half, 0, c + half + ease, 0);
    }
    p
      ..lineTo(size.width - r, 0)
      ..arcToPoint(Offset(size.width, r), radius: const Radius.circular(r))
      ..lineTo(size.width, size.height - r)
      ..arcToPoint(Offset(size.width - r, size.height), radius: const Radius.circular(r))
      ..lineTo(r, size.height)
      ..arcToPoint(Offset(0, size.height - r), radius: const Radius.circular(r))
      ..close();
    return p;
  }

  @override
  Path getClip(Size size) => outline(size);

  @override
  bool shouldReclip(_NotchedBar oldClipper) => oldClipper.centre != centre;
}

class _BarShadow extends CustomPainter {
  _BarShadow(this.shape);
  final _NotchedBar shape;

  @override
  void paint(Canvas canvas, Size size) {
    // Only around the glass: a shadow under it would grey what shows through.
    final outline = shape.outline(size);
    canvas
      ..save()
      ..clipPath(Path.combine(PathOperation.difference, Path()..addRect(Rect.fromLTWH(-40, -40, size.width + 80, size.height + 80)), outline))
      ..drawShadow(outline.shift(const Offset(0, 2)), const Color(0x400F172A), 14, true)
      ..restore();
  }

  @override
  bool shouldRepaint(_BarShadow oldDelegate) => oldDelegate.shape.centre != shape.centre;
}

class _BarEdge extends CustomPainter {
  _BarEdge(this.shape);
  final _NotchedBar shape;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = shape.outline(size);
    // A faint dark line keeps the glass apart from a white page; the white rim, bright at the
    // top and fading down, is the light on the glass edge.
    canvas
      ..drawPath(
        outline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0x1F0F172A),
      )
      ..drawPath(
        outline.shift(const Offset(0, 0.6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withValues(alpha: 0.95), Colors.white.withValues(alpha: 0.25)]).createShader(Offset.zero & size),
      );
  }

  @override
  bool shouldRepaint(_BarEdge oldDelegate) => oldDelegate.shape.centre != shape.centre;
}

class _BarItem extends StatelessWidget {
  const _BarItem({required this.slot, required this.selected, required this.idle, required this.onTap});
  final _Slot slot;
  final bool selected;
  final Color idle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? slot.colors.last : idle;
    return Semantics(
      button: true,
      selected: selected,
      label: slot.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: ExcludeSemantics(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
                decoration: BoxDecoration(color: selected ? slot.colors.last.withValues(alpha: 0.14) : Colors.transparent, borderRadius: BorderRadius.circular(14)),
                // The icon in its own colours, a little paler when not selected.
                child: Opacity(
                  opacity: selected ? 1 : 0.85,
                  child: ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (r) => LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: slot.colors).createShader(r),
                    child: Icon(selected ? slot.selectedIcon : slot.icon, size: 25, color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                slot.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
