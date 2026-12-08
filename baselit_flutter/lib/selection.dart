// Selecting several items and containers in a list and acting on them
// together: move them somewhere, put them in a new container, or delete them.
//
// Tap Select (or hold down on a row) to start. Rows built with `itemRow` and
// `containerRow` then show a check circle and toggle when tapped.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'forms.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

class Selection extends ChangeNotifier {
  bool active = false;
  final items = <String>{};
  final containers = <String>{};

  int get count => items.length + containers.length;

  bool hasItem(Item item) => items.contains(item.exportID);
  bool hasContainer(StorageContainer c) => containers.contains(c.exportID);

  void start() {
    active = true;
    notifyListeners();
  }

  void end() {
    active = false;
    items.clear();
    containers.clear();
    notifyListeners();
  }

  void toggleItem(Item item) {
    active = true;
    if (!items.remove(item.exportID)) items.add(item.exportID);
    notifyListeners();
  }

  void toggleContainer(StorageContainer container) {
    active = true;
    if (!containers.remove(container.exportID)) {
      containers.add(container.exportID);
    }
    notifyListeners();
  }

  void setAll(
    Iterable<Item> items,
    Iterable<StorageContainer> containers, {
    required bool selected,
  }) {
    for (final i in items) {
      selected ? this.items.add(i.exportID) : this.items.remove(i.exportID);
    }
    for (final c in containers) {
      selected
          ? this.containers.add(c.exportID)
          : this.containers.remove(c.exportID);
    }
    notifyListeners();
  }
}

class SelectionScope extends InheritedNotifier<Selection> {
  const SelectionScope({
    super.key,
    required Selection selection,
    required super.child,
  }) : super(notifier: selection);

  /// The selection of the page around [context], if it has one.
  static Selection? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SelectionScope>()?.notifier;
}

/// What a page shows that can be selected, for Select All.
typedef Selectable = ({List<Item> items, List<StorageContainer> containers});

/// A page whose item and container rows can be selected. [builder] gets the
/// Select button to put among the page's actions (empty when there is
/// nothing to select), and must build rows with the context it is given.
class SelectablePage extends StatefulWidget {
  const SelectablePage({
    super.key,
    required this.selectable,
    required this.builder,
  });

  final Selectable Function(InventoryStore store) selectable;
  final Widget Function(BuildContext context, List<Widget> selectButton)
  builder;

  @override
  State<SelectablePage> createState() => _SelectablePageState();
}

class _SelectablePageState extends State<SelectablePage> {
  final _selection = Selection();
  bool _wasActive = false;

  @override
  void initState() {
    super.initState();
    _selection.addListener(_selectionChanged);
  }

