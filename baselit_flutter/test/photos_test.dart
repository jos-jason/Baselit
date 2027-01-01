// Adding photos from the camera or library, putting them in order, and
// deleting them.

import 'dart:io';

import 'package:baselit/details.dart';
import 'package:baselit/forms.dart';
import 'package:baselit/main.dart';
import 'package:baselit/models.dart';
import 'package:baselit/photos.dart';
import 'package:baselit/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late InventoryStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('baselit_photos');
    addTearDown(() => dir.delete(recursive: true));
    store = InventoryStore();
    await store.load(folder: Directory('${dir.path}/store'));
  });

  File file(String name) =>
      File('${dir.path}/$name.jpg')..writeAsStringSync(name);

  test('photos keep their order, and deleting removes the file', () async {
    final bin = StorageContainer(name: 'Bin');
    store.containers.add(bin);
    List<Photo> photos() => store.photosFor(containerID: bin.exportID);
    String text(Photo p) => store.photoFile(p).readAsStringSync();

    await store.addPhotos([
      file('a'),
      file('b'),
      file('c'),
    ], containerID: bin.exportID);
    expect(photos().map(text), ['a', 'b', 'c']);

    final [a, b, c] = photos();
    await store.orderPhotos([c, a, b]);
    expect(photos().map(text), ['c', 'a', 'b']);
    expect(store.coverPhoto('c:${bin.exportID}'), c);

    final gone = store.photoFile(a);
    await store.deletePhoto(a);
    expect(photos().map(text), ['c', 'b']);
    expect(gone.existsSync(), isFalse);

    // New ones go last, and it all survives a restart.
    await store.addPhotos([file('d')], containerID: bin.exportID);
    final again = InventoryStore();
    await again.load(folder: Directory('${dir.path}/store'));
    expect(
      again
          .photosFor(containerID: bin.exportID)
          .map((p) => again.photoFile(p).readAsStringSync()),
      ['c', 'b', 'd'],
    );
  });

  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1080, 2404);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(BaselitApp(store: store));
    await tester.pumpAndSettle();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => screen));
    await tester.pumpAndSettle();
  }

  List<String> shown(WidgetTester tester) => [
    for (final f in tester.widget<PhotoEditor>(find.byType(PhotoEditor)).files)
      f.uri.pathSegments.last,
  ];

  testWidgets('a new item can have photos taken, chosen, moved, and deleted', (
    tester,
  ) async {
    final asked = <PhotoSource>[];
    final original = photosFrom;
    addTearDown(() => photosFrom = original);
    photosFrom = (source) async {
      asked.add(source);
      return source == PhotoSource.camera
          ? [File('a.jpg')]
          : [File('b.jpg'), File('c.jpg')];
    };

    await show(tester, const ItemFormScreen());
    for (final way in ['Take Photo', 'Choose from Library']) {
      await tester.tap(find.text('Add Photo'));
      await tester.pumpAndSettle();
      expect(find.text('Choose from Files'), findsOneWidget);
      await tester.tap(find.text(way));
      await tester.pumpAndSettle();
    }
    expect(asked, [PhotoSource.camera, PhotoSource.library]);
    expect(shown(tester), ['a.jpg', 'b.jpg', 'c.jpg']);

    // Hold the first photo, then drag it past the last.
    final strip = tester.getTopLeft(find.byType(ReorderableListView));
    final drag = await tester.startGesture(strip + const Offset(60, 50));
    await tester.pump(const Duration(milliseconds: 700));
    for (var i = 0; i < 12; i++) {
      await drag.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(shown(tester), ['b.jpg', 'c.jpg', 'a.jpg']);

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete photo 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(shown(tester), hasLength(3));
    // The name field doesn't bring the keyboard back after a menu closes.
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.byTooltip('Delete photo 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(shown(tester), ['c.jpg', 'a.jpg']);

    // Full screen: delete the second one from there.
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tapAt(strip + const Offset(160, 50));
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(shown(tester), ['c.jpg']);
  });

  testWidgets('every kind of page can add a photo', (tester) async {
    final house = House(name: 'Home');
    final location = Location(name: 'Garage', houseID: house.exportID);
    final bin = StorageContainer(name: 'Bin');
    final item = Item(name: 'Lamp');
    store.houses.add(house);
    store.locations.add(location);
    store.containers.add(bin);
    store.items.add(item);
    for (final page in [
      HouseDetailScreen(house: house),
      LocationDetailScreen(location: location),
      ContainerDetailScreen(container: bin),
      ItemDetailScreen(item: item),
    ]) {
      await show(tester, page);
      await tester.tap(find.text('Add Photo'));
      await tester.pumpAndSettle();
      expect(find.text('Take Photo'), findsOneWidget, reason: '$page');
      expect(find.text('Choose from Library'), findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }
  });
}
