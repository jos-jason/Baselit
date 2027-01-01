// The app's data, saved on disk in the same layout as an iOS backup:
// `baselit_backup.json` plus a `photos/` folder. Importing or exporting a
// backup is therefore just copying that layout in or out of a zip.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';

class InventoryStore extends ChangeNotifier {
  late Directory _root;
  bool loaded = false;

  List<House> houses = [];
  List<Location> locations = [];
  List<StorageContainer> containers = [];
  List<Item> items = [];
  List<Photo> photos = [];
  List<HomeLocation> homeLocations = [];

  File get _dataFile => File('${_root.path}/baselit_backup.json');
  Directory get _photosDir => Directory('${_root.path}/photos');

  // MARK: - Loading and saving

  /// [folder] replaces the app's own data folder, for tests.
  Future<void> load({Directory? folder}) async {
    _root =
        folder ??
        Directory('${(await getApplicationSupportDirectory()).path}/inventory');
    await _photosDir.create(recursive: true);
    if (await _dataFile.exists()) {
      _readManifest(jsonDecode(await _dataFile.readAsString()));
    }
    _queue.clear();
    if (await _queueFile.exists()) {
      try {
        _queue.addAll(
          (jsonDecode(await _queueFile.readAsString()) as List).cast<String>(),
        );
      } catch (_) {
        // A damaged queue file only costs the queue.
      }
    }
    loaded = true;
    notifyListeners();
  }

  void _readManifest(Map<String, dynamic> json) {
    List<Map<String, dynamic>> list(String key) =>
        ((json[key] as List?) ?? []).cast<Map<String, dynamic>>();
    final tagNames = {
      for (final tag in list('tags'))
        tag['exportID'] as String: tag['name'] as String,
    };
    houses = list('houses').map(House.fromJson).toList();
    locations = list('locations').map(Location.fromJson).toList();
    containers = list('containers').map(StorageContainer.fromJson).toList();
    items = list('items').map((j) => Item.fromJson(j, tagNames)).toList();
    photos = list('photos').map(Photo.fromJson).toList();
    homeLocations = list('homeLocations').map(HomeLocation.fromJson).toList();
  }

  Map<String, Object?> _manifest() => {
    'version': 2,
    'exportDate': isoDate(DateTime.now()),
    'includesPhotos': true,
    'houses': houses.map((h) => h.toJson()).toList(),
    'locations': locations.map((l) => l.toJson()).toList(),
    'containers': containers.map((c) => c.toJson()).toList(),
    'items': items.map((i) => i.toJson()).toList(),
    'tags': <Object>[],
    'photos': photos.map((p) => p.toJson()).toList(),
    'homeLocations': homeLocations.map((h) => h.toJson()).toList(),
  };

  Future<void> _save() async {
    final encoder = const JsonEncoder.withIndent('  ');
    final temp = File('${_dataFile.path}.tmp');
    await temp.writeAsString(encoder.convert(_manifest()));
    await temp.rename(_dataFile.path);
  }

  /// Saves and refreshes every screen.
  Future<void> commit() async {
    notifyListeners();
    await _save();
  }

  // MARK: - Labels

  /// Keys of what is waiting to be printed, in the order it was added. Kept
  /// on this device only, like iOS, so it is not in backups or sync.
  final List<String> _queue = [];
  File get _queueFile => File('${_root.path}/print_queue.json');

  static String labelKey(Object thing) => switch (thing) {
    StorageContainer c => 'c:${c.exportID}',
    Item i => 'i:${i.exportID}',
    _ => throw ArgumentError('Only items and containers have labels.'),
  };

  static DateTime? labelPrintedAt(Object thing) => switch (thing) {
    StorageContainer c => c.lastLabelPrintedAt,
    Item i => i.lastLabelPrintedAt,
    _ => null,
  };

  /// The items and containers in the print queue, without deleted ones.
  List<Object> get printQueue => [
    for (final key in _queue)
      ?(key.startsWith('c:')
          ? container(key.substring(2))
          : item(key.substring(2))),
  ];

  bool isQueued(Object thing) => _queue.contains(labelKey(thing));

  Future<void> queueLabels(Iterable<Object> things) async {
    for (final key in things.map(labelKey)) {
      if (!_queue.contains(key)) _queue.add(key);
    }
    await _saveQueue();
  }

  Future<void> unqueueLabels(Iterable<Object> things) async {
    final gone = things.map(labelKey).toSet();
    _queue.removeWhere(gone.contains);
    await _saveQueue();
  }

  Future<void> _saveQueue() async {
    notifyListeners();
    await _queueFile.writeAsString(jsonEncode(_queue));
  }

  /// Notes that labels for [things] were printed, and unqueues them.
  Future<void> markLabelsPrinted(Iterable<Object> things) async {
    final now = DateTime.now();
    final list = things.toList();
    for (final thing in list) {
      switch (thing) {
        case StorageContainer c:
          c.lastLabelPrintedAt = now;
        case Item i:
          i.lastLabelPrintedAt = now;
      }
    }
    await unqueueLabels(list);
    await commit();
  }

