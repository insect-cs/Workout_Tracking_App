import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/agent_tools_app.dart';
import 'package:workout_app/models/diet_models.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/diet_state.dart';
import 'package:workout_app/state/workout_state.dart';

void main() {
  late AppAgentTools tools;

  setUp(() async {
    await LocalStore.instance.resetForTesting();
    DietState.instance.reset();
    await DietState.instance.ensureLoaded();
    await WorkoutState.instance.reload(withDemoData: false);
    tools = AppAgentTools();
  });

  test('tools expose add_water and q_and_a', () {
    final names = tools.tools.map((tool) => tool.name).toList();
    expect(names, contains('add_water'));
    expect(names, contains('q_and_a'));
  });

  test('add_water with a slot creates only a water entry', () async {
    final result = await tools.run('add_water', {
      'slot': 9,
      'ml': 500,
      'date': '2026-01-05',
    });
    expect(result.ok, isTrue);
    expect(result.message, contains('500 ml water'));
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final waterEntries = day.entries
        .where((entry) => entry.type == DietActivityType.water)
        .toList();
    expect(waterEntries, hasLength(1));
    expect(waterEntries.single.slotHour, 9);
    expect(waterEntries.single.waterMl, 500);
    expect(waterEntries.single.calories, 0);
    // Water never lands in a food entry.
    expect(day.entries.where((entry) => entry.type == DietActivityType.food), isEmpty);
    expect(day.waterConsumedMl, 500);
  });

  test('add_water splits a total ml equally between the start and end slots',
      () async {
    final result = await tools.run('add_water', {
      'ml': 1000,
      'start': '2026-01-05T08:30',
      'end': '2026-01-05T14:15',
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final waterEntries = day.entries
        .where((entry) => entry.type == DietActivityType.water)
        .toList();
    expect(waterEntries.map((entry) => entry.slotHour), [8, 14]);
    expect(waterEntries.map((entry) => entry.waterMl), [500, 500]);
    expect(day.waterConsumedMl, 1000);
  });

  test('add_water with an odd total keeps the extra ml in the first slot',
      () async {
    await tools.run('add_water', {
      'ml': 501,
      'start': '2026-01-05T08:30',
      'end': '2026-01-05T14:15',
    });
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final waterEntries = day.entries
        .where((entry) => entry.type == DietActivityType.water)
        .toList();
    expect(waterEntries.map((entry) => entry.waterMl), [251, 250]);
  });

  test('add_water without ml, slot, start or end fails', () async {
    final result = await tools.run('add_water', {'date': '2026-01-05'});
    expect(result.ok, isFalse);
    expect(result.message, contains('Missing "ml"'));
  });

  test('add_water start without end fails', () async {
    final result = await tools.run('add_water', {
      'ml': 500,
      'start': '2026-01-05T08:30',
    });
    expect(result.ok, isFalse);
  });

  test('add_water accepts waterMl as an alias for ml', () async {
    final result = await tools.run('add_water', {
      'slot': 7,
      'waterMl': 300,
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime.now());
    expect(day.waterConsumedMl, 300);
  });
}
