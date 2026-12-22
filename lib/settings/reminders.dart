import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

import '../core/app_settings.dart';
import '../core/theme.dart';
import 'settings_widgets.dart';

/// One weekly reminder: [weekday] 1 (Monday) to 7 (Sunday), [minute] of the day in Bangladesh.
typedef Reminder = ({int id, int weekday, int minute, String title, String body});

/// The reminders [s] asks for.
List<Reminder> reminderPlan(AppSettings s) => [
      for (final day in s.remindDays.toList()..sort()) ...[
        if (s.remindIn) (id: 100 + day, weekday: day, minute: s.remindInAt, title: 'Time for Day In', body: 'Open Bridge One and give your Day In.'),
        if (s.remindOut) (id: 200 + day, weekday: day, minute: s.remindOutAt, title: 'Time for Day Out', body: 'Do not forget your Day Out before you leave.'),
      ],
    ];

/// The next time [r] is due after [now].
tz.TZDateTime nextTime(Reminder r, tz.TZDateTime now) {
  var t = tz.TZDateTime(now.location, now.year, now.month, now.day, r.minute ~/ 60, r.minute % 60);
  while (t.weekday != r.weekday || !t.isAfter(now)) {
    t = tz.TZDateTime(now.location, t.year, t.month, t.day + 1, r.minute ~/ 60, r.minute % 60);
  }
  return t;
}

/// Check-in and check-out reminders, kept by the phone itself: they come without the internet,
/// with the app closed, signed out, and after the phone restarts.
class Reminders {
  Reminders({FlutterLocalNotificationsPlugin? plugin}) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();
  static Reminders instance = Reminders();

  final FlutterLocalNotificationsPlugin _plugin;
  Future<void>? _ready;
  Future<void> _last = Future.value();
  String? _applied;