  /// Clears a message from the last action, which would cover the bar.
  void _selectionChanged() {
    if (_selection.active && !_wasActive) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    _wasActive = _selection.active;
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final selectable = widget.selectable(store);
    final empty = selectable.items.isEmpty && selectable.containers.isEmpty;
    return SelectionScope(
      selection: _selection,
      child: Builder(
        builder: (context) {
          final active = SelectionScope.maybeOf(context)!.active;
          return Stack(
            children: [
              widget.builder(context, [
                if (!empty || active)
                  RoundButton(
                    icon: CupertinoIcons.checkmark_circle,
                    label: active ? 'Done' : 'Select',
                    onPressed: active ? _selection.end : _selection.start,
                  ),
              ]),
              if (active)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(
                    top: false,
                    child: Center(
                      child: _SelectionBar(
                        store: store,
                        selection: _selection,
                        selectable: selectable,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The check circle at the end of a row while selecting.
class SelectionCheck extends StatelessWidget {
  const SelectionCheck(this.selected, {super.key});
  final bool selected;

  @override
  Widget build(BuildContext context) => Icon(
    selected ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
    size: 24,
    color: selected ? context.colors.label : context.colors.tertiaryLabel,
  );
}

/// Extra room at the bottom of a list so the selection bar doesn't cover it.
const selectionBarSpace = 120.0;

/// Floats above the tab bar while selecting: the count, Select All, and the
/// actions.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.store,
    required this.selection,
    required this.selectable,
  });

  final InventoryStore store;
  final Selection selection;
  final Selectable selectable;

  List<Item> get _items =>
      selection.items.map(store.item).whereType<Item>().toList();
  List<StorageContainer> get _containers => selection.containers
      .map(store.container)
      .whereType<StorageContainer>()
      .toList();

  String _describe(int items, int containers) => [
    if (items > 0) plural(items, 'item'),
    if (containers > 0) plural(containers, 'container'),
  ].join(' and ');

  void _say(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(20, 0, 20, 100),
        ),
      );

  Future<void> _move(BuildContext context) async {
    final items = _items, containers = _containers;
    final place = await pickPlace(
      context,
      store,
      title: 'Move ${_describe(items.length, containers.length)} to',
      moving: containers,
    );
    if (place == null) return;
    final stayed = await store.moveAll(
      place,
      items: items,
      containers: containers,
    );
    if (!context.mounted) return;
    final name = store.placeNames()[place] ?? 'Unassigned';
    _say(
      context,
      stayed == 0
          ? 'Moved to $name.'
          : 'Moved to $name. ${plural(stayed, 'container')} can\'t go inside '
                'itself and stayed where it was.',
    );
    selection.end();
  }

  Future<void> _putInNewContainer(BuildContext context) async {
    final items = _items, containers = _containers;
    final name = await askForName(context, 'New Container', 'Container name');
    if (name == null || !context.mounted) return;
    // The new container goes where the selected things are, or, if they are
    // in different places, wherever you pick.
    final places = {
      ...items.map(InventoryStore.itemPlace),
      ...containers.map(InventoryStore.containerPlace),
    };
    final place = places.length == 1
        ? places.first
        : await pickPlace(context, store, title: 'Where should $name go?');
    if (place == null) return;
    final container = await store.addContainer(name, place);
    final stayed = await store.moveAll(
      'c:${container.exportID}',
      items: items,
      containers: containers,
    );
    if (!context.mounted) return;
    _say(
      context,
      stayed == 0
          ? 'Put ${_describe(items.length, containers.length)} in $name.'
          : 'Made $name. ${plural(stayed, 'container')} can\'t go inside '
                'itself and stayed where it was.',
    );
    selection.end();
  }

  Future<void> _delete(BuildContext context) async {
    final items = _items, containers = _containers;
    final what = _describe(items.length, containers.length);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $what?', style: TextStyles.headline(context)),
        content: Text(
          '${items.length + containers.length == 1 ? 'This permanently deletes it and its photos.' : 'This permanently deletes them and their photos.'}'
          '${containers.isEmpty ? '' : ' Anything else inside a deleted container moves out to where that container was.'}',
        ),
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
    );
    if (confirmed != true) return;
    await store.deleteAll(items: items, containers: containers);
    if (!context.mounted) return;
    _say(context, 'Deleted $what.');
    selection.end();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final allSelected =
        selectable.items.every(selection.hasItem) &&
        selectable.containers.every(selection.hasContainer);
    final none = selection.count == 0;
    Widget action(
      IconData icon,
      String label,
      VoidCallback onTap, {
      bool destructive = false,
    }) {
      final color = none
          ? colors.tertiaryLabel
          : destructive
          ? colors.destructive
          : colors.label;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.tabBar - 4),
          onTap: none ? null : onTap,
          child: SizedBox(
            height: 52,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 22, color: color),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(maxWidth: 420),
      // Sits just above the floating tab bar.
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 88),
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 4),
      decoration: BoxDecoration(
        color: colors.glass,
        borderRadius: BorderRadius.circular(Radii.tabBar - 6),
        border: Border.all(
          color: colors.separator.withValues(alpha: 0.25),
          width: 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    none ? 'Tap to select' : '${selection.count} selected',
                    style: TextStyles.subheadline(context)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: () => selection.setAll(
                    selectable.items,
                    selectable.containers,
                    selected: !allSelected,
                  ),
                  child: Text(allSelected ? 'Deselect All' : 'Select All'),
                ),
              ],
            ),
            Row(
              children: [
                action(
                  CupertinoIcons.arrow_right_arrow_left,
                  'Move',
                  () => _move(context),
                ),
                action(
                  CupertinoIcons.archivebox,
                  'New Container',
                  () => _putInNewContainer(context),
                ),
                action(
                  CupertinoIcons.trash,
                  'Delete',
                  () => _delete(context),
                  destructive: true,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks where to put something: Unassigned, or any house, location, or
/// container, with a search field. Leaves out containers that any of
/// [moving] can't go into (itself, or one inside it). Returns a place key.
Future<String?> pickPlace(
  BuildContext context,
  InventoryStore store, {
  required String title,
  List<StorageContainer> moving = const [],
}) => showModalBottomSheet<String>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: context.colors.background,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.card)),
  ),
  builder: (_) => _PlacePicker(store: store, title: title, moving: moving),
);

class _PlacePicker extends StatefulWidget {
  const _PlacePicker({
    required this.store,
    required this.title,
    required this.moving,
  });

  final InventoryStore store;
  final String title;
  final List<StorageContainer> moving;

  @override
  State<_PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<_PlacePicker> {
  final _query = TextEditingController();

  late final List<({String key, IconData icon, List<String> path})> _places =
      () {
        final store = widget.store;
        final places = [
          for (final h in store.houses)
            (
              key: 'h:${h.exportID}',
              icon: CupertinoIcons.house,
              path: [h.name],
            ),
          for (final l in store.locations)
            (
              key: 'l:${l.exportID}',
              icon: CupertinoIcons.map_pin,
              path: store.locationPath(l),
            ),
          for (final c in store.containers)
            if (widget.moving.every(
              (m) => store.canHoldContainer('c:${c.exportID}', m),
            ))
              (
                key: 'c:${c.exportID}',
                icon: CupertinoIcons.archivebox,
                path: store.containerPath(c),
              ),
        ];
        String sortKey(List<String> path) => path.join(' › ').toLowerCase();
        places.sort((a, b) => sortKey(a.path).compareTo(sortKey(b.path)));
        return [
          (
            key: '',
            icon: CupertinoIcons.question_square,
            path: const ['Unassigned'],
          ),
          ...places,
        ];
      }();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final q = _query.text.trim().toLowerCase();
    final shown = q.isEmpty
        ? _places
        : _places
              .where((p) => p.path.join(' › ').toLowerCase().contains(q))
              .toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: TextStyles.headline(context),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: colors.searchFill,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                children: [
                  Icon(CupertinoIcons.search, size: 18, color: colors.label),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _query,
                      autofocus: false,
                      onChanged: (_) => setState(() {}),
                      style: TextStyles.body(context),
                      cursorColor: colors.label,
                      decoration: const InputDecoration(
                        hintText: 'Search places...',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(Radii.card),
                ),
                child: ColoredBox(
                  color: colors.card,
                  child: ListView.separated(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom + 16,
                    ),
                    itemCount: shown.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 74,
                      color: colors.separator,
                    ),
                    itemBuilder: (context, index) {
                      final place = shown[index];
                      return ListRow(
                        title: place.path.last,
                        bold: place.key.startsWith('h:'),
                        leading: IconTile(icon: place.icon),
                        subtitle: place.path.length > 1
                            ? Breadcrumb(
                                place.path.sublist(0, place.path.length - 1),
                              )
                            : null,
                        trailing: const SizedBox(),
                        onTap: () => Navigator.pop(context, place.key),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
