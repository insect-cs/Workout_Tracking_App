enum DietActivityType { food, water, rest, workout }

/// Default daily targets shown before the user saves their own goals.
const int kDefaultDailyCalorieGoal = 2000;
const int kDefaultDailyWaterGoalMl = 2500;

/// Default weekly targets = 7 days of the default daily targets.
/// Default daily rest (sleep) target: 8 hours, stored in minutes.
const int kDefaultDailyRestGoalMinutes = 8 * 60;

const int kDefaultWeeklyCalorieGoal = kDefaultDailyCalorieGoal * 7;
const int kDefaultWeeklyWaterGoalMl = kDefaultDailyWaterGoalMl * 7;
const int kDefaultWeeklyRestGoalMinutes = kDefaultDailyRestGoalMinutes * 7;

/// Units offered when a food quantity is entered in an activity slot.
const List<String> kFoodQuantityUnits = ['g', 'mg', 'ml', 'pcs'];

// NEW: mode for food analysis generation
enum GeneratedBy {
  api,
  local;

  static GeneratedBy fromJsonString(String value) =>
      value == 'api' ? GeneratedBy.api : GeneratedBy.local;
}

extension GeneratedByString on GeneratedBy {
  String toJsonString() => name;
}

/// Result returned by Gemini for one analysed food portion.
class FoodAnalysis {
  const FoodAnalysis({
    required this.foodItem,
    required this.foodType,
    required this.quantity,
    required this.calories,
    required this.nutrients,
    required this.summary,
    required this.analysedAt,
    this.generatedBy = GeneratedBy.api,
  });

  final String foodItem;
  final String foodType;
  final String quantity;
  final int calories;
  final List<FoodNutrient> nutrients;
  final String summary;
  final DateTime analysedAt;
  final GeneratedBy generatedBy;

  Map<String, dynamic> toJson() => {
    'foodItem': foodItem,
    'foodType': foodType,
    'quantity': quantity,
    'calories': calories,
    'nutrients': nutrients.map((nutrient) => nutrient.toJson()).toList(),
    'summary': summary,
    'analysedAt': analysedAt.toIso8601String(),
    'generatedBy': generatedBy.toJsonString(),
  };

