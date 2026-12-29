/// The log-share choice dialog uses large full-width buttons:
/// the previous SimpleDialogOption rows were hard to tap.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/ui/settings_screen.dart';

void main() {
  testWidgets('options are at least 56dp tall and return the choice', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  result = await showDialog<bool>(
                    context: context,
                    builder: (context) => const DebugLogShareChoiceDialog(),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final latest = find.widgetWithText(FilledButton, '最新のログだけ共有');
    final all = find.widgetWithText(OutlinedButton, 'すべてのログを共有');
    expect(latest, findsOneWidget);
    expect(all, findsOneWidget);
    expect(tester.getSize(latest).height, greaterThanOrEqualTo(56));
    expect(tester.getSize(all).height, greaterThanOrEqualTo(56));
    expect(tester.getSize(latest).width, tester.getSize(all).width);

    await tester.tap(latest);
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}
