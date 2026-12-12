import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'fleet_api.dart';

class ReminderNotificationService {
  ReminderNotificationService._();

  static final instance = ReminderNotificationService._();
  static const _enabledKey = 'reminder_notifications_enabled';
  static const _scheduleKey = 'reminder_notifications_schedule';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  Future<void>? _initialization;
  void Function()? _onNotificationTap;

  Future<void> initialize({required void Function() onNotificationTap}) {
    _onNotificationTap = onNotificationTap;
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    if (kIsWeb) return;
    tz_data.initializeTimeZones();
    final timezone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(timezone.identifier));
    await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_mxm'),
      ),
      onDidReceiveNotificationResponse: _handleNotificationTap,
    );
  }

  void _handleNotificationTap(NotificationResponse response) {
    if (response.payload?.startsWith('reminder:') ?? false) {
      _onNotificationTap?.call();
    }
  }

  Future<bool> wasLaunchedFromNotification() async {
    if (kIsWeb) return false;
    final details = await _plugin.getNotificationAppLaunchDetails();
    return details?.didNotificationLaunchApp ?? false;
  }

  Future<bool> isEnabled() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_enabledKey) ?? false;
  }

  Future<bool> setEnabled(bool enabled, FleetApi api) async {
    if (kIsWeb) return false;
    await (_initialization ??= _initialize());
    final preferences = await SharedPreferences.getInstance();
    if (!enabled) {
      await _plugin.cancelAll();
      await preferences.remove(_scheduleKey);
      await preferences.setBool(_enabledKey, false);
      return true;
    }

    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final permissionGranted = await android?.requestNotificationsPermission();
    if (permissionGranted == false) return false;

    final reminders = await api.fetchReminders();
    await _synchronize(reminders);
    await preferences.setBool(_enabledKey, true);
    return true;
  }

  Future<void> syncIfEnabled(FleetApi api) async {
    if (kIsWeb) return;
    if (!await isEnabled()) return;
    await (_initialization ??= _initialize());
    final reminders = await api.fetchReminders();
    await _synchronize(reminders);
  }

  Future<void> _synchronize(List<FleetReminder> reminders) async {
    final active = reminders
        .where((reminder) =>
            reminder.dueDate != null &&
            reminder.status != 'completed' &&
            reminder.status != 'dismissed')
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final snapshot = jsonEncode(active
        .map((reminder) => [
              reminder.id,
              reminder.title,
              reminder.description,
              reminder.dueDate!.toIso8601String(),
              reminder.status,
              reminder.vehicleRegistration,
            ])
        .toList()
      ..add(['timezone', tz.local.name]));
    final preferences = await SharedPreferences.getInstance();
    if (preferences.getString(_scheduleKey) == snapshot) return;

    await _plugin.cancelAll();
    final now = tz.TZDateTime.now(tz.local);
    for (final reminder in active) {
      final due = reminder.dueDate!;
      final vehicle = reminder.vehicleRegistration;
      final suffix = vehicle == null ? '' : ' · $vehicle';
      final dayBefore =
          tz.TZDateTime(tz.local, due.year, due.month, due.day - 1, 9);
      final dueMorning =
          tz.TZDateTime(tz.local, due.year, due.month, due.day, 9);
      final baseId = (reminder.id.hashCode & 0x3fffffff) * 2;

      if (dayBefore.isAfter(now)) {
        await _schedule(
          id: baseId,
          reminderId: reminder.id,
          title: reminder.title,
          body: reminder.description.isEmpty
              ? 'Due tomorrow$suffix'
              : '${reminder.description}$suffix · due tomorrow',
          when: dayBefore,
        );
      }
      if (dueMorning.isAfter(now)) {
        await _schedule(
          id: baseId + 1,
          reminderId: reminder.id,
          title: reminder.title,
          body: reminder.description.isEmpty
              ? 'Due today$suffix'
              : '${reminder.description}$suffix · due today',
          when: dueMorning,
        );
      }
    }
    await preferences.setString(_scheduleKey, snapshot);
  }

  Future<void> _schedule({
    required int id,
    required int reminderId,
    required String title,
    required String body,
    required tz.TZDateTime when,
  }) async {
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      when,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'mxm_reminders',
          'Reminders',
          channelDescription: 'Date-based fleet reminders',
          importance: Importance.high,
          priority: Priority.high,
          icon: 'ic_stat_mxm',
        ),
      ),
      payload: 'reminder:$reminderId',
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }
}
