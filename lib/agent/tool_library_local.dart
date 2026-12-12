import '../models/calories_models.dart';
import '../models/diet_models.dart';
import '../models/workout_models.dart';
import '../services/kb_service.dart';
import '../services/nutrient_analysis.dart';
import '../state/diet_state.dart';
import '../state/workout_state.dart';
import 'agent_tool.dart';
import 'tool_source.dart';

class _ArgError implements Exception {
  const _ArgError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Device-only tools. Every one of these works with no network connection and
/// reads through the same state objects the UI uses — never raw Hive writes.
class LocalToolLibrary {
  LocalToolLibrary({
    WorkoutState? workouts,
    DietState? diet,
    KnowledgeBase? knowledgeBase,
    DateTime Function()? now,
  }) : _workouts = workouts ?? WorkoutState.instance,
       _diet = diet ?? DietState.instance,
       _kb = knowledgeBase ?? KnowledgeBase.instance,
       _now = now ?? DateTime.now;

  final WorkoutState _workouts;
  final DietState _diet;
  final KnowledgeBase _kb;
  final DateTime Function() _now;

  static const int maxItems = 20;

  List<AgentTool> get tools => <AgentTool>[
    AgentTool(
      name: 'rag_search',
      description: 'Search the bundled RAG knowledge base; returns ranked '
          'entries with scores and attribution.',
      params: const [
        ToolParam(name: 'query', type: 'string'),
        ToolParam(name: 'k', type: 'number|string', required: false),
        ToolParam(
          name: 'type',
          type: 'enum:exercise,food,formula,guideline',
          required: false,
        ),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _ragSearch(args)),
    ),
    AgentTool(
      name: 'get_workout_history',
      description: 'Read saved workouts and logged exercise sessions from '
          'device history.',
      params: const [
        ToolParam(name: 'days', type: 'number|string', required: false),
        ToolParam(name: 'limit', type: 'number|string', required: false),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _workoutHistory(args)),
    ),
    AgentTool(
      name: 'get_diet_history',
      description: 'Read food, water and rest entries from device history.',
      params: const [
        ToolParam(name: 'days', type: 'number|string', required: false),
        ToolParam(name: 'date', type: 'string', required: false),
        ToolParam(name: 'type', type: 'enum:food,water,rest', required: false),
        ToolParam(name: 'limit', type: 'number|string', required: false),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _dietHistory(args)),
    ),
    AgentTool(
      name: 'calculate_bmr',
      description: 'Compute Mifflin-St Jeor basal metabolic rate in kcal/day.',
      params: const [
        ToolParam(name: 'age', type: 'number|string'),
        ToolParam(name: 'gender', type: 'string'),
        ToolParam(name: 'height_cm', type: 'number|string'),
        ToolParam(name: 'weight_kg', type: 'number|string'),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _bmr(args)),
    ),
    AgentTool(
      name: 'calculate_tdee',
      description: 'Compute total daily energy expenditure from BMR and '
          'activity level.',
      params: const [
        ToolParam(name: 'age', type: 'number|string'),
        ToolParam(name: 'gender', type: 'string'),
        ToolParam(name: 'height_cm', type: 'number|string'),
        ToolParam(name: 'weight_kg', type: 'number|string'),
        ToolParam(name: 'activity', type: 'string'),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _tdee(args)),
    ),
    AgentTool(
      name: 'calculate_calories',
      description: 'Compute BMR, TDEE, daily/weekly calorie targets and '
          'protein/carb/fat grams for a goal.',
      params: const [
        ToolParam(name: 'age', type: 'number|string'),
        ToolParam(name: 'gender', type: 'string'),
        ToolParam(name: 'height_cm', type: 'number|string'),
        ToolParam(name: 'weight_kg', type: 'number|string'),
        ToolParam(name: 'activity', type: 'string'),
        ToolParam(
          name: 'goal',
          type: 'enum:maintenance,fat_loss,muscle_gain',
          required: false,
        ),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _calories(args)),
    ),
    AgentTool(
      name: 'calculate_protein',
      description: 'Compute daily protein grams from a calorie target and/or '
          'body weight.',
      params: const [
        ToolParam(name: 'tdee', type: 'number|string', required: false),
        ToolParam(name: 'weight_kg', type: 'number|string', required: false),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _protein(args)),
    ),
    AgentTool(
      name: 'generate_workout',
      description: 'Build a safe workout draft offline from bundled exercises '
          'and knowledge-base candidates. Does not save it.',
      params: const [
        ToolParam(name: 'muscles', type: 'array<string>'),
        ToolParam(name: 'equipment', type: 'string'),
        ToolParam(name: 'difficulty', type: 'string'),
        ToolParam(name: 'duration', type: 'string', required: false),
        ToolParam(name: 'name', type: 'string', required: false),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _generateWorkout(args)),
    ),
    AgentTool(
      name: 'validate_workout',
      description: 'Check a workout JSON object for missing fields, unsafe '
          'values and duplicates.',
      params: const [
        ToolParam(name: 'workout', type: 'object', required: false),
        ToolParam(name: 'exercises', type: 'array<object>', required: false),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _validateWorkout(args)),
    ),
    AgentTool(
      name: 'analyze_nutrition',
      description: 'Aggregate nutrients from saved food entries over a date '
          'range.',
      params: const [
        ToolParam(name: 'date', type: 'string', required: false),
        ToolParam(name: 'days', type: 'number|string', required: false),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _analyzeNutrition(args)),
    ),
    AgentTool(
      name: 'analyze_structured_data',
      description: 'Run a whitelisted aggregation (sum, average, count, min, '
          'max, group_by, sort) over JSON data without evaluating code.',
      params: const [
        ToolParam(name: 'data', type: 'array<object>'),
        ToolParam(
          name: 'operation',
          type: 'enum:sum,average,count,min,max,group_by,sort',
        ),
        ToolParam(name: 'field', type: 'string', required: false),
        ToolParam(name: 'order', type: 'enum:asc,desc', required: false),
      ],
      strictArgs: true,
      run: (args) => _guard(() => _analyzeData(args)),
    ),
  ];

