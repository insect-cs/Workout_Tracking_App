import 'workout_models.dart';

/// Which type of plan the user asked for.
enum PlanScope { week, day }

/// Mode used to generate a [GeneratedPlan], persisted in JSON as ``'api'`` or ``'local'``.
enum GeneratedBy { api, local;

  static GeneratedBy fromJsonString(String value) =>
      value == 'api' ? GeneratedBy.api : GeneratedBy.local;
}

extension GeneratedByString on GeneratedBy {
  String toJsonString() => name;
}

extension PlanScopeExtension on PlanScope {
  bool get isWeekly => this == PlanScope.week;
}

/// All of the inputs collected on the Plan form.
class PlanDetails {
  final String goal;
  final String experienceLevel;
  final String equipment;
  final int daysPerWeek;
  final List<String> exerciseTypes;
  final String exerciseCombination;

  /// For a single-day plan this is the selected day (e.g. "Day 1"), which is
  /// the default. Weekly plans leave it null.
  final String? dayLabel;
  final GeneratedBy generatedBy;

  const PlanDetails({
    required this.goal,
    required this.experienceLevel,
    required this.equipment,
    required this.daysPerWeek,
    required this.exerciseTypes,
    required this.exerciseCombination,
    this.dayLabel,
    this.generatedBy = GeneratedBy.api,
  });

  List<String> get combinationParts => exerciseCombination
      .split('+')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();

  Map<String, dynamic> toJson() => {
        'goal': goal,
        'experienceLevel': experienceLevel,
        'equipment': equipment,
        'daysPerWeek': daysPerWeek,
        'exerciseTypes': exerciseTypes,
        'exerciseCombination': exerciseCombination,
        if (dayLabel != null) 'dayLabel': dayLabel,
        'generatedBy': generatedBy.toJsonString(),
      };

  factory PlanDetails.fromJson(Map<String, dynamic> json) => PlanDetails(
        goal: (json['goal'] as String?) ?? '',
        experienceLevel: (json['experienceLevel'] as String?) ?? '',
        equipment: (json['equipment'] as String?) ?? '',
        daysPerWeek: (json['daysPerWeek'] as num?)?.toInt() ?? 1,
        exerciseTypes:
            (json['exerciseTypes'] as List<dynamic>?)
                ?.map((value) => value.toString())
                .toList() ??
            const <String>[],
        exerciseCombination: (json['exerciseCombination'] as String?) ?? '',
        dayLabel: json['dayLabel'] as String?,
        generatedBy: json['generatedBy'] != null
            ? GeneratedBy.fromJsonString(json['generatedBy'] as String)
            : GeneratedBy.api,
      );
}

/// One immutable day inside a [GeneratedPlan].
class PlanDay {
  final String label;
  final String workoutName;
  final String focus;
  final String note;
  final List<ExerciseModel> exercises;

  const PlanDay({
    required this.label,
    required this.workoutName,
    required this.focus,
    required this.exercises,
    this.note = '',
  });

  PlanDay copyWith({
    String? label,
    String? workoutName,
    String? focus,
    String? note,
    List<ExerciseModel>? exercises,
  }) {
    return PlanDay(
      label: label ?? this.label,
      workoutName: workoutName ?? this.workoutName,
      focus: focus ?? this.focus,
      note: note ?? this.note,
      exercises: exercises ?? this.exercises,
    );
  }

  Map<String, dynamic> toJson() => {
        'label': label,
        'workoutName': workoutName,
        'focus': focus,
        'note': note,
        'exercises': exercises.map((e) => e.toJson()).toList(),
      };

  factory PlanDay.fromJson(Map<String, dynamic> json) => PlanDay(
        label: (json['label'] as String?) ?? '',
        workoutName: (json['workoutName'] as String?) ?? 'Workout',
        focus: (json['focus'] as String?) ?? '',
        note: (json['note'] as String?) ?? '',
        exercises:
            (json['exercises'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(ExerciseModel.fromJson)
                .toList() ??
            const <ExerciseModel>[],
      );
}

/// A complete training plan: scope, metadata and the ordered day list.
class GeneratedPlan {
  final String id;
  final PlanScope scope;
  final String title;
  final String overview;
  final PlanDetails details;
  final List<PlanDay> days;
  final DateTime createdAt;

  /// Whether this plan covers a full training week or a single day.
  bool get isWeekly => scope == PlanScope.week;

  const GeneratedPlan({
    required this.id,
    required this.scope,
    required this.title,
    required this.overview,
    required this.details,
    required this.days,
    required this.createdAt,
  });

  GeneratedPlan copyWith({
    String? id,
    PlanScope? scope,
    String? title,
    String? overview,
    PlanDetails? details,
    List<PlanDay>? days,
    DateTime? createdAt,
  }) {
    return GeneratedPlan(
      id: id ?? this.id,
      scope: scope ?? this.scope,
      title: title ?? this.title,
      overview: overview ?? this.overview,
      details: details ?? this.details,
      days: days ?? this.days,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'scope': scope.name,
        'title': title,
        'overview': overview,
        'details': details.toJson(),
        'days': days.map((d) => d.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory GeneratedPlan.fromJson(Map<String, dynamic> json) => GeneratedPlan(
        id: (json['id'] as String?) ?? '',
        scope: PlanScope.values.firstWhere(
          (s) => s.name == json['scope'],
          orElse: () => PlanScope.week,
        ),
        title: (json['title'] as String?) ?? '',
        overview: (json['overview'] as String?) ?? '',
        details: PlanDetails.fromJson(
          (json['details'] as Map<String, dynamic>?) ?? const {},
        ),
        days:
            (json['days'] as List<dynamic>?)
                ?.whereType<Map<String, dynamic>>()
                .map(PlanDay.fromJson)
                .toList() ??
            const <PlanDay>[],
        createdAt:
            DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
                DateTime.now(),
      );
}

/// A plan explicitly saved from the Plan result view.
class SavedPlanEntry {
  final String id;
  final GeneratedPlan plan;
  final DateTime savedAt;

  const SavedPlanEntry({
    required this.id,
    required this.plan,
    required this.savedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'plan': plan.toJson(),
        'savedAt': savedAt.toIso8601String(),
      };

  factory SavedPlanEntry.fromJson(Map<String, dynamic> json) => SavedPlanEntry(
        id: (json['id'] as String?) ?? '',
        plan: GeneratedPlan.fromJson(
          (json['plan'] as Map<String, dynamic>?) ?? const {},
        ),
        savedAt:
            DateTime.tryParse((json['savedAt'] as String?) ?? '') ??
                DateTime.now(),
      );
}
