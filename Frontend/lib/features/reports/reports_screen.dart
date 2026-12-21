/// Categorized Reports Hub (HiTech-inspired tabs without nested Windows hover menus):
/// Accounts, Sales, Purchases, Inventory, Suppliers.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/i18n/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../platform/share_service.dart';
import '../../state/app_providers.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  DailyReport? _daily;
  MonthlyReport? _monthly;
  List<ProfitRow> _profit = [];
  List<CashBookEntry> _cashBook = [];
  TaxSummary? _tax;
  AgingSummary? _salesAging;
  AgingSummary? _purchaseAging;
  List<PartySummaryRow> _customerSummary = [];
  List<PartySummaryRow> _supplierSummary = [];
  List<PurchaseRecord> _purchases = [];
  List<StockVelocityRow> _velocity = [];
  List<StockMovementRow> _movements = [];
  List<Supplier> _suppliers = [];
  bool _loading = true;

  String get _today {
    final d = DateTime.now();
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String get _month => _today.substring(0, 7);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final from = '$_month-01';
    final to = _today;
    final store = widget.env.store;
    final results = await Future.wait([
      store.getDailyReport(to),
      store.getMonthlyReport(_month),
      store.getProfitReport(fromDate: from, toDate: to),
      store.getCashBook(fromDate: from, toDate: to),
      store.getTaxSummary(fromDate: from, toDate: to),
      store.getSalesAging(),
      store.getPurchaseAging(),
      store.getCustomerSummary(fromDate: from, toDate: to),
      store.getSupplierSummary(fromDate: from, toDate: to),
      store.listPurchases(limit: 50),
      store.getStockVelocity(days: 30),
      store.listStockMovements(limit: 80),
      store.listSuppliers(),
    ]);
    if (!mounted) return;
    setState(() {
      _daily = results[0] as DailyReport;
      _monthly = results[1] as MonthlyReport;
      _profit = results[2] as List<ProfitRow>;
      _cashBook = results[3] as List<CashBookEntry>;
      _tax = results[4] as TaxSummary;
      _salesAging = results[5] as AgingSummary;
      _purchaseAging = results[6] as AgingSummary;
      _customerSummary = results[7] as List<PartySummaryRow>;
      _supplierSummary = results[8] as List<PartySummaryRow>;
      _purchases = results[9] as List<PurchaseRecord>;
      _velocity = results[10] as List<StockVelocityRow>;
      _movements = results[11] as List<StockMovementRow>;
      _suppliers = results[12] as List<Supplier>;
      _loading = false;
    });
  }

  Future<void> _exportSalesCsv() async {
    final csv = await widget.env.store.exportGstr1Csv(
      fromDate: '$_month-01',
      toDate: _today,
    );
    final path = await ShareService.shareCsvFile(
      csvContent: csv,
      fileName: 'gstr1-sales-$_month.csv',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Exported Sales CSV: $path')));
  }

  Future<void> _exportPurchasesCsv() async {
    final csv = await widget.env.store.exportPurchasesCsv(
      fromDate: '$_month-01',
      toDate: _today,
    );
    final path = await ShareService.shareCsvFile(
      csvContent: csv,
      fileName: 'purchases-$_month.csv',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Exported Purchases CSV: $path')));
  }

  Future<void> _adjustStockDialog() async {
    final products = await widget.env.store.listProducts();
    if (!mounted || products.isEmpty) return;
    Product selected = products.first;
    final deltaCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Stock Adjustment'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selected.id,
                  decoration: const InputDecoration(labelText: 'Product'),
                  items: products
                      .map(
                        (p) => DropdownMenuItem(
                          value: p.id,
                          child: Text(
                            '${p.name} (Now ${formatQtyMilli(p.stockMilli)})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (id) {
                    if (id != null) {
                      setModal(
                        () => selected = products.firstWhere((x) => x.id == id),
                      );
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: deltaCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Qty Change (+/- e.g. -2 or 5)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Reason (damage, audit, etc.)',
                  ),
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
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final raw = deltaCtrl.text.trim();
      final isNeg = raw.startsWith('-');
      final magStr = isNeg ? raw.substring(1) : raw;
      try {
        final mag = parseQtyToMilli(magStr);
        await widget.env.store.adjustStock(
          actor: widget.user,
          productId: selected.id,
          qtyDeltaMilli: isNeg ? -mag : mag,
          note: noteCtrl.text.trim().isEmpty
              ? 'Manual stock adjustment'
              : noteCtrl.text.trim(),
        );
        await _load();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    }
    deltaCtrl.dispose();
    noteCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(langProvider));
    if (_loading) return const Center(child: CircularProgressIndicator());

    final d = _daily!;
    final m = _monthly!;
    final tax = _tax!;
    final sa = _salesAging!;
    final pa = _purchaseAging!;
    final fastMoving = _velocity.where((v) => v.soldMilli > 0).toList();
    final deadStock = _velocity
        .where((v) => v.soldMilli == 0 && v.stockMilli > 0)
        .toList();

    return DefaultTabController(
      length: 5,
      child: Column(
        children: [
          Container(
            color: ShopBillColors.surface,
            child: const TabBar(
              isScrollable: true,
              tabs: [
                Tab(text: 'Accounts'),
                Tab(text: 'Sales'),
                Tab(text: 'Purchases'),
                Tab(text: 'Inventory'),
                Tab(text: 'Suppliers'),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: TabBarView(
                children: [
                  // 1. Accounts (Daily, P&L, Input/Output Tax, Cash Book)
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        '${s.t('daily_summary')} ($_today)',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          _StatCard(
                            'Today Sales (${d.invoiceCount} bills)',
                            formatRupees(d.salesPaise),
                          ),
                          _StatCard(
                            'Collected Today',
                            formatRupees(d.collectedPaise),
                          ),
                          _StatCard(
                            'Balance Due',
                            formatRupees(d.duePaise),
                            warn: d.duePaise > 0,
                          ),
                          _StatCard(
                            'Credit / Debit Notes',
                            '${formatRupees(d.creditNotesPaise)} / ${formatRupees(d.debitNotesPaise)}',
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Input / Output GST & P&L ($_month)',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          _StatCard(
                            'Output GST (Sales)',
                            formatRupees(tax.outputTotalPaise),
                          ),
                          _StatCard(
                            'Input GST (Est. Purchases)',
                            formatRupees(tax.inputGstPaise),
                          ),
                          _StatCard(
                            'Net GST Liability',
                            formatRupees(tax.netPayablePaise),
                          ),
                          _StatCard(
                            'Est. Profit ($_month)',
                            formatRupees(m.estimatedProfitPaise),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Cash Book ($_month)',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      if (_cashBook.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(14),
                            child: Text('No cash/bank movements this month.'),
                          ),
                        )
                      else
                        Card(
                          child: Column(
                            children: _cashBook
                                .map(
                                  (e) => ListTile(
                                    dense: true,
                                    title: Text('${e.kind} · ${e.label}'),
                                    subtitle: Text('${e.date} · ${e.method}'),
                                    trailing: Text(
                                      e.inPaise > 0
                                          ? '+${formatRupees(e.inPaise)}'
                                          : '-${formatRupees(e.outPaise)}',
                                      style: tabularNumberStyle.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: e.inPaise > 0
                                            ? ShopBillColors.primary
                                            : ShopBillColors.dangerInk,
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                    ],
                  ),

                  // 2. Sales (Aging, Customerwise Profit, Itemwise Profit, CSV)
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Sales Aging & Profit ($_month)',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          FilledButton.icon(
                            onPressed: _exportSalesCsv,
                            icon: const Icon(Icons.download_outlined, size: 18),
                            label: Text(s.t('export_csv')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          _StatCard(
                            'Due 0–30d (${sa.count0to30})',
                            formatRupees(sa.bucket0to30Paise),
                          ),
                          _StatCard(
                            'Due 31–60d (${sa.count31to60})',
                            formatRupees(sa.bucket31to60Paise),
                            warn: sa.bucket31to60Paise > 0,
                          ),
                          _StatCard(
                            'Due 60+d (${sa.count60Plus})',
                            formatRupees(sa.bucket60PlusPaise),
                            warn: sa.bucket60PlusPaise > 0,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Customerwise Sales & Profit',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: _customerSummary.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: Text('No sales this month.'),
                              )
                            : Column(
                                children: _customerSummary
                                    .map(
                                      (r) => ListTile(
                                        dense: true,
                                        title: Text(r.partyName),
                                        subtitle: Text(
                                          '${r.billCount} bills · Due ${formatRupees(r.duePaise)} · Profit ${formatRupees(r.profitPaise)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontSize: 12,
                                          ),
                                        ),
                                        trailing: Text(
                                          formatRupees(r.totalPaise),
                                          style: tabularNumberStyle.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Itemwise Profit / Margin',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: _profit.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: Text('No item sales this month.'),
                              )
                            : Column(
                                children: _profit
                                    .map(
                                      (row) => ListTile(
                                        dense: true,
                                        title: Text(row.productName),
                                        subtitle: Text(
                                          'Qty ${formatQtyMilli(row.qtyMilli)} · Rev ${formatRupees(row.revenuePaise)} · Cost ${formatRupees(row.costPaise)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontSize: 12,
                                          ),
                                        ),
                                        trailing: Text(
                                          formatRupees(row.profitPaise),
                                          style: tabularNumberStyle.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: row.profitPaise >= 0
                                                ? ShopBillColors.primary
                                                : ShopBillColors.dangerInk,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                      ),
                    ],
                  ),

                  // 3. Purchases (Aging, Supplierwise, Billwise, CSV)
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Purchase Aging & Summary ($_month)',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          FilledButton.icon(
                            onPressed: _exportPurchasesCsv,
                            icon: const Icon(Icons.download_outlined, size: 18),
                            label: const Text('Export Purchases CSV'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          _StatCard(
                            'Payable 0–30d (${pa.count0to30})',
                            formatRupees(pa.bucket0to30Paise),
                          ),
                          _StatCard(
                            'Payable 31–60d (${pa.count31to60})',
                            formatRupees(pa.bucket31to60Paise),
                            warn: pa.bucket31to60Paise > 0,
                          ),
                          _StatCard(
                            'Payable 60+d (${pa.count60Plus})',
                            formatRupees(pa.bucket60PlusPaise),
                            warn: pa.bucket60PlusPaise > 0,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Supplierwise Purchase Summary',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: _supplierSummary.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: Text('No purchases this month.'),
                              )
                            : Column(
                                children: _supplierSummary
                                    .map(
                                      (r) => ListTile(
                                        dense: true,
                                        title: Text(r.partyName),
                                        subtitle: Text(
                                          '${r.billCount} bills · Due ${formatRupees(r.duePaise)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontSize: 12,
                                          ),
                                        ),
                                        trailing: Text(
                                          formatRupees(r.totalPaise),
                                          style: tabularNumberStyle.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Billwise Purchases',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: _purchases.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: Text('No purchase bills yet.'),
                              )
                            : Column(
                                children: _purchases
                                    .map(
                                      (p) => ListTile(
                                        dense: true,
                                        title: Text(
                                          '${p.purchaseNumber} · ${p.supplierName}',
                                        ),
                                        subtitle: Text(
                                          '${p.purchaseDate} · Paid ${formatRupees(p.paidPaise)} · Due ${formatRupees(p.duePaise)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontSize: 12,
                                          ),
                                        ),
                                        trailing: Text(
                                          formatRupees(p.totalPaise),
                                          style: tabularNumberStyle.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                      ),
                    ],
                  ),

                  // 4. Inventory (Fast/Slow Moving, Item Register, Stock Adjustments)
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Stock Velocity (30 days)',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (widget.user.role == UserRole.admin)
                            OutlinedButton.icon(
                              onPressed: _adjustStockDialog,
                              icon: const Icon(Icons.tune, size: 16),
                              label: const Text('Stock Adjustment'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Fast Moving Items',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              if (fastMoving.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.only(top: 4),
                                  child: Text('No items sold in last 30 days.'),
                                )
                              else
                                ...fastMoving
                                    .take(10)
                                    .map(
                                      (v) => ListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(v.productName),
                                        trailing: Text(
                                          'Sold ${formatQtyMilli(v.soldMilli)} · Left ${formatQtyMilli(v.stockMilli)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                              const Divider(height: 18),
                              const Text(
                                'Items Not Moving (Dead Stock)',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: ShopBillColors.warningInk,
                                ),
                              ),
                              if (deadStock.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.only(top: 4),
                                  child: Text('No idle stock items.'),
                                )
                              else
                                ...deadStock
                                    .take(10)
                                    .map(
                                      (v) => ListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(v.productName),
                                        trailing: Text(
                                          'On hand ${formatQtyMilli(v.stockMilli)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontSize: 12,
                                            color: ShopBillColors.warningInk,
                                          ),
                                        ),
                                      ),
                                    ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Item Register (Recent Stock Movements)',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: _movements.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: Text('No stock movements recorded yet.'),
                              )
                            : Column(
                                children: _movements
                                    .map(
                                      (mv) => ListTile(
                                        dense: true,
                                        title: Text(mv.productName),
                                        subtitle: Text(
                                          '${mv.date} · ${mv.movementType} · ${mv.note}',
                                        ),
                                        trailing: Text(
                                          '${mv.qtyDeltaMilli >= 0 ? '+' : ''}${formatQtyMilli(mv.qtyDeltaMilli)}',
                                          style: tabularNumberStyle.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: mv.qtyDeltaMilli >= 0
                                                ? ShopBillColors.primary
                                                : ShopBillColors.dangerInk,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                      ),
                    ],
                  ),

                  // 5. Suppliers Balance Snapshot
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text(
                        'Supplier Account Balances',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      if (_suppliers.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(14),
                            child: Text('No suppliers added yet.'),
                          ),
                        )
                      else
                        ..._suppliers.map(
                          (sup) => Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              title: Text(sup.name),
                              subtitle: Text(
                                'Purchased ${formatRupees(sup.totalPurchasedPaise)} · Paid ${formatRupees(sup.totalPaidPaise)}',
                                style: tabularNumberStyle.copyWith(
                                  fontSize: 12,
                                ),
                              ),
                              trailing: Text(
                                formatRupees(sup.balancePayablePaise),
                                style: tabularNumberStyle.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: sup.balancePayablePaise > 0
                                      ? ShopBillColors.dangerInk
                                      : ShopBillColors.primary,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard(this.label, this.value, {this.warn = false});
  final String label;
  final String value;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: Card(
        color: warn ? ShopBillColors.dangerBg : ShopBillColors.surface,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 6),
              Text(
                value,
                style: tabularNumberStyle.copyWith(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: warn ? ShopBillColors.dangerInk : ShopBillColors.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
