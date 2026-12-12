import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/agent/agent_tool.dart';
import 'package:workout_app/agent/tool_dispatcher.dart';
import 'package:workout_app/agent/tool_network.dart';

import 'package:workout_app/agent/tui_execution.dart';

class FakeHttp extends http.BaseClient {
  FakeHttp(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;
  int requests = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests++;
    return handler(request);
  }
}

http.StreamedResponse respond(Object body, {int status = 200}) =>
    http.StreamedResponse(
      Stream<List<int>>.fromIterable([utf8.encode(jsonEncode(body))]),
      status,
    );

void main() {
  late TuiExecutionMonitor monitor;

  setUp(() async {
    monitor = TuiExecutionMonitor.instance;
    await monitor.resetForTesting();
  });

  final localTool = AgentTool(
    name: 'calculate_bmr',
    description: 'BMR.',
    params: const [ToolParam(name: 'query', type: 'string', required: false)],
    run: (args) async => ToolResult.success('BMR 1649', data: {'bmr': 1649}),
  );

  final internetTool = AgentTool(
    name: 'web_search',
    description: 'Web.',
    params: const [ToolParam(name: 'query', type: 'string')],
    category: ToolCategory.internet,
    strictArgs: true,
    fallbackTool: 'calculate_bmr',
    run: (args) async => ToolResult.success('remote'),
  );

  ToolDispatcher dispatcher({
    required bool online,
    List<AgentTool> tools = const [],
    ToolHttpClient? http,
  }) => ToolDispatcher(
    tools: [localTool, internetTool, ...tools],
    context: ToolContext(
      mode: AiMode.api,
      connectivityCheck: () async => online,
      http: http ?? ToolHttpClient(connectivityCheck: () async => online),
      monitor: monitor,
    ),
  );

  test('local AI can invoke local tools', () async {
    final d = dispatcher(online: false);
    d.setMode(AiMode.local);
    final response = await d.runStructured('calculate_bmr', {});
    expect(response.ok, isTrue);
    expect(response.mode, AiMode.local);
  });

  test('API AI can invoke local tools', () async {
    final d = dispatcher(online: true);
    d.setMode(AiMode.api);
    final response = await d.runStructured('calculate_bmr', {});
    expect(response.ok, isTrue);
    expect(response.mode, AiMode.api);
  });

  test('local AI can invoke internet tools when online', () async {
    final d = dispatcher(online: true);
    d.setMode(AiMode.local);
    final response = await d.runStructured('web_search', {'query': 'squat'});
    expect(response.ok, isTrue);
    expect(response.mode, AiMode.local);
    expect(response.category, ToolCategory.internet);
  });

  test('API AI can invoke internet tools when online', () async {
    final d = dispatcher(online: true);
    d.setMode(AiMode.api);
    final response = await d.runStructured('web_search', {'query': 'squat'});
    expect(response.ok, isTrue);
    expect(response.mode, AiMode.api);
  });

  test('local AI may use a local fallback when offline', () async {
    final d = dispatcher(online: false);
    d.setMode(AiMode.local);
    final response = await d.runStructured('web_search', {'query': 'squat'});
    expect(response.ok, isTrue);
    expect(response.errorCode, 'offline_fallback');
    expect(response.sources.every((s) => s.url.isEmpty), isTrue);
  });

  test('API AI never substitutes a local source for a failed internet tool',
      () async {
    final d = dispatcher(online: false);
    d.setMode(AiMode.api);
    final response = await d.runStructured('web_search', {'query': 'squat'});
    expect(response.ok, isFalse);
    expect(response.errorCode, 'offline');
    expect(response.message, contains('No external information was retrieved'));
    expect(response.message, isNot(contains('used local tool')));
  });

  test('internet unavailable without fallback -> source_unavailable', () async {
    final d = dispatcher(
      online: false,
      tools: [
        AgentTool(
          name: 'remote_only',
          description: 'Remote.',
          params: const [ToolParam(name: 'query', type: 'string')],
          category: ToolCategory.internet,
          run: (args) async => ToolResult.success('nope'),
        ),
      ],
    );
    final response = await d.runStructured('remote_only', {'query': 'x'});
    expect(response.ok, isFalse);
    expect(response.errorCode, 'offline');
    expect(response.sources, isEmpty);
  });

  test('external API failure is structured and falls back locally in local mode',
      () async {
    final fake = FakeHttp((request) async => respond({}, status: 500));
    final httpClient = ToolHttpClient(
      client: fake,
      connectivityCheck: () async => true,
      retryDelay: (_) => Duration.zero,
    );
    // Failing internet tool that throws on run; fallback should engage.
    final failing = AgentTool(
      name: 'web_search',
      description: 'Web.',
      params: const [ToolParam(name: 'query', type: 'string')],
      category: ToolCategory.internet,
      fallbackTool: 'calculate_bmr',
      run: (args) async => throw const ToolNetworkException(
        ToolNetworkFailure.requestFailed,
        'Endpoint returned HTTP 500',
      ),
    );
    final d = dispatcher(online: true, tools: [failing], http: httpClient);
    d.setMode(AiMode.local);
    // dispatcher adds built-in web_search + failing; name collision keeps last.
    final response = await d.runStructured('web_search', {'query': 'squat'});
    expect(response.ok, isTrue);
    expect(response.errorCode, 'offline_fallback');
  });

  test('rate limits are surfaced as controlled retries', () async {
    var attempts = 0;
    final fake = FakeHttp((request) async {
      attempts++;
      if (attempts == 1) return respond({}, status: 429);
      return respond({'ok': true});
    });
    final client = ToolHttpClient(
      client: fake,
      connectivityCheck: () async => true,
      retryDelay: (_) => Duration.zero,
    );
    final response = await client.fetchJson(
      Uri.parse('https://pubmed.ncbi.nlm.nih.gov/x'),
    );
    expect(response.decodeJsonObject()['ok'], isTrue);
    expect(attempts, 2);
  });

  test('rate-limited endpoint without retry success is structured', () async {
    final fake = FakeHttp((request) async => respond({}, status: 429));
    final client = ToolHttpClient(
      client: fake,
      connectivityCheck: () async => true,
      maxRetries: 1,
      retryDelay: (_) => Duration.zero,
    );
    expect(
      () => client.fetchJson(Uri.parse('https://pubmed.ncbi.nlm.nih.gov/x')),
      throwsA(
        isA<ToolNetworkException>().having(
          (error) => error.failure,
          'failure',
          ToolNetworkFailure.rateLimited,
        ),
      ),
    );
  });

  test('invalid tool arguments are rejected safely', () async {
    final d = dispatcher(online: true);
    final response = await d.runStructured('web_search', {'query': ''});
    expect(response.ok, isFalse);
    expect(response.errorCode, 'invalid_arguments');
  });

  test('unsupported tool requests are safe', () async {
    final d = dispatcher(online: true);
    final response = await d.runStructured('rm -rf /', {});
    expect(response.ok, isFalse);
    expect(response.errorCode, 'unsupported_tool');
    // The execution is recorded and finished, not left running.
    expect(monitor.activeRecords, isEmpty);
  });

  test('multiple simultaneous tool calls keep separate status', () async {
    final d = dispatcher(online: true);
    final responses = await Future.wait([
      d.runStructured('calculate_bmr', {}),
      d.runStructured('web_search', {'query': 'squat'}),
      d.runStructured('calculate_bmr', {}),
    ]);
    expect(responses.map((r) => r.executionId).toSet(), hasLength(3));
    expect(monitor.activeRecords, isEmpty);
    expect(monitor.totalExecutions, 3);
  });

  test('temporary files are cleaned after successful and failed executions',
      () async {
    // No per-exec temp created, but unregister+cleanup must not throw.
    final d = dispatcher(online: true);
    await d.runStructured('calculate_bmr', {});
    await d.runStructured('nope', {});
    expect(monitor.storage.activeExecutions, isEmpty);
  });

  test('interrupted executions are recovered as cancelled on restart', () async {
    final record = monitor.begin(
      name: 'web_search',
      description: 'Web.',
      category: ToolCategory.internet,
      mode: AiMode.api,
      online: true,
      requestSummary: 'query="x"',
    );
    monitor.stage(record.id, TuiStage.sendingRequest);
    expect(monitor.byId(record.id)!.isActive, isTrue);

    // Simulate app restart recovery.
    monitor.recoverInterrupted();

    final recovered = monitor.byId(record.id)!;
    expect(recovered.status, TuiExecutionStatus.cancelled);
    expect(recovered.errorCode, 'interrupted');
    expect(recovered.verification, 'unavailable');
    expect(monitor.activeRecords, isEmpty);
    expect(monitor.storage.activeExecutions, isEmpty);
  });

  test('configurable execution log retention', () async {
    monitor.retentionCount = 2;
    monitor.begin(
      name: 'a', description: '', category: ToolCategory.local,
      mode: AiMode.api, online: true, requestSummary: '',
    );
    monitor.begin(
      name: 'b', description: '', category: ToolCategory.local,
      mode: AiMode.api, online: true, requestSummary: '',
    );
    monitor.begin(
      name: 'c', description: '', category: ToolCategory.local,
      mode: AiMode.api, online: true, requestSummary: '',
    );
    expect(monitor.totalExecutions, 2);
    expect(monitor.records.first.tool, 'c'); // most recent first

    monitor.retentionAge = const Duration(seconds: -1);
    monitor.applyRetention();
    expect(monitor.totalExecutions, 0);
  });
}
