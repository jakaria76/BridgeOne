import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/config.dart';
import '../core/secure_screen.dart';
import '../core/theme.dart';
import '../widgets/secure_keyboard.dart';
import '../widgets/animated_logo.dart';

/// Sign in with the same phone number and password as the Bridge One ERP. Once signed in,
/// the app stays signed in for 12 hours (see AuthService).
///
/// Nothing here is typed on the phone's own keyboard: the phone number uses the in-app
/// [SecureNumberPad] and the password the in-app [SecureKeyboard]. The screen is in secure
/// mode (no screenshots or screen recording) while it is shown.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.auth});
  final AuthService auth;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _phoneFocus = FocusNode();
  final _phoneKey = GlobalKey();
  final _passwordFocus = FocusNode();
  final _passwordKey = GlobalKey();

  /// A Bangladeshi mobile number: 01XXXXXXXXX, or 8801XXXXXXXXX.
  static const _phoneMaxLength = 13;
  bool _busy = false;
  bool _hidden = true;
  String? _error;

  /// null: checking; then whether the ERP answers.
  bool? _online;

  @override
  void initState() {
    super.initState();
    SecureScreen.set(true);
    _phoneFocus.addListener(() => _onFocus(_phoneFocus));
    _passwordFocus.addListener(() => _onFocus(_passwordFocus));
    _check();
  }

  /// A secure keyboard is up exactly while one of the two fields has focus.
  bool get _keyboardOpen => _phoneFocus.hasFocus || _passwordFocus.hasFocus;

  void _onFocus(FocusNode node) {
    setState(() {});
    // _revealFocused mainly runs when the keyboard's slide ends (AnimatedSize.onEnd). This
    // timer covers moving between fields with no slide (both keyboards the same height).
    if (node.hasFocus) Future.delayed(const Duration(milliseconds: 300), _revealFocused);
  }

  /// On a phone too short for the compact page, scroll just enough to bring the focused
  /// field into sight above the keyboard (and no further, so the header stays in view).
  void _revealFocused() {
    final field = _phoneFocus.hasFocus ? _phoneKey : (_passwordFocus.hasFocus ? _passwordKey : null);
    final ctx = field?.currentContext;
    if (mounted && ctx != null && ctx.mounted) {
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd, duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic);
    }
  }

  void _closeKeyboard() {
    _phoneFocus.unfocus();
    _passwordFocus.unfocus();
  }

  static void _set(TextEditingController c, String text) => c.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  static void _backspace(TextEditingController c) {
    final t = c.text;
    if (t.isNotEmpty) _set(c, t.substring(0, t.length - 1));
  }

  @override
  void dispose() {
    SecureScreen.set(false);
    _password.clear();
    _phone.dispose();
    _password.dispose();
    _phoneFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() => _online = null);
    final ok = await widget.auth.db.reachable();
    if (mounted) setState(() => _online = ok);
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.auth.signIn(_phone.text, _password.text);
      HapticFeedback.lightImpact();
    } on AuthException catch (e) {
      HapticFeedback.mediumImpact();
      _password.clear(); // as banking apps do: a refused password is typed again
      setState(() => _error = e.message);
      _check();
    } catch (e) {
      setState(() => _error = 'Sign-in failed on this phone: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final notice = error ?? widget.auth.notice;
    final sessionEnded = error == null && notice == AuthService.sessionEndedNotice;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // White status bar icons on the blue page.
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: PopScope(
        // Back closes the secure keyboard first.
        canPop: !_keyboardOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _closeKeyboard();
        },
        child: Scaffold(
          backgroundColor: _LoginColors.deep,
          body: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    const Positioned.fill(child: _Backdrop()),
                    SafeArea(
                      // The keyboard pads for the system bar itself when it is up.
                      bottom: !_keyboardOpen,
                      child: LayoutBuilder(
                        builder: (context, box) {
                          // A short phone (or a 3-button bar) leaves out the card title and the header's line.
                          final short = box.maxHeight < 680;
                          return SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: 420, minHeight: box.maxHeight),
                                child: IntrinsicHeight(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      // While a keyboard is up the page goes compact (small header, no
                                      // footer), so the fields and Sign in fit above it on any phone and
                                      // nothing slides off the top.
                                      if (_keyboardOpen) ...const [SizedBox(height: 8), Spacer()] else const Spacer(flex: 2),
                                      AnimatedSize(
                                        duration: const Duration(milliseconds: 240),
                                        curve: Curves.easeOutCubic,
                                        alignment: Alignment.topLeft,
                                        child: AnimatedSwitcher(
                                          duration: const Duration(milliseconds: 200),
                                          layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                                          child: _keyboardOpen ? const _CompactHeader(key: ValueKey('compact')) : _FullHeader(key: ValueKey(short ? 'short' : 'full'), short: short),
                                        ),
                                      ),
                                      SizedBox(height: _keyboardOpen ? 10 : 26),
                                      FadeIn(
                                        delay: const Duration(milliseconds: 160),
                                        child: _Card(
                                          key: const Key('login-card'),
                                          compact: _keyboardOpen,
                                          children: [
                                            if (!_keyboardOpen && !short) ...const [
                                              Text(
                                                'Sign in',
                                                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.3),
                                              ),
                                              SizedBox(height: 4),
                                              Text('Use your ERP phone number or employee ID, and your password.', style: TextStyle(fontSize: 14, color: AppColors.inkMuted, height: 1.35)),
                                              SizedBox(height: 20),
                                            ],
                                            _fields(),
                                            AnimatedSize(
                                              duration: const Duration(milliseconds: 220),
                                              curve: Curves.easeOutCubic,
                                              child: notice == null
                                                  ? const SizedBox(width: double.infinity)
                                                  : Padding(
                                                      padding: const EdgeInsets.only(top: 16),
                                                      child: sessionEnded ? _SessionEnded(onClose: () => setState(() => widget.auth.notice = null)) : _Banner(text: notice),
                                                    ),
                                            ),
                                            SizedBox(height: _keyboardOpen ? 12 : 22),
                                            _SignInButton(busy: _busy, onPressed: _submit),
                                          ],
                                        ),
                                      ),
                                      if (_keyboardOpen) ...const [Spacer(), SizedBox(height: 8)] else ...[
                                        const SizedBox(height: 18),
                                        const Text(
                                          'Forgot your password? Ask your administrator to reset it.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(color: Color(0xD9FFFFFF), fontSize: 13.5, height: 1.4),
                                        ),
                                        const Spacer(flex: 3),
                                        _ServerStatus(online: _online, configured: widget.auth.db.configured, onTap: _check),
                                        const SizedBox(height: 8),
                                        const Text(
                                          'Bridge One Mobile ${AppConfig.version}',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(color: Color(0xA6FFFFFF), fontSize: 12),
                                        ),
                                        const SizedBox(height: 16),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 240),
                onEnd: _revealFocused,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _phoneFocus.hasFocus
                    ? SecureNumberPad(
                        onKey: (d) {
                          if (_phone.text.length < _phoneMaxLength) _set(_phone, _phone.text + d);
                        },
                        onBackspace: () => _backspace(_phone),
                        onDone: _passwordFocus.requestFocus,
                        onHide: _closeKeyboard,
                      )
                    : _passwordFocus.hasFocus
                    ? SecureKeyboard(
                        doneLabel: 'Sign in',
                        onKey: (ch) => _set(_password, _password.text + ch),
                        onBackspace: () => _backspace(_password),
                        onDone: () => _busy ? null : _submit(),
                        onHide: _closeKeyboard,
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fields() {
    return Form(
      key: _form,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Labels go while a keyboard is up: the icons and hints say what each field is.
            if (!_keyboardOpen) const _Label('Phone number or ID'),
            // Read-only to the phone, like the password: typing comes from SecureNumberPad.
            TextFormField(
              key: _phoneKey,
              controller: _phone,
              focusNode: _phoneFocus,
              readOnly: true,
              showCursor: true,
              keyboardType: TextInputType.none,
              enableSuggestions: false,
              autocorrect: false,
              enableInteractiveSelection: false,
              onTap: () {
                if (!_phoneFocus.hasFocus) _phoneFocus.requestFocus();
              },
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink, letterSpacing: 0.3),
              decoration: _input(hint: '01XXXXXXXXX or employee ID', icon: Icons.phone_rounded, color: _LoginColors.sky, focused: _phoneFocus.hasFocus),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your phone number or ID.' : null,
            ),
            SizedBox(height: _keyboardOpen ? 10 : 16),
            if (!_keyboardOpen) const _Label('Password'),
            // Read-only to the phone: it never opens the system keyboard and offers no
            // autofill, suggestions, copy or paste. Typing comes from SecureKeyboard.
            TextFormField(
              key: _passwordKey,
              controller: _password,
              focusNode: _passwordFocus,
              obscureText: _hidden,
              readOnly: true,
              showCursor: true,
              keyboardType: TextInputType.none,
              enableSuggestions: false,
              autocorrect: false,
              enableInteractiveSelection: false,
              onTap: () {
                if (!_passwordFocus.hasFocus) _passwordFocus.requestFocus();
              },
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: AppColors.ink),
              decoration: _input(hint: 'Your password', icon: Icons.lock_rounded, color: _LoginColors.violet, focused: _passwordFocus.hasFocus).copyWith(
                suffixIcon: IconButton(
                  tooltip: _hidden ? 'Show password' : 'Hide password',
                  icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: AppColors.inkMuted),
                  onPressed: () => setState(() => _hidden = !_hidden),
                ),
              ),
              validator: (v) => (v ?? '').isEmpty ? 'Enter your password.' : null,
            ),
          ],
        ),
      ),
    );
  }

  /// A soft grey field with a coloured icon tile; white with a blue edge while typing.
  static InputDecoration _input({required String hint, required IconData icon, required Color color, required bool focused}) {
    const radius = BorderRadius.all(Radius.circular(16));
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: focused ? Colors.white : _LoginColors.field,
      prefixIcon: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
          child: Icon(icon, color: color, size: 20),
        ),
      ),
      prefixIconConstraints: const BoxConstraints(minWidth: 56, minHeight: 52),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
      border: const OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: _LoginColors.fieldLine),
      ),
      enabledBorder: const OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: _LoginColors.fieldLine),
      ),
      focusedBorder: const OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: AppColors.accent, width: 1.6),
      ),
      errorBorder: const OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: AppColors.danger),
      ),
      focusedErrorBorder: const OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: AppColors.danger, width: 1.6),
      ),
    );
  }
}

