/// Reading and writing safetensors, the plain format Hugging Face publishes
/// model weights in, and the compact form the search model is shipped in.
///
/// A safetensors file is an 8-byte little-endian length, that many bytes of
/// JSON naming each tensor with its type, shape and byte range, then the raw
/// tensor data:
///
///     {"__metadata__": {...}, "name": {"dtype": "F16", "shape": [384], "data_offsets": [0, 768]}, ...}
///
/// Tensors are read as float32 whatever they are stored as: F32, F16, or I8
/// with a scale per row (see [Safetensors.writeCompact]). Tensors of other
/// types (a checkpoint's integer buffers) are skipped.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

class SafetensorsError implements Exception {
  const SafetensorsError(this.message);
  final String message;
  @override
  String toString() => 'safetensors: $message';
}

class Tensor {
  const Tensor(this.shape, this.values);

  final List<int> shape;
  final Float32List values;
}

/// The name of the tensor holding an I8 matrix's row scales.
String _scalesOf(String name) => '$name.row_scale';

class Safetensors {
  const Safetensors(this.tensors, {this.metadata = const {}});

  final Map<String, Tensor> tensors;

  /// Free-form strings stored with the tensors.
  final Map<String, String> metadata;

  Tensor operator [](String name) =>
      tensors[name] ?? (throw SafetensorsError('no tensor named $name'));

  static Safetensors read(Uint8List file) {
    final data = ByteData.sublistView(file);
    if (file.length < 8) throw const SafetensorsError('file too short');
    final headerLength = data.getUint64(0, Endian.little);
    if (headerLength > file.length - 8) throw const SafetensorsError('header runs past the end');
    final header =
        jsonDecode(utf8.decode(file.sublist(8, 8 + headerLength))) as Map<String, Object?>;
    final start = 8 + headerLength;
    final metadata = (header.remove('__metadata__') as Map<String, Object?>?) ?? {};
    final entries = header.cast<String, Map<String, Object?>>();

    final tensors = <String, Tensor>{};
    for (final MapEntry(key: name, value: entry) in entries.entries) {
      final tensor = _readTensor(name, entry, data, start);
      if (tensor != null) tensors[name] = tensor;
    }
    for (final MapEntry(key: name, value: entry) in entries.entries) {
      if (entry['dtype'] == 'I8') _scaleRows(name, tensors);
    }
    return Safetensors(
      tensors,
      metadata: metadata.map((key, value) => MapEntry(key, value.toString())),
    );
  }

  static Tensor? _readTensor(String name, Map<String, Object?> entry, ByteData data, int start) {
    final shape = [for (final size in entry['shape']! as List) size as int];
    final offsets = entry['data_offsets']! as List;
    final from = start + (offsets[0] as int);
    final to = start + (offsets[1] as int);
    final count = shape.fold(1, (a, b) => a * b);
    final dtype = entry['dtype'];
    final width = switch (dtype) {
      'F32' => 4,
      'F16' => 2,
      'I8' => 1,
      _ => null,
    };
    if (width == null) return null; // a type the journal has no use for
    if (to - from != count * width || to > data.lengthInBytes) {
      throw SafetensorsError('$name has the wrong size');
    }
    final values = Float32List(count);
    for (var i = 0; i < count; i++) {
      values[i] = switch (dtype) {
        'F32' => data.getFloat32(from + 4 * i, Endian.little),
        'F16' => halfToDouble(data.getUint16(from + 2 * i, Endian.little)),
        _ => data.getInt8(from + i).toDouble(),
      };
    }
    return Tensor(shape, values);
  }

  /// Turns an I8 matrix's integers back into weights, and drops its scales.
  static void _scaleRows(String name, Map<String, Tensor> tensors) {
    final matrix = tensors[name]!;
    final scales = tensors.remove(_scalesOf(name));
    if (scales == null) throw SafetensorsError('$name has no row scales');
    final width = matrix.values.length ~/ scales.values.length;
    for (var i = 0; i < matrix.values.length; i++) {
      matrix.values[i] *= scales.values[i ~/ width];
    }
  }

  /// The file in the form the journal ships its model in, a quarter of
  /// float32's size: each matrix as 8-bit integers with one float32 scale per
  /// row (the row's largest magnitude over 127), everything else as float16.
  /// Rounding each weight to the nearest of 255 levels of its own row loses
  /// little; tests check that search results agree with the original model.
  Uint8List writeCompact() {
    final stored = <_Stored>[];
    for (final name in tensors.keys.toList()..sort()) {
      final tensor = tensors[name]!;
      if (tensor.shape.length != 2) {
        stored.add(_Stored.half(name, tensor));
        continue;
      }
      final (integers, scales) = _quantizeRows(tensor);
      stored
        ..add(_Stored(name, 'I8', tensor.shape, integers))
        ..add(_Stored.float(_scalesOf(name), [tensor.shape[0]], scales));
    }
    return _write(stored, metadata);
  }
}

