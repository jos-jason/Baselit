// Item form, small dialogs, and the Settings screen with backup import and export.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'labels.dart';
import 'models.dart';
import 'place_picker.dart';
import 'store.dart';
import 'sync.dart';
import 'sync_settings.dart';
import 'theme.dart';
import 'widgets.dart';

/// Asks for an image file, or returns null if the user cancels.
Future<File?> pickImage() async {
  final file = await openFile(
    acceptedTypeGroups: [
      const XTypeGroup(
        label: 'Images',
        extensions: ['jpg', 'jpeg', 'png', 'heic', 'webp'],
        uniformTypeIdentifiers: ['public.image'],
      ),
    ],
  );
  return file == null ? null : File(file.path);
}

Future<String?> askForName(
  BuildContext context,
  String title,
  String hint,
) async {
  final controller = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title, style: TextStyles.headline(context)),
      content: Container(
        decoration: BoxDecoration(
          color: context.colors.fill,
          borderRadius: BorderRadius.circular(12),
        ),
        child: FieldRow(controller: controller, hint: hint, autofocus: true),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: const Text('Add'),
        ),
      ],
    ),
  );
  return (name == null || name.isEmpty) ? null : name;
}

Future<bool> confirmDelete(BuildContext context, String name) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $name?', style: TextStyles.headline(context)),
        content: const Text('This will permanently delete this item.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Delete',
              style: TextStyle(color: context.colors.destructive),
            ),
          ),
        ],
      ),
    ) ??
    false;

/// Adds or edits an item. Its place is picked level by level (house,
/// location, container), or found with a search across every level.
class ItemFormScreen extends StatefulWidget {
  const ItemFormScreen({super.key, this.item, this.place = ''});
  final Item? item;

  /// Where a new item starts out, as a place key.
  final String place;

  @override
  State<ItemFormScreen> createState() => _ItemFormScreenState();
}

class _ItemFormScreenState extends State<ItemFormScreen> {
  late final _name = TextEditingController(text: widget.item?.name);
  late final _description = TextEditingController(
    text: widget.item?.itemDescription,
  );
  late final _quantity = TextEditingController(
    text: '${widget.item?.quantity ?? 1}',
  );
  late final _brand = TextEditingController(text: widget.item?.brand);
  late final _model = TextEditingController(text: widget.item?.model);
  late final _condition = TextEditingController(text: widget.item?.condition);
  late final _notes = TextEditingController(text: widget.item?.notes);
  late String _place = widget.item == null
      ? widget.place
      : _placeKey(widget.item);

  static String _placeKey(Item? item) {
    if (item?.containerID != null) return 'c:${item!.containerID}';
    if (item?.locationID != null) return 'l:${item!.locationID}';
    if (item?.houseID != null) return 'h:${item!.houseID}';
    return '';
  }

