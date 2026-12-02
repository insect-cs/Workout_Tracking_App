import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:workout_app/ai/ai_generator.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/ai/local_model_service.dart';
import 'package:workout_app/models/diet_models.dart';
import 'package:workout_app/services/diet_service.dart';
import 'package:workout_app/services/gemini_service.dart';

class _FakeGenerator extends AiTextGenerator {
  _FakeGenerator(this.response, {this.mode = AiMode.api});

  final String response;
  @override
  final AiMode mode;
  String? lastPrompt;

  @override
  Future<AiResult> generate(
    String prompt, {
    String? system,
    bool json = false,
    double? temperature,
    Duration? timeout,
  }) async {
    lastPrompt = prompt;
    return AiResult(
      text: response,
      mode: mode,
      modelName: 'test-model',
      durationMs: 0,
    );
  }

  @override
  String get modeLabel => mode == AiMode.api ? 'API' : 'Local';
}

class _ThrowingGenerator extends AiTextGenerator {
  _ThrowingGenerator(this.error, {this.mode = AiMode.api});

  final Object error;
  @override
  final AiMode mode;

  @override
  Future<AiResult> generate(
    String prompt, {
    String? system,
    bool json = false,
    double? temperature,
    Duration? timeout,
  }) async {
    throw error;
  }

  @override
  String get modeLabel => mode == AiMode.api ? 'API' : 'Local';
}