(Uint8List, Float32List) _quantizeRows(Tensor matrix) {
  final rows = matrix.shape[0], width = matrix.shape[1];
  final integers = Int8List(rows * width);
  final scales = Float32List(rows);
  for (var r = 0; r < rows; r++) {
    var largest = 0.0;
    for (var i = r * width; i < (r + 1) * width; i++) {
      largest = math.max(largest, matrix.values[i].abs());
    }
    final scale = largest == 0 ? 1.0 : largest / 127;
    scales[r] = scale;
    for (var i = r * width; i < (r + 1) * width; i++) {
      integers[i] = (matrix.values[i] / scale).round().clamp(-127, 127);
    }
  }
  return (integers.buffer.asUint8List(), scales);
}

/// A tensor as it will sit in the file.
class _Stored {
  _Stored(this.name, this.dtype, this.shape, this.bytes);

  _Stored.half(String name, Tensor tensor)
    : this(name, 'F16', tensor.shape, _halfBytes(tensor.values));

  _Stored.float(String name, List<int> shape, Float32List values)
    : this(name, 'F32', shape, _floatBytes(values));

  final String name;
  final String dtype;
  final List<int> shape;
  final Uint8List bytes;

  static Uint8List _halfBytes(Float32List values) {
    final out = ByteData(values.length * 2);
    for (var i = 0; i < values.length; i++) {
      out.setUint16(2 * i, doubleToHalf(values[i]), Endian.little);
    }
    return out.buffer.asUint8List();
  }

  static Uint8List _floatBytes(Float32List values) {
    final out = ByteData(values.length * 4);
    for (var i = 0; i < values.length; i++) {
      out.setFloat32(4 * i, values[i], Endian.little);
    }
    return out.buffer.asUint8List();
  }
}

Uint8List _write(List<_Stored> stored, Map<String, String> metadata) {
  final header = <String, Object?>{if (metadata.isNotEmpty) '__metadata__': metadata};
  var offset = 0;
  for (final tensor in stored) {
    header[tensor.name] = {
      'dtype': tensor.dtype,
      'shape': tensor.shape,
      'data_offsets': [offset, offset + tensor.bytes.length],
    };
    offset += tensor.bytes.length;
  }
  final json = utf8.encode(jsonEncode(header));
  // Padded with spaces to a multiple of 8, as the format recommends.
  final headerLength = json.length + (8 - json.length % 8) % 8;
  final out = Uint8List(8 + headerLength + offset);
  ByteData.sublistView(out).setUint64(0, headerLength, Endian.little);
  out
    ..fillRange(8, 8 + headerLength, 0x20)
    ..setAll(8, json);
  var at = 8 + headerLength;
  for (final tensor in stored) {
    out.setAll(at, tensor.bytes);
    at += tensor.bytes.length;
  }
  return out;
}

// --- float16 ---
//
// IEEE 754 half precision: 1 sign bit, 5 exponent bits (bias 15), 10 mantissa
// bits. It keeps about three significant digits, plenty for a model's weights.

/// The float16 nearest to [value], rounding ties to even, as bits.
int doubleToHalf(double value) {
  final bits = (ByteData(4)..setFloat32(0, value)).getUint32(0);
  final sign = (bits >> 16) & 0x8000;
  final exponent = ((bits >> 23) & 0xFF) - 127 + 15;
  final mantissa = bits & 0x7FFFFF;
  if (((bits >> 23) & 0xFF) == 0xFF) return sign | 0x7C00 | (mantissa == 0 ? 0 : 0x200);
  if (exponent >= 0x1F) return sign | 0x7C00; // too large: infinity
  if (exponent <= 0) {
    // Subnormal: no implicit leading 1, so shift the full 24-bit mantissa.
    if (exponent < -10) return sign; // rounds to zero
    return sign | _roundShift(mantissa | 0x800000, 14 - exponent);
  }
  // A carry out of the mantissa raises the exponent, which is still correct.
  return sign | _roundShift((exponent << 23) | mantissa, 13);
}

/// [value] shifted right by [shift] bits, rounded to nearest, ties to even.
int _roundShift(int value, int shift) {
  final kept = value >> shift;
  final rest = value & ((1 << shift) - 1);
  final half = 1 << (shift - 1);
  return rest > half || (rest == half && kept.isOdd) ? kept + 1 : kept;
}

/// Every float16 bit pattern's value, so reading one is a lookup.
final Float32List _halfValues = () {
  final values = Float32List(1 << 16);
  for (var bits = 0; bits < values.length; bits++) {
    final sign = (bits & 0x8000) == 0 ? 1.0 : -1.0;
    final exponent = (bits >> 10) & 0x1F;
    final mantissa = bits & 0x3FF;
    values[bits] = switch (exponent) {
      0 => sign * mantissa * _subnormalUnit,
      0x1F => mantissa == 0 ? sign * double.infinity : double.nan,
      _ => sign * (1 + mantissa / 1024) * _powerOfTwo(exponent - 15),
    };
  }
  return values;
}();

/// 2^-24, the smallest float16 step.
const _subnormalUnit = 5.9604644775390625e-8;

double _powerOfTwo(int exponent) =>
    exponent >= 0 ? (1 << exponent).toDouble() : 1 / (1 << -exponent);

double halfToDouble(int bits) => _halfValues[bits];
