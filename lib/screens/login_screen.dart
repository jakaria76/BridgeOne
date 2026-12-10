import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/api_client.dart';
import '../core/config.dart';
import '../core/theme.dart';

/// Sign in with the same phone number and password as the Bridge One ERP. Once signed in,
/// the app stays signed in for 12 hours (see AuthService).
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
  final _passwordFocus = FocusNode();
  bool _busy = false;
  bool _hidden = true;
  String? _error;
  /// null: checking; then whether the ERP answers.
  bool? _online;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() => _online = null);
    final ok = await widget.auth.api.reachable();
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
    } on ApiException catch (e) {
      HapticFeedback.mediumImpact();
      setState(() => _error = e.message);
      if (e.status == null) _check();
    } catch (e) {
      setState(() => _error = 'Sign-in failed on this phone: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notice = _error ?? widget.auth.notice;
    return Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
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
                        const Spacer(flex: 2),
                        const FadeIn(child: Align(alignment: Alignment.centerLeft, child: BrandMark(size: 56))),
                        const SizedBox(height: 28),
                        const FadeIn(
                          delay: Duration(milliseconds: 60),
                          child: Text('Welcome back', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -0.6, color: AppColors.ink)),
                        ),
                        const SizedBox(height: 6),
                        const FadeIn(
                          delay: Duration(milliseconds: 100),
                          child: Text('Sign in to Bridge One with your ERP account.', style: TextStyle(fontSize: 16, color: AppColors.inkMuted, height: 1.4)),
                        ),
                        const SizedBox(height: 32),
                        FadeIn(delay: const Duration(milliseconds: 160), child: _fields()),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          child: notice == null ? const SizedBox(width: double.infinity) : Padding(padding: const EdgeInsets.only(top: 16), child: _Banner(text: notice)),
                        ),
                        const SizedBox(height: 24),
                        FadeIn(
                          delay: const Duration(milliseconds: 220),
                          child: FilledButton(
                            onPressed: _busy ? null : _submit,
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 180),
                              child: _busy
                                  ? const SizedBox(key: ValueKey('busy'), width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                                  : const Text('Sign in', key: ValueKey('idle')),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Text('Forgot your password? Ask your administrator to reset it.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted, fontSize: 13.5)),
                        const Spacer(flex: 3),
                        _ServerStatus(online: _online, host: widget.auth.api.host, onTap: _check),
                        const SizedBox(height: 6),
                        const Text('Bridge One Mobile ${AppConfig.version}', textAlign: TextAlign.center, style: TextStyle(color: AppColors.inkMuted, fontSize: 12)),
                        const SizedBox(height: 16),
                      ],
                    ),
                ),
              ),
            ),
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
            const _Label('Phone number'),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.telephoneNumber, AutofillHints.username],
              onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500),
              decoration: const InputDecoration(hintText: '01XXXXXXXXX', prefixIcon: Icon(Icons.phone_outlined, color: AppColors.inkMuted)),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your phone number.' : null,
            ),
            const SizedBox(height: 18),
            const _Label('Password'),
            TextFormField(
              controller: _password,
              focusNode: _passwordFocus,
              obscureText: _hidden,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              onFieldSubmitted: (_) => _busy ? null : _submit(),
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

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.inkSoft)),
      );
}

/// The ERP's refusal, or a "login ended" notice.
class _Banner extends StatelessWidget {
  const _Banner({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.danger.withValues(alpha: 0.18))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline, color: AppColors.danger, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(color: AppColors.danger, height: 1.35))),
          ],
        ),
      );
}

/// Whether the ERP can be reached right now; tap to check again.
class _ServerStatus extends StatelessWidget {
  const _ServerStatus({required this.online, required this.host, required this.onTap});
  final bool? online;
  final String host;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (online) {
      null => ('Checking the ERP…', AppColors.inkMuted),
      true => ('ERP connected', AppColors.success),
      false => ('ERP not reachable · tap to retry', AppColors.danger),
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
                AnimatedContainer(duration: const Duration(milliseconds: 250), width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Flexible(child: Text('$label  ·  $host', maxLines: 2, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.inkMuted, fontSize: 12.5))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