  String? _text(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save(InventoryStore store) async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final item = widget.item ?? Item(name: name);
    item
      ..name = name
      ..itemDescription = _text(_description)
      ..quantity = int.tryParse(_quantity.text) ?? 1
      ..brand = _text(_brand)
      ..model = _text(_model)
      ..condition = _text(_condition)
      ..notes = _text(_notes)
      ..houseID = _place.startsWith('h:') ? _place.substring(2) : null
      ..locationID = _place.startsWith('l:') ? _place.substring(2) : null
      ..containerID = _place.startsWith('c:') ? _place.substring(2) : null;
    await store.saveItem(item);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _addPhoto(InventoryStore store) async {
    final file = await pickImage();
    if (file != null) {
      await store.addPhoto(file, itemID: widget.item!.exportID);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final colors = context.colors;
    final places = store.placeNames();
    if (!places.containsKey(_place)) _place = '';
    final id = _place.isEmpty ? '' : _place.substring(2);
    final path = switch (_place.isEmpty ? '' : _place[0]) {
      'h' => [store.house(id)!.name],
      'l' => store.locationPath(store.location(id)!),
      'c' => store.containerPath(store.container(id)!),
      _ => const ['Unassigned'],
    };

    return BaselitPage(
      title: widget.item == null ? 'New Item' : 'Edit Item',
      largeTitle: false,
      actions: [
        RoundButton(
          icon: CupertinoIcons.checkmark,
          label: 'Save',
          onPressed: () => _save(store),
        ),
      ],
      children: [
        GroupCard(
          children: [
            FieldRow(
              controller: _name,
              hint: 'Name',
              autofocus: widget.item == null,
            ),
          ],
        ),
        const SectionHeader('Stored In'),
        GroupCard(
          children: [
            ListRow(
              title: path.last,
              leading: PlaceTile(
                store,
                _place,
                icon: _place.startsWith('c:')
                    ? CupertinoIcons.archivebox
                    : _place.startsWith('l:')
                    ? CupertinoIcons.map_pin
                    : _place.startsWith('h:')
                    ? CupertinoIcons.house
                    : CupertinoIcons.question_square,
              ),
              subtitle: path.length > 1
                  ? Breadcrumb(path.sublist(0, path.length - 1))
                  : null,
              trailing: Icon(
                CupertinoIcons.chevron_up_chevron_down,
                size: 16,
                color: colors.secondaryLabel,
              ),
              onTap: () async {
                final place = await pickPlace(
                  context,
                  store,
                  title:
                      'Store ${_name.text.trim().isEmpty ? 'item' : _name.text.trim()} in',
                  current: _place,
                );
                if (place != null) setState(() => _place = place);
              },
            ),
          ],
        ),
        const SectionHeader('Details'),
        GroupCard(
          children: [
            FieldRow(controller: _description, hint: 'Description'),
            FieldRow(controller: _quantity, hint: 'Quantity', number: true),
            FieldRow(controller: _brand, hint: 'Brand'),
            FieldRow(controller: _model, hint: 'Model'),
            FieldRow(controller: _condition, hint: 'Condition'),
          ],
        ),
        const SectionHeader('Notes'),
        GroupCard(
          children: [
            FieldRow(
              controller: _notes,
              hint: 'Keywords and notes',
              multiline: true,
            ),
          ],
        ),
        if (widget.item != null) ...[
          const SizedBox(height: 22),
          GroupCard(
            children: [
              ListRow(
                title: 'Add Photo',
                leading: const RowIcon(CupertinoIcons.photo),
                trailing: const SizedBox(),
                onTap: () => _addPhoto(store),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Asks how to delete a place. Returns null to cancel, false to keep what
/// is inside (it goes [keepTo]), and true to delete everything inside too.
/// [contents] says what is inside, or is null when nothing would be kept.
/// [note] adds what goes no matter what, like a house's locations.
Future<bool?> askDeletePlace(
  BuildContext context, {
  required String name,
  String? contents,
  String keepTo = '',
  String? note,
}) => showDialog<bool>(
  context: context,
  builder: (context) {
    final destructive = TextStyle(color: context.colors.destructive);
    return AlertDialog(
      title: Text('Delete $name?', style: TextStyles.headline(context)),
      content: Text(
        [
          if (contents != null) 'It holds $contents.',
          ?note,
          if (contents == null && note == null) 'This can\'t be undone.',
        ].join(' '),
      ),
      actionsOverflowDirection: VerticalDirection.down,
      actions: [
        if (contents != null) ...[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Move contents to $keepTo, then delete'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Delete it and everything in it', style: destructive),
          ),
        ] else
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Delete', style: destructive),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  },
);

/// Edits a house (name, address, notes), location (name, notes) or
/// container (name, type, notes).
class EditPlaceScreen extends StatefulWidget {
  const EditPlaceScreen({super.key, required this.place});

  /// A House, Location or StorageContainer.
  final Object place;

  @override
  State<EditPlaceScreen> createState() => _EditPlaceScreenState();
}

class _EditPlaceScreenState extends State<EditPlaceScreen> {
  late final Object _place = widget.place;
  late final _name = TextEditingController(
    text: switch (_place) {
      House h => h.name,
      Location l => l.name,
      StorageContainer c => c.name,
      _ => '',
    },
  );
  late final _notes = TextEditingController(
    text: switch (_place) {
      House h => h.notes,
      Location l => l.notes,
      StorageContainer c => c.notes,
      _ => null,
    },
  );
  late final _address = TextEditingController(
    text: _place is House ? (_place as House).address : null,
  );
  late final _type = TextEditingController(
    text: _place is StorageContainer
        ? (_place as StorageContainer).containerType
        : null,
  );

  @override
  void dispose() {
    for (final c in [_name, _notes, _address, _type]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _kind => switch (_place) {
    House _ => 'House',
    Location _ => 'Location',
    _ => 'Container',
  };

  Future<void> _save(InventoryStore store) async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    switch (_place) {
      case House h:
        await store.editHouse(
          h,
          name: name,
          address: _address.text,
          notes: _notes.text,
        );
      case Location l:
        await store.editLocation(l, name: name, notes: _notes.text);
      case StorageContainer c:
        await store.editContainer(
          c,
          name: name,
          type: _type.text,
          notes: _notes.text,
        );
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    return BaselitPage(
      title: 'Edit $_kind',
      largeTitle: false,
      actions: [
        RoundButton(
          icon: CupertinoIcons.checkmark,
          label: 'Save',
          onPressed: () => _save(store),
        ),
      ],
      children: [
        GroupCard(
          children: [
            FieldRow(controller: _name, hint: '$_kind name'),
            if (_place is House)
              FieldRow(controller: _address, hint: 'Address'),
            if (_place is StorageContainer)
              FieldRow(
                controller: _type,
                hint: 'Type (e.g. Box, Shelf, Drawer)',
              ),
          ],
        ),
        const SectionHeader('Notes'),
        GroupCard(
          children: [
            FieldRow(controller: _notes, hint: 'Notes', multiline: true),
          ],
        ),
      ],
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;

  void _say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  /// Imports a backup .zip or its JSON file, or with [folder] an unzipped backup folder.
  Future<void> _import(InventoryStore store, {bool folder = false}) async {
    final path = folder
        ? await getDirectoryPath(confirmButtonText: 'Import')
        : (await openFile(
            acceptedTypeGroups: [
              const XTypeGroup(
                label: 'Baselit Backup',
                extensions: ['zip', 'json'],
                uniformTypeIdentifiers: ['public.zip-archive', 'public.json'],
              ),
            ],
          ))?.path;
    if (path == null || !mounted) return;
    // true = merge, false = replace everything, null = cancel
    final merge = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Import backup', style: TextStyles.headline(context)),
        content: const Text(
          'Merge adds what this device doesn\'t have yet and keeps everything '
          'else. Replace everything deletes all houses, items, and photos on '
          'this device first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Replace everything'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Merge'),
          ),
        ],
      ),
    );
    if (merge == null) return;
    setState(() => _busy = true);
    try {
      _say('Imported ${await store.importBackup(path, merge: merge)}.');
    } catch (error) {
      _say('Import failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export(InventoryStore store) async {
    final now = DateTime.now();
    final stamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final location = await getSaveLocation(
      suggestedName: 'Baselit Backup $stamp.zip',
      acceptedTypeGroups: [
        const XTypeGroup(label: 'Zip', extensions: ['zip']),
      ],
    );
    if (location == null) return;
    setState(() => _busy = true);
    try {
      await store.exportBackup(location.path);
      _say('Backup saved.');
    } catch (error) {
      _say('Export failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final sync = SyncScope.of(context);
    return BaselitPage(
      title: 'Settings',
      largeTitle: false,
      children: [
        const SectionHeader('Sync'),
        GroupCard(
          children: [
            ListRow(
              title: 'NAS Sync',
              leading: const RowIcon(CupertinoIcons.arrow_2_circlepath),
              subtitle: Text(
                syncStatus(sync),
                style: TextStyles.caption(context),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SyncSettingsScreen()),
              ),
            ),
          ],
        ),
        const SectionHeader('Labels'),
        GroupCard(
          separatorIndent: 58,
          children: [
            ListRow(
              title: 'Print Labels',
              leading: const RowIcon(CupertinoIcons.qrcode),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const LabelListScreen()),
              ),
            ),
            ListRow(
              title: 'Print Queue',
              leading: const RowIcon(CupertinoIcons.printer),
              subtitle: Text(
                store.printQueue.isEmpty
                    ? 'Empty'
                    : plural(store.printQueue.length, 'label'),
                style: TextStyles.caption(context),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const LabelListScreen(queue: true),
                ),
              ),
            ),
          ],
        ),
        const SectionHeader('Backup'),
        GroupCard(
          separatorIndent: 58,
          children: [
            ListRow(
              title: 'Import Backup',
              leading: const RowIcon(CupertinoIcons.square_arrow_down),
              trailing: const SizedBox(),
              onTap: _busy ? null : () => _import(store),
            ),
            ListRow(
              title: 'Import Backup Folder',
              leading: const RowIcon(CupertinoIcons.folder),
              trailing: const SizedBox(),
              onTap: _busy ? null : () => _import(store, folder: true),
            ),
            ListRow(
              title: 'Export Backup',
              leading: const RowIcon(CupertinoIcons.square_arrow_up),
              trailing: const SizedBox(),
              onTap: _busy ? null : () => _export(store),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'Backups use the same .zip format as Baselit on iPhone, so you can move your '
            'inventory between devices by exporting on one and importing on the other. '
            'If the backup was unzipped into a folder, use Import Backup Folder.',
            style: TextStyles.caption(context),
          ),
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        const SectionHeader('On This Device'),
        GroupCard(
          children: [
            ValueRow('Houses', '${store.houses.length}'),
            ValueRow('Containers', '${store.containers.length}'),
            ValueRow('Items', '${store.items.length}'),
            ValueRow('Photos', '${store.photos.length}'),
          ],
        ),
      ],
    );
  }
}