  // MARK: - Lookups

  House? house(String? id) => _find(houses, id, (h) => h.exportID);
  Location? location(String? id) => _find(locations, id, (l) => l.exportID);
  StorageContainer? container(String? id) =>
      _find(containers, id, (c) => c.exportID);
  Item? item(String? id) => _find(items, id, (i) => i.exportID);

  /// Looks up a printed label, like iOS: `baselit:<container|item>:<identifier-with-dashes>`.
  /// Returns the container or item, null if nothing matches, or throws
  /// FormatException when the code isn't a Baselit label.
  Object? lookupQRPayload(String payload) {
    final parts = payload.trim().split(':');
    if (parts.length < 3 || parts[0] != 'baselit') {
      throw const FormatException('This QR code is not a Baselit label.');
    }
    final query = parts.sublist(2).join(':').replaceAll('-', ' ').toLowerCase();
    bool matches(String identifier) => identifier.toLowerCase() == query;
    return switch (parts[1]) {
      'container' => containers.where((c) => matches(c.identifier)).firstOrNull,
      'item' => items.where((i) => matches(i.identifier)).firstOrNull,
      _ => throw const FormatException('This QR code is not a Baselit label.'),
    };
  }

  static T? _find<T>(List<T> list, String? id, String Function(T) key) {
    if (id == null) return null;
    for (final element in list) {
      if (key(element) == id) return element;
    }
    return null;
  }

  House? locationHouse(Location location) {
    var current = location;
    final seen = <String>{};
    while (seen.add(current.exportID)) {
      if (current.houseID != null) return house(current.houseID);
      final parent = this.location(current.parentLocationID);
      if (parent == null) return null;
      current = parent;
    }
    return null;
  }

  /// The outermost container that [container] sits in (itself if it is in
  /// no other). Only that one's own place counts: anything inside a container
  /// is wherever its container is, even if it still carries an old place of
  /// its own, so moving a container takes everything in it along.
  StorageContainer outermostContainer(StorageContainer container) {
    var current = container;
    final seen = {container.exportID};
    while (true) {
      final parent = this.container(current.parentContainerID);
      if (parent == null || !seen.add(parent.exportID)) return current;
      current = parent;
    }
  }

  Location? containerLocation(StorageContainer container) =>
      location(outermostContainer(container).locationID);

  House? containerHouse(StorageContainer container) {
    final outer = outermostContainer(container);
    final location = this.location(outer.locationID);
    return location != null ? locationHouse(location) : house(outer.houseID);
  }

  House? itemHouse(Item item) {
    final container = this.container(item.containerID);
    if (container != null) return containerHouse(container);
    final location = this.location(item.locationID);
    return location != null ? locationHouse(location) : house(item.houseID);
  }

  // MARK: - Breadcrumbs (same order as iOS: house › location › container)

  List<String> locationPath(Location location) {
    final parts = <String>[location.name];
    var parent = this.location(location.parentLocationID);
    final seen = {location.exportID};
    while (parent != null && seen.add(parent.exportID)) {
      parts.insert(0, parent.name);
      parent = this.location(parent.parentLocationID);
    }
    final house = locationHouse(location);
    if (house != null) parts.insert(0, house.name);
    return parts;
  }

  List<String> containerPath(StorageContainer container) {
    final parts = <String>[container.name];
    var parent = this.container(container.parentContainerID);
    final seen = {container.exportID};
    while (parent != null && seen.add(parent.exportID)) {
      parts.insert(0, parent.name);
      parent = this.container(parent.parentContainerID);
    }
    final location = containerLocation(container);
    if (location != null) return [...locationPath(location), ...parts];
    final house = containerHouse(container);
    return house == null ? parts : [house.name, ...parts];
  }

  List<String> itemPath(Item item) {
    final container = this.container(item.containerID);
    if (container != null) return containerPath(container);
    final location = this.location(item.locationID);
    if (location != null) return locationPath(location);
    final house = this.house(item.houseID);
    return house == null ? ['Unassigned'] : [house.name];
  }

  List<String> homePath(HomeLocation home) {
    final container = this.container(home.containerID);
    if (container != null) return containerPath(container);
    final location = this.location(home.locationID);
    if (location != null) return locationPath(location);
    return [house(home.houseID)?.name ?? 'Unknown house'];
  }

  // MARK: - Children

  List<T> _sorted<T>(Iterable<T> list, String Function(T) name) => list.toList()
    ..sort((a, b) => name(a).toLowerCase().compareTo(name(b).toLowerCase()));

  List<House> get sortedHouses => _sorted(houses, (h) => h.name);

  List<Location> topLocations(House house) => _sorted(
    locations.where(
      (l) =>
          l.houseID == house.exportID && location(l.parentLocationID) == null,
    ),
    (l) => l.name,
  );

