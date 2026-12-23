import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_service.dart';
import '../core/soft_background.dart';
import '../core/theme.dart';
import '../profile/profile_photo.dart';
import '../settings/settings_widgets.dart';
import 'app_lock.dart';

/// Puts the lock over the whole app, dialogs and open pages included. They stay as they were
/// behind it. Goes in MaterialApp.builder; [ready] is false while the splash shows.
class LockGate extends StatelessWidget {
  const LockGate({super.key, required this.lock, required this.auth, required this.ready, required this.child});
  final AppLock lock;
  final AuthService auth;
  final bool ready;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: lock,
        builder: (context, _) {
          final covered = ready && lock.covered;
          return Stack(fit: StackFit.expand, children: [
            ExcludeFocus(excluding: covered, child: ExcludeSemantics(excluding: covered, child: child)),
            if (covered) lock.locked ? LockScreen(lock: lock, auth: auth) : const ColoredBox(color: Colors.white),
          ]);
        },
      );
}

/// Dots for the typed digits over a number pad. Calls [onPin] when all are typed; while it works
/// the pad waits, and it starts empty again after.
class PinPad extends StatefulWidget {
  const PinPad({super.key, required this.onPin, this.enabled = true, this.corner});
  final Future<void> Function(String pin) onPin;
  final bool enabled;

  /// The key at the bottom left (fingerprint), if any.
  final Widget? corner;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  var _pin = '';
  bool _busy = false;

  Future<void> _type(String d) async {
    if (_busy || !widget.enabled) return;
    HapticFeedback.selectionClick();
    setState(() => _pin += d);
    if (_pin.length < AppLock.pinLength) return;
    _busy = true;
    // Let the last dot show before the check.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await widget.onPin(_pin);
    if (mounted) {
      setState(() {
        _pin = '';
        _busy = false;
      });
    }
  }

  Widget _key({required Widget child, required String label, VoidCallback? onTap}) => Expanded(
        child: Center(
          child: Semantics(
            button: true,
            label: label,
            excludeSemantics: true,
            child: Material(
              color: Colors.white.withValues(alpha: widget.enabled ? 0.85 : 0.4),
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(onTap: onTap, child: SizedBox.square(dimension: 72, child: Center(child: child))),
            ),
          ),
        ),
      );

  Widget _digit(int d) => _key(
        label: '$d',
        onTap: () => _type('$d'),
        child: Text('$d', textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w500, color: AppColors.ink)),
      );

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Semantics(
            label: '${_pin.length} of ${AppLock.pinLength} digits typed',
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < AppLock.pinLength; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: i < _pin.length ? AppColors.accent : Colors.transparent, border: Border.all(color: i < _pin.length ? AppColors.accent : AppColors.inkMuted, width: 1.6)),
                ),
            ]),
          ),
          const SizedBox(height: 28),
          for (final row in const [[1, 2, 3], [4, 5, 6], [7, 8, 9]]) Padding(padding: const EdgeInsets.only(bottom: 14), child: Row(children: [for (final d in row) _digit(d)])),
          Row(children: [
            Expanded(child: Center(child: widget.corner ?? const SizedBox.square(dimension: 72))),
            _digit(0),
            _key(
              label: 'Delete',
              onTap: () {
                if (!_busy && _pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
              },
              child: const Icon(Icons.backspace_outlined, color: AppColors.inkSoft),
            ),
          ]),
        ]),
      );
}

