import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/agent/agent_llm.dart';
import 'package:workout_app/agent/agent_service.dart';
import 'package:workout_app/agent/agent_tool.dart';
import 'package:workout_app/agent/agent_tools_app.dart';

/// Scripted backend: returns [responses] in order, then a plain reply.
class FakeLlm extends AgentLlm {
  FakeLlm(this.responses, {this.local = false});

  final List<String> responses;
  final bool local;
  final List<String> prompts = [];
  final List<String?> systems = [];
  int _index = 0;

  @override
  AiMode get mode => local ? AiMode.local : AiMode.api;

  @override
  bool get isLocal => local;

  @override
  String? get unavailableReason => null;

  @override
  Future<bool> isReady() async => true;

  @override
  Future<String> complete(String prompt, {String? system}) async {
    prompts.add(prompt);
    systems.add(system);
    final index = _index++;
    if (index >= responses.length) return '{"reply":"done"}';
    return responses[index];
  }
}

class FakeAppTools extends AppAgentTools {
  FakeAppTools() : super();

  final List<String> calls = [];
  final List<Map<String, dynamic>> argLog = [];
  final List<PendingAction> confirmed = [];

  /// When true, the first call to `add_food` misses a required name and the
  /// next (corrected) call succeeds.
  bool failFirstAddFood = false;

  @override
  List<AgentTool> get tools => [
    AgentTool(
      name: 'add_food',
      description: 'Add food.',
      params: const [ToolParam(name: 'slot', type: 'number|string')],
      run: (args) async => ToolResult.success('ran add_food'),
    ),
    AgentTool(
      name: 'save_workout',
      description: 'Save workout.',
      params: const [ToolParam(name: 'name', type: 'string')],
      run: (args) async => ToolResult.success('ran save_workout'),
    ),
    AgentTool(
      name: 'remove_food',
      description: 'Remove food.',
      params: const [ToolParam(name: 'name', type: 'string')],
      isDestructive: true,
      run: (args) async => ToolResult.success('ran remove_food'),
    ),
  ];

  @override
  Future<ToolResult> run(String name, Map<String, dynamic> args) async {
    calls.add(name);
    argLog.add(args);
    if (failFirstAddFood && name == 'add_food') {
      failFirstAddFood = false;
      return ToolResult.failure('Missing or empty "name".');
    }
    if (name == 'remove_food') {
      return ToolResult.pending(
        PendingAction(
          toolName: name,
          args: args,
          summary: 'Remove "${args['name']}"?',
        ),
      );
    }
    return ToolResult.success('ran $name');
  }

  @override
  Future<ToolResult> confirm(PendingAction action) async {
    confirmed.add(action);
    return ToolResult.success('confirmed ${action.toolName}');
  }
}

