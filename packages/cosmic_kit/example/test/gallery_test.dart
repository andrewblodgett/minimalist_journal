import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:cosmic_kit_gallery/gallery.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1000, 1500)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Gallery(window: AppWindow(), desktop: DesktopThemeWatcher.fixed(DesktopTheme.unknown)),
    );
  }

  testWidgets('every part builds, and a theme can be chosen', (tester) async {
    await show(tester);
    await tester.tap(find.text('One theme'));
    await tester.pump();
    await tester.tap(find.text('Forest'));
    await tester.pump();
    expect(Look.of(tester.element(find.text('Page title'))).colors.name, 'forest');
  });

  testWidgets('a field takes text, and its right-click menu shows', (tester) async {
    await show(tester);
    final field = find.byType(EditableText).last;
    await tester.enterText(field, 'words');
    await tester.pump();
    await tester.tap(field, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('Select all'), findsOneWidget);
  });
}
