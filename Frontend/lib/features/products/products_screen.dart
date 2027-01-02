/// Product catalog with grouped HSN/GST, Size, auto-barcode, Code-128 preview,
/// wholesaler purchase entry, and launcher for the 65-label A4 Barcode Print Queue.
library;

import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/i18n/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';
import '../purchases/purchase_entry_screen.dart';
import '../suppliers/suppliers_screen.dart';
import 'barcode_print_screen.dart';
import 'product_import_dialog.dart';

class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  final _searchCtrl = TextEditingController();
  List<Product> _products = [];
  List<ProductGroup> _groups = [];
  List<Supplier> _suppliers = [];
  PriceRoundMode _defaultRoundMode = PriceRoundMode.roundUp5;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load([String query = '']) async {
    final rows = await widget.env.store.listProducts(query: query);
    final groups = await widget.env.store.listProductGroups();
    final sups = await widget.env.store.listSuppliers();
    final modeKey = await widget.env.store.getSetting('price_round_mode');
    if (!mounted) return;
    setState(() {
      _products = rows;
      _groups = groups;
      _suppliers = sups;
      _defaultRoundMode = PriceRoundMode.fromKey(modeKey);
      _loading = false;
    });
  }

  Future<ProductGroup?> _createGroupDialog() async {
    final nameCtrl = TextEditingController();
    final hsnCtrl = TextEditingController();
    int gstBps = 500;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('New Product Group (HSN)'),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Group Name * (e.g. Silk Sarees)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: hsnCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Unique HSN / SAC * (e.g. 5407)',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: gstBps,
                  decoration: const InputDecoration(labelText: 'Default GST %'),
                  items: const [0, 500, 1200, 1800, 2800]
                      .map(
                        (b) => DropdownMenuItem(
                          value: b,
                          child: Text('${b ~/ 100}%'),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setModal(() => gstBps = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create Group'),
            ),
          ],
        ),
      ),
    );

    ProductGroup? created;
    if (ok == true) {
      try {
        created = await widget.env.store.createProductGroup(
          actor: widget.user,
          groupName: nameCtrl.text,
          hsnCode: hsnCtrl.text,
          defaultGstRateBps: gstBps,
        );
        await _load(_searchCtrl.text);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: ShopBillColors.dangerInk,
              content: Text('$e'),
            ),
          );
        }
      }
    }
    nameCtrl.dispose();
    hsnCtrl.dispose();
    return created;
  }

  Future<void> _editProduct([Product? existing]) async {
    final groups = List<ProductGroup>.from(_groups);
    final suppliers = List<Supplier>.from(_suppliers);
    String? selectedGroupId = existing?.groupId;
    String? selectedSupplierId = existing?.supplierId;
    PriceRoundMode roundMode = _defaultRoundMode;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final nameHiCtrl = TextEditingController(text: existing?.nameHi ?? '');
    final printNameCtrl = TextEditingController(
      text: existing?.printName ?? '',
    );
    final brandCtrl = TextEditingController(text: existing?.brand ?? '');
    final categoryCtrl = TextEditingController(
      text: existing?.category ?? 'General',
    );
    final barcodeCtrl = TextEditingController(text: existing?.barcode ?? '');
    final hsnCtrl = TextEditingController(text: existing?.hsnCode ?? '');
    final unitCtrl = TextEditingController(text: existing?.unit ?? 'PCS');
    final sizeCtrl = TextEditingController(text: existing?.size ?? '');
    final mrpCtrl = TextEditingController(
      text: existing != null
          ? formatRupees(existing.mrpPaise, includeSymbol: false)
          : '0',
    );
    final costCtrl = TextEditingController(
      text: existing != null
          ? formatRupees(existing.costPricePaise, includeSymbol: false)
          : '0',
    );
    final marginCtrl = TextEditingController(
      text: existing != null && existing.marginBps > 0
          ? (existing.marginBps / 100).toStringAsFixed(0)
          : '0',
    );
    final spCtrl = TextEditingController(
      text: existing != null
          ? formatRupees(existing.sellingPricePaise, includeSymbol: false)
          : '0',
    );
    final stockCtrl = TextEditingController(text: '0');
    int gstBps = existing?.gstRateBps ?? 500;
    String pricePreviewNote = '';

    void recalcFromMargin(void Function(VoidCallback) setModal) {
      int cost = 0;
      int margin = 0;
      try {
        cost = parseRupeesToPaise(
          costCtrl.text.trim().isEmpty ? '0' : costCtrl.text,
        );
        margin = parsePercentToBps(marginCtrl.text);
      } on FormatException {
        return;
      }
      if (cost <= 0 || margin <= 0) {
        setModal(() => pricePreviewNote = '');
        return;
      }
      final raw = sellingPriceFromMarginBps(cost, margin);
      final rounded = roundPricePaise(raw, roundMode);
      spCtrl.text = formatRupees(rounded, includeSymbol: false);
      setModal(() {
        pricePreviewNote = raw == rounded
            ? 'Cost ${formatRupees(cost)} + ${(margin / 100).toStringAsFixed(1)}% = ${formatRupees(rounded)}'
            : 'Raw ${formatRupees(raw)} → Rounded ${formatRupees(rounded)}';
      });
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text(existing == null ? 'Add Product' : 'Edit Product'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          initialValue:
                              groups.any((g) => g.id == selectedGroupId)
                              ? selectedGroupId
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Product Group / HSN',
                          ),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('None / Manual HSN'),
                            ),
                            ...groups.map(
                              (g) => DropdownMenuItem<String?>(
                                value: g.id,
                                child: Text(
                                  '${g.groupName} (HSN ${g.hsnCode} · ${g.defaultGstRateBps ~/ 100}%)',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (id) {
                            setModal(() {
                              selectedGroupId = id;
                              if (id != null) {
                                final match = groups.firstWhere(
                                  (g) => g.id == id,
                                );
                                hsnCtrl.text = match.hsnCode;
                                gstBps = match.defaultGstRateBps;
                              }
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () async {
                          final g = await _createGroupDialog();
                          if (g != null) {
                            setModal(() {
                              groups.add(g);
                              selectedGroupId = g.id;
                              hsnCtrl.text = g.hsnCode;
                              gstBps = g.defaultGstRateBps;
                            });
                          }
                        },
                        child: const Text('+ Group'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          initialValue:
                              suppliers.any((s) => s.id == selectedSupplierId)
                              ? selectedSupplierId
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Supplier (optional)',
                          ),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('None / Direct'),
                            ),
                            ...suppliers.map(
                              (s) => DropdownMenuItem<String?>(
                                value: s.id,
                                child: Text(
                                  s.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (id) =>
                              setModal(() => selectedSupplierId = id),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () async {
                          final sup = await showSupplierFormDialog(
                            context: ctx,
                            env: widget.env,
                            actor: widget.user,
                          );
                          if (sup != null) {
                            setModal(() {
                              suppliers.add(sup);
                              selectedSupplierId = sup.id;
                            });
                            await _load(_searchCtrl.text);
                          }
                        },
                        child: const Text('+ Supplier'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Product Name *',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: printNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Print Name (optional)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: brandCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Brand (optional)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: categoryCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Group / Category (e.g. SAREES, SUITPC)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: nameHiCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Hindi Name (optional)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: barcodeCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Barcode (auto if blank)',
                            helperText: 'e.g. 5407001',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: hsnCtrl,
                          decoration: const InputDecoration(
                            labelText: 'HSN / SAC',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: sizeCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Size (optional)',
                            hintText: 'Free, XL, 6.3m',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: unitCtrl,
                          decoration: const InputDecoration(labelText: 'Unit'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: gstBps,
                          decoration: const InputDecoration(labelText: 'GST %'),
                          items: const [0, 500, 1200, 1800, 2800]
                              .map(
                                (b) => DropdownMenuItem(
                                  value: b,
                                  child: Text('${b ~/ 100}%'),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setModal(() => gstBps = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: costCtrl,
                          onChanged: (_) => recalcFromMargin(setModal),
                          decoration: const InputDecoration(
                            labelText: 'Cost (₹)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: marginCtrl,
                          onChanged: (_) => recalcFromMargin(setModal),
                          decoration: const InputDecoration(
                            labelText: 'Margin %',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: spCtrl,
                          onChanged: (_) {
                            try {
                              final c = parseRupeesToPaise(
                                costCtrl.text.trim().isEmpty
                                    ? '0'
                                    : costCtrl.text,
                              );
                              final sp = parseRupeesToPaise(
                                spCtrl.text.trim().isEmpty ? '0' : spCtrl.text,
                              );
                              if (c > 0 && sp > 0) {
                                marginCtrl.text = (marginBpsOnCost(c, sp) / 100)
                                    .toStringAsFixed(1);
                              }
                            } on FormatException {
                              // Ignore intermediate input.
                            }
                            setModal(() => pricePreviewNote = '');
                          },
                          decoration: const InputDecoration(
                            labelText: 'Sell (₹)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: mrpCtrl,
                          decoration: const InputDecoration(
                            labelText: 'MRP (₹)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<PriceRoundMode>(
                          initialValue: roundMode,
                          decoration: const InputDecoration(
                            labelText: 'Price Round-Off',
                          ),
                          items: PriceRoundMode.values
                              .map(
                                (m) => DropdownMenuItem(
                                  value: m,
                                  child: Text(
                                    m.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (m) {
                            if (m != null) {
                              roundMode = m;
                              recalcFromMargin(setModal);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  if (pricePreviewNote.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        pricePreviewNote,
                        style: tabularNumberStyle.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: ShopBillColors.primary,
                        ),
                      ),
                    ),
                  ],
                  if (existing == null) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: stockCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Opening Stock',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && nameCtrl.text.trim().isNotEmpty) {
      try {
        await widget.env.store.upsertProduct(
          actor: widget.user,
          product: Product(
            id: existing?.id ?? '',
            shopId: widget.user.shopId,
            groupId: selectedGroupId,
            supplierId: selectedSupplierId,
            name: nameCtrl.text.trim(),
            nameHi: nameHiCtrl.text.trim(),
            printName: printNameCtrl.text.trim(),
            brand: brandCtrl.text.trim(),
            category: categoryCtrl.text.trim().isEmpty
                ? 'General'
                : categoryCtrl.text.trim(),
            barcode: barcodeCtrl.text.trim(),
            size: sizeCtrl.text.trim(),
            hsnCode: hsnCtrl.text.trim(),
            unit: unitCtrl.text.trim().isEmpty ? 'PCS' : unitCtrl.text.trim(),
            gstRateBps: gstBps,
            mrpPaise: parseRupeesToPaise(mrpCtrl.text),
            costPricePaise: parseRupeesToPaise(costCtrl.text),
            sellingPricePaise: parseRupeesToPaise(spCtrl.text),
            marginBps: parsePercentToBps(
              marginCtrl.text.trim().isEmpty ? '0' : marginCtrl.text,
            ),
          ),
          openingStockMilli:
              existing == null && (double.tryParse(stockCtrl.text) ?? 0) > 0
              ? parseQtyToMilli(stockCtrl.text)
              : 0,
        );
        await _load(_searchCtrl.text);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ShopBillColors.dangerInk,
            content: Text('$e'),
          ),
        );
      }
    }
    for (final c in [
      nameCtrl,
      nameHiCtrl,
      printNameCtrl,
      brandCtrl,
      categoryCtrl,
      barcodeCtrl,
      hsnCtrl,
      unitCtrl,
      sizeCtrl,
      mrpCtrl,
      costCtrl,
      marginCtrl,
      spCtrl,
      stockCtrl,
    ]) {
      c.dispose();
    }
  }

  Future<void> _openPrintQueue([Product? initialProduct]) async {
    final shop = await widget.env.store.getShop();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BarcodePrintScreen(
          env: widget.env,
          shopName: shop.name,
          initialProduct: initialProduct,
        ),
      ),
    );
  }

  Future<void> _importExcel() async {
    final result = await pickAndImportProducts(
      context: context,
      env: widget.env,
      actor: widget.user,
    );
    if (result == null || !mounted) return;
    ref.read(dataRevisionProvider.notifier).bump();
    await _load(_searchCtrl.text);
    if (!mounted) return;
    final parts = <String>[
      if (result.createdCount > 0) '${result.createdCount} added',
      if (result.updatedCount > 0) '${result.updatedCount} updated',
      if (result.skippedCount > 0) '${result.skippedCount} skipped',
      if (result.errorCount > 0) '${result.errorCount} with errors skipped',
    ];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          parts.isEmpty
              ? 'No products changed.'
              : 'Import complete: ${parts.join(', ')}.',
        ),
      ),
    );
  }

  Future<void> _recordPurchase() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PurchaseEntryScreen(env: widget.env, user: widget.user),
      ),
    );
    await _load(_searchCtrl.text);
  }

  void _showBarcode(Product p) {
    final code = p.barcode.isNotEmpty
        ? p.barcode
        : (p.hsnCode.isNotEmpty ? '${p.hsnCode}001' : 'SB001');
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BarcodeWidget(
              barcode: Barcode.code128(),
              data: code,
              width: 240,
              height: 80,
            ),
            const SizedBox(height: 8),
            Text(
              '${p.hsnCode.isNotEmpty ? 'HSN ${p.hsnCode} · ' : ''}'
              '${p.size.isNotEmpty ? 'Size ${p.size} · ' : ''}'
              'MRP ${formatRupees(p.mrpPaise)}',
              style: tabularNumberStyle,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _openPrintQueue(p);
            },
            icon: const Icon(Icons.print_outlined, size: 16),
            label: const Text('Print on 65-up Sheet'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(langProvider));
    final isAdmin = widget.user.role == UserRole.admin;

    return Column(
      children: [
        Container(
          color: ShopBillColors.surface,
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: _load,
                  decoration: const InputDecoration(
                    hintText: 'Search name, brand, group, HSN, barcode...',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _openPrintQueue(),
                icon: const Icon(Icons.qr_code_2, size: 18),
                label: const Text('Print Labels (65-up)'),
              ),
              if (isAdmin) ...[
                OutlinedButton.icon(
                  onPressed: _importExcel,
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('Import Excel / CSV'),
                ),
                OutlinedButton(
                  onPressed: _recordPurchase,
                  child: Text(s.t('purchase_entry')),
                ),
                FilledButton.icon(
                  onPressed: () => _editProduct(),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(s.t('add_product')),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _products.isEmpty
              ? const Center(
                  child: Text(
                    'No products yet. Add a product group or product to begin.',
                    style: TextStyle(color: ShopBillColors.muted),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _products.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final p = _products[i];
                    final low = isLowStock(p.stockMilli, p.lowStockThreshold);
                    final margin = marginBpsOnCost(
                      p.costPricePaise,
                      p.sellingPricePaise,
                    );
                    return Card(
                      color: low
                          ? ShopBillColors.warningBg
                          : ShopBillColors.surface,
                      child: ListTile(
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${p.name}${p.size.isNotEmpty ? ' · ${p.size}' : ''}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (p.groupName.isNotEmpty ||
                                (p.category.isNotEmpty &&
                                    p.category != 'General'))
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: ShopBillColors.sidebarActive
                                      .withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  p.groupName.isNotEmpty
                                      ? p.groupName
                                      : p.category,
                                  style: const TextStyle(
                                    color: ShopBillColors.sidebar,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            if (low)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: ShopBillColors.warningInk,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  s.t('low_stock'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        subtitle: Text(
                          '${p.barcode} · '
                          '${p.brand.isNotEmpty ? '${p.brand} · ' : ''}'
                          'HSN ${p.hsnCode} · GST ${(p.gstRateBps / 100).toStringAsFixed(0)}% · '
                          '${p.supplierName.isNotEmpty ? '${p.supplierName} · ' : ''}'
                          'Cost ${formatRupees(p.costPricePaise)} · Margin ${(margin / 100).toStringAsFixed(1)}% · '
                          'Stock ${formatQtyMilli(p.stockMilli)} ${p.unit}',
                          style: tabularNumberStyle.copyWith(fontSize: 12),
                        ),
                        trailing: Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              formatRupees(p.sellingPricePaise),
                              style: tabularNumberStyle.copyWith(
                                fontWeight: FontWeight.w700,
                                color: ShopBillColors.primary,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Barcode',
                              icon: const Icon(Icons.qr_code_2),
                              onPressed: () => _showBarcode(p),
                            ),
                            if (isAdmin)
                              IconButton(
                                tooltip: 'Edit',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _editProduct(p),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
