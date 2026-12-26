import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures.dart';

void main() {
  const channel = MethodChannel('cosmic_kit/window');

  /// A runner that can blur, and remembers what it was asked.
  late List<(String, Object?)> asked;
  late BuildContext inside;

  Future<void> show(WidgetTester tester, {LookSettings settings = const LookSettings()}) async {
    asked = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      asked.add((call.method, call.arguments));
      return switch (call.method) {
        'setBlur' => call.arguments,
        'state' => {'cornerRadius': 12, 'blurAvailable': true},
        _ => null,
      };
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
    );
    await tester.pumpWidget(
      CosmicApp(
        title: 'Test',
        window: AppWindow(),
        desktop: DesktopThemeWatcher.fixed(darkTheme),
        settings: settings,
        child: Builder(
          builder: (context) {
            inside = context;
            return Text('$settings', style: Look.of(context).type.text);
          },
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> sendState(WidgetTester tester, Map<String, Object?> state) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('state', state)),
      (_) {},
    );
    await tester.pump();
  }

  testWidgets("the window gets COSMIC's corners and glass", (tester) async {
    await show(tester);
    expect(asked, contains(('setCornerRadius', 12.0)));
    expect(asked, contains(('setBlur', true)));
    expect(Look.of(inside).isGlass, isTrue);
  });

  testWidgets('maximizing makes it solid, and restoring makes it glass again', (tester) async {
    await show(tester);
    await sendState(tester, {'maximized': true});
    expect(asked.last, ('setBlur', false));
    expect(Look.of(inside).isGlass, isFalse);
    await sendState(tester, {'cornerRadius': 12});
    await tester.pump();
    expect(asked.last, ('setBlur', true));
    expect(Look.of(inside).isGlass, isTrue);
  });

  testWidgets('a panel hands gray text to what is in it', (tester) async {
    late Look onPanel;
    await tester.pumpWidget(
      LookScope(
        look: Look(const LookSettings(), desktop: darkTheme, blurred: true),
        child: Panel(
          child: Builder(
            builder: (context) {
              onPanel = Look.of(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(onPanel.surface, Surface.panel);
    expect(onPanel.colors.detail, isNot(onPanel.colors.ink));
  });

  testWidgets('a clear panel adds nothing to the glass, and keeps its gray text', (tester) async {
    late Look onPanel;
    await tester.pumpWidget(
      LookScope(
        look: Look(const LookSettings(), desktop: darkTheme, blurred: true),
        child: Panel(
          clear: true,
          child: Builder(
            builder: (context) {
              onPanel = Look.of(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final box = tester.widget<DecoratedBox>(find.byType(DecoratedBox));
    expect((box.decoration as BoxDecoration).color, isNull);
    expect(onPanel.colors.detail, isNot(onPanel.colors.ink));
  });
}
