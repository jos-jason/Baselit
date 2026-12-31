// Draws QR labels as a PDF, laid out like the iPhone app's: full labels two
// to a row, or mini labels six to a row, on US Letter. Other paper sizes fit
// as many as they have room for, down to one on a label printer's roll.

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' as painting;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:zxing2/qrcode.dart' as zx;

import 'models.dart';

enum LabelSize { full, mini }

/// What one label says.
typedef LabelInfo = ({String name, String identifier, String type});

LabelInfo labelInfo(Object thing) => switch (thing) {
  StorageContainer c => (
    name: c.name,
    identifier: c.identifier,
    type: 'container',
  ),
  Item i => (name: i.name, identifier: i.identifier, type: 'item'),
  _ => throw ArgumentError('Only items and containers have labels.'),
};

/// The text in the QR code, the same as on iOS, so either app can scan it.
String labelPayload(LabelInfo label) =>
    'baselit:${label.type}:${label.identifier.toLowerCase().replaceAll(' ', '-')}';

/// A PDF of [labels] on pages of [format]. With [cutToSize] there is one
/// label to a page, and each page is just the size of its label.
Future<Uint8List> buildLabelPdf(
  List<LabelInfo> labels, {
  LabelSize size = LabelSize.full,
  PdfPageFormat format = PdfPageFormat.letter,
  bool cutToSize = false,
}) async {
  final mini = size == LabelSize.mini;
  final prepared = [
    for (final label in labels)
      (
        info: label,
        name: await _text(
          _plain(label.name),
          fontSize: mini ? 7 : _nameSize(label.name),
          bold: !mini,
          center: mini,
          width: mini ? 60 : 180,
          maxLines: mini ? 3 : _nameLines(label.name),
          gray: mini ? 0.45 : 0,
        ),
      ),
  ];
  // Hundreds of labels take a while, so the page keeps moving meanwhile.
  return Isolate.run(() => _build(prepared, mini, format, cutToSize));
}

typedef _Prepared = ({LabelInfo info, _Text name});

/// Text the PDF's built-in font can write, or else a picture of it.
typedef _Text = ({
  String text,
  double fontSize,
  int maxLines,
  ({Uint8List rgba, int width, int height})? picture,
});

// Long names shrink so that they stay within the label.
double _nameSize(String name) => name.length <= 40
    ? 22
    : name.length <= 80
    ? 17
    : 13;
int _nameLines(String name) => name.length <= 40
    ? 4
    : name.length <= 80
    ? 6
    : 8;

/// Swaps the curly quotes and dashes that phone keyboards type for ones the
/// built-in font has.
String _plain(String text) => text
    .replaceAll(RegExp('[\u2018\u2019]'), "'")
    .replaceAll(RegExp('[\u201C\u201D]'), '"')
    .replaceAll(RegExp('[\u2013\u2014]'), '-')
    .replaceAll('\u2026', '...')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Future<_Text> _text(
  String text, {
  required double fontSize,
  required bool bold,
  required bool center,
  required double width,
  required int maxLines,
  required double gray,
}) async {
  final simple = text.runes.every(
    (r) => (r >= 0x20 && r < 0x7F) || (r >= 0xA0 && r <= 0xFF),
  );
  if (simple) {
    return (text: text, fontSize: fontSize, maxLines: maxLines, picture: null);
  }
  const scale = 6.0;
  final level = (gray * 255).round();
  final painter = painting.TextPainter(
    text: painting.TextSpan(
      text: text,
      style: painting.TextStyle(
        fontSize: fontSize,
        fontWeight: bold ? painting.FontWeight.w700 : painting.FontWeight.w400,
        color: painting.Color.fromARGB(255, level, level, level),
      ),
    ),
    textAlign: center ? painting.TextAlign.center : painting.TextAlign.start,
    textDirection: painting.TextDirection.ltr,
    maxLines: maxLines,
    ellipsis: '\u2026',
  )..layout(minWidth: width, maxWidth: width);
  final w = (width * scale).ceil(), h = (painter.height * scale).ceil();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src)
    ..scale(scale);
  painter.paint(canvas, ui.Offset.zero);
  painter.dispose();
  final drawing = recorder.endRecording();
  final image = await drawing.toImage(w, h);
  final bytes = await image.toByteData();
  drawing.dispose();
  image.dispose();
  return (
    text: text,
    fontSize: fontSize,
    maxLines: maxLines,
    picture: (rgba: bytes!.buffer.asUint8List(), width: w, height: h),
  );
}

// MARK: - Pages

