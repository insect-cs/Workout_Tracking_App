import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

/// The goal a push reminder nudges the user towards.
enum ReminderTopic { calorie, water, workout }

/// A motivational quote shown with push reminders and in the quotes menu.
class MotivationalQuote {
  const MotivationalQuote({required this.text, required this.topic});

  final String text;
  final ReminderTopic? topic;
}

/// Local quote pool plus random pick and optional API fetch.
///
/// Quotes are generated randomly from [localQuotes]. When the optional
/// quotable.io API is reachable, [fetchQuoteFromApi] can return a quote
/// fetched from the network; on any failure it returns null and callers
/// fall back to the local pool.
abstract final class MotivationalQuotes {
  /// quotable.io random-quote endpoint (JSON: content + author).
  static const String kApiUrl = 'https://api.quotable.io/random';
  static const Duration kApiTimeout = Duration(seconds: 5);

  static const List<MotivationalQuote> localQuotes = [
    MotivationalQuote(
      text: 'Calories aren\'t the enemy; consistency is the ally. '
          'Every healthy choice moves you toward your goal.',
      topic: ReminderTopic.calorie,
    ),
    MotivationalQuote(
      text: 'Your calorie goal is a map, not a cage. '
          'Follow it today, then adjust tomorrow.',
      topic: ReminderTopic.calorie,
    ),
    MotivationalQuote(
      text: 'One meal doesn\'t define your day. Aim, adjust, and keep going.',
      topic: ReminderTopic.calorie,
    ),
    MotivationalQuote(
      text: 'Small consistent choices today beat perfect choices tomorrow.',
      topic: ReminderTopic.calorie,
    ),
    MotivationalQuote(
      text: 'Water is the cheapest performance booster you have. Drink, and keep going.',
      topic: ReminderTopic.water,
    ),
    MotivationalQuote(
      text: 'Stay hydrated: your body and your goals both thank you.',
      topic: ReminderTopic.water,
    ),
    MotivationalQuote(
      text: 'A glass of water now is one step closer to your daily water goal.',
      topic: ReminderTopic.water,
    ),
    MotivationalQuote(
      text: 'Thirst is a reminder. Listen to your body and drink up.',
      topic: ReminderTopic.water,
    ),
    MotivationalQuote(
      text: 'A workout today keeps the chain going. One session counts.',
      topic: ReminderTopic.workout,
    ),
    MotivationalQuote(
      text: 'Do the workout for the day: motion creates momentum.',
      topic: ReminderTopic.workout,
    ),
    MotivationalQuote(
      text: 'Sweat today fuels tomorrow. Move, and keep moving.',
      topic: ReminderTopic.workout,
    ),
    MotivationalQuote(
      text: 'Your future self is built by the workouts you take today.',
      topic: ReminderTopic.workout,
    ),
    MotivationalQuote(
      text: 'Progress, not perfection.',
      topic: null,
    ),
    MotivationalQuote(
      text: 'Discipline is choosing what you want most, over and over again.',
      topic: null,
    ),
    MotivationalQuote(
      text: 'You are stronger than the workout you skip.',
      topic: null,
    ),
    MotivationalQuote(
      text: 'One step at a time, one day at a time.',
      topic: null,
    ),
  ];

  static final Random _random = Random();

  /// All local quotes, or only the ones for [topic] when given.
  static List<MotivationalQuote> quotesForTopic(ReminderTopic? topic) {
    if (topic == null) return localQuotes;
    return localQuotes.where((quote) => quote.topic == topic).toList();
  }

  /// Picks a quote at random, from the local pool (filtered by [topic]).
  static MotivationalQuote randomQuote({ReminderTopic? topic}) {
    final pool = quotesForTopic(topic);
    return pool[_random.nextInt(pool.length)];
  }

  /// Fetches one random quote from the API. Returns null on any failure so
  /// callers can fall back to the local pool.
  static Future<MotivationalQuote?> fetchQuoteFromApi({
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient
          .get(Uri.parse(kApiUrl))
          .timeout(kApiTimeout);

      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      final content = (decoded['content'] as String?)?.trim() ?? '';
      if (content.isEmpty) return null;
      var text = content;
      final author = (decoded['author'] as String?)?.trim();
      if (author != null && author.isNotEmpty) {
        text = '$content - $author';
      }
      return MotivationalQuote(text: text, topic: null);
    } catch (_) {
      return null;
    } finally {
      if (client == null) httpClient.close();
    }
  }
}
