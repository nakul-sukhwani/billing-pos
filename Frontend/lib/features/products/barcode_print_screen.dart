/// Two-pane Multi-Product 65-Label A4 Barcode Print Queue + Live PdfPreview.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/theme/app_theme.dart';
import '../../platform/barcode_sheet_pdf.dart';
import '../../state/app_providers.dart';

class BarcodePrintScreen extends ConsumerStatefulWidget {
  const BarcodePrintScreen({
    super.key,
    required this.env,
    required this.shopName,
    this.initialProduct,
  });

  final AppEnv env;
  final String shopName;
  final Product? initialProduct;

  @override
  ConsumerState<BarcodePrintScreen> createState() => _BarcodePrintScreenState();
}

class _BarcodePrintScreenState extends ConsumerState<BarcodePrintScreen> {
  final _searchCtrl = TextEditingController();
  final _skipCtrl = TextEditingController(text: '1');
  final _widthCtrl = TextEditingController(text: '38.1');
  final _heightCtrl = TextEditingController(text: '21.2');

  List<Product> _results = [];
  final List<BarcodeLabelItem> _queue = [];
  bool _useCustomSize = false;
  bool _showCutGuides = true;

  @override
  void initState() {
    super.initState();
    if (widget.initialProduct != null) {
      _queue.add(
        BarcodeLabelItem(product: widget.initialProduct!, quantity: 10),
      );
    }
    _search('');
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _skipCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    final rows = await widget.env.store.listProducts(query: q);
    if (!mounted) return;
    setState(() => _results = rows);
  }

  void _addToQueue(Product p) {
    final idx = _queue.indexWhere((q) => q.product.id == p.id);
    setState(() {
      if (idx >= 0) {
        final cur = _queue[idx];
        _queue[idx] = cur.copyWith(quantity: cur.quantity + 5);
      } else {
        _queue.add(BarcodeLabelItem(product: p, quantity: 10));
      }
    });
  }

  BarcodeSheetConfig _buildConfig() {
    final startPos = (int.tryParse(_skipCtrl.text.trim()) ?? 1).clamp(1, 65);
    final w = double.tryParse(_widthCtrl.text.trim()) ?? 38.1;
    final h = double.tryParse(_heightCtrl.text.trim()) ?? 21.2;
    return BarcodeSheetConfig(
      skipLabels: startPos - 1,
      useCustomSize: _useCustomSize,
      customWidthMm: w,
      customHeightMm: h,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _buildConfig();
    final totalLabels = _queue.fold<int>(0, (s, q) => s + q.quantity);
    final totalPages = totalLabels == 0
        ? 1
        : ((cfg.skipLabels + totalLabels) / cfg.labelsPerPage).ceil();

    final builderPane = Container(
      color: ShopBillColors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _searchCtrl,
                  onChanged: _search,
                  decoration: const InputDecoration(
                    labelText: 'Search by HSN, Group, Name, or Barcode',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 120,
                  child: _results.isEmpty
                      ? const Center(
                          child: Text(
                            'No matching products',
                            style: TextStyle(color: ShopBillColors.muted),
                          ),
                        )
                      : ListView.separated(
                          itemCount: _results.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final p = _results[i];
                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              title: Text(
                                '${p.name}${p.size.isNotEmpty ? ' (${p.size})' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${p.groupName.isNotEmpty ? '${p.groupName} · ' : ''}'
                                'HSN ${p.hsnCode} · ${p.barcode} · MRP ${formatRupees(p.mrpPaise)}',
                                style: tabularNumberStyle.copyWith(
                                  fontSize: 11,
                                ),
                              ),
                              trailing: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 34),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: () => _addToQueue(p),
                                child: const Text('+ Add'),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 148,
                  child: TextField(
                    controller: _skipCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Start Position (1–65)',
                      helperText: 'Skip partial-sheet slots',
                    ),
                  ),
                ),
                FilterChip(
                  label: const Text('Cut Guides'),
                  selected: _showCutGuides,
                  onSelected: (v) => setState(() => _showCutGuides = v),
                ),
                FilterChip(
                  label: const Text('Custom Size (mm)'),
                  selected: _useCustomSize,
                  onSelected: (v) => setState(() => _useCustomSize = v),
                ),
                if (_useCustomSize) ...[
                  SizedBox(
                    width: 88,
                    child: TextField(
                      controller: _widthCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: 'W (mm)'),
                    ),
                  ),
                  SizedBox(
                    width: 88,
                    child: TextField(
                      controller: _heightCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: 'H (mm)'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: ShopBillColors.warningBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: ShopBillColors.warningInk.withValues(alpha: 0.3),
                ),
              ),
              child: const Text(
                'Print at 100% Scale / Actual Size (disable "Fit to Page") so Code 128 stickers align with Oddy ST-65 / Avery L7651 borders.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: ShopBillColors.warningInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Print Queue ($totalLabels labels · $totalPages page${totalPages == 1 ? '' : 's'})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                if (_queue.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _queue.clear()),
                    child: const Text('Clear Queue'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _queue.isEmpty
                ? const Center(
                    child: Text(
                      'Add products above to build a 65-label A4 batch.',
                      style: TextStyle(color: ShopBillColors.muted),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: _queue.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final entry = _queue[i];
                      return Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: ShopBillColors.subtleRow,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: ShopBillColors.ledgerBorder,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    entry.product.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                  Text(
                                    '${entry.product.barcode} · HSN ${entry.product.hsnCode}',
                                    style: tabularNumberStyle.copyWith(
                                      fontSize: 11,
                                      color: ShopBillColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 84,
                              child: TextFormField(
                                key: ValueKey('sz-${entry.product.id}'),
                                initialValue: entry.effectiveSize,
                                onChanged: (v) {
                                  setState(() {
                                    _queue[i] = entry.copyWith(sizeOverride: v);
                                  });
                                },
                                decoration: const InputDecoration(
                                  labelText: 'Size',
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 68,
                              child: TextFormField(
                                key: ValueKey('qty-${entry.product.id}'),
                                initialValue: '${entry.quantity}',
                                keyboardType: TextInputType.number,
                                onChanged: (v) {
                                  final n = int.tryParse(v.trim());
                                  if (n != null && n >= 0) {
                                    setState(() {
                                      _queue[i] = entry.copyWith(quantity: n);
                                    });
                                  }
                                },
                                decoration: const InputDecoration(
                                  labelText: 'Qty',
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Remove',
                              onPressed: () =>
                                  setState(() => _queue.removeAt(i)),
                              icon: const Icon(
                                Icons.delete_outline,
                                color: ShopBillColors.dangerInk,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );

    final previewPane = PdfPreview(
      canChangePageFormat: false,
      canChangeOrientation: false,
      allowSharing: true,
      allowPrinting: true,
      pdfFileName: 'shopbill-barcodes-a4.pdf',
      build: (_) => BarcodeSheetPdfBuilder.buildA4SheetPdf(
        shopName: widget.shopName,
        queue: List.of(_queue),
        config: cfg,
        showCutGuides: _showCutGuides,
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Barcode Print Queue (65-up A4)')),
      body: LayoutBuilder(
        builder: (_, c) {
          if (c.maxWidth >= 900) {
            return Row(
              children: [
                Expanded(flex: 5, child: builderPane),
                const VerticalDivider(width: 1),
                Expanded(flex: 5, child: previewPane),
              ],
            );
          }
          return Column(
            children: [
              Expanded(flex: 5, child: builderPane),
              const Divider(height: 1),
              Expanded(flex: 4, child: previewPane),
            ],
          );
        },
      ),
    );
  }
}
