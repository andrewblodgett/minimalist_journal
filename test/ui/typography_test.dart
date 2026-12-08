import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every text size comes from the scale in typography.dart, so the sizes form
/// one hierarchy and nothing drifts. A size set anywhere else fails here.
void main() {
  test('only typography.dart sets a font size', () {
    final offenders = [
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') &&
            !file.path.endsWith('typography.dart') &&
            file.readAsStringSync().contains('fontSize:'))
          file.path,
    ];
    expect(offenders, isEmpty);
  });
}