  List<Location> subLocations(Location location) => _sorted(
    locations.where((l) => l.parentLocationID == location.exportID),
    (l) => l.name,
  );

  List<StorageContainer> containersInHouse(House house) => _sorted(
    containers.where(
      (c) =>
          c.houseID == house.exportID &&
          location(c.locationID) == null &&
          container(c.parentContainerID) == null,
    ),
    (c) => c.name,
  );

  List<StorageContainer> containersInLocation(Location location) => _sorted(
    containers.where(
      (c) =>
          c.locationID == location.exportID &&
          container(c.parentContainerID) == null,
    ),
    (c) => c.name,
  );

  List<StorageContainer> subContainers(StorageContainer container) => _sorted(
    containers.where((c) => c.parentContainerID == container.exportID),
    (c) => c.name,
  );

  List<Item> itemsInHouse(House house) => _sorted(
    items.where(
      (i) =>
          i.houseID == house.exportID &&
          location(i.locationID) == null &&
          container(i.containerID) == null,
    ),
    (i) => i.name,
  );

  List<Item> itemsInLocation(Location location) => _sorted(
    items.where(
      (i) =>
          i.locationID == location.exportID && container(i.containerID) == null,
    ),
    (i) => i.name,
  );

  List<Item> itemsInContainer(StorageContainer container) => _sorted(
    items.where((i) => i.containerID == container.exportID),
    (i) => i.name,
  );

  /// Items in no house and in no container (those in an unassigned
  /// container are listed inside it).
  List<Item> get unassignedItems => _sorted(
    items.where(
      (i) => container(i.containerID) == null && itemHouse(i) == null,
    ),
    (i) => i.name,
  );

  /// Outermost containers in no house.
  List<StorageContainer> get unassignedContainers => _sorted(
    containers.where(
      (c) =>
          container(c.parentContainerID) == null && containerHouse(c) == null,
    ),
    (c) => c.name,
  );

  List<StorageContainer> get sortedContainers =>
      _sorted(containers, (c) => c.name);

  List<Item> get sortedItems => _sorted(items, (i) => i.name);

  // MARK: - Everything inside a place, at any depth (for "View All" bubble grids)

  bool _containerInside(StorageContainer container, StorageContainer outer) {
    var parent = this.container(container.parentContainerID);
    final seen = <String>{container.exportID};
    while (parent != null && seen.add(parent.exportID)) {
      if (parent.exportID == outer.exportID) return true;
      parent = this.container(parent.parentContainerID);
    }
    return false;
  }

  bool _locationInside(Location? location, Location outer) {
    final seen = <String>{};
    while (location != null && seen.add(location.exportID)) {
      if (location.exportID == outer.exportID) return true;
      location = this.location(location.parentLocationID);
    }
    return false;
  }

  /// Sub-locations of [outer] at any depth, not counting [outer].
  List<Location> locationsWithinLocation(Location outer) =>
      locations.where((l) => l != outer && _locationInside(l, outer)).toList();

  List<StorageContainer> containersWithinContainer(StorageContainer outer) =>
      containers.where((c) => _containerInside(c, outer)).toList();

  List<Item> itemsWithinContainer(StorageContainer outer) => items.where((i) {
    final container = this.container(i.containerID);
    return container != null &&
        (container.exportID == outer.exportID ||
            _containerInside(container, outer));
  }).toList();

  List<StorageContainer> containersWithinLocation(Location outer) => containers
      .where((c) => _locationInside(containerLocation(c), outer))
      .toList();

  List<Item> itemsWithinLocation(Location outer) => items.where((i) {
    final container = this.container(i.containerID);
    final location = container != null
        ? containerLocation(container)
        : this.location(i.locationID);
    return _locationInside(location, outer);
  }).toList();

  List<StorageContainer> containersWithinHouse(House house) => containers
      .where((c) => containerHouse(c)?.exportID == house.exportID)
      .toList();

  List<Item> itemsWithinHouse(House house) =>
      items.where((i) => itemHouse(i)?.exportID == house.exportID).toList();

  List<HomeLocation> homesForItem(Item item) =>
      homeLocations.where((h) => h.itemID == item.exportID).toList();

  List<HomeLocation> homesForContainer(StorageContainer container) =>
      homeLocations
          .where((h) => h.ownerContainerID == container.exportID)
          .toList();

  // MARK: - Photos

  List<Photo> photosFor({
    String? itemID,
    String? containerID,
    String? houseID,
    String? locationID,
  }) =>
      photos
          .where(
            (p) =>
                (itemID != null && p.itemID == itemID) ||
                (containerID != null && p.containerID == containerID) ||
                (houseID != null && p.houseID == houseID) ||
                (locationID != null && p.locationID == locationID),
          )
          .toList()
        ..sort((a, b) {
          final order = a.sortOrder.compareTo(b.sortOrder);
          // Old photos can share a number; the oldest goes first.
          return order != 0 ? order : a.createdAt.compareTo(b.createdAt);
        });

