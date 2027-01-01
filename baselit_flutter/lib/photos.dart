// Photos of an item, container, house or location: taking or choosing them,
// looking at them full screen, putting them in order, and deleting them.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

enum PhotoSource { camera, library, files }

/// Gets photos from [source]; empty if the user cancels. Tests replace it.
@visibleForTesting
Future<List<File>> Function(PhotoSource source) photosFrom = _photosFrom;

const _photoChannel = MethodChannel('baselit/photos');

Future<List<File>> _photosFrom(PhotoSource source) async {
  if (source == PhotoSource.files) {
    final files = await openFiles(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Images',
          extensions: ['jpg', 'jpeg', 'png', 'heic', 'webp'],
          uniformTypeIdentifiers: ['public.image'],
        ),
      ],
    );
    return [for (final f in files) File(f.path)];
  }
  if (source == PhotoSource.library) {
    // Opens Android's own photo library, even on phones whose maker put a
    // file picker in front of it. Null means this phone has none.
    final paths = await _photoChannel.invokeListMethod<String>('pickPhotos');
    if (paths != null) return [for (final path in paths) File(path)];
  }
  // Without this, Android shows its file chooser instead of the photo library.
  final platform = ImagePickerPlatform.instance;
  if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
  // The same size and quality the iPhone app saves.
  final picker = ImagePicker();
  if (source == PhotoSource.camera) {
    final photo = await picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 70,
    );
    return [if (photo != null) File(photo.path)];
  }
  final photos = await picker.pickMultiImage(
    maxWidth: 1200,
    maxHeight: 1200,
    imageQuality: 70,
  );
  return [for (final p in photos) File(p.path)];
}

/// Asks where photos should come from (phones only; computers go straight to
/// their file chooser) and gets them.
Future<List<File>> pickPhotos(BuildContext context) async {
  var source = PhotoSource.files;
  if (defaultTargetPlatform == TargetPlatform.android) {
    final chosen = await showModalBottomSheet<PhotoSource>(
      context: context,
      useRootNavigator: true,
      backgroundColor: context.colors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.card)),
      ),
      builder: (context) {
        ListRow option(PhotoSource source, IconData icon, String title) =>
            ListRow(
              title: title,
              leading: RowIcon(icon),
              trailing: const SizedBox(),
              onTap: () => Navigator.pop(context, source),
            );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GroupCard(
                  separatorIndent: 58,
                  children: [
                    option(
                      PhotoSource.camera,
                      CupertinoIcons.camera,
                      'Take Photo',
                    ),
                    option(
                      PhotoSource.library,
                      CupertinoIcons.photo_on_rectangle,
                      'Choose from Library',
                    ),
                    option(
                      PhotoSource.files,
                      CupertinoIcons.folder,
                      'Choose from Files',
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen == null) return [];
    source = chosen;
  }
  try {
    return await photosFrom(source);
  } on PlatformException catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error.code == 'camera_access_denied'
                ? 'Baselit isn\'t allowed to use the camera. You can allow it '
                      'in the phone\'s Settings, under Apps.'
                : 'Couldn\'t get the photo: ${error.message ?? error.code}',
          ),
        ),
      );
    }
    return [];
  }
}

