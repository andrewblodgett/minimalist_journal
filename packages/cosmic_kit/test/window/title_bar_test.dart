import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures.dart';

void main() {
  late TitleBarStyle style;

  Future<void> show(WidgetTester tester, Look look) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: LookScope(
        look: look,
        child: Align(
          alignment: Alignment.topLeft,
          child: TitleBar(
            window: AppWindow(),
            child: Builder(
              builder: (context) {
                style = TitleBarStyle.of(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    ),
  );

  final compact = darkTheme.withToolkit(headerDensity: Density.compact);

  testWidgets("on COSMIC's glass it is in COSMIC's header colors", (tester) async {
    await show(tester, Look(const LookSettings(), desktop: compact, blurred: true));
    expect(style.control.color, darkTheme.colors!.accentText);
    expect(style.text.color, darkTheme.colors!.text);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    final gray = Color.lerp(darkTheme.colors!.background, darkTheme.colors!.text, 0.5);
    expect([style.control.color, style.text.color], everyElement(gray));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(style.control.color, darkTheme.colors!.accentText);
  });

  testWidgets("it is as tall as COSMIC's headers, with no line under it", (tester) async {
    await show(tester, Look(const LookSettings(), desktop: compact));
    expect(tester.getSize(find.byType(TitleBar)).height, 39);
    expect(find.byType(Hairline), findsNothing);

    await show(tester, Look(const LookSettings(), desktop: darkTheme));
    expect(tester.getSize(find.byType(TitleBar)).height, 47);

    await show(tester, Look(const LookSettings(source: LookSource.oneTheme)));
    expect(find.byType(Hairline), findsOneWidget);
  });

  testWidgets('the tab showing is tinted and heavier on COSMIC', (tester) async {
    Future<(Color?, FontWeight?)> tab(Look look, {required bool selected}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LookScope(
            look: look,
            child: Align(
              child: BarTab(label: 'Write', selected: selected, onTap: () {}),
            ),
          ),
        ),
      );
      final box = tester.widget<Container>(find.byType(Container)).decoration! as BoxDecoration;
      return (box.color, tester.widget<Text>(find.text('Write')).style!.fontWeight);
    }

    final cosmic = Look(const LookSettings(), desktop: compact);
    expect(await tab(cosmic, selected: true), (textButtonHover, FontWeight.w600));
    expect((await tab(cosmic, selected: false)).$1, clear);
    final named = Look(const LookSettings(source: LookSource.oneTheme));
    expect((await tab(named, selected: true)).$1, clear);
  });
}
