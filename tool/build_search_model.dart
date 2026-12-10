// Fetches the model behind search by meaning and writes the files the journal
// reads, into build/search-model/ (or the folder given):
//
//     dart run tool/build_search_model.dart [folder]
//
// The model is gte-small (Li et al. 2023, MIT licence): a twelve-layer BERT
// that maps a passage to 384 numbers, trained so that texts about the same
// thing land close together. Of the small models that run on the CPU in plain
// Dart (lib/core/bert.dart), it ranked journal-style entries best by far: on a
// labelled set of thirty entries and twenty-four queries (test/core/
// search_model_test.dart), the right entry came first for 20 of 24 queries,
// against 14 for arctic-embed-xs and 17 for all-MiniLM-L6-v2.
//
// Every file is pinned to one revision and checked against its SHA-256, so a
// changed upload is refused rather than shipped. The weights are stored
// compactly (Safetensors.writeCompact: 8-bit matrices with a scale per row),
// a quarter of their float32 size.
//
// The files are not committed. CI runs this before building the Linux bundle,
// and CMake installs the folder as data/search-model next to the app.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:journal/core/safetensors.dart';

const repository = 'thenlper/gte-small';
const revision = '17e1f347d17fe144873b1201da91788898c639cd';

/// What is fetched, by name, with each file's SHA-256.
const pinned = {
  'config.json': '00273cdfb3e05c7304d180270bdef8adae45023e7bdfc396338bdd815943dc59',
  '1_Pooling/config.json': '4be450dde3b0273bb9787637cfbd28fe04a7ba6ab9d36ac48e92b11e350ffc23',
  'vocab.txt': '07eced375cec144d27c900241f3e339478dec958f92fddbc551f295c992038a3',
  'model.safetensors': '9a1eb90bbac323ea08aa5629b624fe6ae75db121b904799c2266a1e2c2de22d2',
};

/// gte-small reads passages and queries alike, with no instruction before a
/// query.
const queryPrefix = '';

/// Downloads are kept here, outside the output folder, so a second run (or a
/// CI cache) skips them.
const downloads = 'build/search-model-download';

Future<void> main(List<String> arguments) async {
  final output = arguments.isEmpty ? 'build/search-model' : arguments.single;
  Directory(downloads).createSync(recursive: true);
  for (final MapEntry(key: name, value: sha) in pinned.entries) {
    await _fetch(name, sha);
  }

  final config = _json('config.json');
  if (config['model_type'] != 'bert' ||
      config['hidden_act'] != 'gelu' ||
      config['position_embedding_type'] != 'absolute') {
    throw StateError('lib/core/bert.dart does not run this model: $config');
  }
  final pooling = _json('1_Pooling/config.json');
  final mean = pooling['pooling_mode_mean_tokens'] == true;
  if (!mean && pooling['pooling_mode_cls_token'] != true) {
    throw StateError('only mean or [CLS] pooling is supported: $pooling');
  }

  stdout.writeln('storing the weights compactly');
  final original = Safetensors.read(File('$downloads/model.safetensors').readAsBytesSync());
  final compact = Safetensors(
    // The encoder only: not the pooler head, which sentence embeddings skip.
    {
      for (final MapEntry(key: name, value: tensor) in original.tensors.entries)
        if (name.startsWith('embeddings.') || name.startsWith('encoder.')) name: tensor,
    },
    metadata: {
      'num_attention_heads': '${config['num_attention_heads']}',
      'layer_norm_eps': '${config['layer_norm_eps']}',
      'pooling': mean ? 'mean' : 'cls',
      'query_prefix': queryPrefix,
      'source': 'https://huggingface.co/$repository/tree/$revision',
    },
  ).writeCompact();

  Directory(output).createSync(recursive: true);
  File('$output/model.safetensors').writeAsBytesSync(compact);
  File('$downloads/vocab.txt').copySync('$output/vocab.txt');
  File('tool/search_model/LICENSE.txt').copySync('$output/LICENSE.txt');
  File('$output/NOTICE.txt').writeAsStringSync(
    'The model behind search by meaning is gte-small by Li et al. (Alibaba DAMO\n'
    'Academy), https://huggingface.co/$repository (revision $revision),\n'
    'released under the MIT License as its model card states (LICENSE.txt).\n'
    'Its weight matrices are stored here as 8-bit integers with a scale per\n'
    'row; nothing else is changed.\n',
  );
  stdout.writeln('wrote $output (${(compact.length / 1e6).toStringAsFixed(1)} MB of weights)');
}

Map<String, Object?> _json(String name) =>
    jsonDecode(File('$downloads/$name').readAsStringSync()) as Map<String, Object?>;

Future<void> _fetch(String name, String sha) async {
  final file = File('$downloads/$name');
  file.parent.createSync(recursive: true);
  if (file.existsSync() && _sha256(file.readAsBytesSync()) == sha) return;
  final url = Uri.https('huggingface.co', '/$repository/resolve/$revision/$name');
  stdout.writeln('fetching $url');
  final client = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  try {
    final response = await (await client.getUrl(url)).close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('${response.statusCode} for $url');
    }
    final bytes = BytesBuilder(copy: false);
    await response.forEach(bytes.add);
    final data = bytes.takeBytes();
    final got = _sha256(data);
    if (got != sha) throw StateError('$name has SHA-256 $got, not the pinned $sha');
    file.writeAsBytesSync(data);
  } finally {
    client.close();
  }
}

String _sha256(List<int> data) => sha256.convert(data).toString();
