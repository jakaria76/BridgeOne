part of 'home_screen.dart';

/// Menu in the bottom bar: search, the pinned pages, every module's pages in its own group,
/// the account and app settings, and Sign out. A list, or a grid of icons.
class _MoreTab extends StatefulWidget {
  const _MoreTab({required this.auth, required this.opens, required this.pins, required this.onPage, required this.onTogglePin, required this.onSetPins, required this.onProfile, required this.onSettings, required this.onSignOut, required this.onRefresh});
  final AuthService auth;
  final Set<String>? opens;
  final List<String> pins;
  final void Function(ErpModule module, ErpPage page) onPage;
  final void Function(ErpModule module, ErpPage page) onTogglePin;

  /// Saves Quick Access as these pins, in this order.
  final ValueChanged<List<String>> onSetPins;
  final VoidCallback onProfile;
  final VoidCallback onSettings;
  final VoidCallback onSignOut;
  final RefreshCallback onRefresh;

  @override
  State<_MoreTab> createState() => _MoreTabState();
}

class _MoreTabState extends State<_MoreTab> {
  bool get _grid => _menuGrid;
  set _grid(bool v) => _menuGrid = v;

  final _search = TextEditingController();
  String _query = '';

  /// Edit: a tap pins (+) or unpins (−) a page instead of opening it.
  bool _editing = false;

  List<(ErpModule, List<ErpPage>)> get _menu => menuFor(widget.opens);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Pages whose name, or whose module's name, has the words typed.
  List<(ErpModule, ErpPage)> get _results {
    final words = _query.toLowerCase().split(' ').where((w) => w.isNotEmpty).toList();
    return [
      for (final (m, pages) in _menu)
        for (final p in pages)
          if (words.every((w) => '${p.title} ${m.title}'.toLowerCase().contains(w))) (m, p),
    ];
  }

  /// A page's name in its group: Purchase's pages drop "Purchase", RTM's drop "RTM".
  static String _short(ErpModule m, ErpPage p) {
    if (m == erpPurchase && p.title.startsWith('Purchase ')) return p.title.substring(9);
    if (m == erpRtm && p.title.startsWith('RTM ')) return p.title.substring(4);
    if (m == erpRtm && p.title == 'Distributor Stock') return 'Stock Report';
    return p.title;
  }

  /// A page's name under its icon in the grid: shorter still, as its group says the rest.
  static const _gridNames = {
    'Sales Dashboard': 'Dashboard',
    'Sales Quotation': 'Quotation',
    'Sales Order': 'Order',
    'Sales Delivery': 'Delivery',
    'Sales Return': 'Return',
    'Advance Collection': 'Advance',
    'Sales Report': 'Report',
    'Sales Analytics': 'Analytics',
    'Accounts Dashboard': 'Dashboard',
    'Daily Summary Report': 'Daily Summary',
    'Expense & Advance': 'Expense',
    'Inventory Dashboard': 'Dashboard',
    'Inventory Report': 'Report',
    'Payroll Dashboard': 'Payroll',
    'Attendance Calendar': 'Calendar',
    'Leave Application': 'Leave',
    'Movement Application': 'Movement',
    'Employee Directory': 'Directory',
    'Multi-layer approvals': 'Approvals',
  };

  static String _gridName(ErpModule m, ErpPage p) => _gridNames[p.title] ?? _short(m, p);

  static String _group(ErpModule m) => m == erpRtm ? 'RTM' : m.title;

