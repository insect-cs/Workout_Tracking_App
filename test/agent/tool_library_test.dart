import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/agent/agent_tool.dart';
import 'package:workout_app/agent/tool_dispatcher.dart';
import 'package:workout_app/agent/tool_library_internet.dart';
import 'package:workout_app/agent/tool_library_local.dart';
import 'package:workout_app/agent/tool_network.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/diet_state.dart';
import 'package:workout_app/state/workout_state.dart';

class FakeHttp extends http.BaseClient {
  FakeHttp(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse respond(Object body) => http.StreamedResponse(
  Stream<List<int>>.fromIterable([utf8.encode(jsonEncode(body))]),
  200,
  headers: {'content-type': 'application/json'},
);

http.StreamedResponse respondText(String body) => http.StreamedResponse(
  Stream<List<int>>.fromIterable([utf8.encode(body)]),
  200,
  headers: {'content-type': 'text/html'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // The knowledge base uses a Hive box; initialise it for the test VM.
    Hive.init(Directory.current.path);
  });

  setUp(() async {
    await LocalStore.instance.resetForTesting();
    DietState.instance.reset();
    await DietState.instance.ensureLoaded();
    await WorkoutState.instance.reload(withDemoData: false);
  });

  tearDown(() => DietState.instance.reset());

  group('local tools', () {
    late LocalToolLibrary tools;

    setUp(() => tools = LocalToolLibrary(now: () => DateTime.utc(2026, 1, 2)));

    test('BMR/TDEE/calorie/protein calculators use deterministic formulas',
        () async {
      const profile = {
        'age': 30,
        'gender': 'male',
        'height_cm': 175,
        'weight_kg': 70,
        'activity': 'moderate',
      };
      final bmr = await tools.run('calculate_bmr', profile);
      expect(bmr.ok, isTrue);
      expect(bmr.data!['bmrKcalPerDay'], 1649);

      final tdee = await tools.run('calculate_tdee', profile);
      expect(tdee.ok, isTrue);
      expect(tdee.data!['tdeeKcalPerDay'], 2556);

      final calories = await tools.run('calculate_calories', {
        ...profile,
        'goal': 'fat_loss',
      });
      expect(calories.ok, isTrue);
      expect(calories.data!['dailyTargetKcal'], 2172);
      expect(calories.data!['macrosGramsPerDay']['protein'], 163);

      final protein = await tools.run('calculate_protein', {'tdee': 2000});
      expect(protein.ok, isTrue);
      expect(protein.data!['proteinGramsFromCalories'], 150);
    });

    test('invalid calculator arguments are rejected safely', () async {
      final result = await tools.run('calculate_bmr', {
        'age': 'not a number',
        'gender': 'male',
        'height_cm': 175,
        'weight_kg': 70,
      });
      expect(result.ok, isFalse);
      expect(result.errorCode, 'invalid_arguments');
    });

    test('workout generation and validation work offline', () async {
      final generated = await tools.run('generate_workout', {
        'muscles': ['Chest', 'Shoulders'],
        'equipment': 'Dumbbells',
        'difficulty': 'Intermediate',
      });
      expect(generated.ok, isTrue);
      final exercises = generated.data!['exercises'] as List;
      expect(exercises, isNotEmpty);
      expect(generated.data!['generatedOffline'], isTrue);

      final valid = await tools.run('validate_workout', {
        'workout': {'exercises': [exercises.first]},
      });
      expect(valid.ok, isTrue);
      expect(valid.data!['valid'], isTrue);

      final invalid = await tools.run('validate_workout', {
        'exercises': [
          {'name': 'Squat'},
        ],
      });
      expect(invalid.ok, isTrue);
      expect(invalid.data!['valid'], isFalse);
      expect(invalid.data!['issues'], contains('Squat has no sets.'));
    });

    test('structured data analysis only runs whitelisted operations', () async {
      final data = [
        {'group': 'a', 'value': 2},
        {'group': 'b', 'value': 3},
        {'group': 'a', 'value': 5},
      ];
      final sum = await tools.run('analyze_structured_data', {
        'data': data,
        'operation': 'sum',
        'field': 'value',
      });
      expect(sum.ok, isTrue);
      expect(sum.data!['result'], 10.0);

      final grouped = await tools.run('analyze_structured_data', {
        'data': data,
        'operation': 'group_by',
        'field': 'group',
      });
      expect(grouped.ok, isTrue);
      expect(grouped.data!['result'], {'a': 2, 'b': 1});

      final rejected = await tools.run('analyze_structured_data', {
        'data': data,
        'operation': 'eval',
      });
      expect(rejected.ok, isFalse);
    });

    test('RAG search returns attribution for bundled knowledge', () async {
      final result = await tools.run('rag_search', {
        'query': 'squat',
        'k': 2,
      });
      expect(result.ok, isTrue);
      expect(result.sources, isNotEmpty);
      expect(result.sources.first.publisher,
          'Workout Tracking knowledge base');
      expect(result.sources.first.isLocal, isTrue);
      expect(result.sources.first.retrievedAt, DateTime.utc(2026, 1, 2));
    });
  });

  group('internet tools', () {
    late ToolHttpClient httpClient;
    late InternetToolLibrary tools;

    setUp(() {
      httpClient = ToolHttpClient(
        client: FakeHttp((request) async => respond({})),
        connectivityCheck: () async => true,
        retryDelay: (_) => Duration.zero,
      );
      tools = InternetToolLibrary(
        http: httpClient,
        now: () => DateTime.utc(2026, 1, 2),
      );
    });

    test('nutrition lookup preserves product URL and publisher', () async {
      httpClient = ToolHttpClient(
        client: FakeHttp((request) async => respond({
          'products': [
            {
              'code': '123456789',
              'product_name': 'Chicken Breast',
              'brands': 'Test Brand',
              'created_t': 1709251200,
              'nutriments': {
                'energy-kcal_100g': 165,
                'proteins_100g': 31,
                'carbohydrates_100g': 0,
                'fat_100g': 3.6,
              },
            },
          ],
        })),
        connectivityCheck: () async => true,
      );
      tools = InternetToolLibrary(
        http: httpClient,
        now: () => DateTime.utc(2026, 1, 2),
      );
      final result = await tools.run('nutrition_lookup', {'query': 'chicken'});
      expect(result.ok, isTrue);
      expect(result.sources.single.url,
          'https://world.openfoodfacts.org/product/123456789');
      expect(result.sources.single.publisher, contains('Open Food Facts'));
      expect(result.sources.single.publishedAt,
          DateTime.utc(2024, 3, 1));
      expect(result.sources.single.retrievedAt.isUtc, isTrue);
      expect(
        result.sources.single.retrievedAt.isAfter(DateTime.utc(2025, 1, 1)),
        isTrue,
      );
    });

    test('exercise lookup returns https article attribution', () async {
      httpClient = ToolHttpClient(
        client: FakeHttp((request) async => respond({
          'query': {
            'pages': {
              '1': {
                'title': 'Squat',
                'extract': 'A squat is a strength exercise.',
              },
            },
          },
        })),
        connectivityCheck: () async => true,
      );
      tools = InternetToolLibrary(
        http: httpClient,
        now: () => DateTime.utc(2026, 1, 2),
      );
      final result = await tools.run('exercise_lookup', {'query': 'squat'});
      expect(result.ok, isTrue);
      expect(result.sources.single.url,
          'https://en.wikipedia.org/wiki/Squat');
      expect(result.sources.single.publisher, 'Wikipedia');
    });

    test('research lookup keeps publication date and PubMed URL', () async {
      httpClient = ToolHttpClient(
        client: FakeHttp((request) async {
          if (request.url.path.contains('esearch')) {
            return respond({'esearchresult': {'idlist': ['12345']}});
          }
          return respond({
            'result': {
              '12345': {
                'title': 'Protein intake and resistance training',
                'pubdate': '2024 Mar 12',
                'fulljournalname': 'Journal of Sports Science',
                'authors': [{'name': 'A. Researcher'}],
              },
            },
          });
        }),
        connectivityCheck: () async => true,
      );
      tools = InternetToolLibrary(
        http: httpClient,
        now: () => DateTime.utc(2026, 1, 2),
      );
      final result = await tools.run('research_lookup', {
        'query': 'protein resistance training',
      });
      expect(result.ok, isTrue);
      expect(result.sources.single.url,
          'https://pubmed.ncbi.nlm.nih.gov/12345/');
      expect(result.sources.single.publishedAt, DateTime.utc(2024, 3, 12));
      expect(result.sources.single.publishedLabel, '2024 Mar 12');
    });

    test('web search filters results to allowlisted HTTPS sources', () async {
      final html = '''
        <a class="result__a" href="//duckduckgo.com/l/?uddg=${Uri.encodeComponent('https://en.wikipedia.org/wiki/Squat')}">Squat</a>
        <a class="result__snippet">A strength exercise.</a>
        <a class="result__a" href="https://evil.example/page">Bad</a>
      ''';
      httpClient = ToolHttpClient(
        client: FakeHttp((request) async => respondText(html)),
        connectivityCheck: () async => true,
      );
      tools = InternetToolLibrary(
        http: httpClient,
        now: () => DateTime.utc(2026, 1, 2),
      );
      final result = await tools.run('web_search', {
        'query': 'squat',
        'max_results': 5,
      });
      expect(result.ok, isTrue);
      expect(result.sources, hasLength(1));
      expect(result.sources.single.url, 'https://en.wikipedia.org/wiki/Squat');
      expect(result.sources.single.publisher, 'en.wikipedia.org');
    });

    test('failed retrieval returns a structured error with no data', () async {
      httpClient = ToolHttpClient(
        client: FakeHttp((request) async => respond({'products': []})),
        connectivityCheck: () async => true,
      );
      tools = InternetToolLibrary(
        http: httpClient,
        now: () => DateTime.utc(2026, 1, 2),
      );
      final result = await tools.run('nutrition_lookup', {'query': 'nothing'});
      expect(result.ok, isFalse);
      expect(result.errorCode, 'source_unavailable');
      expect(result.data, isNull);
    });

    test('REST API only accepts approved endpoints', () async {
      final result = await tools.run('external_rest_api', {
        'endpoint': 'unknown',
      });
      expect(result.ok, isFalse);
      expect(result.errorCode, 'unapprovedHost');
    });

    test('dispatcher routes internet tools through the same registry',
        () async {
      httpClient = ToolHttpClient(
        client: FakeHttp((request) async => respond({'products': []})),
        connectivityCheck: () async => true,
        retryDelay: (_) => Duration.zero,
      );
      final dispatcher = ToolDispatcher(
        tools: tools.tools,
        context: ToolContext(
          mode: AiMode.local,
          connectivityCheck: () async => true,
          http: httpClient,
        ),
      );
      final result = await dispatcher.runStructured('nutrition_lookup', {
        'query': 'nothing',
      });
      expect(result.category, ToolCategory.internet);
      expect(result.mode, AiMode.local);
      expect(result.errorCode, 'source_unavailable');
    });
  });
}
