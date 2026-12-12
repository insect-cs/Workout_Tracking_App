import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/agent/agent_tool.dart';
import 'package:workout_app/agent/tool_dispatcher.dart';
import 'package:workout_app/agent/tool_network.dart';
import 'package:workout_app/agent/tool_source.dart';
import 'package:workout_app/agent/tui_execution.dart';

class FakeHttp extends http.BaseClient {
  FakeHttp(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;
  final List<http.BaseRequest> requests = <http.BaseRequest>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return handler(request);
  }
}

http.StreamedResponse textResponse(
  String body, {
  int status = 200,
  String? location,
}) => http.StreamedResponse(
  Stream<List<int>>.fromIterable([utf8.encode(body)]),
  status,
  headers: {'location': ?location},
);

void main() {
  late bool online;
  late FakeHttp client;
  late ToolHttpClient httpClient;

  setUp(() {
    online = false;
    client = FakeHttp((request) async => textResponse('{}'));
    httpClient = ToolHttpClient(
      client: client,
      connectivityCheck: () async => online,
      retryDelay: (_) => Duration.zero,
    );
  });

  ToolDispatcher dispatcher(List<AgentTool> tools) => ToolDispatcher(
    tools: tools,
    context: ToolContext(
      mode: AiMode.api,
      connectivityCheck: () async => online,
      http: httpClient,
    ),
  );

  final localTool = AgentTool(
    name: 'local_echo',
    description: 'Echoes a query locally.',
    params: const [ToolParam(name: 'query', type: 'string')],
    strictArgs: true,
    run: (args) async => ToolResult.success('local ${args['query']}'),
  );

  final internetTool = AgentTool(
    name: 'web_probe',
    description: 'Probes the web.',
    params: const [ToolParam(name: 'query', type: 'string')],
    category: ToolCategory.internet,
    strictArgs: true,
    fallbackTool: 'local_echo',
    run: (args) async => ToolResult.success('remote ${args['query']}'),
  );

  test('unknown tool returns a structured unsupported_tool error', () async {
    final result = await dispatcher(const []).runStructured('sudo', {});
    expect(result.ok, isFalse);
    expect(result.errorCode, 'unsupported_tool');
    expect(result.message, startsWith('ERROR:'));
  });

  test('strict arguments are validated before execution', () async {
    final result = await dispatcher([localTool]).runStructured('local_echo', {});
    expect(result.ok, isFalse);
    expect(result.errorCode, 'invalid_arguments');
    expect(result.message, contains('query'));
  });

  test('local tools work while offline', () async {
    final result = await dispatcher([localTool]).runStructured('local_echo', {
      'query': 'squat',
    });
    expect(result.ok, isTrue);
    expect(result.category, ToolCategory.local);
    expect(result.message, contains('local squat'));
  });

  test('local mode may fall back to a local tool when offline', () async {
    final d = dispatcher([localTool, internetTool]);
    d.setMode(AiMode.local);
    final result = await d.runStructured('web_probe', {'query': 'squat'});
    expect(result.ok, isTrue);
    expect(result.errorCode, 'offline_fallback');
    expect(result.message, contains('local squat'));
    expect(result.data['fallbackTool'], 'local_echo');
  });

  test('API mode does not use local fallback tools', () async {
    final d = dispatcher([localTool, internetTool]);
    d.setMode(AiMode.api);
    final result = await d.runStructured('web_probe', {'query': 'squat'});
    expect(result.ok, isFalse);
    expect(result.errorCode, 'offline');
    expect(result.message, isNot(contains('local squat')));
  });

  test('offline internet tool without a fallback reports source_unavailable',
      () async {
    final noFallback = AgentTool(
      name: 'remote_only',
      description: 'Remote only.',
      params: const [ToolParam(name: 'query', type: 'string')],
      category: ToolCategory.internet,
      strictArgs: true,
      run: (args) async => ToolResult.success('should not run'),
    );
    final result = await dispatcher([
      noFallback,
    ]).runStructured('remote_only', {'query': 'x'});
    expect(result.ok, isFalse);
    expect(result.errorCode, 'offline');
    expect(result.message, contains('No external information was retrieved'));
  });

  test('mode permissions are enforced for both AI modes', () async {
    final restricted = AgentTool(
      name: 'api_only',
      description: 'API only.',
      params: const [],
      allowedModes: const {AiMode.api},
      run: (args) async => ToolResult.success('ok'),
    );
    final tools = dispatcher([restricted]);
    expect((await tools.runStructured('api_only', {})).ok, isTrue);
    tools.setMode(AiMode.local);
    final result = await tools.runStructured('api_only', {});
    expect(result.ok, isFalse);
    expect(result.errorCode, 'mode_not_allowed');
  });

  test('structured results preserve source attribution', () async {
    final attributed = AgentTool(
      name: 'research',
      description: 'Research.',
      params: const [ToolParam(name: 'query', type: 'string')],
      category: ToolCategory.internet,
      run: (args) async => ToolResult.success(
        'Found a paper.',
        sources: [
          SourceAttribution(
            title: 'Study',
            url: 'https://pubmed.ncbi.nlm.nih.gov/123/',
            publisher: 'PubMed',
            publishedAt: DateTime.utc(2024, 3, 1),
            retrievedAt: DateTime.utc(2026, 1, 1),
          ),
        ],
      ),
    );
    online = true;
    final result = await dispatcher([attributed]).run('research', {
      'query': 'protein',
    });
    expect(result.ok, isTrue);
    expect(result.sources, hasLength(1));
    expect(result.sources.single.publisher, 'PubMed');
    expect(result.sources.single.publishedAt, DateTime.utc(2024, 3, 1));
    final json = result.data!;
    expect(json['tool'], 'research');
    expect(json['category'], 'internet');
    expect((json['sources'] as List).single['url'],
        'https://pubmed.ncbi.nlm.nih.gov/123/');
  });

  test('network client rejects http and unapproved hosts', () async {
    expect(
      () => httpClient.fetchText(Uri.parse('http://example.com/a')),
      throwsA(
        isA<ToolNetworkException>().having(
          (error) => error.failure,
          'failure',
          ToolNetworkFailure.badScheme,
        ),
      ),
    );
    expect(
      () => httpClient.fetchText(Uri.parse('https://evil.example/a')),
      throwsA(
        isA<ToolNetworkException>().having(
          (error) => error.failure,
          'failure',
          ToolNetworkFailure.unapprovedHost,
        ),
      ),
    );
  });

  test('network client blocks redirects to unapproved hosts', () async {
    online = true;
    final redirection = FakeHttp((request) async =>
        textResponse('', status: 302, location: 'https://evil.example/x'));
    final redirectClient = ToolHttpClient(
      client: redirection,
      connectivityCheck: () async => true,
    );
    expect(
      () => redirectClient.fetchText(
        Uri.parse('https://en.wikipedia.org/w/api.php'),
      ),
      throwsA(
        isA<ToolNetworkException>().having(
          (error) => error.failure,
          'failure',
          ToolNetworkFailure.redirectBlocked,
        ),
      ),
    );
  });

  test('network client retries transient failures and caps body size',
      () async {
    online = true;
    var attempts = 0;
    final flaky = FakeHttp((request) async {
      attempts++;
      if (attempts == 1) return textResponse('oops', status: 500);
      return textResponse('{"ok":true}');
    });
    final retryClient = ToolHttpClient(
      client: flaky,
      connectivityCheck: () async => true,
      retryDelay: (_) => Duration.zero,
    );
    final response = await retryClient.fetchJson(
      Uri.parse('https://en.wikipedia.org/w/api.php'),
    );
    expect(response.decodeJsonObject()['ok'], isTrue);
    expect(attempts, 2);

    final huge = FakeHttp((request) async => textResponse('x' * 5000));
    final capped = ToolHttpClient(
      client: huge,
      connectivityCheck: () async => true,
      maxBytes: 1024,
    );
    expect(
      () => capped.fetchText(Uri.parse('https://en.wikipedia.org/w/api.php')),
      throwsA(
        isA<ToolNetworkException>().having(
          (error) => error.failure,
          'failure',
          ToolNetworkFailure.tooLarge,
        ),
      ),
    );
  });

  test('dispatcher publishes live stages and redacts secrets from summaries',
      () async {
    final monitor = TuiExecutionMonitor.instance;
    await monitor.resetForTesting();
    final monitored = ToolDispatcher(
      tools: [localTool, internetTool],
      context: ToolContext(
        mode: AiMode.local,
        connectivityCheck: () async => false,
        http: httpClient,
        monitor: monitor,
      ),
    );

    final response = await monitored.runStructured('web_probe', {
      'query': 'squat',
      'api_key': 'super_secret_value',
    });
    final record = monitor.byId(response.executionId)!;

    expect(response.executionId, isNotEmpty);
    expect(record.mode, AiMode.local);
    expect(record.category, ToolCategory.internet);
    expect(record.online, isFalse);
    expect(record.status, TuiExecutionStatus.completed);
    expect(record.verification, 'local_source');
    expect(
      record.stages.map((stage) => stage.stage),
      contains(TuiStage.checkingConnectivity),
    );
    expect(record.requestSummary, contains('query="squat"'));
    expect(record.requestSummary, isNot(contains('super_secret_value')));
  });

  test('parallel calls keep separate execution ids and statuses', () async {
    final monitor = TuiExecutionMonitor.instance;
    await monitor.resetForTesting();
    final slow = AgentTool(
      name: 'slow',
      description: 'Slow local tool.',
      params: const [ToolParam(name: 'query', type: 'string')],
      run: (args) async {
        await Future.delayed(const Duration(milliseconds: 20));
        return ToolResult.success('slow done');
      },
    );
    final fast = AgentTool(
      name: 'fast',
      description: 'Fast local tool.',
      params: const [ToolParam(name: 'query', type: 'string')],
      run: (args) async => ToolResult.success('fast done'),
    );
    final monitored = ToolDispatcher(
      tools: [slow, fast],
      context: ToolContext(
        mode: AiMode.api,
        connectivityCheck: () async => true,
        http: httpClient,
        monitor: monitor,
      ),
    );

    final responses = await Future.wait([
      monitored.runStructured('slow', {'query': 'a'}),
      monitored.runStructured('fast', {'query': 'b'}),
    ]);

    expect(responses.map((response) => response.executionId).toSet(), hasLength(2));
    expect(monitor.totalExecutions, 2);
    expect(
      monitor.records.map((record) => record.status).toSet(),
      {TuiExecutionStatus.completed},
    );
    expect(monitor.activeRecords, isEmpty);
  });

  test('source validation rejects unsafe URLs and missing publishers', () {
    expect(
      SourceAttribution.tryFromJson({
        'title': 'Bad',
        'url': 'http://example.com',
        'publisher': 'X',
        'retrievedAt': '2026-01-01T00:00:00Z',
      }),
      isNull,
    );
    expect(
      SourceAttribution.tryFromJson({
        'title': 'Bad',
        'url': 'https://example.com',
        'publisher': '',
        'retrievedAt': '2026-01-01T00:00:00Z',
      }),
      isNull,
    );
  });
}
