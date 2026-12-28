import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/ui/qr_view.dart';

/// As long as a pairing code with a fine-grained GitHub token.
final _pairingLength = 'x' * 270;

Future<double> _drawnWidth(WidgetTester tester, {required double available}) async {
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: available),
        child: QrView(_pairingLength),
      ),
    ),
  );
  return tester.getSize(find.byType(QrView)).width;
}

void main() {
  testWidgets('a pairing code is drawn big enough for a phone to focus on', (tester) async {
    expect(await _drawnWidth(tester, available: 700), greaterThan(500));
  });

  testWidgets('a code shrinks to fit a narrow column', (tester) async {
    expect(await _drawnWidth(tester, available: 320), inInclusiveRange(200, 320));
  });
}
