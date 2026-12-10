/// A BERT encoder in plain Dart: it turns a passage's token ids into one
/// vector of 384 numbers, its embedding, such that passages about the same
/// thing get vectors pointing the same way.
///
/// This is the standard BERT computation (Devlin et al. 2019), the same one
/// Hugging Face's `BertModel` runs:
///
///  1. Each token starts as its word's vector plus its position's vector,
///     layer-normalized.
///  2. Each of the six layers lets every token look at every other through
///     12 attention heads, then passes each token through a small two-layer
///     network (384 → 1536 → 384, GELU between); each step is added back onto
///     its input and layer-normalized.
///  3. The rows become one vector, scaled to length 1: their average (mean
///     pooling), or the first row, [CLS], for models trained to gather the
///     passage's meaning there. The model file says which.
///
/// Matrix products use Float32x4, four lanes at a time. A sequence is run on
/// its own, never padded into a batch, so attention needs no mask.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'safetensors.dart';

enum Pooling { cls, mean }

class BertEncoder {
  BertEncoder._({
    required this.words,
    required this.positions,
    required this.tokenType,
    required this.embeddingNorm,
    required this.layers,
    required this.heads,
    required this.pooling,
  }) : width = embeddingNorm.gain.length;

  /// Reads the weights of a Hugging Face `BertModel` checkpoint. [heads],
  /// [eps] and [pooling] come from the file's metadata unless given.
  factory BertEncoder.fromSafetensors(
    Safetensors file, {
    int? heads,
    double? eps,
    Pooling? pooling,
  }) {
    heads ??= int.parse(file.metadata['num_attention_heads'] ?? '12');
    eps ??= double.parse(file.metadata['layer_norm_eps'] ?? '1e-12');
    pooling ??= Pooling.values.byName(file.metadata['pooling'] ?? 'cls');
    Float32List values(String name) => file[name].values;
    Linear linear(String name) => Linear(values('$name.weight'), values('$name.bias'));
    LayerNorm norm(String name) => LayerNorm(values('$name.weight'), values('$name.bias'), eps!);

    final layers = <BertLayer>[];
    for (var i = 0; file.tensors.containsKey('encoder.layer.$i.attention.self.query.weight'); i++) {
      final at = 'encoder.layer.$i';
      layers.add(
        BertLayer(
          query: linear('$at.attention.self.query'),
          key: linear('$at.attention.self.key'),
          value: linear('$at.attention.self.value'),
          attentionOutput: linear('$at.attention.output.dense'),
          attentionNorm: norm('$at.attention.output.LayerNorm'),
          up: linear('$at.intermediate.dense'),
          down: linear('$at.output.dense'),
          outputNorm: norm('$at.output.LayerNorm'),
        ),
      );
    }
    return BertEncoder._(
      words: values('embeddings.word_embeddings.weight'),
      positions: values('embeddings.position_embeddings.weight'),
      tokenType: values('embeddings.token_type_embeddings.weight'),
      embeddingNorm: norm('embeddings.LayerNorm'),
      layers: layers,
      heads: heads,
      pooling: pooling,
    );
  }

  /// One row of [width] values per vocabulary token, and per position.
  final Float32List words;
  final Float32List positions;

  /// Its first row: every token here is of type 0 (a single passage).
  final Float32List tokenType;
  final LayerNorm embeddingNorm;
  final List<BertLayer> layers;
  final int heads;
  final Pooling pooling;
  final int width;

  int get maxTokens => positions.length ~/ width;

  /// The unit-length embedding of [ids], which must start with [CLS].
  Float32List embed(List<int> ids) {
    if (ids.isEmpty || ids.length > maxTokens) {
      throw ArgumentError('between 1 and $maxTokens tokens, not ${ids.length}');
    }
    var hidden = Float32List(ids.length * width);
    for (var t = 0; t < ids.length; t++) {
      final row = t * width;
      for (var i = 0; i < width; i++) {
        hidden[row + i] = words[ids[t] * width + i] + positions[row + i] + tokenType[i];
      }
    }
    embeddingNorm.applyRows(hidden, ids.length);
    for (var i = 0; i < layers.length; i++) {
      // With [CLS] pooling only the first row is read at the end, so the last
      // layer computes that row alone once attention has gathered from every
      // token.
      final last = i == layers.length - 1;
      final rows = last && pooling == Pooling.cls ? 1 : ids.length;
      hidden = layers[i].apply(hidden, ids.length, heads: heads, outputRows: rows);
    }
    return switch (pooling) {
      Pooling.cls => _unitLength(Float32List.sublistView(hidden, 0, width)),
      Pooling.mean => _unitLength(_meanRow(hidden, ids.length, width)),
    };
  }
}

