import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<String>> clicksOn(WidgetTester tester, String word, {required bool clearable}) async {
    final said = <String>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: LookScope(
          look: Look(const LookSettings()),
          child: Choices<String>(
            options: const [('yes', 'Yes'), ('no', 'No')],
            chosen: 'yes',
            onChoose: said.add,
            onClear: clearable ? () => said.add('cleared') : null,
          ),
        ),
      ),
    );
    await tester.tap(find.text(word), warnIfMissed: false);
    return said;
  }

  testWidgets('a click chooses another word', (tester) async {
    expect(await clicksOn(tester, 'No', clearable: false), ['no']);
  });

  testWidgets('the chosen word takes itself back only where that is allowed', (tester) async {
    expect(await clicksOn(tester, 'Yes', clearable: false), isEmpty);
    expect(await clicksOn(tester, 'Yes', clearable: true), ['cleared']);
  });
}
