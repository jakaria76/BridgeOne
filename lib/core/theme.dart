import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Bridge One colours: the ERP's blue (DESIGN.md) on calm slate neutrals.
class AppColors {
  static const accent = Color(0xFF2563EB); // blue-600
  static const accentStrong = Color(0xFF1D4ED8); // blue-700
  static const accentSoft = Color(0xFFEFF4FF);
  static const canvas = Color(0xFFF6F8FB);
  static const surface = Color(0xFFFFFFFF);
  static const control = Color(0xFFF1F5F9);
  static const line = Color(0xFFE5EAF1);
  static const ink = Color(0xFF0F172A);
  static const inkSoft = Color(0xFF334155);
  static const inkMuted = Color(0xFF64748B);
  static const danger = Color(0xFFE11D48);
  static const success = Color(0xFF059669);
  static const warning = Color(0xFFD97706);
  static const teal = Color(0xFF0D9488);
  static const violet = Color(0xFF7C3AED);
  static const orange = Color(0xFFEA580C);
}

/// Transparent status and navigation bars with dark icons. Content draws behind them and
/// SafeArea / BottomAppBar add each phone's own inset, so gesture bars and 3-button bars both fit.
const appOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarContrastEnforced: false,
);

/// A soft, wide shadow for raised cards.
const softShadow = [BoxShadow(color: Color(0x0F0F172A), blurRadius: 24, offset: Offset(0, 8)), BoxShadow(color: Color(0x080F172A), blurRadius: 4, offset: Offset(0, 1))];

/// A page change that only fades, for Reduce motion.
class _FadeTransitions extends PageTransitionsBuilder {
  const _FadeTransitions();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) => FadeTransition(opacity: animation, child: child);
}

ThemeData buildTheme({bool reduceMotion = false}) {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.accent, primary: AppColors.accent, surface: AppColors.surface, error: AppColors.danger);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final text = base.textTheme.apply(bodyColor: AppColors.ink, displayColor: AppColors.ink);
  final border = OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.line));
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.canvas,
    textTheme: text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.5),
      titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
    // Smooth page changes on both platforms.
    pageTransitionsTheme: reduceMotion
        ? const PageTransitionsTheme(builders: {TargetPlatform.android: _FadeTransitions(), TargetPlatform.iOS: _FadeTransitions()})
        : const PageTransitionsTheme(builders: {
            TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          }),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.canvas,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: appOverlayStyle,
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      hintStyle: const TextStyle(color: AppColors.inkMuted, fontWeight: FontWeight.w400),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(borderSide: const BorderSide(color: AppColors.accent, width: 1.6)),
      errorBorder: border.copyWith(borderSide: const BorderSide(color: AppColors.danger)),
      focusedErrorBorder: border.copyWith(borderSide: const BorderSide(color: AppColors.danger, width: 1.6)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        backgroundColor: AppColors.accent,
        disabledBackgroundColor: AppColors.accent.withValues(alpha: 0.6),
        foregroundColor: Colors.white,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surface,
      indicatorColor: AppColors.accentSoft,
      surfaceTintColor: Colors.transparent,
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(fontSize: 12.5, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500, color: s.contains(WidgetState.selected) ? AppColors.accentStrong : AppColors.inkMuted)),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? AppColors.accentStrong : AppColors.inkMuted)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: AppColors.surface, surfaceTintColor: Colors.transparent, showDragHandle: true),
    dialogTheme: const DialogThemeData(backgroundColor: AppColors.surface, surfaceTintColor: Colors.transparent),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
    dividerTheme: const DividerThemeData(color: AppColors.line, space: 1),
  );
}

/// Fades and lifts its child in once, `delay` after it appears (for a calm, staggered entrance).
class FadeIn extends StatefulWidget {
  const FadeIn({super.key, required this.child, this.delay = Duration.zero});
  final Widget child;
  final Duration delay;

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> with SingleTickerProviderStateMixin {
  static const _run = Duration(milliseconds: 420);
  late final _total = widget.delay + _run;
  late final _c = AnimationController(vsync: this, duration: _total)..forward();
  // The delay is the start of an interval, so no timer is involved.
  late final _curve = CurvedAnimation(parent: _c, curve: Interval(widget.delay.inMilliseconds / _total.inMilliseconds, 1, curve: Curves.easeOutCubic));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _curve,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(_curve), child: widget.child),
      );
}

/// The Bridge One mark: a rounded blue square with "B1".
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 48});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(size * 0.28), boxShadow: [BoxShadow(color: AppColors.accent.withValues(alpha: 0.28), blurRadius: 16, offset: const Offset(0, 6))]),
        child: Text('B1', style: TextStyle(color: Colors.white, fontSize: size * 0.4, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
      );
}
