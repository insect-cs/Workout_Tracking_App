import '../ai/ai_mode.dart';
import '../models/diet_models.dart';
import '../models/workout_models.dart';
import '../services/kb_service.dart';
import '../services/performance_grading_engine.dart';
import '../state/diet_state.dart';
import '../state/workout_state.dart';
import 'agent_tool.dart';
import 'tool_dispatcher.dart';
import 'tool_library_internet.dart';
import 'tool_library_local.dart';
import 'tool_network.dart';
import 'tui_execution.dart';

/// Raised for a model-supplied argument that cannot be converted safely.
class ToolArgumentException implements Exception {
  const ToolArgumentException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// App-backed tools for the AI agent.
///
/// Every tool goes through the same [WorkoutState], [DietState] and
/// [KnowledgeBase] APIs the screens use, so open screens refresh through their
/// normal ChangeNotifier listeners and no tool writes to Hive directly.
///
/// Destructive tools (`remove_food`, `delete_workout`) never mutate state from
/// [run]. They return a [PendingAction] for the UI to confirm.
class AppAgentTools {
  AppAgentTools({
    WorkoutState? workouts,
    DietState? diet,
    KnowledgeBase? knowledgeBase,
    ToolConnectivity? connectivity,
    ToolHttpClient? httpClient,
    ToolCredentialStore? credentials,
    DateTime Function()? now,
    TuiExecutionMonitor? monitor,
  }) : _workouts = workouts ?? WorkoutState.instance,
       _diet = diet ?? DietState.instance,
       _kb = knowledgeBase ?? KnowledgeBase.instance {
    final checker =
        connectivity?.isOnline ??
        httpClient?.isOnline ??
        ToolConnectivity().isOnline;
    final network =
        httpClient ??
        ToolHttpClient(
          connectivityCheck: checker,
          credentialLookup: (credentials ?? ToolCredentialStore()).lookup(),
        );
    final clock = now ?? DateTime.now;
    _dispatcher = ToolDispatcher(
      tools: <AgentTool>[
        ..._buildTools(),
        ...LocalToolLibrary(
          workouts: _workouts,
          diet: _diet,
          knowledgeBase: _kb,
          now: clock,
        ).tools,
        ...InternetToolLibrary(http: network, now: clock).tools,
      ],
      context: ToolContext(
        mode: AiMode.api,
        connectivityCheck: checker,
        http: network,
        now: clock,
        monitor: monitor ?? TuiExecutionMonitor.instance,
      ),
    );
    _monitor = monitor ?? TuiExecutionMonitor.instance;
    registry = _dispatcher;
  }

  /// Upper bound for any list accepted or returned by one call.
  static const int maxItemsPerCall = 20;

  /// Named meal-slot synonyms. The real diet model uses 24 one-hour slots;
  /// names resolve to a representative hour and are then validated against
  /// that 0-23 model.
  static const Map<String, int> slotSynonyms = {
    'midnight': 0,
    'breakfast': 8,
    'morning': 8,
    'brunch': 10,
    'noon': 12,
    'midday': 12,
    'lunch': 13,
    'afternoon': 15,
    'snack': 16,
    'evening': 19,
    'dinner': 19,
    'supper': 19,
    'night': 22,
  };

  final WorkoutState _workouts;
  final DietState _diet;
  final KnowledgeBase _kb;

  late final ToolRegistry registry;
  late final ToolDispatcher _dispatcher;
  late final TuiExecutionMonitor _monitor;

  /// Shared live execution log used by the chat panel and TUI settings screen.
  TuiExecutionMonitor get monitor => _monitor;

  List<AgentTool> get tools => registry.tools;

  Future<ToolResult> run(String name, Map<String, dynamic> args) =>
      registry.run(name, args);

  /// Keeps tool permissions in sync with the active AI backend. Both Local
  /// (GGUF) and API models may request internet tools, so this only records the
  /// mode used in structured results and does not disable either category.
  void setContextMode(AiMode mode) => _dispatcher.setMode(mode);

  /// Executes a previously returned [PendingAction] after the user confirms it.
  Future<ToolResult> confirm(PendingAction action) => _guard(() async {
    switch (action.toolName) {
      case 'remove_food':
        return _confirmRemoveFood(action.args);
      case 'delete_workout':
        return _confirmDeleteWorkout(action.args);
      default:
        return ToolResult.failure(
          'No confirmation handler for "${action.toolName}".',
        );
    }
  });

