/// Your tracker form: fields you define in Settings, shown under each new entry.
///
/// Each field has a random id, and an entry stores its answers by id, so renaming
/// a field keeps its history and archiving one hides it from new entries without
/// touching old ones.
///
/// The phone has to read the form to show it, but must never read an entry, and
/// field labels can be private ("took meds"). So the form is encrypted with its
/// own key, derived from the journal's seed, and the pairing file gives that key
/// (and only that key) to the phone. A lost phone reveals your labels, never an
/// entry. A computer keeps the key too, so that it can show the form while the
/// journal is locked. The file is `forms.sealed`, and it syncs like the rest of the
/// journal.
library;

import 'dart:convert';
import 'dart:io';

import 'crypto.dart' as crypto;
import 'files.dart';

const formsFile = 'forms.sealed';
final _formsKeyInfo = utf8.encode('minimalist-journal/forms-key/v1');
final _formsAd = utf8.encode('minimalist-journal/forms/v1');

enum FieldKind {
  checkbox('Checkbox'),
  scale('Scale'),
  number('Number'),
  text('Short text'),
  choice('Choice');

  const FieldKind(this.label);
  final String label;
}

class TrackerField {
  const TrackerField({
    required this.id,
    required this.label,
    required this.kind,
    this.low = 1,
    this.high = 5,
    this.meaning = '',
    this.unit = '',
    this.options = const [],
    this.archived = false,
  });

  factory TrackerField.create(String label, FieldKind kind) =>
      TrackerField(id: uuid4().substring(0, 8), label: label, kind: kind);

  final String id;
  final String label;
  final FieldKind kind;

  /// The ends of a scale.
  final int low;
  final int high;

  /// What the numbers of a scale stand for, such as "3 = an ordinary day", shown
  /// beside it so that they mean the same every day.
  final String meaning;

  /// Shown after a number, such as "hours" or "km".
  final String unit;

  /// The choices of a choice field.
  final List<String> options;

  /// Hidden from new entries; old answers stay.
  final bool archived;

  TrackerField copyWith({
    String? label,
    FieldKind? kind,
    int? low,
    int? high,
    String? meaning,
    String? unit,
    List<String>? options,
    bool? archived,
  }) => TrackerField(
    id: id,
    label: label ?? this.label,
    kind: kind ?? this.kind,
    low: low ?? this.low,
    high: high ?? this.high,
    meaning: meaning ?? this.meaning,
    unit: unit ?? this.unit,
    options: options ?? this.options,
    archived: archived ?? this.archived,
  );

  /// The value as stored, or null when it does not fit this field (such answers
  /// are left out of the entry rather than saved wrong).
  Object? accept(Object? value) => switch (kind) {
    FieldKind.checkbox => value is bool ? value : null,
    FieldKind.scale => value is num && value >= low && value <= high ? value.round() : null,
    FieldKind.number => value is num && value.isFinite ? value : null,
    FieldKind.text => value is String && value.trim().isNotEmpty ? value.trim() : null,
    FieldKind.choice => value is String && options.contains(value) ? value : null,
  };

  Map<String, Object> toJson() => {
    'id': id,
    'label': label,
    'kind': kind.name,
    if (kind == FieldKind.scale) ...{
      'low': low,
      'high': high,
      if (meaning.isNotEmpty) 'meaning': meaning,
    },
    if (kind == FieldKind.number && unit.isNotEmpty) 'unit': unit,
    if (kind == FieldKind.choice) 'options': options,
    if (archived) 'archived': true,
  };

  static TrackerField? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final kind = FieldKind.values.where((k) => k.name == json['kind']).firstOrNull;
    final id = json['id'], label = json['label'];
    if (kind == null || id is! String || label is! String) return null;
    final low = json['low'], high = json['high'], options = json['options'];
    return TrackerField(
      id: id,
      label: label,
      kind: kind,
      low: low is int ? low : 1,
      high: high is int && high > (low is int ? low : 1) ? high : 5,
      meaning: json['meaning'] is String ? json['meaning']! as String : '',
      unit: json['unit'] is String ? json['unit']! as String : '',
      options: options is List ? options.whereType<String>().toList() : const [],
      archived: json['archived'] == true,
    );
  }
}

class TrackerForm {
  const TrackerForm([this.fields = const []]);

  final List<TrackerField> fields;

  /// The fields new entries show.
  List<TrackerField> get active => [
    for (final f in fields)
      if (!f.archived) f,
  ];

  TrackerField? byId(String id) => fields.where((f) => f.id == id).firstOrNull;

  /// Only the answers that fit their field; unknown or blank ones are dropped.
  Map<String, Object> clean(Map<String, Object?> answers) => {
    for (final MapEntry(:key, :value) in answers.entries) key: ?byId(key)?.accept(value),
  };

  Map<String, Object> toJson() => {
    'v': 1,
    'fields': [for (final field in fields) field.toJson()],
  };

  static TrackerForm fromJson(Map<String, Object?> json) {
    final fields = json['fields'];
    return TrackerForm([
      if (fields is List)
        for (final field in fields) ?TrackerField.fromJson(field),
    ]);
  }
}

const formsKeySize = 32;

/// The key that opens `forms.sealed`, derived from the journal's seed
/// ([formsKeySize] bytes).
List<int> formsKeyFromSeed(List<int> seed) => crypto.hkdfSha256(seed, _formsKeyInfo);

/// The forms key kept in the file [path], or null when there is none to use.
List<int>? recallFormsKey(String path) {
  try {
    final key = crypto.b64decode(File(path).readAsStringSync());
    return key.length == formsKeySize ? key : null;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

/// Keep [key] in the file [path], for you alone to read.
void rememberFormsKey(String path, List<int> key) =>
    writeAtomic(path, utf8.encode(crypto.b64encode(key)), private: true);

List<int> sealForm(List<int> key, TrackerForm form) {
  final nonce = crypto.randomBytes(crypto.nonceSize);
  final ciphertext = crypto.aeadEncrypt(
    key,
    nonce,
    utf8.encode(jsonEncode(form.toJson())),
    _formsAd,
  );
  return utf8.encode(
    jsonEncode({'v': 1, 'nonce': crypto.b64encode(nonce), 'ct': crypto.b64encode(ciphertext)}),
  );
}

TrackerForm openForm(List<int> key, List<int> data) {
  try {
    final record = jsonDecode(utf8.decode(data)) as Map<String, Object?>;
    final plaintext = crypto.aeadDecrypt(
      key,
      crypto.b64decode(record['nonce']! as String),
      crypto.b64decode(record['ct']! as String),
      _formsAd,
    );
    return TrackerForm.fromJson(jsonDecode(utf8.decode(plaintext)) as Map<String, Object?>);
  } on crypto.DecryptionError {
    rethrow;
  } catch (_) {
    throw const crypto.DecryptionError('forms.sealed is damaged');
  }
}

/// The form in [folder] (the journal, or the phone's copy), or an empty one.
TrackerForm loadForm(String folder, List<int> key) {
  final file = File('$folder/$formsFile');
  return file.existsSync() ? openForm(key, file.readAsBytesSync()) : const TrackerForm();
}

void saveForm(String folder, List<int> key, TrackerForm form) =>
    writeAtomic('$folder/$formsFile', sealForm(key, form));
