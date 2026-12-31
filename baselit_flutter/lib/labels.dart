// Printing QR labels: a preview to print or share from, the list of
// everything that can have a label, and the print queue.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import 'label_pdf.dart';
import 'models.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

/// Shows [things] (items and containers) as labels to print or share.
Future<void> openLabels(BuildContext context, List<Object> things) =>
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => LabelPreviewScreen(things: things)),
    );

String shortDate(DateTime date) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final local = date.toLocal();
  return '${months[local.month - 1]} ${local.day}, ${local.year}';
}

/// The Print Label and print queue rows on an item's or container's page.
List<Widget> labelRows(
  BuildContext context,
  InventoryStore store,
  Object thing,
) {
  final queued = store.isQueued(thing);
  return [
    ListRow(
      title: 'Print Label',
      leading: const RowIcon(CupertinoIcons.qrcode),
      trailing: const SizedBox(),
      onTap: () => openLabels(context, [thing]),
    ),
    ListRow(
      title: queued ? 'In Print Queue' : 'Add to Print Queue',
      muted: queued,
      leading: RowIcon(
        queued ? CupertinoIcons.checkmark : CupertinoIcons.printer,
      ),
      trailing: const SizedBox(),
      onTap: queued ? null : () => store.queueLabels([thing]),
    ),
  ];
}

class LabelPreviewScreen extends StatefulWidget {
  const LabelPreviewScreen({super.key, required this.things});
  final List<Object> things;

  @override
  State<LabelPreviewScreen> createState() => _LabelPreviewScreenState();
}

class _LabelPreviewScreenState extends State<LabelPreviewScreen> {
  late final _labels = widget.things.map(labelInfo).toList();
  LabelSize _size = LabelSize.full;
  bool _busy = false;

  String get _fileName => _labels.length == 1
      ? 'Label ${_labels.single.identifier}'
      : 'Baselit Labels';

  /// Runs [send], then asks whether the labels came out, since neither the
  /// printer nor the app they were shared to says so.
  Future<void> _send(Future<bool> Function() send) async {
    final store = StoreScope.of(context);
    setState(() => _busy = true);
    var sent = false;
    try {
      sent = await send();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Couldn\'t print the labels: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!sent || !mounted) return;
    final one = _labels.length == 1;
    final printed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          one ? 'Did the label print?' : 'Did the labels print?',
          style: TextStyles.headline(context),
        ),
        content: Text(
          'Yes marks ${one ? 'it' : 'them'} as printed and takes '
          '${one ? 'it' : 'them'} out of the print queue.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yes'),
          ),
        ],
      ),
    );
    if (printed != true) return;
    await store.markLabelsPrinted(widget.things);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _print() => _send(
    () => Printing.layoutPdf(
      name: _fileName,
      format: PdfPageFormat.letter,
      onLayout: (format) => buildLabelPdf(_labels, size: _size, format: format),
    ),
  );

  /// One label is shared at its own size, ready for a label printer's app.
  Future<void> _share() => _send(
    () async => Printing.sharePdf(
      bytes: await buildLabelPdf(
        _labels,
        size: _size,
        cutToSize: _labels.length == 1,
      ),
      filename: '$_fileName.pdf',
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return BaselitPage(
      title: _labels.length == 1 ? 'Label' : '${_labels.length} Labels',
      largeTitle: false,
      actions: [
        RoundButton(
          icon: CupertinoIcons.share,
          onPressed: _busy ? () {} : _share,
        ),
        RoundButton(
          icon: CupertinoIcons.printer,
          label: 'Print',
          onPressed: _busy ? () {} : _print,
        ),
      ],
      header: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: SizedBox(
          width: double.infinity,
          child: CupertinoSlidingSegmentedControl<LabelSize>(
            groupValue: _size,
            onValueChanged: (size) => setState(() => _size = size ?? _size),
            children: {
              LabelSize.full: Text('Full', style: TextStyles.body(context)),
              LabelSize.mini: Text('Mini', style: TextStyles.body(context)),
            },
          ),
        ),
      ),
      fill: PdfPreview(
        key: ValueKey(_size),
        build: (format) => buildLabelPdf(_labels, size: _size, format: format),
        initialPageFormat: PdfPageFormat.letter,
        useActions: false,
        scrollViewDecoration: BoxDecoration(color: colors.background),
        loadingWidget: const CircularProgressIndicator(),
      ),
    );
  }
}

/// Picks which labels to print: from everything, split by whether a label
/// was ever printed, or with [queue], from the print queue.
class LabelListScreen extends StatefulWidget {
  const LabelListScreen({super.key, this.queue = false});
  final bool queue;

  @override
  State<LabelListScreen> createState() => _LabelListScreenState();
}

