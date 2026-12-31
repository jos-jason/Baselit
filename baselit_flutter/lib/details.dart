// Detail screens for houses, locations, containers, and items.

import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'bubble_grid.dart';
import 'forms.dart';
import 'labels.dart';
import 'models.dart';
import 'place_picker.dart';
import 'selection.dart';
import 'store.dart';
import 'tabs.dart';
import 'theme.dart';
import 'widgets.dart';

/// Shared "Locations / Containers / Items" sections for places and containers.
List<Widget> _contents(
  BuildContext context,
  InventoryStore store, {
  List<Location> locations = const [],
  List<StorageContainer> containers = const [],
  List<Item> items = const [],
}) => [
  if (locations.isNotEmpty) ...[
    const SectionHeader('Locations'),
    GroupCard(
      separatorIndent: 74,
      children: [
        for (final l in locations)
          ListRow(
            title: l.name,
            leading: PlaceTile(
              store,
              'l:${l.exportID}',
              icon: CupertinoIcons.map_pin,
            ),
            subtitle: CountLabel(
              CupertinoIcons.cube_box,
              plural(store.itemsInLocation(l).length, 'item'),
            ),
            onTap: () => push(context, LocationDetailScreen(location: l)),
          ),
      ],
    ),
  ],
  if (containers.isNotEmpty) ...[
    const SectionHeader('Containers'),
    GroupCard(
      separatorIndent: 74,
      children: [for (final c in containers) containerRow(context, store, c)],
    ),
  ],
  if (items.isNotEmpty) ...[
    const SectionHeader('Items'),
    GroupCard(
      separatorIndent: 74,
      children: [for (final i in items) itemRow(context, store, i)],
    ),
  ],
  if (locations.isEmpty && containers.isEmpty && items.isEmpty)
    const EmptyState(
      icon: CupertinoIcons.tray,
      title: 'Empty',
      message: 'Nothing is stored here yet.',
    ),
];

/// A house's or location's photos, and the row that adds one.
List<Widget> _placePhotos(
  InventoryStore store,
  List<Photo> photos,
  Future<void> Function(File file) add,
) => [
  if (photos.isNotEmpty) ...[
    GroupCard(
      children: [PhotoStrip(store: store, photos: photos)],
    ),
    const SizedBox(height: 12),
  ],
  GroupCard(
    children: [
      ListRow(
        title: 'Add Photo',
        leading: const RowIcon(CupertinoIcons.photo),
        trailing: const SizedBox(),
        onTap: () async {
          final file = await pickImage();
          if (file != null) await add(file);
        },
      ),
    ],
  ),
  const SizedBox(height: 22),
];

