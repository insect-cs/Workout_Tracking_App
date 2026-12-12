import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/main.dart';
import 'package:workout_app/models/diet_models.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/services/motivational_quotes_service.dart';
import 'package:workout_app/services/reminder_service.dart';
import 'package:workout_app/state/diet_state.dart';
import 'package:workout_app/state/session_state.dart';
import 'package:workout_app/theme/theme_controller.dart';

void main() {
  setUp(() async {
    await LocalStore.instance.resetForTesting();
    await ApiKeyStore.instance.resetForTesting();
    SessionState.resetForTesting();
    DietState.instance.reset();
    await DietState.instance.ensureLoaded();
    ThemeController.mode.value = ThemeMode.dark;
    ThemeController.seed.value = ThemeController.palettes.first.seed;
    ThemeController.paletteName.value = ThemeController.palettes.first.name;
  });

  tearDown(() {
    DietState.instance.reset();
  });

  Future<void> pumpGuestHome(
    WidgetTester tester, {
    Size size = const Size(1200, 2400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const WorkoutTrackingApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as guest'));
    await tester.pumpAndSettle();
    expect(find.text('Exercise Catalog'), findsOneWidget);
  }

  Future<void> showReminders(WidgetTester tester) async {
    final button = find.byKey(const Key('reminders-acceptance-button'));
    await tester.scrollUntilVisible(
      button,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  group('ReminderService', () {
    test('defaults all reminders to off', () async {
      final settings = await ReminderService.loadAll();
      for (final topic in ReminderTopic.values) {
        expect(settings[topic]!.enabled, isFalse);
        expect(settings[topic]!.frequency, ReminderFrequency.off);
      }
    });

    test('persists the enabled toggle and frequency per topic', () async {
      await ReminderService.save(
        const ReminderSettings(
          topic: ReminderTopic.calorie,
          enabled: true,
          frequency: ReminderFrequency.weekly,
        ),
      );
      await ReminderService.save(
        const ReminderSettings(
          topic: ReminderTopic.water,
          enabled: true,
          frequency: ReminderFrequency.monthly,
        ),
      );

      final saved = await ReminderService.loadAll();
      expect(saved[ReminderTopic.calorie]!.enabled, isTrue);
      expect(saved[ReminderTopic.calorie]!.frequency, ReminderFrequency.weekly);
      expect(saved[ReminderTopic.water]!.enabled, isTrue);
      expect(saved[ReminderTopic.water]!.frequency, ReminderFrequency.monthly);
      expect(saved[ReminderTopic.workout]!.enabled, isFalse);
    });

    test('persists per-hour notification frequency for every goal', () async {
      for (final topic in ReminderTopic.values) {
        await ReminderService.save(
          ReminderSettings(
            topic: topic,
            enabled: true,
            frequency: ReminderFrequency.perHour,
          ),
        );
      }

      final saved = await ReminderService.loadAll();
      for (final topic in ReminderTopic.values) {
        expect(saved[topic]!.enabled, isTrue);
        expect(saved[topic]!.frequency, ReminderFrequency.perHour);
        expect(saved[topic]!.frequency.label, 'Per hour');
      }
      expect(
        ReminderFrequencyX.fromStorage('perHour'),
        ReminderFrequency.perHour,
      );
      expect(
        ReminderFrequencyX.fromStorage('hourly'),
        ReminderFrequency.perHour,
      );
    });

    test('builds a motivational notification with live goal progress', () {
      final notification = ReminderService.buildNotification(
        topic: ReminderTopic.water,
        frequency: ReminderFrequency.daily,
        quote: const MotivationalQuote(
          text: 'Drink up and keep going.',
          topic: ReminderTopic.water,
        ),
        progress: '1.0 / 2.5 L today',
      );

      expect(notification.title, 'Water goal · Daily reminder');
      expect(notification.body, contains('Drink up and keep going.'));
      expect(notification.body, contains('1.0 / 2.5 L today'));
      expect(notification.body, contains('hydration goal'));
    });
  });

  testWidgets(
    'Home reminders send a notification preview and grade Diet Planner data',
    (tester) async {
      await pumpGuestHome(tester);
      await showReminders(tester);

      expect(find.text('REMINDERS & ACCEPTANCE'), findsOneWidget);
      expect(find.text('ACCEPTANCE - PERFORMANCE GRADES'), findsOneWidget);

      // All four grading scopes are rendered, even before diet data exists.
      for (final scope in <String>['daily', 'weekly', 'monthly', 'yearly']) {
        expect(
          find.byKey(Key('performance-scope-$scope')),
          findsOneWidget,
          reason: '$scope scope card should be shown',
        );
      }

      // Enabling a reminder defaults it to a daily cadence and persists it.
      final calorieToggle = find.byKey(const Key('reminder-toggle-calorie'));
      await tester.ensureVisible(calorieToggle);
      await tester.pumpAndSettle();
      await tester.tap(calorieToggle);
      await tester.pumpAndSettle();

      expect(LocalStore.instance.readBool('reminders.calorie_enabled'), isTrue);
      expect(
        LocalStore.instance.readString('reminders.calorie_frequency'),
        'daily',
      );

      // Frequency can be changed from the dropdown in the section itself.
      await tester.tap(find.byKey(const Key('reminder-frequency-calorie')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weekly').last);
      await tester.pumpAndSettle();
      expect(
        LocalStore.instance.readString('reminders.calorie_frequency'),
        'weekly',
      );

      // The preview shows the same quote + goal copy a push would carry.
      final previewButton = find.byKey(const Key('reminder-preview-calorie'));
      await tester.ensureVisible(previewButton);
      await tester.pumpAndSettle();
      await tester.tap(previewButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byKey(const Key('reminder-notification-calorie')),
        findsOneWidget,
      );
      expect(
        find.textContaining('Calorie goal · Weekly reminder'),
        findsOneWidget,
      );
      expect(
        find.textContaining('finish today\'s calorie goal'),
        findsOneWidget,
      );

      // The quotes menu opens from this section and can shuffle its local
      // random quote pool (the API fetch is covered by the unit tests).
      final quotesEntry = find.text('MOTIVATIONAL QUOTES');
      await tester.ensureVisible(quotesEntry);
      await tester.pumpAndSettle();
      await tester.tap(quotesEntry);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('motivational-quotes-menu')), findsOneWidget);
      expect(find.text('Current quote'), findsOneWidget);
      await tester.tap(find.text('Shuffle'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Logging Diet Planner data refreshes the acceptance grades live.
      final now = DateTime.now();
      DietState.instance.addEntry(
        now,
        DietEntry(
          id: 'reminder-test-food',
          slotHour: 12,
          type: DietActivityType.food,
          label: 'Lunch',
          detail: '',
          calories: 1800,
          createdAt: now,
        ),
      );
      DietState.instance.addEntry(
        now,
        DietEntry(
          id: 'reminder-test-water',
          slotHour: 13,
          type: DietActivityType.water,
          label: 'Water',
          detail: '',
          waterMl: 2000,
          createdAt: now,
        ),
      );
      DietState.instance.addEntry(
        now,
        DietEntry(
          id: 'reminder-test-sleep',
          slotHour: 22,
          type: DietActivityType.rest,
          label: 'Sleep',
          detail: '',
          sleepMinutes: 480,
          createdAt: now,
        ),
      );
      await tester.pumpAndSettle();

      final dailyCard = find.byKey(const Key('performance-scope-daily'));
      expect(
        find.descendant(
          of: dailyCard,
          matching: find.text('1800 / 2000 kcal · 90%'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dailyCard,
          matching: find.text('2.0 / 2.5 L · 80%'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dailyCard, matching: find.text('8.0 h avg')),
        findsOneWidget,
      );
    },
  );

  testWidgets('every goal offers a per-hour notification frequency', (
    tester,
  ) async {
    await pumpGuestHome(tester);
    await showReminders(tester);

    for (final topic in ReminderTopic.values) {
      final toggle = find.byKey(Key('reminder-toggle-${topic.name}'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      final dropdown = find.byKey(Key('reminder-frequency-${topic.name}'));
      await tester.ensureVisible(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(dropdown);
      await tester.pumpAndSettle();

      final perHour = find.text('Per hour').last;
      expect(perHour, findsOneWidget);
      await tester.tap(perHour);
      await tester.pumpAndSettle();

      expect(
        LocalStore.instance.readString('reminders.${topic.name}_frequency'),
        'perHour',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Reminders & Acceptance content opens from its button', (
    tester,
  ) async {
    await pumpGuestHome(tester);
    final button = find.byKey(const Key('reminders-acceptance-button'));
    await tester.scrollUntilVisible(
      button,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('ACCEPTANCE - PERFORMANCE GRADES'), findsNothing);
    expect(find.byKey(const Key('reminder-toggle-calorie')), findsNothing);
    expect(find.byKey(const Key('performance-scope-daily')), findsNothing);

    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.text('ACCEPTANCE - PERFORMANCE GRADES'), findsOneWidget);
    expect(find.byKey(const Key('reminder-toggle-calorie')), findsOneWidget);
    expect(find.byKey(const Key('performance-scope-daily')), findsOneWidget);
    expect(find.byKey(const Key('performance-refresh')), findsOneWidget);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('ACCEPTANCE - PERFORMANCE GRADES'), findsNothing);
    expect(find.byKey(const Key('reminder-toggle-calorie')), findsNothing);
    expect(find.byKey(const Key('performance-scope-daily')), findsNothing);
  });

  testWidgets(
    'performance refresh reports actual activity changes and unchanged state',
    (tester) async {
      await pumpGuestHome(tester);
      await showReminders(tester);

      final refresh = find.byKey(const Key('performance-refresh'));
      await tester.ensureVisible(refresh);
      await tester.pumpAndSettle();

      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(
        find.text('No activity updated. Grades refreshed.'),
        findsOneWidget,
      );

      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(
        find.text('No activity updated. Grades refreshed.'),
        findsOneWidget,
      );
      expect(find.text('Activity updated. Grades refreshed.'), findsNothing);

      // An added zero-calorie activity need not change any letter grade; the
      // refresh result still reflects the genuinely updated source records.
      final now = DateTime.now();
      DietState.instance.addEntry(
        now,
        DietEntry(
          id: 'refresh-status-zero-calorie',
          slotHour: now.hour,
          type: DietActivityType.food,
          label: 'Water-rich snack',
          detail: '',
          createdAt: now,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text('Activity updated. Grades refreshed.'), findsOneWidget);
      expect(find.text('No activity updated. Grades refreshed.'), findsNothing);

      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(
        find.text('No activity updated. Grades refreshed.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('Reminders & Acceptance fits a narrow phone', (tester) async {
    await pumpGuestHome(tester, size: const Size(640, 1280));
    await showReminders(tester);

    expect(
      find.byKey(const Key('reminders-acceptance-section')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // Enabling every reminder exposes all frequency dropdowns and quote
    // controls; the section must lay out without horizontal overflow.
    for (final topic in ReminderTopic.values) {
      final toggle = find.byKey(Key('reminder-toggle-${topic.name}'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
