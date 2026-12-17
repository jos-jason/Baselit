// House and location photos are saved and travel with backups.

import 'dart:io';

import 'package:baselit/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('place photos survive a reload, an export, and an import', () async {
    final temp = await Directory.systemTemp.createTemp('baselit_places');
    addTearDown(() => temp.delete(recursive: true));
    final source = File('${temp.path}/photo.jpg')..writeAsBytesSync([1, 2, 3]);

    final store = InventoryStore();
    await store.load(folder: Directory('${temp.path}/a'));
    await store.addHouse('Home');
    final house = store.houses.single;
    await store.addLocation('Garage', house);
    final location = store.locations.single;
    await store.addPhoto(source, houseID: house.exportID);
    await store.addPhoto(source, locationID: location.exportID);

    await store.exportBackup('${temp.path}/backup.zip');
    final other = InventoryStore();
    await other.load(folder: Directory('${temp.path}/b'));
    await other.importBackup('${temp.path}/backup.zip');
    final reloaded = InventoryStore();
    await reloaded.load(folder: Directory('${temp.path}/b'));

    for (final place in ['h:${house.exportID}', 'l:${location.exportID}']) {
      final photo = reloaded.coverPhoto(place)!;
      expect(reloaded.photoFile(photo).readAsBytesSync(), [1, 2, 3]);
    }
  });
}