  /// Executes one of this library's tools by name. Used by direct consumers
  /// and tests; the agent normally goes through [ToolDispatcher].
  Future<ToolResult> run(String name, Map<String, dynamic> args) async {
    for (final tool in tools) {
      if (tool.name == name) return tool.run(args);
    }
    return ToolResult.failure(
      'Unsupported tool "$name".',
      errorCode: 'unsupported_tool',
    );
  }

  Future<ToolResult> _guard(Future<ToolResult> Function() body) async {
    try {
      await _workouts.ensureLoaded();
      await _diet.ensureLoaded();
      return await body();
    } on _ArgError catch (error) {
      return ToolResult.failure(error.message, errorCode: 'invalid_arguments');
    } on FormatException catch (error) {
      return ToolResult.failure('Invalid data: ${error.message}',
          errorCode: 'invalid_arguments');
    } catch (error) {
      return ToolResult.failure(
        'Local tool failed: ${_clip(error.toString(), 180)}',
        errorCode: 'tool_failed',
      );
    }
  }

  Future<ToolResult> _ragSearch(Map<String, dynamic> args) async {
    final query = _string(args, 'query', max: 200);
    final k = _int(args, 'k', fallback: 5, min: 1, max: maxItems);
    final rawType = _optionalString(args, 'type', max: 30);
    KbEntryType? type;
    if (rawType != null) {
      type = KbEntryType.values.firstWhere(
        (value) => value.name == rawType.toLowerCase(),
        orElse: () => KbEntryType.exercise,
      );
    }

    await _kb.ensureInitialized();
    final results = await _kb.retrieve(
      query,
      filters: KbFilters(type: type, keyword: query),
      k: k,
    );
    final retrievedAt = _now();
    final entries = <Map<String, dynamic>>[];
    final sources = <SourceAttribution>[];
    final buffer = StringBuffer('RAG results for "$query":');
    for (final result in results) {
      final entry = result.entry;
      final text = entry.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      entries.add({
        'id': entry.id,
        'type': entry.type.name,
        'title': entry.title,
        'text': text,
        'score': double.parse(result.score.toStringAsFixed(3)),
        'updatedAt': entry.updatedAt.toIso8601String(),
      });
      sources.add(
        SourceAttribution(
          title: entry.title,
          publisher: 'Workout Tracking knowledge base',
          publishedAt: entry.updatedAt,
          retrievedAt: retrievedAt,
          summary: text,
          kind: 'knowledge_base',
        ),
      );
      buffer.writeln(
        '\n- [${entry.type.name}] ${_clip(entry.title, 80)} '
        '(score ${result.score.toStringAsFixed(2)}): '
        '${_clip(text, 260)}',
      );
    }
    if (results.isEmpty) buffer.writeln('\nNo matching knowledge entries.');

    return ToolResult.success(
      buffer.toString(),
      data: {'query': query, 'count': entries.length, 'entries': entries},
      sources: sources,
    );
  }

