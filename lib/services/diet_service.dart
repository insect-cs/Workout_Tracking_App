import '../ai/ai_generator.dart';
import '../ai/ai_json.dart';
import '../ai/ai_mode.dart';
import '../models/diet_models.dart';
import '../services/kb_service.dart';

/// Error raised when a food analysis cannot be produced from a real source.
///
/// This is deliberately not swallowed by [DietService]: showing made-up
/// nutrition numbers when the AI service is unavailable is worse than showing
/// an error the user can act on.
class FoodAnalysisException implements Exception {
  const FoodAnalysisException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Food analyser with local mode support.
///
/// In [AiMode.api]: delegates to the existing Gemini API logic (unchanged).
/// In [AiMode.local]:
///   - Unit normalisation (mg→g, ml→g via density, pcs→g via KB grams‑per‑piece).
///   - KB [lookupFood] with fuzzy match and veg/non‑veg filter first.
///   - If KB hits: scale per‑100g values and return result with source=KB.
///   - If no KB hit: ask the selected AI (Gemini or Gemma) for per‑100g values,
///     then scale them to the entered portion in Dart.
///   - If that service fails or returns unusable data, throw [FoodAnalysisException]
///     so the UI shows the problem. No fabricated numbers are ever returned.
///   - Photo input is hidden/disabled in local mode.
class DietService {
  DietService();

