/// Admin dialog to modify a saved (non-cancelled) invoice directly.
/// Recomputes GST totals in real time using pure integer-paise [calculateBill]
/// and saves atomically (reversing old stock movements + posting fresh sales).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';

class _EditableLine {
  _EditableLine({
    this.productId,
    required this.nameCtrl,
    required this.hsnCode,
    required this.unit,
    required this.barcode,
    required this.qtyCtrl,
    required this.rateCtrl,
    required this.discCtrl,
    required this.mrpPaise,
    required this.costPricePaise,
    required this.gstRateBps,
    required this.taxInclusive,
  });

  final String? productId;
  final TextEditingController nameCtrl;
  final String hsnCode;
  final String unit;
  final String barcode;
  final TextEditingController qtyCtrl;
  final TextEditingController rateCtrl;
  final TextEditingController discCtrl;
  final int mrpPaise;
  final int costPricePaise;
  int gstRateBps;
  final bool taxInclusive;

  void dispose() {
    nameCtrl.dispose();
    qtyCtrl.dispose();
    rateCtrl.dispose();
    discCtrl.dispose();
  }
}

Future<Invoice?> showEditInvoiceDialog({
  required BuildContext context,
  required AppEnv env,
  required AppUser actor,
  required Invoice invoice,
}) {
  return showDialog<Invoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _EditInvoiceDialog(env: env, actor: actor, invoice: invoice),
  );
}

class _EditInvoiceDialog extends StatefulWidget {
  const _EditInvoiceDialog({
    required this.env,
    required this.actor,
    required this.invoice,
  });

  final AppEnv env;
  final AppUser actor;
  final Invoice invoice;

  @override
  State<_EditInvoiceDialog> createState() => _EditInvoiceDialogState();
}

