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
    final notice = _error ?? widget.auth.notice;
    return PopScope(
      // Back closes the secure keyboard first.
      canPop: !_keyboardOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeKeyboard();
      },
      child: Scaffold(
        backgroundColor: AppColors.surface,
        body: Column(
          children: [
            Expanded(
              child: SafeArea(
                // The keyboard pads for the system bar itself when it is up.
                bottom: !_keyboardOpen,
                child: LayoutBuilder(
                  builder: (context, box) => SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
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
                              // Compact: centred in the space above the keyboard, at least 8 from the top.
                              if (_keyboardOpen) ...const [SizedBox(height: 8), Spacer()] else const Spacer(flex: 2),
                              AnimatedSize(
                                duration: const Duration(milliseconds: 240),
                                curve: Curves.easeOutCubic,
                                alignment: Alignment.topLeft,
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 200),
                                  layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                                  child: _keyboardOpen ? const _CompactHeader(key: ValueKey('compact')) : const _FullHeader(key: ValueKey('full')),
                                ),
                              ),
                              SizedBox(height: _keyboardOpen ? 16 : 32),
                              FadeIn(delay: const Duration(milliseconds: 160), child: _fields()),
                              AnimatedSize(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                child: notice == null
                                    ? const SizedBox(width: double.infinity)
                                    : Padding(
                                        padding: const EdgeInsets.only(top: 16),
                                        child: _Banner(text: notice),
                                      ),
                              ),
                              SizedBox(height: _keyboardOpen ? 14 : 24),
                              FadeIn(
                                delay: const Duration(milliseconds: 220),
                                child: FilledButton(
                                  onPressed: _busy ? null : _submit,
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 180),
                                    child: _busy
                                        ? const SizedBox(
                                            key: ValueKey('busy'),
                                            width: 22,
                                            height: 22,
                                            child: LogoLoader(color: Colors.white),
                                          )
                                        : const Text('Sign in', key: ValueKey('idle')),
                                  ),
                                ),
                              ),
                              if (_keyboardOpen) ...const [Spacer(), SizedBox(height: 8)] else ...[
                                const SizedBox(height: 18),
                                const Text(
                                  'Forgot your password? Ask your administrator to reset it.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: AppColors.inkMuted, fontSize: 13.5),
                                ),
                                const Spacer(flex: 3),
                                _ServerStatus(online: _online, configured: widget.auth.db.configured, onTap: _check),
                                const SizedBox(height: 6),
                                const Text(
                                  'Bridge One Mobile ${AppConfig.version}',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: AppColors.inkMuted, fontSize: 12),
                                ),
                                const SizedBox(height: 16),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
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
    );
  }

  Widget _fields() {
    return Form(
      key: _form,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Label('Phone number'),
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
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500),
              decoration: const InputDecoration(
                hintText: '01XXXXXXXXX',
                prefixIcon: Icon(Icons.phone_outlined, color: AppColors.inkMuted),
              ),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your phone number.' : null,
            ),
            const SizedBox(height: 18),
            const _Label('Password'),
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
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: 'Your password',
                prefixIcon: const Icon(Icons.lock_outline, color: AppColors.inkMuted),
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
}

/// The roomy header shown while no keyboard is up.
class _FullHeader extends StatelessWidget {
  const _FullHeader({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FadeIn(
        child: Align(alignment: Alignment.centerLeft, child: BrandMark(size: 56)),
      ),
      SizedBox(height: 28),
      FadeIn(
        delay: Duration(milliseconds: 60),
        child: Text(
          'Bridge One',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -0.6, color: AppColors.ink),
        ),
      ),
      SizedBox(height: 6),
      FadeIn(
        delay: Duration(milliseconds: 100),
        child: Text('Sign in to Bridge One with your ERP account.', style: TextStyle(fontSize: 16, color: AppColors.inkMuted, height: 1.4)),
      ),
    ],
  );
}

/// The one-line header shown while a secure keyboard is up.
class _CompactHeader extends StatelessWidget {
  const _CompactHeader({super.key});

  @override
  Widget build(BuildContext context) => const Row(
    children: [
      BrandMark(size: 36),
      SizedBox(width: 12),
      Expanded(
        child: Text(
          'Bridge One',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink),
        ),
      ),
    ],
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.inkSoft),
    ),
  );
}

/// The ERP's refusal, or a "login ended" notice.
class _Banner extends StatelessWidget {
  const _Banner({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.danger.withValues(alpha: 0.18)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.error_outline, color: AppColors.danger, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(color: AppColors.danger, height: 1.35)),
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
      _ when !configured => ('No database link in this build (env/db.env.json)', AppColors.danger),
      null => ('Checking the database…', AppColors.inkMuted),
      true => ('Database connected', AppColors.success),
      false => ('Database not reachable · tap to retry', AppColors.danger),
    };
    return Center(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.inkMuted, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