/// The "View All Items & Containers" row that opens a full-screen bubble grid.
Widget _viewAllRow(
  BuildContext context,
  String title,
  List<Item> items,
  List<StorageContainer> containers,
) {
  if (items.isEmpty && containers.isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: 22),
    child: GroupCard(
      separatorIndent: 58,
      children: [
        ListRow(
          title: 'View All Items & Containers',
          leading: const RowIcon(CupertinoIcons.circle_grid_hex),
          trailing: const SizedBox(),
          onTap: () => Navigator.of(context, rootNavigator: true).push(
            MaterialPageRoute(
              fullscreenDialog: true,
              builder: (_) => BubbleGridScreen(
                title: title,
                items: items,
                containers: containers,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Full-screen honeycomb of everything inside a house, location, or container.
class BubbleGridScreen extends StatelessWidget {
  const BubbleGridScreen({
    super.key,
    required this.title,
    required this.items,
    required this.containers,
  });

  final String title;
  final List<Item> items;
  final List<StorageContainer> containers;

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    // Leave out anything deleted while this screen is open
    final liveItems = items.where(store.items.contains);
    final liveContainers = containers.where(store.containers.contains);
    return BaselitPage(
      title: title,
      largeTitle: false,
      background: context.colors.plainBackground,
      showBack: false,
      leading: [
        RoundButton(
          icon: CupertinoIcons.xmark,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      actions: const [SizedBox(width: Sizes.roundButton)],
      fill: SafeArea(
        top: false,
        child: BubbleGrid(
          store: store,
          entries: bubbleEntries(
            store,
            items: liveItems,
            containers: liveContainers,
            openItem: (item) => push(context, ItemDetailScreen(item: item)),
            openContainer: (c) =>
                push(context, ContainerDetailScreen(container: c)),
          ),
        ),
      ),
    );
  }
}

Widget _notes(BuildContext context, String? notes) =>
    (notes == null || notes.isEmpty)
    ? const SizedBox.shrink()
    : Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader('Notes'),
          GroupCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(notes, style: TextStyles.body(context)),
                ),
              ),
            ],
          ),
        ],
      );

/// "2 containers and 5 items", leaving out zeros; null when all are zero.
String? _holding(List<(int, String)> counts) {
  final parts = [
    for (final (n, word) in counts)
      if (n > 0) plural(n, word),
  ];
  if (parts.isEmpty) return null;
  if (parts.length == 1) return parts.single;
  return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
}

/// The Edit and Delete rows at the bottom of a place's page.
List<Widget> _editDeleteRows(
  BuildContext context, {
  required String kind,
  required Object place,
  required Future<void> Function() delete,
}) => [
  const SizedBox(height: 22),
  GroupCard(
    separatorIndent: 58,
    children: [
      ListRow(
        title: 'Edit $kind',
        leading: const RowIcon(CupertinoIcons.pencil),
        trailing: const SizedBox(),
        onTap: () => push(context, EditPlaceScreen(place: place)),
      ),
      ListRow(
        title: 'Delete $kind',
        destructive: true,
        leading: const RowIcon(CupertinoIcons.trash),
        onTap: delete,
      ),
    ],
  ),
];

Future<void> _deleteHouse(
  BuildContext context,
  InventoryStore store,
  House house,
) async {
  final locations = store.locations
      .where((l) => store.locationHouse(l)?.exportID == house.exportID)
      .length;
  final withContents = await askDeletePlace(
    context,
    name: house.name,
    contents: _holding([
      (store.containersWithinHouse(house).length, 'container'),
      (store.itemsWithinHouse(house).length, 'item'),
    ]),
    keepTo: 'Unassigned',
    note: locations == 0
        ? null
        : 'Its ${plural(locations, 'location')} will be deleted either way.',
  );
  if (withContents == null) return;
  await store.deleteHouse(house, withContents: withContents);
  if (context.mounted) Navigator.of(context).pop();
}

Future<void> _deleteLocation(
  BuildContext context,
  InventoryStore store,
  Location location,
) async {
  final parent = store.location(location.parentLocationID);
  final within = store.locationsWithinLocation(location).length;
  final withContents = await askDeletePlace(
    context,
    name: location.name,
    contents: _holding([
      (within, 'sub-location'),
      (store.containersWithinLocation(location).length, 'container'),
      (store.itemsWithinLocation(location).length, 'item'),
    ]),
    keepTo: parent?.name ?? store.locationHouse(location)?.name ?? 'Unassigned',
  );
  if (withContents == null) return;
  await store.deleteLocation(location, withContents: withContents);
  if (context.mounted) Navigator.of(context).pop();
}

Future<void> _deleteContainer(
  BuildContext context,
  InventoryStore store,
  StorageContainer container,
) async {
  final withContents = await askDeletePlace(
    context,
    name: container.name,
    contents: _holding([
      (store.containersWithinContainer(container).length, 'container'),
      (store.itemsWithinContainer(container).length, 'item'),
    ]),
    keepTo:
        (store.placeNames()[InventoryStore.containerPlace(container)] ??
                'Unassigned')
            .split(' › ')
            .last,
  );
  if (withContents == null) return;
  await store.deleteContainer(container, withContents: withContents);
  if (context.mounted) Navigator.of(context).pop();
}

class UnassignedScreen extends StatelessWidget {
  const UnassignedScreen({super.key});

  @override
  Widget build(BuildContext context) => SelectablePage(
    selectable: (store) =>
        (items: store.unassignedItems, containers: store.unassignedContainers),
    builder: (context, selectButton) {
      final store = StoreScope.of(context);
      return BaselitPage(
        title: 'Unassigned',
        largeTitle: false,
        actions: [
          ...selectButton,
          const AddButton(place: ''),
        ],
        children: _contents(
          context,
          store,
          containers: store.unassignedContainers,
          items: store.unassignedItems,
        ),
      );
    },
  );
}

/// The plus button: a menu of what can be added where you are. A location
/// offers sub-locations first; the Places tab offers houses first.
class AddButton extends StatelessWidget {
  const AddButton({
    super.key,
    this.place,
    this.house,
    this.location,
    this.addsHouse = false,
  });

  /// Where new containers and items go ('' is Unassigned). Null asks: a
  /// container with the place picker, an item in its form.
  final String? place;

  /// Offers a new house.
  final bool addsHouse;

  /// Set to offer new locations in this house (under [location], if set).
  final House? house;
  final Location? location;

  Future<void> _add(BuildContext context, String kind) async {
    final store = StoreScope.of(context);
    switch (kind) {
      case 'house':
        final name = await askForName(context, 'New House', 'House name');
        if (name != null) await store.addHouse(name);
      case 'location':
        final name = await askForName(
          context,
          location == null ? 'New Location' : 'New Sub-location',
          location == null ? 'Location name' : 'Sub-location name',
        );
        if (name != null) {
          await store.addLocation(name, house!, parent: location);
        }
      case 'container':
        final name = await askForName(
          context,
          'New Container',
          'Container name',
        );
        if (name == null || !context.mounted) return;
        final where =
            place ??
            await pickPlace(context, store, title: 'Where should $name go?');
        if (where != null) await store.addContainer(name, where);
      case 'item':
        push(context, ItemFormScreen(place: place ?? ''));
    }
  }

  PopupMenuItem<String> _option(String value, IconData icon, String label) =>
      PopupMenuItem(
        value: value,
        child: Row(
          children: [RowIcon(icon), const SizedBox(width: 10), Text(label)],
        ),
      );

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: 'Add',
    position: PopupMenuPosition.under,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    color: context.colors.card,
    onSelected: (kind) => _add(context, kind),
    itemBuilder: (_) => [
      if (addsHouse) _option('house', CupertinoIcons.house, 'House'),
      if (house != null)
        _option(
          'location',
          CupertinoIcons.map_pin,
          location == null ? 'Location' : 'Sub-location',
        ),
      _option('container', CupertinoIcons.archivebox, 'Container'),
      _option('item', CupertinoIcons.cube_box, 'Item'),
    ],
    child: IgnorePointer(
      child: RoundButton(icon: CupertinoIcons.plus, onPressed: () {}),
    ),
  );
}

class HouseDetailScreen extends StatelessWidget {
  const HouseDetailScreen({super.key, required this.house});
  final House house;

  @override
  Widget build(BuildContext context) => SelectablePage(
    selectable: (store) => (
      items: store.itemsInHouse(house),
      containers: store.containersInHouse(house),
    ),
    builder: _build,
  );

  Widget _build(BuildContext context, List<Widget> selectButton) {
    final store = StoreScope.of(context);
    return BaselitPage(
      title: house.name,
      actions: [
        ...selectButton,
        AddButton(place: 'h:${house.exportID}', house: house),
      ],
      children: [
        ..._placePhotos(
          store,
          store.photosFor(houseID: house.exportID),
          (file) => store.addPhoto(file, houseID: house.exportID),
        ),
        if (house.address?.isNotEmpty ?? false)
          GroupCard(children: [ValueRow('Address', house.address!)]),
        _notes(context, house.notes),
        _viewAllRow(
          context,
          house.name,
          store.itemsWithinHouse(house),
          store.containersWithinHouse(house),
        ),
        ..._contents(
          context,
          store,
          locations: store.topLocations(house),
          containers: store.containersInHouse(house),
          items: store.itemsInHouse(house),
        ),
        ..._editDeleteRows(
          context,
          kind: 'House',
          place: house,
          delete: () => _deleteHouse(context, store, house),
        ),
      ],
    );
  }
}

class LocationDetailScreen extends StatelessWidget {
  const LocationDetailScreen({super.key, required this.location});
  final Location location;

  @override
  Widget build(BuildContext context) => SelectablePage(
    selectable: (store) => (
      items: store.itemsInLocation(location),
      containers: store.containersInLocation(location),
    ),
    builder: _build,
  );

  Widget _build(BuildContext context, List<Widget> selectButton) {
    final store = StoreScope.of(context);
    return BaselitPage(
      title: location.name,
      actions: [
        ...selectButton,
        AddButton(
          place: 'l:${location.exportID}',
          house: store.locationHouse(location),
          location: location,
        ),
      ],
      header: Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 4),
        child: Breadcrumb(store.locationPath(location)),
      ),
      children: [
        ..._placePhotos(
          store,
          store.photosFor(locationID: location.exportID),
          (file) => store.addPhoto(file, locationID: location.exportID),
        ),
        _notes(context, location.notes),
        _viewAllRow(
          context,
          location.name,
          store.itemsWithinLocation(location),
          store.containersWithinLocation(location),
        ),
        ..._contents(
          context,
          store,
          locations: store.subLocations(location),
          containers: store.containersInLocation(location),
          items: store.itemsInLocation(location),
        ),
        ..._editDeleteRows(
          context,
          kind: 'Location',
          place: location,
          delete: () => _deleteLocation(context, store, location),
        ),
      ],
    );
  }
}