  List<AgentTool> _buildTools() => [
    AgentTool(
      name: 'save_workout',
      description:
          'Save a workout to Saved Workouts. Exercises may include sets, '
          'reps, weight and duration.',
      params: const [
        ToolParam(name: 'name', type: 'string'),
        ToolParam(name: 'date', type: 'string', required: false),
        ToolParam(name: 'exercises', type: 'array<object>', required: false),
      ],
      run: (args) => _guard(() => _saveWorkout(args)),
    ),
    AgentTool(
      name: 'log_exercise_set',
      description:
          'Log completed sets (reps, weight, per-set duration/work and rest '
          'between sets) into Logger history, creating a session or appending '
          'to an existing one. Use this for sets actually performed; '
          'save_workout only saves a plan.',
      params: const [
        ToolParam(name: 'exercise', type: 'string'),
        ToolParam(name: 'sets', type: 'array<object>', required: false),
        ToolParam(name: 'reps', type: 'number|string', required: false),
        ToolParam(name: 'weight_kg', type: 'number|string', required: false),
        ToolParam(name: 'set_count', type: 'number|string', required: false),
        ToolParam(name: 'duration_seconds', type: 'number', required: false),
        ToolParam(name: 'rest_seconds', type: 'number', required: false),
        ToolParam(name: 'category', type: 'string', required: false),
        ToolParam(name: 'date', type: 'string', required: false),
        ToolParam(name: 'notes', type: 'string', required: false),
        ToolParam(name: 'session_id', type: 'string', required: false),
        ToolParam(name: 'append', type: 'boolean', required: false),
      ],
      run: (args) => _guard(() => _logExerciseSet(args)),
    ),
    AgentTool(
      name: 'log_sleep',
      description:
          'Log a sleep/rest session from a start and end date-and-time. '
          'Populates every hourly slot intersecting the interval with '
          'Sleep/Rest entries linked to one session id; midnight crossings and '
          'multiple dates are supported. Both timestamps are required; a '
          'missing date or time is an error and must be asked for.',
      params: const [
        ToolParam(name: 'start', type: 'string'),
        ToolParam(name: 'end', type: 'string'),
        ToolParam(name: 'session_id', type: 'string', required: false),
      ],
      run: (args) => _guard(() => _logSleep(args)),
    ),
    AgentTool(
      name: 'log_workout',
      description:
          'Log a completed workout from a name plus start and end '
          'date-and-time. Populates every hourly slot intersecting the '
          'interval with Workout entries linked to one session id, and records '
          'the session once in Logger history; midnight crossings are '
          'supported. Both timestamps are required; a missing date or time is '
          'an error and must be asked for. Plans use save_workout instead.',
      params: const [
        ToolParam(name: 'name', type: 'string'),
        ToolParam(name: 'start', type: 'string'),
        ToolParam(name: 'end', type: 'string'),
        ToolParam(name: 'target_muscle', type: 'string', required: false),
        ToolParam(name: 'exercises_performed', type: 'string', required: false),
        ToolParam(
          name: 'workout_duration_minutes',
          type: 'number',
          required: false,
        ),
        ToolParam(name: 'session_id', type: 'string', required: false),
      ],
      run: (args) => _guard(() => _logWorkout(args)),
    ),
    AgentTool(
      name: 'add_food',
      description:
          'Add a food item to one of the hourly meal slots. '
          'Optionally include waterMl to record water (ml), isUserInput, and '
          'marked_as for optional user-provided source/description text.',
      params: const [
        ToolParam(name: 'slot', type: 'number|string'),
        ToolParam(name: 'name', type: 'string'),
        ToolParam(name: 'quantity', type: 'string', required: false),
        ToolParam(name: 'unit', type: 'string', required: false),
        ToolParam(name: 'calories', type: 'number', required: false),
        ToolParam(name: 'waterMl', type: 'number', required: false),
        ToolParam(name: 'isUserInput', type: 'boolean', required: false),
        ToolParam(name: 'marked_as', type: 'string', required: false),
        ToolParam(name: 'date', type: 'string', required: false),
      ],
      run: (args) => _guard(() => _addFood(args)),
    ),
    AgentTool(
      name: 'add_water',
      description:
          'Add water (ml) as a water entry in one of the hourly water slots. '
          'Water must use this tool (or the total-ml/start/end form), never '
          'add_food: water never goes into a food or rest entry. '
          'Alternatively pass a total ml plus start and end date-times; the '
          'total is split equally between the start-time slot and the '
          'end-time slot.',
      params: const [
        ToolParam(name: 'slot', type: 'number|string', required: false),
        ToolParam(name: 'start', type: 'string', required: false),
        ToolParam(name: 'end', type: 'string', required: false),
        ToolParam(name: 'ml', type: 'number|string', required: false),
        ToolParam(name: 'waterMl', type: 'number', required: false),
        ToolParam(name: 'total_ml', type: 'number', required: false),
        ToolParam(name: 'amount', type: 'number|string', required: false),
        ToolParam(name: 'date', type: 'string', required: false),
      ],
      run: (args) => _guard(() => _addWater(args)),
    ),
    AgentTool(
      name: 'set_food_calories',
      description:
          'Set the calorie count of a food item already saved in an '
          'hourly slot. Use a calorie value returned by an external nutrition '
          'tool, never a guessed number.',
      params: const [
        ToolParam(name: 'slot', type: 'number|string'),
        ToolParam(name: 'name', type: 'string'),
        ToolParam(name: 'calories', type: 'number'),
        ToolParam(name: 'isUserInput', type: 'boolean', required: false),
        ToolParam(name: 'marked_as', type: 'string', required: false),
        ToolParam(name: 'date', type: 'string', required: false),
      ],
      run: (args) => _guard(() => _setFoodCalories(args)),
    ),
    AgentTool(
      name: 'move_food',
      description: 'Move a named food entry from one hourly slot to another.',
      params: const [
        ToolParam(name: 'from_slot', type: 'number|string'),
        ToolParam(name: 'to_slot', type: 'number|string'),
        ToolParam(name: 'name', type: 'string'),
        ToolParam(name: 'date', type: 'string', required: false),
      ],
      run: (args) => _guard(() => _moveFood(args)),
    ),
    AgentTool(
      name: 'remove_food',
      description:
          'Delete a named food entry from a slot. Destructive: returns a '
          'PendingAction instead of deleting.',
      params: const [
        ToolParam(name: 'slot', type: 'number|string'),
        ToolParam(name: 'name', type: 'string'),
        ToolParam(name: 'date', type: 'string', required: false),
      ],
      isDestructive: true,
      run: (args) => _guard(() => _removeFood(args)),
    ),
    AgentTool(
      name: 'delete_workout',
      description:
          'Delete a saved workout by id, or by name and optional date. '
          'Destructive: returns a PendingAction instead of deleting.',
      params: const [
        ToolParam(name: 'id', type: 'string', required: false),
        ToolParam(name: 'name', type: 'string', required: false),
        ToolParam(name: 'date', type: 'string', required: false),
      ],
      isDestructive: true,
      run: (args) => _guard(() => _deleteWorkout(args)),
    ),
    AgentTool(
      name: 'get_day_log',
      description: 'Read one day of food/water/rest entries and workout logs.',
      params: const [ToolParam(name: 'date', type: 'string', required: false)],
      run: (args) => _guard(() => _getDayLog(args)),
    ),
    AgentTool(
      name: 'search_knowledge',
      description:
          'Search the local fitness/nutrition knowledge base and return '
          'the top matches.',
      params: const [ToolParam(name: 'query', type: 'string')],
      run: (args) => _guard(() => _searchKnowledge(args)),
    ),
    AgentTool(
      name: 'get_performance_grade',
      description:
          'Show weekly performance grades for exercise, diet calories, '
          'diet water and sleep. Reads actual recorded data (unique completed '
          'workout sessions, diet/water entries and rest entries) and applies '
          'revised grading thresholds: 91-100% = A, 81-90% = B, 71-80% = C, '
          '51-70% = D, 31-50% = E, 0-30% = F. Missing data is reported as '
          'Not Recorded, never guessed.',
      params: const [ToolParam(name: 'date', type: 'string', required: false)],
      run: (args) => _guard(() => _getPerformanceGrade(args)),
    ),
  ];

  Future<ToolResult> _guard(Future<ToolResult> Function() body) async {
    try {
      await _workouts.ensureLoaded();
      await _diet.ensureLoaded();
      return await body();
    } on ToolArgumentException catch (error) {
      return ToolResult.failure(error.message);
    } catch (error) {
      return ToolResult.failure('Unexpected failure: ${_clip('$error', 200)}');
    }
  }

  // -------------------------------------------------------------------
  // Workout tools
  // -------------------------------------------------------------------

  Future<ToolResult> _saveWorkout(Map<String, dynamic> args) async {
    final name = _requiredString(args, 'name', max: 80);
    final date = _resolveDate(_arg(args, 'date'));
    final rawExercises = _arg(args, 'exercises');
    final exercises = <ExerciseModel>[];
    var totalDurationMinutes = 0.0;

    if (rawExercises != null) {
      if (rawExercises is! List) {
        throw const ToolArgumentException('exercises must be an array.');
      }
      if (rawExercises.length > maxItemsPerCall) {
        throw const ToolArgumentException(
          'Too many exercises; at most $maxItemsPerCall per call.',
        );
      }
      for (final raw in rawExercises) {
        if (raw is! Map) {
          throw const ToolArgumentException(
            'Each exercise must be an object with a name.',
          );
        }
        final values = Map<String, dynamic>.from(raw);
        exercises.add(_exerciseFrom(values));
        totalDurationMinutes +=
            _optionalDouble(values, 'duration_min', min: 0, max: 1440) ?? 0;
      }
    }

    final workout = WorkoutModel(
      id: 'w-agent-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      focus: 'Custom',
      duration: totalDurationMinutes > 0
          ? '${_formatNumber(totalDurationMinutes)} min'
          : '45m',
      difficulty: 'Intermediate',
      date: _dateKey(date),
      exercises: exercises,
    );
    _workouts.saveWorkout(workout);
    return ToolResult.success(
      'Saved workout "$name" with ${exercises.length} '
      'exercise${exercises.length == 1 ? '' : 's'} for ${_dateKey(date)}.',
    );
  }

