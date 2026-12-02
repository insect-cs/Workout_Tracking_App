import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/agent/agent_tool.dart';
import 'package:workout_app/agent/tool_source.dart';
import 'package:workout_app/agent/tui_execution.dart';

void main() {
  late TuiExecutionMonitor monitor;

  setUp(() async {
    monitor = TuiExecutionMonitor.instance;
    await monitor.resetForTesting();
  });

  TuiExecutionRecord begin(String tool, {ToolCategory category = ToolCategory.local}) =>
      monitor.begin(
        name: tool,
        description: 'Test tool $tool',
        category: category,
        mode: AiMode.api,
        online: true,
        requestSummary: 'query="squat"',
        target: '',
      );

  test('records start pending and progress through stages', () async {
    final events = <String>[];
    final subscription = monitor.stream.listen((event) => events.add(event.id));
    final record = begin('calculate_bmr');

    expect(record.status, TuiExecutionStatus.pending);
    expect(record.stages.single.stage, TuiStage.queued);

    monitor.stage(record.id, TuiStage.executingLocalTool, detail: 'running');
    monitor.complete(
      record.id,
      resultSummary: 'BMR is 1649 kcal/day.',
      sources: const [],
      verification: 'local_source',
    );

    final updated = monitor.byId(record.id)!;
    expect(updated.status, TuiExecutionStatus.completed);
    expect(updated.verification, 'local_source');
    expect(updated.resultSummary, contains('1649'));
    expect(updated.duration, isNotNull);
    expect(updated.stages.map((s) => s.stage), contains(TuiStage.executingLocalTool));
    // Broadcast stream delivery happens on the next microtask.
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(3));
    await subscription.cancel();
  });

  test('parallel executions keep independent identifiers and statuses',
      () async {
    final first = begin('web_search', category: ToolCategory.internet);
    final second = begin('rag_search');

    expect(first.id, isNot(second.id));

    monitor.stage(first.id, TuiStage.checkingConnectivity);
    monitor.fail(first.id, reason: 'ERROR: offline', errorCode: 'offline');

    monitor.stage(second.id, TuiStage.executingLocalTool);
    monitor.complete(
      second.id,
      resultSummary: 'Found 3 entries.',
      sources: const [],
      verification: 'local_source',
    );

    expect(monitor.byId(first.id)!.status, TuiExecutionStatus.failed);
    expect(monitor.byId(second.id)!.status, TuiExecutionStatus.completed);
    expect(monitor.activeRecords, isEmpty);
    expect(monitor.countByStatus(TuiExecutionStatus.failed), 1);
    expect(monitor.countByStatus(TuiExecutionStatus.completed), 1);
    expect(monitor.internetExecutions, 1);
  });

  test('cancelled executions are marked with a terminal status', () {
    final record = begin('research_lookup', category: ToolCategory.internet);
    monitor.stage(record.id, TuiStage.sendingRequest);
    monitor.cancel(record.id);

    expect(monitor.isCancelled(record.id), isTrue);
    expect(monitor.byId(record.id)!.status, TuiExecutionStatus.cancelled);
    expect(monitor.byId(record.id)!.stages.last.stage, TuiStage.cancelled);
    expect(monitor.activeRecords, isEmpty);
  });

  test('clear removes every record and resets statistics', () async {
    begin('one');
    begin('two');
    expect(monitor.totalExecutions, 2);
    await monitor.clear();
    expect(monitor.totalExecutions, 0);
    expect(monitor.records, isEmpty);
  });

  test('sanitizer removes credentials, tokens and URL queries', () {
    final safe = TuiExecutionMonitor.sanitize(
      'Authorization: Bearer supersecret123 api_key=abcd1234 '
      'https://example.com/data?token=leaked',
    );
    expect(safe, isNot(contains('supersecret123')));
    expect(safe, isNot(contains('abcd1234')));
    expect(safe, isNot(contains('leaked')));
    expect(safe, contains('https://example.com/data'));
  });

  test('request summary redacts sensitive argument names', () {
    final summary = TuiExecutionMonitor.buildRequestSummary({
      'api_key': 'secret',
      'token': 'secret',
      'query': 'protein intake',
      'body': {'password': 'secret'},
      'k': 3,
    });
    expect(summary, contains('query="protein intake"'));
    expect(summary, contains('k=3'));
    expect(summary, contains('[redacted]'));
    expect(summary, isNot(contains('secret')));
  });

  test('source attribution survives record serialization', () {
    final record = TuiExecutionRecord(
      id: 'x',
      tool: 'research_lookup',
      description: 'Research',
      category: ToolCategory.internet,
      mode: AiMode.local,
      online: true,
      requestSummary: 'query="protein"',
      target: 'eutils.ncbi.nlm.nih.gov',
      status: TuiExecutionStatus.completed,
      startedAt: DateTime.utc(2026, 1, 1),
      finishedAt: DateTime.utc(2026, 1, 1, 0, 0, 2),
      sources: [
        SourceAttribution(
          title: 'Study',
          url: 'https://pubmed.ncbi.nlm.nih.gov/1/',
          publisher: 'PubMed',
          publishedAt: DateTime.utc(2024, 3, 1),
          retrievedAt: DateTime.utc(2026, 1, 1),
        ),
      ],
      verification: 'verified',
      resultSummary: 'Found 1 paper.',
    );
    final restored = TuiExecutionRecord.fromJson(record.toJson());
    expect(restored.sources, hasLength(1));
    expect(restored.sources.single.url, 'https://pubmed.ncbi.nlm.nih.gov/1/');
    expect(restored.verification, 'verified');
    expect(restored.duration, const Duration(seconds: 2));
  });
}
