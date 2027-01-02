/// Bulk product import dialog for HiTech Bill Software `.xlsx` and `.csv` exports.
/// Parses off the UI isolate, previews every row (errors surfaced first), lets the
/// admin choose Update vs Skip for existing items, and commits in one SQLite transaction.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';

enum _PreviewFilter { all, create, updateOrSkip, error }

/// Top-level isolate entry point so no [State] or [BuildContext] is captured.
@visibleForTesting
Future<ProductImportSheet> parseProductFileInIsolate(
  ({String path, String name}) args,
) async {
  final bytes = await File(args.path).readAsBytes();
  return parseProductImportFile(bytes: bytes, fileName: args.name);
}

/// Picks an `.xlsx` or `.csv` file and opens the live import preview dialog.
/// Returns the committed [ProductImportResult], or `null` if cancelled.
Future<ProductImportResult?> pickAndImportProducts({
  required BuildContext context,
  required AppEnv env,
  required AppUser actor,
}) async {
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['xlsx', 'csv'],
  );
  if (picked.isEmpty || !context.mounted) return null;
  final file = picked.single;
  final path = file.path;
  if (path == null || path.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: ShopBillColors.dangerInk,
        content: Text('Could not read the selected file path.'),
      ),
    );
    return null;
  }

  return showDialog<ProductImportResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ProductImportDialog(
      env: env,
      actor: actor,
      filePath: path,
      fileName: file.name,
    ),
  );
}

class ProductImportDialog extends StatefulWidget {
  const ProductImportDialog({
    super.key,
    required this.env,
    required this.actor,
    required this.filePath,
    required this.fileName,
  });

  final AppEnv env;
  final AppUser actor;
  final String filePath;
  final String fileName;

  @override
  State<ProductImportDialog> createState() => _ProductImportDialogState();
}

class _ProductImportDialogState extends State<ProductImportDialog> {
  ProductImportSheet? _sheet;
  ProductImportSummary? _summary;
  bool _updateExisting = true;
  bool _loading = true;
  bool _importing = false;
  String? _loadError;
  _PreviewFilter _filter = _PreviewFilter.all;

  @override
  void initState() {
    super.initState();
    _loadFile();
  }