  /// Logs real, completed sets to the Logger. This is deliberately separate
  /// from [saveWorkout]: plans go to Saved Workouts, performed sets go to the
  /// logger history that feeds the progress graphs.
  Future<ToolResult> _logExerciseSet(Map<String, dynamic> args) async {
    final exerciseValue =
        _arg(args, 'exercise') ??
        _arg(args, 'exercise_name') ??
        _arg(args, 'target_exercise');
    final exercise = _requiredString(
      <String, dynamic>{'exercise': exerciseValue},
      'exercise',
      max: 80,
    );
    final date = _resolveDate(_arg(args, 'date'));
    final append = args['append'] is bool
        ? args['append'] as bool
        : (_arg(args, 'append')?.toString().toLowerCase() == 'true');
    final sessionId = _optionalString(args, 'session_id', max: 120);
    final notes = _optionalString(args, 'notes', max: 300);
    final category = _optionalString(args, 'category', max: 40);

    final rawSets = _arg(args, 'sets');
    final setValues = <Map<String, dynamic>>[];
    if (rawSets is List) {
      if (rawSets.isEmpty) {
        throw const ToolArgumentException(
          'sets must contain at least one set.',
        );
      }
      if (rawSets.length > maxItemsPerCall) {
        throw const ToolArgumentException(
          'Too many sets; at most $maxItemsPerCall per call.',
        );
      }
      for (final raw in rawSets) {
        if (raw is Map) {
          setValues.add(Map<String, dynamic>.from(raw));
        } else if (raw is num) {
          setValues.add({'reps': raw});
        } else {
          throw const ToolArgumentException(
            'Each set must be an object with reps and optional weight_kg.',
          );
        }
      }
    } else {
      final countValue = _coerceNumber(
        _arg(args, 'set_count') ?? _arg(args, 'number_of_sets') ?? 1,
        'set_count',
      );
      if (countValue == null ||
          countValue < 1 ||
          countValue > maxItemsPerCall) {
        throw const ToolArgumentException(
          'set_count must be between 1 and $maxItemsPerCall.',
        );
      }
      final uniform = <String, dynamic>{
        if (_arg(args, 'reps') != null) 'reps': _arg(args, 'reps'),
        if (_arg(args, 'weight_kg') != null)
          'weight_kg': _arg(args, 'weight_kg'),
        if (_arg(args, 'duration_seconds') != null)
          'duration_seconds': _arg(args, 'duration_seconds'),
        if (_arg(args, 'rest_seconds') != null)
          'rest_seconds': _arg(args, 'rest_seconds'),
      };
      for (var i = 0; i < countValue.round(); i++) {
        setValues.add(uniform);
      }
    }

    WorkoutSessionLog? target;
    if (sessionId != null) {
      target = _workouts.exerciseLogs
          .where((log) => log.id == sessionId)
          .firstOrNull;
      if (target == null) {
        throw ToolArgumentException('No logged session has id "$sessionId".');
      }
    } else if (append) {
      final needle = exercise.toLowerCase().trim();
      target = _workouts.exerciseLogs
          .where(
            (log) =>
                _sameDay(log.timestamp, date) &&
                log.exerciseName.toLowerCase().trim() == needle,
          )
          .firstOrNull;
    }

    final newSets = <ExerciseSetLog>[
      for (var index = 0; index < setValues.length; index++)
        _loggedSetFrom(
          setValues[index],
          (target?.sets.length ?? 0) + index + 1,
          args,
        ),
    ];
    final totalReps = newSets.fold<int>(0, (sum, set) => sum + set.reps);
    final totalWeight = newSets.fold<double>(
      0.0,
      (sum, set) => sum + set.weight,
    );
    final duration = newSets.fold<int>(
      0,
      (sum, set) => sum + set.durationSeconds,
    );

    if (target == null) {
      final log = WorkoutSessionLog(
        id: 'log-agent-${DateTime.now().microsecondsSinceEpoch}',
        exerciseName: exercise,
        category: category ?? _exerciseCategory(exercise),
        timestamp: _timestampFor(date),
        totalDurationSeconds: duration > 0 ? duration : 300,
        sets: newSets,
        notes: notes ?? '',
      );
      _workouts.addExerciseLog(log);
      target = log;
    } else {
      final combined = <ExerciseSetLog>[...target.sets, ...newSets];
      _workouts.updateExerciseLog(
        target.copyWith(
          sets: combined,
          totalDurationSeconds: target.totalDurationSeconds + duration,
          notes: notes ?? target.notes,
        ),
      );
    }

    return ToolResult.success(
      'Logged ${newSets.length} set${newSets.length == 1 ? '' : 's'} of '
      '"$exercise" ($totalReps reps, ${_formatNumber(totalWeight)} kg total) '
      'to the Logger on ${_dateKey(date)}. Session now has '
      '${target.sets.length} sets.',
      data: {
        'session_id': target.id,
        'exercise': exercise,
        'date': _dateKey(date),
        'set_count': newSets.length,
        'total_reps': totalReps,
        'total_volume_kg': totalWeight,
      },
    );
  }

  ExerciseSetLog _loggedSetFrom(
    Map<String, dynamic> values,
    int number,
    Map<String, dynamic> args,
  ) {
    final repsRaw =
        values['reps'] ?? values['repetitions'] ?? _arg(args, 'reps');
    final reps = _coerceNumber(repsRaw, 'reps');
    if (reps == null) {
      throw ToolArgumentException('Missing reps for set $number.');
    }
    if (reps < 0 || reps > 1000) {
      throw const ToolArgumentException('reps must be between 0 and 1000.');
    }
    final weight =
        _boundedNumber(
          values['weight_kg'] ?? values['weight'] ?? _arg(args, 'weight_kg'),
          'weight_kg',
          min: 0,
          max: 1000,
        ) ??
        0;
    final duration =
        _boundedNumber(
          values['duration_seconds'] ?? _arg(args, 'duration_seconds'),
          'duration_seconds',
          min: 0,
          max: 14400,
        ) ??
        0;
    final rest =
        _boundedNumber(
          values['rest_seconds'] ?? _arg(args, 'rest_seconds'),
          'rest_seconds',
          min: 0,
          max: 3600,
        ) ??
        0;
    final setNumber = _boundedNumber(
      values['set_number'] ?? values['number'],
      'set_number',
      min: 1,
      max: 1000,
    );
    return ExerciseSetLog(
      setNumber: setNumber?.round() ?? number,
      weight: weight.toDouble(),
      reps: reps.round(),
      durationSeconds: duration.round(),
      restSeconds: rest.round(),
      completedAt: DateTime.now(),
    );
  }

  double? _boundedNumber(
    Object? raw,
    String key, {
    required double min,
    required double max,
  }) {
    final value = _coerceNumber(raw, key);
    if (value == null) return null;
    if (value < min || value > max) {
      throw ToolArgumentException('$key must be between $min and $max.');
    }
    return value.toDouble();
  }

  String _exerciseCategory(String name) {
    final needle = name.toLowerCase().trim();
    for (final exercise in _workouts.exerciseCatalog) {
      if (exercise.name.toLowerCase().trim() == needle &&
          exercise.category.isNotEmpty) {
        return exercise.category;
      }
    }
    return 'Strength';
  }

  DateTime _timestampFor(DateTime date) {
    final now = DateTime.now();
    if (_sameDay(now, date)) return now;
    return DateTime(
      date.year,
      date.month,
      date.day,
      now.hour,
      now.minute,
      now.second,
    );
  }