  /// The first photo of a house, location, or container, given its place key
  /// (`h:`, `l:`, or `c:` followed by the ID).
  Photo? coverPhoto(String place) {
    if (place.length < 2) return null;
    final id = place.substring(2);
    return switch (place[0]) {
      'h' => photosFor(houseID: id),
      'l' => photosFor(locationID: id),
      'c' => photosFor(containerID: id),
      _ => const <Photo>[],
    }.firstOrNull;
  }

  File photoFile(Photo photo) => File('${_photosDir.path}/${photo.filename}');

  Future<void> addPhoto(
    File source, {
    String? itemID,
    String? containerID,
    String? houseID,
    String? locationID,
  }) => addPhotos(
    [source],
    itemID: itemID,
    containerID: containerID,
    houseID: houseID,
    locationID: locationID,
  );

  /// Adds [sources] after the photos already there, in order.
  Future<void> addPhotos(
    List<File> sources, {
    String? itemID,
    String? containerID,
    String? houseID,
    String? locationID,
  }) async {
    for (final source in sources) {
      await _addPhoto(
        source,
        itemID: itemID,
        containerID: containerID,
        houseID: houseID,
        locationID: locationID,
      );
    }
    await commit();
  }

  Future<void> deletePhoto(Photo photo) async {
    await _removePhotos([photo]);
    await commit();
  }

  /// Puts one thing's photos in the order given; the first is its cover.
  Future<void> orderPhotos(List<Photo> ordered) async {
    for (final (index, photo) in ordered.indexed) {
      photo.sortOrder = index;
    }
    await commit();
  }

  Future<void> _addPhoto(
    File source, {
    String? itemID,
    String? containerID,
    String? houseID,
    String? locationID,
  }) async {
    final id = newID();
    final extension = source.path.split('.').last.toLowerCase();
    final filename = 'photo_$id.${extension.length <= 4 ? extension : 'jpg'}';
    await source.copy('${_photosDir.path}/$filename');
    final existing = photosFor(
      itemID: itemID,
      containerID: containerID,
      houseID: houseID,
      locationID: locationID,
    );
    photos.add(
      Photo(
        exportID: id,
        filename: filename,
        sortOrder: existing.isEmpty ? 0 : existing.last.sortOrder + 1,
        itemID: itemID,
        containerID: containerID,
        houseID: houseID,
        locationID: locationID,
      ),
    );
  }

  // MARK: - Search (name, description, notes, brand, model — like iOS)

  List<Item> searchItems(String query, {String? houseID}) {
    final q = query.trim().toLowerCase();
    return sortedItems.where((item) {
      final matches =
          q.isEmpty ||
          [
            item.name,
            item.itemDescription,
            item.notes,
            item.brand,
            item.model,
          ].any((field) => field?.toLowerCase().contains(q) ?? false);
      return matches &&
          (houseID == null || itemHouse(item)?.exportID == houseID);
    }).toList();
  }