  static bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails('attendance', 'Attendance reminders', channelDescription: 'Day In and Day Out reminders', importance: Importance.high, priority: Priority.high, category: AndroidNotificationCategory.reminder, color: AppColors.accent),
    iOS: DarwinNotificationDetails(),
  );

  /// A tap on a notification shown here (a reminder, or a push shown while the app was open):
  /// its payload. Set by push notifications; the plugin keeps one handler for the whole app.
  static void Function(String? payload)? onTap;

  /// Push notifications (Firebase): the channel the server names, also for pushes that come while
  /// the app is closed (AndroidManifest.xml).
  static const updatesChannel = AndroidNotificationChannel('updates', 'Updates', description: 'Approvals, your applications, payslips and notices', importance: Importance.high);

  Future<void> _init() => _ready ??= () async {
        zones.initializeTimeZones();
        await _plugin.initialize(
          settings: const InitializationSettings(
            android: AndroidInitializationSettings('ic_notify'),
            iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
          ),
          onDidReceiveNotificationResponse: (r) => onTap?.call(r.payload),
        );
        await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(updatesChannel);
      }();

  /// Shows a push that came while the app was open (Android shows the others itself).
  /// Bridge One's "B" in the status bar, the coloured logo beside the text, the whole text when
  /// opened, and [label] (Approvals, Stock, Updates) next to the app's name.
  Future<void> showUpdate({required int id, required String title, required String body, String? label, String? payload}) async {
    if (!supported) return;
    await _init();
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          updatesChannel.id,
          updatesChannel.name,
          channelDescription: updatesChannel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: 'ic_stat_bridge',
          largeIcon: const DrawableResourceAndroidBitmap('notification_logo'),
          color: AppColors.accent,
          subText: label,
          visibility: NotificationVisibility.private,
          styleInformation: BigTextStyleInformation(body, contentTitle: '<b>${_html(title)}</b>', htmlFormatContentTitle: true, summaryText: label),
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      payload: payload,
    );
  }

  static String _html(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  /// The payload of the notification that opened the app, when one did.
  Future<String?> launchPayload() async {
    if (!supported) return null;
    await _init();
    final launch = await _plugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp == true ? launch?.notificationResponse?.payload : null;
  }

  /// Asks to show notifications (Android 13 and later, iOS); true when allowed.
  Future<bool> allow() async {
    await _init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) return await android.requestNotificationsPermission() ?? false;
    return await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(alert: true, sound: true) ?? false;
  }

  /// Whether the phone lets the app show notifications now.
  Future<bool> allowed() async {
    await _init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) return await android.areNotificationsEnabled() ?? false;
    return (await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.checkPermissions())?.isEnabled ?? false;
  }

  /// Whether reminders come at the exact minute. Android 12 and later asks for "Alarms & reminders"
  /// first; without it the phone may hold a reminder back for up to an hour.
  Future<bool> exact() async {
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    return android == null || (await android.canScheduleExactNotifications() ?? false);
  }

  /// Opens the phone's "Alarms & reminders" page for the app.
  Future<void> askExact() async {
    await _init();
    await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestExactAlarmsPermission();
  }

  /// Makes the phone's reminders what [s] asks for; one change after another.
  Future<void> sync(AppSettings s) {
    final plan = reminderPlan(s);
    return _last = _last.then((_) async {
      if (!supported) return;
      try {
        await _init();
        final exactly = await exact();
        final key = jsonEncode([exactly, for (final r in plan) [r.id, r.minute]]);
        if (key == _applied) return;
        final keep = {for (final r in plan) r.id};
        for (final p in await _plugin.pendingNotificationRequests()) {
          if (p.id >= 100 && p.id < 300 && !keep.contains(p.id)) await _plugin.cancel(id: p.id);
        }
        final now = tz.TZDateTime.now(tz.getLocation('Asia/Dhaka'));
        for (final r in plan) {
          await _plugin.zonedSchedule(
            id: r.id,
            title: r.title,
            body: r.body,
            scheduledDate: nextTime(r, now),
            notificationDetails: _details,
            androidScheduleMode: exactly ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
            matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
          );
        }
        _applied = key;
      } catch (e) {
        debugPrint('Could not set the reminders: $e');
      }
    });
  }

  Future<void> test() async {
    await _init();
    await _plugin.show(id: 99, title: 'Bridge One reminder', body: 'Reminders will look like this.', notificationDetails: _details);
  }
}

/// Settings › Attendance reminders.
class ReminderSettingsScreen extends StatefulWidget {
  const ReminderSettingsScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReminderSettingsScreen()));

  @override
  State<ReminderSettingsScreen> createState() => _ReminderSettingsScreenState();
}