  ExerciseModel _exerciseFrom(Map<String, dynamic> args) {
    final name = _requiredString(args, 'name', max: 80);
    final weight = _optionalDouble(args, 'weight_kg', min: 0, max: 1000);
    final duration = _optionalDouble(args, 'duration_min', min: 0, max: 1440);
    return ExerciseModel(
      name: name,
      category: _optionalString(args, 'category', max: 40) ?? 'General',
      difficulty: 'Intermediate',
      target: name,
      equipment: _optionalString(args, 'equipment', max: 60) ?? 'Any',
      sets: _countText(_arg(args, 'sets'), 'sets', '3 sets'),
      reps: _countText(_arg(args, 'reps'), 'reps', '10 reps'),
      rest: '90s',
      pr: weight == null ? '' : '${_formatNumber(weight)} kg',
      note: duration == null ? '' : '${_formatNumber(duration)} min',
    );
  }

  Future<ToolResult> _deleteWorkout(Map<String, dynamic> args) async {
    final id = _optionalString(args, 'id', max: 120);
    final name = _optionalString(args, 'name', max: 80);
    final rawDate = _arg(args, 'date');
    final resolvedDate = rawDate == null ? null : _resolveDate(rawDate);

    final all = _workouts.savedWorkouts;
    List<WorkoutModel> matches;
    if (id != null) {
      matches = all.where((workout) => workout.id == id).toList();
    } else {
      if (name == null) {
        throw const ToolArgumentException(
          'Provide either id, or name and optional date.',
        );
      }
      final needle = name.toLowerCase().trim();
      matches = all
          .where((workout) => workout.name.toLowerCase().trim() == needle)
          .toList();
      if (matches.isEmpty) {
        matches = all
            .where((workout) => workout.name.toLowerCase().contains(needle))
            .toList();
      }
      if (resolvedDate != null) {
        final key = _dateKey(resolvedDate);
        final rawText = rawDate.toString().trim().toLowerCase();
        matches = matches
            .where(
              (workout) =>
                  workout.date == key ||
                  workout.date.toLowerCase().trim() == rawText,
            )
            .toList();
      }
    }

    if (matches.isEmpty) {
      throw ToolArgumentException(
        id != null
            ? 'No saved workout has id "$id".'
            : 'No saved workout matches "$name".',
      );
    }
    if (matches.length > 1) {
      throw ToolArgumentException(
        'That matches ${matches.length} workouts; use the id instead of name.',
      );
    }

    final workout = matches.single;
    return ToolResult.pending(
      PendingAction(
        toolName: 'delete_workout',
        args: {'workout_id': workout.id},
        summary: 'Delete workout "${workout.name}" (${workout.date})?',
      ),
    );
  }

  Future<ToolResult> _confirmDeleteWorkout(Map<String, dynamic> args) async {
    final id = args['workout_id'];
    if (id is! String || id.isEmpty) {
      throw const ToolArgumentException('Missing workout_id.');
    }
    final workout = _workouts.savedWorkouts
        .where((item) => item.id == id)
        .firstOrNull;
    if (workout == null) {
      throw ToolArgumentException('No saved workout has id "$id".');
    }
    _workouts.deleteWorkout(id);
    return ToolResult.success('Deleted workout "${workout.name}".');
  }

  // -------------------------------------------------------------------
  // Diet tools
  // -------------------------------------------------------------------

  Future<ToolResult> _addFood(Map<String, dynamic> args) async {
    final slot = resolveSlot(_arg(args, 'slot'), field: 'slot');
    final name = _requiredString(args, 'name', max: 80);
    final date = _resolveDate(_arg(args, 'date'));
    final quantity = _optionalString(args, 'quantity', max: 40);
    final unit = _normalizeUnit(_optionalString(args, 'unit', max: 16));
    final calories = _optionalInt(args, 'calories', min: 0, max: 5000) ?? 0;
    final rawWaterMl = _optionalInt(args, 'waterMl', min: 0, max: 100000);
    final waterMl = rawWaterMl ?? 0;
    final markedAs =
        _optionalString(args, 'marked_as', max: 500) ??
        _optionalString(args, 'mark_this_entry_as', max: 500);
    final requestedIsUserInput = _optionalBool(
      args,
      'isUserInput',
      min: 0,
      max: 1,
    );
    final isUserInput = requestedIsUserInput ?? markedAs != null;

    final detailParts = <String>[
      if (quantity != null) '$quantity${unit == null ? '' : ' $unit'}',
    ];
    final isWater = waterMl > 0;
    final entry = DietEntry(
      id: _newFoodId(),
      slotHour: slot,
      type: isWater ? DietActivityType.water : DietActivityType.food,
      label: name,
      detail: detailParts.isEmpty ? 'Added by AI Agent' : detailParts.join(' '),
      calories: calories,
      waterMl: waterMl,
      quantityUnit: unit,
      createdAt: DateTime.now(),
      isUserInput: isUserInput,
      markedAs: markedAs,
    );
    _diet.addEntry(date, entry);
    final amount = isWater ? '$waterMl ml water' : '$calories kcal';
    return ToolResult.success(
      'Added "$name" ($amount) to ${slotLabel(slot)} on '
      '${_dateKey(date)}.',
    );
  }

  // -------------------------------------------------------------------
  // Water tools
  // -------------------------------------------------------------------

  /// Reads the water amount in ml from `ml`, `waterMl`, `total_ml` or
  /// `amount`. The first present key wins.
  int _requiredMl(Map<String, dynamic> args) {
    for (final key in const ['ml', 'waterMl', 'total_ml', 'amount']) {
      if (args.containsKey(key) && args[key] != null) {
        final value = _optionalInt(args, key, min: 1, max: 100000);
        if (value == null) {
          throw ToolArgumentException(
            '"$key" must be an integer ml value.',
          );
        }
        return value;
      }
    }
    throw const ToolArgumentException('Missing "ml" (water amount in ml).');
  }

  /// Builds one water entry (type water) in the hourly slot [slotHour] of
  /// [date]. Water never becomes a food or rest entry.
  DietEntry _waterEntry(DateTime date, int slotHour, int ml) {
    return DietEntry(
      id: _newFoodId(),
      slotHour: slotHour,
      type: DietActivityType.water,
      label: 'Water',
      detail: '$ml ml',
      waterMl: ml,
      createdAt: DateTime(
        date.year,
        date.month,
        date.day,
        slotHour,
      ),
    );
  }