  Future<ToolResult> _workoutHistory(Map<String, dynamic> args) async {
    final days = _int(args, 'days', fallback: 30, min: 1, max: 3650);
    final limit = _int(args, 'limit', fallback: 10, min: 1, max: maxItems);
    final cutoff = _now().subtract(Duration(days: days));

    final workouts = _workouts.savedWorkouts.take(limit).map((workout) {
      return {
        'id': workout.id,
        'name': workout.name,
        'focus': workout.focus,
        'duration': workout.duration,
        'difficulty': workout.difficulty,
        'date': workout.date,
        'exerciseCount': workout.exercises.length,
      };
    }).toList();

    final logs = _workouts.exerciseLogs
        .where((log) => !log.timestamp.isBefore(cutoff))
        .take(limit)
        .map((log) {
      return {
        'id': log.id,
        'exercise': log.exerciseName,
        'category': log.category,
        'timestamp': log.timestamp.toIso8601String(),
        'sets': log.sets.length,
        'topWeightKg': log.sets.isEmpty
            ? 0
            : log.sets.map((set) => set.weight).reduce((a, b) => a > b ? a : b),
        'notes': log.notes,
      };
    }).toList();

    final data = {
      'days': days,
      'workouts': workouts,
      'workoutLogs': logs,
      'retrievedAt': _now().toIso8601String(),
    };
    return ToolResult.success(
      'Found ${workouts.length} saved workouts and ${logs.length} exercise '
      'logs from the last $days days.',
      data: data,
    );
  }

  Future<ToolResult> _dietHistory(Map<String, dynamic> args) async {
    final days = _int(args, 'days', fallback: 7, min: 1, max: 3650);
    final limit = _int(args, 'limit', fallback: maxItems, min: 1, max: maxItems);
    final typeRaw = _optionalString(args, 'type', max: 12);
    final dateRaw = _optionalString(args, 'date', max: 40);
    final cutoff = DateTime(
      _now().year,
      _now().month,
      _now().day,
    ).subtract(Duration(days: days - 1));

    DietActivityType? wanted;
    if (typeRaw != null) {
      wanted = DietActivityType.values.firstWhere(
        (value) => value.name == typeRaw.toLowerCase(),
        orElse: () => DietActivityType.food,
      );
    }

    final items = <Map<String, dynamic>>[];
    for (final snapshot in _diet.daySnapshots) {
      if (snapshot.date.isBefore(cutoff)) continue;
      if (dateRaw != null && DietState.keyFor(snapshot.date) != dateRaw) {
        continue;
      }
      for (final entry in snapshot.day.entries) {
        if (wanted != null && entry.type != wanted) continue;
        if (items.length >= limit) break;
        items.add({
          'date': DietState.keyFor(snapshot.date),
          'slot': entry.slotHour,
          'slotLabel': slotLabel(entry.slotHour),
          'type': dietActivityTypeLabel(entry.type),
          'label': entry.label,
          'calories': entry.calories,
          'waterMl': entry.waterMl,
          'restMinutes': entry.sleepMinutes,
          'createdAt': entry.createdAt.toIso8601String(),
        });
      }
    }

    final data = {
      'days': days,
      'date': dateRaw,
      'type': wanted?.name,
      'count': items.length,
      'entries': items,
      'retrievedAt': _now().toIso8601String(),
    };
    final buffer = StringBuffer('Diet history (last $days days): '
        '${items.length} matching entries.');
    for (final item in items.take(10)) {
      buffer.writeln(
        '\n- ${item['date']} ${item['slotLabel']} | ${item['type']} | '
        '${item['label']} | ${item['calories']} kcal',
      );
    }
    return ToolResult.success(buffer.toString(), data: data);
  }

