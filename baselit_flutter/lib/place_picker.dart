// The sheet that asks where something goes. It starts with Unassigned and
// the houses; tapping one that holds more steps into it, level by level
// (house, location, sub-location, container, sub-container), and the row at
// the top of each level puts it right there. Typing in the search field
// instead lists every matching place at any depth, by its full path: tapping
// one picks it, and its arrow opens it to go deeper.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

/// Asks where to put something and returns a place key ('' for Unassigned).
/// Leaves out containers that any of [moving] can't go into (itself, or one
/// inside it). With [current], the sheet opens on the level that holds it and
/// marks it with a check.
Future<String?> pickPlace(
  BuildContext context,
  InventoryStore store, {
  required String title,
  List<StorageContainer> moving = const [],
  String? current,
}) => showModalBottomSheet<String>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: context.colors.background,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.card)),
  ),
  builder: (_) => _PlacePicker(
    store: store,
    title: title,
    moving: moving,
    current: current,
  ),
);

typedef _Place = ({String key, IconData icon, String name});

class _PlacePicker extends StatefulWidget {
  const _PlacePicker({
    required this.store,
    required this.title,
    required this.moving,
    required this.current,
  });

  final InventoryStore store;
  final String title;
  final List<StorageContainer> moving;
  final String? current;