class ContainerDetailScreen extends StatelessWidget {
  const ContainerDetailScreen({super.key, required this.container});
  final StorageContainer container;

  @override
  Widget build(BuildContext context) => SelectablePage(
    selectable: (store) => (
      items: store.itemsInContainer(container),
      containers: store.subContainers(container),
    ),
    builder: _build,
  );

  /// Moves this container, and everything in it, to another house,
  /// location, or container.
  Future<void> _moveContainer(
    BuildContext context,
    InventoryStore store,
  ) async {
    final place = await pickPlace(
      context,
      store,
      title: 'Move ${container.name} to',
      moving: [container],
      current: InventoryStore.containerPlace(container),
    );
    if (place == null) return;
    await store.moveAll(place, containers: [container]);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Moved to ${store.placeNames()[place] ?? 'Unassigned'}.'),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(20, 0, 20, 100),
      ),
    );
  }

  Widget _build(BuildContext context, List<Widget> selectButton) {
    final store = StoreScope.of(context);
    final photos = store.photosFor(containerID: container.exportID);
    return BaselitPage(
      title: container.name,
      actions: [
        ...selectButton,
        AddButton(place: 'c:${container.exportID}'),
      ],
      children: [
        if (photos.isNotEmpty)
          GroupCard(
            children: [PhotoStrip(store: store, photos: photos)],
          ),
        const SizedBox(height: 12),
        GroupCard(
          children: [
            ValueRow('ID', container.identifier, monospaced: true),
            if (container.lastLabelPrintedAt case final printed?)
              ValueRow('Label Printed', shortDate(printed)),
            if (container.containerType?.isNotEmpty ?? false)
              ValueRow('Type', container.containerType!),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Breadcrumb(store.containerPath(container)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        GroupCard(
          separatorIndent: 58,
          children: [
            ListRow(
              title: 'Move Container',
              leading: const RowIcon(CupertinoIcons.arrow_right_arrow_left),
              trailing: const SizedBox(),
              onTap: () => _moveContainer(context, store),
            ),
            ...labelRows(context, store, container),
          ],
        ),
        _notes(context, container.notes),
        _viewAllRow(
          context,
          container.name,
          store.itemsWithinContainer(container),
          store.containersWithinContainer(container),
        ),
        ..._contents(
          context,
          store,
          containers: store.subContainers(container),
          items: store.itemsInContainer(container),
        ),
        ..._editDeleteRows(
          context,
          kind: 'Container',
          place: container,
          delete: () => _deleteContainer(context, store, container),
        ),
      ],
    );
  }
}

class ItemDetailScreen extends StatelessWidget {
  const ItemDetailScreen({super.key, required this.item});
  final Item item;

  Future<void> _moveItem(BuildContext context, InventoryStore store) async {
    final place = await pickPlace(
      context,
      store,
      title: 'Move ${item.name} to',
      current: InventoryStore.itemPlace(item),
    );
    if (place == null) return;
    await store.moveAll(place, items: [item]);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Moved to ${store.placeNames()[place] ?? 'Unassigned'}.'),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(20, 0, 20, 100),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final colors = context.colors;
    final photos = store.photosFor(itemID: item.exportID);
    final homes = store.homesForItem(item);
    final details = [
      if (item.itemDescription?.isNotEmpty ?? false)
        ValueRow('Description', item.itemDescription!),
      if (item.quantity > 1) ValueRow('Quantity', '${item.quantity}'),
      if (item.brand?.isNotEmpty ?? false) ValueRow('Brand', item.brand!),
      if (item.model?.isNotEmpty ?? false) ValueRow('Model', item.model!),
      if (item.condition?.isNotEmpty ?? false)
        ValueRow('Condition', item.condition!),
    ];

    return BaselitPage(
      title: item.name,
      largeTitle: false,
      actions: [
        RoundButton(
          icon: CupertinoIcons.pencil,
          label: 'Edit',
          onPressed: () => push(context, ItemFormScreen(item: item)),
        ),
      ],
      children: [
        GroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(item.name, style: TextStyles.title(context)),
              ),
            ),
          ],
        ),
        if (photos.isNotEmpty) ...[
          const SectionHeader('Photos'),
          GroupCard(
            children: [PhotoStrip(store: store, photos: photos)],
          ),
        ],
        const SizedBox(height: 22),
        GroupCard(
          children: [
            ValueRow('ID', item.identifier, monospaced: true),
            if (item.lastLabelPrintedAt case final printed?)
              ValueRow('Label Printed', shortDate(printed)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Breadcrumb(store.itemPath(item)),
              ),
            ),
          ],
        ),
        if (details.isNotEmpty) ...[
          const SectionHeader('Details'),
          GroupCard(children: details),
        ],
        _notes(context, item.notes),
        const SectionHeader('Stored In'),
        GroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  store.itemPath(item).join(' › '),
                  style: TextStyles.subheadline(context),
                ),
              ),
            ),
          ],
        ),
        const SectionHeader('Belongs'),
        GroupCard(
          separatorIndent: 58,
          children: [
            for (final home in homes)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Breadcrumb(store.homePath(home)),
                ),
              ),
            if (store.itemHouse(item) != null)
              store.isAtHome(item)
                  ? ListRow(
                      title: 'Current location is home',
                      muted: true,
                      leading: RowIcon(
                        CupertinoIcons.checkmark_alt_circle_fill,
                        color: colors.secondaryLabel,
                      ),
                    )
                  : ListRow(
                      title: 'Set Current Location as Home',
                      leading: const RowIcon(CupertinoIcons.house_fill),
                      trailing: const SizedBox(),
                      onTap: () => store.setCurrentSpotAsHome(item),
                    ),
            if (homes.isEmpty && store.itemHouse(item) == null)
              ListRow(title: 'Not assigned to a house yet', muted: true),
          ],
        ),
        const SizedBox(height: 22),
        GroupCard(
          separatorIndent: 58,
          children: [
            ListRow(
              title: 'Edit Item',
              leading: const RowIcon(CupertinoIcons.pencil),
              trailing: const SizedBox(),
              onTap: () => push(context, ItemFormScreen(item: item)),
            ),
            ListRow(
              title: 'Move Item',
              leading: const RowIcon(CupertinoIcons.arrow_right_arrow_left),
              trailing: const SizedBox(),
              onTap: () => _moveItem(context, store),
            ),
            ...labelRows(context, store, item),
            ListRow(
              title: 'Delete Item',
              destructive: true,
              leading: const RowIcon(CupertinoIcons.trash),
              onTap: () async {
                if (await confirmDelete(context, item.name)) {
                  await store.deleteItem(item);
                  if (context.mounted) Navigator.of(context).pop();
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}