  Future<ToolResult> _bmr(Map<String, dynamic> args) async {
    final profile = _profile(args, includeActivity: false);
    final bmr = CalorieMath.bmr(
      age: profile.age,
      gender: profile.gender,
      heightCm: profile.heightCm,
      weightKg: profile.weightKg,
    );
    final data = {
      'method': 'Mifflin-St Jeor',
      'bmrKcalPerDay': bmr.round(),
      'inputs': profile.toJson(),
      'computedAt': _now().toIso8601String(),
    };
    return ToolResult.success(
      'BMR is ${bmr.round()} kcal/day (Mifflin-St Jeor).',
      data: data,
    );
  }

  Future<ToolResult> _tdee(Map<String, dynamic> args) async {
    final profile = _profile(args, includeActivity: true);
    final tdee = CalorieMath.tdee(
      age: profile.age,
      gender: profile.gender,
      heightCm: profile.heightCm,
      weightKg: profile.weightKg,
      activity: profile.activity,
    );
    final bmr = CalorieMath.bmr(
      age: profile.age,
      gender: profile.gender,
      heightCm: profile.heightCm,
      weightKg: profile.weightKg,
    );
    return ToolResult.success(
      'TDEE is ${tdee.round()} kcal/day '
      '(BMR ${bmr.round()} x ${CalorieMath.activityMultiplier(profile.activity)}).',
      data: {
        'bmrKcalPerDay': bmr.round(),
        'tdeeKcalPerDay': tdee.round(),
        'activityMultiplier': CalorieMath.activityMultiplier(profile.activity),
        'inputs': profile.toJson(),
        'computedAt': _now().toIso8601String(),
      },
    );
  }

  Future<ToolResult> _calories(Map<String, dynamic> args) async {
    final profile = _profile(args, includeActivity: true);
    final goal = _optionalString(args, 'goal', max: 20) ?? 'maintenance';
    final tdee = CalorieMath.tdee(
      age: profile.age,
      gender: profile.gender,
      heightCm: profile.heightCm,
      weightKg: profile.weightKg,
      activity: profile.activity,
    );
    final bmr = CalorieMath.bmr(
      age: profile.age,
      gender: profile.gender,
      heightCm: profile.heightCm,
      weightKg: profile.weightKg,
    );
    var target = tdee.round();
    if (goal == 'fat_loss') {
      target = (tdee * 0.85).round();
    } else if (goal == 'muscle_gain') {
      target = (tdee * 1.15).round();
    }
    final proteinGrams = CalorieMath.proteinG(tdee: target.toDouble());
    final data = {
      'method': 'Mifflin-St Jeor BMR x activity multiplier',
      'goal': goal,
      'bmrKcalPerDay': bmr.round(),
      'tdeeKcalPerDay': tdee.round(),
      'dailyTargetKcal': target,
      'weeklyTargetKcal': target * 7,
      'macrosGramsPerDay': {
        'protein': proteinGrams,
        'carbs': CalorieMath.carbsG(tdee: target.toDouble()),
        'fat': CalorieMath.fatG(tdee: target.toDouble()),
      },
      'computedAt': _now().toIso8601String(),
    };
    return ToolResult.success(
      'Daily target $target kcal (maintenance ${tdee.round()}); '
      'protein $proteinGrams g/day.',
      data: data,
    );
  }