class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.lock, required this.auth});
  final AppLock lock;
  final AuthService auth;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> with WidgetsBindingObserver {
  String? _message;
  bool _forgot = false, _biometric = false, _asked = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tickWhileWaiting();
    unawaited(_offerBiometric());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    super.dispose();
  }

  /// Locked on the way out: the fingerprint is asked when the app is back in front.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_asked) unawaited(_offerBiometric());
  }

  Future<void> _offerBiometric() async {
    if (widget.lock.config?.biometric != true) return;
    final ready = await widget.lock.biometricReady();
    if (!mounted) return;
    setState(() => _biometric = ready);
    final state = WidgetsBinding.instance.lifecycleState;
    if (ready && !_asked && (state == null || state == AppLifecycleState.resumed)) await _ask();
  }

  Future<void> _ask() async {
    _asked = true;
    final problem = await widget.lock.askBiometric('Unlock Bridge One');
    if (mounted && problem != null && problem.isNotEmpty) setState(() => _message = problem);
  }

  /// Keeps the countdown moving and opens the pad when it ends.
  void _tickWhileWaiting() {
    _tick?.cancel();
    if (widget.lock.waiting == null) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (widget.lock.waiting == null) {
        t.cancel();
        _message = null;
      }
      setState(() {});
    });
  }

  Future<void> _try(String pin) async {
    final problem = await widget.lock.tryPin(pin);
    if (!mounted) return;
    if (problem != null) HapticFeedback.heavyImpact();
    setState(() => _message = problem);
    _tickWhileWaiting();
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.auth.user;
    final wait = widget.lock.waiting;
    final message = wait != null ? 'Too many wrong PINs. Wait ${wait.inMinutes}:${(wait.inSeconds % 60).toString().padLeft(2, '0')}' : _message;
    return Material(
      child: SoftBackground(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    ProfileAvatar(userId: user?.id ?? '', initials: user?.initials ?? '', gender: user?.gender, size: 76, background: const LinearGradient(colors: [Color(0xFF3346DB), Color(0xFF5B3BE0)])),
                    const SizedBox(height: 14),
                    Text(user?.name ?? '', textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    const SizedBox(height: 4),
                    if (_forgot) ..._forgotPart() else ...[
                      const Text('Enter your PIN to open Bridge One', textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: AppColors.inkSoft)),
                      const SizedBox(height: 14),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 40),
                        child: Center(child: Text(message ?? '', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: AppColors.danger))),
                      ),
                      const SizedBox(height: 6),
                      PinPad(
                        enabled: wait == null,
                        onPin: _try,
                        corner: !_biometric
                            ? null
                            : Semantics(
                                button: true,
                                label: 'Use fingerprint or face',
                                child: InkWell(onTap: _ask, customBorder: const CircleBorder(), child: const SizedBox.square(dimension: 72, child: Icon(Icons.fingerprint_rounded, size: 38, color: AppColors.accent))),
                              ),
                      ),
                      const SizedBox(height: 14),
                      TextButton(onPressed: () => setState(() => _forgot = true), child: const Text('Forgot PIN?')),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A dialog has nowhere to open above the app, so the question is on the page itself.
  List<Widget> _forgotPart() => [
        const SizedBox(height: 12),
        const Text('Your PIN will be removed and you will sign in with your phone number and password. Anything you were typing is lost.', textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, height: 1.45, color: AppColors.inkSoft)),
        const SizedBox(height: 22),
        FilledButton(onPressed: () => widget.lock.forget(), child: const Text('Remove PIN and sign in again')),
        const SizedBox(height: 8),
        TextButton(onPressed: () => setState(() => _forgot = false), child: const Text('Back')),
      ];
}

/// Settings › App lock: on or off, the PIN, fingerprint or face, and when it locks.
class AppLockSettingsScreen extends StatefulWidget {
  const AppLockSettingsScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AppLockSettingsScreen()));

  @override
  State<AppLockSettingsScreen> createState() => _AppLockSettingsScreenState();
}

class _AppLockSettingsScreenState extends State<AppLockSettingsScreen> {
  final _lock = AppLock.instance;

  static const _times = [(0, 'At once'), (1, '1 min'), (5, '5 min'), (15, '15 min')];

  Future<void> _do(Future<void> Function() change, [String? done]) async {
    try {
      await change();
      if (mounted && done != null) settingsToast(context, done);
    } catch (_) {
      if (mounted) settingsToast(context, 'This phone could not save it. Try again.', error: true);
    }
  }