  List<StorageContainer> searchContainers(String query, {String? houseID}) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return [];
    return sortedContainers.where((c) {
      final matches = [
        c.name,
        c.containerType,
        c.notes,
      ].any((field) => field?.toLowerCase().contains(q) ?? false);
      return matches &&
          (houseID == null || containerHouse(c)?.exportID == houseID);
    }).toList();
  }

  // MARK: - Editing

  Future<void> saveItem(Item item) async {
    item.updatedAt = DateTime.now();
    if (!items.contains(item)) items.add(item);
    await commit();
  }

  Future<void> deleteItem(Item item) async {
    await _removeItem(item);
    await commit();
  }

  Future<void> _removeItem(Item item) async {
    items.remove(item);
    homeLocations.removeWhere((h) => h.itemID == item.exportID);
    await _removePhotos(photos.where((p) => p.itemID == item.exportID));
  }

  Future<void> _removePhotos(Iterable<Photo> gone) async {
    for (final photo in gone.toList()) {
      photos.remove(photo);
      final file = photoFile(photo);
      if (await file.exists()) await file.delete();
    }
  }

  // MARK: - Places, and moving or deleting several things at once
  //
  // A place is written as a key: '' for Unassigned, or `h:`, `l:`, or `c:`
  // followed by a house, location, or container ID.

  /// Every place something can go, named by its full path.
  Map<String, String> placeNames() => {
    '': 'Unassigned',
    for (final h in houses) 'h:${h.exportID}': h.name,
    for (final l in locations) 'l:${l.exportID}': locationPath(l).join(' › '),
    for (final c in containers) 'c:${c.exportID}': containerPath(c).join(' › '),
  };

  static String _placeKey(String? container, String? location, String? house) =>
      container != null
      ? 'c:$container'
      : location != null
      ? 'l:$location'
      : house != null
      ? 'h:$house'
      : '';

  static String itemPlace(Item item) =>
      _placeKey(item.containerID, item.locationID, item.houseID);

  static String containerPlace(StorageContainer container) => _placeKey(
    container.parentContainerID,
    container.locationID,
    container.houseID,
  );

  static String? _placeID(String place, String prefix) =>
      place.startsWith(prefix) ? place.substring(prefix.length) : null;

  /// False when [place] is [container] itself or somewhere inside it.
  bool canHoldContainer(String place, StorageContainer container) {
    final id = _placeID(place, 'c:');
    if (id == null) return true;
    final target = this.container(id);
    return target != null &&
        target.exportID != container.exportID &&
        !_containerInside(target, container);
  }

  void _putContainer(StorageContainer container, String place) => container
    ..houseID = _placeID(place, 'h:')
    ..locationID = _placeID(place, 'l:')
    ..parentContainerID = _placeID(place, 'c:')
    ..updatedAt = DateTime.now();

  void _putItem(Item item, String place) => item
    ..houseID = _placeID(place, 'h:')
    ..locationID = _placeID(place, 'l:')
    ..containerID = _placeID(place, 'c:')
    ..updatedAt = DateTime.now();

  /// Moves [items] and [containers] to [place]. A container that would end up
  /// inside itself stays where it is; returns how many stayed.
  Future<int> moveAll(
    String place, {
    Iterable<Item> items = const [],
    Iterable<StorageContainer> containers = const [],
  }) async {
    for (final item in items) {
      _putItem(item, place);
    }
    var stayed = 0;
    for (final container in containers) {
      if (canHoldContainer(place, container)) {
        _putContainer(container, place);
      } else {
        stayed++;
      }
    }
    await commit();
    return stayed;
  }

  /// Adds an empty container at [place].
  Future<StorageContainer> addContainer(String name, String place) async {
    final container = StorageContainer(name: name);
    _putContainer(container, place);
    containers.add(container);
    await commit();
    return container;
  }

  /// Deletes [items] and [containers] with their photos. Whatever else is in
  /// a deleted container moves out to where that container was.
  Future<void> deleteAll({
    Iterable<Item> items = const [],
    Iterable<StorageContainer> containers = const [],
  }) async {
    final goneItems = items.toSet();
    final gone = {for (final c in containers) c.exportID};

    // Where the contents of a deleted container go: its own place, skipping
    // up past any container that is being deleted too.
    String outside(StorageContainer container) {
      var place = containerPlace(container);
      final seen = <String>{container.exportID};
      while (true) {
        final id = _placeID(place, 'c:');
        if (id == null || !gone.contains(id) || !seen.add(id)) break;
        final parent = this.container(id);
        if (parent == null) break;
        place = containerPlace(parent);
      }
      final id = _placeID(place, 'c:');
      return id != null && gone.contains(id) ? '' : place;
    }

    for (final container in containers) {
      final place = outside(container);
      for (final item in this.items.where(
        (i) => i.containerID == container.exportID && !goneItems.contains(i),
      )) {
        _putItem(item, place);
      }
      for (final inner in this.containers.where(
        (c) =>
            c.parentContainerID == container.exportID &&
            !gone.contains(c.exportID),
      )) {
        _putContainer(inner, place);
      }
    }

    for (final item in goneItems) {
      await _removeItem(item);
    }
    this.containers.removeWhere((c) => gone.contains(c.exportID));
    homeLocations.removeWhere((h) => gone.contains(h.ownerContainerID));
    for (final home in homeLocations.where(
      (h) => gone.contains(h.containerID),
    )) {
      home
        ..containerID = null
        ..updatedAt = DateTime.now();
    }
    await _removePhotos(photos.where((p) => gone.contains(p.containerID)));
    await commit();
  }

  // MARK: - Editing and deleting places

  static String? _text(String? value) =>
      (value == null || value.trim().isEmpty) ? null : value.trim();

  Future<void> editHouse(
    House house, {
    required String name,
    String? address,
    String? notes,
  }) async {
    house
      ..name = name.trim()
      ..address = _text(address)
      ..notes = _text(notes)
      ..updatedAt = DateTime.now();
    await commit();
  }

  Future<void> editLocation(
    Location location, {
    required String name,
    String? notes,
  }) async {
    location
      ..name = name.trim()
      ..notes = _text(notes)
      ..updatedAt = DateTime.now();
    await commit();
  }

  Future<void> editContainer(
    StorageContainer container, {
    required String name,
    String? type,
    String? notes,
  }) async {
    container
      ..name = name.trim()
      ..containerType = _text(type)
      ..notes = _text(notes)
      ..updatedAt = DateTime.now();
    await commit();
  }

  /// Deletes [container]. Its contents move out to where it was, or, with
  /// [withContents], are deleted too, at every depth.
  Future<void> deleteContainer(
    StorageContainer container, {
    bool withContents = false,
  }) => withContents
      ? deleteAll(
          containers: [container, ...containersWithinContainer(container)],
          items: itemsWithinContainer(container),
        )
      : deleteAll(containers: [container]);

  /// Deletes [location] and its photos. Its sub-locations, containers and
  /// items move up to the location or house that held it, or, with
  /// [withContents], are deleted too, at every depth.
  Future<void> deleteLocation(
    Location location, {
    bool withContents = false,
  }) async {
    final parent = this.location(location.parentLocationID);
    final house = locationHouse(location);
    final up = parent != null
        ? 'l:${parent.exportID}'
        : house != null
        ? 'h:${house.exportID}'
        : '';
    var gone = {location.exportID};
    var doomedItems = <Item>[];
    var doomedContainers = <StorageContainer>[];
    if (withContents) {
      gone = {
        for (final l in locations)
          if (_locationInside(l, location)) l.exportID,
      };
      doomedItems = itemsWithinLocation(location);
      doomedContainers = containersWithinLocation(location);
    } else {
      final now = DateTime.now();
      for (final sub in subLocations(location)) {
        sub
          ..parentLocationID = parent?.exportID
          ..houseID = house?.exportID
          ..updatedAt = now;
      }
      // Only the outermost: anything nested goes along with its container.
      for (final c in containersInLocation(location)) {
        _putContainer(c, up);
      }
      for (final i in itemsInLocation(location)) {
        _putItem(i, up);
      }
    }
    await _forgetLocations(gone, parent);
    await deleteAll(items: doomedItems, containers: doomedContainers);
  }

  /// Deletes [house], its locations, and their photos. Its containers and
  /// items move to Unassigned (each container with what is in it), or, with
  /// [withContents], are deleted too.
  Future<void> deleteHouse(House house, {bool withContents = false}) async {
    final gone = {
      for (final l in locations)
        if (locationHouse(l)?.exportID == house.exportID) l.exportID,
    };
    final within = containersWithinHouse(house);
    final itemsWithin = itemsWithinHouse(house);
    if (!withContents) {
      for (final c in within.where(
        (c) => container(c.parentContainerID) == null,
      )) {
        _putContainer(c, '');
      }
      for (final i in itemsWithin.where(
        (i) => container(i.containerID) == null,
      )) {
        _putItem(i, '');
      }
    }
    await _forgetLocations(gone, null);
    houses.remove(house);
    homeLocations.removeWhere((h) => h.houseID == house.exportID);
    await _removePhotos(photos.where((p) => p.houseID == house.exportID));
    await deleteAll(
      items: withContents ? itemsWithin : const [],
      containers: withContents ? within : const [],
    );
  }

  /// Removes the [gone] locations and their photos; homes that pointed at
  /// one point at [parent] instead.
  Future<void> _forgetLocations(Set<String> gone, Location? parent) async {
    locations.removeWhere((l) => gone.contains(l.exportID));
    for (final home in homeLocations.where(
      (h) => gone.contains(h.locationID),
    )) {
      home
        ..locationID = parent?.exportID
        ..updatedAt = DateTime.now();
    }
    await _removePhotos(photos.where((p) => gone.contains(p.locationID)));
  }

  Future<void> addHouse(String name) async {
    houses.add(House(name: name));
    await commit();
  }

  /// Adds a location to [house], inside [parent] when it is a sub-location.
  Future<void> addLocation(String name, House house, {Location? parent}) async {
    locations.add(
      Location(
        name: name,
        houseID: house.exportID,
        parentLocationID: parent?.exportID,
      ),
    );
    await commit();
  }

  /// Sets the item's home at its current house to where it is right now.
  Future<void> setCurrentSpotAsHome(Item item) async {
    final house = itemHouse(item);
    if (house == null) return;
    final container = this.container(item.containerID);
    final locationID = container != null
        ? containerLocation(container)?.exportID
        : item.locationID;
    final existing = homesForItem(item)
        .where((h) => h.houseID == house.exportID);
    if (existing.isNotEmpty) {
      existing.first
        ..locationID = locationID
        ..containerID = container?.exportID
        ..updatedAt = DateTime.now();
    } else {
      homeLocations.add(
        HomeLocation(
          houseID: house.exportID,
          locationID: locationID,
          containerID: container?.exportID,
          itemID: item.exportID,
        ),
      );
    }
    await commit();
  }

  bool isAtHome(Item item) {
    final house = itemHouse(item);
    if (house == null) return false;
    final container = this.container(item.containerID);
    final locationID = container != null
        ? containerLocation(container)?.exportID
        : item.locationID;
    return homesForItem(item).any(
      (h) =>
          h.houseID == house.exportID &&
          h.locationID == locationID &&
          h.containerID == container?.exportID,
    );
  }

  // MARK: - Backups

  /// Replaces everything with the contents of an iOS (or Flutter) backup, or
  /// with [merge] adds only the records this device doesn't already have
  /// (matched by ID) and keeps everything else as it is.
  /// [path] can be the backup .zip, an unzipped backup folder, or the
  /// `baselit_backup.json` inside one (photos are read from beside it).
  Future<String> importBackup(String path, {bool merge = false}) async {
    final List<int> json;
    final photoFiles = <String, Future<List<int>> Function()>{};

    if (path.toLowerCase().endsWith('.zip')) {
      final archive = ZipDecoder().decodeBytes(await File(path).readAsBytes());
      final jsonEntry = archive.files.where(
        (f) =>
            f.isFile &&
            f.name.split('/').last == _backupJson &&
            !f.name.contains('__MACOSX'),
      );
      if (jsonEntry.isEmpty) {
        throw const FormatException('No baselit_backup.json in this zip.');
      }
      final entry = jsonEntry.first;
      final prefix = entry.name.substring(
        0,
        entry.name.length - _backupJson.length,
      );
      json = entry.content as List<int>;
      for (final file in archive.files) {
        if (file.isFile && file.name.startsWith('${prefix}photos/')) {
          photoFiles[file.name.split('/').last] = () async =>
              file.content as List<int>;
        }
      }
    } else {
      final jsonFile = await _findBackupJson(path);
      if (jsonFile == null) {
        throw const FormatException('No baselit_backup.json in this folder.');
      }
      json = await jsonFile.readAsBytes();
      final photosDir = Directory('${jsonFile.parent.path}/photos');
      if (await photosDir.exists()) {
        await for (final entity in photosDir.list()) {
          if (entity is File) {
            photoFiles[entity.uri.pathSegments.last] = entity.readAsBytes;
          }
        }
      }
    }

    final manifest = jsonDecode(utf8.decode(json)) as Map<String, dynamic>;
    // Photo files to write: all of them, or just those of newly added photos.
    Set<String>? wanted;
    if (merge) {
      wanted = _mergeManifest(manifest);
    } else {
      _readManifest(manifest);
      if (await _photosDir.exists()) await _photosDir.delete(recursive: true);
    }
    await _photosDir.create(recursive: true);
    var photoCount = 0;
    for (final MapEntry(key: name, value: read) in photoFiles.entries) {
      if (name.isEmpty || name.startsWith('.')) continue;
      if (wanted != null && !wanted.contains(name)) continue;
      await File('${_photosDir.path}/$name').writeAsBytes(await read());
      photoCount++;
    }
    await commit();
    return '${houses.length} houses, ${locations.length} locations, '
        '${containers.length} containers, ${items.length} items, $photoCount photos';
  }

  /// Adds the records in [json] whose IDs aren't here yet. Returns the
  /// filenames of the photos that were added.
  Set<String> _mergeManifest(Map<String, dynamic> json) {
    final current = (
      houses,
      locations,
      containers,
      items,
      photos,
      homeLocations,
    );
    _readManifest(json);
    final incoming = (
      houses,
      locations,
      containers,
      items,
      photos,
      homeLocations,
    );
    houses = current.$1;
    locations = current.$2;
    containers = current.$3;
    items = current.$4;
    photos = current.$5;
    homeLocations = current.$6;

    void add<T>(List<T> mine, List<T> theirs, String Function(T) id) {
      final known = {for (final e in mine) id(e).toLowerCase()};
      for (final e in theirs) {
        if (known.add(id(e).toLowerCase())) mine.add(e);
      }
    }

    final knownPhotos = {for (final p in photos) p.exportID.toLowerCase()};
    add(houses, incoming.$1, (e) => e.exportID);
    add(locations, incoming.$2, (e) => e.exportID);
    add(containers, incoming.$3, (e) => e.exportID);
    add(items, incoming.$4, (e) => e.exportID);
    add(photos, incoming.$5, (e) => e.exportID);
    add(homeLocations, incoming.$6, (e) => e.exportID);
    return {
      for (final p in incoming.$5)
        if (!knownPhotos.contains(p.exportID.toLowerCase())) p.filename,
    };
  }

  static const _backupJson = 'baselit_backup.json';

  /// The backup JSON at [path], or inside it (the iOS export puts it one folder down).
  static Future<File?> _findBackupJson(String path) async {
    if (path.toLowerCase().endsWith('.json')) return File(path);
    final dir = Directory(path);
    final direct = File('${dir.path}/$_backupJson');
    if (await direct.exists()) return direct;
    await for (final entity in dir.list()) {
      if (entity is Directory) {
        final nested = File('${entity.path}/$_backupJson');
        if (await nested.exists()) return nested;
      }
    }
    return null;
  }

  /// Writes a backup zip the iOS app can import.
  Future<void> exportBackup(String zipPath) async {
    final archive = Archive();
    final json = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(_manifest()),
    );
    archive.addFile(ArchiveFile('baselit_backup.json', json.length, json));
    for (final photo in photos) {
      final file = photoFile(photo);
      if (!await file.exists()) continue;
      final bytes = await file.readAsBytes();
      archive.addFile(
        ArchiveFile('photos/${photo.filename}', bytes.length, bytes),
      );
    }
    await File(zipPath).writeAsBytes(ZipEncoder().encode(archive));
  }

  // MARK: - Sync

  /// The folder that holds the inventory folder; sync keeps its state here.
  Directory get appFolder => _root.parent;

  /// Every record as its backup JSON, keyed by lowercase ID, for PocketBase sync.
  Map<String, ({String kind, Map<String, Object?> data})> syncRecords() => {
    for (final h in houses)
      h.exportID.toLowerCase(): (kind: 'house', data: h.toJson()),
    for (final l in locations)
      l.exportID.toLowerCase(): (kind: 'location', data: l.toJson()),
    for (final c in containers)
      c.exportID.toLowerCase(): (kind: 'container', data: c.toJson()),
    for (final i in items)
      i.exportID.toLowerCase(): (kind: 'item', data: i.toJson()),
    for (final p in photos)
      p.exportID.toLowerCase(): (kind: 'photo', data: p.toJson()),
    for (final h in homeLocations)
      h.exportID.toLowerCase(): (kind: 'homeLocation', data: h.toJson()),
  };

  /// One record as its backup JSON, or null if it isn't here.
  Map<String, Object?>? syncRecord(String kind, String id) {
    T? find<T>(List<T> list, String Function(T) key) {
      for (final e in list) {
        if (key(e).toLowerCase() == id) return e;
      }
      return null;
    }

    return switch (kind) {
      'house' => find(houses, (h) => h.exportID)?.toJson(),
      'location' => find(locations, (l) => l.exportID)?.toJson(),
      'container' => find(containers, (c) => c.exportID)?.toJson(),
      'item' => find(items, (i) => i.exportID)?.toJson(),
      'photo' => find(photos, (p) => p.exportID)?.toJson(),
      'homeLocation' => find(homeLocations, (h) => h.exportID)?.toJson(),
      _ => null,
    };
  }

  /// Adds or replaces a record that came from the server and returns it as
  /// this app writes it. Call [commit] after a batch.
  Map<String, Object?> applySyncRecord(String kind, Map<String, dynamic> data) {
    final id = (data['exportID'] as String).toLowerCase();
    Map<String, Object?> put<T>(
      List<T> list,
      T value,
      String Function(T) key,
      Map<String, Object?> Function(T) toJson,
    ) {
      final index = list.indexWhere((e) => key(e).toLowerCase() == id);
      index < 0 ? list.add(value) : list[index] = value;
      return toJson(value);
    }

    return switch (kind) {
      'house' => put(
        houses,
        House.fromJson(data),
        (h) => h.exportID,
        (h) => h.toJson(),
      ),
      'location' => put(
        locations,
        Location.fromJson(data),
        (l) => l.exportID,
        (l) => l.toJson(),
      ),
      'container' => put(
        containers,
        StorageContainer.fromJson(data),
        (c) => c.exportID,
        (c) => c.toJson(),
      ),
      'item' => put(
        items,
        Item.fromJson(data, const {}),
        (i) => i.exportID,
        (i) => i.toJson(),
      ),
      'photo' => put(
        photos,
        Photo.fromJson(data),
        (p) => p.exportID,
        (p) => p.toJson(),
      ),
      'homeLocation' => put(
        homeLocations,
        HomeLocation.fromJson(data),
        (h) => h.exportID,
        (h) => h.toJson(),
      ),
      _ => throw FormatException('Unknown record kind $kind'),
    };
  }

  /// Removes a record the server says was deleted. Call [commit] after a batch.
  Future<void> removeSyncRecord(String kind, String id) async {
    bool same(String exportID) => exportID.toLowerCase() == id;
    switch (kind) {
      case 'house':
        houses.removeWhere((h) => same(h.exportID));
      case 'location':
        locations.removeWhere((l) => same(l.exportID));
      case 'container':
        containers.removeWhere((c) => same(c.exportID));
      case 'item':
        items.removeWhere((i) => same(i.exportID));
      case 'photo':
        for (final photo in photos.where((p) => same(p.exportID)).toList()) {
          photos.remove(photo);
          final file = photoFile(photo);
          if (await file.exists()) await file.delete();
        }
      case 'homeLocation':
        homeLocations.removeWhere((h) => same(h.exportID));
    }
  }

  /// Empties the inventory, for replacing it with the server's copy.
  Future<void> clearForSync() async {
    houses = [];
    locations = [];
    containers = [];
    items = [];
    photos = [];
    homeLocations = [];
    if (await _photosDir.exists()) await _photosDir.delete(recursive: true);
    await _photosDir.create(recursive: true);
  }

  File photoFileNamed(String filename) => File('${_photosDir.path}/$filename');
}

/// Makes the store available to every screen and rebuilds them when it changes.
class StoreScope extends InheritedNotifier<InventoryStore> {
  const StoreScope({
    super.key,
    required InventoryStore store,
    required super.child,
  }) : super(notifier: store);

  static InventoryStore of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StoreScope>()!.notifier!;
}
