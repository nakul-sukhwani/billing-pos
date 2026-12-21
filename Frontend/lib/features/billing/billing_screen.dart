/// Shop-counter POS billing screen: fast scan/search, GST split, due tracking, Save & Print.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/i18n/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../platform/invoice_pdf_renderer.dart';
import '../../state/app_providers.dart';

class BillingScreen extends ConsumerStatefulWidget {
  const BillingScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends ConsumerState<BillingScreen> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  final _discountCtrl = TextEditingController(text: '0');
  final _paidCtrl = TextEditingController();

  List<Product> _products = [];
  List<Customer> _customers = [];
  final List<CartLineDraft> _cart = [];

  Customer? _selectedCustomer;
  DocMode _docMode = DocMode.taxInvoice;
  SupplyType _supplyType = SupplyType.intra;
  DiscountType _billDiscountType = DiscountType.amount;
  PaymentMethod _paymentMethod = PaymentMethod.cash;
  bool _loading = true;
  bool _saving = false;
  bool _loadedShopMode = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _discountCtrl.dispose();
    _paidCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData([String query = '']) async {
    final products = await widget.env.store.listProducts(query: query);
    final customers = await widget.env.store.listCustomers();
    final shop = await widget.env.store.getShop();
    if (!mounted) return;
    setState(() {
      _products = products;
      _customers = customers;
      if (!_loadedShopMode) {
        _docMode = shop.docMode;
        _loadedShopMode = true;
      }
      _loading = false;
    });
  }

  void _addToCart(Product product) {
    final idx = _cart.indexWhere((c) => c.product.id == product.id);
    setState(() {
      if (idx >= 0) {
        final cur = _cart[idx];
        _cart[idx] = cur.copyWith(qtyMilli: cur.qtyMilli + 1000);
      } else {
        _cart.add(CartLineDraft(product: product, qtyMilli: 1000));
      }
    });
  }

