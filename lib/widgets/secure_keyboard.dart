import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';

/// An in-app keyboard for secrets (the login password), in the style of banking apps.
///
/// The phone's own keyboard is a separate app (Gboard, SwiftKey or any keyboard from the
/// Play Store) that can log, learn from or upload what is typed. Keys typed here never leave
/// this app: each tap goes straight to [onKey]. Security choices:
/// - no key pop-up preview, so a person watching the screen can't read the pressed key;
/// - the digit row is shuffled each time the keyboard opens ([shuffleDigits]), so the
///   position of a tap does not give a digit away;
/// - no suggestions, learning, clipboard or paste.
class SecureKeyboard extends StatefulWidget {
  const SecureKeyboard({super.key, required this.onKey, required this.onBackspace, required this.onDone, required this.onHide, this.doneLabel = 'Done', this.shuffleDigits = true});

  /// One typed character.
  final ValueChanged<String> onKey;
  final VoidCallback onBackspace;
  final VoidCallback onDone;
  final VoidCallback onHide;
  final String doneLabel;
  final bool shuffleDigits;

  @override
  State<SecureKeyboard> createState() => _SecureKeyboardState();
}

enum _Shift { off, once, locked }

class _SecureKeyboardState extends State<SecureKeyboard> {
  static const _letters = ['qwertyuiop', 'asdfghjkl', 'zxcvbnm'];
  static const _symbols = ['!@#\$%^&*()', '-_=+[]{}\\|', '~`;:\'"<>'];

  late final List<String> _digits = [for (var i = 1; i <= 9; i++) '$i', '0'];
  bool _symbolMode = false;
  _Shift _shift = _Shift.off;
  Timer? _repeat;

