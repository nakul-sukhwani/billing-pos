/// Minimal, uncluttered Invoice Workbench (progressive disclosure).
/// Every feature from `docs/INVOICE_SCREEN_FEATURES.md` stays 1 click away.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/theme/app_theme.dart';
import '../../platform/invoice_pdf_renderer.dart';
import '../../state/app_providers.dart';

const List<String> _units = ['PCS', 'MTR', 'SET', 'KG', 'GM', 'LTR', 'BOX'];
const List<int> _gstRatesBps = [0, 500, 1200, 1800, 2800];

class BillingScreen extends ConsumerStatefulWidget {
  const BillingScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<BillingScreen> createState() => _BillingScreenState();
}

class _HeldBill {
  _HeldBill({
    required this.label,
    required this.cart,
    required this.customer,
    required this.docMode,
    required this.customerName,
  });
  final String label;
  final List<CartLineDraft> cart;
  final Customer? customer;
  final DocMode docMode;
  final String customerName;
}

class _BillingScreenState extends ConsumerState<BillingScreen> {
  // Header controllers
  final _invNoCtrl = TextEditingController();
  final _customerNameCtrl = TextEditingController(text: 'CASH');
  final _contactCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _shippingAddrCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();

  // Particulars controllers
  final _barcodeCtrl = TextEditingController();
  final _barcodeFocus = FocusNode();
  final _itemNameCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController(text: '1');
  final _priceCtrl = TextEditingController();
  final _mrpCtrl = TextEditingController();
  final _discPctCtrl = TextEditingController(text: '0');
  final _descCtrl = TextEditingController();
  final _tagCtrl = TextEditingController();

  // Footer controllers
  final _billDiscCtrl = TextEditingController(text: '0');
  final _refCtrl = TextEditingController();
  final _shippingChargeCtrl = TextEditingController(text: '0');
  final _deliveryTermsCtrl = TextEditingController();
  final _privateRemarksCtrl = TextEditingController();

  // Split payments (Payment 1 always visible, Payment 2 behind "+ Split")
  final List<TextEditingController> _payAmtCtrls = [
    TextEditingController(),
    TextEditingController(),
  ];
  final List<TextEditingController> _payTxnCtrls = [
    TextEditingController(),
    TextEditingController(),
  ];
  final List<PaymentMethod> _payModes = [PaymentMethod.cash, PaymentMethod.upi];
  final List<DateTime> _payDates = [DateTime.now(), DateTime.now()];

  // Data
  Shop? _shop;
  List<Product> _products = [];
  List<Customer> _customers = [];
  List<AppUser> _staff = [];
  final List<CartLineDraft> _cart = [];
  final List<_HeldBill> _heldBills = [];

  // Progressive disclosure toggles (minimal default!)
  bool _showMoreHeader = false;
  bool _showMoreItem = false;
  bool _showSplitPay = false;
  bool _showAddlDiscount = false;
  bool _showShippingCharge = false;
  bool _showNotes = false;

  // Header state
  DocMode _docMode = DocMode.taxInvoice;
  DateTime _invoiceDate = DateTime.now();
  DateTime _dueDate = DateTime.now();
  String _posCode = '09';
  bool _isCustomerAc = false;
  String _priceTier = 'Retail';
  Customer? _selectedCustomer;
  String? _soldByName;

  // Entry bar state
  Product? _draftProduct;
  String _draftUnit = 'PCS';
  int _draftGstBps = 500;
  bool _useItemTag = true;
  DiscountType _billDiscountType = DiscountType.amount;

