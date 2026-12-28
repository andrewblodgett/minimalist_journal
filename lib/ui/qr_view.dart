/// A QR code drawn for a phone's camera.
///
/// Always black on white, whatever the theme: scanners expect dark modules on a
/// light ground, and a dark theme's inverted colours defeat many of them. The
/// code keeps the four-module quiet zone the standard asks for, and each module
/// is a whole number of device pixels, so no edge is blurred by anti-aliasing.
///
/// What a camera needs most is large modules, so it can read them from a distance
/// it can focus at. The code is therefore drawn big, with the lowest error
/// correction: that needs the fewest modules, and a screen has no dirt or damage
/// to correct for.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

class QrView extends StatefulWidget {
  const QrView(this.text, {super.key, this.targetSize = 560});

  final String text;

  /// The size it aims for, in logical pixels. It is smaller where there is less
  /// width, and rounds down to fit whole device pixels per module.
  final double targetSize;

  @override
  State<QrView> createState() => _QrViewState();
}

class _QrViewState extends State<QrView> {
  /// Encoding tries all eight masks, so it is done once per text, not per frame.
  late QrImage _image = _encode(widget.text);

  static QrImage _encode(String text) => QrImage(
    QrCode(payload: QrPayload.fromString(text), errorCorrectLevel: QrErrorCorrectLevel.low),
  );

  @override
  void didUpdateWidget(QrView old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _image = _encode(widget.text);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _code(
      math.min(widget.targetSize, constraints.maxWidth),
      MediaQuery.devicePixelRatioOf(context),
    ),
  );

  Widget _code(double targetSize, double devicePixels) {
    final modules = _image.moduleCount + 2 * _quietZone;
    final pixelsPerModule = (targetSize * devicePixels / modules).floorToDouble();
    final module = (pixelsPerModule < 1 ? 1 : pixelsPerModule) / devicePixels;
    return CustomPaint(size: Size.square(module * modules), painter: _QrPainter(_image, module));
  }
}

const _quietZone = 4;

class _QrPainter extends CustomPainter {
  _QrPainter(this.image, this.module);

  final QrImage image;

  /// One module's side, in logical pixels.
  final double module;

  static const _light = Color(0xFFFFFFFF);
  static const _dark = Color(0xFF000000);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _light);
    final dark = Paint()
      ..color = _dark
      ..isAntiAlias = false;
    // One rectangle per run of dark modules in a row: fewer draws, and no seams
    // between neighbours.
    for (var row = 0; row < image.moduleCount; row++) {
      var col = 0;
      while (col < image.moduleCount) {
        if (!image.isDark(row, col)) {
          col++;
          continue;
        }
        final start = col;
        while (col < image.moduleCount && image.isDark(row, col)) {
          col++;
        }
        canvas.drawRect(
          Rect.fromLTWH(
            (start + _quietZone) * module,
            (row + _quietZone) * module,
            (col - start) * module,
            module,
          ),
          dark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image || old.module != module;
}