class _ReminderSettingsScreenState extends State<ReminderSettingsScreen> with WidgetsBindingObserver {
  final _settings = AppSettings.instance;
  bool _blocked = false, _late = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_look());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the phone's settings: the permission may have changed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_look());
  }

  Future<void> _look() async {
    if (!Reminders.supported) return;
    try {
      final on = _settings.remindIn || _settings.remindOut;
      final ok = await Reminders.instance.allowed();
      final exact = await Reminders.instance.exact();
      if (mounted) {
        setState(() {
          _blocked = !ok && on;
          _late = !exact && on;
        });
      }
      // "Alarms & reminders" may have just been allowed: set them again, exact.
      unawaited(Reminders.instance.sync(_settings));
    } catch (_) {}
  }

  Future<bool> _allow() async {
    var ok = false;
    try {
      ok = Reminders.supported && await Reminders.instance.allow();
    } catch (_) {}
    if (!ok && mounted) settingsToast(context, "Notifications are blocked. Allow them for Bridge One in the phone's settings.", error: true);
    return ok;
  }

  Future<void> _set({bool? checkIn, bool? checkOut}) async {
    if ((checkIn ?? checkOut)! && !await _allow()) return;
    _settings.setReminders(checkIn: checkIn, checkOut: checkOut);
    await _look();
  }

  Future<void> _time(int at, void Function(int) save) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: at ~/ 60, minute: at % 60));
    if (t != null) save(t.hour * 60 + t.minute);
  }

  Future<void> _test() async {
    if (!await _allow()) return;
    try {
      await Reminders.instance.test();
    } catch (_) {
      if (mounted) settingsToast(context, 'Could not show the test.', error: true);
    }
  }

  Future<void> _exact() async {
    try {
      await Reminders.instance.askExact();
    } catch (_) {
      if (mounted) settingsToast(context, "Could not open the phone's settings.", error: true);
    }
    await _look();
  }

  static String clock(int m) => '${m ~/ 60 % 12 == 0 ? 12 : m ~/ 60 % 12}:${(m % 60).toString().padLeft(2, '0')} ${m < 720 ? 'AM' : 'PM'}';

  static const _days = [(6, 'Sat'), (7, 'Sun'), (1, 'Mon'), (2, 'Tue'), (3, 'Wed'), (4, 'Thu'), (5, 'Fri')];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _settings,
        builder: (context, _) {
          final s = _settings;
          return SettingsPage(title: 'Attendance reminders', children: [
            if (_blocked) const Padding(padding: EdgeInsets.only(bottom: 16), child: SettingsNote("Notifications are blocked for Bridge One, so the reminders will not show. Allow them in the phone's settings.")),
            SettingsGroup(children: [
              SettingsSwitch(key: const Key('remind-in'), icon: Icons.login_rounded, color: const Color(0xFF22A06B), text: 'Day In reminder', value: s.remindIn, onChanged: (on) => _set(checkIn: on)),
              if (s.remindIn) SettingsRow(icon: Icons.schedule_rounded, color: const Color(0xFF64748B), text: 'Time', value: clock(s.remindInAt), onTap: () => _time(s.remindInAt, (m) => s.setReminders(inAt: m))),
              SettingsSwitch(key: const Key('remind-out'), icon: Icons.logout_rounded, color: AppColors.orange, text: 'Day Out reminder', value: s.remindOut, onChanged: (on) => _set(checkOut: on)),
              if (s.remindOut) SettingsRow(icon: Icons.schedule_rounded, color: const Color(0xFF64748B), text: 'Time', value: clock(s.remindOutAt), onTap: () => _time(s.remindOutAt, (m) => s.setReminders(outAt: m))),
            ]),
            if (s.remindIn || s.remindOut) ...[
              const SettingsLabel('DAYS'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (day, name) in _days)
                  FilterChip(
                    label: Text(name),
                    selected: s.remindDays.contains(day),
                    showCheckmark: false,
                    selectedColor: AppColors.accent,
                    backgroundColor: Colors.white,
                    side: BorderSide.none,
                    labelStyle: TextStyle(fontSize: 15, color: s.remindDays.contains(day) ? Colors.white : AppColors.inkSoft),
                    onSelected: (on) {
                      final days = on ? {...s.remindDays, day} : ({...s.remindDays}..remove(day));
                      if (days.isEmpty) return settingsToast(context, 'Keep at least one day, or turn the reminders off.', error: true);
                      s.setReminders(days: days);
                    },
                  ),
              ]),
            ],
            const SizedBox(height: 18),
            SettingsGroup(children: [
              if (_late) SettingsRow(key: const Key('remind-exact'), icon: Icons.alarm_on_rounded, color: const Color(0xFFE11D48), text: 'Allow exact time', caption: 'Until then a reminder can be up to an hour late', onTap: _exact),
              SettingsRow(icon: Icons.notifications_active_rounded, color: const Color(0xFF3B82F6), text: 'Show a test reminder', onTap: _test),
            ]),
            const SizedBox(height: 18),
            const SettingsNote('Times are Bangladesh time. Reminders also come on holidays and when you have already given Day In.'),
          ]);
        },
      );
}