  /// Analysed food result with source tracking.
  /// The [generatedBy] field indicates the origin: KB match, Gemma estimate, or fallback.
  static Future<FoodAnalysis> analyzeFood({
    required String foodItem,
    required String foodType, // 'Veg' or 'Non veg'
    required String quantity,
    String? photoName,

    /// Unit selected in the slot editor. Used when the typed quantity is a
    /// plain number (the editor normally appends the unit itself).
    String? quantityUnit,
    AiTextGenerator? generator,
  }) async {
    final parsed = parseQuantity(quantity, fallbackUnit: quantityUnit);
    final grams = _quantityToGrams(parsed, foodItem, foodType);

    // ---- STEP 2: KB lookup first ----
    final kbEntry = await _kbLookup(foodItem, foodType);

    if (kbEntry != null && kbEntry.calories > 0) {
      // ---- KB hit: scale to the requested quantity ----
      final kcalPer100 = kbEntry.calories;
      final proteinPer100 = kbEntry.protein;
      final carbsPer100 = kbEntry.carbs;
      final fatPer100 = kbEntry.fat;

      final double scale = grams != null ? grams / 100.0 : 1.0;

      final int calories = (kcalPer100 * scale).round();
      final String proteinAmt = _amountStr(proteinPer100 * scale);
      final String carbsAmt = _amountStr(carbsPer100 * scale);
      final String fatAmt = _amountStr(fatPer100 * scale);

      final String summary = _kbFoodSummary(
        foodItem,
        kcalPer100,
        proteinPer100,
        carbsPer100,
        fatPer100,
      );

      return FoodAnalysis(
        foodItem: foodItem.trim(),
        foodType: foodType,
        quantity: quantity.trim(),
        calories: calories,
        nutrients: [
          FoodNutrient(name: 'Protein', amount: proteinAmt),
          FoodNutrient(name: 'Carbohydrates', amount: carbsAmt),
          FoodNutrient(name: 'Fat', amount: fatAmt),
        ],
        summary: summary,
        analysedAt: DateTime.now(),
        generatedBy: GeneratedBy.local,
      );
    }

    // ---- STEP 3: No KB hit – ask the AI for per-100 g nutrition, then
    // scale every value to the requested portion in Dart. Asking for a
    // portion directly was the reason "10 g paneer" returned the per-100 g
    // calorie figure (296 kcal instead of ~30 kcal).
    final bool hasGrams = grams != null;
    final String basis = hasGrams ? '100 g' : 'the requested portion ($quantity)';
    final String basisRule = hasGrams
        ? 'calories must be an integer 0-900 kcal per 100 g.'
        : 'calories must be an integer 0-10000 kcal for the whole portion.';
    final String gramsHint = grams != null
        ? ' (≈${grams.toStringAsFixed(1)} g after unit conversion)'
        : '';
    final prompt = '''
You are an expert registered dietitian. Estimate the nutrition for $basis of the following food.

FOOD ITEM: $foodItem
VEGETARIAN/NON-VEGETARIAN: $foodType
REQUESTED QUANTITY: $quantity$gramsHint

Return ONLY valid JSON (no markdown, no fences, no explanation) with this exact structure:
{
  "calories": <kcal for $basis>,
  "nutrients": [
    {"name": "Protein", "amount": "<g for $basis>"},
    {"name": "Carbohydrates", "amount": "<g for $basis>"},
    {"name": "Fat", "amount": "<g for $basis>"},
    {"name": "Fibre", "amount": "<g for $basis>"},
    {"name": "Sugar", "amount": "<g for $basis>"},
    {"name": "Saturated fat", "amount": "<g for $basis>"},
    {"name": "Sodium", "amount": "<mg for $basis>"},
    {"name": "Potassium", "amount": "<mg for $basis>"},
    {"name": "Calcium", "amount": "<mg for $basis>"},
    {"name": "Iron", "amount": "<mg for $basis>"},
    {"name": "Vitamin C", "amount": "<mg for $basis>"},
    {"name": "Vitamin A", "amount": "<µg for $basis>"}
  ],
  "summary": "<2 short sentences describing the main nutrients and any caveat>"
}

RULES:
- $basisRule
- Report EVERY nutrient you can reasonably estimate for this food. At minimum
  include protein, carbohydrates, fat, fibre, sugar and sodium; add potassium,
  calcium, iron, magnesium, zinc, vitamins and cholesterol when relevant.
  Do NOT return only an "Energy" value — total energy is already provided in
  the "calories" field.
- Each "amount" must be a string containing a number and a unit (g, mg or µg)
  that refers to $basis. Use realistic values.
- The total kcal from protein (4 × g) + carbs (4 × g) + fat (9 × g) should be
  within ±50 kcal of "calories" for the same basis.
- Honestly note that the values are estimates.
- No trailing commas.
''';

    final TextPrompt tp = TextPrompt(prompt: prompt, json: true);

    final AiMode mode = generator?.mode ?? AiMode.local;
    final String sourceName = mode == AiMode.api ? 'Gemini' : 'The local model';

    final AiResult genResult;
    try {
      genResult = generator != null
          ? await generator.generate(tp.prompt, json: tp.json)
          : await LocalGemmaGenerator().generate(tp.prompt, json: tp.json);
    } catch (e) {
      // Network outage, bad key, timeout, missing local model, ... Surface the
      // real reason to the UI instead of inventing nutrition values.
      throw FoodAnalysisException(
        '$sourceName is unavailable: ${AiJson.friendlyError(e)} '
        'No nutrition values were saved. Please try again.',
      );
    }

    final decoded = AiJson.tryDecodeObject(genResult.text);
    if (decoded == null) {
      throw FoodAnalysisException(
        '$sourceName returned an unexpected response. '
        'No nutrition values were saved. Please try again.',
      );
    }

    // The model reports per-100 g values when the gram weight is known;
    // scale them (and every nutrient) to the portion the user entered.
    final double scale = grams != null ? grams / 100.0 : 1.0;
    final int? rawCalories = _asInt(decoded['calories']);
    if (rawCalories == null || rawCalories < 0 || rawCalories > 10000) {
      throw FoodAnalysisException(
        '$sourceName returned an invalid calorie value. '
        'No nutrition values were saved. Please try again.',
      );
    }
    final int estimatedCalories = (rawCalories * scale).round();

    final List<dynamic> rawNutrients =
        decoded['nutrients'] as List<dynamic>? ?? const [];
    final List<FoodNutrient> nutrientsResult = <FoodNutrient>[];
    for (final entry in rawNutrients) {
      if (entry is! Map) continue;
      final nutrient = Map<String, dynamic>.from(entry);
      final name = (nutrient['name'] as String?)?.trim() ?? '';
      final amount = _amountText(nutrient['amount']);
      if (name.isEmpty || amount.isEmpty) continue;
      nutrientsResult.add(
        FoodNutrient(name: name, amount: _scaleAmount(amount, scale)),
      );
    }
    if (nutrientsResult.isEmpty) {
      throw FoodAnalysisException(
        '$sourceName returned no usable nutrients. '
        'No nutrition values were saved. Please try again.',
      );
    }

    return FoodAnalysis(
      foodItem: foodItem.trim(),
      foodType: foodType,
      quantity: quantity.trim(),
      calories: estimatedCalories,
      nutrients: nutrientsResult,
      summary: (decoded['summary'] as String?) ?? '',
      analysedAt: DateTime.now(),
      generatedBy: genResult.mode == AiMode.local
          ? GeneratedBy.local
          : GeneratedBy.api,
    );
  }

