import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workout_app/services/motivational_quotes_service.dart';
import 'package:workout_app/widgets/motivational_quotes_menu.dart';

void main() {
  test('local quotes include calorie, water and workout topics', () {
    expect(MotivationalQuotes.localQuotes, isNotEmpty);
    expect(MotivationalQuotes.quotesForTopic(ReminderTopic.calorie), isNotEmpty);
    expect(MotivationalQuotes.quotesForTopic(ReminderTopic.water), isNotEmpty);
    expect(MotivationalQuotes.quotesForTopic(ReminderTopic.workout), isNotEmpty);
  });

  test('randomQuote returns a quote from the requested pool', () {
    for (var i = 0; i < 20; i++) {
      final quote = MotivationalQuotes.randomQuote(
        topic: ReminderTopic.calorie,
      );
      expect(
        MotivationalQuotes.quotesForTopic(ReminderTopic.calorie),
        contains(quote),
      );
    }
  });

  test('fetchQuoteFromApi parses content and author', () async {
    final client = MockClient(
      (request) async => http.Response(
        '{"content":"Stay hydrated.","author":"Coach"}',
        200,
      ),
    );
    final quote = await MotivationalQuotes.fetchQuoteFromApi(client: client);
    expect(quote, isNotNull);
    expect(quote!.text, 'Stay hydrated. - Coach');
  });

  test('fetchQuoteFromApi returns null when offline', () async {
    final client = MockClient(
      (request) async => throw Exception('offline'),
    );
    final quote = await MotivationalQuotes.fetchQuoteFromApi(client: client);
    expect(quote, isNull);
  });

  testWidgets('menu adds a fetched API quote to the current quote and list', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => MotivationalQuotesMenu(
                    fetchQuote: () async => const MotivationalQuote(
                      text: 'Stay hydrated.',
                      topic: ReminderTopic.water,
                    ),
                  ),
                ),
                child: const Text('Open quotes'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open quotes'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('motivational-quotes-menu')), findsOneWidget);

    await tester.tap(find.text('Fetch from API'));
    await tester.pumpAndSettle();

    // The fetched quote becomes the current quote and is added to the list.
    expect(find.text('“Stay hydrated.”'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Stay hydrated.'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Stay hydrated.'), findsOneWidget);
  });
}
