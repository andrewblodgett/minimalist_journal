// Fetches the bundled fonts (lib/core/fonts.dart) from Fontsource on npm and
// writes them to assets/fonts/ as TTF, with their licenses, and lists them in
// pubspec.yaml.
//
// Fontsource splits each font by character subset. For every font and style
// this writes the `latin` subset as the family itself and `latin-ext` as a
// second family, "<name> Ext", which the app names as a fallback. Fontsource
// ships WOFF 1 files, which are TTF tables compressed with zlib, so turning
// them back into TTF needs nothing beyond dart:io.
//
// Run it when the list of fonts changes, and commit what it writes:
//
//     dart run tool/build_fonts.dart

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:journal/core/fonts.dart';
import 'package:journal/core/sync.dart' show readTarGz;

const registry = 'https://registry.npmjs.org';
const output = 'assets/fonts';
const pubspecBegin = '  # fonts: begin (written by tool/build_fonts.dart)';
const pubspecEnd = '  # fonts: end';

Future<void> main() async {
  final client = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  final folder = Directory(output);
  if (folder.existsSync()) folder.deleteSync(recursive: true);
  Directory('$output/licenses').createSync(recursive: true);

  final sources = <String>[];
  final families = <String, List<(String file, String style)>>{};
  try {
    for (final font in bundledFonts) {
      final (version, files) = await _package(client, font.package);
      sources.add('@fontsource/${font.package}@$version');
      File('$output/licenses/${font.package}.txt').writeAsBytesSync(files['package/LICENSE']!);
      for (final style in ['normal', if (font.italic) 'italic']) {
        for (final (subset, family) in [
          ('latin', font.family),
          ('latin-ext', font.extendedFamily),
        ]) {
          final woff = files['package/files/${font.package}-$subset-400-$style.woff'];
          if (woff == null) continue; // a font without that subset
          final name = '${font.package}-$subset-$style.ttf';
          File('$output/$name').writeAsBytesSync(woffToTtf(woff));
          families.putIfAbsent(family, () => []).add((name, style));
        }
      }
      stdout.writeln('${font.family}: $version');
    }
  } finally {
    client.close();
  }

  File('$output/SOURCES.txt').writeAsStringSync(
    'Written by tool/build_fonts.dart from these Fontsource packages '
    '(weight 400; subsets latin, and latin-ext as "<name> Ext").\n'
    'Every font is under the SIL Open Font License 1.1; see licenses/.\n\n'
    '${sources.join('\n')}\n',
  );
  _writePubspec(families);
}

/// The package's version and its files (path -> bytes).
Future<(String, Map<String, List<int>>)> _package(HttpClient client, String package) async {
  final metadata = jsonDecode(
    utf8.decode(await _get(client, '$registry/@fontsource%2f$package/latest')),
  ) as Map<String, Object?>;
  final tarball = (metadata['dist']! as Map<String, Object?>)['tarball']! as String;
  final files = {for (final (name, data) in readTarGz(await _get(client, tarball))) name: data};
  return (metadata['version']! as String, files);
}

Future<List<int>> _get(HttpClient client, String url) async {
  final response = await (await client.getUrl(Uri.parse(url))).close();
  if (response.statusCode != 200) throw HttpException('${response.statusCode} for $url');
  final bytes = await response.fold<BytesBuilder>(BytesBuilder(), (b, d) => b..add(d));
  return bytes.takeBytes();
}

/// A WOFF 1 file as the TrueType/OpenType file it was made from.
///
/// WOFF is the font's tables, each zlib-compressed when that made it smaller,
/// behind a directory recording each table's original length and checksum.
Uint8List woffToTtf(List<int> woff) {
  final input = ByteData.sublistView(Uint8List.fromList(woff));
  if (input.getUint32(0) != 0x774F4646) throw const FormatException('not a WOFF file'); // wOFF
  final flavor = input.getUint32(4);
  final count = input.getUint16(12);

  final tables = <({int tag, int checksum, Uint8List data})>[];
  for (var i = 0; i < count; i++) {
    final entry = 44 + 20 * i;
    final offset = input.getUint32(entry + 4);
    final compressed = input.getUint32(entry + 8);
    final length = input.getUint32(entry + 12);
    final stored = Uint8List.sublistView(input, offset, offset + compressed);
    tables.add((
      tag: input.getUint32(entry),
      checksum: input.getUint32(entry + 16),
      data: compressed < length ? Uint8List.fromList(zlib.decode(stored)) : stored,
    ));
  }

  // The offset table, the table records, then each table padded to 4 bytes.
  var power = 1, log2 = 0;
  while (power * 2 <= count) {
    power *= 2;
    log2++;
  }
  final headerLength = 12 + 16 * count;
  final total = tables.fold(headerLength, (sum, t) => sum + (t.data.length + 3) ~/ 4 * 4);
  final out = ByteData(total);
  out
    ..setUint32(0, flavor)
    ..setUint16(4, count)
    ..setUint16(6, power * 16)
    ..setUint16(8, log2)
    ..setUint16(10, count * 16 - power * 16);
  var offset = headerLength;
  int? headOffset;
  for (final (index, table) in tables.indexed) {
    final record = 12 + 16 * index;
    out
      ..setUint32(record, table.tag)
      ..setUint32(record + 4, table.checksum)
      ..setUint32(record + 8, offset)
      ..setUint32(record + 12, table.data.length);
    out.buffer.asUint8List().setAll(offset, table.data);
    if (table.tag == 0x68656164) headOffset = offset; // head
    offset += (table.data.length + 3) ~/ 4 * 4;
  }

  // The head table holds an adjustment that makes the whole file sum to a
  // fixed value; the layout here may differ from the original, so redo it.
  if (headOffset != null) {
    out.setUint32(headOffset + 8, 0);
    var sum = 0;
    for (var i = 0; i < total; i += 4) {
      sum = (sum + out.getUint32(i)) & 0xFFFFFFFF;
    }
    out.setUint32(headOffset + 8, (0xB1B0AFBA - sum) & 0xFFFFFFFF);
  }
  return out.buffer.asUint8List();
}

void _writePubspec(Map<String, List<(String, String)>> families) {
  final pubspec = File('pubspec.yaml');
  final text = pubspec.readAsStringSync();
  final start = text.indexOf(pubspecBegin);
  final end = text.indexOf(pubspecEnd);
  if (start < 0 || end < start) {
    throw StateError('pubspec.yaml needs the lines:\n$pubspecBegin\n$pubspecEnd');
  }
  final block = StringBuffer('$pubspecBegin\n  fonts:\n');
  for (final MapEntry(key: family, value: files) in families.entries) {
    block.writeln('    - family: $family\n      fonts:');
    for (final (file, style) in files) {
      block.writeln('        - asset: $output/$file');
      if (style == 'italic') block.writeln('          style: italic');
    }
  }
  pubspec.writeAsStringSync(text.replaceRange(start, end, block.toString()));
}
