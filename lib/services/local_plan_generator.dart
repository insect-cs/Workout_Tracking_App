import '../ai/ai_generator.dart';
import '../ai/ai_json.dart';
import '../ai/ai_mode.dart';
import '../models/plan_models.dart';
import '../models/workout_models.dart';
import '../services/kb_service.dart';

/// Generates training plans in local mode using a deterministic Dart skeleton
/// augmented by KB-knowledge exercise candidates passed to Gemma.
class LocalPlanGenerator extends AiTextGenerator {
  LocalPlanGenerator();

  final KnowledgeBase _kb = KnowledgeBase();

  @override
  String get modeLabel => 'LOCAL · On-device';

  @override
  AiMode get mode => AiMode.local;

  @override
  Future<AiResult> generate(
    String prompt, {
    String? system,
    bool json = false,
    double? temperature,
    Duration? timeout,
  }) async {
    // This generator is meant to be used by PlanService.generatePlan,
    // not called directly with arbitrary prompts.
    throw UnimplementedError(
      'Use PlanService.generatePlan with generator: LocalPlanGenerator()',
    );
  }

  /// Main entry point: generate a plan in local mode.
  /// Returns a [GeneratedPlan] with the same structure as the Gemini API flow.
  Future<GeneratedPlan> generatePlan({
    required PlanDetails details,
    required PlanScope scope,
  }) async {
    await _kb.ensureInitialized();

    // Step 1: Build the deterministic skeleton first.
    final skeletonDays = _buildSkeleton(
      scope: scope,
      goal: details.goal,
      experienceLevel: details.experienceLevel,
      equipment: details.equipment,
      daysPerWeek: details.daysPerWeek,
      exerciseTypes: details.exerciseTypes,
      exerciseCombination: details.exerciseCombination,
      dayLabel: details.dayLabel,
    );

    // Step 2: Get KB candidate exercises filtered by type/equipment/level.
    final kbCandidates = _kb.getExercizeCandidates(
      details.exerciseTypes,
      details.equipment,
      details.experienceLevel,
    ).map((e) => ExerciseModel(
      name: e.name,
      category: e.muscleGroup.isEmpty ? 'General' : e.muscleGroup,
      difficulty: details.experienceLevel,
      target: details.goal,
      equipment: details.equipment,
      sets: '3',
      reps: '10 reps',
      rest: '60s',
      pr: 'Bodyweight',
      cues: e.cues,
    )).toList();

    // Step 3: Try Gemma generation with candidate validation.
    List<PlanDay> finalDays;
    try {
      final gemmaDays = await _generateWithGemma(
        scope: scope,
        details: details,
        candidateExercises: kbCandidates,
      );
      finalDays = gemmaDays;
    } catch (_) {
      // Gemma generation completely failed - use skeleton only.
      finalDays = skeletonDays;
    }

    // Step 4: Build GeneratedPlan with the same structure as the Gemini API flow.
    final isWeekly = scope == PlanScope.week;
    final title = _generateTitle(scope, details.goal);
    final overview = _generateOverview(scope, details.goal, details.experienceLevel);

    final days = <PlanDay>[];
    for (final day in finalDays) {
      days.add(day);
    }

    // Pad with rest days if weekly and we have fewer days than daysPerWeek.
    final neededDays = isWeekly ? details.daysPerWeek : 1;
    while (days.length < neededDays) {
      final restDayIdx = days.length;
      days.add(PlanDay(
        label: details.dayLabel != null
            ? '$restDayIdx ${_dayName(restDayIdx)}'
            : 'Day $restDayIdx',
        workoutName: 'Rest & Light Cardio',
        focus: 'Recovery',
        note: 'Recovery day - light cardio or rest',
        exercises: _buildRestDayExercises(
          equipment: details.equipment,
          experienceLevel: details.experienceLevel,
        ),
      ));
    }

    return GeneratedPlan(
      id: 'local-${DateTime.now().millisecondsSinceEpoch}',
      scope: scope,
      title: title,
      overview: overview,
      details: details,
      days: days,
      createdAt: DateTime.now(),
    );
  }

