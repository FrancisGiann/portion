import 'package:calorie_tracker/data/store.dart';
import 'package:calorie_tracker/data/tracker.dart';
import 'package:calorie_tracker/ui/goal_setup.dart';
import 'package:calorie_tracker/ui/widget_studio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _Database extends Fake implements Database {}

Future<Tracker> _tracker() async {
  SharedPreferences.setMockInitialValues({});
  return Tracker(
    TrackerStore(_Database()),
    await SharedPreferences.getInstance(),
  );
}

void main() {
  testWidgets('Studio daily summary anchors its header and progress panel', (
    tester,
  ) async {
    final tracker = await _tracker()
      ..streak = 12;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 340,
              height: 220,
              child: WidgetPreview(tracker, layout: 'Progress & Streak'),
            ),
          ),
        ),
      ),
    );
    final headline = tester.getRect(find.text('2,000 kcal left'));
    final bar = tester.getRect(find.byType(LinearProgressIndicator));
    final eaten = tester.getRect(find.text('0 eaten'));
    final goal = tester.getRect(find.text('2,000 goal'));
    final today = tester.getRect(find.text('Today'));
    final streak = tester.getRect(find.text('12'));
    expect(find.bySemanticsLabel('12 day streak'), findsOneWidget);
    expect(today.center.dy, closeTo(streak.center.dy, 2));
    expect(today.bottom, lessThan(headline.top));
    expect(headline.bottom, lessThan(eaten.top));
    expect(bar.top - eaten.bottom, 6);
    expect(goal.right, bar.right);
    final preview = tester.getRect(find.byType(WidgetPreview));
    expect(preview.bottom - bar.bottom, lessThanOrEqualTo(20));
    expect(today.top - preview.top, lessThanOrEqualTo(21));
    await tester.pumpWidget(const SizedBox.shrink());
    tracker.dispose();
  });

  testWidgets('Studio layouts fit narrow and short preview sizes', (
    tester,
  ) async {
    final tracker = await _tracker();
    for (final layout in widgetLayouts) {
      for (final size in [
        const Size(160, 60),
        const Size(160, 140),
        const Size(260, 95),
        const Size(300, 150),
        const Size(340, 220),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox.fromSize(
                  size: size,
                  child: WidgetPreview(tracker, layout: layout),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: '$layout $size');
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    tracker.dispose();
  });

  testWidgets('Studio exposes layouts and palettes and saves defaults', (
    tester,
  ) async {
    final tracker = await _tracker();
    const channel = MethodChannel('com.giann.calorie_tracker/widgets');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'list' => <dynamic>[],
        'defaults' => <String, dynamic>{
          'id': 0,
          'follow': true,
          'layout': 'Minimal',
          'style': 'Midnight',
        },
        _ => null,
      };
    });
    await tester.pumpWidget(MaterialApp(home: WidgetStudio(tracker)));
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButton<int>), findsNothing);
    expect(find.text('Baby Blue'), findsOneWidget);
    await tester.tap(find.text('Baby Blue'));
    await tester.pumpAndSettle();
    final progress = find.text('Progress & Streak');
    await tester.scrollUntilVisible(
      progress,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(progress);
    await tester.pumpAndSettle();
    await tester.tap(progress);
    await tester.pumpAndSettle();
    final writes = calls.where((c) => c.method == 'configure').toList();
    expect(writes.length, 2);
    expect(writes.last.arguments, containsPair('id', 0));
    expect(writes.last.arguments, containsPair('style', 'Baby Blue'));
    expect(writes.last.arguments, containsPair('layout', 'Progress & Streak'));
    expect(writes.last.arguments, containsPair('follow', false));
    await tester.pumpWidget(const SizedBox.shrink());
    tracker.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'Goal estimate requires inputs and returns only on confirmation',
    (tester) async {
      final tracker = await _tracker();
      int? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await Navigator.push<int>(
                  context,
                  MaterialPageRoute(builder: (_) => GoalSetup(tracker)),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Height · cm'), findsNothing);
      Future<void> advance(String label) async {
        final button = find.text(label);
        await tester.scrollUntilVisible(
          button,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await advance('Estimate my goal');
      await advance('Continue');
      Future<void> enter(String label, String value) async {
        final f = find.widgetWithText(TextField, label);
        await tester.scrollUntilVisible(
          f,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(f, value);
        await tester.pump();
      }

      await enter('Height · cm', '180');
      await enter('Weight · kg', '80');
      await enter('Age · years', '30');
      final male = find.text('Male');
      await tester.scrollUntilVisible(
        male,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(male);
      await tester.pumpAndSettle();
      await advance('Continue');
      await advance('Continue');
      expect(result, isNull);
      final use = find.text('Apply goal');
      await tester.scrollUntilVisible(
        use,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(result, 2150);
      expect(tracker.prefs.getString('adult_goal_profile_v1'), isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
      tracker.dispose();
    },
  );
}