class BertLayer {
  BertLayer({
    required this.query,
    required this.key,
    required this.value,
    required this.attentionOutput,
    required this.attentionNorm,
    required this.up,
    required this.down,
    required this.outputNorm,
  });

  final Linear query, key, value, attentionOutput, up, down;
  final LayerNorm attentionNorm, outputNorm;

  /// [tokens] rows in, the first [outputRows] of them out.
  Float32List apply(Float32List hidden, int tokens, {required int heads, required int outputRows}) {
    final width = attentionNorm.gain.length;
    final gathered = _attend(
      query.apply(hidden, outputRows),
      key.apply(hidden, tokens),
      value.apply(hidden, tokens),
      queryRows: outputRows,
      tokens: tokens,
      heads: heads,
      width: width,
    );
    final attended = attentionOutput.apply(gathered, outputRows);
    _addInto(attended, hidden);
    attentionNorm.applyRows(attended, outputRows);

    final inner = up.apply(attended, outputRows);
    _gelu(inner);
    final out = down.apply(inner, outputRows);
    _addInto(out, attended);
    outputNorm.applyRows(out, outputRows);
    return out;
  }
}

/// Scaled dot-product attention, head by head: each query row takes a
/// softmax-weighted average of the value rows, weighted by how well it
/// matches each key row. A head's 32 numbers are 8 Float32x4 lanes.
Float32List _attend(
  Float32List queries,
  Float32List keys,
  Float32List values, {
  required int queryRows,
  required int tokens,
  required int heads,
  required int width,
}) {
  final q4 = _lanes(queries), k4 = _lanes(keys), v4 = _lanes(values);
  final out = Float32List(queryRows * width);
  final out4 = _lanes(out);
  final rowLanes = width ~/ 4;
  final headLanes = rowLanes ~/ heads;
  final scale = 1 / math.sqrt(headLanes * 4);
  final weights = Float64List(tokens);
  for (var q = 0; q < queryRows; q++) {
    for (var h = 0; h < heads; h++) {
      final queryAt = q * rowLanes + h * headLanes;
      var largest = double.negativeInfinity;
      for (var t = 0; t < tokens; t++) {
        final keyAt = t * rowLanes + h * headLanes;
        var dot = Float32x4.zero();
        for (var i = 0; i < headLanes; i++) {
          dot += q4[queryAt + i] * k4[keyAt + i];
        }
        final score = _sum(dot) * scale;
        weights[t] = score;
        if (score > largest) largest = score;
      }
      var total = 0.0;
      for (var t = 0; t < tokens; t++) {
        weights[t] = math.exp(weights[t] - largest);
        total += weights[t];
      }
      for (var t = 0; t < tokens; t++) {
        final weight = Float32x4.splat(weights[t] / total);
        final valueAt = t * rowLanes + h * headLanes;
        for (var i = 0; i < headLanes; i++) {
          out4[queryAt + i] += weight * v4[valueAt + i];
        }
      }
    }
  }
  return out;
}

/// y = xWᵀ + b, with W stored as [outputs] rows of [inputs] values (PyTorch's
/// layout), so each output is the dot product of two contiguous rows.
class Linear {
  Linear(this.weight, this.bias)
    : outputs = bias.length,
      inputs = weight.length ~/ bias.length,
      _weight4 = _lanes(weight) {
    if (inputs % 4 != 0 || outputs % 4 != 0) {
      throw ArgumentError('sizes must be multiples of 4: $outputs × $inputs');
    }
  }

  final Float32List weight;
  final Float32List bias;
  final int inputs, outputs;
  final Float32x4List _weight4;

