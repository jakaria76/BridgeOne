import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// How big the app's text is, on top of the phone's own text size.
enum AppTextSize {
  normal('Default', 1),
  large('Large', 1.1),
  largest('Largest', 1.2);

  const AppTextSize(this.label, this.factor);
  final String label;
  final double factor;
}

/// The tab the app opens on.
enum StartPage {
  home('Dashboard'),
  sales('Sales'),
  expense('Expense'),
  more('More');

  const StartPage(this.label);
  final String label;
}

/// The choices made on the Settings page. Kept on this phone; nothing here goes to the ERP.
class AppSettings extends ChangeNotifier {
  AppSettings();

  static final instance = AppSettings();
  static const _storage = FlutterSecureStorage();
  static const _key = 'app.settings';

  AppTextSize textSize = AppTextSize.normal;
  bool reduceMotion = false;
  StartPage startPage = StartPage.home;

  /// Kinds of notification the login does not want to see (see [notificationKinds]).
  Set<String> muted = {};

  /// No screenshots or screen recording anywhere in the app, and a blank card in recent apps.
  bool blockScreenshots = false;

  /// Attendance reminders: which, at what minute of the day, on which weekdays (1 = Monday).
  /// Friday, the weekly holiday, is off to begin with.
  bool remindIn = false, remindOut = false;
  int remindInAt = _inAt, remindOutAt = _outAt;
  Set<int> remindDays = _workDays;
  static const _inAt = 8 * 60 + 50, _outAt = 18 * 60, _workDays = {6, 7, 1, 2, 3, 4};

  /// The business unit ("branch") each login works in; none = the ERP's default.
  Map<String, String> _units = {};

  String? unitOf(String userId) => _units[userId];

  /// Reads the saved choices; the defaults stay when there are none or they cannot be read.
  Future<void> load() async {
    try {
      final text = await _storage.read(key: _key).timeout(const Duration(seconds: 3));
      if (text != null) apply(jsonDecode(text) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('Could not read the settings: $e');
    }
  }

  void apply(Map<String, dynamic> j) {
    textSize = AppTextSize.values.asNameMap()[j['textSize']] ?? AppTextSize.normal;
    reduceMotion = j['reduceMotion'] == true;
    startPage = StartPage.values.asNameMap()[j['startPage']] ?? StartPage.home;
    muted = {for (final k in (j['muted'] as List?) ?? const []) k as String};
    blockScreenshots = j['blockScreenshots'] == true;
    final r = (j['remind'] as Map?) ?? const {};
    int minute(Object? v, int other) => v is int && v >= 0 && v < 24 * 60 ? v : other;
    remindIn = r['in'] == true;
    remindOut = r['out'] == true;
    remindInAt = minute(r['inAt'], _inAt);
    remindOutAt = minute(r['outAt'], _outAt);
    final days = {for (final d in (r['days'] as List?) ?? const []) if (d is int && d >= 1 && d <= 7) d};
    remindDays = days.isEmpty ? _workDays : days;
    _units = {for (final e in ((j['units'] as Map?) ?? const {}).entries) e.key as String: e.value as String};
    notifyListeners();
  }

  Map<String, dynamic> toJson() => {'textSize': textSize.name, 'reduceMotion': reduceMotion, 'startPage': startPage.name, 'muted': muted.toList(), 'units': _units, 'blockScreenshots': blockScreenshots,
        'remind': {'in': remindIn, 'out': remindOut, 'inAt': remindInAt, 'outAt': remindOutAt, 'days': remindDays.toList()}};

  void setTextSize(AppTextSize v) => _change(() => textSize = v);
  void setReduceMotion(bool v) => _change(() => reduceMotion = v);
  void setStartPage(StartPage v) => _change(() => startPage = v);
  void setMuted(String kind, bool off) => _change(() => muted = off ? {...muted, kind} : ({...muted}..remove(kind)));
  void setBlockScreenshots(bool v) => _change(() => blockScreenshots = v);
  void setReminders({bool? checkIn, bool? checkOut, int? inAt, int? outAt, Set<int>? days}) => _change(() {
        remindIn = checkIn ?? remindIn;
        remindOut = checkOut ?? remindOut;
        remindInAt = inAt ?? remindInAt;
        remindOutAt = outAt ?? remindOutAt;
        remindDays = days ?? remindDays;
      });
  void setUnit(String userId, String unitId) => _change(() => _units = {..._units, userId: unitId});

  /// Back to how the app came, for this login.
  void reset(String userId) => _change(() {
        textSize = AppTextSize.normal;
        reduceMotion = false;
        startPage = StartPage.home;
        muted = {};
        blockScreenshots = false;
        remindIn = remindOut = false;
        remindInAt = _inAt;
        remindOutAt = _outAt;
        remindDays = _workDays;
        _units = {..._units}..remove(userId);
      });

  void _change(VoidCallback change) {
    change();
    notifyListeners();
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      await _storage.write(key: _key, value: jsonEncode(toJson()));
    } catch (e) {
      debugPrint('Could not save the settings: $e');
    }
  }

  /// [child]'s surroundings with the chosen text size and motion.
  Widget wrap(BuildContext context, Widget child) {
    final media = MediaQuery.of(context);
    final size = textSize.factor;
    return MediaQuery(
      data: media.copyWith(
        textScaler: size == 1 ? null : TextScaler.linear(media.textScaler.scale(14) / 14 * size),
        disableAnimations: media.disableAnimations || reduceMotion,
      ),
      child: child,
    );
  }
}

/// The kinds of notification that can be switched off: key, name, what it tells.
const notificationKinds = [
  ('approval', 'Waiting for my approval', 'Documents that need your decision', Icons.fact_check_rounded, Color(0xFF0D9488)),
  ('leave', 'Leave', 'Your leave applications', Icons.beach_access_rounded, Color(0xFF3B82F6)),
  ('movement', 'Movement', 'Your movement applications', Icons.directions_walk_rounded, Color(0xFF6366F1)),
  ('attendance', 'Attendance', 'Your attendance and change requests', Icons.event_available_rounded, Color(0xFF22A06B)),
  ('payslip', 'Payslip', 'When your payslip is released', Icons.payments_rounded, Color(0xFFEA580C)),
  ('calendar', 'Calendar', 'Holidays and calendar changes', Icons.calendar_month_rounded, Color(0xFF8B5CF6)),
  ('notice', 'Notice board', 'Notices from HR', Icons.campaign_rounded, Color(0xFFDB2777)),
  ('general', 'General', 'Everything else', Icons.notifications_rounded, Color(0xFF64748B)),
];
