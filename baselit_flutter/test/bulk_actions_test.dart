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

  test('moving an unassigned container takes everything in it along', () async {
    final crate = StorageContainer(name: 'Crate');
    final jar = StorageContainer(
      name: 'Jar',
      parentContainerID: crate.exportID,
    );
    final hammer = Item(name: 'Hammer', containerID: crate.exportID);
    final nails = Item(name: 'Nails', containerID: jar.exportID);
    final loose = Item(name: 'Tape');
    store
      ..containers.addAll([crate, jar])
      ..items.addAll([hammer, nails, loose]);

    // Unassigned lists the crate, and only loose items beside it.
    expect(store.unassignedContainers, [crate]);
    expect(store.unassignedItems, [loose]);
    expect(store.itemPath(nails), ['Crate', 'Jar']);

    await store.moveAll('l:${garage.exportID}', containers: [crate]);

    expect(store.unassignedContainers, isEmpty);
    expect(store.unassignedItems, [loose]);
    expect(store.itemPath(hammer), ['Home', 'Garage', 'Crate']);
    expect(store.itemPath(nails), ['Home', 'Garage', 'Crate', 'Jar']);
    expect(store.containerPath(jar), ['Home', 'Garage', 'Crate', 'Jar']);
    for (final item in [hammer, nails]) {
      expect(store.itemHouse(item), house);
    }
    expect(store.containerLocation(jar), garage);
    expect(store.itemsWithinLocation(garage), containsAll([hammer, nails]));
    // Only the crate itself changed; its contents still just point at it.
    expect(InventoryStore.itemPlace(nails), 'c:${jar.exportID}');
  });

  test('a container decides where its contents are over any old place they '
      'still carry', () async {
    final other = House(name: 'Cabin');
    store.houses.add(other);
    // Left over from before it went in the bin.
    drill
      ..houseID = other.exportID
      ..locationID = null;
    bin.houseID = other.exportID;
    expect(store.itemHouse(drill), house);
    expect(store.containerHouse(bin), house);
    expect(store.itemPath(drill), ['Home', 'Garage', 'Shelf', 'Bin']);
    expect(store.unassignedItems, isEmpty);
  });

  test('deleting one container keeps the one inside it', () async {
    await store.deleteAll(containers: [shelf]);
    expect(store.containers, [bin]);
    expect(InventoryStore.containerPlace(bin), 'l:${garage.exportID}');
    expect(drill.containerID, bin.exportID);
  });

  test('adds a sub-location inside a location', () async {
    await store.addLocation('Workbench', house, parent: garage);
    final bench = store.locations.last;
    expect(store.subLocations(garage), [bench]);
    expect(store.topLocations(house), [garage]);
    expect(store.locationPath(bench), ['Home', 'Garage', 'Workbench']);
  });

  test('things whose location or container is gone still show up', () async {
    // As if another device deleted these and the ids were left behind.
    final lost = StorageContainer(
      name: 'Lost Box',
      houseID: house.exportID,
      locationID: 'gone',
    );
    final pen = Item(name: 'Pen', houseID: house.exportID, containerID: 'gone');
    final orphan = Location(
      name: 'Old Shelf',
      houseID: house.exportID,
      parentLocationID: 'gone',
    );
    store
      ..containers.add(lost)
      ..items.add(pen)
      ..locations.add(orphan);
    expect(store.containersInHouse(house), [lost]);
    expect(store.itemsInHouse(house), [pen]);
    expect(store.topLocations(house), containsAll([garage, orphan]));

    // A sub-container whose outer container is gone sits in its location.
    final loose = StorageContainer(
      name: 'Loose',
      locationID: garage.exportID,
      parentContainerID: 'gone',
    );
    store.containers.add(loose);
    expect(store.containersInLocation(garage), containsAll([shelf, loose]));
  });
}
