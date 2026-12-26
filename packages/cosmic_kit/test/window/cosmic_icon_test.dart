import 'dart:io';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every icon is in the package', () {
    for (final icon in CosmicIcon.values) {
      expect(File(icon.asset).existsSync(), isTrue, reason: icon.asset);
    }
  });
}