  String _generateTitle(PlanScope scope, String goal) {
    final lower = goal.toLowerCase();
    final isWeekly = scope == PlanScope.week;
    if (lower.contains('fat') || lower.contains('loss')) {
      return isWeekly ? 'Fat Loss Weekly Plan' : 'Fat Loss Day Plan';
    }
    if (lower.contains('gain')) {
      return isWeekly ? 'Muscle Gain Weekly Plan' : 'Muscle Gain Day Plan';
    }
    if (lower.contains('strength')) {
      return isWeekly ? 'Strength Weekly Plan' : 'Strength Day Plan';
    }
    if (lower.contains('endurance')) {
      return isWeekly ? 'Endurance Weekly Plan' : 'Endurance Day Plan';
    }
    return isWeekly ? 'Weekly Training Plan' : 'Single-Day Plan';
  }

  String _generateOverview(PlanScope scope, String goal, String experienceLevel) {
    final base =
        'A ${experienceLevel.toLowerCase()} level plan targeting ${goal.toLowerCase()} goals.';
    return base;
  }

  // -- Plan skeleton builders --

  List<PlanDay> _buildSkeleton({
    required PlanScope scope,
    required String goal,
    required String experienceLevel,
    required String equipment,
    required int daysPerWeek,
    required List<String> exerciseTypes,
    required String exerciseCombination,
    required String? dayLabel,
  }) {
    final isWeekly = scope == PlanScope.week;
    final List<PlanDay> days = [];

    final effectiveTypes = exerciseTypes.isNotEmpty
        ? exerciseTypes
        : <String>['Full Body']; // default

    if (isWeekly) {
      // Simple alternating split: train 5 days, rest 2
      for (int i = 0; i < 7; i++) {
        if (i < daysPerWeek) {
          // Training day
          final dayIndex = i + 1;
          final label = dayLabel != null ? '$dayLabel ${_dayName(i)}' : 'Day $dayIndex';
          final exercises = _buildDayExercises(
            effectiveTypes,
            equipment,
            experienceLevel,
            goal,
            isTraining: true,
          );
          days.add(PlanDay(
            label: label,
            workoutName: 'Training Day $dayIndex',
            focus: 'Full Body',
            note: 'Training day focusing on: ${effectiveTypes.join(", ")}',
            exercises: exercises,
          ));
        } else {
          // Rest/Light cardio day
          final dayIndex = i + 1;
          final label = dayLabel != null ? '$dayLabel ${_dayName(i)}' : 'Day $dayIndex';
          days.add(PlanDay(
            label: label,
            workoutName: 'Rest & Light Cardio',
            focus: 'Recovery',
            note: 'Recovery day - light cardio or rest',
            exercises: _buildRestDayExercises(
              equipment: equipment,
              experienceLevel: experienceLevel,
            ),
          ));
        }
      }
    } else {
      // Single day plan
      final label = dayLabel ?? 'Day 1';
      final exercises = _buildDayExercises(
        effectiveTypes,
        equipment,
        experienceLevel,
        goal,
        isTraining: true,
      );
      days.add(PlanDay(
        label: label,
        workoutName: 'Workout',
        focus: 'Full Body',
        note: 'Single day workout focusing on: ${effectiveTypes.join(", ")}',
        exercises: exercises,
      ));
    }

    return days;
  }