/// The page's colours: the brand's sky blue to violet, as on the logo card.
abstract final class _LoginColors {
  static const sky = Color(0xFF1E9BF0);
  static const blue = Color(0xFF2B5FE6);
  static const violet = Color(0xFF3A20C8);
  static const deep = Color(0xFF2A3FD8);
  static const field = Color(0xFFF4F7FC);
  static const fieldLine = Color(0xFFE6ECF5);
  static const gradient = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [sky, blue, violet]);
}

/// The blue page behind everything, with soft light circles.
class _Backdrop extends StatelessWidget {
  const _Backdrop();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(gradient: _LoginColors.gradient),
    child: Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        Positioned(top: -90, right: -70, child: _Glow(size: 260, alpha: 0.14)),
        Positioned(top: 140, left: -110, child: _Glow(size: 220, alpha: 0.08)),
        Positioned(bottom: -120, right: -60, child: _Glow(size: 300, alpha: 0.10)),
        Positioned(bottom: 120, left: 40, child: _Glow(size: 70, alpha: 0.10)),
      ],
    ),
  );
}

class _Glow extends StatelessWidget {
  const _Glow({required this.size, required this.alpha});
  final double size, alpha;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Colors.white.withValues(alpha: alpha),
    ),
  );
}

/// The company logo on a white tile.
class _Logo extends StatelessWidget {
  const _Logo({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('login-mark'),
    width: size,
    height: size,
    padding: EdgeInsets.all(size * 0.14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(size * 0.3),
      boxShadow: const [BoxShadow(color: Color(0x33101A5C), blurRadius: 22, offset: Offset(0, 8))],
    ),
    child: Image.asset(
      'assets/brand/logo.png',
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => Icon(Icons.apartment_rounded, color: AppColors.accentStrong, size: size * 0.5),
    ),
  );
}

/// The roomy header shown while no keyboard is up.
class _FullHeader extends StatelessWidget {
  const _FullHeader({super.key, this.short = false});
  final bool short;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FadeIn(
        child: Align(
          alignment: Alignment.centerLeft,
          child: _Logo(size: short ? 52 : 64),
        ),
      ),
      SizedBox(height: short ? 16 : 24),
      const FadeIn(
        delay: Duration(milliseconds: 60),
        child: Text(
          'Welcome back',
          style: TextStyle(fontSize: 31, fontWeight: FontWeight.w800, letterSpacing: -0.7, color: Colors.white, height: 1.15),
        ),
      ),
      if (!short) ...const [
        SizedBox(height: 6),
        FadeIn(
          delay: Duration(milliseconds: 100),
          child: Text('Sign in to Bridge One with your ERP account.', style: TextStyle(fontSize: 15.5, color: Color(0xDBFFFFFF), height: 1.4)),
        ),
      ],
    ],
  );
}

