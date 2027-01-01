// What a screen reader is told about each control.

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: LookScope(
        look: Look(const LookSettings()),
        child: Center(child: child),
      ),
    ),
  );

  testWidgets('a button says it is one, and whether it can be used', (tester) async {
    await show(tester, Button('Save', onTap: () {}));
    expect(
      tester.getSemantics(find.text('Save')),
      isSemantics(label: 'Save', isButton: true, isEnabled: true, hasTapAction: true),
    );
    await show(tester, const Button('Save', onTap: null));
    expect(
      tester.getSemantics(find.text('Save')),
      isSemantics(label: 'Save', isButton: true, isEnabled: false, hasTapAction: false),
    );
  });

  testWidgets('a button with only an icon has a name', (tester) async {
    await show(tester, IconButton(CosmicIcon.close, tooltip: 'Close', onTap: () {}));
    expect(
      tester.getSemantics(find.byType(CosmicIconView)),
      isSemantics(label: 'Close', isButton: true),
    );
  });

  testWidgets('a choice says whether it is the one made', (tester) async {
    await show(
      tester,
      Choices<int>(options: const [(1, 'One'), (2, 'Two')], chosen: 1, onChoose: (_) {}),
    );
    expect(tester.getSemantics(find.text('One')), isSemantics(isSelected: true, isEnabled: true));
    expect(tester.getSemantics(find.text('Two')), isSemantics(isSelected: false));
  });

  testWidgets('a switch is named by its row, and says whether it is on', (tester) async {
    await show(tester, ToggleRow(label: 'Glass', value: true, onChanged: (_) {}));
    expect(
      tester.getSemantics(find.text('Glass')),
      isSemantics(label: 'Glass', isToggled: true, isButton: false, hasTapAction: true),
    );
  });
}
