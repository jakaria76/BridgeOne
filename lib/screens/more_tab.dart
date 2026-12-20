part of 'home_screen.dart';

/// More in the bottom bar: search every page, the pinned pages, and every module.
class _MoreTab extends StatefulWidget {
  const _MoreTab({required this.opens, required this.pins, required this.onPage, required this.onModule, required this.onTogglePin, required this.onEditPins, required this.onSettings, required this.onSignOut, required this.onRefresh});
  final Set<String>? opens;
  final List<String> pins;
  final void Function(ErpModule module, ErpPage page) onPage;
  final ValueChanged<ErpModule> onModule;
  final void Function(ErpModule module, ErpPage page) onTogglePin;
  final VoidCallback onEditPins;
  final VoidCallback onSettings;
  final VoidCallback onSignOut;
  final RefreshCallback onRefresh;

  @override
  State<_MoreTab> createState() => _MoreTabState();
}

class _MoreTabState extends State<_MoreTab> {
  final _search = TextEditingController();
  String _query = '';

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

  @override
  Widget build(BuildContext context) {
    final searching = _query.trim().isNotEmpty;
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: _pageGradient),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Title band.
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: [Color(0xFFF7F5FD), Color(0xFFE3EEFC)]),
            ),
            padding: EdgeInsets.fromLTRB(18, MediaQuery.paddingOf(context).top + 14, 8, 14),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'More',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.ink),
                  ),
                ),
                TextButton(
                  onPressed: widget.onEditPins,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    foregroundColor: AppColors.accent,
                    textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                  child: const Text('Edit pins'),
                ),
                IconButton(
                  tooltip: 'Settings',
                  onPressed: widget.onSettings,
                  style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                  icon: const Icon(Icons.settings_rounded, color: AppColors.ink, size: 28),
                ),
              ],
            ),
          ),
          Expanded(
            child: LogoRefresh(
              onRefresh: widget.onRefresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                children: [
                  _SearchBox(controller: _search, hint: 'Search ${_menu.fold(0, (sum, m) => sum + m.$2.length)} functions across ${_menu.length} modules', onChanged: (q) => setState(() => _query = q)),
                  const SizedBox(height: 18),
                  if (searching) ..._searchResults() else ..._overview(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _searchResults() {
    final results = _results;
    return [
      _Label('${results.length} found'),
      if (results.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Text(
            'Nothing matches. Try another word.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.inkMuted),
          ),
        ),
      for (final (m, p) in results) ...[_ListCard(title: p.title, icon: p.icon, color: m.color, onTap: () => widget.onPage(m, p), onLongPress: () => widget.onTogglePin(m, p)), const SizedBox(height: 10)],
    ];
  }

  List<Widget> _overview() => [
    const _Label('Pinned'),
    GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      // Tall enough for the icon and one line of the name, whatever the width or text size.
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 10, crossAxisSpacing: 10, mainAxisExtent: 62 + 22 * MediaQuery.textScalerOf(context).scale(1)),
      children: [
        for (final key in widget.pins)
          if (findPin(key) case (final m, final p)) _PinTile(title: p.title, icon: m.icon, color: m.color, onTap: () => widget.onPage(m, p), onLongPress: () => widget.onTogglePin(m, p)),
        _AddPinTile(onTap: widget.onEditPins),
      ],
    ),
    const SizedBox(height: 8),
    const Text('These open from the Home screen. Long-press any function to pin it.', style: TextStyle(fontSize: 13.5, color: AppColors.inkMuted)),
    const SizedBox(height: 20),
    _Label('All modules  ·  ${_menu.length}'),
    for (final (m, _) in _menu) ...[_ListCard(title: m.title, icon: m.icon, color: m.color, onTap: () => widget.onModule(m)), const SizedBox(height: 10)],
    const SizedBox(height: 14),
    _SignOutButton(onTap: widget.onSignOut),
  ];
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 0.8, color: AppColors.inkSoft),
    ),
  );
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.controller, required this.hint, required this.onChanged});
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.75),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Colors.white),
      boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 3))],
    ),
    child: ValueListenableBuilder(
      valueListenable: controller,
      builder: (_, value, _) => TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 16, color: AppColors.ink),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 15.5, color: AppColors.inkMuted),
          prefixIcon: const Padding(
            padding: EdgeInsets.only(left: 12, right: 6),
            child: Icon(Icons.search_rounded, color: AppColors.inkSoft),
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
          contentPadding: const EdgeInsets.symmetric(vertical: 18),
        ),
      ),
    ),
  );
}

/// A pinned page: its module's icon over its name.
class _PinTile extends StatelessWidget {
  const _PinTile({required this.title, required this.icon, required this.color, required this.onTap, required this.onLongPress});
  final String title;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final light = Color.lerp(color, Colors.white, 0.3)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white, width: 1.2),
        boxShadow: const [BoxShadow(color: Color(0x140F172A), blurRadius: 10, offset: Offset(0, 4))],
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomCenter, colors: [Color.lerp(color, Colors.white, 0.84)!, Colors.white]),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [light, color]),
                  ),
                  child: Icon(icon, color: Colors.white, size: 19),
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The last pin slot: opens Edit pins.
class _AddPinTile extends StatelessWidget {
  const _AddPinTile({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DashedBorder(color: AppColors.inkMuted.withValues(alpha: 0.35), radius: 16),
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, color: AppColors.inkSoft, size: 24),
            SizedBox(height: 4),
            Text('Add pin', style: TextStyle(fontSize: 14, color: AppColors.inkSoft)),
          ],
        ),
      ),
    ),
  );
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder({required this.color, required this.radius});
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    for (final metric in path.computeMetrics()) {
      for (double d = 0; d < metric.length; d += 9) {
        canvas.drawPath(metric.extractPath(d, math.min(d + 5, metric.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.color != color || old.radius != radius;
}

class _SignOutButton extends StatelessWidget {
  const _SignOutButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.danger.withValues(alpha: 0.14),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: AppColors.danger.withValues(alpha: 0.4)),
    ),
    child: InkWell(
      customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onTap: onTap,
      child: const SizedBox(
        height: 56,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.logout_rounded, color: Color(0xFFB4233C), size: 22),
            SizedBox(width: 10),
            Text(
              'Sign out',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500, color: Color(0xFFB4233C)),
            ),
          ],
        ),
      ),
    ),
  );
}