const String _paneerResponse = '''
{
  "calories": 296,
  "nutrients": [
    {"name": "Protein", "amount": "14 g"},
    {"name": "Carbohydrates", "amount": "3 g"},
    {"name": "Fat", "amount": "25 g"},
    {"name": "Fibre", "amount": "0 g"},
    {"name": "Sugar", "amount": "1 g"},
    {"name": "Sodium", "amount": "450 mg"},
    {"name": "Calcium", "amount": "1200 mg"},
    {"name": "Vitamin A", "amount": "10 µg"}
  ],
  "summary": "Paneer is a good source of protein and calcium."
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // KnowledgeBase uses a Hive box; initialise it for the test VM.
    Hive.init(Directory.current.path);
  });

  test('quantity parser extracts the number and unit from every format', () {
    final grams = DietService.parseQuantity('10 g');
    expect(grams.amount, 10);
    expect(grams.unit, 'g');

    final mg = DietService.parseQuantity('500 mg');
    expect(mg.amount, 500);
    expect(mg.unit, 'mg');

    final ml = DietService.parseQuantity('250 ml');
    expect(ml.amount, 250);
    expect(ml.unit, 'ml');

    final pcs = DietService.parseQuantity('2 pcs');
    expect(pcs.amount, 2);
    expect(pcs.unit, 'pcs');

    final freeForm = DietService.parseQuantity('1 bowl (250 g)');
    expect(freeForm.amount, 250);
    expect(freeForm.unit, 'g');

    final plain = DietService.parseQuantity('250', fallbackUnit: 'mg');
    expect(plain.amount, 250);
    expect(plain.unit, 'mg');

    final unknown = DietService.parseQuantity('1 bowl');
    expect(unknown.amount, isNull);
  });

  test('10 g of paneer is scaled from per-100 g values, not 100 g values', () async {
    final generator = _FakeGenerator(_paneerResponse);
    final analysis = await DietService.analyzeFood(
      foodItem: 'Paneer',
      foodType: 'Veg',
      quantity: '10 g',
      quantityUnit: 'g',
      generator: generator,
    );

    // 296 kcal per 100 g -> 29.6 kcal for 10 g.
    expect(analysis.calories, 30);
    expect(analysis.quantity, '10 g');
    expect(generator.lastPrompt, contains('REQUESTED QUANTITY: 10 g'));
    expect(generator.lastPrompt, contains('100 g'));
    expect(analysis.generatedBy, GeneratedBy.api);
  });

  test('AI analysis keeps every reported nutrient, scaled to the portion', () async {
    final generator = _FakeGenerator(_paneerResponse);
    final analysis = await DietService.analyzeFood(
      foodItem: 'Paneer',
      foodType: 'Veg',
      quantity: '10 g',
      quantityUnit: 'g',
      generator: generator,
    );

    for (final nutrientName in ['Fibre', 'Sugar', 'Sodium', 'Calcium', 'Vitamin A']) {
      expect(generator.lastPrompt, contains(nutrientName));
    }
    expect(generator.lastPrompt, contains('Do NOT return only an "Energy" value'));
    expect(analysis.nutrients.length, 8);
    String nutrient(String name) => analysis.nutrients
        .firstWhere((item) => item.name == name)
        .amount;
    expect(nutrient('Protein'), '1.4 g');
    expect(nutrient('Carbohydrates'), '0.3 g');
    expect(nutrient('Fat'), '2.5 g');
    expect(nutrient('Sodium'), '45 mg');
    expect(nutrient('Calcium'), '120 mg');
    expect(nutrient('Vitamin A'), '1 µg');
    expect(
      analysis.nutrients.where((item) => item.name == 'Energy'),
      isEmpty,
    );
  });

  test('mg, ml and pcs quantities are converted to gram portions', () async {
    final mgGenerator = _FakeGenerator(_paneerResponse);
    final mg = await DietService.analyzeFood(
      foodItem: 'Paneer',
      foodType: 'Veg',
      quantity: '500 mg',
      quantityUnit: 'mg',
      generator: mgGenerator,
    );
    // 500 mg = 0.5 g -> 296 * 0.005 = 1.48 kcal.
    expect(mg.calories, 1);
    expect(mgGenerator.lastPrompt, contains('≈0.5 g'));

    final eggGenerator = _FakeGenerator(_paneerResponse);
    final egg = await DietService.analyzeFood(
      foodItem: 'Boiled egg',
      foodType: 'Veg',
      quantity: '1 pcs',
      quantityUnit: 'pcs',
      generator: eggGenerator,
    );
    // One egg is treated as 50 g -> half the per-100 g figure.
    expect(egg.calories, 148);
    expect(eggGenerator.lastPrompt, contains('≈50.0 g'));

    final mlGenerator = _FakeGenerator(_paneerResponse);
    final milk = await DietService.analyzeFood(
      foodItem: 'Milk',
      foodType: 'Veg',
      quantity: '200 ml',
      quantityUnit: 'ml',
      generator: mlGenerator,
    );
    expect(milk.calories, 592);
  });

  test('free-form quantities are not silently treated as one gram', () async {
    final generator = _FakeGenerator(_paneerResponse);
    final analysis = await DietService.analyzeFood(
      foodItem: 'Paneer',
      foodType: 'Veg',
      quantity: '1 bowl',
      generator: generator,
    );
    expect(analysis.calories, 296);
    expect(generator.lastPrompt, contains('the requested portion (1 bowl)'));
  });

  test('local generator results are labelled local', () async {
    final analysis = await DietService.analyzeFood(
      foodItem: 'Paneer',
      foodType: 'Veg',
      quantity: '10 g',
      generator: _FakeGenerator(_paneerResponse, mode: AiMode.local),
    );
    expect(analysis.generatedBy, GeneratedBy.local);
  });

  test('Gemini outage is reported instead of returning invented numbers',
      () async {
    Future<void> attempt() => DietService.analyzeFood(
      foodItem: 'Paneer',
      foodType: 'Veg',
      quantity: '10 g',
      generator: _ThrowingGenerator(
        const GeminiException('API Error 503: Service Unavailable'),
      ),
    );

    await expectLater(
      attempt(),
      throwsA(
        isA<FoodAnalysisException>().having(
          (error) => error.message,
          'message',
          contains('Gemini is unavailable'),
        ),
      ),
    );
  });

  test('unusable Gemini responses are reported, not replaced by estimates',
      () async {
    const cases = <String>[
      'not json at all',
      '{"calories": "many"}',
      '{"calories": 296, "nutrients": []}',
    ];
    for (final response in cases) {
      await expectLater(
        DietService.analyzeFood(
          foodItem: 'Paneer',
          foodType: 'Veg',
          quantity: '10 g',
          generator: _FakeGenerator(response),
        ),
        throwsA(isA<FoodAnalysisException>()),
      );
    }
  });

  test('local model failures are also reported to the caller', () async {
    await expectLater(
      DietService.analyzeFood(
        foodItem: 'Paneer',
        foodType: 'Veg',
        quantity: '10 g',
        generator: _ThrowingGenerator(
          const LocalGenerationException('no model installed'),
          mode: AiMode.local,
        ),
      ),
      throwsA(
        isA<FoodAnalysisException>().having(
          (error) => error.message,
          'message',
          contains('The local model is unavailable'),
        ),
      ),
    );
  });
}