  @override
  void initState() {
    super.initState();
    if (widget.shuffleDigits) _digits.shuffle();
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  void _type(String ch) {
    HapticFeedback.selectionClick();
    final upper = !_symbolMode && _shift != _Shift.off;
    widget.onKey(upper ? ch.toUpperCase() : ch);
    if (_shift == _Shift.once) setState(() => _shift = _Shift.off);
  }

  void _backspace() {
    HapticFeedback.selectionClick();
    widget.onBackspace();
  }

  void _toggleShift() {
    HapticFeedback.selectionClick();
    setState(
      () => _shift = switch (_shift) {
        _Shift.off => _Shift.once,
        _Shift.once => _Shift.locked,
        _Shift.locked => _Shift.off,
      },
    );
  }

  void _toggleMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _symbolMode = !_symbolMode;
      _shift = _Shift.off;
    });
  }

  @override
  Widget build(BuildContext context) {
    final upper = _shift != _Shift.off;
    final rows = _symbolMode ? _symbols : _letters;
    // Keys grow with the screen: 40 on a small phone, up to 50 on a tall one.
    _rowHeight = _keyRowHeight(context, fraction: 0.058, min: 40, max: 50);
    return _board(
      context,
      maxWidth: 640,
      padX: 4,
      onHide: widget.onHide,
      rows: [
        _row([for (final d in _digits) _CharKey(d, onTap: () => _type(d))]),
        _row([for (final c in rows[0].split('')) _CharKey(upper && !_symbolMode ? c.toUpperCase() : c, onTap: () => _type(c))]),
        _row([
          if (!_symbolMode) const Spacer(flex: 5),
          for (final c in rows[1].split('')) _CharKey(upper && !_symbolMode ? c.toUpperCase() : c, onTap: () => _type(c)),
          if (!_symbolMode) const Spacer(flex: 5),
        ]),
        _row([
          if (!_symbolMode)
            _ActionKey(
              flex: 15,
              semantic: switch (_shift) {
                _Shift.off => 'Shift',
                _Shift.once => 'Shift on',
                _Shift.locked => 'Caps lock',
              },
              active: _shift != _Shift.off,
              onTap: _toggleShift,
              child: Icon(_shift == _Shift.locked ? Icons.keyboard_capslock_rounded : (_shift == _Shift.once ? Icons.arrow_upward_rounded : Icons.arrow_upward_outlined), size: 22),
            ),
          for (final c in rows[2].split('')) _CharKey(upper && !_symbolMode ? c.toUpperCase() : c, onTap: () => _type(c)),
          _BackspaceKey(
            flex: _symbolMode ? 20 : 15,
            onTap: _backspace,
            onHoldStart: () {
              _repeat?.cancel();
              _repeat = Timer.periodic(const Duration(milliseconds: 70), (_) => _backspace());
            },
            onHoldEnd: () => _repeat?.cancel(),
          ),
        ]),
        _row([
          _ActionKey(
            flex: 15,
            semantic: _symbolMode ? 'Letters' : 'Numbers and symbols',
            onTap: _toggleMode,
            child: Text(_symbolMode ? 'ABC' : '?123', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ),
          if (_symbolMode) ...[_CharKey('/', onTap: () => _type('/')), _CharKey(',', onTap: () => _type(','))],
          _ActionKey(
            flex: _symbolMode ? 15 : 55,
            semantic: 'Space',
            light: true,
            onTap: () => _type(' '),
            child: const Text('space', style: TextStyle(fontSize: 14, color: AppColors.inkMuted)),
          ),
          if (_symbolMode) ...[_CharKey('.', onTap: () => _type('.')), _CharKey('?', onTap: () => _type('?'))],
          _ActionKey(
            flex: 30,
            semantic: widget.doneLabel,
            primary: true,
            onTap: () {
              HapticFeedback.lightImpact();
              widget.onDone();
            },
            child: Text(
              widget.doneLabel,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
        ]),
      ],
    );
  }

  double _rowHeight = 50;

  Widget _row(List<Widget> keys) => SizedBox(
    height: _rowHeight,
    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: keys),
  );
}

/// A key row's height for this screen: [fraction] of the screen height, kept within
/// [min]..[max] so keys stay easy to hit on a small phone and don't balloon on a tall one.
double _keyRowHeight(BuildContext context, {required double fraction, required double min, required double max}) => (MediaQuery.sizeOf(context).height * fraction).clamp(min, max).toDouble();

/// The keyboard's background panel. It sits on the bottom edge of the screen and pads itself
/// for the phone's system bar (3-button bar, gesture bar or none), so keys are never hidden
/// behind it. On a tablet or in landscape the keys stay at most [maxWidth] wide, centred.
Widget _board(BuildContext context, {required double maxWidth, required double padX, required VoidCallback onHide, required List<Widget> rows}) {
  final systemBar = MediaQuery.viewPaddingOf(context).bottom;
  final short = MediaQuery.sizeOf(context).height < 700;
  return Material(
    color: _Colors.board,
    child: Padding(
      padding: EdgeInsets.only(bottom: 6 + systemBar),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: padX),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _secureHeader(onHide, height: short ? 34 : 40),
                ...rows,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// The strip above both secure keyboards: who the keyboard belongs to, and a hide button.
Widget _secureHeader(VoidCallback onHide, {double height = 40}) => SizedBox(
  height: height,
  child: Row(
    children: [
      const SizedBox(width: 10),
      const Icon(Icons.verified_user_rounded, size: 16, color: AppColors.success),
      const SizedBox(width: 6),
      const Expanded(
        child: Text(
          'Bridge One secure keyboard',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.inkSoft),
        ),
      ),
      IconButton(
        tooltip: 'Hide keyboard',
        visualDensity: VisualDensity.compact,
        onPressed: onHide,
        icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.inkSoft),
      ),
    ],
  ),
);

/// An in-app number pad (0-9 and delete), as banking apps use for an account number or PIN.
/// Same protections as [SecureKeyboard]: the phone's keyboard app never sees the digits,
/// and there is no key preview, suggestion, clipboard or paste.
class SecureNumberPad extends StatefulWidget {
  const SecureNumberPad({
    super.key,
    required this.onKey,
    required this.onBackspace,
    required this.onDone,
    required this.onHide,
    this.doneLabel = 'Next',
    this.doneIcon = Icons.arrow_forward_rounded,
    this.shuffleDigits = false,
  });

  /// One typed digit.
  final ValueChanged<String> onKey;
  final VoidCallback onBackspace;
  final VoidCallback onDone;
  final VoidCallback onHide;
  final String doneLabel;
  final IconData doneIcon;

  /// Shuffle the digits each time the pad opens (for a PIN; not needed for a phone number).
  final bool shuffleDigits;

  @override
  State<SecureNumberPad> createState() => _SecureNumberPadState();
}

class _SecureNumberPadState extends State<SecureNumberPad> {
  late final List<String> _digits = [for (var i = 1; i <= 9; i++) '$i', '0'];
  Timer? _repeat;

  @override
  void initState() {
    super.initState();
    if (widget.shuffleDigits) _digits.shuffle();
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  void _type(String d) {
    HapticFeedback.selectionClick();
    widget.onKey(d);
  }

  void _backspace() {
    HapticFeedback.selectionClick();
    widget.onBackspace();
  }

  Widget _digit(String d) => _KeyFace(
    flex: 10,
    color: _Colors.key,
    semantic: d,
    onTap: () => _type(d),
    child: Text(
      d,
      style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w500, color: AppColors.ink),
    ),
  );

  double _rowHeight = 58;

  Widget _row(List<Widget> keys) => SizedBox(
    height: _rowHeight,
    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: keys),
  );

  @override
  Widget build(BuildContext context) {
    // Keys grow with the screen: 44 on a small phone, up to 58 on a tall one.
    _rowHeight = _keyRowHeight(context, fraction: 0.068, min: 44, max: 58);
    return _board(
      context,
      maxWidth: 480,
      padX: 6,
      onHide: widget.onHide,
      rows: [
        for (var r = 0; r < 3; r++) _row([for (var c = 0; c < 3; c++) _digit(_digits[r * 3 + c])]),
        _row([
          _BackspaceKey(
            flex: 10,
            onTap: _backspace,
            onHoldStart: () {
              _repeat?.cancel();
              _repeat = Timer.periodic(const Duration(milliseconds: 70), (_) => _backspace());
            },
            onHoldEnd: () => _repeat?.cancel(),
          ),
          _digit(_digits[9]),
          _ActionKey(
            flex: 10,
            semantic: widget.doneLabel,
            primary: true,
            onTap: () {
              HapticFeedback.lightImpact();
              widget.onDone();
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.doneLabel,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white),
                ),
                const SizedBox(width: 6),
                Icon(widget.doneIcon, size: 20, color: Colors.white),
              ],
            ),
          ),
        ]),
      ],
    );
  }
}

