// QR labels: what the PDF holds, that a printed one scans, and the queue.

import 'dart:io';

import 'package:baselit/label_pdf.dart';
import 'package:baselit/models.dart';
import 'package:baselit/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:zxing2/qrcode.dart' as zx;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late InventoryStore store;
  late StorageContainer bin;
  late Item drill;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('baselit_labels');
    store = InventoryStore();
    await store.load(folder: dir);
    bin = StorageContainer(name: 'Tool Bin');
    drill = Item(name: 'Drill', containerID: bin.exportID);
    store
      ..containers.add(bin)
      ..items.add(drill);
  });
  tearDown(() => dir.delete(recursive: true));

  int pages(List<int> pdf) =>
      RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(pdf)).length;

  /// Draws page one with macOS's own PDF renderer and reads the QR code in
  /// each given spot (fractions of the page).
  Future<List<String>> scan(
    List<int> pdf,
    String name,
    List<(double, double, double, double)> spots,
  ) async {
    final file = File('${dir.path}/$name.pdf')..writeAsBytesSync(pdf);
    final png = '${dir.path}/$name.png';
    final result = await Process.run('sips', [
      '-s', 'format', 'png', '-Z', '3300', file.path, '--out', png, //
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final keep = Platform.environment['KEEP_LABELS'];
    if (keep != null) File(png).copySync('$keep/$name.png');
    final page = img.decodePng(File(png).readAsBytesSync())!;
    return [
      for (final (x, y, w, h) in spots)
        () {
          final crop = img.copyCrop(
            page,
            x: (x * page.width).round(),
            y: (y * page.height).round(),
            width: (w * page.width).round(),
            height: (h * page.height).round(),
          );
          final pixels = img.Image(
            width: crop.width,
            height: crop.height,
            numChannels: 4,
          );
          img.fill(pixels, color: img.ColorRgb8(255, 255, 255));
          img.compositeImage(pixels, crop);
          final source = zx.RGBLuminanceSource(
            pixels.width,
            pixels.height,
            pixels.getBytes(order: img.ChannelOrder.bgra).buffer.asInt32List(),
          );
          return zx.QRCodeReader()
              .decode(zx.BinaryBitmap(zx.HybridBinarizer(source)))
              .text;
        }(),
    ];
  }

  test('the QR code finds its item or container', () {
    expect(store.lookupQRPayload(labelPayload(labelInfo(bin))), bin);
    expect(store.lookupQRPayload(labelPayload(labelInfo(drill))), drill);
  });

  test('sheets hold as many labels as the iPhone app\'s', () async {
    final many = List.filled(25, labelInfo(bin));
    // 2 across and 5 down on Letter.
    expect(pages(await buildLabelPdf(many)), 3);
    expect(pages(await buildLabelPdf(many, size: LabelSize.mini)), 1);
    // One to a page, cut to size, and on small label paper.
    expect(pages(await buildLabelPdf(many, cutToSize: true)), 25);
    expect(
      pages(await buildLabelPdf([many.first], format: PdfPageFormat.roll57)),
      1,
    );
  });

  test('printed labels scan, whatever their names', () async {
    final things = <Object>[
      bin,
      drill,
      Item(name: 'Mom\u2019s \u201Cgood\u201D scissors \u2013 don\u2019t use'),
      Item(name: 'Caf\u00E9 \u{1F527} \u5DE5\u5177\u7BB1'),
      Item(
        name:
            'A very long name that goes on about cables, adapters, chargers '
            'and every other thing in the drawer by the back door',
      ),
    ];
    final wanted = [for (final t in things) labelPayload(labelInfo(t))];
    final labels = things.map(labelInfo).toList();

    final full = await scan(await buildLabelPdf(labels), 'full', [
      for (var i = 0; i < 5; i++)
        (
          (36 + (i % 2) * 276) / 612,
          (36 + (i ~/ 2) * 144) / 792,
          125 / 612,
          132 / 792,
        ),
    ]);
    expect(full, wanted);

    final mini = await scan(
      await buildLabelPdf(labels, size: LabelSize.mini),
      'mini',
      [
        for (var i = 0; i < 5; i++)
          ((36 + i * 91.33) / 612, 36 / 792, 83.3 / 612, 78 / 792),
      ],
    );
    expect(mini, wanted);

    final single = await scan(
      await buildLabelPdf([labels.first], cutToSize: true),
      'single',
      [(0, 0, 0.48, 1)],
    );
    expect(single, [wanted.first]);
  }, skip: !Platform.isMacOS);

  test('the print queue is kept, and printing empties it', () async {
    await store.queueLabels([bin, drill, bin]);
    expect(store.printQueue, [bin, drill]);
    await store.commit();

    final again = InventoryStore();
    await again.load(folder: dir);
    expect(again.printQueue.map(InventoryStore.labelKey), [
      'c:${bin.exportID}',
      'i:${drill.exportID}',
    ]);

    // Deleted things drop out.
    await store.deleteAll(items: [drill]);
    expect(store.printQueue, [bin]);

    await store.markLabelsPrinted([bin]);
    expect(store.printQueue, isEmpty);
    expect(bin.lastLabelPrintedAt, isNotNull);
  });
}