  /// Adds water as a water entry in one slot, or splits a total ml equally
  /// between the start-time slot and the end-time slot.
  Future<ToolResult> _addWater(Map<String, dynamic> args) async {
    final date = _resolveDate(_arg(args, 'date'));
    final ml = _requiredMl(args);
    final rawSlot = _arg(args, 'slot');
    final slot = rawSlot == null ? null : resolveSlot(rawSlot, field: 'slot');

    // (date, slotHour, ml) targets to create.
    final targets = <({DateTime date, int slotHour, int ml})>[];

    if (slot != null) {
      targets.add((date: date, slotHour: slot, ml: ml));
    } else {
      final startRaw = _arg(args, 'start');
      final endRaw = _arg(args, 'end');
      if (startRaw == null && endRaw == null) {
        throw const ToolArgumentException(
          'Missing "ml", or a "slot", or "start" and "end".',
        );
      }
      if (startRaw == null || endRaw == null) {
        throw const ToolArgumentException(
          'start and end are both required together.',
        );
      }
      final start = _parseTimestamp(startRaw, 'start');
      final end = _parseTimestamp(endRaw, 'end');
      if (!end.isAfter(start)) {
        throw const ToolArgumentException('"end" must be after "start".');
      }

      final startSlot = start.hour;
      final endSlot = end.hour;
      final slotHours = startSlot == endSlot
          ? <int>[startSlot]
          : <int>[startSlot, endSlot];
      // Split the total equally between the start-time and end-time slots;
      // an odd total keeps the extra ml in the first (start) slot.
      final amounts = <int>[];
      if (slotHours.length == 1) {
        amounts.add(ml);
      } else {
        final first = (ml + 1) ~/ 2;
        amounts.add(first);
        amounts.add(ml - first);
      }
      for (var i = 0; i < slotHours.length; i++) {
        final slotHour = slotHours[i];
        // A slot after midnight (end.hour < start.hour) belongs to the
        // end date; otherwise the start date is used.
        final entryDate = slotHour >= start.hour
            ? DateTime(start.year, start.month, start.day)
            : DateTime(end.year, end.month, end.day);
        targets.add((date: entryDate, slotHour: slotHour, ml: amounts[i]));
      }
    }

    final buffer = StringBuffer('Added $ml ml water:');
    final dataEntries = <Map<String, dynamic>>[];
    for (final target in targets) {
      final entry = _waterEntry(target.date, target.slotHour, target.ml);
      _diet.addEntry(target.date, entry);
      buffer.writeln(
        '  ${slotLabel(target.slotHour)}: ${target.ml} ml water',
      );
      dataEntries.add({
        'slot_hour': target.slotHour,
        'ml': target.ml,
      });
    }

    return ToolResult.success(
      buffer.toString(),
      data: {
        'total_ml': ml,
        'split_between_slots': targets.length > 1,
        'entries': dataEntries,
      },
    );
  }

  Future<ToolResult> _setFoodCalories(Map<String, dynamic> args) async {
    final slot = resolveSlot(_arg(args, 'slot'), field: 'slot');
    final name = _requiredString(args, 'name', max: 80);
    final rawDate = _arg(args, 'date');
    final calories = _optionalInt(args, 'calories', min: 0, max: 5000);
    if (calories == null) {
      throw const ToolArgumentException('Missing calories (kcal) value.');
    }
    final resolvedDate = rawDate == null ? null : _resolveDate(rawDate);
    final found = _findFoodEntry(date: resolvedDate, slot: slot, name: name);
    final entry = found.entry;
    final markedAs =
        _optionalString(args, 'marked_as', max: 500) ??
        _optionalString(args, 'mark_this_entry_as', max: 500);
    final requestedIsUserInput = _optionalBool(
      args,
      'isUserInput',
      min: 0,
      max: 1,
    );
    final isUserInput =
        requestedIsUserInput ?? (markedAs != null ? true : entry.isUserInput);
    final updated = entry.copyWith(
      calories: calories,
      isUserInput: isUserInput,
      markedAs: markedAs ?? entry.markedAs,
    );
    _diet.updateEntry(found.date, updated);
    return ToolResult.success(
      'Set "$name" in ${slotLabel(slot)} on ${_dateKey(found.date)} '
      'to $calories kcal.',
      data: {
        'entryId': entry.id,
        'slotHour': slot,
        'calories': calories,
        'date': _dateKey(found.date),
      },
    );
  }

  Future<ToolResult> _moveFood(Map<String, dynamic> args) async {
    final fromSlot = resolveSlot(_arg(args, 'from_slot'), field: 'from_slot');
    final toSlot = resolveSlot(_arg(args, 'to_slot'), field: 'to_slot');
    final name = _requiredString(args, 'name', max: 80);
    final date = _resolveDate(_arg(args, 'date'));
    if (fromSlot == toSlot) {
      throw const ToolArgumentException(
        'from_slot and to_slot are the same; nothing to move.',
      );
    }

    final entry = _singleFoodMatch(date, fromSlot, name);
    final moved = entry.copyWith(
      id: _newFoodId(),
      slotHour: toSlot,
      isUserInput: entry.isUserInput,
    );
    _diet.addEntry(date, moved);
    _diet.removeEntry(date, entry.id);
    return ToolResult.success(
      'Moved "${entry.label}" from ${slotLabel(fromSlot)} to '
      '${slotLabel(toSlot)} on ${_dateKey(date)}.',
    );
  }

  Future<ToolResult> _removeFood(Map<String, dynamic> args) async {
    final slot = resolveSlot(_arg(args, 'slot'), field: 'slot');
    final name = _requiredString(args, 'name', max: 80);
    final date = _resolveDate(_arg(args, 'date'));
    final entry = _singleFoodMatch(date, slot, name);
    return ToolResult.pending(
      PendingAction(
        toolName: 'remove_food',
        args: {'entry_id': entry.id, 'date': _dateKey(date)},
        summary:
            'Remove "${entry.label}" from ${slotLabel(slot)} on '
            '${_dateKey(date)}?',
      ),
    );
  }

  Future<ToolResult> _confirmRemoveFood(Map<String, dynamic> args) async {
    final id = args['entry_id'];
    if (id is! String || id.isEmpty) {
      throw const ToolArgumentException('Missing entry_id.');
    }
    final date = _resolveDate(args['date']);
    final entry = _diet
        .day(date)
        .entries
        .where((item) => item.id == id)
        .firstOrNull;
    if (entry == null) {
      throw ToolArgumentException(
        'No food entry has id "$id" on '
        '${_dateKey(date)}.',
      );
    }
    _diet.removeEntry(date, id);
    return ToolResult.success('Removed "${entry.label}".');
  }

  DietEntry _singleFoodMatch(DateTime date, int slot, String name) {
    final needle = name.toLowerCase().trim();
    final inSlot = _diet
        .day(date)
        .entries
        .where(
          (entry) =>
              entry.type == DietActivityType.food && entry.slotHour == slot,
        )
        .toList();
    var matches = inSlot
        .where((entry) => entry.label.toLowerCase().trim() == needle)
        .toList();
    if (matches.isEmpty) {
      matches = inSlot
          .where((entry) => entry.label.toLowerCase().contains(needle))
          .toList();
    }
    if (matches.isEmpty) {
      throw ToolArgumentException(
        'No food named "$name" in ${slotLabel(slot)} on ${_dateKey(date)}.',
      );
    }
    if (matches.length > 1) {
      throw ToolArgumentException(
        'That matches ${matches.length} food entries in '
        '${slotLabel(slot)}; be more specific.',
      );
    }
    return matches.single;
  }

  /// Finds a food entry by name and slot.
  ///
  /// When [date] is provided, only that day is searched. When omitted, all
  /// stored days are searched so an entry can be updated without re-specifying
  /// its original date. Returns the matching entry together with the day it
  /// was found on.
  ({DateTime date, DietEntry entry}) _findFoodEntry({
    DateTime? date,
    required int slot,
    required String name,
  }) {
    final candidates = date == null
        ? _diet.daySnapshots.map((s) => s.date).toList()
        : <DateTime>[date];
    for (final d in candidates) {
      try {
        return (date: d, entry: _singleFoodMatch(d, slot, name));
      } on ToolArgumentException {
        continue;
      }
    }
    throw ToolArgumentException(
      'No food named "$name" in ${slotLabel(slot)} found on any day.',
    );
  }

  // -------------------------------------------------------------------
  // Sleep / workout interval tools
  // -------------------------------------------------------------------