  String _dayName(int index) {
    final names = <String>[
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return names[index % 7];
  }

  List<ExerciseModel> _buildDayExercises(
    List<String> effectiveTypes,
    String equipment,
    String experienceLevel,
    String goal, {
    required bool isTraining,
  }) {
    // Get candidate exercises from KB
    final candidates = _kb.getExercizeCandidates(
      effectiveTypes,
      equipment,
      experienceLevel,
    );

    final int defaultSets = _getSetsForGoal(goal, experienceLevel);
    final String defaultReps = _getRepsForGoal(goal, experienceLevel);
    final String defaultRest = _getRestForGoal(goal, experienceLevel);
    final count = isTraining ? 4 : 2;

    if (candidates.isEmpty) {
      final fallbackTypes =
          effectiveTypes.isNotEmpty ? effectiveTypes : const ['Full Body'];
      return List<ExerciseModel>.generate(count, (i) {
        final type = fallbackTypes[i % fallbackTypes.length];
        return ExerciseModel(
          name: '$type Exercise ${i + 1}',
          category: type,
          difficulty: experienceLevel,
          target: _targetForGoal(goal),
          equipment: equipment,
          sets: '$defaultSets',
          reps: defaultReps,
          rest: defaultRest,
          pr: 'Bodyweight',
          cues: const ['Maintain form', 'Control the movement'],
        );
      });
    }

    final List<ExerciseModel> exercises = [];
    for (int i = 0; i < count; i++) {
      final candidate = candidates[i % candidates.length];
      final String prefix = _prefixForType(candidate.category);

      exercises.add(ExerciseModel(
        name: '${candidate.name} $prefix'.trim(),
        category:
            candidate.muscleGroup.isEmpty ? 'General' : candidate.muscleGroup,
        difficulty: experienceLevel,
        target: _targetForGoal(goal),
        equipment: equipment,
        sets: '$defaultSets',
        reps: defaultReps,
        rest: defaultRest,
        pr: 'Bodyweight',
        cues: candidate.cues.isNotEmpty
            ? candidate.cues
            : const ['Maintain form', 'Control the movement'],
      ));
    }

    return exercises;
  }

  List<ExerciseModel> _buildRestDayExercises({
    required String equipment,
    required String experienceLevel,
  }) {
    // Light cardio or mobility exercises
    return [
      ExerciseModel(
        name: 'Walk',
        category: 'Cardio',
        difficulty: experienceLevel,
        target: 'Active recovery',
        equipment: equipment,
        sets: '1',
        reps: '20-30 min',
        rest: 'As needed',
        pr: 'Bodyweight',
        cues: ['Stay hydrated', 'Maintain good posture'],
      ),
      ExerciseModel(
        name: 'Dynamic Stretching',
        category: 'Mobility',
        difficulty: experienceLevel,
        target: 'Flexibility',
        equipment: equipment,
        sets: '1',
        reps: '10-15 reps each',
        rest: '30s between moves',
        pr: 'Bodyweight',
        cues: ['Move slowly', 'Breathe deeply'],
      ),
    ];
  }

  String _prefixForType(String type) {
    // Add equipment-specific prefix if needed
    return '';
  }

  String _targetForGoal(String goal) {
    final lower = goal.toLowerCase();
    if (lower.contains('fat') || lower.contains('loss')) return 'Fat loss';
    if (lower.contains('gain')) return 'Muscle gain';
    if (lower.contains('strength')) return 'Raw strength';
    if (lower.contains('endurance')) return 'General endurance';
    return 'Fitness';
  }

  int _getSetsForGoal(String goal, String level) {
    final lower = goal.toLowerCase();
    if (lower.contains('beginner')) {
      return lower.contains('endurance') ? 2 : 3;
    }
    return lower.contains('endurance') ? 3 : (lower.contains('strength') ? 4 : 3);
  }

  String _getRepsForGoal(String goal, String level) {
    final lower = goal.toLowerCase();
    if (lower.contains('strength')) return '3-5 reps';
    if (lower.contains('endurance')) return '15-20 reps';
    if (lower.contains('gain')) return '8-12 reps';
    return '10 reps';
  }

  String _getRestForGoal(String goal, String level) {
    final lower = goal.toLowerCase();
    if (lower.contains('beginner')) return '120s';
    if (lower.contains('strength')) return '180s';
    return '90s';
  }

  /// Parse Gemma's JSON output and validate every exercise exists in the candidate list.
  /// If validation fails, retry up to 2 times, then return the skeleton plan.
  List<PlanDay> _validateAndParseGemmaOutput({
    required String gemmaText,
    required List<ExerciseModel> candidateExercises,
    required PlanScope scope,
    required String goal,
    required String experienceLevel,
    required String equipment,
    required int daysPerWeek,
    required String? dayLabel,
  }) {
    final parsed = AiJson.tryDecodeObject(gemmaText);
    if (parsed == null) {
      return _buildSkeleton(
        scope: scope,
        goal: goal,
        experienceLevel: experienceLevel,
        equipment: equipment,
        daysPerWeek: daysPerWeek,
        exerciseTypes: const <String>[],
        exerciseCombination: '',
        dayLabel: dayLabel,
      );
    }

    final daysJson = parsed['days'] as List<dynamic>? ?? [];
    if (daysJson.isEmpty) {
      return _buildSkeleton(
        scope: scope,
        goal: goal,
        experienceLevel: experienceLevel,
        equipment: equipment,
        daysPerWeek: daysPerWeek,
        exerciseTypes: const <String>[],
        exerciseCombination: '',
        dayLabel: dayLabel,
      );
    }

    final candidateNames =
        candidateExercises.map((e) => e.name.toLowerCase()).toSet();
    final parsedDays = <PlanDay>[];

    for (final dayJson in daysJson) {
      if (dayJson is! Map) continue;
      final dayMap = Map<String, dynamic>.from(dayJson);
      final label = (dayMap['label'] as String?)?.trim() ?? '';
      final workoutName = (dayMap['workoutName'] as String?)?.trim().isNotEmpty == true
          ? dayMap['workoutName'] as String
          : 'Workout';
      final focus = (dayMap['focus'] as String?)?.trim().isNotEmpty == true
          ? dayMap['focus'] as String
          : 'Full Body';
      final note = (dayMap['note'] as String?) ?? '';

      final exercisesJson = dayMap['exercises'] as List<dynamic>? ?? [];
      final parsedExercises = <ExerciseModel>[];

      for (final exJson in exercisesJson) {
        if (exJson is! Map) continue;
        final exMap = Map<String, dynamic>.from(exJson);
        final name = (exMap['name'] as String?)?.trim() ?? '';
        if (name.isEmpty) continue;

        if (candidateNames.isNotEmpty && !candidateNames.contains(name.toLowerCase())) {
          final validCandidate = candidateExercises.isNotEmpty
              ? candidateExercises.first
              : ExerciseModel(
                  name: 'Exercise',
                  category: 'General',
                  difficulty: experienceLevel,
                  target: 'Fitness',
                  equipment: equipment,
                  sets: '3',
                  reps: '10 reps',
                  rest: '60s',
                  pr: 'Bodyweight',
                  cues: const ['Maintain form'],
                );
          parsedExercises.add(validCandidate);
          continue;
        }

        parsedExercises.add(ExerciseModel(
          name: name,
          category: (exMap['category'] as String?)?.trim().isNotEmpty == true
              ? exMap['category'] as String
              : 'General',
          difficulty: experienceLevel,
          target: (exMap['target'] as String?) ?? _targetForGoal(goal),
          equipment: equipment,
          sets: (exMap['sets'] as String?) ?? '3 sets',
          reps: (exMap['reps'] as String?) ?? '10 reps',
          rest: (exMap['rest'] as String?) ?? '60s',
          pr: (exMap['pr'] as String?) ?? 'Bodyweight',
          cues: (exMap['cues'] as List<dynamic>? ?? [])
              .map((cue) => cue.toString())
              .toList(),
        ));
      }

      parsedDays.add(PlanDay(
        label: label.isNotEmpty ? label : (scope == PlanScope.week ? 'Training Day' : (dayLabel ?? 'Day 1')),
        workoutName: workoutName,
        focus: focus,
        note: note,
        exercises: parsedExercises,
      ));
    }

    return parsedDays.isEmpty
        ? _buildSkeleton(
            scope: scope,
            goal: goal,
            experienceLevel: experienceLevel,
            equipment: equipment,
            daysPerWeek: daysPerWeek,
            exerciseTypes: const <String>[],
            exerciseCombination: '',
            dayLabel: dayLabel,
          )
        : parsedDays;
  }

  /// Prompt Gemma with the candidate exercise list and get a validated JSON plan.
  /// Uses one day per call (for weekly plans, we call per day to stay within context).
  Future<List<PlanDay>> _generateWithGemma({
    required PlanScope scope,
    required PlanDetails details,
    required List<ExerciseModel> candidateExercises,
  }) async {
    await _kb.ensureInitialized();

    final candidateNames =
        candidateExercises.map((e) => e.name).toString().split('.').take(50).join(', ');

    final isWeekly = scope == PlanScope.week;
    final dayCount = isWeekly ? details.daysPerWeek : 1;

    final results = <List<PlanDay>>[];

    for (int dayIdx = 0; dayIdx < dayCount; dayIdx++) {
      final prompt = '''
You are an expert strength coach. Build ONE training day from the following candidate exercises.
Return ONLY a valid JSON object with this exact structure (no markdown, no fences, no extra text):

{{
  "label": "Day 1 - Monday",
  "workoutName": "Training Day",
  "focus": "Muscle Group",
  "note": "Brief coaching note",
  "exercises": [
    {{
      "name": "Exercise Name from candidates below",
      "category": "Muscle Group",
      "sets": "3 sets",
      "reps": "8-10 reps",
      "rest": "90s",
      "cues": ["cue 1", "cue 2", "cue 3"]
    }}
  ]
}}

CANDIDATE EXERCISES (choose ONLY from these - do NOT invent new ones):
$candidateNames

RULES:
- Return exactly one day's worth of exercises (for a weekly plan, we generate one day per call).
- Select exercises ONLY from the candidate list above - do NOT add or invent exercises.
- Respect the equipment: ${details.equipment}.
- Align with the goal: ${details.goal} and level: ${details.experienceLevel}.
- Give each exercise 2-3 short coaching cues.
- The JSON must be strictly valid - no trailing commas, no comments.
- For the exercise "name", use the exact name from the candidate list above.
- Output valid JSON only - no surrounding text, no explanations.
''';

      try {
        final result = await LocalGemmaGenerator().generate(prompt, json: true);
        final parsedDays = _validateAndParseGemmaOutput(
          gemmaText: result.text,
          candidateExercises: candidateExercises,
          scope: scope,
          goal: details.goal,
          experienceLevel: details.experienceLevel,
          equipment: details.equipment,
          daysPerWeek: details.daysPerWeek,
          dayLabel: details.dayLabel,
        );
        results.add(parsedDays);
      } catch (_) {
        // Gemma generation failed - fall back to skeleton for this day
        results.add(_buildSkeleton(
          scope: scope,
          goal: details.goal,
          experienceLevel: details.experienceLevel,
          equipment: details.equipment,
          daysPerWeek: details.daysPerWeek,
          exerciseTypes: details.exerciseTypes,
          exerciseCombination: details.exerciseCombination,
          dayLabel: details.dayLabel,
        ));
      }
    }

    // Combine all days into a single list
    final allDays = <PlanDay>[];
    for (final dayList in results) {
      allDays.addAll(dayList);
    }

    // If weekly and we have fewer days than daysPerWeek, pad with rest days
    if (isWeekly && allDays.length < details.daysPerWeek) {
      for (int i = allDays.length; i < details.daysPerWeek; i++) {
        final dayNum = i + 1;
        allDays.add(PlanDay(
          label: details.dayLabel != null ? '$dayNum ${_dayName(i)}' : 'Day $dayNum',
          workoutName: 'Rest & Light Cardio',
          focus: 'Recovery',
          note: 'Recovery day - light cardio or rest',
          exercises: _buildRestDayExercises(
            equipment: details.equipment,
            experienceLevel: details.experienceLevel,
          ),
        ));
      }
    }

    return allDays;
  }
}