  // ==================================================================
  // Unit normalisation helpers
  // ==================================================================

  /// Extracts the numeric amount and unit from strings such as "10 g",
  /// "250 mg", "500 ml", "2 pcs" or "1 bowl (250 g)".
  ///
  /// Previously only the last whitespace-separated token was treated as the
  /// unit and the whole string was parsed as a number, so "10 g" produced no
  /// grams at all and a food was analysed as if 100 g had been entered.
  static ParsedFoodQuantity parseQuantity(
    String quantity, {
    String? fallbackUnit,
  }) {
    final text = quantity.trim();
    // Require the unit to follow the number so free-form words such as
    // "bowl" (ending in "l") are not mistaken for a unit.
    final quantityPattern = RegExp(
      r'(\d+(?:\.\d+)?)\s*(kg|mg|ml|mcg|µg|g|l|pcs|pieces?|pc)\b',
      caseSensitive: false,
    );

    final matches = quantityPattern.allMatches(text).toList();
    if (matches.isNotEmpty) {
      final match = matches.last;
      final amount = double.tryParse(match.group(1) ?? '');
      if (amount != null) {
        return ParsedFoodQuantity(
          amount: amount,
          unit: _canonicalUnit(match.group(2) ?? 'g'),
        );
      }
    }

    // Plain numeric input uses the unit selected in the editor.
    final plain = double.tryParse(text);
    if (plain != null) {
      return ParsedFoodQuantity(
        amount: plain,
        unit: _canonicalUnit(fallbackUnit ?? 'g'),
      );
    }

    // Free-form text such as "1 bowl" has no reliable gram weight.
    return ParsedFoodQuantity(
      amount: null,
      unit: _canonicalUnit(fallbackUnit ?? 'g'),
    );
  }

  static String _canonicalUnit(String raw) {
    switch (raw.toLowerCase().replaceAll('μ', 'µ')) {
      case 'kg':
        return 'kg';
      case 'mg':
        return 'mg';
      case 'mcg':
      case 'µg':
        return 'µg';
      case 'ml':
        return 'ml';
      case 'l':
        return 'l';
      case 'pcs':
      case 'pc':
      case 'piece':
      case 'pieces':
        return 'pcs';
      default:
        return 'g';
    }
  }

  /// Convert a parsed quantity to grams.
  static double? _quantityToGrams(
    ParsedFoodQuantity parsed,
    String foodItem,
    String foodType,
  ) {
    final n = parsed.amount;
    if (n == null) return null;

    switch (parsed.unit) {
      case 'g':
        return n;
      case 'mg':
        return n / 1000;
      case 'µg':
        return n / 1000000;
      case 'kg':
        return n * 1000;
      case 'ml':
        // Approximate 1 ml = 1 g (water-like foods).
        return n;
      case 'l':
        return n * 1000;
      case 'pcs':
        final perPiece = _kbGramsPerPiece(foodItem, foodType) ??
            _defaultGramsPerPiece(foodItem, foodType);
        return n * perPiece;
      default:
        return null;
    }
  }

  /// KB-based grams-per-piece lookup.
  static double? _kbGramsPerPiece(String foodItem, String vegType) {
    final lower = foodItem.toLowerCase();
    if (lower.contains('egg')) return 50.0;
    if (lower.contains('roti')) return 30.0;
    if (lower.contains('banana')) return 118.0;
    if (lower.contains('apple')) return 150.0;
    if (lower.contains('chicken')) return 85.0;
    if (lower.contains('fish')) return 100.0;
    return null;
  }