  @override
  State<_PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<_PlacePicker> {
  final _query = TextEditingController();

  /// The places stepped into, outermost first. Empty is the top level.
  late final List<String> _trail = _ancestors(widget.current);

  InventoryStore get _store => widget.store;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  // MARK: - The tree

  bool _canHold(StorageContainer c) =>
      widget.moving.every((m) => _store.canHoldContainer('c:${c.exportID}', m));

  _Place _location(Location l) =>
      (key: 'l:${l.exportID}', icon: CupertinoIcons.map_pin, name: l.name);

  _Place _container(StorageContainer c) =>
      (key: 'c:${c.exportID}', icon: CupertinoIcons.archivebox, name: c.name);

  /// What can go directly inside [key]; null is the top level.
  List<_Place> _children(String? key) {
    final store = _store;
    List<_Place> containers(List<StorageContainer> list) => [
      for (final c in list)
        if (_canHold(c)) _container(c),
    ];
    if (key == null) {
      return [
        (key: '', icon: CupertinoIcons.question_square, name: 'Unassigned'),
        for (final h in store.sortedHouses)
          (key: 'h:${h.exportID}', icon: CupertinoIcons.house, name: h.name),
      ];
    }
    if (key.isEmpty) return containers(store.unassignedContainers);
    final id = key.substring(2);
    switch (key[0]) {
      case 'h':
        final house = store.house(id);
        if (house == null) return [];
        return [
          ...store.topLocations(house).map(_location),
          ...containers(store.containersInHouse(house)),
        ];
      case 'l':
        final location = store.location(id);
        if (location == null) return [];
        return [
          ...store.subLocations(location).map(_location),
          ...containers(store.containersInLocation(location)),
        ];
      case 'c':
        final container = store.container(id);
        if (container == null) return [];
        return containers(store.subContainers(container));
    }
    return [];
  }

  /// The place that holds [key]: null for Unassigned, a house, or anything
  /// whose holder is gone.
  String? _parent(String key) {
    final store = _store;
    if (key.isEmpty) return null;
    final id = key.substring(2);
    switch (key[0]) {
      case 'l':
        final location = store.location(id);
        if (location == null) return null;
        if (store.location(location.parentLocationID) != null) {
          return 'l:${location.parentLocationID}';
        }
        final house = store.locationHouse(location);
        return house == null ? null : 'h:${house.exportID}';
      case 'c':
        final container = store.container(id);
        if (container == null) return null;
        if (store.container(container.parentContainerID) != null) {
          return 'c:${container.parentContainerID}';
        }
        if (store.location(container.locationID) != null) {
          return 'l:${container.locationID}';
        }
        if (store.house(container.houseID) != null) {
          return 'h:${container.houseID}';
        }
        return '';
    }
    return null;
  }

  /// The places holding [key], outermost first, not counting [key] itself.
  List<String> _ancestors(String? key) {
    final chain = <String>[];
    final seen = <String>{};
    var parent = key == null ? null : _parent(key);
    while (parent != null && seen.add(parent)) {
      chain.insert(0, parent);
      parent = _parent(parent);
    }
    return chain;
  }

  String _name(String key) {
    if (key.isEmpty) return 'Unassigned';
    final id = key.substring(2);
    return switch (key[0]) {
          'h' => _store.house(id)?.name,
          'l' => _store.location(id)?.name,
          'c' => _store.container(id)?.name,
          _ => null,
        } ??
        '';
  }

  /// Every place at any depth with its full path, for search.
  late final List<({_Place place, List<String> path})> _everywhere = () {
    final store = _store;
    final all = [
      (
        place: (
          key: '',
          icon: CupertinoIcons.question_square,
          name: 'Unassigned',
        ),
        path: ['Unassigned'],
      ),
      for (final h in store.houses)
        (
          place: (
            key: 'h:${h.exportID}',
            icon: CupertinoIcons.house,
            name: h.name,
          ),
          path: [h.name],
        ),
      for (final l in store.locations)
        (place: _location(l), path: store.locationPath(l)),
      for (final c in store.containers)
        if (_canHold(c)) (place: _container(c), path: store.containerPath(c)),
    ];
    String sortKey(List<String> path) => path.join(' › ').toLowerCase();
    all.sort((a, b) => sortKey(a.path).compareTo(sortKey(b.path)));
    return all;
  }();

  // MARK: - Building

  void _choose(String key) => Navigator.pop(context, key);

  void _open(String key) => setState(() => _trail.add(key));

  /// Leaves search and shows what is inside [key], with the places that
  /// hold it as the trail.
  void _openFound(String key) => setState(() {
    _query.clear();
    FocusScope.of(context).unfocus();
    _trail
      ..clear()
      ..addAll(_ancestors(key))
      ..add(key);
  });

  void _back() => setState(() => _trail.removeLast());

  @override
  Widget build(BuildContext context) {
    final q = _query.text.trim().toLowerCase();
    final searching = q.isNotEmpty;
    final here = _trail.isEmpty ? null : _trail.last;

    final rows = <Widget>[];
    if (searching) {
      final words = q.split(RegExp(r'\s+'));
      for (final entry in _everywhere) {
        final text = entry.path.join(' ').toLowerCase();
        if (words.every(text.contains)) {
          rows.add(
            _row(
              entry.place,
              subtitle: entry.path.length > 1
                  ? entry.path.sublist(0, entry.path.length - 1)
                  : null,
              drill: false,
            ),
          );
        }
      }
    } else {
      if (here != null) rows.add(_putHereRow(here));
      for (final place in _children(here)) {
        rows.add(_row(place, drill: true));
      }
    }

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, searching ? null : here),
            const SizedBox(height: 8),
            _searchField(context),
            if (!searching && _trail.isNotEmpty) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Breadcrumb([for (final key in _trail) _name(key)]),
              ),
            ],
            const SizedBox(height: 12),
            Expanded(child: _list(context, rows, searching)),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String? here) => Row(
    children: [
      if (here != null)
        IconButton(
          onPressed: _back,
          tooltip: 'Back',
          icon: Icon(CupertinoIcons.chevron_left, color: context.colors.label),
        ),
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
  );

  Widget _searchField(BuildContext context) {
    final colors = context.colors;
    return Container(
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
              onChanged: (_) => setState(() {}),
              style: TextStyles.body(context),
              cursorColor: colors.label,
              decoration: const InputDecoration(
                hintText: 'Search all places...',
                isDense: true,
              ),
            ),
          ),
          if (_query.text.isNotEmpty)
            GestureDetector(
              onTap: () => setState(_query.clear),
              child: Icon(
                CupertinoIcons.clear_circled_solid,
                size: 18,
                color: colors.secondaryLabel,
              ),
            ),
        ],
      ),
    );
  }

  Widget _list(BuildContext context, List<Widget> rows, bool searching) {
    final colors = context.colors;
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Text(
          searching ? 'No places match.' : 'Nothing here yet.',
          textAlign: TextAlign.center,
          style: TextStyles.body(context)
              .copyWith(color: colors.secondaryLabel),
        ),
      );
    }
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(Radii.card),
      ),
      child: ColoredBox(
        color: colors.card,
        child: ListView.separated(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 16,
          ),
          itemCount: rows.length,
          separatorBuilder: (_, _) => Divider(
            height: 0.5,
            thickness: 0.5,
            indent: 74,
            color: colors.separator,
          ),
          itemBuilder: (_, index) => rows[index],
        ),
      ),
    );
  }

  /// The row that puts it in the level being shown.
  Widget _putHereRow(String here) {
    final name = _name(here);
    return ListRow(
      title: here.isEmpty ? 'Leave Unassigned' : 'Put in $name',
      bold: true,
      leading: const IconTile(icon: CupertinoIcons.checkmark_alt),
      trailing: here == widget.current ? _check(context) : const SizedBox(),
      onTap: () => _choose(here),
    );
  }

  Widget _check(BuildContext context) =>
      Icon(CupertinoIcons.checkmark, size: 18, color: context.colors.label);

  Widget _row(_Place place, {List<String>? subtitle, required bool drill}) {
    final colors = context.colors;
    final hasChildren = _children(place.key).isNotEmpty;
    final opens = drill && hasChildren;
    final current = place.key == widget.current;
    // Is the current place somewhere inside this one?
    final holdsCurrent =
        !current &&
        widget.current != null &&
        _ancestors(widget.current).contains(place.key);
    return ListRow(
      title: place.name,
      bold: place.key.startsWith('h:'),
      leading: PlaceTile(widget.store, place.key, icon: place.icon),
      subtitle: subtitle != null
          ? Breadcrumb(subtitle)
          : holdsCurrent
          ? Text(
              'Now in here',
              style: TextStyles.caption(context)
                  .copyWith(color: colors.secondaryLabel),
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (current) _check(context),
          if (opens) ...[
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: colors.tertiaryLabel,
            ),
          ] else if (!drill && hasChildren)
            // In search, tapping the row picks it; this opens it instead.
            IconButton(
              tooltip: 'Look inside ${place.name}',
              onPressed: () => _openFound(place.key),
              icon: Icon(
                CupertinoIcons.chevron_right_circle,
                size: 22,
                color: colors.secondaryLabel,
              ),
            ),
        ],
      ),
      onTap: () => opens ? _open(place.key) : _choose(place.key),
    );
  }
}
