import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:workout_app/agent/tool_dispatcher.dart';
import 'package:workout_app/agent/tool_library_internet.dart';
import 'package:workout_app/agent/tool_network.dart';
import 'package:workout_app/ai/ai_mode.dart';

class ThrowingHttp extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw http.ClientException('Failed to fetch');
  }
}

class FakeHttp extends http.BaseClient {
  FakeHttp(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest request)
      handler;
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
  test('ToolHttpClient wraps a client transport error', () async {
    final httpClient = ToolHttpClient(
      client: ThrowingHttp(),
      connectivityCheck: () async => true,
    );
    try {
      await httpClient.fetchText(Uri.https('www.google.com', '/search'));
      fail('Expected a ToolNetworkException');
    } on ToolNetworkException catch (error) {
      expect(error.failure, ToolNetworkFailure.requestFailed);
      expect(error.detail, contains('Request failed'));
    }
  });

  test('q_and_a reports a structured error when the Google fetch fails',
      () async {
    final httpClient = ToolHttpClient(
      client: ThrowingHttp(),
      connectivityCheck: () async => true,
    );
    final tools = InternetToolLibrary(
      http: httpClient,
      now: () => DateTime.utc(2026, 1, 2),
    );
    final result = await tools.run('q_and_a', {
      'query': 'why is water essential',
    });
    expect(result.ok, isFalse);
    // The raw "clientException: Failed to fetch" must not leak into the
    // tool message; a structured network failure is reported instead.
    expect(result.message, isNot(contains('The internet tool has failed')));
    expect(
      result.message,
      contains('No external information was retrieved'),
    );
  });

  test('q_and_a falls back through google_search to web_search when the '
      'Google fetch throws', () async {
    final ddgHtml = '''
      <a class="result__a" href="https://en.wikipedia.org/wiki/Water">Water</a>
      <a class="result__snippet">Water is essential for life.</a>
      ''';
    final httpClient = ToolHttpClient(
      client: FakeHttp((request) async {
        if (request is http.Request && request.url.host == 'www.google.com') {
          throw http.ClientException('Failed to fetch');
        }
        return respondText(ddgHtml);
      }),
      connectivityCheck: () async => true,
      retryDelay: (_) => Duration.zero,
    );
    final dispatcher = ToolDispatcher(
      tools: InternetToolLibrary(http: httpClient).tools,
      context: ToolContext(
        mode: AiMode.api,
        connectivityCheck: () async => true,
        http: httpClient,
      ),
    );
    final result = await dispatcher.runStructured('q_and_a', {
      'query': 'why is water essential',
    });
    expect(result.ok, isTrue);
    expect(result.data['fallbackTool'], 'web_search');
    expect(result.sources, hasLength(1));
    expect(result.sources.single.url, 'https://en.wikipedia.org/wiki/Water');
  });
}
