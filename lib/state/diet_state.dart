import 'dart:async';

import 'package:flutter/material.dart';

import '../models/diet_models.dart';
import '../services/local_store.dart';

/// Device-local store for daily/weekly diet goals and saved slot activities.
/// A single shared instance keeps entries when the user switches bottom-nav
/// tabs and restores them after an app restart.
class DietState extends ChangeNotifier {
  DietState();

  static final DietState instance = DietState();

  static const String _storeKey = 'workout_app.diet_state.v1';
  static const String _weekStoreKey = 'workout_app.diet_weekly_goals.v1';

  final Map<String, DietDay> _days = {};
  final Map<String, DietWeekGoals> _weekGoals = {};
  bool _loaded = false;

  static String keyFor(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Key of the Monday of the week containing [date].
  static String weekKey(DateTime date) {
    final monday = date.subtract(Duration(days: date.weekday - 1));
    return keyFor(DateTime(monday.year, monday.month, monday.day));
  }

  /// The seven dates (Monday - Sunday) of the week containing [date].
  static List<DateTime> weekDates(DateTime date) {
    final monday = date.subtract(Duration(days: date.weekday - 1));
    final start = DateTime(monday.year, monday.month, monday.day);
    return List.generate(7, (index) => start.add(Duration(days: index)));
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    await LocalStore.instance.ensureLoaded();

    final savedDays = LocalStore.instance.readMap(_storeKey);
    if (savedDays != null) {
      savedDays.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          _days[key] = DietDay.fromJson(value);
        }
      });
    }

    final savedWeeks = LocalStore.instance.readMap(_weekStoreKey);
    if (savedWeeks != null) {
      savedWeeks.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          _weekGoals[key] = DietWeekGoals.fromJson(value);
        }
      });
    }
    notifyListeners();
  }

  /// Reloads the active session's data, dropping the previous user's cache.
  Future<void> reload() async {
    _days.clear();
    _weekGoals.clear();
    _loaded = false;
    await ensureLoaded();
    notifyListeners();
  }

  Future<void> _persistDays() {
    return LocalStore.instance.write(
      _storeKey,
      _days.map((key, day) => MapEntry(key, day.toJson())),
    );
  }

  Future<void> _persistWeekGoals() {
    return LocalStore.instance.write(
      _weekStoreKey,
      _weekGoals.map((key, goals) => MapEntry(key, goals.toJson())),
    );
  }

  DietDay day(DateTime date) =>
      _days.putIfAbsent(keyFor(date), () => const DietDay());

  void setGoals(
    DateTime date, {
    int? calorieGoal,
    int? waterGoalMl,
    int? restGoalMinutes,
  }) {
    final current = day(date);
    final updated = DietDay(
      calorieGoal: calorieGoal ?? current.calorieGoal,
      waterGoalMl: waterGoalMl ?? current.waterGoalMl,
      restGoalMinutes: restGoalMinutes ?? current.restGoalMinutes,
      entries: current.entries,
    );
    _days[keyFor(date)] = updated;
    // Daily and weekly goals are two views of the same target: a day's goal
    // always represents one seventh of the week's goal.
    _storeWeekFromDaily(date, updated);
    unawaited(_persistDays());
    unawaited(_persistWeekGoals());
    notifyListeners();
  }

  void addEntry(DateTime date, DietEntry entry) {
    final current = day(date);
    _days[keyFor(date)] = DietDay(
      calorieGoal: current.calorieGoal,
      waterGoalMl: current.waterGoalMl,
      restGoalMinutes: current.restGoalMinutes,
      entries: [...current.entries, entry],
    );
    unawaited(_persistDays());
    notifyListeners();
  }

  /// Adds every [entry] to its own calendar day and persists the changed days
  /// once. Interval sessions use this so a midnight-crossing sleep/workout is
  /// written atomically instead of notifying once per hourly slot.
  Future<void> addSessionEntries(Iterable<DietEntry> entries) async {
    final incoming = entries.toList(growable: false);
    if (incoming.isEmpty) return;

    final grouped = <DateTime, List<DietEntry>>{};
    for (final entry in incoming) {
      final date = DateTime(
        entry.createdAt.year,
        entry.createdAt.month,
        entry.createdAt.day,
      );
      grouped.putIfAbsent(date, () => <DietEntry>[]).add(entry);
    }

    grouped.forEach((date, newEntries) {
      final current = day(date);
      _days[keyFor(date)] = DietDay(
        calorieGoal: current.calorieGoal,
        waterGoalMl: current.waterGoalMl,
        restGoalMinutes: current.restGoalMinutes,
        entries: [...current.entries, ...newEntries],
      );
    });
    await _persistDays();
    notifyListeners();
  }

  /// All saved entries linked to one sleep/workout session id.
  List<DietEntry> entriesForSession(String sessionId) {
    final found = <DietEntry>[];
    for (final snapshot in daySnapshots) {
      found.addAll(snapshot.day.entriesForSession(sessionId));
    }
    return found;
  }

  bool hasSession(String sessionId) => entriesForSession(sessionId).isNotEmpty;

  /// Finds an already logged interval session of [type] with the exact
  /// [start]/[end] timestamps. Used to prevent duplicate submissions even when
  /// the caller does not know (or re-supply) the generated session id.
  DietEntry? findSessionEntry({
    required DietActivityType type,
    required DateTime start,
    required DateTime end,
  }) {
    for (final snapshot in daySnapshots) {
      for (final entry in snapshot.day.entries) {
        if (entry.type == type &&
            entry.startedAt == start &&
            entry.endedAt == end) {
          return entry;
        }
      }
    }
    return null;
  }

  /// Builds one activity entry per hourly slot (0-23) intersecting
  /// [start]-[end], including a session that crosses midnight or spans
  /// several calendar days.
  ///
  /// Every entry keeps the real session [start]/[end] and shares [sessionId].
  /// Sleep/rest entries also store how many minutes of that slot the session
  /// covered, so the sum of the hourly entries equals the actual duration
  /// instead of the number of occupied slots. Workout duration is derived from
  /// the same timestamps. Existing food/water/activity entries are never
  /// replaced; these entries are appended to their calendar day.
  static List<DietEntry> allocateHourlySessionEntries({
    required String sessionId,
    required DateTime start,
    required DateTime end,
    required DietActivityType type,
    required String label,
    required String detail,
    String? targetMuscle,
    String? exercisesPerformed,
    int? workoutDurationMinutes,
  }) {
    if (sessionId.trim().isEmpty) {
      throw ArgumentError.value(sessionId, 'sessionId', 'must not be empty');
    }
    if (!end.isAfter(start)) {
      throw ArgumentError.value(end, 'end', 'must be after start');
    }
    if (type != DietActivityType.rest && type != DietActivityType.workout) {
      throw ArgumentError.value(type, 'type', 'must be rest or workout');
    }

    final entries = <DietEntry>[];
    var currentDay = DateTime(start.year, start.month, start.day);
    final lastDay = DateTime(end.year, end.month, end.day);
    while (!currentDay.isAfter(lastDay)) {
      for (var hour = 0; hour < 24; hour++) {
        final slotStart = DateTime(
          currentDay.year,
          currentDay.month,
          currentDay.day,
          hour,
        );
        final slotEnd = slotStart.add(const Duration(hours: 1));
        // Half-open interval [start, end): an interval ending exactly on an
        // hour boundary does not occupy the next slot.
        if (!end.isAfter(slotStart) || !start.isBefore(slotEnd)) continue;

        final from = start.isAfter(slotStart) ? start : slotStart;
        final to = end.isBefore(slotEnd) ? end : slotEnd;
        final sleepMinutes = type == DietActivityType.rest && to.isAfter(from)
            ? (to.difference(from).inSeconds / 60).round()
            : 0;

        entries.add(
          DietEntry(
            id: '$sessionId-${keyFor(currentDay).replaceAll('-', '')}-$hour',
            slotHour: hour,
            type: type,
            label: label,
            detail: detail,
            sleepMinutes: sleepMinutes,
            sessionId: sessionId,
            startedAt: start,
            endedAt: end,
            createdAt: slotStart,
            targetMuscle: targetMuscle,
            exercisesPerformed: exercisesPerformed,
            workoutDurationMinutes: workoutDurationMinutes,
          ),
        );
      }
      currentDay = DateTime(
        currentDay.year,
        currentDay.month,
        currentDay.day + 1,
      );
    }

    // A session may start/end with seconds that do not divide evenly into
    // hourly slots. Keep the hourly total equal to the real session duration
    // (rounded to whole minutes) by adjusting the final entry slightly.
    if (type == DietActivityType.rest && entries.isNotEmpty) {
      final totalMinutes = (end.difference(start).inSeconds / 60).round();
      final allocated = entries.fold<int>(
        0,
        (sum, entry) => sum + entry.sleepMinutes,
      );
      final residual = totalMinutes - allocated;
      if (residual != 0) {
        final last = entries.removeLast();
        entries.add(
          last.copyWith(
            sleepMinutes: (last.sleepMinutes + residual)
                .clamp(0, 24 * 60)
                .toInt(),
          ),
        );
      }
    }
    return entries;
  }

  void removeEntry(DateTime date, String id) {
    final current = day(date);
    _days[keyFor(date)] = DietDay(
      calorieGoal: current.calorieGoal,
      waterGoalMl: current.waterGoalMl,
      restGoalMinutes: current.restGoalMinutes,
      entries: current.entries.where((entry) => entry.id != id).toList(),
    );
    unawaited(_persistDays());
    notifyListeners();
  }

  /// Replaces one saved entry in place (used by the agent when correcting a
  /// food item's calorie count without changing its slot or other details).
  void updateEntry(DateTime date, DietEntry entry) {
    final current = day(date);
    _days[keyFor(date)] = DietDay(
      calorieGoal: current.calorieGoal,
      waterGoalMl: current.waterGoalMl,
      restGoalMinutes: current.restGoalMinutes,
      entries: current.entries
          .map((item) => item.id == entry.id ? entry : item)
          .toList(),
    );
    unawaited(_persistDays());
    notifyListeners();
  }

  /// Weekly goals for the week containing [date]. Until the user saves their
  /// own targets, the default is seven times the Monday daily goal.
  DietWeekGoals weekGoals(DateTime date) {
    final stored = _weekGoals[weekKey(date)];
    if (stored != null) return stored;
    final monday = day(weekDates(date).first);
    return DietWeekGoals(
      calorieGoal: monday.calorieGoal * 7,
      waterGoalMl: monday.waterGoalMl * 7,
      restGoalMinutes: monday.restGoalMinutes * 7,
    );
  }

  void setWeekGoals(
    DateTime date, {
    int? calorieGoal,
    int? waterGoalMl,
    int? restGoalMinutes,
  }) {
    final current = weekGoals(date);
    final updated = current.copyWith(
      calorieGoal: calorieGoal,
      waterGoalMl: waterGoalMl,
      restGoalMinutes: restGoalMinutes,
    );
    _weekGoals[weekKey(date)] = updated;
    // Keep the daily view in step: every day of that week gets the same
    // per-day target, while entries already logged on those days are kept.
    final dailyCalories = (updated.calorieGoal / 7).round();
    final dailyWater = (updated.waterGoalMl / 7).round();
    final dailyRest = (updated.restGoalMinutes / 7).round();
    for (final weekDate in weekDates(date)) {
      final stored = day(weekDate);
      _days[keyFor(weekDate)] = DietDay(
        calorieGoal: dailyCalories,
        waterGoalMl: dailyWater,
        restGoalMinutes: dailyRest,
        entries: stored.entries,
      );
    }
    unawaited(_persistDays());
    unawaited(_persistWeekGoals());
    notifyListeners();
  }

  void _storeWeekFromDaily(DateTime date, DietDay day) {
    _weekGoals[weekKey(date)] = DietWeekGoals(
      calorieGoal: day.calorieGoal * 7,
      waterGoalMl: day.waterGoalMl * 7,
      restGoalMinutes: day.restGoalMinutes * 7,
    );
  }

  /// Totals consumed across the whole week containing [date]. Every saved
  /// daily activity is deducted from the weekly goals.
  ({int calories, int waterMl, int sleepMinutes}) weekConsumed(DateTime date) {
    var calories = 0;
    var waterMl = 0;
    var sleepMinutes = 0;
    for (final weekDate in weekDates(date)) {
      final stored = _days[keyFor(weekDate)];
      if (stored == null) continue;
      calories += stored.caloriesConsumed;
      waterMl += stored.waterConsumedMl;
      sleepMinutes += stored.sleepMinutes;
    }
    return (calories: calories, waterMl: waterMl, sleepMinutes: sleepMinutes);
  }

  /// All stored days, oldest first.
  List<({DateTime date, DietDay day})> get daySnapshots {
    final sorted = _days.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return sorted.map((item) {
      final parts = item.key.split('-');
      final date = DateTime(
        int.parse(parts[0]),
        int.parse(parts[1]),
        int.parse(parts[2]),
      );
      return (date: date, day: item.value);
    }).toList();
  }

  /// Snapshot of every activity recorded up to now, used by the summary UI
  /// and its CSV/PDF exports. Pass [from]/[to] to export only a date range.
  DietSummary buildSummary(DateTime date, {DateTime? from, DateTime? to}) {
    final now = DateTime.now();
    final start = from == null
        ? null
        : DateTime(from.year, from.month, from.day);
    final end = to == null ? null : DateTime(to.year, to.month, to.day);
    final snapshots = daySnapshots.where((item) {
      if (item.date.isAfter(now)) return false;
      if (start != null && item.date.isBefore(start)) return false;
      if (end != null && item.date.isAfter(end)) return false;
      return true;
    }).toList();
    final days = snapshots
        .map((item) => DietSummaryDay.fromDietDay(item.date, item.day))
        .toList();

    final entries = <DietSummaryEntry>[];
    for (final item in snapshots) {
      for (final entry in item.day.entries) {
        entries.add(DietSummaryEntry(date: item.date, entry: entry));
      }
    }
    entries.sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      if (byDate != 0) return byDate;
      final bySlot = a.entry.slotHour.compareTo(b.entry.slotHour);
      if (bySlot != 0) return bySlot;
      return a.entry.createdAt.compareTo(b.entry.createdAt);
    });

    final goals = weekGoals(date);
    final scope = start == null && end == null
        ? 'All activities up to now'
        : 'Activities ${_shortDate(start ?? end!)} - '
              '${_shortDate(end ?? start!)}';
    return DietSummary(
      generatedAt: DateTime.now(),
      scope: scope,
      weekCalorieGoal: goals.calorieGoal,
      weekWaterGoalMl: goals.waterGoalMl,
      weekRestGoalMinutes: goals.restGoalMinutes,
      days: days,
      entries: entries,
    );
  }

  static String _shortDate(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';

  /// Test helper: clears all stored days and weekly goals.
  void reset() {
    _days.clear();
    _weekGoals.clear();
    unawaited(_persistDays());
    unawaited(_persistWeekGoals());
    notifyListeners();
  }
}