  /// Default grams-per-piece fallback.
  static double _defaultGramsPerPiece(String foodItem, String vegType) {
    final lower = foodItem.toLowerCase();
    if (vegType.toLowerCase().contains('veg') &&
        !vegType.toLowerCase().contains('non')) {
      if (lower.contains('egg')) return 50;
      if (lower.contains('roti')) return 30;
      if (lower.contains('banana')) return 118;
      if (lower.contains('apple')) return 150;
    } else {
      if (lower.contains('chicken')) return 85;
      if (lower.contains('fish')) return 100;
    }
    return 50;
  }

  /// String format for a nutrient amount.
  static String _amountStr(double val, [String unit = 'g']) {
    if (val.abs() >= 10 || val == val.roundToDouble()) {
      return '${val.round()} $unit';
    }
    return '${val.toStringAsFixed(1)} $unit';
  }

  /// Scales an AI-reported nutrient amount (e.g. "14 g", "300 mg") to the
  /// requested portion while keeping its original unit.
  static String _scaleAmount(String raw, double scale) {
    final text = raw.trim();
    final match = RegExp(r'([-+]?\d+(?:\.\d+)?)\s*([a-zA-Zµμ%]+)?')
        .firstMatch(text);
    if (match == null) return text;
    final value = double.tryParse(match.group(1) ?? '');
    if (value == null) return text;
    final unit = (match.group(2) ?? '').replaceAll('μ', 'µ');
    // Percentage daily values are not gram amounts and must not be scaled.
    if (unit == '%') return text;
    final scaled = value * scale;
    final suffix = unit.isEmpty ? '' : ' $unit';
    if (scaled.abs() >= 10 || scaled == scaled.roundToDouble()) {
      return '${scaled.round()}$suffix';
    }
    return '${scaled.toStringAsFixed(1)}$suffix';
  }

  static String _amountText(dynamic value) {
    if (value == null) return '';
    if (value is num) return value.toString();
    if (value is String) return value.trim();
    return value.toString();
  }

  /// Attempt a KB lookup for the food item.
  /// Returns a model with calories/protein/carbs/fat per 100g, or null if not found.
  static Future<KBFoodEntry?> _kbLookup(String foodItem, String foodType) async {
    // Try a fuzzy match via KnowledgeBase.lookupFood
    final entry = await KnowledgeBase.instance.lookupFood(foodItem, vegType: foodType);
    if (entry == null || entry.calories <= 0) return null;

    // Return a simplified entry with per-100g values
    return KBFoodEntry(
      calories: entry.calories,
      protein: entry.protein,
      carbs: entry.carbs,
      fat: entry.fat,
    );
  }

  // ==================================================================
  // KB food summary
  // ==================================================================

  static String _kbFoodSummary(
    String foodItem,
    int kcalPer100,
    double proteinPer100,
    double carbsPer100,
    double fatPer100,
  ) {
    return '$foodItem provides about $kcalPer100 kcal per 100 g '
        '($proteinPer100 g protein, $carbsPer100 g carbs, $fatPer100 g fat).';
  }



  // ==================================================================
  // int parsing helper
  // ==================================================================

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.round();
    if (value is String) return int.tryParse(value);
    return null;
  }
}

// ==================================================================
// Helper data class for parsed food quantities
// ==================================================================

/// A numeric food amount together with its (canonical) unit.
class ParsedFoodQuantity {
  const ParsedFoodQuantity({required this.amount, required this.unit});

  final double? amount;
  final String unit;
}

// ==================================================================
// Helper data class for KB food entries
// ==================================================================

class KBFoodEntry {
  final int calories;
  final double protein;
  final double carbs;
  final double fat;

  KBFoodEntry({
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
  });
}

// ==================================================================
// TextPrompt helper class
// ==================================================================

class TextPrompt {
  final String prompt;
  final bool json;

  TextPrompt({required this.prompt, required this.json});
}
