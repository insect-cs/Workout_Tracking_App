import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:workout_app/agent/agent_tools_app.dart';
import 'package:workout_app/agent/agent_history_store.dart';
import 'package:workout_app/agent/tui_execution.dart';
import 'package:workout_app/agent/tool_library_internet.dart';
import 'package:workout_app/agent/tool_network.dart';
import 'package:workout_app/main.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/diet_export_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/diet_state.dart';
import 'package:workout_app/state/navigation_preferences.dart';
import 'package:workout_app/state/session_state.dart';
import 'package:workout_app/screens/agent_chat_screen.dart';
import 'package:workout_app/theme/theme_controller.dart';

class FakeHttp extends http.BaseClient {
  FakeHttp(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse respondText(String body) => http.StreamedResponse(
      Stream<List<int>>.fromIterable([utf8.encode(body)]),
      200,
      headers: {'content-type': 'text/html'},
    );

void main() {
  // ---------- unit tests ----------
  test('log_sleep entry details are readable intervals', () async {
    await LocalStore.instance.resetForTesting();
    DietState.instance.reset();
    await DietState.instance.ensureLoaded();
    final tools = AppAgentTools();
    final result = await tools.run('log_sleep', {
      'start': '2026-01-05T22:30',
      'end': '2026-01-06T06:15',
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    expect(day.entries, isNotEmpty);
    for (final entry in day.entries) {
      expect(entry.detail, isNot(contains('Closure')));
      expect(entry.detail, contains(' - '));
      expect(
        entry.detail,
        matches(RegExp(r'\d{4}-\d{2}-\d{2} \d{2}:\d{2} - ')),
      );
    }
  });

  test('diet export graph data reflects agent-created food, water and sleep',
      () async {
    await LocalStore.instance.resetForTesting();
    DietState.instance.reset();
    await DietState.instance.ensureLoaded();
    final tools = AppAgentTools();
    await tools.run('add_food', {
      'slot': 8,
      'name': 'Breakfast',
      'calories': 1500,
      'date': '2026-01-05',
    });
    await tools.run('add_water', {
      'slot': 9,
      'ml': 1250,
      'date': '2026-01-05',
    });
    final sleep = await tools.run('log_sleep', {
      'start': '2026-01-05T22:30',
      'end': '2026-01-06T06:15',
    });
    expect(sleep.ok, isTrue);

    final summary = DietState.instance.buildSummary(DateTime(2026, 1, 5));
    final csv = DietExportService.buildCsv(summary);
    expect(csv, isNot(contains('Closure')));
    final graphSection = csv.substring(csv.indexOf('GRAPH DATA'));
    final rows = graphSection
        .split('\n')
        .where((line) => line.startsWith('2026-01-05'))
        .toList();
    expect(rows, isNotEmpty);
    for (final row in rows) {
      expect(row, contains('1500'));
      expect(row, contains('1250'));
      expect(row, contains('1.5'));
    }
    expect(csv, contains('2026-01-05,2000,1500,2500,1250,8h,1h 30m,4,Yes'));
  });

  test('q_and_a searches Google on the device internet', () async {
    final html = '''
      <a href="/url?q=${Uri.encodeComponent('https://en.wikipedia.org/wiki/Water')}">Water</a>
      <span class="IsZvec">Water is essential for life.</span>
    ''';
    final httpClient = ToolHttpClient(
      client: FakeHttp((request) async => respondText(html)),
      connectivityCheck: () async => true,
    );
    final tools = InternetToolLibrary(
      http: httpClient,
      now: () => DateTime.utc(2026, 1, 2),
    );
    final result = await tools.run('q_and_a', {
      'query': 'why is water essential',
    });
    expect(result.ok, isTrue);
    expect(result.sources, hasLength(1));
    expect(result.sources.single.url, 'https://en.wikipedia.org/wiki/Water');
    expect(result.data!['query'], 'why is water essential');
    expect(result.message, contains('why is water essential'));
  });

  // ---------- widget tests for the Minimal dock ----------
  setUp(() async {
    await AgentHistoryStore.instance.resetForTesting();
    await TuiExecutionMonitor.instance.resetForTesting();
    await LocalStore.instance.resetForTesting();
    await ApiKeyStore.instance.resetForTesting();
    SessionState.resetForTesting();
    ThemeController.mode.value = ThemeMode.dark;
    ThemeController.seed.value = ThemeController.palettes.first.seed;
    ThemeController.paletteName.value = ThemeController.palettes.first.name;
    await NavigationPreferences.reload();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const WorkoutTrackingApp());
    await tester.pumpAndSettle();
  }

  Future<void> createNewUser(WidgetTester tester) async {
    await tester.tap(find.text('Continue as new user'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as new user'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('name-field')), 'Alex');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gender-male')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('name-next')));
    await tester.pumpAndSettle();
  }

  testWidgets('minimal dock is hidden while the agent route is on top',
      (tester) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await tester.tap(find.byKey(const Key('profile-avatar-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('minimal-floating-navigation')), findsOneWidget);

    await tester.tap(find.text('AI Agent mode'));
    await tester.pumpAndSettle();
    expect(find.byType(AgentChatScreen), findsOneWidget);
    expect(find.byKey(const Key('minimal-floating-navigation')), findsNothing);
  });
}
