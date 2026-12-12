import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'motivational_quotes_service.dart';
import 'reminder_service.dart';

/// Delivers per-hour platform notifications for enabled reminder goals.
///
/// Per-hour reminders use the platform's repeating hourly scheduler where it
/// is supported. Windows has no repeating periodic API, so an in-app hourly
/// timer is used there (notifications continue while Workout Tracking is
/// running). Preferences remain in [ReminderService]; this class only keeps
/// the platform schedule in sync.
class ReminderNotificationService {
  ReminderNotificationService._();

  static final ReminderNotificationService instance =
      ReminderNotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  final Map<ReminderTopic, Timer> _windowsHourlyTimers = {};
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) {
      await sync();
      return;
    }
    try {
      await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: const DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          macOS: const DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
          windows: const WindowsInitializationSettings(
            appName: 'Workout Tracking',
            appUserModelId: 'WT.WorkoutTracking.GoalReminders',
            guid: '3f6e07e2-937d-4e62-8f1f-67bb4e59d621',
          ),
          web: const WebInitializationSettings(),
        ),
      );
      _initialized = true;
      await sync();
    } on Object catch (error) {
      _initialized = false;
      debugPrint('Reminder notifications unavailable: $error');
    }
  }

  /// Re-reads all saved preferences and makes the OS schedule match them.
  Future<void> sync() async {
    if (!_initialized) return;
    final Map<ReminderTopic, ReminderSettings> settings;
    try {
      settings = await ReminderService.loadAll();
    } on Object catch (error) {
      debugPrint('Could not load reminder preferences: $error');
      return;
    }

    // Cancel every topic first so disabling one goal cannot leave an old
    // hourly schedule behind when another goal is synchronized.
    for (final topic in ReminderTopic.values) {
      await _cancel(topic);
    }

    final anyEnabled = settings.values.any((setting) => setting.enabled);
    if (anyEnabled) await _requestPermissions();

    for (final topic in ReminderTopic.values) {
      final reminder = settings[topic];
      if (reminder == null ||
          !reminder.enabled ||
          reminder.frequency != ReminderFrequency.perHour) {
        continue;
      }
      try {
        await _schedulePerHour(topic);
      } on Object catch (error) {
        debugPrint('Could not schedule reminder for ${topic.name}: $error');
      }
    }
  }

  /// Removes all pending reminder schedules created by this service.
  Future<void> cancelAll() async {
    if (!_initialized) return;
    for (final topic in ReminderTopic.values) {
      await _cancel(topic);
    }
  }

  Future<void> _requestPermissions() async {
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
      if (kIsWeb) {
        await _plugin
            .resolvePlatformSpecificImplementation<
              WebFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission();
      }
    } on Object catch (error) {
      // Permission refusal does not change the saved preference. The OS can
      // still deliver once permission is granted in system settings.
      debugPrint('Reminder notification permission request failed: $error');
    }
  }

  Future<void> _schedulePerHour(ReminderTopic topic) async {
    final id = _notificationId(topic);
    final useWindowsTimer =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

    if (useWindowsTimer) {
      _windowsHourlyTimers[topic] = Timer.periodic(
        const Duration(hours: 1),
        (_) => unawaited(_show(topic)),
      );
      return;
    }

    final notification = _notification(
      topic: topic,
      frequency: ReminderFrequency.perHour,
    );
    await _plugin.periodicallyShow(
      id: id,
      title: notification.title,
      body: notification.body,
      notificationDetails: _notificationDetails(),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      repeatInterval: RepeatInterval.hourly,
      payload: 'reminder:${topic.name}',
    );
  }

  Future<void> _show(ReminderTopic topic) async {
    if (!_initialized) return;
    try {
      final notification = _notification(
        topic: topic,
        frequency: ReminderFrequency.perHour,
      );
      await _plugin.show(
        id: _notificationId(topic),
        title: notification.title,
        body: notification.body,
        notificationDetails: _notificationDetails(),
        payload: 'reminder:${topic.name}',
      );
    } on Object catch (error) {
      debugPrint('Could not show hourly reminder for ${topic.name}: $error');
    }
  }

  ReminderNotification _notification({
    required ReminderTopic topic,
    required ReminderFrequency frequency,
  }) => ReminderService.buildNotification(
    topic: topic,
    frequency: frequency,
    quote: MotivationalQuotes.randomQuote(topic: topic),
  );

  NotificationDetails _notificationDetails() => const NotificationDetails(
    android: AndroidNotificationDetails(
      'goal_reminders',
      'Goal reminders',
      channelDescription: 'Hourly and scheduled reminders for workout goals.',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
    windows: WindowsNotificationDetails(),
  );

  Future<void> _cancel(ReminderTopic topic) async {
    _windowsHourlyTimers.remove(topic)?.cancel();
    try {
      await _plugin.cancel(id: _notificationId(topic));
    } on Object catch (error) {
      debugPrint('Could not cancel reminder for ${topic.name}: $error');
    }
  }

  int _notificationId(ReminderTopic topic) => 4100 + topic.index;
}
