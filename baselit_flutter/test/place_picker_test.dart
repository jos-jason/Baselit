// The place picker steps into houses, locations, sub-locations, and
// containers level by level, and its search finds places at any depth.

import 'dart:io';

import 'package:baselit/forms.dart';
import 'package:baselit/main.dart';
import 'package:baselit/models.dart';
import 'package:baselit/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late InventoryStore store;
  late House lake;
  late Location garage, shelf, topShelf;
  late StorageContainer bin, bits;
  late Item hammer;

  setUp(() async {
    store = InventoryStore();
    final dir = await Directory.systemTemp.createTemp('baselit_picker');
    addTearDown(() => dir.delete(recursive: true));
    await store.load(folder: dir);
    lake = House(name: 'Lake House');
    final home = House(name: 'Home');
    garage = Location(name: 'Garage', houseID: lake.exportID);
    shelf = Location(name: 'Metal Shelf', parentLocationID: garage.exportID);
    topShelf = Location(name: 'Top Shelf', parentLocationID: shelf.exportID);
    final kitchen = Location(name: 'Kitchen', houseID: lake.exportID);
    bin = StorageContainer(name: 'Tool Bin', locationID: garage.exportID);
    bits = StorageContainer(name: 'Bit Case', parentContainerID: bin.exportID);
    hammer = Item(name: 'Hammer', containerID: bin.exportID);
    store
      ..houses = [lake, home]
      ..locations = [garage, shelf, topShelf, kitchen]
      ..containers = [bin, bits]
      ..items = [hammer];
  });

  Future<void> openForm(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(BaselitApp(store: store));
    await tester.pumpAndSettle();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute(builder: (_) => ItemFormScreen(item: hammer)));
    await tester.pumpAndSettle();
    // The Stored In row shows the item's place.
    await tester.tap(find.text('Tool Bin'));
    await tester.pumpAndSettle();
  }

  testWidgets('opens on the level holding the current place', (tester) async {
    await openForm(tester);
    expect(find.text('Put in Garage'), findsOneWidget);
    expect(find.text('Metal Shelf'), findsOneWidget);
    expect(find.text('Tool Bin'), findsWidgets);
    // Sub-locations are not listed until you step into their parent.
    expect(find.text('Top Shelf'), findsNothing);
  });

  testWidgets('steps into sub-locations and picks one', (tester) async {
    await openForm(tester);
    await tester.tap(find.text('Metal Shelf'));
    await tester.pumpAndSettle();
    expect(find.text('Put in Metal Shelf'), findsOneWidget);
    await tester.tap(find.text('Top Shelf'));
    await tester.pumpAndSettle();
    // Back on the form, which now shows the new place.
    expect(find.text('Top Shelf'), findsOneWidget);
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
    expect(hammer.locationID, topShelf.exportID);
    expect(hammer.containerID, isNull);
  });

  testWidgets('goes back up to the houses', (tester) async {
    await openForm(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Put in Lake House'), findsOneWidget);
    expect(find.text('Kitchen'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Unassigned'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets('search finds sub-locations at any depth', (tester) async {
    await openForm(tester);
    await tester.enterText(find.byType(TextField).last, 'top');
    await tester.pumpAndSettle();
    expect(find.text('Top Shelf'), findsOneWidget);
    // Words can match anywhere in the path.
    await tester.enterText(find.byType(TextField).last, 'lake bit');
    await tester.pumpAndSettle();
    expect(find.text('Bit Case'), findsOneWidget);
    await tester.tap(find.text('Bit Case'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
    expect(hammer.containerID, bits.exportID);
  });

  testWidgets('a search result opens to go deeper, and Unassigned is found', (
    tester,
  ) async {
    await openForm(tester);
    await tester.enterText(find.byType(TextField).last, 'garage');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Look inside Garage'));
    await tester.pumpAndSettle();
    // Back to browsing, inside the garage, with its path above.
    expect(find.text('Put in Garage'), findsOneWidget);
    expect(find.text('Metal Shelf'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Put in Lake House'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'unassig');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unassigned'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
    expect(InventoryStore.itemPlace(hammer), '');
  });
}