  /// The first [rows] rows of [x] through the layer.
  ///
  /// Four outputs at a time, so each piece of x loaded is used four times, and
  /// those four weight rows (6 KB) stay in cache while every row of x passes
  /// through them; the other order would read the whole matrix from memory
  /// once per row.
  Float32List apply(Float32List x, int rows) {
    final x4 = _lanes(x);
    final out = Float32List(rows * outputs);
    final lanes = inputs ~/ 4;
    for (var o = 0; o < outputs; o += 4) {
      final w0 = o * lanes, w1 = w0 + lanes, w2 = w1 + lanes, w3 = w2 + lanes;
      var r = 0;
      // Two rows at a time, so each weight loaded is used twice as well.
      for (; r + 1 < rows; r += 2) {
        final a = r * lanes, b = a + lanes;
        var a0 = Float32x4.zero(), a1 = Float32x4.zero();
        var a2 = Float32x4.zero(), a3 = Float32x4.zero();
        var b0 = Float32x4.zero(), b1 = Float32x4.zero();
        var b2 = Float32x4.zero(), b3 = Float32x4.zero();
        for (var k = 0; k < lanes; k++) {
          final x0 = x4[a + k], x1 = x4[b + k];
          final v0 = _weight4[w0 + k], v1 = _weight4[w1 + k];
          final v2 = _weight4[w2 + k], v3 = _weight4[w3 + k];
          a0 += x0 * v0;
          a1 += x0 * v1;
          a2 += x0 * v2;
          a3 += x0 * v3;
          b0 += x1 * v0;
          b1 += x1 * v1;
          b2 += x1 * v2;
          b3 += x1 * v3;
        }
        _store(out, r, o, a0, a1, a2, a3);
        _store(out, r + 1, o, b0, b1, b2, b3);
      }
      for (; r < rows; r++) {
        final a = r * lanes;
        var s0 = Float32x4.zero(), s1 = Float32x4.zero();
        var s2 = Float32x4.zero(), s3 = Float32x4.zero();
        for (var k = 0; k < lanes; k++) {
          final piece = x4[a + k];
          s0 += piece * _weight4[w0 + k];
          s1 += piece * _weight4[w1 + k];
          s2 += piece * _weight4[w2 + k];
          s3 += piece * _weight4[w3 + k];
        }
        _store(out, r, o, s0, s1, s2, s3);
      }
    }
    return out;
  }

  /// Row [r]'s outputs [o] to [o]+3: the bias plus each sum's four lanes.
  void _store(
    Float32List out,
    int r,
    int o,
    Float32x4 s0,
    Float32x4 s1,
    Float32x4 s2,
    Float32x4 s3,
  ) {
    final at = r * outputs + o;
    out[at] = bias[o] + _sum(s0);
    out[at + 1] = bias[o + 1] + _sum(s1);
    out[at + 2] = bias[o + 2] + _sum(s2);
    out[at + 3] = bias[o + 3] + _sum(s3);
  }
}

double _sum(Float32x4 v) => v.x + v.y + v.z + v.w;

/// The same numbers seen four at a time (the length is a multiple of 4).
Float32x4List _lanes(Float32List x) => x.buffer.asFloat32x4List(x.offsetInBytes, x.length ~/ 4);

/// Scales each row to mean 0 and variance 1, then by a learned gain and bias.
class LayerNorm {
  LayerNorm(this.gain, this.bias, this.eps);

  final Float32List gain, bias;
  final double eps;

  void applyRows(Float32List x, int rows) {
    final width = gain.length;
    for (var r = 0; r < rows; r++) {
      final at = r * width;
      var mean = 0.0;
      for (var i = 0; i < width; i++) {
        mean += x[at + i];
      }
      mean /= width;
      var variance = 0.0;
      for (var i = 0; i < width; i++) {
        final d = x[at + i] - mean;
        variance += d * d;
      }
      final scale = 1 / math.sqrt(variance / width + eps);
      for (var i = 0; i < width; i++) {
        x[at + i] = (x[at + i] - mean) * scale * gain[i] + bias[i];
      }
    }
  }
}

/// target += source, over target's length (source may be longer).
void _addInto(Float32List target, Float32List source) {
  for (var i = 0; i < target.length; i++) {
    target[i] += source[i];
  }
}

/// GELU, x·Φ(x) with Φ the standard normal CDF, which is what BERT uses.
void _gelu(Float32List x) {
  for (var i = 0; i < x.length; i++) {
    final v = x[i];
    x[i] = 0.5 * v * (1 + _erf(v * math.sqrt1_2));
  }
}

/// The error function, to within 1.5e-7 (Abramowitz and Stegun 7.1.26),
/// finer than float32 resolves near 1.
double _erf(double x) {
  final sign = x < 0 ? -1.0 : 1.0;
  final a = x.abs();
  final t = 1 / (1 + 0.3275911 * a);
  final poly =
      t *
      (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
  return sign * (1 - poly * math.exp(-a * a));
}

Float32List _meanRow(Float32List rows, int count, int width) {
  final mean = Float32List(width);
  for (var r = 0; r < count; r++) {
    for (var i = 0; i < width; i++) {
      mean[i] += rows[r * width + i];
    }
  }
  for (var i = 0; i < width; i++) {
    mean[i] /= count;
  }
  return mean;
}

Float32List _unitLength(Float32List v) {
  var squares = 0.0;
  for (final x in v) {
    squares += x * x;
  }
  final scale = 1 / math.sqrt(squares);
  return Float32List.fromList([for (final x in v) x * scale]);
}