  Future<void> _loadFile() async {
    try {
      final sheet = await compute(parseProductFileInIsolate, (
        path: widget.filePath,
        name: widget.fileName,
      ));
      final summary = await widget.env.store.previewProductImport(
        sheet: sheet,
        updateExisting: _updateExisting,
      );
      if (!mounted) return;
      setState(() {
        _sheet = sheet;
        _summary = summary;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString().replaceFirst('FormatException: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _toggleDuplicateMode(bool updateExisting) async {
    final sheet = _sheet;
    if (sheet == null || _updateExisting == updateExisting) return;
    setState(() {
      _updateExisting = updateExisting;
      _loading = true;
    });
    final summary = await widget.env.store.previewProductImport(
      sheet: sheet,
      updateExisting: updateExisting,
    );
    if (!mounted) return;
    setState(() {
      _summary = summary;
      _loading = false;
    });
  }

  Future<void> _commit() async {
    final sheet = _sheet;
    if (sheet == null || _importing) return;
    setState(() => _importing = true);
    try {
      final result = await widget.env.store.importProductsBatch(
        actor: widget.actor,
        sheet: sheet,
        updateExisting: _updateExisting,
      );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _loadError = 'Import failed: $e';
      });
    }
  }

  List<ProductImportPreviewItem> _visibleItems(ProductImportSummary summary) {
    final filtered = switch (_filter) {
      _PreviewFilter.all => summary.items,
      _PreviewFilter.create =>
        summary.items
            .where((i) => i.status == ProductImportStatus.create)
            .toList(),
      _PreviewFilter.updateOrSkip =>
        summary.items
            .where(
              (i) =>
                  i.status == ProductImportStatus.update ||
                  i.status == ProductImportStatus.skip,
            )
            .toList(),
      _PreviewFilter.error =>
        summary.items
            .where((i) => i.status == ProductImportStatus.error)
            .toList(),
    };
    if (_filter != _PreviewFilter.all) return filtered;
    // Float error rows to the top so issues are spotted before importing.
    final errors = <ProductImportPreviewItem>[];
    final rest = <ProductImportPreviewItem>[];
    for (final item in filtered) {
      if (item.status == ProductImportStatus.error) {
        errors.add(item);
      } else {
        rest.add(item);
      }
    }
    return [...errors, ...rest];
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.sizeOf(context);
    final dialogWidth = math.min(920.0, mq.width - 32);
    final dialogHeight = math.min(620.0, mq.height - 64);
    final summary = _summary;
    final writableCount = summary == null
        ? 0
        : summary.newCount + summary.updateCount;
    final items = summary == null
        ? const <ProductImportPreviewItem>[]
        : _visibleItems(summary);

    return Dialog(
      backgroundColor: ShopBillColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: ShopBillColors.ledgerBorder),
      ),
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header band
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Import products',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: ShopBillColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          summary == null
                              ? widget.fileName
                              : '${widget.fileName} (${summary.sheetName}) · '
                                    '${summary.totalRows} rows found',
                          style: tabularNumberStyle.copyWith(
                            fontSize: 12,
                            color: ShopBillColors.muted,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _importing
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: ShopBillColors.ledgerBorder),

            if (_loadError != null)
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: ShopBillColors.dangerInk,
                        size: 36,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _loadError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: ShopBillColors.dangerInk,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else if (_loading || summary == null)
              const Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text(
                        'Reading spreadsheet rows…',
                        style: TextStyle(color: ShopBillColors.muted),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              // Controls strip: filter chips + duplicate mode
              Container(
                color: ShopBillColors.subtleRow,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _filterChip(
                          label: 'All (${summary.totalRows})',
                          selected: _filter == _PreviewFilter.all,
                          onTap: () =>
                              setState(() => _filter = _PreviewFilter.all),
                        ),
                        _filterChip(
                          label: 'New (${summary.newCount})',
                          selected: _filter == _PreviewFilter.create,
                          onTap: () =>
                              setState(() => _filter = _PreviewFilter.create),
                        ),
                        _filterChip(
                          label: _updateExisting
                              ? 'Update (${summary.updateCount})'
                              : 'Skip (${summary.skipCount})',
                          selected: _filter == _PreviewFilter.updateOrSkip,
                          onTap: () => setState(
                            () => _filter = _PreviewFilter.updateOrSkip,
                          ),
                        ),
                        _filterChip(
                          label: 'Errors (${summary.errorCount})',
                          selected: _filter == _PreviewFilter.error,
                          isError: summary.errorCount > 0,
                          onTap: () =>
                              setState(() => _filter = _PreviewFilter.error),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Existing items:',
                          style: TextStyle(
                            fontSize: 12,
                            color: ShopBillColors.muted,
                          ),
                        ),
                        ChoiceChip(
                          label: const Text('Update details'),
                          selected: _updateExisting,
                          visualDensity: VisualDensity.compact,
                          onSelected: _importing
                              ? null
                              : (_) => _toggleDuplicateMode(true),
                        ),
                        ChoiceChip(
                          label: const Text('Skip'),
                          selected: !_updateExisting,
                          visualDensity: VisualDensity.compact,
                          onSelected: _importing
                              ? null
                              : (_) => _toggleDuplicateMode(false),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: ShopBillColors.ledgerBorder),

              // Column header
              Container(
                color: ShopBillColors.surface,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: const Row(
                  children: [
                    SizedBox(
                      width: 48,
                      child: Text(
                        'Row',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 68,
                      child: Text(
                        'Action',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        'Product name / print name',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        'Group & brand',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 72,
                      child: Text(
                        'HSN',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 48,
                      child: Text(
                        'GST',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 82,
                      child: Text(
                        'Cost',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 82,
                      child: Text(
                        'Sale',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: ShopBillColors.ledgerBorder),

              // Virtualized preview rows
              Expanded(
                child: items.isEmpty
                    ? const Center(
                        child: Text(
                          'No rows match this filter.',
                          style: TextStyle(color: ShopBillColors.muted),
                        ),
                      )
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(
                          height: 1,
                          color: ShopBillColors.ledgerBorder,
                        ),
                        itemBuilder: (_, i) => _PreviewRowTile(item: items[i]),
                      ),
              ),
            ],

            const Divider(height: 1, color: ShopBillColors.ledgerBorder),
            // Footer actions
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _importing
                          ? 'Saving $writableCount items in one transaction…'
                          : summary == null
                          ? ''
                          : summary.errorCount > 0
                          ? '${summary.errorCount} row(s) with errors will be skipped. Fix them in Excel and re-import later.'
                          : 'Updates never change existing stock counts.',
                      style: TextStyle(
                        fontSize: 12,
                        color: summary != null && summary.errorCount > 0
                            ? ShopBillColors.dangerInk
                            : ShopBillColors.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: _importing
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed:
                        (_loading ||
                            _importing ||
                            _loadError != null ||
                            writableCount == 0)
                        ? null
                        : _commit,
                    icon: _importing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.upload_file, size: 16),
                    label: Text(
                      writableCount == 0
                          ? 'Nothing to import'
                          : 'Import $writableCount items',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    bool isError = false,
  }) {
    final bg = selected
        ? (isError ? ShopBillColors.dangerInk : ShopBillColors.primary)
        : (isError ? ShopBillColors.dangerBg : ShopBillColors.surface);
    final fg = selected
        ? Colors.white
        : (isError ? ShopBillColors.dangerInk : ShopBillColors.ink);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected
                ? bg
                : (isError
                      ? ShopBillColors.dangerInk.withValues(alpha: 0.4)
                      : ShopBillColors.ledgerBorder),
          ),
        ),
        child: Text(
          label,
          style: tabularNumberStyle.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
      ),
    );
  }
}

class _PreviewRowTile extends StatelessWidget {
  const _PreviewRowTile({required this.item});
  final ProductImportPreviewItem item;

  @override
  Widget build(BuildContext context) {
    final r = item.row;
    final (badgeText, badgeBg, badgeFg, rowBg) = switch (item.status) {
      ProductImportStatus.create => (
        'New',
        ShopBillColors.primary.withValues(alpha: 0.12),
        ShopBillColors.primary,
        ShopBillColors.surface,
      ),
      ProductImportStatus.update => (
        'Update',
        ShopBillColors.warningBg,
        ShopBillColors.warningInk,
        ShopBillColors.surface,
      ),
      ProductImportStatus.skip => (
        'Skip',
        ShopBillColors.subtleRow,
        ShopBillColors.muted,
        ShopBillColors.subtleRow,
      ),
      ProductImportStatus.error => (
        'Error',
        ShopBillColors.dangerBg,
        ShopBillColors.dangerInk,
        ShopBillColors.dangerBg.withValues(alpha: 0.55),
      ),
    };
    final hasDiffPrintName = r.printName.isNotEmpty && r.printName != r.name;

    return Container(
      color: rowBg,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 48,
            child: Text(
              '${r.rowNumber}',
              style: tabularNumberStyle.copyWith(
                fontSize: 12,
                color: ShopBillColors.muted,
              ),
            ),
          ),
          SizedBox(
            width: 68,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.name.isEmpty ? '(blank)' : r.name,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ShopBillColors.ink,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (hasDiffPrintName)
                    Text(
                      'Print: ${r.printName}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: ShopBillColors.muted,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (item.reason != null && item.reason!.isNotEmpty)
                    Text(
                      item.reason!,
                      style: TextStyle(
                        fontSize: 11,
                        color: item.status == ProductImportStatus.error
                            ? ShopBillColors.dangerInk
                            : ShopBillColors.muted,
                        fontWeight: item.status == ProductImportStatus.error
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.group,
                    style: const TextStyle(
                      fontSize: 12,
                      color: ShopBillColors.ink,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (r.brand.isNotEmpty)
                    Text(
                      r.brand,
                      style: const TextStyle(
                        fontSize: 11,
                        color: ShopBillColors.muted,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 72,
            child: Text(
              r.hsnCode.isEmpty ? '—' : r.hsnCode,
              style: tabularNumberStyle.copyWith(
                fontSize: 12,
                color: ShopBillColors.ink,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(
              '${r.gstRateBps ~/ 100}%',
              textAlign: TextAlign.right,
              style: tabularNumberStyle.copyWith(
                fontSize: 12,
                color: ShopBillColors.ink,
              ),
            ),
          ),
          SizedBox(
            width: 82,
            child: Text(
              formatRupees(r.costPricePaise, includeSymbol: false),
              textAlign: TextAlign.right,
              style: tabularNumberStyle.copyWith(
                fontSize: 12,
                color: ShopBillColors.muted,
              ),
            ),
          ),
          SizedBox(
            width: 82,
            child: Text(
              formatRupees(r.sellingPricePaise, includeSymbol: false),
              textAlign: TextAlign.right,
              style: tabularNumberStyle.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ShopBillColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