  Future<void> _handleSearchSubmit(String value) async {
    final clean = value.trim();
    if (clean.isEmpty) {
      _searchFocus.requestFocus();
      return;
    }
    final exact = await widget.env.store.findByBarcode(clean);
    if (exact != null) {
      _addToCart(exact);
      await SystemSound.play(SystemSoundType.click);
      _searchCtrl.clear();
      await _loadData('');
      if (mounted) _searchFocus.requestFocus();
      return;
    }
    await _loadData(clean);
    // HID scanner fallback: if it looks like a barcode and matched nothing, show non-blocking toast.
    if (mounted &&
        _products.isEmpty &&
        !clean.contains(' ') &&
        clean.length >= 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text('Barcode not found: $clean'),
        ),
      );
      _searchCtrl.clear();
      await _loadData('');
    }
    if (mounted) _searchFocus.requestFocus();
  }

  Future<void> _openCameraScanner() async {
    final scanned = await showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        child: SizedBox(
          width: 360,
          height: 360,
          child: Column(
            children: [
              AppBar(
                title: const Text('Scan Barcode'),
                automaticallyImplyLeading: false,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              Expanded(
                child: MobileScanner(
                  onDetect: (capture) {
                    final code = capture.barcodes.isEmpty
                        ? null
                        : capture.barcodes.first.rawValue;
                    if (code != null && code.isNotEmpty) {
                      Navigator.of(ctx).pop(code);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (scanned != null && scanned.isNotEmpty) {
      await _handleSearchSubmit(scanned);
    }
  }

  BillResult _previewBill() {
    int discVal = 0;
    try {
      discVal = _billDiscountType == DiscountType.percent
          ? parsePercentToBps(_discountCtrl.text)
          : parseRupeesToPaise(
              _discountCtrl.text.trim().isEmpty ? '0' : _discountCtrl.text,
            );
    } on FormatException {
      discVal = 0;
    }
    return calculateBill(
      items: _cart
          .map(
            (c) => LineInput(
              unitPricePaise: c.product.sellingPricePaise,
              qtyMilli: c.qtyMilli,
              gstRateBps: c.product.gstRateBps,
              taxInclusive: c.product.taxInclusive,
              discountType: c.discountType,
              discountValue: c.discountValue,
            ),
          )
          .toList(),
      supplyType: _supplyType,
      docMode: _docMode,
      billDiscountType: _billDiscountType,
      billDiscountValue: discVal,
    );
  }

  Future<void> _saveBill({required bool printAfter}) async {
    if (_cart.isEmpty) return;
    setState(() => _saving = true);
    try {
      final preview = _previewBill();
      final paidText = _paidCtrl.text.trim();
      final paidPaise = paidText.isEmpty
          ? preview.grandTotalPaise
          : parseRupeesToPaise(paidText);

      int discVal = 0;
      if (_discountCtrl.text.trim().isNotEmpty) {
        discVal = _billDiscountType == DiscountType.percent
            ? parsePercentToBps(_discountCtrl.text)
            : parseRupeesToPaise(_discountCtrl.text);
      }

      final templates = await widget.env.store.listTemplates();
      final defaultTpl = templates.where((t) => t.isDefault).isNotEmpty
          ? templates.firstWhere((t) => t.isDefault)
          : (templates.isEmpty ? null : templates.first);
      final shop = await widget.env.store.getShop();
      final posCode = _selectedCustomer?.stateCode ?? shop.stateCode;
      final posName = indianStateCodes[posCode] ?? shop.stateName;

      final saved = await widget.env.store.saveInvoice(
        actor: widget.user,
        cart: List.of(_cart),
        docMode: _docMode,
        supplyType: _supplyType,
        placeOfSupply: '$posCode-$posName',
        customer: _selectedCustomer,
        billDiscountType: _billDiscountType,
        billDiscountValue: discVal,
        paidPaise: paidPaise,
        paymentMethod: _paymentMethod,
        template: defaultTpl,
      );

      if (printAfter && defaultTpl != null) {
        await InvoicePdfRenderer.printInvoice(
          shop: shop,
          invoice: saved,
          template: defaultTpl,
          mediaRootDir: widget.env.mediaDir,
        );
      }

      if (!mounted) return;
      setState(() {
        _cart.clear();
        _discountCtrl.text = '0';
        _paidCtrl.clear();
        _selectedCustomer = null;
      });
      ref.read(dataRevisionProvider.notifier).bump();
      await _loadData(_searchCtrl.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${saved.invoiceNumber} — ${formatRupees(saved.grandTotalPaise)}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: ShopBillColors.dangerInk,
          content: Text('Error saving bill: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(langProvider);
    final s = S(lang);
    final bill = _previewBill();

    final catalogPanel = Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  autofocus: true,
                  onChanged: _loadData,
                  onSubmitted: _handleSearchSubmit,
                  decoration: InputDecoration(
                    hintText: s.t('search_scan'),
                    prefixIcon: const Icon(Icons.search),
                    suffixText: 'F2',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _openCameraScanner,
                icon: const Icon(Icons.qr_code_scanner, size: 18),
                label: Text(s.t('scan_camera')),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _products.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('No products yet.'),
                      const SizedBox(height: 10),
                      if (widget.user.role == UserRole.admin)
                        OutlinedButton(
                          onPressed: () async {
                            await widget.env.store.seedSampleCatalogIfEmpty(
                              widget.user,
                            );
                            await _loadData();
                          },
                          child: Text(s.t('load_samples')),
                        ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: _products.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final p = _products[i];
                    final low = isLowStock(p.stockMilli, p.lowStockThreshold);
                    final displayName =
                        lang == AppLang.hi && p.nameHi.isNotEmpty
                        ? p.nameHi
                        : p.name;
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _addToCart(p),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: ShopBillColors.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: ShopBillColors.ledgerBorder,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$displayName${p.size.isNotEmpty ? ' · ${p.size}' : ''}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${p.barcode.isNotEmpty ? '${p.barcode} · ' : ''}'
                                    'GST ${(p.gstRateBps / 100).toStringAsFixed(0)}% · '
                                    'Stock ${formatQtyMilli(p.stockMilli)} ${p.unit}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: low
                                          ? ShopBillColors.warningInk
                                          : ShopBillColors.muted,
                                      fontWeight: low
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              formatRupees(p.sellingPricePaise),
                              style: tabularNumberStyle.copyWith(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                color: ShopBillColors.primary,
                              ),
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

    final cartPanel = Container(
      color: ShopBillColors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SegmentedButton<DocMode>(
                  segments: [
                    ButtonSegment(
                      value: DocMode.taxInvoice,
                      label: Text(s.t('tax_invoice')),
                    ),
                    ButtonSegment(
                      value: DocMode.billOfSupply,
                      label: Text(s.t('bill_of_supply')),
                    ),
                  ],
                  selected: {_docMode},
                  onSelectionChanged: (sel) =>
                      setState(() => _docMode = sel.first),
                ),
                ChoiceChip(
                  label: Text(
                    _supplyType == SupplyType.intra
                        ? s.t('intra_state')
                        : s.t('inter_state'),
                  ),
                  selected: _supplyType == SupplyType.inter,
                  onSelected: (v) => setState(
                    () => _supplyType = v ? SupplyType.inter : SupplyType.intra,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: DropdownButtonFormField<String?>(
              initialValue: _selectedCustomer?.id,
              decoration: InputDecoration(labelText: s.t('customer')),
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(s.t('walk_in')),
                ),
                ..._customers.map(
                  (c) => DropdownMenuItem<String?>(
                    value: c.id,
                    child: Text(
                      c.duePaise > 0
                          ? '${c.name} (Due ${formatRupees(c.duePaise)})'
                          : c.name,
                    ),
                  ),
                ),
              ],
              onChanged: (id) {
                setState(() {
                  _selectedCustomer = id == null
                      ? null
                      : _customers.where((c) => c.id == id).isEmpty
                      ? null
                      : _customers.firstWhere((c) => c.id == id);
                });
              },
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          Expanded(
            child: _cart.isEmpty
                ? Center(
                    child: Text(
                      s.t('cart_empty'),
                      style: const TextStyle(color: ShopBillColors.muted),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _cart.length,
                    separatorBuilder: (_, _) => const Divider(height: 12),
                    itemBuilder: (_, i) {
                      final line = _cart[i];
                      final lineRes = bill.lines[i];
                      return Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${line.product.name}${line.product.size.isNotEmpty ? ' (${line.product.size})' : ''}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '${line.product.hsnCode.isNotEmpty ? 'HSN ${line.product.hsnCode} · ' : ''}'
                                  '${formatRupees(line.product.sellingPricePaise)}',
                                  style: tabularNumberStyle.copyWith(
                                    fontSize: 12,
                                    color: ShopBillColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () {
                              setState(() {
                                if (line.qtyMilli <= 1000) {
                                  _cart.removeAt(i);
                                } else {
                                  _cart[i] = line.copyWith(
                                    qtyMilli: line.qtyMilli - 1000,
                                  );
                                }
                              });
                            },
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          SizedBox(
                            width: 30,
                            child: Text(
                              formatQtyMilli(line.qtyMilli),
                              textAlign: TextAlign.center,
                              style: tabularNumberStyle.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => setState(
                              () => _cart[i] = line.copyWith(
                                qtyMilli: line.qtyMilli + 1000,
                              ),
                            ),
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                          SizedBox(
                            width: 84,
                            child: Text(
                              formatRupees(lineRes.lineTotalPaise),
                              textAlign: TextAlign.right,
                              style: tabularNumberStyle.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _discountCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: s.t('bill_discount'),
                          suffixText: _billDiscountType == DiscountType.percent
                              ? '%'
                              : '₹',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ToggleButtons(
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 42,
                      ),
                      isSelected: [
                        _billDiscountType == DiscountType.amount,
                        _billDiscountType == DiscountType.percent,
                      ],
                      onPressed: (idx) => setState(
                        () => _billDiscountType = idx == 0
                            ? DiscountType.amount
                            : DiscountType.percent,
                      ),
                      children: const [Text('₹'), Text('%')],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<PaymentMethod>(
                        initialValue: _paymentMethod,
                        decoration: InputDecoration(
                          labelText: s.t('payment_mode'),
                        ),
                        items: PaymentMethod.values
                            .map(
                              (m) => DropdownMenuItem(
                                value: m,
                                child: Text(m.name.toUpperCase()),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _paymentMethod = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _paidCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: s.t('paid_now'),
                          hintText: formatRupees(
                            bill.grandTotalPaise,
                            includeSymbol: false,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_paidCtrl.text.trim().isNotEmpty && _cart.isNotEmpty)
                  Builder(
                    builder: (_) {
                      int? paid;
                      try {
                        paid = parseRupeesToPaise(_paidCtrl.text);
                      } on FormatException {
                        paid = null;
                      }
                      if (paid == null) return const SizedBox.shrink();
                      final diff = paid - bill.grandTotalPaise;
                      final isChange = diff > 0;
                      final isDue = diff < 0;
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          isChange
                              ? 'Change to return: ${formatRupees(diff)}'
                              : isDue
                              ? 'Balance Due: ${formatRupees(-diff)}'
                              : 'Exact payment received',
                          style: tabularNumberStyle.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDue
                                ? ShopBillColors.dangerInk
                                : ShopBillColors.primary,
                          ),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 10),
                _TotalLine(s.t('subtotal'), bill.subtotalPaise),
                if (bill.billDiscountPaise > 0)
                  _TotalLine(s.t('discount'), -bill.billDiscountPaise),
                _TotalLine(s.t('taxable'), bill.taxableTotalPaise),
                if (_docMode == DocMode.taxInvoice && bill.igstPaise > 0)
                  _TotalLine('IGST', bill.igstPaise)
                else if (_docMode == DocMode.taxInvoice) ...[
                  _TotalLine('CGST', bill.cgstPaise),
                  _TotalLine('SGST', bill.sgstPaise),
                ],
                if (bill.roundOffPaise != 0)
                  _TotalLine(s.t('round_off'), bill.roundOffPaise),
                const Divider(height: 12),
                _TotalLine(
                  s.t('grand_total'),
                  bill.grandTotalPaise,
                  emphasized: true,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    OutlinedButton(
                      onPressed: _cart.isEmpty
                          ? null
                          : () => setState(() => _cart.clear()),
                      child: Text(s.t('cancel_bill')),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: (_cart.isEmpty || _saving)
                            ? null
                            : () => _saveBill(printAfter: false),
                        child: Text(s.t('save_bill')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: (_cart.isEmpty || _saving)
                            ? null
                            : () => _saveBill(printAfter: true),
                        child: Text(s.t('save_print')),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final body = LayoutBuilder(
      builder: (_, constraints) {
        if (constraints.maxWidth >= 820) {
          return Row(
            children: [
              Expanded(flex: 3, child: catalogPanel),
              const VerticalDivider(width: 1),
              Expanded(flex: 2, child: cartPanel),
            ],
          );
        }
        return Column(
          children: [
            Expanded(flex: 2, child: catalogPanel),
            const Divider(height: 1),
            Expanded(flex: 3, child: cartPanel),
          ],
        );
      },
    );

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f8): () {
          if (_cart.isNotEmpty && !_saving) _saveBill(printAfter: false);
        },
        const SingleActivator(LogicalKeyboardKey.f9): () {
          if (_cart.isNotEmpty && !_saving) _saveBill(printAfter: true);
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_cart.isNotEmpty) setState(() => _cart.clear());
        },
      },
      child: Focus(autofocus: true, child: body),
    );
  }
}

class _TotalLine extends StatelessWidget {
  const _TotalLine(this.label, this.paise, {this.emphasized = false});
  final String label;
  final int paise;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final style = tabularNumberStyle.copyWith(
      fontSize: emphasized ? 17 : 13,
      fontWeight: emphasized ? FontWeight.w700 : FontWeight.w400,
      color: emphasized ? ShopBillColors.primary : ShopBillColors.ink,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: style.copyWith(
              color: emphasized ? ShopBillColors.ink : ShopBillColors.muted,
            ),
          ),
          Text(formatRupees(paise), style: style),
        ],
      ),
    );
  }
}