void main() {
  late FakeAppTools appTools;

  AgentService buildService(FakeLlm llm, {String? knowledge}) => AgentService(
    llm: llm,
    appTools: appTools,
    knowledgeLookup: (query, {required int maxChars}) async => knowledge,
    now: () => DateTime(2026, 11, 29, 10, 30),
  );

  setUp(() {
    appTools = FakeAppTools();
  });

  test('single tool call then reply', () async {
    final llm = FakeLlm([
      '{"tool_calls":[{"name":"save_workout","args":{"name":"Push"}}]}',
      '{"reply":"Saved Push."}',
    ]);
    final service = buildService(llm);

    final result = await service.send('save a push workout');

    expect(result.reply, 'Saved Push.');
    expect(result.toolActions, hasLength(1));
    expect(result.toolActions.single.name, 'save_workout');
    expect(result.toolActions.single.result, 'OK: ran save_workout');
    expect(appTools.calls, ['save_workout']);
    expect(llm.systems, isNotEmpty);
    expect(llm.systems.first, contains('2026-11-29'));
  });

  test('multiple tool calls in one object run in order', () async {
    final llm = FakeLlm([
      '{"tool_calls":['
          '{"name":"add_food","args":{"slot":"breakfast"}},'
          '{"name":"save_workout","args":{"name":"Legs"}}'
          ']}',
      '{"reply":"Both done."}',
    ]);
    final service = buildService(llm);

    final result = await service.send('do two things');

    expect(result.reply, 'Both done.');
    expect(result.toolActions, hasLength(2));
    expect(appTools.calls, ['add_food', 'save_workout']);
  });

  test('tool error is fed back and the corrected call succeeds', () async {
    appTools.failFirstAddFood = true;
    final llm = FakeLlm([
      '{"tool_calls":[{"name":"add_food","args":{"slot":"lunch"}}]}',
      '{"tool_calls":[{"name":"add_food","args":{"slot":"lunch","name":"Rice"}}]}',
      '{"reply":"Added rice."}',
    ]);
    final service = buildService(llm);

    final result = await service.send('add rice to lunch');

    expect(result.reply, 'Added rice.');
    expect(appTools.calls, ['add_food', 'add_food']);
    expect(result.toolActions.first.result, 'ERROR: Missing or empty "name".');
    expect(llm.prompts[1], contains('ERROR: Missing or empty'));
  });

  test('loop guard stops an identical repeated call', () async {
    const repeated =
        '{"tool_calls":[{"name":"add_food","args":{"slot":"lunch"}}]}';
    final llm = FakeLlm([repeated, repeated]);
    final service = buildService(llm);

    final result = await service.send('add lunch');

    expect(result.reply, contains('same action was requested twice'));
    expect(appTools.calls, hasLength(1));
  });

  test('stops after max iterations', () async {
    final llm = FakeLlm([
      for (var index = 0; index < 6; index++)
        '{"tool_calls":[{"name":"add_food","args":{"slot":"lunch",'
            '"name":"Item $index"}}]}',
    ]);
    final service = buildService(llm);

    final result = await service.send('add lots of food');

    expect(result.reply, contains('stopped after 5 steps'));
    expect(appTools.calls, hasLength(5));
  });

  test('destructive call is pending, then confirm executes it', () async {
    final llm = FakeLlm([
      '{"tool_calls":[{"name":"remove_food","args":{"name":"Oats"}}]}',
    ]);
    final service = buildService(llm);

    final pending = await service.send('remove oats');
    expect(pending.pendingAction, isNotNull);
    expect(pending.reply, contains('Confirmation required'));
    expect(service.hasPendingAction, isTrue);
    expect(appTools.confirmed, isEmpty);

    final confirmed = await service.confirm();
    expect(confirmed.reply, 'OK: confirmed remove_food');
    expect(appTools.confirmed, hasLength(1));
    expect(service.hasPendingAction, isFalse);
  });

  test('destructive call can be cancelled without running', () async {
    final llm = FakeLlm([
      '{"tool_calls":[{"name":"remove_food","args":{"name":"Oats"}}]}',
    ]);
    final service = buildService(llm);

    await service.send('remove oats');
    final cancelled = await service.cancel();

    expect(cancelled.reply, contains('Cancelled'));
    expect(appTools.confirmed, isEmpty);
    expect(service.hasPendingAction, isFalse);
  });

  test('plain text output becomes a normal reply', () async {
    final llm = FakeLlm(['I can only answer in words.']);
    final service = buildService(llm);

    final result = await service.send('hello');

    expect(result.reply, 'I can only answer in words.');
    expect(result.toolActions, isEmpty);
  });

  test('fenced and truncated JSON are recovered', () async {
    final llm = FakeLlm([
      '```json\n{"tool_calls":[{"name":"save_workout","args":{"name":"Arms"}}]}\n```',
      '```json\n{"reply":"Arms saved."}\n```',
    ]);
    final fenced = buildService(llm);
    final fencedResult = await fenced.send('save arms');
    expect(fencedResult.reply, 'Arms saved.');
    expect(appTools.calls, ['save_workout']);

    appTools = FakeAppTools();
    final truncatedLlm = FakeLlm([
      '{"tool_calls":[{"name":"add_food","args":{"slot":"dinner","name":"Soup"}}',
      '{"reply":"Soup added."}',
    ]);
    final truncated = buildService(truncatedLlm);
    final truncatedResult = await truncated.send('add soup to dinner');
    expect(truncatedResult.reply, 'Soup added.');
    expect(appTools.calls, ['add_food']);
  });

  test('question injects KB snippets into the system prompt', () async {
    final llm = FakeLlm(['{"reply":"About 1.6 g/kg."}']);
    final service = buildService(llm, knowledge: 'Protein: 1.6 g/kg.');

    final result = await service.send('how much protein do I need?');

    expect(result.reply, 'About 1.6 g/kg.');
    expect(llm.systems.single, contains('KNOWLEDGE:'));
    expect(llm.systems.single, contains('1.6 g/kg'));
  });

  test('local mode uses compact prompt and shorter history', () async {
    final llm = FakeLlm(['{"reply":"ok"}'], local: true);
    final service = buildService(llm);

    await service.send('hello');

    expect(llm.systems.single, contains('OUTPUT: one JSON object only'));
    expect(AgentService.localHistoryTurns, 6);
    expect(AgentService.apiHistoryTurns, 12);
  });
}