  factory FoodAnalysis.fromJson(Map<String, dynamic> json) => FoodAnalysis(
    foodItem: (json['foodItem'] as String?) ?? '',
    foodType: (json['foodType'] as String?) ?? '',
    quantity: (json['quantity'] as String?) ?? '',
    calories: (json['calories'] as num?)?.toInt() ?? 0,
    nutrients:
        (json['nutrients'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(FoodNutrient.fromJson)
            .toList() ??
        const <FoodNutrient>[],
    summary: (json['summary'] as String?) ?? '',
    analysedAt:
        DateTime.tryParse((json['analysedAt'] as String?) ?? '') ??
        DateTime.now(),
    generatedBy: json['generatedBy'] != null
        ? GeneratedBy.fromJsonString(json['generatedBy'] as String)
        : GeneratedBy.api,
  );
}

/// FoodNutrient model for food analysis results.
class FoodNutrient {
  const FoodNutrient({required this.name, required this.amount});

  final String name;
  final String amount;

  Map<String, dynamic> toJson() => {'name': name, 'amount': amount};

  factory FoodNutrient.fromJson(Map<String, dynamic> json) => FoodNutrient(
    name: (json['name'] as String?) ?? '',
    amount: (json['amount'] as String?) ?? '',
  );
}

/// One saved activity inside a one-hour slot.
class DietEntry {
  const DietEntry({
    required this.id,
    required this.slotHour,
    required this.type,
    required this.label,
    required this.detail,
    this.calories = 0,
    this.waterMl = 0,
    this.sleepMinutes = 0,
    this.quantityUnit,
    this.photoName,
    this.analysis,
    this.sessionId,
    this.startedAt,
    this.endedAt,
    required this.createdAt,
    this.isUserInput = false,
    this.markedAs,
    this.targetMuscle,
    this.exercisesPerformed,
    this.workoutDurationMinutes,
  });

  final String id;
  final int slotHour;
  final DietActivityType type;
  final String label;
  final String detail;
  final int calories;
  final int waterMl;

  /// Sleep tracked by a `rest` activity, in minutes.
  final int sleepMinutes;

  /// Unit selected for a food quantity: g, mg, ml or pcs.
  final String? quantityUnit;
  final String? photoName;
  final FoodAnalysis? analysis;

  /// Unique id of the sleep/workout session this entry belongs to, when the
  /// entry was created by automatic hourly slot population.
  final String? sessionId;

  /// Actual start of the session (for sleep/workout entries created from an
  /// interval), or null for manually added entries.
  final DateTime? startedAt;

  /// Actual end of the session (for sleep/workout entries created from an
  /// interval), or null for manually added entries.
  final DateTime? endedAt;

  final DateTime createdAt;

  /// True when this food entry was manually supplied by the user (not AI-generated).
  /// Defaults to false for backward compatibility with existing records.
  final bool isUserInput;

  /// Optional user-provided source or description for what this entry is based on.
  /// Exposed in Food as "Mark this Entry as"; blank values are not saved.
  final String? markedAs;

  /// Primary muscle group targeted by a completed workout.
  final String? targetMuscle;

  /// Exercises performed in a completed workout, in the order supplied.
  final String? exercisesPerformed;

  /// Total workout duration in minutes (not the number of hourly slots).
  final int? workoutDurationMinutes;

  /// Real duration of an interval-backed entry, when both timestamps exist.
  Duration? get sessionDuration {
    final start = startedAt;
    final end = endedAt;
    if (start == null || end == null || !end.isAfter(start)) return null;
    return end.difference(start);
  }

  /// Whole minutes of [sessionDuration], or null for manual entries.
  int? get sessionMinutes => sessionDuration?.inMinutes;

  bool get belongsToSession => sessionId != null && sessionId!.isNotEmpty;

  /// Copies this entry while keeping every unspecified field unchanged.
  DietEntry copyWith({
    String? id,
    int? slotHour,
    DietActivityType? type,
    String? label,
    String? detail,
    int? calories,
    int? waterMl,
    int? sleepMinutes,
    String? quantityUnit,
    String? photoName,
    FoodAnalysis? analysis,
    String? sessionId,
    DateTime? startedAt,
    DateTime? endedAt,
    DateTime? createdAt,
    bool? isUserInput,
    String? markedAs,
    String? targetMuscle,
    String? exercisesPerformed,
    int? workoutDurationMinutes,
  }) => DietEntry(
    id: id ?? this.id,
    slotHour: slotHour ?? this.slotHour,
    type: type ?? this.type,
    label: label ?? this.label,
    detail: detail ?? this.detail,
    calories: calories ?? this.calories,
    waterMl: waterMl ?? this.waterMl,
    sleepMinutes: sleepMinutes ?? this.sleepMinutes,
    quantityUnit: quantityUnit ?? this.quantityUnit,
    photoName: photoName ?? this.photoName,
    analysis: analysis ?? this.analysis,
    sessionId: sessionId ?? this.sessionId,
    startedAt: startedAt ?? this.startedAt,
    endedAt: endedAt ?? this.endedAt,
    createdAt: createdAt ?? this.createdAt,
    isUserInput: isUserInput ?? this.isUserInput,
    markedAs: markedAs ?? this.markedAs,
    targetMuscle: targetMuscle ?? this.targetMuscle,
    exercisesPerformed: exercisesPerformed ?? this.exercisesPerformed,
    workoutDurationMinutes:
        workoutDurationMinutes ?? this.workoutDurationMinutes,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'slotHour': slotHour,
    'type': type.name,
    'label': label,
    'detail': detail,
    'calories': calories,
    'waterMl': waterMl,
    'sleepMinutes': sleepMinutes,
    if (quantityUnit != null) 'quantityUnit': quantityUnit,
    if (photoName != null) 'photoName': photoName,
    if (analysis != null) 'analysis': analysis!.toJson(),
    if (sessionId != null) 'sessionId': sessionId,
    if (startedAt != null) 'startedAt': startedAt!.toIso8601String(),
    if (endedAt != null) 'endedAt': endedAt!.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'isUserInput': isUserInput,
    if (markedAs != null) 'markedAs': markedAs,
    if (targetMuscle != null) 'targetMuscle': targetMuscle,
    if (exercisesPerformed != null) 'exercisesPerformed': exercisesPerformed,
    if (workoutDurationMinutes != null)
      'workoutDurationMinutes': workoutDurationMinutes,
  };

  factory DietEntry.fromJson(Map<String, dynamic> json) => DietEntry(
    id: (json['id'] as String?) ?? '',
    slotHour: (json['slotHour'] as num?)?.toInt() ?? 0,
    type: DietActivityType.values.firstWhere(
      (value) => value.name == json['type'],
      orElse: () => DietActivityType.food,
    ),
    label: (json['label'] as String?) ?? '',
    detail: (json['detail'] as String?) ?? '',
    calories: (json['calories'] as num?)?.toInt() ?? 0,
    waterMl: (json['waterMl'] as num?)?.toInt() ?? 0,
    sleepMinutes: (json['sleepMinutes'] as num?)?.toInt() ?? 0,
    quantityUnit: json['quantityUnit'] as String?,
    photoName: json['photoName'] as String?,
    analysis: (json['analysis'] as Map<String, dynamic>?) == null
        ? null
        : FoodAnalysis.fromJson(json['analysis'] as Map<String, dynamic>),
    sessionId: json['sessionId'] as String?,
    startedAt: DateTime.tryParse((json['startedAt'] as String?) ?? ''),
    endedAt: DateTime.tryParse((json['endedAt'] as String?) ?? ''),
    createdAt:
        DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
        DateTime.now(),
    isUserInput: json['isUserInput'] as bool? ?? false,
    markedAs: json['markedAs'] as String?,
    targetMuscle: json['targetMuscle'] as String?,
    exercisesPerformed: json['exercisesPerformed'] as String?,
    workoutDurationMinutes: (json['workoutDurationMinutes'] as num?)?.toInt(),
  );
}

/// Immutable per-day plan: goals plus every saved activity.
class DietDay {
  const DietDay({
    this.calorieGoal = kDefaultDailyCalorieGoal,
    this.waterGoalMl = kDefaultDailyWaterGoalMl,
    this.restGoalMinutes = kDefaultDailyRestGoalMinutes,
    this.entries = const [],
  });

  final int calorieGoal;
  final int waterGoalMl;

  /// Daily sleep/rest target in minutes. Editable alongside the other goals.
  final int restGoalMinutes;
  final List<DietEntry> entries;

  int get caloriesConsumed =>
      entries.fold(0, (sum, entry) => sum + entry.calories);

  int get waterConsumedMl =>
      entries.fold(0, (sum, entry) => sum + entry.waterMl);

  int get sleepMinutes =>
      entries.fold(0, (sum, entry) => sum + entry.sleepMinutes);

  int get caloriesRemaining => calorieGoal - caloriesConsumed;

  int get waterRemainingMl => waterGoalMl - waterConsumedMl;

  int get sleepRemainingMinutes => restGoalMinutes - sleepMinutes;

  /// 0-1 fraction of the calorie goal reached today.
  double get calorieProgress => calorieGoal > 0
      ? (caloriesConsumed / calorieGoal).clamp(0.0, 1.0).toDouble()
      : 0;

  /// 0-1 fraction of the water goal reached today.
  double get waterProgress => waterGoalMl > 0
      ? (waterConsumedMl / waterGoalMl).clamp(0.0, 1.0).toDouble()
      : 0;

  double get restProgress => restGoalMinutes > 0
      ? (sleepMinutes / restGoalMinutes).clamp(0.0, 1.0).toDouble()
      : 0;

  /// A day is "on track" (green) once any goal reaches at least 50%.
  bool get isGoalHalfMet =>
      calorieProgress >= 0.5 || waterProgress >= 0.5 || restProgress >= 0.5;

  bool get isUsingDefaultGoals =>
      calorieGoal == kDefaultDailyCalorieGoal &&
      waterGoalMl == kDefaultDailyWaterGoalMl &&
      restGoalMinutes == kDefaultDailyRestGoalMinutes;

  List<DietEntry> entriesForSlot(int hour) =>
      entries.where((entry) => entry.slotHour == hour).toList();

  /// Entries belonging to one sleep/workout session id.
  List<DietEntry> entriesForSession(String sessionId) =>
      entries.where((entry) => entry.sessionId == sessionId).toList();

  Map<String, dynamic> toJson() => {
    'calorieGoal': calorieGoal,
    'waterGoalMl': waterGoalMl,
    'restGoalMinutes': restGoalMinutes,
    'entries': entries.map((entry) => entry.toJson()).toList(),
  };

  factory DietDay.fromJson(Map<String, dynamic> json) => DietDay(
    calorieGoal:
        (json['calorieGoal'] as num?)?.toInt() ?? kDefaultDailyCalorieGoal,
    waterGoalMl:
        (json['waterGoalMl'] as num?)?.toInt() ?? kDefaultDailyWaterGoalMl,
    restGoalMinutes:
        (json['restGoalMinutes'] as num?)?.toInt() ??
        kDefaultDailyRestGoalMinutes,
    entries:
        (json['entries'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(DietEntry.fromJson)
            .toList() ??
        const <DietEntry>[],
  );
}

/// Formats a one-hour slot as `09:00 - 10:00`.
String slotLabel(int hour) {
  final start = hour.toString().padLeft(2, '0');
  final end = ((hour + 1) % 24).toString().padLeft(2, '0');
  return '$start:00 - $end:00';
}

/// Human-readable label for a diet activity type.
///
/// Exported data and agent-readable text list entries with this label instead
/// of the raw enum name (e.g. `rest`), so no string code is shown under each
/// entry.
String dietActivityTypeLabel(DietActivityType type) => switch (type) {
      DietActivityType.food => 'Food',
      DietActivityType.water => 'Water',
      DietActivityType.rest => 'Sleep',
      DietActivityType.workout => 'Workout',
    };

/// Editable targets for one calendar week (Monday - Sunday).
class DietWeekGoals {
  const DietWeekGoals({
    this.calorieGoal = kDefaultWeeklyCalorieGoal,
    this.waterGoalMl = kDefaultWeeklyWaterGoalMl,
    this.restGoalMinutes = kDefaultWeeklyRestGoalMinutes,
  });

  final int calorieGoal;
  final int waterGoalMl;

  /// Weekly sleep/rest target in minutes. Editable with the other goals.
  final int restGoalMinutes;

  bool get isUsingDefaultGoals =>
      calorieGoal == kDefaultWeeklyCalorieGoal &&
      waterGoalMl == kDefaultWeeklyWaterGoalMl &&
      restGoalMinutes == kDefaultWeeklyRestGoalMinutes;

  DietWeekGoals copyWith({
    int? calorieGoal,
    int? waterGoalMl,
    int? restGoalMinutes,
  }) => DietWeekGoals(
    calorieGoal: calorieGoal ?? this.calorieGoal,
    waterGoalMl: waterGoalMl ?? this.waterGoalMl,
    restGoalMinutes: restGoalMinutes ?? this.restGoalMinutes,
  );

  Map<String, dynamic> toJson() => {
    'calorieGoal': calorieGoal,
    'waterGoalMl': waterGoalMl,
    'restGoalMinutes': restGoalMinutes,
  };

  factory DietWeekGoals.fromJson(Map<String, dynamic> json) => DietWeekGoals(
    calorieGoal:
        (json['calorieGoal'] as num?)?.toInt() ?? kDefaultWeeklyCalorieGoal,
    waterGoalMl:
        (json['waterGoalMl'] as num?)?.toInt() ?? kDefaultWeeklyWaterGoalMl,
    restGoalMinutes:
        (json['restGoalMinutes'] as num?)?.toInt() ??
        kDefaultWeeklyRestGoalMinutes,
  );
}

/// One day as it appears in the diet summary/export.
class DietSummaryDay {
  const DietSummaryDay({
    required this.date,
    required this.calorieGoal,
    required this.waterGoalMl,
    this.restGoalMinutes = kDefaultDailyRestGoalMinutes,
    required this.caloriesConsumed,
    required this.waterConsumedMl,
    required this.sleepMinutes,
    required this.activityCount,
  });

  factory DietSummaryDay.fromDietDay(DateTime date, DietDay day) =>
      DietSummaryDay(
        date: date,
        calorieGoal: day.calorieGoal,
        waterGoalMl: day.waterGoalMl,
        restGoalMinutes: day.restGoalMinutes,
        caloriesConsumed: day.caloriesConsumed,
        waterConsumedMl: day.waterConsumedMl,
        sleepMinutes: day.sleepMinutes,
        activityCount: day.entries.length,
      );

  final DateTime date;
  final int calorieGoal;
  final int waterGoalMl;
  final int restGoalMinutes;
  final int caloriesConsumed;
  final int waterConsumedMl;
  final int sleepMinutes;
  final int activityCount;

  bool get isGoalHalfMet =>
      (calorieGoal > 0 && caloriesConsumed >= calorieGoal / 2) ||
      (waterGoalMl > 0 && waterConsumedMl >= waterGoalMl / 2) ||
      (restGoalMinutes > 0 && sleepMinutes >= restGoalMinutes / 2);
}

/// One saved activity as it appears in the diet summary/export.
class DietSummaryEntry {
  const DietSummaryEntry({required this.date, required this.entry});

  final DateTime date;
  final DietEntry entry;
}

/// One saved activity as it appears in the diet summary/export.
class DietSummary {
  const DietSummary({
    required this.generatedAt,
    required this.scope,
    required this.weekCalorieGoal,
    required this.weekWaterGoalMl,
    this.weekRestGoalMinutes = kDefaultWeeklyRestGoalMinutes,
    required this.days,
    required this.entries,
  });

  final DateTime generatedAt;
  final String scope;
  final int weekCalorieGoal;
  final int weekWaterGoalMl;
  final int weekRestGoalMinutes;
  final List<DietSummaryDay> days;
  final List<DietSummaryEntry> entries;

  int get totalCalories =>
      days.fold(0, (sum, day) => sum + day.caloriesConsumed);
  int get totalWaterMl => days.fold(0, (sum, day) => sum + day.waterConsumedMl);
  int get totalSleepMinutes =>
      days.fold(0, (sum, day) => sum + day.sleepMinutes);
  int get totalActivities =>
      days.fold(0, (sum, day) => sum + day.activityCount);
  int get foodCount =>
      entries.where((item) => item.entry.type == DietActivityType.food).length;
  int get waterCount =>
      entries.where((item) => item.entry.type == DietActivityType.water).length;
  int get restCount =>
      entries.where((item) => item.entry.type == DietActivityType.rest).length;
  int get workoutCount => entries
      .where((item) => item.entry.type == DietActivityType.workout)
      .length;
  int get daysGoalMet => days.where((day) => day.isGoalHalfMet).length;
}