  bool _loading = true;
  bool _saving = false;
  bool _loadedShopDefaults = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    for (final c in [
      _invNoCtrl,
      _customerNameCtrl,
      _contactCtrl,
      _addressCtrl,
      _shippingAddrCtrl,
      _gstinCtrl,
      _barcodeCtrl,
      _itemNameCtrl,
      _qtyCtrl,
      _priceCtrl,
      _mrpCtrl,
      _discPctCtrl,
      _descCtrl,
      _tagCtrl,
      _billDiscCtrl,
      _refCtrl,
      _shippingChargeCtrl,
      _deliveryTermsCtrl,
      _privateRemarksCtrl,
      ..._payAmtCtrls,
      ..._payTxnCtrls,
    ]) {
      c.dispose();
    }
    _barcodeFocus.dispose();
    super.dispose();
  }

  String _fmtIso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _fmtDisplayDate(DateTime d) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]} ${d.year}';
  }

  SupplyType get _supplyType => _shop != null && _posCode != _shop!.stateCode
      ? SupplyType.inter
      : SupplyType.intra;

  Future<void> _loadData() async {
    final products = await widget.env.store.listProducts();
    final customers = await widget.env.store.listCustomers();
    final shop = await widget.env.store.getShop();
    final users = await widget.env.store.listUsers();
    if (!mounted) return;
    setState(() {
      _products = products;
      _customers = customers;
      _shop = shop;
      _staff = users;
      if (!_loadedShopDefaults) {
        _docMode = shop.docMode;
        _posCode = shop.stateCode;
        _deliveryTermsCtrl.text = shop.termsText;
        _soldByName = widget.user.fullName;
        _loadedShopDefaults = true;
      }
      _loading = false;
    });
  }

  void _populateDraftFromProduct(Product p) {
    setState(() {
      _draftProduct = p;
      _itemNameCtrl.text = p.name;
      _barcodeCtrl.text = p.barcode;
      _tagCtrl.text = p.barcode;
      _draftUnit = _units.contains(p.unit) ? p.unit : 'PCS';
      _draftGstBps = _gstRatesBps.contains(p.gstRateBps) ? p.gstRateBps : 500;
      _qtyCtrl.text = '1';
      _priceCtrl.text = formatRupees(p.sellingPricePaise, includeSymbol: false);
      _mrpCtrl.text = formatRupees(p.mrpPaise, includeSymbol: false);
      _discPctCtrl.text = '0';
      _descCtrl.text = p.size;
    });
  }

  void _clearDraft() {
    setState(() {
      _draftProduct = null;
      _barcodeCtrl.clear();
      _itemNameCtrl.clear();
      _qtyCtrl.text = '1';
      _priceCtrl.clear();
      _mrpCtrl.clear();
      _discPctCtrl.text = '0';
      _descCtrl.clear();
      _tagCtrl.clear();
    });
    _barcodeFocus.requestFocus();
  }

  void _addProductInstant(Product p) {
    final idx = _cart.indexWhere(
      (c) =>
          !c.isCharge &&
          c.product.id == p.id &&
          c.description.isEmpty &&
          c.discountValue == 0 &&
          c.unitPricePaiseOverride == null,
    );
    setState(() {
      if (idx >= 0) {
        final cur = _cart[idx];
        _cart[idx] = cur.copyWith(qtyMilli: cur.qtyMilli + 1000);
      } else {
        _cart.add(CartLineDraft(product: p, qtyMilli: 1000, tag: p.barcode));
      }
    });
  }

  Future<void> _handleBarcodeSubmit(String raw) async {
    final clean = raw.trim();
    if (clean.isEmpty) {
      _barcodeFocus.requestFocus();
      return;
    }
    final exact = await widget.env.store.findByBarcode(clean);
    if (exact != null) {
      _addProductInstant(exact);
      await SystemSound.play(SystemSoundType.click);
      _barcodeCtrl.clear();
      if (mounted) _barcodeFocus.requestFocus();
      return;
    }
    final q = clean.toLowerCase();
    final matches = _products
        .where(
          (p) =>
              p.name.toLowerCase().contains(q) ||
              p.barcode.toLowerCase().contains(q) ||
              p.hsnCode.toLowerCase().contains(q),
        )
        .toList();
    if (matches.length == 1) {
      _populateDraftFromProduct(matches.first);
    } else if (matches.isNotEmpty) {
      await _openCatalogPicker(initialQuery: clean);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text('Barcode not found: $clean'),
        ),
      );
      _barcodeCtrl.clear();
    }
    if (mounted) _barcodeFocus.requestFocus();
  }

  int _parseDraftAmountPaise() {
    try {
      final qtyMilli = parseQtyToMilli(
        _qtyCtrl.text.trim().isEmpty ? '1' : _qtyCtrl.text,
      );
      final pricePaise = parseRupeesToPaise(
        _priceCtrl.text.trim().isEmpty ? '0' : _priceCtrl.text,
      );
      final discBps = parsePercentToBps(
        _discPctCtrl.text.trim().isEmpty ? '0' : _discPctCtrl.text,
      );
      final gross = roundDivHalfUp(pricePaise * qtyMilli, 1000);
      return gross - applyBps(gross, discBps.clamp(0, 10000));
    } on FormatException {
      return 0;
    }
  }

  void _addDraftLine() {
    final name = _itemNameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select or enter an item first.')),
      );
      return;
    }
    int qtyMilli;
    int pricePaise;
    int mrpPaise;
    int discBps;
    try {
      qtyMilli = parseQtyToMilli(
        _qtyCtrl.text.trim().isEmpty ? '1' : _qtyCtrl.text,
      );
      pricePaise = parseRupeesToPaise(
        _priceCtrl.text.trim().isEmpty ? '0' : _priceCtrl.text,
      );
      mrpPaise = _mrpCtrl.text.trim().isEmpty
          ? pricePaise
          : parseRupeesToPaise(_mrpCtrl.text);
      discBps = _discPctCtrl.text.trim().isEmpty
          ? 0
          : parsePercentToBps(_discPctCtrl.text);
    } on FormatException catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Invalid number: ${e.message}')));
      return;
    }

    final baseProduct =
        _draftProduct ??
        Product(
          id: '',
          shopId: widget.user.shopId,
          name: name,
          unit: _draftUnit,
          barcode: _tagCtrl.text.trim(),
          gstRateBps: _docMode == DocMode.billOfSupply ? 0 : _draftGstBps,
          mrpPaise: mrpPaise,
          costPricePaise: 0,
          sellingPricePaise: pricePaise,
          taxInclusive: true,
        );

    setState(() {
      _cart.add(
        CartLineDraft(
          product: baseProduct,
          qtyMilli: qtyMilli,
          discountType: DiscountType.percent,
          discountValue: discBps,
          tag: _tagCtrl.text.trim().isNotEmpty
              ? _tagCtrl.text.trim()
              : baseProduct.barcode,
          description: _descCtrl.text.trim(),
          unitPricePaiseOverride: pricePaise,
          gstRateBpsOverride: _docMode == DocMode.billOfSupply
              ? 0
              : _draftGstBps,
          unitOverride: _draftUnit,
          isCharge: _draftProduct == null,
        ),
      );
    });
    _clearDraft();
  }

  int _parseShippingPaise() {
    if (!_showShippingCharge) return 0;
    try {
      final raw = _shippingChargeCtrl.text.trim();
      return raw.isEmpty ? 0 : parseRupeesToPaise(raw);
    } on FormatException {
      return 0;
    }
  }

  List<CartLineDraft> _effectiveCartWithShipping() {
    final ship = _parseShippingPaise();
    if (ship <= 0) return _cart;
    return [
      ..._cart,
      CartLineDraft(
        product: Product(
          id: '__shipping__',
          shopId: widget.user.shopId,
          name: 'Shipping / Freight',
          unit: 'JOB',
          mrpPaise: ship,
          costPricePaise: 0,
          sellingPricePaise: ship,
          gstRateBps: 0,
          taxInclusive: false,
        ),
        qtyMilli: 1000,
        isCharge: true,
      ),
    ];
  }

  BillResult _previewBill() {
    int discVal = 0;
    if (_showAddlDiscount) {
      try {
        discVal = _billDiscountType == DiscountType.percent
            ? parsePercentToBps(_billDiscCtrl.text)
            : parseRupeesToPaise(
                _billDiscCtrl.text.trim().isEmpty ? '0' : _billDiscCtrl.text,
              );
      } on FormatException {
        discVal = 0;
      }
    }
    return calculateBill(
      items: _effectiveCartWithShipping()
          .map(
            (c) => LineInput(
              unitPricePaise: c.effectiveUnitPricePaise,
              qtyMilli: c.qtyMilli,
              gstRateBps: c.effectiveGstRateBps,
              taxInclusive: c.isCharge ? false : c.product.taxInclusive,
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

  int _totalEnteredPaymentPaise() {
    var sum = 0;
    for (var i = 0; i < (_showSplitPay ? 2 : 1); i++) {
      final raw = _payAmtCtrls[i].text.trim();
      if (raw.isEmpty) continue;
      try {
        sum += parseRupeesToPaise(raw);
      } on FormatException {
        // ignore intermediate typing
      }
    }
    return sum;
  }

  Future<void> _pickDate(
    DateTime current,
    ValueChanged<DateTime> onPicked,
  ) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) onPicked(picked);
  }

  Future<void> _openCreditPeriodDialog() async {
    final days = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Credit Period'),
        children: [0, 7, 15, 30, 45, 60]
            .map(
              (d) => SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, d),
                child: Text(d == 0 ? 'Due Same Day' : '+$d Days'),
              ),
            )
            .toList(),
      ),
    );
    if (days != null) {
      setState(() => _dueDate = _invoiceDate.add(Duration(days: days)));
    }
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
      await _handleBarcodeSubmit(scanned);
    }
  }

  Future<void> _openCatalogPicker({String initialQuery = ''}) async {
    final searchCtrl = TextEditingController(text: initialQuery);
    final chosen = await showDialog<Product>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final q = searchCtrl.text.trim().toLowerCase();
          final filtered = q.isEmpty
              ? _products
              : _products
                    .where(
                      (p) =>
                          p.name.toLowerCase().contains(q) ||
                          p.barcode.toLowerCase().contains(q) ||
                          p.hsnCode.toLowerCase().contains(q) ||
                          p.groupName.toLowerCase().contains(q),
                    )
                    .toList();
          return AlertDialog(
            title: const Text('Select Product'),
            content: SizedBox(
              width: 540,
              height: 400,
              child: Column(
                children: [
                  TextField(
                    controller: searchCtrl,
                    autofocus: true,
                    onChanged: (_) => setModal(() {}),
                    decoration: const InputDecoration(
                      hintText: 'Search name, barcode, HSN or group...',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('No matching products.'))
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final p = filtered[i];
                              return ListTile(
                                title: Text(
                                  '${p.name}${p.size.isNotEmpty ? ' · ${p.size}' : ''}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  '${p.barcode} · HSN ${p.hsnCode} · Stock ${formatQtyMilli(p.stockMilli)} ${p.unit}',
                                ),
                                trailing: Text(
                                  formatRupees(p.sellingPricePaise),
                                  style: tabularNumberStyle.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: ShopBillColors.primary,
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
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (chosen != null) _populateDraftFromProduct(chosen);
  }

  Future<void> _openCalculator({required bool forDiscount}) async {
    final aCtrl = TextEditingController(
      text: forDiscount
          ? '0'
          : (_priceCtrl.text.trim().isEmpty ? '0' : _priceCtrl.text),
    );
    final bCtrl = TextEditingController(
      text: forDiscount ? '0' : (_draftGstBps / 100).toStringAsFixed(0),
    );
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          forDiscount ? 'Discount % Calculator' : 'Price / GST Calculator',
        ),
        content: SizedBox(
          width: 300,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: aCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: forDiscount
                      ? 'Discount Amount (₹)'
                      : 'Base Price (₹)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: forDiscount ? 'Line Price (₹)' : 'Add GST (%)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final a = double.tryParse(aCtrl.text.trim()) ?? 0;
              final b = double.tryParse(bCtrl.text.trim()) ?? 0;
              if (forDiscount) {
                final line = b <= 0
                    ? (double.tryParse(_priceCtrl.text) ?? 0)
                    : b;
                final pct = line > 0 ? (a / line) * 100 : 0;
                Navigator.pop(ctx, pct.toStringAsFixed(2));
              } else {
                Navigator.pop(ctx, (a * (1 + b / 100)).toStringAsFixed(2));
              }
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    aCtrl.dispose();
    bCtrl.dispose();
    if (result != null) {
      setState(() {
        if (forDiscount) {
          _discPctCtrl.text = result;
        } else {
          _priceCtrl.text = result;
        }
      });
    }
  }

  Future<void> _openQuickAddProduct() async {
    final nameCtrl = TextEditingController(text: _itemNameCtrl.text.trim());
    final priceCtrl = TextEditingController(text: _priceCtrl.text.trim());
    final mrpCtrl = TextEditingController(text: _mrpCtrl.text.trim());
    final hsnCtrl = TextEditingController();
    final created = await showDialog<Product>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quick Add Product'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Product Name *'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Sale Price (₹) *',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: mrpCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(labelText: 'MRP (₹)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: hsnCtrl,
                decoration: const InputDecoration(labelText: 'HSN Code'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty ||
                  priceCtrl.text.trim().isEmpty) {
                return;
              }
              final pPaise = parseRupeesToPaise(priceCtrl.text);
              final mPaise = mrpCtrl.text.trim().isEmpty
                  ? pPaise
                  : parseRupeesToPaise(mrpCtrl.text);
              final saved = await widget.env.store.upsertProduct(
                actor: widget.user,
                product: Product(
                  id: '',
                  shopId: widget.user.shopId,
                  name: nameCtrl.text.trim(),
                  hsnCode: hsnCtrl.text.trim(),
                  gstRateBps: _docMode == DocMode.billOfSupply
                      ? 0
                      : _draftGstBps,
                  mrpPaise: mPaise,
                  costPricePaise: 0,
                  sellingPricePaise: pPaise,
                ),
              );
              if (ctx.mounted) Navigator.pop(ctx, saved);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    priceCtrl.dispose();
    mrpCtrl.dispose();
    hsnCtrl.dispose();
    if (created != null) {
      await _loadData();
      _populateDraftFromProduct(created);
    }
  }

  void _holdCurrentBill() {
    if (_cart.isEmpty) return;
    setState(() {
      _heldBills.add(
        _HeldBill(
          label:
              '${_customerNameCtrl.text.trim().isEmpty ? 'CASH' : _customerNameCtrl.text.trim()} · ${_cart.length} item(s)',
          cart: List.of(_cart),
          customer: _selectedCustomer,
          docMode: _docMode,
          customerName: _customerNameCtrl.text,
        ),
      );
      _cart.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Bill held. Tap Hold icon to recall.')),
    );
  }

  Future<void> _recallHeldBill() async {
    if (_heldBills.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('No held bills.')));
      return;
    }
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Recall Held Bill'),
        children: [
          for (var i = 0; i < _heldBills.length; i++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, i),
              child: Text(_heldBills[i].label),
            ),
        ],
      ),
    );
    if (picked != null) {
      final h = _heldBills.removeAt(picked);
      setState(() {
        _cart
          ..clear()
          ..addAll(h.cart);
        _selectedCustomer = h.customer;
        _docMode = h.docMode;
        _customerNameCtrl.text = h.customerName;
      });
    }
  }

  Future<void> _saveBill({required bool printAfter}) async {
    final LicenseStatus license;
    try {
      license = await ref.read(licenseStatusProvider.future);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: ShopBillColors.dangerInk,
          content: Text(
            'Could not verify license status. Open Settings -> Cloud Sync.',
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    if (!license.canWrite) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: ShopBillColors.dangerInk,
          content: Text(
            '${license.message} Open Settings -> Cloud Sync to activate.',
          ),
        ),
      );
      return;
    }
    if (_cart.isEmpty) return;
    final gstin = _gstinCtrl.text.trim().toUpperCase();
    if (_docMode == DocMode.taxInvoice &&
        gstin.isNotEmpty &&
        !isValidGstin(gstin)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: ShopBillColors.dangerInk,
          content: Text('Invalid Customer GSTIN format (15 characters).'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final preview = _previewBill();
      final splitDrafts = <InvoicePaymentDraft>[];
      final count = _showSplitPay ? 2 : 1;
      for (var i = 0; i < count; i++) {
        final raw = _payAmtCtrls[i].text.trim();
        if (raw.isEmpty) continue;
        final amt = parseRupeesToPaise(raw);
        if (amt > 0) {
          splitDrafts.add(
            InvoicePaymentDraft(
              paymentDate: _fmtIso(_payDates[i]),
              method: _payModes[i],
              amountPaise: amt,
              referenceNo: _payTxnCtrls[i].text.trim(),
            ),
          );
        }
      }

      int discVal = 0;
      if (_showAddlDiscount && _billDiscCtrl.text.trim().isNotEmpty) {
        discVal = _billDiscountType == DiscountType.percent
            ? parsePercentToBps(_billDiscCtrl.text)
            : parseRupeesToPaise(_billDiscCtrl.text);
      }

      final templates = await widget.env.store.listTemplates();
      final defaultTpl = templates.where((t) => t.isDefault).isNotEmpty
          ? templates.firstWhere((t) => t.isDefault)
          : (templates.isEmpty ? null : templates.first);
      final shop = _shop ?? await widget.env.store.getShop();
      final posName = indianStateCodes[_posCode] ?? shop.stateName;

      final metaNotes = <String>[
        if (_priceTier != 'Retail') 'Tier: $_priceTier',
        if (_soldByName != null && _soldByName!.isNotEmpty)
          'Sold By: $_soldByName',
        if (_dueDate.isAfter(_invoiceDate)) 'Due: ${_fmtIso(_dueDate)}',
        if (_shippingAddrCtrl.text.trim().isNotEmpty)
          'Ship To: ${_shippingAddrCtrl.text.trim()}',
        if (_refCtrl.text.trim().isNotEmpty) 'Ref: ${_refCtrl.text.trim()}',
        if (_privateRemarksCtrl.text.trim().isNotEmpty)
          '[Private] ${_privateRemarksCtrl.text.trim()}',
      ].join(' | ');

      final saved = await widget.env.store.saveInvoice(
        actor: widget.user,
        cart: _effectiveCartWithShipping(),
        docMode: _docMode,
        supplyType: _supplyType,
        placeOfSupply: '$_posCode-$posName',
        invoiceDate: _fmtIso(_invoiceDate),
        customInvoiceNumber: _invNoCtrl.text.trim().isEmpty
            ? null
            : _invNoCtrl.text.trim(),
        customer: _isCustomerAc ? _selectedCustomer : null,
        customerNameOverride: _customerNameCtrl.text.trim(),
        customerPhoneOverride: _contactCtrl.text.trim(),
        customerGstinOverride: _docMode == DocMode.taxInvoice ? gstin : '',
        billDiscountType: _billDiscountType,
        billDiscountValue: discVal,
        paidPaise: splitDrafts.isEmpty ? preview.grandTotalPaise : 0,
        paymentMethod: _payModes[0],
        payments: splitDrafts,
        referenceNo: _refCtrl.text.trim(),
        termsOverride: _deliveryTermsCtrl.text.trim(),
        notes: metaNotes,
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
        _invNoCtrl.clear();
        _billDiscCtrl.text = '0';
        _shippingChargeCtrl.text = '0';
        _refCtrl.clear();
        _privateRemarksCtrl.clear();
        _payAmtCtrls[0].clear();
        _payAmtCtrls[1].clear();
        _payTxnCtrls[0].clear();
        _payTxnCtrls[1].clear();
        _showAddlDiscount = false;
        _showShippingCharge = false;
        _showSplitPay = false;
      });
      ref.read(dataRevisionProvider.notifier).bump();
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${saved.invoiceNumber} — ${formatRupees(saved.grandTotalPaise)}',
          ),
        ),
      );
      _barcodeFocus.requestFocus();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: ShopBillColors.dangerInk,
          content: Text('Error saving invoice: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bill = _previewBill();
    final totalQtyMilli = _cart.fold<int>(0, (s, c) => s + c.qtyMilli);
    final noAmtEntered =
        _payAmtCtrls[0].text.trim().isEmpty &&
        (!_showSplitPay || _payAmtCtrls[1].text.trim().isEmpty);
    final effectivePaid = noAmtEntered
        ? bill.grandTotalPaise
        : _totalEnteredPaymentPaise();
    final balancePaise = bill.grandTotalPaise - effectivePaid;
    final isNonGst = _docMode == DocMode.billOfSupply;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _barcodeFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f8): () {
          if (_cart.isNotEmpty && !_saving) _saveBill(printAfter: false);
        },
        const SingleActivator(LogicalKeyboardKey.f9): () {
          if (_cart.isNotEmpty && !_saving) _saveBill(printAfter: true);
        },
      },
      child: Focus(
        autofocus: true,
        child: Container(
          color: ShopBillColors.paper,
          child: Column(
            children: [
              // 1. Slim Top Invoice Bar (+ expandable details)
              _buildTopBar(isNonGst),
              // 2. Clean Single-Row Item Entry Strip (+ expandable details)
              _buildItemEntryBar(isNonGst),
              // 3. Full-Width Breathing Line-Item Ledger Table
              Expanded(child: _buildLedgerTable(bill)),
              // 4. Calm 2-Column Footer (Payment & Options | Totals)
              _buildFooter(bill, totalQtyMilli),
              // 5. Sticky Action Bar
              _buildActionBar(totalQtyMilli, balancePaise),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------- 1. Top Invoice Bar ----------------

  Widget _buildTopBar(bool isNonGst) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: ShopBillColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ShopBillColors.ledgerBorder),
      ),
      child: Column(
        children: [
          Row(
            children: [
              _PillToggle<DocMode>(
                value: _docMode,
                options: const [
                  (DocMode.taxInvoice, 'GST'),
                  (DocMode.billOfSupply, 'Non GST'),
                ],
                onChanged: (v) => setState(() => _docMode = v),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: _isCustomerAc
                    ? DropdownButtonFormField<String?>(
                        initialValue: _selectedCustomer?.id,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Customer',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                        items: _customers
                            .map(
                              (c) => DropdownMenuItem<String?>(
                                value: c.id,
                                child: Text(
                                  c.duePaise > 0
                                      ? '${c.name} · Due ${formatRupees(c.duePaise)}'
                                      : c.name,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (id) {
                          final found = _customers.where((c) => c.id == id);
                          if (found.isEmpty) return;
                          final c = found.first;
                          setState(() {
                            _selectedCustomer = c;
                            _customerNameCtrl.text = c.name;
                            _contactCtrl.text = c.phone;
                            _addressCtrl.text = c.address;
                            _gstinCtrl.text = c.gstin;
                            if (indianStateCodes.containsKey(c.stateCode)) {
                              _posCode = c.stateCode;
                            }
                          });
                        },
                      )
                    : TextField(
                        controller: _customerNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Customer',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              _SubtleTag(
                label: isNonGst
                    ? '0% Tax'
                    : _supplyType == SupplyType.inter
                    ? 'IGST'
                    : 'CGST + SGST',
                tone: _supplyType == SupplyType.inter && !isNonGst
                    ? ShopBillColors.warningInk
                    : ShopBillColors.sidebar,
                bg: _supplyType == SupplyType.inter && !isNonGst
                    ? ShopBillColors.warningBg
                    : ShopBillColors.subtleRow,
              ),
              const SizedBox(width: 10),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _pickDate(
                  _invoiceDate,
                  (d) => setState(() => _invoiceDate = d),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: ShopBillColors.subtleRow,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: ShopBillColors.ledgerBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.calendar_today,
                        size: 14,
                        color: ShopBillColors.muted,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _fmtDisplayDate(_invoiceDate),
                        style: tabularNumberStyle.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: ShopBillColors.sidebar,
                ),
                onPressed: () =>
                    setState(() => _showMoreHeader = !_showMoreHeader),
                icon: Icon(
                  _showMoreHeader ? Icons.expand_less : Icons.tune,
                  size: 17,
                ),
                label: Text(_showMoreHeader ? 'Less' : 'Details'),
              ),
            ],
          ),
          if (_showMoreHeader) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1),
            ),
            Row(
              children: [
                _PillToggle<bool>(
                  value: _isCustomerAc,
                  options: const [(false, 'Cash A/c'), (true, 'Customer A/c')],
                  onChanged: (v) {
                    setState(() {
                      _isCustomerAc = v;
                      if (!v) {
                        _selectedCustomer = null;
                        _customerNameCtrl.text = 'CASH';
                      }
                    });
                  },
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _invNoCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Invoice No.',
                      hintText: 'Auto',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: indianStateCodes.containsKey(_posCode)
                        ? _posCode
                        : '09',
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Place of Supply',
                      isDense: true,
                    ),
                    items: indianStateCodes.entries
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.key,
                            child: Text('${e.key} - ${e.value}'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _posCode = v);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () => _pickDate(
                      _dueDate,
                      (d) => setState(() => _dueDate = d),
                    ),
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Due Date',
                        isDense: true,
                        suffixIcon: IconButton(
                          tooltip: 'Credit Period',
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.schedule, size: 16),
                          onPressed: _openCreditPeriodDialog,
                        ),
                      ),
                      child: Text(
                        _fmtDisplayDate(_dueDate),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 120,
                  child: DropdownButtonFormField<String>(
                    initialValue: _priceTier,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Tier',
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(value: 'Retail', child: Text('Retail')),
                      DropdownMenuItem(
                        value: 'Wholesale',
                        child: Text('Wholesale'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _priceTier = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _contactCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Contact No.',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _addressCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Billing Address',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _shippingAddrCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Shipping Address (optional)',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _gstinCtrl,
                    enabled: !isNonGst,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: 'Customer GSTIN',
                      isDense: true,
                      filled: isNonGst,
                      fillColor: ShopBillColors.subtleRow,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ---------------- 2. Item Entry Bar ----------------

  Widget _buildItemEntryBar(bool isNonGst) {
    final lineAmt = _parseDraftAmountPaise();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: ShopBillColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ShopBillColors.ledgerBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 155,
                child: TextField(
                  controller: _barcodeCtrl,
                  focusNode: _barcodeFocus,
                  autofocus: true,
                  onSubmitted: _handleBarcodeSubmit,
                  decoration: const InputDecoration(
                    labelText: 'Barcode (F2)',
                    isDense: true,
                    filled: true,
                    fillColor: ShopBillColors.warningBg,
                    prefixIcon: Icon(Icons.qr_code_2, size: 18),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _itemNameCtrl,
                  onSubmitted: (_) => _openCatalogPicker(
                    initialQuery: _itemNameCtrl.text.trim(),
                  ),
                  decoration: InputDecoration(
                    labelText: 'Item Name',
                    isDense: true,
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Browse Catalog',
                          icon: const Icon(Icons.search, size: 18),
                          onPressed: () => _openCatalogPicker(
                            initialQuery: _itemNameCtrl.text.trim(),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Quick Add Product',
                          icon: const Icon(Icons.add_box_outlined, size: 18),
                          onPressed: _openQuickAddProduct,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 72,
                child: TextField(
                  controller: _qtyCtrl,
                  onChanged: (_) => setState(() {}),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Qty',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _priceCtrl,
                  onChanged: (_) => setState(() {}),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Rate (₹)',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 82,
                child: TextField(
                  controller: _discPctCtrl,
                  onChanged: (_) => setState(() {}),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Disc %',
                    isDense: true,
                  ),
                ),
              ),
              if (!isNonGst) ...[
                const SizedBox(width: 10),
                SizedBox(
                  width: 84,
                  child: DropdownButtonFormField<int>(
                    initialValue: _draftGstBps,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'GST %',
                      isDense: true,
                    ),
                    items: _gstRatesBps
                        .map(
                          (bps) => DropdownMenuItem(
                            value: bps,
                            child: Text('${(bps / 100).toStringAsFixed(0)}%'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _draftGstBps = v);
                    },
                  ),
                ),
              ],
              const SizedBox(width: 14),
              SizedBox(
                width: 96,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'AMOUNT',
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 0.4,
                        color: ShopBillColors.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      formatRupees(lineAmt),
                      style: tabularNumberStyle.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: ShopBillColors.sidebar,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                height: 44,
                child: FilledButton.icon(
                  onPressed: _addDraftLine,
                  style: FilledButton.styleFrom(
                    backgroundColor: ShopBillColors.sidebar,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: ShopBillColors.muted,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: () => setState(() => _showMoreItem = !_showMoreItem),
                icon: Icon(
                  _showMoreItem ? Icons.expand_less : Icons.add,
                  size: 14,
                ),
                label: Text(
                  _showMoreItem
                      ? 'Hide extra item fields'
                      : 'Unit · MRP · Tag / Note · Calculators',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          if (_showMoreItem) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                _PillToggle<bool>(
                  value: _useItemTag,
                  options: const [(true, 'Tag'), (false, 'Code')],
                  onChanged: (v) => setState(() => _useItemTag = v),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 90,
                  child: DropdownButtonFormField<String>(
                    initialValue: _draftUnit,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Unit',
                      isDense: true,
                    ),
                    items: _units
                        .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _draftUnit = v);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 105,
                  child: TextField(
                    controller: _mrpCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'MRP (₹)',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: _tagCtrl,
                    decoration: InputDecoration(
                      labelText: _useItemTag ? 'Item Tag' : 'Item Code',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _descCtrl,
                    onSubmitted: (_) => _addDraftLine(),
                    decoration: const InputDecoration(
                      labelText: 'Description / Size',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => _openCalculator(forDiscount: false),
                  icon: const Icon(Icons.calculate_outlined, size: 15),
                  label: const Text('GST Calc'),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: () => _openCalculator(forDiscount: true),
                  icon: const Icon(Icons.percent, size: 15),
                  label: const Text('Disc Calc'),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  // ---------------- 3. Full-Width Ledger Table ----------------

  Widget _buildLedgerTable(BillResult bill) {
    const headerStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.4,
      color: ShopBillColors.sidebar,
    );

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      decoration: BoxDecoration(
        color: ShopBillColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ShopBillColors.ledgerBorder),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Column(
          children: [
            // Full-width edge-to-edge soft ledger header (zero white notch!)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFFECEAE2),
                border: Border(
                  bottom: BorderSide(color: ShopBillColors.ledgerBorder),
                ),
              ),
              child: const Row(
                children: [
                  SizedBox(width: 34, child: Text('#', style: headerStyle)),
                  Expanded(flex: 4, child: Text('ITEM', style: headerStyle)),
                  Expanded(flex: 2, child: Text('TAG', style: headerStyle)),
                  SizedBox(
                    width: 108,
                    child: Text(
                      'QTY',
                      textAlign: TextAlign.center,
                      style: headerStyle,
                    ),
                  ),
                  SizedBox(
                    width: 56,
                    child: Text(
                      'UNIT',
                      textAlign: TextAlign.center,
                      style: headerStyle,
                    ),
                  ),
                  SizedBox(
                    width: 90,
                    child: Text(
                      'RATE',
                      textAlign: TextAlign.right,
                      style: headerStyle,
                    ),
                  ),
                  SizedBox(
                    width: 68,
                    child: Text(
                      'DISC',
                      textAlign: TextAlign.right,
                      style: headerStyle,
                    ),
                  ),
                  SizedBox(
                    width: 90,
                    child: Text(
                      'NET',
                      textAlign: TextAlign.right,
                      style: headerStyle,
                    ),
                  ),
                  SizedBox(
                    width: 102,
                    child: Text(
                      'TAXABLE AMT',
                      textAlign: TextAlign.right,
                      style: headerStyle,
                    ),
                  ),
                  SizedBox(width: 36),
                ],
              ),
            ),
            Expanded(
              child: _cart.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.receipt_long_outlined,
                            size: 32,
                            color: ShopBillColors.muted.withAlpha(120),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Scan a barcode or search an item to start billing',
                            style: TextStyle(
                              color: ShopBillColors.muted,
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Press F2 to focus barcode · F8 to Save · F9 to Save & Print',
                            style: TextStyle(
                              color: ShopBillColors.muted,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: _cart.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final line = _cart[i];
                        final res = bill.lines[i];
                        final netUnitPaise = line.qtyMilli > 0
                            ? roundDivHalfUp(
                                res.taxablePaise * 1000,
                                line.qtyMilli,
                              )
                            : 0;
                        final discLabel =
                            line.discountType == DiscountType.percent
                            ? (line.discountValue == 0
                                  ? '—'
                                  : '${(line.discountValue / 100).toStringAsFixed(1)}%')
                            : (line.discountValue == 0
                                  ? '—'
                                  : formatRupees(line.discountValue));
                        return Container(
                          color: i.isEven
                              ? ShopBillColors.surface
                              : ShopBillColors.subtleRow,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 34,
                                child: Text(
                                  '${i + 1}',
                                  style: tabularNumberStyle.copyWith(
                                    color: ShopBillColors.muted,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 4,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      line.product.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    if (line.description.isNotEmpty)
                                      Text(
                                        line.description,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: ShopBillColors.muted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  line.tag.isNotEmpty
                                      ? line.tag
                                      : (line.product.barcode.isEmpty
                                            ? '—'
                                            : line.product.barcode),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: ShopBillColors.muted,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 108,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 28,
                                        minHeight: 28,
                                      ),
                                      icon: const Icon(
                                        Icons.remove_circle_outline,
                                        size: 17,
                                        color: ShopBillColors.muted,
                                      ),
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
                                    ),
                                    SizedBox(
                                      width: 34,
                                      child: Text(
                                        formatQtyMilli(line.qtyMilli),
                                        textAlign: TextAlign.center,
                                        style: tabularNumberStyle.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 28,
                                        minHeight: 28,
                                      ),
                                      icon: const Icon(
                                        Icons.add_circle_outline,
                                        size: 17,
                                        color: ShopBillColors.sidebar,
                                      ),
                                      onPressed: () => setState(
                                        () => _cart[i] = line.copyWith(
                                          qtyMilli: line.qtyMilli + 1000,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                width: 56,
                                child: Text(
                                  line.effectiveUnit,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: ShopBillColors.muted,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 90,
                                child: Text(
                                  formatRupees(line.effectiveUnitPricePaise),
                                  textAlign: TextAlign.right,
                                  style: tabularNumberStyle.copyWith(
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 68,
                                child: Text(
                                  discLabel,
                                  textAlign: TextAlign.right,
                                  style: tabularNumberStyle.copyWith(
                                    fontSize: 12.5,
                                    color: ShopBillColors.muted,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 90,
                                child: Text(
                                  formatRupees(netUnitPaise),
                                  textAlign: TextAlign.right,
                                  style: tabularNumberStyle.copyWith(
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 102,
                                child: Text(
                                  formatRupees(res.taxablePaise),
                                  textAlign: TextAlign.right,
                                  style: tabularNumberStyle.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 36,
                                child: IconButton(
                                  tooltip: 'Remove line',
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  icon: const Icon(
                                    Icons.close,
                                    size: 16,
                                    color: ShopBillColors.muted,
                                  ),
                                  onPressed: () =>
                                      setState(() => _cart.removeAt(i)),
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
      ),
    );
  }

  // ---------------- 4. Calm 2-Column Footer ----------------

  Widget _buildFooter(BillResult bill, int totalQtyMilli) {
    final shipPaise = _parseShippingPaise();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShopBillColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ShopBillColors.ledgerBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left: Payment + lightweight option links
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildPaymentRow(0, bill.grandTotalPaise),
                if (_showSplitPay) ...[
                  const SizedBox(height: 8),
                  _buildPaymentRow(1, 0),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _OptionLink(
                      label: _showSplitPay
                          ? 'Remove 2nd payment'
                          : '+ Split payment',
                      active: _showSplitPay,
                      onTap: () =>
                          setState(() => _showSplitPay = !_showSplitPay),
                    ),
                    _OptionLink(
                      label: _showAddlDiscount ? '− Discount' : '+ Discount',
                      active: _showAddlDiscount,
                      onTap: () => setState(
                        () => _showAddlDiscount = !_showAddlDiscount,
                      ),
                    ),
                    _OptionLink(
                      label: _showShippingCharge ? '− Shipping' : '+ Shipping',
                      active: _showShippingCharge,
                      onTap: () => setState(
                        () => _showShippingCharge = !_showShippingCharge,
                      ),
                    ),
                    _OptionLink(
                      label: _showNotes ? '− Notes / Terms' : '+ Notes / Terms',
                      active: _showNotes,
                      onTap: () => setState(() => _showNotes = !_showNotes),
                    ),
                  ],
                ),
                if (_showAddlDiscount || _showShippingCharge) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (_showAddlDiscount) ...[
                        SizedBox(
                          width: 150,
                          child: TextField(
                            controller: _billDiscCtrl,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: "Add'l Discount",
                              isDense: true,
                              suffixText:
                                  _billDiscountType == DiscountType.percent
                                  ? '%'
                                  : '₹',
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _PillToggle<DiscountType>(
                          value: _billDiscountType,
                          options: const [
                            (DiscountType.amount, '₹'),
                            (DiscountType.percent, '%'),
                          ],
                          onChanged: (v) =>
                              setState(() => _billDiscountType = v),
                        ),
                        const SizedBox(width: 12),
                      ],
                      if (_showShippingCharge)
                        SizedBox(
                          width: 160,
                          child: TextField(
                            controller: _shippingChargeCtrl,
                            onChanged: (_) => setState(() {}),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Shipping (₹)',
                              isDense: true,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (_showNotes) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _deliveryTermsCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Delivery Terms',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _privateRemarksCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Private Remarks (not printed)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 140,
                        child: TextField(
                          controller: _refCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Ref No.',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 160,
                        child: DropdownButtonFormField<String>(
                          initialValue:
                              _staff.any((u) => u.fullName == _soldByName)
                              ? _soldByName
                              : null,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Sold By',
                            isDense: true,
                          ),
                          items: _staff
                              .map(
                                (u) => DropdownMenuItem(
                                  value: u.fullName,
                                  child: Text(u.fullName),
                                ),
                              )
                              .toList(),
                          onChanged: (v) => setState(() => _soldByName = v),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 24),
          // Right: Clean Totals Stack
          SizedBox(
            width: 260,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TotalLine('Sub Total', bill.subtotalPaise),
                if (bill.itemDiscountPaise > 0)
                  _TotalLine('Item Discount', -bill.itemDiscountPaise),
                if (bill.billDiscountPaise > 0)
                  _TotalLine("Add'l Discount", -bill.billDiscountPaise),
                if (shipPaise > 0) _TotalLine('Shipping', shipPaise),
                if (_docMode == DocMode.taxInvoice && bill.igstPaise > 0)
                  _TotalLine('IGST', bill.igstPaise)
                else if (_docMode == DocMode.taxInvoice &&
                    (bill.cgstPaise + bill.sgstPaise) > 0) ...[
                  _TotalLine('CGST', bill.cgstPaise),
                  _TotalLine('SGST', bill.sgstPaise),
                ],
                if (bill.roundOffPaise != 0)
                  _TotalLine('Round Off', bill.roundOffPaise),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Divider(height: 1),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'TOTAL',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: ShopBillColors.ink,
                      ),
                    ),
                    Text(
                      formatRupees(bill.grandTotalPaise),
                      style: tabularNumberStyle.copyWith(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: ShopBillColors.sidebar,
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
  }

  Widget _buildPaymentRow(int index, int grandTotalHintPaise) {
    final isCash = _payModes[index] == PaymentMethod.cash;
    return Row(
      children: [
        SizedBox(
          width: 118,
          child: DropdownButtonFormField<PaymentMethod>(
            initialValue: _payModes[index],
            isExpanded: true,
            decoration: InputDecoration(
              labelText: index == 0 ? 'Payment' : 'Payment 2',
              isDense: true,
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
              if (v != null) setState(() => _payModes[index] = v);
            },
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 145,
          child: TextField(
            controller: _payAmtCtrls[index],
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Amount (₹)',
              hintText: index == 0
                  ? formatRupees(grandTotalHintPaise, includeSymbol: false)
                  : '0',
              isDense: true,
            ),
          ),
        ),
        if (!isCash || _payTxnCtrls[index].text.isNotEmpty) ...[
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _payTxnCtrls[index],
              decoration: const InputDecoration(
                labelText: 'Txn. / Ref ID',
                isDense: true,
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ---------------- 5. Sticky Bottom Action Bar ----------------

  Widget _buildActionBar(int totalQtyMilli, int balancePaise) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: ShopBillColors.surface,
        border: Border(top: BorderSide(color: ShopBillColors.ledgerBorder)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Calculator',
            icon: const Icon(Icons.calculate_outlined, size: 20),
            onPressed: () => _openCalculator(forDiscount: false),
          ),
          IconButton(
            tooltip: 'Camera Scan',
            icon: const Icon(Icons.qr_code_scanner, size: 20),
            onPressed: _openCameraScanner,
          ),
          IconButton(
            tooltip: _cart.isNotEmpty
                ? 'Hold Current Bill'
                : 'Recall Held Bill (${_heldBills.length})',
            icon: Badge(
              isLabelVisible: _heldBills.isNotEmpty,
              label: Text('${_heldBills.length}'),
              child: const Icon(Icons.pan_tool_outlined, size: 20),
            ),
            onPressed: _cart.isNotEmpty ? _holdCurrentBill : _recallHeldBill,
          ),
          IconButton(
            tooltip: 'Refresh Data',
            icon: const Icon(Icons.refresh, size: 20),
            onPressed: _loadData,
          ),
          const SizedBox(width: 8),
          Text(
            'Qty: ${formatQtyMilli(totalQtyMilli)}',
            style: tabularNumberStyle.copyWith(
              fontSize: 13,
              color: ShopBillColors.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          if (_cart.isNotEmpty && balancePaise != 0)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Text(
                balancePaise > 0
                    ? 'Due: ${formatRupees(balancePaise)}'
                    : 'Change: ${formatRupees(-balancePaise)}',
                style: tabularNumberStyle.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: balancePaise > 0
                      ? ShopBillColors.dangerInk
                      : ShopBillColors.primary,
                ),
              ),
            ),
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: (_cart.isEmpty || _saving)
                  ? null
                  : () => _saveBill(printAfter: false),
              icon: const Icon(Icons.save_outlined, size: 18),
              label: const Text('Save'),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            height: 44,
            child: FilledButton.icon(
              onPressed: (_cart.isEmpty || _saving)
                  ? null
                  : () => _saveBill(printAfter: true),
              style: FilledButton.styleFrom(
                backgroundColor: ShopBillColors.cta,
                padding: const EdgeInsets.symmetric(horizontal: 20),
              ),
              icon: const Icon(Icons.print_outlined, size: 18),
              label: const Text('Save & Print'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Brand-aligned deep forest-teal pill toggle (replaces clashing blue chips).
class _PillToggle<T> extends StatelessWidget {
  const _PillToggle({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: ShopBillColors.subtleRow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ShopBillColors.ledgerBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (optVal, label) in options)
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => onChanged(optVal),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: value == optVal
                      ? ShopBillColors.sidebar
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: value == optVal
                        ? Colors.white
                        : ShopBillColors.muted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SubtleTag extends StatelessWidget {
  const _SubtleTag({required this.label, required this.tone, required this.bg});
  final String label;
  final Color tone;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ShopBillColors.ledgerBorder),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: tone,
        ),
      ),
    );
  }
}

class _OptionLink extends StatelessWidget {
  const _OptionLink({
    required this.label,
    required this.active,
    required this.onTap,
  });
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: active ? ShopBillColors.sidebar : ShopBillColors.muted,
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      onPressed: onTap,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }
}

class _TotalLine extends StatelessWidget {
  const _TotalLine(this.label, this.paise);
  final String label;
  final int paise;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 13, color: ShopBillColors.muted),
          ),
          Text(
            formatRupees(paise),
            style: tabularNumberStyle.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: ShopBillColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}