  Future<ToolResult> _protein(Map<String, dynamic> args) async {
    final rawTdee = args['tdee'];
    final rawWeight = args['weight_kg'] ?? args['weightKg'];
    if (rawTdee == null && rawWeight == null) {
      throw const _ArgError('Provide "tdee" and/or "weight_kg".');
    }
    double? tdee;
    if (rawTdee != null) tdee = _number(rawTdee, 'tdee', min: 500, max: 10000);
    double? weight;
    if (rawWeight != null) {
      weight = _number(rawWeight, 'weight_kg', min: 20, max: 500);
    }
    final byCalories = tdee == null ? null : CalorieMath.proteinG(tdee: tdee);
    final byWeightLow = weight == null ? null : (weight * 1.6).round();
    final byWeightHigh = weight == null ? null : (weight * 2.2).round();
    return ToolResult.success(
      byCalories == null
          ? 'Protein target $byWeightLow-$byWeightHigh g/day (1.6-2.2 g/kg).'
          : 'Protein target $byCalories g/day from calories'
              '${byWeightLow == null ? '' : '; $byWeightLow-$byWeightHigh g/day by body weight'}.',
      data: {
        'proteinGramsFromCalories': byCalories,
        'proteinGramsPerKgLow': byWeightLow,
        'proteinGramsPerKgHigh': byWeightHigh,
        'method': '30% of calorie target / 4 kcal per gram; 1.6-2.2 g/kg',
        'computedAt': _now().toIso8601String(),
      },
    );
  }

  Future<ToolResult> _generateWorkout(Map<String, dynamic> args) async {
    final muscles = _stringList(args, 'muscles', maxItems: 8);
    if (muscles.isEmpty) throw const _ArgError('Provide at least one muscle.');
    final equipment = _string(args, 'equipment', max: 60);
    final difficulty = _string(args, 'difficulty', max: 30);
    final duration = _optionalString(args, 'duration', max: 30) ?? '45 min';
    final name = _optionalString(args, 'name', max: 80) ??
        '${muscles.join(' & ')} Session';

    await _kb.ensureInitialized();
    final candidates = _kb.getExercizeCandidates(muscles, equipment, difficulty);
    final selected = <ExerciseModel>[];
    for (final candidate in candidates) {
      if (selected.length >= 6) break;
      selected.add(
        ExerciseModel(
          name: candidate.name,
          category: candidate.muscleGroup.isEmpty
              ? muscles.first
              : candidate.muscleGroup,
          difficulty: difficulty,
          target: candidate.muscleGroup.isEmpty
              ? muscles.join(' & ')
              : candidate.muscleGroup,
          equipment: equipment,
          sets: '3 sets',
          reps: '8-12 reps',
          rest: '90s',
          pr: 'Bodyweight',
          cues: candidate.cues.take(3).toList(),
        ),
      );
    }
    // Deterministic offline fallback when the KB has no exact equipment match.
    if (selected.isEmpty) {
      for (final exercise in _workouts.exerciseCatalog) {
        if (selected.length >= 5) break;
        final matchesMuscle = muscles.any(
          (muscle) =>
              exercise.category.toLowerCase() == muscle.toLowerCase() ||
              exercise.target.toLowerCase().contains(muscle.toLowerCase()),
        );
        if (!matchesMuscle) continue;
        selected.add(exercise);
      }
    }
    if (selected.isEmpty) {
      for (final exercise in _workouts.exerciseCatalog.take(4)) {
        selected.add(exercise);
      }
    }

    final plan = {
      'name': name,
      'focus': muscles.join(' & '),
      'duration': duration,
      'difficulty': difficulty,
      'equipment': equipment,
      'exercises': selected
          .map(
            (exercise) => {
              'name': exercise.name,
              'category': exercise.category,
              'sets': exercise.sets,
              'reps': exercise.reps,
              'rest': exercise.rest,
              'equipment': exercise.equipment,
              'cues': exercise.cues,
            },
          )
          .toList(),
      'generatedOffline': true,
      'generatedAt': _now().toIso8601String(),
    };
    return ToolResult.success(
      'Generated an offline draft $name with ${selected.length} exercises. '
      'It has not been saved; call save_workout to save it.',
      data: plan,
    );
  }

