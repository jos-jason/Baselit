// Merge import adds only records this device lacks and keeps existing ones.

import 'dart:convert';
import 'dart:io';

import 'package:baselit/store.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _item(String id, String name) => {
  'exportID': id,
  'name': name,
  'quantity': 1,
  'identifier': 'Calm $name',
  'createdAt': '2026-06-10T12:00:00Z',
  'updatedAt': '2026-06-10T12:00:00Z',
  'tagExportIDs': <String>[],
};

Future<String> _backup(Directory dir, List<Map<String, Object?>> items,
    List<Map<String, Object?>> photos) async {
  await Directory('${dir.path}/photos').create(recursive: true);
  for (final p in photos) {
    await File('${dir.path}/photos/${p['filename']}').writeAsBytes([1, 2, 3]);
  }
  final file = File('${dir.path}/baselit_backup.json');
  await file.writeAsString(jsonEncode({
    'version': 2,
    'exportDate': '2026-06-10T12:00:00Z',
    'includesPhotos': true,
    'houses': <Object>[],
    'locations': <Object>[],
    'containers': <Object>[],
    'items': items,
    'tags': <Object>[],
    'photos': photos,
    'homeLocations': <Object>[],
  }));
  return file.path;
}

Map<String, Object?> _photo(String id, String itemID) => {
  'exportID': id,
  'filename': 'photo_$id.jpg',
  'createdAt': '2026-06-10T12:00:00Z',
  'sortOrder': 0,
  'itemExportID': itemID,
};

void main() {
  test('merge keeps existing records and adds only new ones', () async {
    final temp = await Directory.systemTemp.createTemp('baselit_merge');
    addTearDown(() => temp.delete(recursive: true));
    final store = InventoryStore();
    await store.load(folder: Directory('${temp.path}/app'));

    final a = await Directory('${temp.path}/a').create();
    await store.importBackup(await _backup(
        a, [_item('AAA', 'One')], [_photo('P1', 'AAA')]));

    final b = await Directory('${temp.path}/b').create();
    final summary = await store.importBackup(
      await _backup(
        b,
        [_item('aaa', 'Changed'), _item('BBB', 'Two')],
        [_photo('P1', 'AAA'), _photo('P2', 'BBB')],
      ),
      merge: true,
    );

    expect(store.items.map((i) => i.name), ['One', 'Two']);
    expect(store.photos.length, 2);
    expect(summary, endsWith('1 photos'));
    expect(store.photos.every((p) => store.photoFile(p).existsSync()), isTrue);
  });
}