  Future<bool> _confirmPin(String title) async => await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _AskPinPage(title: title))) ?? false;

  Future<void> _newPin() async {
    final pin = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _NewPinPage()));
    if (pin == null) return;
    final was = _lock.enabled;
    await _do(() => _lock.setPin(pin), was ? 'PIN changed.' : 'App lock is on.');
  }

  Future<void> _toggle(bool on) async {
    if (on) return _newPin();
    if (await _confirmPin('Turn off app lock')) await _do(_lock.turnOff, 'App lock is off.');
  }

  Future<void> _biometric(bool on) async {
    if (!on) return _do(() => _lock.setBiometric(false));
    if (!await _lock.biometricReady()) {
      if (mounted) settingsToast(context, "No fingerprint or face is set up on this phone. Add one in the phone's settings.", error: true);
      return;
    }
    final problem = await _lock.askBiometric('Use it to unlock Bridge One');
    if (problem == null) return _do(() => _lock.setBiometric(true), 'Fingerprint or face unlock is on.');
    if (mounted && problem.isNotEmpty) settingsToast(context, problem, error: true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _lock,
        builder: (context, _) {
          final c = _lock.config;
          return SettingsPage(title: 'App lock', children: [
            SettingsGroup(children: [
              SettingsSwitch(key: const Key('lock-on'), icon: Icons.lock_person_rounded, color: const Color(0xFF6366F1), text: 'App lock', caption: 'Ask for a PIN when the app opens', value: c != null, onChanged: _toggle),
              if (c != null) ...[
                SettingsSwitch(key: const Key('lock-biometric'), icon: Icons.fingerprint_rounded, color: const Color(0xFF22A06B), text: 'Fingerprint or face', caption: 'The PIN still works', value: c.biometric, onChanged: _biometric),
                SettingsRow(
                  icon: Icons.pin_rounded,
                  color: const Color(0xFF0EA5E9),
                  text: 'Change PIN',
                  onTap: () async {
                    if (await _confirmPin('Change PIN') && mounted) await _newPin();
                  },
                ),
              ],
            ]),
            if (c != null) ...[
              const SettingsLabel('LOCK AFTER LEAVING THE APP'),
              SettingsChoice<int>(options: _times, value: c.after, onPick: (m) => _do(() => _lock.setAfter(m))),
            ],
            const SizedBox(height: 18),
            const SettingsNote('After ${AppLock.freeFails} wrong PINs you have to wait, and after ${AppLock.maxFails} you must sign in again. If you forget the PIN, sign in with your password and set a new one.'),
          ]);
        },
      );
}

/// Asks for the present PIN before the lock is changed.
class _AskPinPage extends StatefulWidget {
  const _AskPinPage({required this.title});
  final String title;

  @override
  State<_AskPinPage> createState() => _AskPinPageState();
}

class _AskPinPageState extends State<_AskPinPage> {
  String? _message;

  @override
  Widget build(BuildContext context) => _PinPage(
        title: widget.title,
        text: 'Enter your present PIN',
        message: _message,
        onPin: (pin) async {
          final problem = await AppLock.instance.tryPin(pin);
          if (!mounted || !context.mounted) return;
          if (problem == null) return Navigator.of(context).pop(true);
          setState(() => _message = problem);
        },
      );
}

/// A new PIN, typed twice.
class _NewPinPage extends StatefulWidget {
  const _NewPinPage();

  @override
  State<_NewPinPage> createState() => _NewPinPageState();
}

class _NewPinPageState extends State<_NewPinPage> {
  String? _first, _message;

  @override
  Widget build(BuildContext context) => _PinPage(
        title: 'New PIN',
        text: _first == null ? 'Choose a ${AppLock.pinLength}-digit PIN' : 'Type the same PIN again',
        message: _message,
        onPin: (pin) async {
          final first = _first;
          if (first == null) {
            final weak = AppLock.weak(pin);
            setState(() {
              _message = weak;
              if (weak == null) _first = pin;
            });
          } else if (pin == first) {
            Navigator.of(context).pop(pin);
          } else {
            setState(() {
              _first = null;
              _message = 'The two PINs are not the same. Start again.';
            });
          }
        },
      );
}

class _PinPage extends StatelessWidget {
  const _PinPage({required this.title, required this.text, required this.message, required this.onPin});
  final String title, text;
  final String? message;
  final Future<void> Function(String) onPin;

  @override
  Widget build(BuildContext context) => SettingsPage(title: title, children: [
        const SizedBox(height: 24),
        Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500, color: AppColors.ink)),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(child: Text(message ?? '', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: AppColors.danger))),
        ),
        const SizedBox(height: 12),
        Center(child: PinPad(onPin: onPin)),
      ]);
}