  Future<ToolResult> _validateWorkout(Map<String, dynamic> args) async {
    final rawWorkout = args['workout'];
    final rawExercises = args['exercises'] ??
        (rawWorkout is Map ? rawWorkout['exercises'] : null);
    if (rawExercises is! List) {
      throw const _ArgError('Provide "workout" or "exercises" as an object/array.');
    }
    if (rawExercises.isEmpty) {
      throw const _ArgError('The workout has no exercises.');
    }
    if (rawExercises.length > 20) {
      throw const _ArgError('At most 20 exercises are allowed.');
    }

    final issues = <String>[];
    final names = <String>{};
    final normalized = <Map<String, dynamic>>[];
    for (var index = 0; index < rawExercises.length; index++) {
      final item = rawExercises[index];
      if (item is! Map) {
        issues.add('Exercise ${index + 1} is not an object.');
        continue;
      }
      final map = Map<String, dynamic>.from(item);
      final name = (map['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) issues.add('Exercise ${index + 1} has no name.');
      if (names.contains(name.toLowerCase())) {
        issues.add('Exercise "$name" is duplicated.');
      }
      names.add(name.toLowerCase());
      final sets = (map['sets'] as String?)?.trim() ?? '';
      final reps = (map['reps'] as String?)?.trim() ?? '';
      if (sets.isEmpty) issues.add('$name has no sets.');
      if (reps.isEmpty) issues.add('$name has no reps.');
      final cues = map['cues'];
      if (cues is List && cues.length > 5) {
        issues.add('$name has more than 5 coaching cues.');
      }
      normalized.add({
        'name': name,
        'sets': sets,
        'reps': reps,
        'rest': (map['rest'] as String?)?.trim() ?? '60s',
        'cues': cues is List ? cues.map((cue) => cue.toString()).toList() : [],
      });
    }

    final valid = issues.isEmpty;
    return ToolResult.success(
      valid
          ? 'Workout is valid: ${normalized.length} exercises, no issues found.'
          : 'Workout has ${issues.length} issue(s): ${issues.join('; ')}',
      data: {
        'valid': valid,
        'issues': issues,
        'exerciseCount': normalized.length,
        'normalized': normalized,
        'validatedAt': _now().toIso8601String(),
      },
    );
  }

  Future<ToolResult> _analyzeNutrition(Map<String, dynamic> args) async {
    final dateRaw = _optionalString(args, 'date', max: 40);
    final days = _int(args, 'days', fallback: 1, min: 1, max: 90);
    final end = dateRaw == null
        ? DateTime(_now().year, _now().month, _now().day)
        : _date(dateRaw);
    final start = end.subtract(Duration(days: days - 1));

    final entries = <DietEntry>[];
    for (final snapshot in _diet.daySnapshots) {
      if (snapshot.date.isBefore(start) || snapshot.date.isAfter(end)) continue;
      entries.addAll(snapshot.day.entries);
    }
    final breakdown = breakdownForEntries(entries);
    final totals = breakdown.totals
        .take(maxItems)
        .map(
          (total) => {
            'name': total.name,
            'value': double.parse(total.value.toStringAsFixed(2)),
            'unit': total.unit,
            'family': total.family,
            'display': total.display,
          },
        )
        .toList();
    final contributors = breakdown.contributors
        .take(maxItems)
        .map(
          (item) => {
            'label': item.label,
            'calories': item.calories,
            'nutrientMassGrams': double.parse(
              item.nutrientMass.toStringAsFixed(2),
            ),
            'topNutrient': item.topNutrient?.name,
          },
        )
        .toList();

    return ToolResult.success(
      'Analysed ${breakdown.foodCount} food entries: '
      '${totals.length} nutrient totals.',
      data: {
        'foodCount': breakdown.foodCount,
        'range': {'from': _dateKey(start), 'to': _dateKey(end)},
        'totals': totals,
        'topContributors': contributors,
        'analyzedAt': _now().toIso8601String(),
      },
    );
  }

  Future<ToolResult> _analyzeData(Map<String, dynamic> args) async {
    final rawData = args['data'];
    if (rawData is! List) throw const _ArgError('"data" must be an array.');
    final rows = rawData
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    if (rows.isEmpty) throw const _ArgError('"data" has no object rows.');
    final operation = _string(args, 'operation', max: 20);
    final field = _optionalString(args, 'field', max: 80);

    Object? result;
    switch (operation) {
      case 'count':
        result = rows.length;
        break;
      case 'sum':
      case 'average':
      case 'min':
      case 'max':
        if (field == null) throw _ArgError('"$operation" requires "field".');
        final values = <double>[];
        for (final row in rows) {
          final value = _readField(row, field);
          if (value == null) continue;
          final number = _number(value, field);
          values.add(number);
        }
        if (values.isEmpty) {
          throw _ArgError('No numeric values found for "$field".');
        }
        if (operation == 'sum') {
          result = double.parse(values.fold(0.0, (a, b) => a + b).toStringAsFixed(4));
        } else if (operation == 'average') {
          result = double.parse(
            (values.fold(0.0, (a, b) => a + b) / values.length).toStringAsFixed(4),
          );
        } else if (operation == 'min') {
          result = values.reduce((a, b) => a < b ? a : b);
        } else {
          result = values.reduce((a, b) => a > b ? a : b);
        }
        break;
      case 'group_by':
        if (field == null) throw const _ArgError('"group_by" requires "field".');
        final groups = <String, int>{};
        for (final row in rows) {
          final value = _readField(row, field);
          final key = value == null ? '(missing)' : value.toString();
          groups[key] = (groups[key] ?? 0) + 1;
        }
        result = groups;
        break;
      case 'sort':
        if (field == null) throw const _ArgError('"sort" requires "field".');
        final descending =
            (_optionalString(args, 'order', max: 10) ?? 'asc') == 'desc';
        final sorted = List<Map<String, dynamic>>.from(rows)
          ..sort((a, b) {
            final av = _readField(a, field);
            final bv = _readField(b, field);
            if (av is num && bv is num) {
              final comparison = av.compareTo(bv);
              return descending ? -comparison : comparison;
            }
            final comparison = av.toString().compareTo(bv.toString());
            return descending ? -comparison : comparison;
          });
        result = sorted.take(maxItems).toList();
        break;
      default:
        throw _ArgError('Unsupported operation "$operation".');
    }

    return ToolResult.success(
      'Structured analysis "$operation" completed on ${rows.length} rows.',
      data: {
        'operation': operation,
        'field': field,
        'rowCount': rows.length,
        'result': result,
        'analyzedAt': _now().toIso8601String(),
      },
    );
  }

  // -----------------------------------------------------------------
  // Helpers
  // -----------------------------------------------------------------

  CalorieProfile _profile(Map<String, dynamic> args, {required bool includeActivity}) {
    final age = _int(args, 'age', fallback: 30, min: 10, max: 120);
    final gender = _string(args, 'gender', max: 20).toLowerCase();
    if (!{'male', 'female', 'other'}.contains(gender)) {
      throw const _ArgError('"gender" must be male, female or other.');
    }
    final height = _number(args['height_cm'] ?? args['heightCm'], 'height_cm',
        min: 100, max: 250);
    final weight = _number(args['weight_kg'] ?? args['weightKg'], 'weight_kg',
        min: 25, max: 400);
    String activity = CalorieMath.activityLevels.first;
    if (includeActivity) {
      final raw = _string(args, 'activity', max: 80);
      activity = _resolveActivity(raw);
    }
    return CalorieProfile(
      age: age,
      gender: gender,
      heightCm: height,
      weightKg: weight,
      activity: activity,
    );
  }

  /// Maps friendly activity words onto the app's exact stored level strings.
  static String _resolveActivity(String raw) {
    final lower = raw.toLowerCase();
    for (final level in CalorieMath.activityLevels) {
      if (lower == level.toLowerCase()) return level;
    }
    if (lower.contains('sedentary') || lower.contains('little') || lower.contains('none')) {
      return CalorieMath.activityLevels[0];
    }
    if (lower.contains('light')) return CalorieMath.activityLevels[1];
    if (lower.contains('moderate')) return CalorieMath.activityLevels[2];
    if (lower.contains('very') || lower.contains('extra')) {
      return CalorieMath.activityLevels[5];
    }
    if (lower.contains('active') || lower.contains('intense')) {
      return CalorieMath.activityLevels[3];
    }
    throw const _ArgError(
      '"activity" must describe one of the app activity levels.',
    );
  }

  static Object? _readField(Map<String, dynamic> row, String path) {
    Object? current = row;
    for (final part in path.split('.')) {
      if (current is! Map) return null;
      final map = Map<String, dynamic>.from(current);
      current = map[part] ?? map[part.trim()];
    }
    return current;
  }

  static String _string(
    Map<String, dynamic> args,
    String key, {
    required int max,
  }) {
    final value = args[key] ?? args[_camel(key)];
    if (value == null) throw _ArgError('Missing "$key".');
    if (value is Map || value is List) throw _ArgError('"$key" must be text.');
    final text = value.toString().trim();
    if (text.isEmpty) throw _ArgError('Missing "$key".');
    return _clip(text, max);
  }

  static String? _optionalString(
    Map<String, dynamic> args,
    String key, {
    required int max,
  }) {
    final value = args[key] ?? args[_camel(key)];
    if (value == null) return null;
    if (value is Map || value is List) throw _ArgError('"$key" must be text.');
    final text = value.toString().trim();
    return text.isEmpty ? null : _clip(text, max);
  }

  static List<String> _stringList(
    Map<String, dynamic> args,
    String key, {
    required int maxItems,
  }) {
    final value = args[key] ?? args[_camel(key)];
    if (value == null) return const <String>[];
    if (value is! List) throw _ArgError('"$key" must be an array.');
    if (value.length > maxItems) {
      throw _ArgError('"$key" has more than $maxItems items.');
    }
    return value
        .map((item) => _clip(item.toString().trim(), 60))
        .where((item) => item.isNotEmpty)
        .toList();
  }

  static int _int(
    Map<String, dynamic> args,
    String key, {
    required int fallback,
    required int min,
    required int max,
  }) {
    final value = args[key] ?? args[_camel(key)];
    if (value == null) return fallback;
    final number = _number(value, key, min: min.toDouble(), max: max.toDouble());
    return number.round();
  }

  static double _number(
    Object? raw,
    String key, {
    double min = -double.infinity,
    double max = double.infinity,
  }) {
    num? value;
    if (raw is num) {
      value = raw;
    } else if (raw is String) {
      final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(raw.trim());
      if (match != null) value = num.tryParse(match.group(0)!);
    }
    if (value == null || !value.isFinite) {
      throw _ArgError('"$key" must be a number.');
    }
    final result = value.toDouble();
    if (result < min || result > max) {
      throw _ArgError('"$key" must be between ${min.round()} and ${max.round()}.');
    }
    return result;
  }

  static DateTime _date(String raw) {
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw _ArgError('"date" must be YYYY-MM-DD.');
    }
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  static String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  static String _camel(String key) {
    final parts = key.split('_');
    if (parts.length < 2) return key;
    return parts.first +
        parts
            .skip(1)
            .map(
              (part) => part.isEmpty
                  ? ''
                  : '${part[0].toUpperCase()}${part.substring(1)}',
            )
            .join();
  }

  static String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';
}