/// The one-line header shown while a secure keyboard is up.
class _CompactHeader extends StatelessWidget {
  const _CompactHeader({super.key});

  @override
  Widget build(BuildContext context) => const Row(
    children: [
      _Logo(size: 36),
      SizedBox(width: 12),
      Expanded(
        child: Text(
          'Bridge One',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: Colors.white),
        ),
      ),
    ],
  );
}

/// The white card that holds the form.
class _Card extends StatelessWidget {
  const _Card({super.key, required this.compact, required this.children});
  final bool compact;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.fromLTRB(18, compact ? 12 : 22, 18, compact ? 12 : 20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(28),
      boxShadow: const [BoxShadow(color: Color(0x26101A5C), blurRadius: 32, offset: Offset(0, 12))],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );
}

/// Sign in, on the brand gradient; the logo loader while the ERP answers.
class _SignInButton extends StatelessWidget {
  const _SignInButton({required this.busy, required this.onPressed});
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: _LoginColors.gradient,
      borderRadius: BorderRadius.circular(16),
      boxShadow: const [BoxShadow(color: Color(0x332B5FE6), blurRadius: 14, offset: Offset(0, 5))],
    ),
    child: FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        shadowColor: Colors.transparent,
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white,
        textStyle: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, letterSpacing: 0.2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: busy
            ? const SizedBox(
                key: ValueKey('busy'),
                width: 24,
                height: 24,
                child: LogoLoader(color: Colors.white),
              )
            : const Row(key: ValueKey('idle'), mainAxisSize: MainAxisSize.min, children: [Text('Sign in'), SizedBox(width: 8), Icon(Icons.arrow_forward_rounded, size: 20)]),
      ),
    ),
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 8),
    child: Text(
      text,
      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.inkSoft, letterSpacing: 0.1),
    ),
  );
}