  /// Parses a required session timestamp like `2026-01-05T22:30` or
  /// `2026-01-05 22:30`. A date and a time are both mandatory: a missing time
  /// must be requested from the user instead of being silently treated as
  /// midnight.
  DateTime _parseTimestamp(Object? raw, String field) {
    if (raw == null) {
      throw ToolArgumentException(
        'Missing "$field" date and time (e.g. 2026-01-05T22:30).',
      );
    }
    final text = raw.toString().trim();
    if (text.isEmpty) {
      throw ToolArgumentException(
        'Missing "$field" date and time (e.g. 2026-01-05T22:30).',
      );
    }

    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?'
      r'(?:\.\d+)?$',
    ).firstMatch(text);
    if (match != null) {
      final year = int.parse(match.group(1)!);
      final month = int.parse(match.group(2)!);
      final day = int.parse(match.group(3)!);
      final hour = int.parse(match.group(4)!);
      final minute = int.parse(match.group(5)!);
      final second = match.group(6) == null ? 0 : int.parse(match.group(6)!);
      final parsed = DateTime(year, month, day, hour, minute, second);
      if (parsed.year != year ||
          parsed.month != month ||
          parsed.day != day ||
          parsed.hour != hour ||
          parsed.minute != minute ||
          parsed.second != second) {
        throw ToolArgumentException('Invalid $field "$text".');
      }
      return parsed;
    }

    // Reject date-only input before DateTime.tryParse treats it as midnight.
    if (!RegExp(r'[T ]\d{1,2}:\d{2}').hasMatch(text)) {
      throw ToolArgumentException(
        'Invalid $field "$text": include both a date and a time, '
        'e.g. 2026-01-05T22:30.',
      );
    }
    final parsed = DateTime.tryParse(text);
    if (parsed == null) {
      throw ToolArgumentException(
        'Invalid $field "$text": expected a timestamp like 2026-01-05T22:30.',
      );
    }
    return parsed.toLocal();
  }

