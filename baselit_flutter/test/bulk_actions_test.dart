// Moving, boxing up, and deleting several items and containers at once.

import 'dart:io';

import 'package:baselit/models.dart';
import 'package:baselit/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late InventoryStore store;
  late House house;
  late Location garage;
  late StorageContainer shelf, bin;
  late Item drill, saw;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('baselit_bulk');
    store = InventoryStore();
    await store.load(folder: dir);
    house = House(name: 'Home');
    garage = Location(name: 'Garage', houseID: house.exportID);
    shelf = StorageContainer(name: 'Shelf', locationID: garage.exportID);
    bin = StorageContainer(name: 'Bin', parentContainerID: shelf.exportID);
    drill = Item(name: 'Drill', containerID: bin.exportID);
    saw = Item(name: 'Saw', locationID: garage.exportID);
    store
      ..houses.add(house)
      ..locations.add(garage)
      ..containers.addAll([shelf, bin])
      ..items.addAll([drill, saw]);
  });

  tearDown(() => dir.delete(recursive: true));

  test('moves items and containers to a place', () async {
    final stayed = await store.moveAll(
      'h:${house.exportID}',
      items: [drill, saw],
      containers: [bin],
    );
    expect(stayed, 0);
    for (final thing in [drill, saw]) {
      expect(InventoryStore.itemPlace(thing), 'h:${house.exportID}');
    }
    expect(InventoryStore.containerPlace(bin), 'h:${house.exportID}');
    expect(bin.parentContainerID, isNull);
  });

  test('a container never moves inside itself', () async {
    final stayed = await store.moveAll(
      'c:${bin.exportID}',
      items: [saw],
      containers: [shelf, bin],
    );
    expect(stayed, 2);
    expect(saw.containerID, bin.exportID);
    expect(InventoryStore.containerPlace(shelf), 'l:${garage.exportID}');
    expect(bin.parentContainerID, shelf.exportID);
  });

  test('puts things in a new container', () async {
    final box = await store.addContainer('Box', 'l:${garage.exportID}');
    await store.moveAll('c:${box.exportID}', items: [drill, saw]);
    expect(store.itemsInContainer(box), containsAll([drill, saw]));
    expect(store.containerLocation(box), garage);
  });

  test('deleting a container moves what is left in it outside', () async {
    await store.deleteAll(containers: [shelf, bin], items: [saw]);
    expect(store.containers, isEmpty);
    expect(store.items, [drill]);
    // Drill was in Bin, in Shelf, in the garage: both containers are gone.
    expect(InventoryStore.itemPlace(drill), 'l:${garage.exportID}');
  });

  test('deleting one container keeps the one inside it', () async {
    await store.deleteAll(containers: [shelf]);
    expect(store.containers, [bin]);
    expect(InventoryStore.containerPlace(bin), 'l:${garage.exportID}');
    expect(drill.containerID, bin.exportID);
  });
}