class _LabelListScreenState extends State<LabelListScreen> {
  final _query = TextEditingController();
  final _picked = <String>{};
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // The queue starts with all of it picked, like iOS.
    if (widget.queue) {
      _picked.addAll(
        StoreScope.of(context).printQueue.map(InventoryStore.labelKey),
      );
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Widget _row(InventoryStore store, Object thing) {
    final key = InventoryStore.labelKey(thing);
    final info = labelInfo(thing);
    final picked = _picked.contains(key);
    final path = switch (thing) {
      StorageContainer c => store.containerPath(c)..removeLast(),
      Item i => store.itemPath(i),
      _ => const <String>[],
    };
    final printed = InventoryStore.labelPrintedAt(thing);
    final caption = TextStyles.caption(context);
    return ListRow(
      title: info.name,
      leading: Icon(
        picked ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
        size: 24,
        color: picked ? context.colors.label : context.colors.tertiaryLabel,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${thing is StorageContainer ? 'Container' : 'Item'} · ${info.identifier}',
            style: caption,
          ),
          if (path.isNotEmpty) Breadcrumb(path),
          if (printed != null)
            Text('Printed ${shortDate(printed)}', style: caption),
        ],
      ),
      trailing: widget.queue
          ? IconButton(
              tooltip: 'Remove from queue',
              icon: const Icon(CupertinoIcons.xmark, size: 18),
              onPressed: () {
                setState(() => _picked.remove(key));
                store.unqueueLabels([thing]);
              },
            )
          : const SizedBox(),
      onTap: () =>
          setState(() => picked ? _picked.remove(key) : _picked.add(key)),
    );
  }

  Widget _section(InventoryStore store, String title, List<Object> things) {
    final keys = things.map(InventoryStore.labelKey).toSet();
    final all = _picked.containsAll(keys);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: SectionHeader(title)),
            TextButton(
              onPressed: () => setState(
                () => all ? _picked.removeAll(keys) : _picked.addAll(keys),
              ),
              child: Text(all ? 'Deselect All' : 'Select All'),
            ),
          ],
        ),
        GroupCard(
          separatorIndent: 58,
          children: [for (final thing in things) _row(store, thing)],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final everything = widget.queue
        ? store.printQueue
        : <Object>[...store.sortedContainers, ...store.sortedItems];
    final words = _query.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final shown = everything.where((thing) {
      final info = labelInfo(thing);
      final text = '${info.name} ${info.identifier}'.toLowerCase();
      return words.every(text.contains);
    }).toList();
    // Picked things stay picked while a search hides them.
    final picked = everything
        .where((t) => _picked.contains(InventoryStore.labelKey(t)))
        .toList();
    final never = <Object>[], before = <Object>[];
    for (final thing in shown) {
      (InventoryStore.labelPrintedAt(thing) == null ? never : before).add(
        thing,
      );
    }
    before.sort(
      (a, b) =>
          InventoryStore.labelPrintedAt(b)!
              .compareTo(InventoryStore.labelPrintedAt(a)!),
    );

    return BaselitPage(
      title: widget.queue ? 'Print Queue' : 'Print Labels',
      largeTitle: false,
      actions: [
        if (picked.isNotEmpty)
          RoundButton(
            icon: CupertinoIcons.printer,
            label: 'Next (${picked.length})',
            onPressed: () => openLabels(context, picked),
          ),
      ],
      children: [
        if (!widget.queue) ...[
          GroupCard(
            children: [
              TextField(
                controller: _query,
                onChanged: (_) => setState(() {}),
                style: TextStyles.body(context),
                decoration: const InputDecoration(
                  hintText: 'Search names and IDs...',
                  contentPadding: EdgeInsets.all(16),
                ),
              ),
            ],
          ),
          if (never.isNotEmpty) _section(store, 'Never Printed', never),
          if (before.isNotEmpty) _section(store, 'Printed Before', before),
        ] else if (shown.isNotEmpty) ...[
          _section(store, plural(shown.length, 'label'), shown),
          const SizedBox(height: 22),
          GroupCard(
            children: [
              ListRow(
                title: 'Clear Queue',
                destructive: true,
                leading: const RowIcon(CupertinoIcons.xmark),
                onTap: () {
                  setState(_picked.clear);
                  store.unqueueLabels(store.printQueue);
                },
              ),
            ],
          ),
        ],
        if (shown.isEmpty)
          EmptyState(
            icon: CupertinoIcons.qrcode,
            title: widget.queue ? 'Print Queue Empty' : 'No Labels',
            message: widget.queue
                ? 'Use Add to Print Queue on an item or container to collect labels here.'
                : 'No items or containers match.',
          ),
      ],
    );
  }
}