Future<Uint8List> _build(
  List<_Prepared> labels,
  bool mini,
  PdfPageFormat format,
  bool cutToSize,
) {
  final doc = pw.Document(title: 'Baselit Labels', creator: 'Baselit');
  final native = mini
      ? PdfPoint(76, _miniHeight(labels))
      : const PdfPoint(400, 200);

  if (cutToSize) {
    for (final label in labels) {
      final scale = mini ? 83.0 / 76 : 264.0 / 400;
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(native.x * scale, native.y * scale),
          margin: pw.EdgeInsets.zero,
          build: (_) => _label(label, mini, native, native.x * scale),
        ),
      );
    }
    return doc.save();
  }

  final width = format.width;
  // Letter gets the iPhone app's half inch; small label paper gets less.
  final margin = math.min(36.0, width * 0.06);
  final gap = mini ? 8.0 : 12.0;
  final smallest = mini ? 80.0 : 240.0;
  final across = math.max(1, (width - margin * 2 + gap) ~/ (smallest + gap));
  var cell = (width - margin * 2 - gap * (across - 1)) / across;
  // A roll has no height, so each row becomes a page of its own.
  final height = format.height.isFinite
      ? format.height
      : margin * 2 + cell * native.y / native.x;
  // Paper shorter than a label shrinks the label to fit.
  cell = math.min(cell, (height - margin * 2) * native.x / native.y);
  final cellHeight = cell * native.y / native.x;
  final down = math.max(
    1,
    // The 0.01 keeps rounding from losing a row that just fits.
    ((height - margin * 2 + gap + 0.01) / (cellHeight + gap)).floor(),
  );
  final perPage = across * down;

  for (var start = 0; start < labels.length; start += perPage) {
    final page = labels.skip(start).take(perPage).toList();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(width, height),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(
          children: [
            for (final (n, label) in page.indexed)
              pw.Positioned(
                left: margin + (n % across) * (cell + gap),
                top: margin + (n ~/ across) * (cellHeight + gap),
                child: _label(label, mini, native, cell),
              ),
          ],
        ),
      ),
    );
  }
  return doc.save();
}

/// Tall enough for the longest text, so every mini label is the same size.
double _miniHeight(List<_Prepared> labels) {
  var tallest = 0.0;
  for (final label in labels) {
    final idLines = label.info.identifier.length > 11 ? 2 : 1;
    final picture = label.name.picture;
    final name = picture != null
        ? picture.height * 60.0 / picture.width
        : math.min(3, (label.name.text.length / 11).ceil()) * 8.5;
    tallest = math.max(tallest, idLines * 11 + name);
  }
  return 8 + 60 + 4 + tallest + 2 + 8;
}