  /// Pins in Quick Access, unpins out of it; Quick Access holds [maxPins].
  void _toggle(ErpModule m, ErpPage p) {
    final key = pinKey(m, p);
    final pins = [...widget.pins];
    if (pins.contains(key)) {
      pins.remove(key);
    } else if (pins.length >= maxPins) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Quick Access holds $maxPins. Remove one first.'), behavior: SnackBarBehavior.floating));
      return;
    } else {
      pins.add(key);
    }
    widget.onSetPins(pins);
  }

  _MenuRow _pageRow(ErpModule m, ErpPage p, {bool short = true}) {
    final pinned = widget.pins.contains(pinKey(m, p));
    return _MenuRow(title: short ? _short(m, p) : p.title, gridTitle: short ? _gridName(m, p) : null, icon: p.title, fallback: p.icon, color: m.color, badge: !_editing ? null : (pinned ? _Badge.remove : _Badge.add), onTap: _editing ? () => _toggle(m, p) : () => widget.onPage(m, p), onLongPress: _editing ? null : () => widget.onTogglePin(m, p));
  }

  @override
  Widget build(BuildContext context) {
    final searching = _query.trim().isNotEmpty;
    final bottom = _underBar(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: ColoredBox(
        color: const Color(0xFFF2F5FA),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Title band.
            Container(
              color: Colors.white,
              padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 12, 16, 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Menu',
                      style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.ink),
                    ),
                  ),
                  _ViewToggle(grid: _grid, onChanged: (g) => setState(() => _grid = g)),
                ],
              ),
            ),
            Expanded(
              child: LogoRefresh(
                onRefresh: widget.onRefresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(16, 16, 16, bottom),
                  children: [
                    _SearchBox(controller: _search, hint: 'Search menu', onChanged: (q) => setState(() => _query = q)),
                    const SizedBox(height: 18),
                    if (searching) ..._searchResults() else ..._overview(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _searchResults() {
    final results = _results;
    return [
      _GroupTitle('${results.length} found'),
      if (results.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Text(
            'Nothing matches. Try another word.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.inkMuted),
          ),
        )
      else
        _MenuGroupCard(grid: _grid, rows: [for (final (m, p) in results) _pageRow(m, p, short: false)]),
    ];
  }

  List<Widget> _overview() {
    final auth = widget.auth;
    final pins = [
      for (final key in widget.pins)
        if (findPin(key) case (final m, final p)) _pageRow(m, p, short: false),
    ];
    return [
      _GroupTitle('Quick Access', action: _editing ? 'Done' : 'Edit', onAction: () => setState(() => _editing = !_editing)),
      if (pins.isEmpty)
        _MenuGroupCard(
          grid: false,
          rows: [_MenuRow(title: _editing ? 'Tap + on a function to add it' : 'Add pages to Quick Access', icon: '', fallback: Icons.add_rounded, color: AppColors.accent, onTap: () => setState(() => _editing = true))],
        )
      else
        _MenuGroupCard(grid: _grid, rows: pins),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
        child: Text(_editing ? 'Tap a function — or a search result — to pin or unpin it. ${math.max(0, maxPins - widget.pins.length)} of $maxPins free.' : 'These open from Home. Long-press any function to pin it.', style: const TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
      ),
      for (final (m, pages) in _menu) ...[
        const SizedBox(height: 22),
        _GroupTitle(_group(m)),
        _MenuGroupCard(grid: _grid, rows: [for (final p in pages) _pageRow(m, p)]),
      ],
      const SizedBox(height: 22),
      const _GroupTitle('Account Setting'),
      _MenuGroupCard(
        grid: _grid,
        rows: [
          _MenuRow(title: 'My Profile', icon: 'My Profile Account', fallback: Icons.person_outline, color: AppColors.accent, onTap: widget.onProfile),
          _MenuRow(title: 'Change password', gridTitle: 'Password', icon: 'Change Password', fallback: Icons.lock_outline, color: AppColors.orange, onTap: () => ChangePasswordScreen.open(context, auth)),
          _MenuRow(title: 'Branches', icon: 'Branches', fallback: Icons.account_tree_outlined, color: AppColors.teal, onTap: () => ChangeBranchScreen.open(context, auth)),
        ],
      ),
      const SizedBox(height: 22),
      const _GroupTitle('App'),
      _MenuGroupCard(
        grid: _grid,
        rows: [
          _MenuRow(title: 'Setting', icon: 'Settings', fallback: Icons.settings_outlined, color: AppColors.accent, onTap: widget.onSettings),
          _MenuRow(title: 'Notifications', icon: 'Notifications', fallback: Icons.notifications_none_rounded, color: AppColors.warning, onTap: () => NotificationScreen.open(context, auth)),
        ],
      ),
      const SizedBox(height: 22),
      _SignOutButton(onTap: widget.onSignOut),
    ];
  }
}

/// List or grid, for Menu, Sales and HR alike; kept while the app runs.
bool get _menuGrid => menuGrid.value;
set _menuGrid(bool v) => menuGrid.value = v;

/// A bottom-bar tab of pages (Sales, HR): its name with the list/grid toggle, and one card.
class _PageListTab extends StatefulWidget {
  const _PageListTab({required this.title, required this.rows, required this.onRefresh});
  final String title;
  final List<_MenuRow> rows;
  final RefreshCallback onRefresh;

  @override
  State<_PageListTab> createState() => _PageListTabState();
}

class _PageListTabState extends State<_PageListTab> {
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xFFF2F5FA),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: Colors.white,
          padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(widget.title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.ink)),
              ),
              _ViewToggle(grid: _menuGrid, onChanged: (g) => setState(() => _menuGrid = g)),
            ],
          ),
        ),
        Expanded(
          child: LogoRefresh(
            onRefresh: widget.onRefresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16, 16, 16, _underBar(context)),
              children: [
                if (widget.rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Text('Nothing here for your login.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted)),
                  )
                else
                  _MenuGroupCard(grid: _menuGrid, rows: widget.rows),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// List or grid, as two buttons in a pill.
class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.grid, required this.onChanged});
  final bool grid;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget button(bool isGrid, IconData icon, String tip) {
      final on = grid == isGrid;
      return Tooltip(
        message: tip,
        child: Semantics(
          button: true,
          selected: on,
          label: tip,
          child: GestureDetector(
            onTap: () => onChanged(isGrid),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 44,
              height: 40,
              decoration: BoxDecoration(
                color: on ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                boxShadow: on ? const [BoxShadow(color: Color(0x1A0F172A), blurRadius: 8, offset: Offset(0, 2))] : null,
              ),
              child: Icon(icon, size: 24, color: on ? AppColors.accent : AppColors.inkSoft),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.control,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [button(true, Icons.grid_view_rounded, 'Grid'), button(false, Icons.view_list_rounded, 'List')]),
    );
  }
}

/// A group's title, with an optional blue link on the right.
class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text, {this.action, this.onAction});
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 0, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink),
          ),
        ),
        if (action != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 36),
              foregroundColor: AppColors.accent,
              textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            child: Text(action!),
          ),
      ],
    ),
  );
}

