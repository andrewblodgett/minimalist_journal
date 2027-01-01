import 'dart:convert';
import 'dart:io';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/forms.dart';
import 'package:journal/core/legacy.dart';
import 'package:journal/core/settings.dart';
import 'package:journal/core/vault.dart';

void main() {
  group('settings', () {
    test('the Python app\'s file is read, its detail font becoming the figures font', () {
      final settings = loadSettings('test/data/python_vault');
      expect(settings.look.theme, 'paper');
      expect(settings.textSize, 22);
      expect(settings.figuresFont, 'Monaspace Xenon');
      expect(settings.look.interfaceFont, defaultLook.interfaceFont);
    });

    test('the top bar fades and typewriter scrolling is off until changed, and both are kept', () {
      const fresh = Settings();
      expect((fresh.fadeTopBar, fresh.typewriter), (true, false));
      final changed = fresh.copyWith(fadeTopBar: false, typewriter: true);
      final read = Settings.fromJson(
        jsonDecode(jsonEncode(changed.toJson())) as Map<String, Object?>,
      );
      expect((read.fadeTopBar, read.typewriter), (false, true));
    });

    test('values are clamped and nonsense is ignored', () {
      final settings = Settings.fromJson({
        'text_size': 200,
        'line_height': 'tall',
        'theme': 'neon',
        'frost_opacity': 0.1,
      });
      expect(settings.textSize, 32);
      expect(settings.lineHeight, 1.55);
      expect(settings.look.theme, defaultLook.theme);
      expect(settings.look.glassOpacity, glassOpacities.first);
    });

    test("the look from before it could be COSMIC's is kept, but COSMIC's comes first", () {
      final look = Settings.fromJson({
        'theme': 'dim',
        'interface_font': 'IBM Plex Sans',
        'frost': false,
        'frost_opacity': 0.68,
      }).look;
      expect(look.source, LookSource.cosmic);
      expect((look.theme, look.interfaceFont, look.glass), ('dim', 'IBM Plex Sans', false));
      expect(look.glassOpacity, 0.7, reason: 'the nearest step');
      expect(look.interfaceSize, desktopSize);
      final changed = const Settings().copyWith(look: look.copyWith(source: LookSource.oneTheme));
      final read = Settings.fromJson(
        jsonDecode(jsonEncode(changed.toJson())) as Map<String, Object?>,
      );
      expect(read.look, changed.look);
    });
  });

  group('tracker form', () {
    final seed = crypto.generateSeed();
    final key = formsKeyFromSeed(seed);
    final form = TrackerForm([
      TrackerField.create('Took meds', FieldKind.checkbox),
      TrackerField.create(
        'Mood',
        FieldKind.scale,
      ).copyWith(low: 1, high: 7, meaning: '4 = ordinary'),
      TrackerField.create('Slept', FieldKind.number).copyWith(unit: 'hours'),
      TrackerField.create('Weather', FieldKind.choice).copyWith(options: ['sun', 'rain']),
      TrackerField.create('Old question', FieldKind.text).copyWith(archived: true),
    ]);

    test('is sealed: the labels never appear in the file', () {
      final root = Directory.systemTemp.createTempSync('forms-').path;
      saveForm(root, key, form);
      expect(File('$root/$formsFile').readAsStringSync(), isNot(contains('meds')));
      final loaded = loadForm(root, key);
      expect(loaded.fields.map((f) => f.label), form.fields.map((f) => f.label));
      expect(loaded.active.length, 4);
      expect((loaded.fields[1].high, loaded.fields[1].meaning), (7, '4 = ordinary'));
      expect(loaded.fields[2].meaning, isEmpty);
      expect(
        () => loadForm(root, formsKeyFromSeed(crypto.generateSeed())),
        throwsA(isA<crypto.DecryptionError>()),
      );
    });

    test('keeps only answers that fit their field', () {
      final [meds, mood, slept, weather, _] = form.fields;
      expect(
        form.clean({meds.id: true, mood.id: 9, slept.id: 7.5, weather.id: 'snow', 'gone': 1}),
        {meds.id: true, slept.id: 7.5},
      );
    });
  });

  group('old entries from the first version', () {
    test('are decrypted, deduplicated, and keep their place', () async {
      final scan = await scanLegacy([
        'test/data/legacy/saved_entries',
        'test/data/legacy/test_entries',
      ], 'an old password');
      expect(scan.failed, isEmpty);
      expect(scan.duplicates.single, endsWith('test_entries/entry_2025-11-16_14-05.txt'));
      final bodies = {for (final e in scan.entries) e.body: e};
      expect(bodies['First line.\nSecond line.']!.place, 'Somewhere, Some County');
      expect(bodies['First line.\nSecond line.']!.created.wall.minute, 5);
      expect(bodies['Morning pages. Café.']!.place, isNull);
      expect(bodies['No header at all, just words.']!.created.wall.hour, 22);
    });

    test('a wrong password reads nothing and says so', () async {
      await expectLater(
        scanLegacy(['test/data/legacy/saved_entries'], 'wrong'),
        throwsA(isA<WrongOldPassword>()),
      );
    });

    test('importing twice adds nothing the second time', () async {
      final root = Directory.systemTemp.createTempSync('legacy-').path;
      final vault = await Vault.create(
        root,
        'x',
        kdf: crypto.KdfParams(
          salt: crypto.randomBytes(16),
          memoryKib: 256,
          iterations: 1,
          lanes: 1,
        ),
      );
      final scan = await scanLegacy(['test/data/legacy/saved_entries'], 'an old password');
      expect(importLegacy(vault, [], scan).imported, 2);
      final current = (await vault.loadAll()).entries;
      expect(current.firstWhere((e) => e.place != null).place, 'Somewhere, Some County');
      final again = importLegacy(vault, current, scan);
      expect((again.imported, again.alreadyThere), (0, 2));
      expect(
        utf8.decode(File(vault.entryPaths().first).readAsBytesSync()),
        isNot(contains('County')),
      );
    });
  });
}