Future<bool> _confirmDeletePhoto(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete this photo?', style: TextStyles.headline(context)),
        content: const Text('This can\'t be undone.'),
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

/// The photos saved for one item, container, house or location.
class PhotosCard extends StatelessWidget {
  const PhotosCard({
    super.key,
    required this.store,
    this.itemID,
    this.containerID,
    this.houseID,
    this.locationID,
  });

  final InventoryStore store;
  final String? itemID, containerID, houseID, locationID;

  @override
  Widget build(BuildContext context) {
    final photos = store.photosFor(
      itemID: itemID,
      containerID: containerID,
      houseID: houseID,
      locationID: locationID,
    );
    return PhotoEditor(
      files: [for (final p in photos) store.photoFile(p)],
      onAdd: (files) => store.addPhotos(
        files,
        itemID: itemID,
        containerID: containerID,
        houseID: houseID,
        locationID: locationID,
      ),
      onDelete: (index) => store.deletePhoto(photos[index]),
      onMove: (from, to) {
        final order = <Photo>[...photos];
        order.insert(to, order.removeAt(from));
        return store.orderPhotos(order);
      },
    );
  }
}

/// A strip of photos with a row to add more. Tap one to see it full screen,
/// hold and drag to move it, or tap Edit to delete.
class PhotoEditor extends StatefulWidget {
  const PhotoEditor({
    super.key,
    required this.files,
    required this.onAdd,
    required this.onDelete,
    required this.onMove,
  });

  final List<File> files;
  final Future<void> Function(List<File> files) onAdd;
  final Future<void> Function(int index) onDelete;

  /// Moves the photo at `from` so that it ends up at `to`.
  final Future<void> Function(int from, int to) onMove;

  @override
  State<PhotoEditor> createState() => _PhotoEditorState();
}

class _PhotoEditorState extends State<PhotoEditor> {
  bool _editing = false;
  bool _adding = false;

  /// Lets go of the text field being typed in, so closing a menu or a photo
  /// doesn't bring the keyboard back up.
  void _dropKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

  Future<void> _add() async {
    _dropKeyboard();
    setState(() => _adding = true);
    try {
      final files = await pickPhotos(context);
      if (files.isNotEmpty) await widget.onAdd(files);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _delete(int index) async {
    _dropKeyboard();
    if (await _confirmDeletePhoto(context)) await widget.onDelete(index);
  }

  Widget _photo(int index) {
    final file = widget.files[index];
    // The same file can be picked twice, but keys have to differ.
    final copy = widget.files
        .take(index)
        .where((f) => f.path == file.path)
        .length;
    return ReorderableDelayedDragStartListener(
      key: ValueKey('${file.path}#$copy'),
      index: index,
      enabled: widget.files.length > 1,
      child: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: SizedBox(
          width: 100,
          height: 100,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                bottom: 0,
                child: GestureDetector(
                  onTap: () {
                    _dropKeyboard();
                    Navigator.of(context, rootNavigator: true).push(
                      MaterialPageRoute(
                        fullscreenDialog: true,
                        builder: (_) => PhotoViewer(
                          files: widget.files,
                          initial: index,
                          onDelete: widget.onDelete,
                        ),
                      ),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.tile),
                    child: Image.file(
                      file,
                      width: 90,
                      height: 90,
                      fit: BoxFit.cover,
                      cacheWidth: 270,
                      errorBuilder: (_, _, _) =>
                          const IconTile(icon: CupertinoIcons.photo, size: 90),
                    ),
                  ),
                ),
              ),
              if (_editing)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Tooltip(
                    message: 'Delete photo ${index + 1}',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _delete(index),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 12, bottom: 12),
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            CupertinoIcons.xmark_circle_fill,
                            size: 26,
                            color: context.colors.destructive,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.files;
    if (files.isEmpty) _editing = false;
    return GroupCard(
      children: [
        if (files.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 16, right: 4, top: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        files.length > 1
                            ? 'Hold and drag to rearrange. The first one is the cover.'
                            : '',
                        style: TextStyles.caption(context),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _editing = !_editing),
                      child: Text(_editing ? 'Done' : 'Edit'),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 112,
                child: ReorderableListView.builder(
                  scrollDirection: Axis.horizontal,
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
                  proxyDecorator: (child, _, _) =>
                      Material(color: Colors.transparent, child: child),
                  itemCount: files.length,
                  onReorderItem: (from, to) => widget.onMove(from, to),
                  itemBuilder: (_, index) => _photo(index),
                ),
              ),
            ],
          ),
        ListRow(
          title: _adding ? 'Adding…' : 'Add Photo',
          leading: const RowIcon(CupertinoIcons.camera),
          trailing: const SizedBox(),
          onTap: _adding ? null : _add,
        ),
      ],
    );
  }
}

/// Photos full screen: swipe between them, pinch to zoom.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.files,
    required this.initial,
    required this.onDelete,
  });

  final List<File> files;
  final int initial;
  final Future<void> Function(int index) onDelete;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final _pages = PageController(initialPage: widget.initial);
  final _zoom = TransformationController();
  late int _index = widget.initial;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      // While zoomed in, dragging moves around the photo, not to the next.
      final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (!await _confirmDeletePhoto(context) || !mounted) return;
    Navigator.of(context).pop();
    await widget.onDelete(_index);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      centerTitle: true,
      leading: IconButton(
        tooltip: 'Close',
        icon: const Icon(CupertinoIcons.xmark),
        onPressed: () => Navigator.of(context).pop(),
      ),
      title: widget.files.length > 1
          ? Text(
              '${_index + 1} of ${widget.files.length}',
              style: const TextStyle(color: Colors.white, fontSize: 17),
            )
          : null,
      actions: [
        IconButton(
          tooltip: 'Delete photo',
          icon: const Icon(CupertinoIcons.trash),
          onPressed: _delete,
        ),
      ],
    ),
    body: PageView.builder(
      controller: _pages,
      physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
      itemCount: widget.files.length,
      onPageChanged: (index) => setState(() {
        _index = index;
        _zoom.value = Matrix4.identity();
      }),
      itemBuilder: (_, index) => InteractiveViewer(
        transformationController: index == _index ? _zoom : null,
        maxScale: 5,
        child: Center(
          child: Image.file(
            widget.files[index],
            errorBuilder: (_, _, _) => const Icon(
              CupertinoIcons.photo,
              color: Colors.white54,
              size: 64,
            ),
          ),
        ),
      ),
    ),
  );
}