class _Colors {
  static const board = Color(0xFFE3E8EF);
  static const key = Colors.white;
  static const action = Color(0xFFCBD3DE);
}

/// The rounded key surface shared by every key. No pop-up preview on press, on purpose.
class _KeyFace extends StatelessWidget {
  const _KeyFace({required this.flex, required this.color, required this.semantic, required this.child, this.onTap, this.onLongPressStart, this.onLongPressEnd});
  final int flex;
  final Color color;
  final String semantic;
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPressStart;
  final VoidCallback? onLongPressEnd;

  @override
  Widget build(BuildContext context) => Expanded(
    flex: flex,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 4),
      child: Semantics(
        button: true,
        label: semantic,
        excludeSemantics: true,
        child: GestureDetector(
          onLongPressStart: onLongPressStart == null ? null : (_) => onLongPressStart!(),
          onLongPressEnd: onLongPressEnd == null ? null : (_) => onLongPressEnd!(),
          onLongPressCancel: onLongPressEnd,
          child: Material(
            color: color,
            borderRadius: BorderRadius.circular(8),
            elevation: 0,
            shadowColor: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onTap,
              splashFactory: NoSplash.splashFactory,
              highlightColor: Colors.black.withValues(alpha: 0.08),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: const [BoxShadow(color: Color(0x1A0F172A), offset: Offset(0, 1))],
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _CharKey extends StatelessWidget {
  const _CharKey(this.label, {required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _KeyFace(
    flex: 10,
    color: _Colors.key,
    semantic: label,
    onTap: onTap,
    child: Text(
      label,
      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: AppColors.ink),
    ),
  );
}

class _ActionKey extends StatelessWidget {
  const _ActionKey({required this.flex, required this.semantic, required this.onTap, required this.child, this.active = false, this.primary = false, this.light = false});
  final int flex;
  final String semantic;
  final VoidCallback onTap;
  final Widget child;
  final bool active;
  final bool primary;
  final bool light;

  @override
  Widget build(BuildContext context) => _KeyFace(
    flex: flex,
    color: primary ? AppColors.accent : (active || light ? _Colors.key : _Colors.action),
    semantic: semantic,
    onTap: onTap,
    child: IconTheme(
      data: IconThemeData(color: active ? AppColors.accent : AppColors.ink),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: AppColors.ink),
        child: child,
      ),
    ),
  );
}

class _BackspaceKey extends StatelessWidget {
  const _BackspaceKey({required this.flex, required this.onTap, required this.onHoldStart, required this.onHoldEnd});
  final int flex;
  final VoidCallback onTap;
  final VoidCallback onHoldStart;
  final VoidCallback onHoldEnd;

  @override
  Widget build(BuildContext context) => _KeyFace(
    flex: flex,
    color: _Colors.action,
    semantic: 'Delete',
    onTap: onTap,
    onLongPressStart: onHoldStart,
    onLongPressEnd: onHoldEnd,
    child: const Icon(Icons.backspace_outlined, size: 21, color: AppColors.ink),
  );
}