/// The 12 hours are over: a calm note, not an error.
class _SessionEnded extends StatelessWidget {
  const _SessionEnded({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('session-ended'),
    padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
    decoration: BoxDecoration(
      color: const Color(0xFFF0F5FF),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFDCE6FD)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(gradient: _LoginColors.gradient, borderRadius: BorderRadius.circular(12)),
          child: const Icon(Icons.schedule_rounded, color: Colors.white, size: 21),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: 1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Signed out after 12 hours',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.ink),
                ),
                SizedBox(height: 3),
                Text('For your safety. Sign in again to carry on.', style: TextStyle(fontSize: 13.5, color: AppColors.inkMuted, height: 1.35)),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: 'Close',
          visualDensity: VisualDensity.compact,
          onPressed: onClose,
          icon: const Icon(Icons.close_rounded, size: 19, color: AppColors.inkMuted),
        ),
      ],
    ),
  );
}

/// The ERP's refusal, or why the login ended.
class _Banner extends StatelessWidget {
  const _Banner({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF1F3),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFFBD5DC)),
    ),
    child: Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
          child: const Icon(Icons.error_outline_rounded, color: AppColors.danger, size: 19),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: Color(0xFFBE123C), fontSize: 14, fontWeight: FontWeight.w500, height: 1.35),
          ),
        ),
      ],
    ),
  );
}

/// Whether the database can be reached right now; tap to check again.
class _ServerStatus extends StatelessWidget {
  const _ServerStatus({required this.online, required this.configured, required this.onTap});
  final bool? online;
  final bool configured;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (online) {
      _ when !configured => ('No database link in this build (.env)', const Color(0xFFFF8FA3)),
      null => ('Checking the database…', Colors.white70),
      true => ('Database connected', const Color(0xFF5EEAB4)),
      false => ('Database not reachable · tap to retry', const Color(0xFFFF8FA3)),
    };
    return Center(
      child: Material(
        color: Colors.white.withValues(alpha: 0.14),
        shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 6)],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
