import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/agent/agent_tool.dart';
import 'package:workout_app/agent/tui_execution.dart';
import 'package:workout_app/screens/home_screen.dart';
import 'package:workout_app/screens/tui_settings_screen.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/workout_state.dart';
import 'package:workout_app/theme/app_theme.dart';
import 'package:workout_app/widgets/tui_execution_panel.dart';

void useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 5000);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await LocalStore.instance.resetForTesting();
    await ApiKeyStore.instance.resetForTesting();
    await TuiExecutionMonitor.instance.resetForTesting();
  });

  testWidgets('Home screen shows the TUI Settings card and routes taps',
      (tester) async {
    useTallViewport(tester);
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: HomeScreen(
          state: WorkoutState(),
          onTabChange: (_) {},
          onNavigateToInput: (_) {},
          onOpenDiet: () {},
          onOpenKeys: () {},
          onOpenTui: () => opened = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TUI SETTINGS'), findsOneWidget);
    await tester.tap(find.text('TUI SETTINGS'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('TUI settings screen shows runtime, tools, stats and history',
      (tester) async {
    useTallViewport(tester);
    final tools = <AgentTool>[
      AgentTool(
        name: 'calculate_bmr',
        description: 'BMR',
        params: const [],
        run: (args) async => throw UnimplementedError(),
      ),
      AgentTool(
        name: 'web_search',
        description: 'Web',
        params: const [],
        category: ToolCategory.internet,
        run: (args) async => throw UnimplementedError(),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: TuiSettingsScreen(
          tools: tools,
          connectivityCheck: () async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('LIVE TOOL RUNTIME'), findsOneWidget);
    expect(find.textContaining('CONNECTIVITY'), findsOneWidget);
    expect(find.textContaining('LOCAL TOOLS'), findsOneWidget);
    expect(find.textContaining('INTERNET TOOLS'), findsOneWidget);
    expect(find.textContaining('> calculate_bmr'), findsOneWidget);
    expect(find.textContaining('> web_search'), findsOneWidget);
    expect(find.textContaining('EXECUTION STATISTICS'), findsOneWidget);
    expect(find.textContaining('STORAGE'), findsOneWidget);
    expect(find.text('EXECUTION HISTORY'), findsOneWidget);
    expect(find.text('Clear TUI Memory'), findsOneWidget);
  });

  testWidgets('Clear TUI Memory requires confirmation and wipes records',
      (tester) async {
    useTallViewport(tester);
    TuiExecutionMonitor.instance.begin(
      name: 'rag_search',
      description: 'RAG',
      category: ToolCategory.local,
      mode: AiMode.api,
      online: true,
      requestSummary: 'query="squat"',
    );
    expect(TuiExecutionMonitor.instance.totalExecutions, 1);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: TuiSettingsScreen(
          tools: const <AgentTool>[],
          connectivityCheck: () async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear TUI Memory'));
    await tester.pumpAndSettle();
    expect(find.text('Clear TUI memory?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await tester.pumpAndSettle();
    expect(TuiExecutionMonitor.instance.totalExecutions, 0);
  });

  testWidgets('execution panel expands with stages, target and sources',
      (tester) async {
    final record = TuiExecutionRecord(
      id: 'panel-test',
      tool: 'research_lookup',
      description: 'Research lookup',
      category: ToolCategory.internet,
      mode: AiMode.local,
      online: true,
      requestSummary: 'query="protein"',
      target: 'eutils.ncbi.nlm.nih.gov',
      status: TuiExecutionStatus.running,
      startedAt: DateTime.now(),
      stages: [
        TuiStageEvent(
          stage: TuiStage.checkingConnectivity,
          at: DateTime(2026, 1, 1, 10, 30),
        ),
        TuiStageEvent(
          stage: TuiStage.sendingRequest,
          at: DateTime(2026, 1, 1, 10, 30, 1),
          detail: 'approved endpoint',
        ),
      ],
      sources: const [],
      verification: 'not_checked',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: TuiExecutionPanel(record: record)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('> research_lookup'), findsOneWidget);
    expect(find.textContaining('Checking internet connectivity'), findsNothing);

    await tester.tap(find.text('> research_lookup'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Checking internet connectivity'), findsOneWidget);
    expect(find.textContaining('eutils.ncbi.nlm.nih.gov'), findsWidgets);
    expect(find.textContaining('mode: Local (GGUF)'), findsOneWidget);
    expect(find.textContaining('verify: not_checked'), findsOneWidget);
  });
}
