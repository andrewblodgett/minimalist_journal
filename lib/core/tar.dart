/// Reading the archives GitHub serves, in memory (nothing is extracted to disk).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The regular files in a gzipped tar archive: (path, bytes). Reads only what
/// GitHub's tarballs use (ustar headers, plus pax headers for long paths).
List<(String, List<int>)> readTarGz(List<int> gzipped) {
  final tar = Uint8List.fromList(gzip.decode(gzipped));
  final files = <(String, List<int>)>[];
  String field(int start, int length) {
    final end = tar.indexOf(0, start);
    return ascii.decode(tar.sublist(start, end < 0 || end > start + length ? start + length : end));
  }

  String? longName;
  var offset = 0;
  while (offset + 512 <= tar.length && tar[offset] != 0) {
    final size = int.parse(
      field(offset + 124, 12).trim().isEmpty ? '0' : field(offset + 124, 12).trim(),
      radix: 8,
    );
    final type = String.fromCharCode(tar[offset + 156]);
    final prefix = field(offset + 345, 155);
    var name = field(offset, 100);
    if (prefix.isNotEmpty) name = '$prefix/$name';
    final dataStart = offset + 512;
    final data = tar.sublist(dataStart, dataStart + size);
    if (type == 'x') {
      // A pax header: "<length> path=<name>\n" records for the next member.
      for (final record in utf8.decode(data).split('\n')) {
        final equals = record.indexOf('=');
        final space = record.indexOf(' ');
        if (space >= 0 && equals > space && record.substring(space + 1, equals) == 'path') {
          longName = record.substring(equals + 1);
        }
      }
    } else if (type == '0' || type == '\u0000') {
      files.add((longName ?? name, data));
      longName = null;
    } else if (type != 'g') {
      longName = null;
    }
    offset = dataStart + ((size + 511) ~/ 512) * 512;
  }
  return files;
}