class _EditInvoiceDialogState extends State<_EditInvoiceDialog> {
  late final TextEditingController _custNameCtrl;
  late final TextEditingController _custPhoneCtrl;
  late final TextEditingController _custGstinCtrl;
  late final TextEditingController _dateCtrl;
  late final TextEditingController _placeCtrl;
  late final TextEditingController _billDiscCtrl;
  late final TextEditingController _paidCtrl;
  late final TextEditingController _notesCtrl;
  late SupplyType _supplyType;
  late DiscountType _billDiscType;
  late List<_EditableLine> _lines;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final inv = widget.invoice;
    _custNameCtrl = TextEditingController(text: inv.customerName);
    _custPhoneCtrl = TextEditingController(text: inv.customerPhone);
    _custGstinCtrl = TextEditingController(text: inv.customerGstin);
    _dateCtrl = TextEditingController(text: inv.invoiceDate);
    _placeCtrl = TextEditingController(text: inv.placeOfSupply);
    _billDiscType = inv.billDiscountType;
    _billDiscCtrl = TextEditingController(
      text: inv.billDiscountType == DiscountType.amount
          ? formatRupees(inv.billDiscountValue, includeSymbol: false)
          : (inv.billDiscountValue / 100).toStringAsFixed(
              inv.billDiscountValue % 100 == 0 ? 0 : 2,
            ),
    );
    _paidCtrl = TextEditingController(
      text: formatRupees(inv.paidPaise, includeSymbol: false),
    );
    _notesCtrl = TextEditingController(text: inv.notes);
    _supplyType = inv.supplyType;
    _lines = inv.items.map((it) {
      // Saved items store tax-inclusive/exclusive unit price; keep unitPricePaise as entered.
      return _EditableLine(
        productId: it.productId,
        nameCtrl: TextEditingController(text: it.productName),
        hsnCode: it.hsnCode,
        unit: it.unit,
        barcode: it.barcode,
        qtyCtrl: TextEditingController(text: formatQtyMilli(it.qtyMilli)),
        rateCtrl: TextEditingController(
          text: formatRupees(it.unitPricePaise, includeSymbol: false),
        ),
        discCtrl: TextEditingController(
          text: formatRupees(it.discountPaise, includeSymbol: false),
        ),
        mrpPaise: it.mrpPaise,
        costPricePaise: it.costPricePaise,
        gstRateBps: it.gstRateBps,
        taxInclusive: true,
      );
    }).toList();
  }

  @override
  void dispose() {
    for (final c in [
      _custNameCtrl,
      _custPhoneCtrl,
      _custGstinCtrl,
      _dateCtrl,
      _placeCtrl,
      _billDiscCtrl,
      _paidCtrl,
      _notesCtrl,
    ]) {
      c.dispose();
    }
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  int _safePaise(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0;
    try {
      final p = parseRupeesToPaise(t);
      return p < 0 ? 0 : p;
    } on FormatException {
      return 0;
    }
  }

  int _safeQtyMilli(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0;
    try {
      final q = parseQtyToMilli(t);
      return q < 0 ? 0 : q;
    } on FormatException {
      return 0;
    }
  }

  int _safeBillDiscVal() {
    final t = _billDiscCtrl.text.trim();
    if (t.isEmpty) return 0;
    try {
      return _billDiscType == DiscountType.percent
          ? parsePercentToBps(t)
          : parseRupeesToPaise(t);
    } on FormatException {
      return 0;
    }
  }

  List<InvoiceItemEditDraft> _buildDrafts() => _lines
      .map(
        (l) => InvoiceItemEditDraft(
          productId: l.productId,
          productName: l.nameCtrl.text.trim(),
          hsnCode: l.hsnCode,
          unit: l.unit,
          barcode: l.barcode,
          qtyMilli: _safeQtyMilli(l.qtyCtrl.text),
          mrpPaise: l.mrpPaise,
          costPricePaise: l.costPricePaise,
          unitPricePaise: _safePaise(l.rateCtrl.text),
          discountType: DiscountType.amount,
          discountValue: _safePaise(l.discCtrl.text),
          gstRateBps: widget.invoice.docMode == DocMode.billOfSupply
              ? 0
              : l.gstRateBps,
          taxInclusive: l.taxInclusive,
        ),
      )
      .toList();

  BillResult? _previewTotals() {
    final drafts = _buildDrafts();
    if (drafts.isEmpty || drafts.any((d) => d.qtyMilli <= 0)) return null;
    try {
      return calculateBill(
        items: drafts
            .map(
              (d) => LineInput(
                unitPricePaise: d.unitPricePaise,
                qtyMilli: d.qtyMilli,
                gstRateBps: d.gstRateBps,
                taxInclusive: d.taxInclusive,
                discountType: d.discountType,
                discountValue: d.discountValue,
              ),
            )
            .toList(),
        supplyType: _supplyType,
        docMode: widget.invoice.docMode,
        billDiscountType: _billDiscType,
        billDiscountValue: _safeBillDiscVal(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _addProductFromCatalog() async {
    final searchCtrl = TextEditingController();
    List<Product> results = await widget.env.store.listProducts();
    if (!mounted) {
      searchCtrl.dispose();
      return;
    }
    final picked = await showDialog<Product>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Add item from catalog'),
          content: SizedBox(
            width: 440,
            height: 360,
            child: Column(
              children: [
                TextField(
                  controller: searchCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Search name, brand, barcode, HSN…',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                  ),
                  onChanged: (q) async {
                    final next = await widget.env.store.listProducts(query: q);
                    setModal(() => results = next);
                  },
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.separated(
                    itemCount: results.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final p = results[i];
                      return ListTile(
                        dense: true,
                        title: Text(p.name, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          '${p.barcode}${p.brand.isNotEmpty ? ' · ${p.brand}' : ''} · GST ${p.gstRateBps ~/ 100}%',
                        ),
                        trailing: Text(
                          formatRupees(p.sellingPricePaise),
                          style: tabularNumberStyle.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onTap: () => Navigator.pop(ctx, p),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
    searchCtrl.dispose();
    if (picked == null || !mounted) return;
    setState(() {
      _lines.add(
        _EditableLine(
          productId: picked.id,
          nameCtrl: TextEditingController(text: picked.name),
          hsnCode: picked.hsnCode,
          unit: picked.unit,
          barcode: picked.barcode,
          qtyCtrl: TextEditingController(text: '1'),
          rateCtrl: TextEditingController(
            text: formatRupees(picked.sellingPricePaise, includeSymbol: false),
          ),
          discCtrl: TextEditingController(text: '0.00'),
          mrpPaise: picked.mrpPaise,
          costPricePaise: picked.costPricePaise,
          gstRateBps: picked.gstRateBps,
          taxInclusive: picked.taxInclusive,
        ),
      );
    });
  }

  Future<void> _save() async {
    final drafts = _buildDrafts();
    if (drafts.isEmpty) {
      setState(() => _error = 'Invoice must keep at least one item.');
      return;
    }
    if (drafts.any((d) => d.productName.isEmpty || d.qtyMilli <= 0)) {
      setState(
        () => _error = 'Every item needs a name and quantity greater than 0.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.env.store.updateInvoice(
        actor: widget.actor,
        invoiceId: widget.invoice.id,
        items: drafts,
        supplyType: _supplyType,
        placeOfSupply: _placeCtrl.text.trim(),
        invoiceDate: _dateCtrl.text.trim(),
        customerId: widget.invoice.customerId,
        customerName: _custNameCtrl.text.trim(),
        customerPhone: _custPhoneCtrl.text.trim(),
        customerGstin: _custGstinCtrl.text.trim(),
        billDiscountType: _billDiscType,
        billDiscountValue: _safeBillDiscVal(),
        paidPaise: _safePaise(_paidCtrl.text),
        notes: _notesCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(updated);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.sizeOf(context);
    final w = math.min(920.0, mq.width - 28);
    final h = math.min(680.0, mq.height - 48);
    final totals = _previewTotals();
    final paid = _safePaise(_paidCtrl.text);
    final grand = totals?.grandTotalPaise ?? 0;
    final due = math.max(0, grand - paid);
    final isBos = widget.invoice.docMode == DocMode.billOfSupply;

    return Dialog(
      backgroundColor: ShopBillColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: ShopBillColors.ledgerBorder),
      ),
      child: SizedBox(
        width: w,
        height: h,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Edit invoice ${widget.invoice.invoiceNumber}',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: ShopBillColors.ink,
                          ),
                        ),
                        Text(
                          '${isBos ? 'Bill of Supply' : 'Tax Invoice'} · Updates totals, stock, and dues',
                          style: const TextStyle(
                            fontSize: 12,
                            color: ShopBillColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: ShopBillColors.ledgerBorder),

            // Body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Buyer & invoice metadata
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: 220,
                          child: TextField(
                            controller: _custNameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Customer name',
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 150,
                          child: TextField(
                            controller: _custPhoneCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Phone',
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 170,
                          child: TextField(
                            controller: _custGstinCtrl,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              labelText: 'Customer GSTIN',
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: TextField(
                            controller: _dateCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Date (YYYY-MM-DD)',
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 140,
                          child: DropdownButtonFormField<SupplyType>(
                            initialValue: _supplyType,
                            decoration: const InputDecoration(
                              labelText: 'Supply type',
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: SupplyType.intra,
                                child: Text('Intra-state'),
                              ),
                              DropdownMenuItem(
                                value: SupplyType.inter,
                                child: Text('Inter-state'),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _supplyType = v);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 180,
                          child: TextField(
                            controller: _placeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Place of supply',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Line items header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Items (${_lines.length})',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: ShopBillColors.ink,
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _saving ? null : _addProductFromCatalog,
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add item'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    for (var i = 0; i < _lines.length; i++) ...[
                      _LineEditorRow(
                        line: _lines[i],
                        isBos: isBos,
                        onChanged: () => setState(() {}),
                        onRemove: () => setState(() {
                          final removed = _lines.removeAt(i);
                          removed.dispose();
                        }),
                      ),
                      const SizedBox(height: 8),
                    ],

                    const Divider(
                      height: 24,
                      color: ShopBillColors.ledgerBorder,
                    ),

                    // Discount, paid, notes + live totals
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.start,
                      children: [
                        SizedBox(
                          width: 120,
                          child: DropdownButtonFormField<DiscountType>(
                            initialValue: _billDiscType,
                            decoration: const InputDecoration(
                              labelText: 'Bill disc type',
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: DiscountType.amount,
                                child: Text('Amount (₹)'),
                              ),
                              DropdownMenuItem(
                                value: DiscountType.percent,
                                child: Text('Percent (%)'),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _billDiscType = v);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 120,
                          child: TextField(
                            controller: _billDiscCtrl,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Bill discount',
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: TextField(
                            controller: _paidCtrl,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Paid (₹)',
                              isDense: true,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 220,
                          child: TextField(
                            controller: _notesCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Notes',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: ShopBillColors.dangerInk,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            const Divider(height: 1, color: ShopBillColors.ledgerBorder),
            Container(
              color: ShopBillColors.subtleRow,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: totals == null
                        ? const Text(
                            'Fix item quantities to preview totals.',
                            style: TextStyle(
                              fontSize: 12,
                              color: ShopBillColors.muted,
                            ),
                          )
                        : Wrap(
                            spacing: 14,
                            runSpacing: 4,
                            children: [
                              Text(
                                'Taxable ${formatRupees(totals.taxableTotalPaise)}',
                                style: tabularNumberStyle.copyWith(
                                  fontSize: 12,
                                ),
                              ),
                              if (!isBos && _supplyType == SupplyType.intra)
                                Text(
                                  'CGST+SGST ${formatRupees(totals.cgstPaise + totals.sgstPaise)}',
                                  style: tabularNumberStyle.copyWith(
                                    fontSize: 12,
                                  ),
                                ),
                              if (!isBos && _supplyType == SupplyType.inter)
                                Text(
                                  'IGST ${formatRupees(totals.igstPaise)}',
                                  style: tabularNumberStyle.copyWith(
                                    fontSize: 12,
                                  ),
                                ),
                              Text(
                                'Total ${formatRupees(grand)}',
                                style: tabularNumberStyle.copyWith(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: ShopBillColors.primary,
                                ),
                              ),
                              Text(
                                'Due ${formatRupees(due)}',
                                style: tabularNumberStyle.copyWith(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: due > 0
                                      ? ShopBillColors.dangerInk
                                      : ShopBillColors.muted,
                                ),
                              ),
                            ],
                          ),
                  ),
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save changes'),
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

class _LineEditorRow extends StatelessWidget {
  const _LineEditorRow({
    required this.line,
    required this.isBos,
    required this.onChanged,
    required this.onRemove,
  });

  final _EditableLine line;
  final bool isBos;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: ShopBillColors.subtleRow,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ShopBillColors.ledgerBorder),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: TextField(
              controller: line.nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Item name',
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 72,
            child: TextField(
              controller: line.qtyCtrl,
              onChanged: (_) => onChanged(),
              decoration: const InputDecoration(
                labelText: 'Qty',
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 92,
            child: TextField(
              controller: line.rateCtrl,
              onChanged: (_) => onChanged(),
              decoration: const InputDecoration(
                labelText: 'Rate (₹)',
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 84,
            child: TextField(
              controller: line.discCtrl,
              onChanged: (_) => onChanged(),
              decoration: const InputDecoration(
                labelText: 'Disc (₹)',
                isDense: true,
              ),
            ),
          ),
          if (!isBos) ...[
            const SizedBox(width: 8),
            SizedBox(
              width: 84,
              child: DropdownButtonFormField<int>(
                initialValue:
                    const [0, 500, 1200, 1800, 2800].contains(line.gstRateBps)
                    ? line.gstRateBps
                    : 0,
                decoration: const InputDecoration(
                  labelText: 'GST',
                  isDense: true,
                ),
                items: const [0, 500, 1200, 1800, 2800]
                    .map(
                      (b) => DropdownMenuItem(
                        value: b,
                        child: Text('${b ~/ 100}%'),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    line.gstRateBps = v;
                    onChanged();
                  }
                },
              ),
            ),
          ],
          IconButton(
            tooltip: 'Remove item',
            onPressed: onRemove,
            icon: const Icon(
              Icons.delete_outline,
              size: 18,
              color: ShopBillColors.dangerInk,
            ),
          ),
        ],
      ),
    );
  }
}
