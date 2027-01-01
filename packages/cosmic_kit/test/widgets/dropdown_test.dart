import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> chosen;

  Future<void> show(WidgetTester tester) async {
    chosen = [];
    await tester.pumpWidget(
      CosmicApp(
        title: 'Test',
        window: AppWindow(),
        desktop: DesktopThemeWatcher.fixed(DesktopTheme.unknown),
        settings: const LookSettings(),
        child: Center(
          child: Dropdown<String>(
            options: const [('a', 'Apple'), ('b', 'Banana'), ('c', 'Cherry')],
            chosen: 'b',
            onChoose: chosen.add,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('shows the choice made, and the rest only in its menu', (tester) async {
    await show(tester);
    expect(find.text('Banana'), findsOneWidget);
    expect(find.text('Cherry'), findsNothing);
    await tester.tap(find.text('Banana'));
    await tester.pump();
    await tester.tap(find.text('Cherry'));
    await tester.pump();
    expect(chosen, ['c']);
    expect(find.text('Apple'), findsNothing, reason: 'the menu closed');
  });

  testWidgets('its menu starts at the choice made, for the arrow keys', (tester) async {
    await show(tester);
    await tester.tap(find.text('Banana'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(chosen, ['a']);
  });
}