pw.Widget _label(_Prepared label, bool mini, PdfPoint native, double width) {
  final qr = pw.CustomPaint(
    size: mini ? const PdfPoint(60, 60) : const PdfPoint(160, 160),
    painter: (canvas, size) =>
        _paintQR(canvas, size.x, labelPayload(label.info)),
  );
  final name = _nameWidget(label.name, mini);
  final id = pw.Text(
    label.info.identifier,
    textAlign: mini ? pw.TextAlign.center : pw.TextAlign.left,
    maxLines: 2,
    style: pw.TextStyle(
      font: mini ? pw.Font.helveticaBold() : pw.Font.helvetica(),
      fontSize: mini ? 9 : 16,
      color: const PdfColor(0.33, 0.33, 0.33),
    ),
  );
  return pw.SizedBox(
    width: width,
    height: width * native.y / native.x,
    child: pw.FittedBox(
      child: pw.SizedBox(
        width: native.x,
        height: native.y,
        child: pw.CustomPaint(
          painter: (canvas, size) => _paintCorners(canvas, size, mini),
          child: mini
              ? pw.Padding(
                  padding: const pw.EdgeInsets.all(8),
                  child: pw.Column(
                    children: [
                      qr,
                      pw.SizedBox(height: 4),
                      pw.SizedBox(width: 60, child: id),
                      pw.SizedBox(height: 2),
                      pw.SizedBox(width: 60, child: name),
                    ],
                  ),
                )
              : pw.Padding(
                  padding: const pw.EdgeInsets.all(20),
                  child: pw.Row(
                    children: [
                      qr,
                      pw.SizedBox(width: 20),
                      pw.SizedBox(
                        width: 180,
                        child: pw.Column(
                          mainAxisAlignment: pw.MainAxisAlignment.center,
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [name, pw.SizedBox(height: 8), id],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    ),
  );
}

pw.Widget _nameWidget(_Text name, bool mini) {
  final picture = name.picture;
  if (picture != null) {
    return pw.Image(
      pw.RawImage(
        bytes: picture.rgba,
        width: picture.width,
        height: picture.height,
      ),
      width: mini ? 60 : 180,
    );
  }
  return pw.Text(
    name.text,
    textAlign: mini ? pw.TextAlign.center : pw.TextAlign.left,
    maxLines: name.maxLines,
    style: pw.TextStyle(
      font: mini ? pw.Font.helvetica() : pw.Font.helveticaBold(),
      fontSize: name.fontSize,
      color: mini ? const PdfColor(0.45, 0.45, 0.45) : PdfColors.black,
    ),
  );
}

// MARK: - Drawing (PDF coordinates start at the bottom left)

/// How far a circle's quarter-arc control points sit along its radius.
const _arc = 0.5523;

/// The QR code with softly rounded modules, at the strongest error
/// correction so a scuffed label still scans.
void _paintQR(PdfGraphics canvas, double size, String payload) {
  final matrix = zx.Encoder.encode(payload, zx.ErrorCorrectionLevel.h).matrix!;
  final n = matrix.width;
  final m = size / n;
  bool dark(int x, int y) =>
      x >= 0 && y >= 0 && x < n && y < n && matrix.get(x, y) == 1;
  bool finder(int x, int y) =>
      (x < 7 && y < 7) || (x >= n - 7 && y < 7) || (x < 7 && y >= n - 7);

  canvas.setFillColor(PdfColors.black);
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      if (!dark(x, y) || finder(x, y)) continue;
      final up = dark(x, y - 1), down = dark(x, y + 1);
      final left = dark(x - 1, y), right = dark(x + 1, y);
      // Reaches slightly into its neighbors, so no hairline shows between.
      final lap = m * 0.03;
      final x0 = x * m, x1 = (x + 1) * m + (right ? lap : 0);
      final y1 = size - y * m, y0 = size - (y + 1) * m - (down ? lap : 0);
      double corner(bool a, bool b) => a || b ? 0 : m * 0.35;
      _roundedRect(
        canvas,
        x0,
        y0,
        x1,
        y1,
        topLeft: corner(up, left),
        topRight: corner(up, right),
        bottomLeft: corner(down, left),
        bottomRight: corner(down, right),
      );
    }
  }
  canvas.fillPath();

  for (final (x, y) in [(0, 0), (n - 7, 0), (0, n - 7)]) {
    void square(int inset, double radius) {
      final r = m * radius;
      _roundedRect(
        canvas,
        (x + inset) * m,
        size - (y + 7 - inset) * m,
        (x + 7 - inset) * m,
        size - (y + inset) * m,
        topLeft: r,
        topRight: r,
        bottomLeft: r,
        bottomRight: r,
      );
    }

    square(0, 0.8);
    square(1, 0.5);
    square(2, 0.4);
    canvas.fillPath(evenOdd: true);
  }
}

void _roundedRect(
  PdfGraphics canvas,
  double x0,
  double y0,
  double x1,
  double y1, {
  required double topLeft,
  required double topRight,
  required double bottomLeft,
  required double bottomRight,
}) {
  const k = 1 - _arc;
  canvas
    ..moveTo(x0 + bottomLeft, y0)
    ..lineTo(x1 - bottomRight, y0);
  if (bottomRight > 0) {
    final r = bottomRight;
    canvas.curveTo(x1 - r * k, y0, x1, y0 + r * k, x1, y0 + r);
  }
  canvas.lineTo(x1, y1 - topRight);
  if (topRight > 0) {
    final r = topRight;
    canvas.curveTo(x1, y1 - r * k, x1 - r * k, y1, x1 - r, y1);
  }
  canvas.lineTo(x0 + topLeft, y1);
  if (topLeft > 0) {
    final r = topLeft;
    canvas.curveTo(x0 + r * k, y1, x0, y1 - r * k, x0, y1 - r);
  }
  canvas.lineTo(x0, y0 + bottomLeft);
  if (bottomLeft > 0) {
    final r = bottomLeft;
    canvas.curveTo(x0, y0 + r * k, x0 + r * k, y0, x0 + r, y0);
  }
  canvas.closePath();
}

/// The light corner brackets to cut along.
void _paintCorners(PdfGraphics canvas, PdfPoint size, bool mini) {
  final length = mini ? 10.0 : 20.0;
  final r = mini ? 3.0 : 6.0;
  final inset = mini ? 1.5 : 2.0;
  canvas
    ..setStrokeColor(const PdfColor(0.67, 0.67, 0.67))
    ..setLineWidth(mini ? 0.5 : 1);
  for (final (x, dx) in [(inset, 1.0), (size.x - inset, -1.0)]) {
    for (final (y, dy) in [(inset, 1.0), (size.y - inset, -1.0)]) {
      const k = 1 - _arc;
      canvas
        ..moveTo(x, y + dy * length)
        ..lineTo(x, y + dy * r)
        ..curveTo(x, y + dy * r * k, x + dx * r * k, y, x + dx * r, y)
        ..lineTo(x + dx * length, y)
        ..strokePath();
    }
  }
}