/// Edit's mark on a row: + to pin it, − to unpin it.
enum _Badge { add, remove }

/// A round blue + or red −.
class _BadgeDot extends StatelessWidget {
  const _BadgeDot(this.badge, {this.size = 28});
  final _Badge badge;
  final double size;

  @override
  Widget build(BuildContext context) {
    final add = badge == _Badge.add;
    return Semantics(
      label: add ? 'Pin' : 'Unpin',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: add ? const Color(0xFF1D6FE0) : const Color(0xFFC21D1D),
          border: Border.all(color: Colors.white, width: 1.5),
          boxShadow: [BoxShadow(color: (add ? const Color(0xFF1D6FE0) : const Color(0xFFC21D1D)).withValues(alpha: 0.3), blurRadius: 6, offset: const Offset(0, 2))],
        ),
        child: Icon(add ? Icons.add_rounded : Icons.remove_rounded, color: Colors.white, size: size * 0.7),
      ),
    );
  }
}

/// One entry of a group: its icon (looked up by [icon]) and name.
class _MenuRow {
  const _MenuRow({required this.title, required this.icon, required this.fallback, required this.color, required this.onTap, this.onLongPress, this.badge, this.gridTitle});

  /// The name in the grid, when shorter than [title].
  final String? gridTitle;
  final _Badge? badge;
  final String title;
  final String icon;
  final IconData fallback;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
}

/// A white rounded card holding a group: rows with a chevron, or four tiles a row.
class _MenuGroupCard extends StatelessWidget {
  const _MenuGroupCard({required this.grid, required this.rows});
  final bool grid;
  final List<_MenuRow> rows;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Color(0x0A0F172A), blurRadius: 14, offset: Offset(0, 4))],
      ),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFFEDF1F6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: grid
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
                child: GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  itemCount: rows.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 10, crossAxisSpacing: 4, mainAxisExtent: 74 + 34 * scale),
                  itemBuilder: (_, i) {
                    final r = rows[i];
                    return InkWell(
                      onTap: r.onTap,
                      onLongPress: r.onLongPress,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                        child: Column(
                          children: [
                            SizedBox(
                              width: 58,
                              height: 54,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: AppIcon(r.icon, fallback: r.fallback, color: r.color, size: 48),
                                  ),
                                  if (r.badge case final b?) Positioned(top: -4, right: -2, child: _BadgeDot(b, size: 22)),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              r.gridTitle ?? r.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.ink, height: 1.2),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              )
            : Column(
                children: [
                  for (final (i, r) in rows.indexed) ...[
                    if (i > 0) const Divider(height: 1, thickness: 1, color: Color(0xFFF0F3F7)),
                    InkWell(
                      onTap: r.onTap,
                      onLongPress: r.onLongPress,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 64),
                        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                        child: Row(
                          children: [
                            AppIcon(r.icon, fallback: r.fallback, color: r.color, size: 40),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Text(
                                r.title,
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: AppColors.ink),
                              ),
                            ),
                            if (r.badge case final b?) ...[_BadgeDot(b), const SizedBox(width: 14)],
                            const Icon(Icons.chevron_right_rounded, color: AppColors.inkMuted, size: 24),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

/// The search field: a rounded glass pill.
class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.controller, required this.hint, required this.onChanged});
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.85),
      borderRadius: BorderRadius.circular(32),
      border: Border.all(color: const Color(0xFFCBD5E1), width: 1.2),
      boxShadow: const [BoxShadow(color: Color(0x140F172A), blurRadius: 16, offset: Offset(0, 6))],
    ),
    child: ValueListenableBuilder(
      valueListenable: controller,
      builder: (_, value, _) => TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 17, color: AppColors.ink),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 17, color: AppColors.inkMuted),
          prefixIcon: const Padding(
            padding: EdgeInsets.only(left: 18, right: 8),
            child: Icon(Icons.search_rounded, color: AppColors.inkSoft, size: 26),
          ),
          suffixIcon: value.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                  icon: const Icon(Icons.close_rounded, color: AppColors.inkMuted),
                ),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 20),
        ),
      ),
    ),
  );
}

/// Log out: a soft red bar, as wide as the cards.
class _SignOutButton extends StatelessWidget {
  const _SignOutButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFFFEE2E2),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: InkWell(
      customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onTap: onTap,
      child: const SizedBox(
        height: 60,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.logout_rounded, color: Color(0xFFDC2626), size: 24),
            SizedBox(width: 12),
            Text(
              'Log out',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Color(0xFFDC2626)),
            ),
          ],
        ),
      ),
    ),
  );
}
