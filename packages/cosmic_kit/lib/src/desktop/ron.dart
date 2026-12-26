/// Just enough of RON (Rust's object notation, which COSMIC writes its
/// settings in) to take a value apart.
library;

/// The fields of the struct [text] holds, by name, each still as text:
/// `(base: "#0F0F0FFF", component: (on: "#FFFFFFFF"))` has a `base` and a
/// `component`. Empty if [text] is not a struct.
Map<String, String> ronFields(String text) {
  final fields = <String, String>{};
  for (final item in ronItems(text)) {
    final colon = item.indexOf(':');
    if (colon < 0) continue;
    fields[item.substring(0, colon).trim()] = item.substring(colon + 1).trim();
  }
  return fields;
}

/// The comma-separated items between the outermost brackets of [text], round
/// or square, each still as text. Empty if there are no brackets.
List<String> ronItems(String text) {
  final trimmed = text.trim();
  if (trimmed.length < 2 ||
      !'(['.contains(trimmed[0]) ||
      !')]'.contains(trimmed[trimmed.length - 1])) {
    return const [];
  }
  final items = <String>[];
  final body = trimmed.substring(1, trimmed.length - 1);
  var depth = 0, start = 0;
  var inString = false;
  for (var i = 0; i < body.length; i++) {
    final character = body[i];
    if (character == '"') inString = !inString;
    if (inString) continue;
    if ('(['.contains(character)) depth++;
    if (')]'.contains(character)) depth--;
    if (character == ',' && depth == 0) {
      items.add(body.substring(start, i).trim());
      start = i + 1;
    }
  }
  items.add(body.substring(start).trim());
  return [
    for (final item in items)
      if (item.isNotEmpty) item,
  ];
}

/// What is inside `Some(…)`, or null for `None` or anything else.
String? ronSome(String text) {
  final trimmed = text.trim();
  if (!trimmed.startsWith('Some(') || !trimmed.endsWith(')')) return null;
  return trimmed.substring('Some('.length, trimmed.length - 1).trim();
}

bool? ronBool(String text) => bool.tryParse(text.trim());

/// The text inside quotes, or null.
String? ronString(String text) => RegExp(r'^"([^"]*)"$').firstMatch(text.trim())?[1];