  /// Reads `start`, `start_at`, `start_timestamp`, or a separate
  /// `start_date` + `start_time` pair. The same aliases apply to `end` and to
  /// the sleep/workout-specific prefixes local models tend to emit.
  Object? _timestampArg(Map<String, dynamic> args, String prefix) {
    final direct =
        _arg(args, prefix) ??
        _arg(args, '${prefix}_at') ??
        _arg(args, '${prefix}_timestamp');
    if (direct != null) return direct;

    final rawDate = _arg(args, '${prefix}_date');
    final rawTime = _arg(args, '${prefix}_time');
    if (rawDate == null || rawTime == null) return null;

    final dateText = rawDate.toString().trim();
    final date = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateText)
        ? dateText
        : _dateKey(_resolveDate(rawDate));
    return '$date ${rawTime.toString().trim()}';
  }

  Object? _sessionStartArg(Map<String, dynamic> args, String prefix) =>
      _timestampArg(args, 'start') ??
      _timestampArg(args, '${prefix}_start') ??
      _timestampArg(args, '${prefix}Start');

  Object? _sessionEndArg(Map<String, dynamic> args, String prefix) =>
      _timestampArg(args, 'end') ??
      _timestampArg(args, '${prefix}_end') ??
      _timestampArg(args, '${prefix}End');

  /// All diet entries linked to [sessionId], if any.
  List<DietEntry> _entriesWithSessionId(String sessionId) =>
      _diet.entriesForSession(sessionId);

  static String _newSessionId(String prefix) =>
      '$prefix-agent-${DateTime.now().microsecondsSinceEpoch}';

  String _intervalText(DateTime start, DateTime end) =>
      '${_timestampText(start)} - ${_timestampText(end)}';

  /// Finds an existing session by supplied id or by the exact same activity
  /// type + start/end timestamps. This prevents duplicates even when the agent
  /// does not re-supply the generated session id.
  String? _existingSessionId({
    required String? requestedId,
    required DietActivityType type,
    required DateTime start,
    required DateTime end,
  }) {
    if (requestedId != null) {
      final existing = _entriesWithSessionId(requestedId);
      if (existing.isNotEmpty) {
        return existing.first.sessionId ?? requestedId;
      }
    }
    final matching = _diet.findSessionEntry(type: type, start: start, end: end);
    return matching?.sessionId;
  }

  /// Logs a sleep/rest session: start and end timestamps are required; the
  /// interval is split across the hourly slots it intersects.
  Future<ToolResult> _logSleep(Map<String, dynamic> args) async {
    final start = _parseTimestamp(_sessionStartArg(args, 'sleep'), 'start');
    final end = _parseTimestamp(_sessionEndArg(args, 'sleep'), 'end');
    if (!end.isAfter(start)) {
      throw const ToolArgumentException('"end" must be after "start".');
    }

    final requestedId = _optionalString(args, 'session_id', max: 120);
    final existingId = _existingSessionId(
      requestedId: requestedId,
      type: DietActivityType.rest,
      start: start,
      end: end,
    );
    if (existingId != null) {
      return ToolResult.success(
        'Sleep session "$existingId" is already logged; no duplicates created.',
        data: {'session_id': existingId, 'already_logged': true},
      );
    }

    final sessionId = requestedId ?? _newSessionId('sleep');
    final entries = DietState.allocateHourlySessionEntries(
      sessionId: sessionId,
      start: start,
      end: end,
      type: DietActivityType.rest,
      label: 'Sleep',
      detail: _intervalText(start, end),
    );
    await _diet.addSessionEntries(entries);

    final totalMinutes = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.sleepMinutes,
    );
    return ToolResult.success(
      'Logged sleep session "$sessionId" across ${entries.length} hourly '
      'slots ($totalMinutes min total).',
      data: {
        'session_id': sessionId,
        'slot_hours': entries.map((entry) => entry.slotHour).toList(),
        'slot_days': entries
            .map((entry) => _dateKey(entry.createdAt))
            .toSet()
            .toList(),
        'total_sleep_minutes': totalMinutes,
        'duration_minutes': end.difference(start).inMinutes,
      },
    );
  }

  /// Logs a workout session: name plus start/end timestamps are required.
  /// Every hourly slot intersecting the interval gets a Workout entry linked
  /// to one session id, and the completed session is recorded once in Logger
  /// history. Saved plans (`save_workout`) are a separate list and are never
  /// treated as completed workouts.
  Future<ToolResult> _logWorkout(Map<String, dynamic> args) async {
    final nameValue =
        _arg(args, 'name') ?? _arg(args, 'workout_name') ?? _arg(args, 'title');
    final name = _requiredString(
      <String, dynamic>{'name': nameValue},
      'name',
      max: 80,
    );
    final rawEnd = _sessionEndArg(args, 'workout');
    final explicitDurationMinutes =
        _optionalInt(args, 'workout_duration_minutes', min: 1, max: 1440 * 7) ??
        _optionalInt(args, 'workout_duration', min: 1, max: 1440 * 7) ??
        _optionalInt(args, 'duration_minutes', min: 1, max: 1440 * 7);
    final start = _parseTimestamp(_sessionStartArg(args, 'workout'), 'start');
    final end = rawEnd != null
        ? _parseTimestamp(rawEnd, 'end')
        : explicitDurationMinutes != null
        ? start.add(Duration(minutes: explicitDurationMinutes))
        : _parseTimestamp(rawEnd, 'end');
    if (!end.isAfter(start)) {
      throw const ToolArgumentException('"end" must be after "start".');
    }

    final targetMuscle =
        _optionalString(args, 'target_muscle', max: 120) ??
        _optionalString(args, 'muscle', max: 120);
    final exercisesPerformed =
        _optionalString(args, 'exercises_performed', max: 1000) ??
        _optionalString(args, 'exercises', max: 1000);
    final inferredDurationMinutes = (end.difference(start).inSeconds / 60)
        .round();
    final workoutDurationMinutes =
        explicitDurationMinutes ??
        (inferredDurationMinutes <= 0 ? 1 : inferredDurationMinutes);

    final requestedId = _optionalString(args, 'session_id', max: 120);
    final existingId = _existingSessionId(
      requestedId: requestedId,
      type: DietActivityType.workout,
      start: start,
      end: end,
    );
    if (existingId != null) {
      return ToolResult.success(
        'Workout session "$existingId" is already logged; no duplicates '
        'created.',
        data: {'session_id': existingId, 'already_logged': true},
      );
    }

    final sessionId = requestedId ?? _newSessionId('workout');
    final durationSeconds = end.difference(start).inSeconds;
    final log = WorkoutSessionLog(
      id: sessionId,
      exerciseName: name,
      category: targetMuscle ?? _exerciseCategory(name),
      timestamp: start,
      totalDurationSeconds: durationSeconds,
      sets: const <ExerciseSetLog>[],
      notes: 'Logged from AI agent diet planner',
    );
    final loggerCreated = await _workouts.addCompletedSession(log);

    final entries = DietState.allocateHourlySessionEntries(
      sessionId: sessionId,
      start: start,
      end: end,
      type: DietActivityType.workout,
      label: name,
      detail:
          'Target muscle: ${targetMuscle ?? 'Not recorded'}\n'
          'Exercises performed: ${exercisesPerformed ?? 'Not recorded'}\n'
          'Workout duration: $workoutDurationMinutes min\n'
          '${_intervalText(start, end)}',
      targetMuscle: targetMuscle,
      exercisesPerformed: exercisesPerformed,
      workoutDurationMinutes: workoutDurationMinutes,
    );
    await _diet.addSessionEntries(entries);

    return ToolResult.success(
      'Logged workout "$name" across ${entries.length} hourly slots and '
      'recorded one Logger session ($durationSeconds seconds).',
      data: {
        'session_id': sessionId,
        'slot_hours': entries.map((entry) => entry.slotHour).toList(),
        'slot_days': entries
            .map((entry) => _dateKey(entry.createdAt))
            .toSet()
            .toList(),
        'total_duration_seconds': durationSeconds,
        'duration_minutes': end.difference(start).inMinutes,
        'target_muscle': targetMuscle,
        'exercises_performed': exercisesPerformed,
        'workout_duration_minutes': workoutDurationMinutes,
        'logger_created': loggerCreated,
      },
    );
  }

  // -------------------------------------------------------------------
  // Day log / knowledge
  // -------------------------------------------------------------------

  Future<ToolResult> _getDayLog(Map<String, dynamic> args) async {
    final date = _resolveDate(_arg(args, 'date'));
    final day = _diet.day(date);
    final entries = day.entries.toList()
      ..sort((a, b) => a.slotHour.compareTo(b.slotHour));
    final logs = _workouts.exerciseLogs
        .where((log) => _sameDay(log.timestamp, date))
        .toList();

    final buffer = StringBuffer()
      ..writeln(
        'Day log for ${_dateKey(date)}: '
        '${day.caloriesConsumed}/${day.calorieGoal} kcal, '
        '${day.waterConsumedMl}/${day.waterGoalMl} ml water, '
        '${day.sleepMinutes}/${day.restGoalMinutes} min rest.',
      );

    if (entries.isEmpty) {
      buffer.writeln('No diet entries.');
    } else {
      buffer.writeln('Diet entries (${entries.length}):');
      for (final entry in entries.take(maxItemsPerCall)) {
        final workoutDetails = entry.type == DietActivityType.workout
            ? <String>[
                if (entry.targetMuscle != null)
                  'target muscle ${_clip(entry.targetMuscle!, 60)}',
                if (entry.exercisesPerformed != null)
                  'exercises ${_clip(entry.exercisesPerformed!, 160)}',
                if (entry.workoutDurationMinutes != null)
                  'duration ${entry.workoutDurationMinutes} min',
              ].join(', ')
            : '';
        buffer.writeln(
          '- ${slotLabel(entry.slotHour)} | '
          '${dietActivityTypeLabel(entry.type)} | '
          '${_clip(entry.label, 60)} | ${entry.calories} kcal'
          '${entry.waterMl > 0 ? ' | ${entry.waterMl} ml' : ''}'
          '${entry.sleepMinutes > 0 ? ' | ${entry.sleepMinutes} min rest' : ''}'
          '${workoutDetails.isEmpty ? '' : ' | $workoutDetails'}',
        );
      }
      if (entries.length > maxItemsPerCall) {
        buffer.writeln('- … ${entries.length - maxItemsPerCall} more.');
      }
    }

    if (logs.isEmpty) {
      buffer.writeln('No workout logs.');
    } else {
      buffer.writeln('Workout logs (${logs.length}):');
      for (final log in logs.take(maxItemsPerCall)) {
        buffer.writeln(
          '- ${_clip(log.exerciseName, 60)} | ${log.sets.length} sets | '
          'top ${_formatNumber(log.maxWeight)} kg',
        );
      }
      if (logs.length > maxItemsPerCall) {
        buffer.writeln('- … ${logs.length - maxItemsPerCall} more.');
      }
    }

    return ToolResult.success(buffer.toString().trimRight());
  }

  Future<ToolResult> _getPerformanceGrade(Map<String, dynamic> args) async {
    final date = _resolveDate(_arg(args, 'date'));
    final report = PerformanceGradingEngine().evaluate(date: date);

    final buffer = StringBuffer()
      ..writeln('Performance grade for ${_dateKey(date)}:');
    for (final scope in report.scopes) {
      buffer.writeln('${scope.scope.name.toUpperCase()}:');
      for (final metric in scope.metrics) {
        final pct = metric.achievementPercent == null
            ? ''
            : ' (${metric.achievementPercent!.toStringAsFixed(0)}%)';
        buffer.writeln('  ${metric.metric.name}: ${metric.grade}$pct');
      }
    }
    return ToolResult.success(
      buffer.toString().trimRight(),
      data: {
        'date': _dateKey(date),
        'scopes': report.scopes.map((scope) {
          return {
            'scope': scope.scope.name,
            'metrics': scope.metrics
                .map(
                  (m) => {
                    'metric': m.metric.name,
                    'grade': m.grade,
                    'achievementPercent': m.achievementPercent,
                  },
                )
                .toList(),
          };
        }).toList(),
      },
    );
  }

  Future<ToolResult> _searchKnowledge(Map<String, dynamic> args) async {
    final query = _requiredString(args, 'query', max: 200);
    await _kb.ensureInitialized();
    final results = await _kb.retrieve(query, k: 5);
    if (results.isEmpty) {
      return ToolResult.success('No knowledge base entries matched "$query".');
    }
    final buffer = StringBuffer()
      ..writeln('Knowledge base results for "$query":');
    for (final result in results.take(maxItemsPerCall)) {
      final entry = result.entry;
      buffer.writeln(
        '- [${entry.type.name}] ${_clip(entry.title, 80)}: '
        '${_clip(entry.text.replaceAll(RegExp(r'\s+'), ' '), 300)}',
      );
    }
    return ToolResult.success(buffer.toString().trimRight());
  }

  // -------------------------------------------------------------------
  // Coercion helpers
  // -------------------------------------------------------------------

  /// Resolves the app's hourly slot model plus named meal synonyms.
  static int resolveSlot(Object? raw, {String field = 'slot'}) {
    if (raw == null) {
      throw ToolArgumentException('Missing "$field".');
    }
    if (raw is num) {
      return _validateSlot(raw.toInt(), raw, field);
    }

    final text = raw.toString().trim().toLowerCase();
    if (text.isEmpty) {
      throw ToolArgumentException('Missing "$field".');
    }

    final named = slotSynonyms[text];
    if (named != null) return named;

    final cleaned = text.replaceFirst(RegExp(r'^(slot|at|by)\s+'), '');
    final twelveHour = RegExp(r'^(\d{1,2})(?::(\d{2}))?\s*(am|pm)$')
        .firstMatch(cleaned);
    if (twelveHour != null) {
      var hour = int.parse(twelveHour.group(1)!);
      final meridiem = twelveHour.group(3)!;
      if (meridiem == 'pm' && hour < 12) hour += 12;
      if (meridiem == 'am' && hour == 12) hour = 0;
      return _validateSlot(hour, raw, field);
    }

    final hourMatch = RegExp(r'^(\d{1,2})(?::\d{2})?').firstMatch(cleaned);
    if (hourMatch != null) {
      return _validateSlot(int.parse(hourMatch.group(1)!), raw, field);
    }

    throw ToolArgumentException(
      'Invalid $field "$raw". Use an hour 0-23 or one of: '
      '${slotSynonyms.keys.join(', ')}.',
    );
  }

  static int _validateSlot(int hour, Object? raw, String field) {
    // 24 one-hour slots is the real diet model.
    if (hour < 0 || hour > 23) {
      throw ToolArgumentException(
        'Invalid $field "$raw": slots must be 0-23 (got $hour).',
      );
    }
    return hour;
  }

  DateTime _resolveDate(Object? raw) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (raw == null) return today;

    final text = raw.toString().trim().toLowerCase();
    if (text.isEmpty || text == 'today' || text == 'now') return today;
    if (text == 'yesterday') return today.subtract(const Duration(days: 1));
    if (text == 'tomorrow') return today.add(const Duration(days: 1));

    final daysAgo = RegExp(r'^(\d+)\s+days?\s+ago$').firstMatch(text);
    if (daysAgo != null) {
      return today.subtract(Duration(days: int.parse(daysAgo.group(1)!)));
    }
    final daysAhead = RegExp(r'^in\s+(\d+)\s+days?$').firstMatch(text);
    if (daysAhead != null) {
      return today.add(Duration(days: int.parse(daysAhead.group(1)!)));
    }

    final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
    if (iso != null) {
      return _validatedDate(
        int.parse(iso.group(1)!),
        int.parse(iso.group(2)!),
        int.parse(iso.group(3)!),
        raw,
      );
    }

    final dayFirst = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$')
        .firstMatch(text);
    if (dayFirst != null) {
      return _validatedDate(
        int.parse(dayFirst.group(3)!),
        int.parse(dayFirst.group(2)!),
        int.parse(dayFirst.group(1)!),
        raw,
      );
    }

    throw ToolArgumentException(
      'Could not understand date "$raw". Use YYYY-MM-DD, today, yesterday '
      'or tomorrow.',
    );
  }

  static DateTime _validatedDate(int year, int month, int day, Object? raw) {
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      throw ToolArgumentException('Invalid date "$raw".');
    }
    return parsed;
  }

  Object? _arg(Map<String, dynamic> args, String key) {
    if (args.containsKey(key)) return args[key];
    final parts = key.split('_');
    final camel =
        parts.first +
        parts
            .skip(1)
            .map(
              (part) => part.isEmpty
                  ? ''
                  : '${part[0].toUpperCase()}${part.substring(1)}',
            )
            .join();
    return args[camel];
  }

  String _requiredString(
    Map<String, dynamic> args,
    String key, {
    required int max,
  }) {
    final value = _optionalString(args, key, max: max);
    if (value == null) {
      throw ToolArgumentException('Missing or empty "$key".');
    }
    return value;
  }

  String? _optionalString(
    Map<String, dynamic> args,
    String key, {
    required int max,
  }) {
    final value = _arg(args, key);
    if (value == null) return null;
    if (value is Map || value is List) {
      throw ToolArgumentException('"$key" must be text.');
    }
    final text = value.toString().trim();
    return text.isEmpty ? null : _clip(text, max);
  }

  int? _optionalInt(
    Map<String, dynamic> args,
    String key, {
    required int min,
    required int max,
  }) {
    final value = _coerceNumber(_arg(args, key), key);
    if (value == null) return null;
    if (value < min || value > max) {
      throw ToolArgumentException('"$key" must be between $min and $max.');
    }
    return value.round();
  }

  double? _optionalDouble(
    Map<String, dynamic> args,
    String key, {
    required double min,
    required double max,
  }) {
    final value = _coerceNumber(_arg(args, key), key);
    if (value == null) return null;
    if (value < min || value > max) {
      throw ToolArgumentException('"$key" must be between $min and $max.');
    }
    return value.toDouble();
  }

  bool? _optionalBool(
    Map<String, dynamic> args,
    String key, {
    required int min,
    required int max,
  }) {
    final value = _arg(args, key);
    if (value == null) return null;
    if (value is bool) return value;
    // Handle string "true"/"false" from model output.
    final text = value.toString().trim().toLowerCase();
    if (text == 'true') return true;
    if (text == 'false') return false;
    return null;
  }

  num? _coerceNumber(Object? raw, String key) {
    if (raw == null) return null;
    if (raw is num) return raw;
    final text = raw.toString().trim().replaceAll(',', '.');
    final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(text);
    if (match == null) {
      throw ToolArgumentException('"$key" must be a number, got "$raw".');
    }
    return num.tryParse(match.group(0)!);
  }

  String _countText(Object? raw, String suffix, String fallback) {
    if (raw == null) return fallback;
    if (raw is num) return '${_formatNumber(raw)} $suffix';
    final text = raw.toString().trim();
    if (text.isEmpty) return fallback;
    if (RegExp(r'[a-zA-Z-]').hasMatch(text)) return _clip(text, 30);
    final number = _coerceNumber(text, suffix);
    return number == null ? fallback : '${_formatNumber(number)} $suffix';
  }

  String? _normalizeUnit(String? raw) {
    if (raw == null) return null;
    const aliases = {
      'g': 'g',
      'gram': 'g',
      'grams': 'g',
      'mg': 'mg',
      'ml': 'ml',
      'millilitre': 'ml',
      'milliliter': 'ml',
      'pcs': 'pcs',
      'pc': 'pcs',
      'piece': 'pcs',
      'pieces': 'pcs',
      'count': 'pcs',
    };
    final key = raw.toLowerCase().trim();
    return aliases[key] ?? _clip(key, 12);
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _newFoodId() =>
      'd-agent-${DateTime.now().microsecondsSinceEpoch}';

  static String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  static String _formatNumber(num value) {
    if (value == value.roundToDouble()) return value.round().toString();
    return value
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  static String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';
}

/// Formats a date as `YYYY-MM-DD HH:mm` for interval text in tool results.
String _timestampText(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '${date.year}-$month-$day $hour:$minute';
}
