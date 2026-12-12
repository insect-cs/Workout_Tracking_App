import 'local_store.dart';
import 'motivational_quotes_service.dart';

/// How often a goal reminder should be sent.
enum ReminderFrequency { off, perHour, daily, weekly, monthly, yearly }

extension ReminderFrequencyX on ReminderFrequency {
  /// Human-readable label used by the Home section and the notification copy.
  String get label {
    switch (this) {
      case ReminderFrequency.off:
        return 'Off';
      case ReminderFrequency.perHour:
        return 'Per hour';
      case ReminderFrequency.daily:
        return 'Daily';
      case ReminderFrequency.weekly:
        return 'Weekly';
      case ReminderFrequency.monthly:
        return 'Monthly';
      case ReminderFrequency.yearly:
        return 'Yearly';
    }
  }

  bool get isEnabled => this != ReminderFrequency.off;

  /// Parses one of the values persisted by the Home section.
  static ReminderFrequency fromStorage(String? raw) {
    switch (raw) {
      case 'perHour':
      case 'per_hour':
      case 'hourly':
        return ReminderFrequency.perHour;
      case 'daily':
        return ReminderFrequency.daily;
      case 'weekly':
        return ReminderFrequency.weekly;
      case 'monthly':
        return ReminderFrequency.monthly;
      case 'yearly':
        return ReminderFrequency.yearly;
      default:
        return ReminderFrequency.off;
    }
  }
}

/// User preferences for one reminder topic (calorie, water or workout).
class ReminderSettings {
  const ReminderSettings({
    required this.topic,
    this.enabled = false,
    this.frequency = ReminderFrequency.off,
  });

  final ReminderTopic topic;
  final bool enabled;
  final ReminderFrequency frequency;

  ReminderSettings copyWith({bool? enabled, ReminderFrequency? frequency}) {
    return ReminderSettings(
      topic: topic,
      enabled: enabled ?? this.enabled,
      frequency: frequency ?? this.frequency,
    );
  }
}

/// The title and body of a push reminder, ready to be shown in a preview or
/// handed to the platform notification channel.
class ReminderNotification {
  const ReminderNotification({
    required this.topic,
    required this.title,
    required this.body,
  });

  final ReminderTopic topic;
  final String title;
  final String body;
}

/// Persists reminder preferences and builds the motivational push copy.
///
/// Preferences are stored beside the other device-local settings so they are
/// encrypted, per-session and restored on the next launch. This service is
/// pure Dart apart from [LocalStore], which keeps it easy to unit test.
abstract final class ReminderService {
  static const String _prefix = 'reminders.';

  static String _enabledKey(ReminderTopic topic) =>
      '$_prefix${topic.name}_enabled';

  static String _frequencyKey(ReminderTopic topic) =>
      '$_prefix${topic.name}_frequency';

  /// Reads all three reminder preferences. Missing values default to off.
  static Future<Map<ReminderTopic, ReminderSettings>> loadAll() async {
    await LocalStore.instance.ensureLoaded();
    final loaded = <ReminderTopic, ReminderSettings>{};
    for (final topic in ReminderTopic.values) {
      final enabled = LocalStore.instance.readBool(_enabledKey(topic)) ?? false;
      var frequency = ReminderFrequencyX.fromStorage(
        LocalStore.instance.readString(_frequencyKey(topic)),
      );
      // An enabled reminder must have a cadence. Older builds could persist
      // enabled=true with frequency=off; upgrading that in memory keeps the
      // section usable without a surprise notification schedule.
      if (enabled && !frequency.isEnabled) {
        frequency = ReminderFrequency.daily;
      }
      loaded[topic] = ReminderSettings(
        topic: topic,
        enabled: enabled,
        frequency: frequency,
      );
    }
    return loaded;
  }

  /// Persists one topic's toggle and cadence together.
  static Future<void> save(ReminderSettings settings) async {
    await LocalStore.instance.ensureLoaded();
    await LocalStore.instance.write(
      _enabledKey(settings.topic),
      settings.enabled.toString(),
    );
    await LocalStore.instance.write(
      _frequencyKey(settings.topic),
      settings.enabled ? settings.frequency.name : ReminderFrequency.off.name,
    );
  }

  /// Short label used inside reminder rows.
  static String goalLabel(ReminderTopic topic) {
    switch (topic) {
      case ReminderTopic.calorie:
        return 'Calorie goal';
      case ReminderTopic.water:
        return 'Water goal';
      case ReminderTopic.workout:
        return 'Workout for the day';
    }
  }

  /// The CTA shown below the motivational quote.
  static String actionText(ReminderTopic topic) {
    switch (topic) {
      case ReminderTopic.calorie:
        return 'Log your meals and finish today\'s calorie goal.';
      case ReminderTopic.water:
        return 'Drink up and reach today\'s hydration goal.';
      case ReminderTopic.workout:
        return 'Move for a few minutes and log today\'s workout.';
    }
  }

  /// Builds the notification shown by the "Preview" action and sent by the
  /// reminder scheduler. [progress] is optional live data from the Diet
  /// Planner, for example "1,200 / 2,000 kcal today".
  static ReminderNotification buildNotification({
    required ReminderTopic topic,
    required ReminderFrequency frequency,
    required MotivationalQuote quote,
    String? progress,
  }) {
    final cadence = frequency.isEnabled ? frequency.label : 'Daily';
    final title = '${goalLabel(topic)} · $cadence reminder';
    final lines = <String>[
      '“${quote.text}”',
      if (progress != null && progress.trim().isNotEmpty) progress.trim(),
      actionText(topic),
    ];
    return ReminderNotification(
      topic: topic,
      title: title,
      body: lines.join('\n'),
    );
  }
}
