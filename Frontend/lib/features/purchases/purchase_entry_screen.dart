/// Multi-item Purchase Entry screen with Supplier GSTIN, Margin %, Smart Round-Off,
/// Amount Paid, Balance Due, and Purchase History tab.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';
import '../suppliers/suppliers_screen.dart';

class _PurchaseLineDraft {
  _PurchaseLineDraft({
    required this.product,
    required this.qtyText,
    required this.costText,
    required this.marginText,
  });

  Product product;
  String qtyText;
  String costText;
  String marginText;
}

class PurchaseEntryScreen extends ConsumerStatefulWidget {
  const PurchaseEntryScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<PurchaseEntryScreen> createState() =>
      _PurchaseEntryScreenState();
}

class _PurchaseEntryScreenState extends ConsumerState<PurchaseEntryScreen> {
  final _billNoCtrl = TextEditingController();
  final _paidCtrl = TextEditingController();
  final _refCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  List<Supplier> _suppliers = [];
  List<Product> _products = [];
  List<PurchaseRecord> _history = [];
  Supplier? _selectedSupplier;
  PaymentMethod _paymentMethod = PaymentMethod.cash;
  PriceRoundMode _roundMode = PriceRoundMode.roundUp5;
  final List<_PurchaseLineDraft> _lines = [];
  bool _saving = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _billNoCtrl.dispose();
    _paidCtrl.dispose();
    _refCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final sups = await widget.env.store.listSuppliers();
    final prods = await widget.env.store.listProducts();
    final hist = await widget.env.store.listPurchases();
    final modeKey = await widget.env.store.getSetting('price_round_mode');
    if (!mounted) return;
    setState(() {
      _suppliers = sups;
      _products = prods;
      _history = hist;
      _roundMode = PriceRoundMode.fromKey(modeKey);
      if (_lines.isEmpty && prods.isNotEmpty) {
        final p = prods.first;
        _lines.add(
          _PurchaseLineDraft(
            product: p,
            qtyText: '10',
            costText: formatRupees(p.costPricePaise, includeSymbol: false),
            marginText: ((p.marginBps > 0 ? p.marginBps : 2500) / 100)
                .toStringAsFixed(0),
          ),
        );
      }
      _loading = false;
    });
  }

  int _lineCostPaise(_PurchaseLineDraft l) {
    try {
      return parseRupeesToPaise(l.costText.trim().isEmpty ? '0' : l.costText);
    } on FormatException {
      return 0;
    }
  }

  int _lineQtyMilli(_PurchaseLineDraft l) {
    try {
      return parseQtyToMilli(l.qtyText.trim().isEmpty ? '0' : l.qtyText);
    } on FormatException {
      return 0;
    }
  }

  int _lineMarginBps(_PurchaseLineDraft l) {
    try {
      return parsePercentToBps(l.marginText);
    } on FormatException {
      return 0;
    }
  }

  int _lineTotalPaise(_PurchaseLineDraft l) =>
      roundDivHalfUp(_lineCostPaise(l) * _lineQtyMilli(l), 1000);

  Future<void> _savePurchase() async {
    if (_lines.isEmpty) return;
    setState(() => _saving = true);
    try {
      final items = _lines.map((l) {
        final cost = _lineCostPaise(l);
        final margin = _lineMarginBps(l);
        final sell = sellingPriceFromMarginBps(
          cost,
          margin,
          roundMode: _roundMode,
        );
        return PurchaseDraftItem(
          productId: l.product.id,
          qtyMilli: _lineQtyMilli(l),
          costPricePaise: cost,
          sellingPricePaise: sell,
          marginBps: margin,
          gstRateBps: l.product.gstRateBps,
          hsnCode: l.product.hsnCode,
        );
      }).toList();

      final totalPaise = _lines.fold<int>(0, (s, l) => s + _lineTotalPaise(l));
      final paidPaise = _paidCtrl.text.trim().isEmpty
          ? 0
          : parseRupeesToPaise(_paidCtrl.text);

      await widget.env.store.recordPurchase(
        actor: widget.user,
        supplierId: _selectedSupplier?.id,
        supplierName: _selectedSupplier?.name ?? 'Unspecified Supplier',
        supplierInvoiceNo: _billNoCtrl.text.trim(),
        items: items,
        paidPaise: paidPaise.clamp(0, totalPaise),
        paymentMethod: _paymentMethod,
        referenceNo: _refCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
      );
      ref.read(dataRevisionProvider.notifier).bump();
      _billNoCtrl.clear();
      _paidCtrl.clear();
      _refCtrl.clear();
      _notesCtrl.clear();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Purchase bill saved, stock & prices updated.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: ShopBillColors.dangerInk,
          content: Text('Purchase error: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final grandTotal = _lines.fold<int>(0, (s, l) => s + _lineTotalPaise(l));
    final inputGst = _lines.fold<int>(
      0,
      (s, l) => s + applyBps(_lineTotalPaise(l), l.product.gstRateBps),
    );
    int paidVal = 0;
    try {
      paidVal = _paidCtrl.text.trim().isEmpty
          ? 0
          : parseRupeesToPaise(_paidCtrl.text);
    } on FormatException {
      paidVal = 0;
    }
    final dueVal = (grandTotal - paidVal).clamp(0, grandTotal);

    return Scaffold(
      appBar: AppBar(title: const Text('Purchase Entry')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : DefaultTabController(
              length: 2,
              child: Column(
                children: [
                  Container(
                    color: ShopBillColors.surface,
                    child: const TabBar(
                      tabs: [
                        Tab(text: 'New Purchase Bill'),
                        Tab(text: 'Purchase History'),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: DropdownButtonFormField<String?>(
                                            initialValue: _selectedSupplier?.id,
                                            decoration: const InputDecoration(
                                              labelText: 'Supplier *',
                                            ),
                                            items: [
                                              const DropdownMenuItem<String?>(
                                                value: null,
                                                child: Text(
                                                  'Select Supplier...',
                                                ),
                                              ),
                                              ..._suppliers.map(
                                                (
                                                  s,
                                                ) => DropdownMenuItem<String?>(
                                                  value: s.id,
                                                  child: Text(
                                                    '${s.name}${s.gstin.isNotEmpty ? ' (${s.gstin})' : ''}',
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            onChanged: (id) {
                                              setState(() {
                                                _selectedSupplier = id == null
                                                    ? null
                                                    : _suppliers.firstWhere(
                                                        (s) => s.id == id,
                                                      );
                                              });
                                            },
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        OutlinedButton(
                                          onPressed: () async {
                                            final sup =
                                                await showSupplierFormDialog(
                                                  context: context,
                                                  env: widget.env,
                                                  actor: widget.user,
                                                );
                                            if (sup != null) {
                                              await _load();
                                              setState(
                                                () => _selectedSupplier = sup,
                                              );
                                            }
                                          },
                                          child: const Text('+ Supplier'),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: _billNoCtrl,
                                            decoration: const InputDecoration(
                                              labelText: 'Supplier Bill No.',
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child:
                                              DropdownButtonFormField<
                                                PriceRoundMode
                                              >(
                                                initialValue: _roundMode,
                                                decoration:
                                                    const InputDecoration(
                                                      labelText:
                                                          'Price Round-Off',
                                                    ),
                                                items: PriceRoundMode.values
                                                    .map(
                                                      (m) => DropdownMenuItem(
                                                        value: m,
                                                        child: Text(m.label),
                                                      ),
                                                    )
                                                    .toList(),
                                                onChanged: (m) {
                                                  if (m != null) {
                                                    setState(
                                                      () => _roundMode = m,
                                                    );
                                                  }
                                                },
                                              ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Purchase Items',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _products.isEmpty
                                      ? null
                                      : () {
                                          final p = _products.first;
                                          setState(() {
                                            _lines.add(
                                              _PurchaseLineDraft(
                                                product: p,
                                                qtyText: '1',
                                                costText: formatRupees(
                                                  p.costPricePaise,
                                                  includeSymbol: false,
                                                ),
                                                marginText:
                                                    ((p.marginBps > 0
                                                                ? p.marginBps
                                                                : 2500) /
                                                            100)
                                                        .toStringAsFixed(0),
                                              ),
                                            );
                                          });
                                        },
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Add Row'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ..._lines.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final l = entry.value;
                              final cost = _lineCostPaise(l);
                              final margin = _lineMarginBps(l);
                              final rawSell = sellingPriceFromMarginBps(
                                cost,
                                margin,
                              );
                              final roundedSell = roundPricePaise(
                                rawSell,
                                _roundMode,
                              );
                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: DropdownButtonFormField<String>(
                                              initialValue: l.product.id,
                                              decoration: const InputDecoration(
                                                labelText: 'Product',
                                              ),
                                              items: _products
                                                  .map(
                                                    (p) => DropdownMenuItem(
                                                      value: p.id,
                                                      child: Text(
                                                        '${p.name}${p.size.isNotEmpty ? ' (${p.size})' : ''}',
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ),
                                                  )
                                                  .toList(),
                                              onChanged: (id) {
                                                if (id == null) return;
                                                final p = _products.firstWhere(
                                                  (x) => x.id == id,
                                                );
                                                setState(() {
                                                  l.product = p;
                                                  l.costText = formatRupees(
                                                    p.costPricePaise,
                                                    includeSymbol: false,
                                                  );
                                                  l.marginText =
                                                      ((p.marginBps > 0
                                                                  ? p.marginBps
                                                                  : 2500) /
                                                              100)
                                                          .toStringAsFixed(0);
                                                });
                                              },
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Remove Row',
                                            onPressed: () => setState(
                                              () => _lines.removeAt(idx),
                                            ),
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              color: ShopBillColors.dangerInk,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextFormField(
                                              key: ValueKey('pq-$idx'),
                                              initialValue: l.qtyText,
                                              onChanged: (v) =>
                                                  setState(() => l.qtyText = v),
                                              decoration: const InputDecoration(
                                                labelText: 'Qty',
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextFormField(
                                              key: ValueKey(
                                                'pc-$idx-${l.product.id}',
                                              ),
                                              initialValue: l.costText,
                                              onChanged: (v) => setState(
                                                () => l.costText = v,
                                              ),
                                              decoration: const InputDecoration(
                                                labelText: 'Cost (₹)',
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextFormField(
                                              key: ValueKey(
                                                'pm-$idx-${l.product.id}',
                                              ),
                                              initialValue: l.marginText,
                                              onChanged: (v) => setState(
                                                () => l.marginText = v,
                                              ),
                                              decoration: const InputDecoration(
                                                labelText: 'Margin %',
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            'New Sell: ${formatRupees(rawSell)} → ${formatRupees(roundedSell)}',
                                            style: tabularNumberStyle.copyWith(
                                              fontSize: 12,
                                              color: ShopBillColors.primary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            'Line: ${formatRupees(_lineTotalPaise(l))}',
                                            style: tabularNumberStyle.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                            const SizedBox(height: 12),
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: _paidCtrl,
                                            onChanged: (_) => setState(() {}),
                                            decoration: const InputDecoration(
                                              labelText: 'Amount Paid Now (₹)',
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child:
                                              DropdownButtonFormField<
                                                PaymentMethod
                                              >(
                                                initialValue: _paymentMethod,
                                                decoration:
                                                    const InputDecoration(
                                                      labelText: 'Pay Mode',
                                                    ),
                                                items: PaymentMethod.values
                                                    .map(
                                                      (m) => DropdownMenuItem(
                                                        value: m,
                                                        child: Text(
                                                          m.name.toUpperCase(),
                                                        ),
                                                      ),
                                                    )
                                                    .toList(),
                                                onChanged: (v) {
                                                  if (v != null) {
                                                    setState(
                                                      () => _paymentMethod = v,
                                                    );
                                                  }
                                                },
                                              ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: TextField(
                                            controller: _refCtrl,
                                            decoration: const InputDecoration(
                                              labelText: 'Ref No. (optional)',
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const Divider(height: 20),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'Est. Input GST: ${formatRupees(inputGst)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontSize: 12,
                                            color: ShopBillColors.muted,
                                          ),
                                        ),
                                        Text(
                                          'Total: ${formatRupees(grandTotal)}   Due: ${formatRupees(dueVal)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: dueVal > 0
                                                ? ShopBillColors.dangerInk
                                                : ShopBillColors.primary,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: FilledButton.icon(
                                        onPressed: (_lines.isEmpty || _saving)
                                            ? null
                                            : _savePurchase,
                                        icon: const Icon(
                                          Icons.save_outlined,
                                          size: 18,
                                        ),
                                        label: const Text('Save Purchase Bill'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        // History tab
                        _history.isEmpty
                            ? const Center(
                                child: Text(
                                  'No purchase bills saved yet.',
                                  style: TextStyle(color: ShopBillColors.muted),
                                ),
                              )
                            : ListView.separated(
                                padding: const EdgeInsets.all(12),
                                itemCount: _history.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (_, i) {
                                  final h = _history[i];
                                  return Card(
                                    child: ListTile(
                                      title: Text(
                                        '${h.purchaseNumber} · ${h.supplierName}',
                                        style: tabularNumberStyle.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      subtitle: Text(
                                        '${h.purchaseDate} · Bill ${h.supplierInvoiceNo.isEmpty ? '-' : h.supplierInvoiceNo} · '
                                        '${h.itemCount} item(s) · Paid ${formatRupees(h.paidPaise)}',
                                        style: tabularNumberStyle.copyWith(
                                          fontSize: 12,
                                        ),
                                      ),
                                      trailing: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            formatRupees(h.totalPaise),
                                            style: tabularNumberStyle.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          if (h.duePaise > 0)
                                            Text(
                                              'Due ${formatRupees(h.duePaise)}',
                                              style: tabularNumberStyle
                                                  .copyWith(
                                                    fontSize: 11,
                                                    color: ShopBillColors
                                                        .dangerInk,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
