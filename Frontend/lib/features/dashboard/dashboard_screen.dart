/// Landing dashboard: overdue bills, daily sales/purchase/expense graph,
/// sales vs purchase donut chart, inline invoice search, master-detail preview,
/// and one-click shortcuts to New Invoice, Add Product, Add Expense, etc.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/i18n/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../platform/expense_voucher_pdf.dart';
import '../../platform/invoice_pdf_renderer.dart';
import '../../platform/share_service.dart';
import '../../state/app_providers.dart';
import '../purchases/purchase_entry_screen.dart';
import 'dashboard_charts.dart';

enum _StatusFilter { all, paid, partial, overdue }

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  final _searchCtrl = TextEditingController();
  int _rangeDays = 7;
  _StatusFilter _statusFilter = _StatusFilter.all;
  DashboardSnapshot? _snapshot;
  List<Invoice> _invoices = [];
  String? _selectedInvoiceId;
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

  Future<void> _load() async {
    final snap = await widget.env.store.getDashboardSnapshot(days: _rangeDays);
    final invs = await widget.env.store.listInvoices(
      query: _searchCtrl.text.trim(),
      limit: 100,
    );
    if (!mounted) return;
    setState(() {
      _snapshot = snap;
      _invoices = invs;
      final filtered = _applyFilter(invs);
      if (filtered.isEmpty) {
        _selectedInvoiceId = null;
      } else if (_selectedInvoiceId == null ||
          !filtered.any((i) => i.id == _selectedInvoiceId)) {
        _selectedInvoiceId = filtered.first.id;
      }
      _loading = false;
    });
  }

  List<Invoice> _applyFilter(List<Invoice> source) {
    return switch (_statusFilter) {
      _StatusFilter.all => source,
      _StatusFilter.paid =>
        source
            .where(
              (i) =>
                  i.status != InvoiceStatus.cancelled &&
                  i.paymentStatus == 'paid',
            )
            .toList(),
      _StatusFilter.partial =>
        source
            .where(
              (i) =>
                  i.status != InvoiceStatus.cancelled &&
                  i.paymentStatus == 'partial',
            )
            .toList(),
      _StatusFilter.overdue =>
        source
            .where((i) => i.status != InvoiceStatus.cancelled && i.duePaise > 0)
            .toList(),
    };
  }

  void _navTo(int index) => ref.read(navIndexProvider.notifier).select(index);

  Future<void> _openAddExpense() async {
    const categories = [
      'Electricity',
      'Rent',
      'Staff Salary',
      'Transport',
      'Packaging',
      'Tea / Misc',
      'Other',
    ];
    final users = await widget.env.store.listUsers();
    if (!mounted) return;
    final now = DateTime.now();
    String expenseDate =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    String category = categories.first;
    PaymentMethod method = PaymentMethod.cash;
    String paidBy = widget.user.fullName;
    final dateCtrl = TextEditingController(text: expenseDate);
    final paidToCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final amtCtrl = TextEditingController();

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Add Expense'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: dateCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Date (YYYY-MM-DD)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: category,
                          decoration: const InputDecoration(
                            labelText: 'Expense Type *',
                          ),
                          items: categories
                              .map(
                                (c) =>
                                    DropdownMenuItem(value: c, child: Text(c)),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setModal(() => category = v);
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
                          controller: amtCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Amount (₹) *',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: paidToCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Paid To *',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<PaymentMethod>(
                          initialValue: method,
                          decoration: const InputDecoration(
                            labelText: 'Pay Mode *',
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
                            if (v != null) setModal(() => method = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: refCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Payment Ref. No.',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: users.any((u) => u.fullName == paidBy)
                        ? paidBy
                        : null,
                    decoration: const InputDecoration(labelText: 'Paid By *'),
                    items: users
                        .map(
                          (u) => DropdownMenuItem(
                            value: u.fullName,
                            child: Text('${u.fullName} (${u.role.name})'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setModal(() => paidBy = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Remarks'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(ctx, 'print'),
              icon: const Icon(Icons.print_outlined, size: 16),
              label: const Text('Save and Print'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (action == 'save' || action == 'print') {
      try {
        final exp = await widget.env.store.addExpense(
          actor: widget.user,
          category: category,
          description: descCtrl.text.trim(),
          paidTo: paidToCtrl.text.trim(),
          paidBy: paidBy,
          paymentRefNo: refCtrl.text.trim(),
          expenseDate: dateCtrl.text.trim().isEmpty
              ? expenseDate
              : dateCtrl.text.trim(),
          amountPaise: parseRupeesToPaise(amtCtrl.text),
          paymentMethod: method,
        );
        if (action == 'print') {
          final shop = await widget.env.store.getShop();
          await ExpenseVoucherPdf.printVoucher(shop: shop, expense: exp);
        }
        ref.read(dataRevisionProvider.notifier).bump();
        await _load();
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Saved $category expense.')));
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ShopBillColors.dangerInk,
            content: Text('Expense error: $e'),
          ),
        );
      }
    }
    dateCtrl.dispose();
    paidToCtrl.dispose();
    refCtrl.dispose();
    descCtrl.dispose();
    amtCtrl.dispose();
  }

  Future<void> _printInvoice(Invoice inv) async {
    final shop = await widget.env.store.getShop();
    final templates = await widget.env.store.listTemplates();
    if (templates.isEmpty) return;
    final byId = templates.where((t) => t.id == inv.templateId);
    final byDefault = templates.where((t) => t.isDefault);
    final baseTpl = byId.isNotEmpty
        ? byId.first
        : (byDefault.isNotEmpty ? byDefault.first : templates.first);
    final tpl = inv.templateSnapshot.isNotEmpty
        ? InvoiceTemplate(
            id: baseTpl.id,
            shopId: baseTpl.shopId,
            name: baseTpl.name,
            paperSize: baseTpl.paperSize,
            docType: baseTpl.docType,
            version: inv.templateVersion,
            isDefault: baseTpl.isDefault,
            config: inv.templateSnapshot,
          )
        : baseTpl;
    await InvoicePdfRenderer.printInvoice(
      shop: shop,
      invoice: inv,
      template: tpl,
      mediaRootDir: widget.env.mediaDir,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(langProvider));
    final shopName = ref.watch(shopProvider).asData?.value.name ?? 'ShopBill';
    ref.watch(dataRevisionProvider);

    if (_loading || _snapshot == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final snap = _snapshot!;
    final filtered = _applyFilter(_invoices);
    final selectedMatches = filtered.where((i) => i.id == _selectedInvoiceId);
    final selected = selectedMatches.isNotEmpty
        ? selectedMatches.first
        : (filtered.isNotEmpty ? filtered.first : null);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Top header + CTA
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.t('nav_dashboard'),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: ShopBillColors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$shopName · Sales, purchases, expenses & due bills',
                    style: const TextStyle(
                      fontSize: 13,
                      color: ShopBillColors.muted,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<int>(
                    style: SegmentedButton.styleFrom(
                      backgroundColor: ShopBillColors.surface,
                      selectedBackgroundColor: ShopBillColors.sidebar,
                      selectedForegroundColor: Colors.white,
                      foregroundColor: ShopBillColors.ink,
                      side: const BorderSide(
                        color: ShopBillColors.ledgerBorder,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          ShopBillSpace.radiusSm,
                        ),
                      ),
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 7, label: Text('7d')),
                      ButtonSegment(value: 14, label: Text('14d')),
                      ButtonSegment(value: 30, label: Text('30d')),
                    ],
                    selected: {_rangeDays},
                    onSelectionChanged: (sel) {
                      setState(() => _rangeDays = sel.first);
                      _load();
                    },
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: ShopBillColors.cta,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 40),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          ShopBillSpace.radiusSm,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    onPressed: () => _navTo(1),
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(s.t('new_invoice')),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Focused shortcut strip — only actions not already in header/sidebar
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _QuickActionChip(
                icon: Icons.add_box_outlined,
                label: s.t('add_product'),
                onTap: () => _navTo(3),
              ),
              _QuickActionChip(
                icon: Icons.shopping_cart_checkout,
                label: s.t('purchase_entry'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        PurchaseEntryScreen(env: widget.env, user: widget.user),
                  ),
                ),
              ),
              _QuickActionChip(
                icon: Icons.account_balance_wallet_outlined,
                label: s.t('add_expense'),
                onTap: _openAddExpense,
              ),
            ],
          ),
          const SizedBox(height: 16),

          // 4 KPI Cards
          LayoutBuilder(
            builder: (_, c) {
              final cols = c.maxWidth >= 980 ? 4 : (c.maxWidth >= 560 ? 2 : 1);
              final cardW = (c.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: cardW,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        setState(() => _statusFilter = _StatusFilter.overdue);
                        _load();
                      },
                      child: _KpiCard(
                        title: s.t('overdue_bills'),
                        value: formatRupees(snap.overdueTotalPaise),
                        subtitle:
                            '${snap.overdueInvoiceCount} ${snap.overdueInvoiceCount == 1 ? 'bill' : 'bills'} · '
                            '${snap.overdueCustomerCount} ${snap.overdueCustomerCount == 1 ? 'customer' : 'customers'}',
                        icon: Icons.error_outline,
                        background: ShopBillColors.surface,
                        accent: ShopBillColors.dangerInk,
                        emphasizeAccent: true,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: cardW,
                    child: _KpiCard(
                      title: '${s.t('sales_label')} (${snap.rangeDays}d)',
                      value: formatRupees(snap.totalSalesPaise),
                      subtitle:
                          'Collected ${formatRupees(snap.totalCollectedPaise)}',
                      icon: Icons.trending_up,
                      background: ShopBillColors.surface,
                      accent: ShopBillColors.primary,
                      delta: _computeDelta(
                        snap.totalSalesPaise,
                        snap.prevSalesPaise,
                      ),
                      sparkline: snap.series.map((p) => p.salesPaise).toList(),
                    ),
                  ),
                  SizedBox(
                    width: cardW,
                    child: _KpiCard(
                      title: '${s.t('purchase_label')} (${snap.rangeDays}d)',
                      value: formatRupees(snap.totalPurchasesPaise),
                      subtitle: 'Wholesale stock added',
                      icon: Icons.shopping_bag_outlined,
                      background: ShopBillColors.surface,
                      accent: ShopBillColors.secondary,
                      delta: _computeDelta(
                        snap.totalPurchasesPaise,
                        snap.prevPurchasesPaise,
                      ),
                      sparkline: snap.series
                          .map((p) => p.purchasesPaise)
                          .toList(),
                    ),
                  ),
                  SizedBox(
                    width: cardW,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _openAddExpense,
                      child: _KpiCard(
                        title: '${s.t('expense_label')} (${snap.rangeDays}d)',
                        value: formatRupees(snap.totalExpensesPaise),
                        subtitle: 'Tap to add shop expense',
                        icon: Icons.receipt_outlined,
                        background: ShopBillColors.surface,
                        accent: ShopBillColors.cta,
                        delta: _computeDelta(
                          snap.totalExpensesPaise,
                          snap.prevExpensesPaise,
                        ),
                        sparkline: snap.series
                            .map((p) => p.expensesPaise)
                            .toList(),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // Graphs Row: Daily Bar Chart + Sales/Purchase Pie/Donut Chart
          LayoutBuilder(
            builder: (_, c) {
              final barCard = Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Daily Sales, Purchase & Expense (${snap.rangeDays}d)',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: ShopBillColors.ink,
                        ),
                      ),
                      const SizedBox(height: 10),
                      DailyGroupedBarChart(series: snap.series),
                    ],
                  ),
                ),
              );
              final donutCard = Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cash Flow Breakdown (${snap.rangeDays}d)',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: ShopBillColors.ink,
                        ),
                      ),
                      const SizedBox(height: 18),
                      SalesPurchaseDonutChart(
                        salesPaise: snap.totalSalesPaise,
                        purchasesPaise: snap.totalPurchasesPaise,
                        expensesPaise: snap.totalExpensesPaise,
                      ),
                    ],
                  ),
                ),
              );

              if (c.maxWidth >= 980) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: barCard),
                    const SizedBox(width: 12),
                    Expanded(flex: 2, child: donutCard),
                  ],
                );
              }
              return Column(
                children: [barCard, const SizedBox(height: 12), donutCard],
              );
            },
          ),
          const SizedBox(height: 16),

          // Analytics Split Row: Top Selling Products + Quick Actions Rail
          LayoutBuilder(
            builder: (_, c) {
              final topProductsCard = _TopSellingProductsCard(
                title: '${s.t('top_selling_products')} (${snap.rangeDays}d)',
                rows: snap.topProducts,
                onViewAll: () => _navTo(3),
              );
              final netFlowPaise =
                  snap.totalSalesPaise -
                  snap.totalPurchasesPaise -
                  snap.totalExpensesPaise;
              final collectPct = snap.totalSalesPaise <= 0
                  ? 0
                  : ((snap.totalCollectedPaise * 100) / snap.totalSalesPaise)
                        .round()
                        .clamp(0, 100);
              final railCard = _QuickActionsRailCard(
                title: s.t('quick_actions'),
                netFlowPaise: netFlowPaise,
                collectionPct: collectPct,
                rangeDays: snap.rangeDays,
                onNewInvoice: () => _navTo(1),
                onPurchaseEntry: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        PurchaseEntryScreen(env: widget.env, user: widget.user),
                  ),
                ),
              );
              if (c.maxWidth >= 980) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: topProductsCard),
                    const SizedBox(width: 12),
                    Expanded(flex: 2, child: railCard),
                  ],
                );
              }
              return Column(
                children: [
                  topProductsCard,
                  const SizedBox(height: 12),
                  railCard,
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // 3 Bottom Mini-Stat Cards (DotKrafts summary strip adapted for ShopBill)
          LayoutBuilder(
            builder: (_, c) {
              final cols = c.maxWidth >= 780 ? 3 : 1;
              final cardW = (c.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: cardW,
                    child: _MiniStatCard(
                      label: s.t('overdue_customers'),
                      count: snap.overdueCustomerCount,
                      sublabel: formatRupees(snap.overdueTotalPaise),
                      accent: ShopBillColors.dangerInk,
                      actionLabel: s.t('view_details'),
                      onTap: () => _navTo(4),
                    ),
                  ),
                  SizedBox(
                    width: cardW,
                    child: _MiniStatCard(
                      label: s.t('low_stock_items'),
                      count: snap.lowStockCount,
                      sublabel: snap.lowStockCount == 0
                          ? 'All stocked'
                          : 'Needs reorder',
                      accent: ShopBillColors.warningInk,
                      actionLabel: s.t('view_details'),
                      onTap: () => _navTo(3),
                    ),
                  ),
                  SizedBox(
                    width: cardW,
                    child: _MiniStatCard(
                      label: s.t('credit_notes'),
                      count: snap.creditNoteCount,
                      sublabel: 'Last ${snap.rangeDays}d',
                      accent: ShopBillColors.secondary,
                      actionLabel: s.t('view_details'),
                      onTap: () => _navTo(2),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),

          // Search Invoice + Status Filter Pills
          LayoutBuilder(
            builder: (_, c) {
              final pills = Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _FilterPill(
                    label: 'All Invoices',
                    count: snap.allInvoiceCount,
                    selected: _statusFilter == _StatusFilter.all,
                    onTap: () =>
                        setState(() => _statusFilter = _StatusFilter.all),
                  ),
                  _FilterPill(
                    label: 'Paid',
                    count: snap.paidInvoiceCount,
                    selected: _statusFilter == _StatusFilter.paid,
                    onTap: () =>
                        setState(() => _statusFilter = _StatusFilter.paid),
                  ),
                  _FilterPill(
                    label: 'Partial',
                    count: snap.partialInvoiceCount,
                    selected: _statusFilter == _StatusFilter.partial,
                    onTap: () =>
                        setState(() => _statusFilter = _StatusFilter.partial),
                  ),
                  _FilterPill(
                    label: 'Overdue / Due',
                    count: snap.overdueInvoiceCount,
                    selected: _statusFilter == _StatusFilter.overdue,
                    danger: true,
                    onTap: () =>
                        setState(() => _statusFilter = _StatusFilter.overdue),
                  ),
                ],
              );
              final search = SizedBox(
                width: c.maxWidth >= 900 ? 320 : c.maxWidth,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => _load(),
                  decoration: InputDecoration(
                    hintText: s.t('search_invoice'),
                    prefixIcon: const Icon(Icons.search),
                  ),
                ),
              );
              if (c.maxWidth >= 900) {
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: pills),
                    const SizedBox(width: 12),
                    search,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [search, const SizedBox(height: 10), pills],
              );
            },
          ),
          const SizedBox(height: 14),

          // Master-Detail Recent Invoices (Deep Teal panel + White detail card)
          LayoutBuilder(
            builder: (_, c) {
              final recentPanel = Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ShopBillColors.sidebar,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          s.t('recent_invoices'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${filtered.length} shown',
                          style: const TextStyle(
                            color: ShopBillColors.sidebarMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (filtered.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: ShopBillColors.sidebarHover,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'No matching invoices yet. Click "+ New Invoice" to create your first bill.',
                          style: TextStyle(
                            color: ShopBillColors.sidebarText,
                            fontSize: 13,
                          ),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 340),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final inv = filtered[i];
                            final isSelected = selected?.id == inv.id;
                            final isOverdue =
                                inv.status != InvoiceStatus.cancelled &&
                                inv.duePaise > 0;
                            final statusText =
                                inv.status == InvoiceStatus.cancelled
                                ? 'Cancelled'
                                : (isOverdue ? 'Due' : 'Paid');
                            return Material(
                              color: isSelected
                                  ? ShopBillColors.sidebarActive
                                  : ShopBillColors.sidebarHover,
                              borderRadius: BorderRadius.circular(10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () =>
                                    setState(() => _selectedInvoiceId = inv.id),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              inv.invoiceNumber,
                                              style: tabularNumberStyle
                                                  .copyWith(
                                                    color: isSelected
                                                        ? ShopBillColors.sidebar
                                                        : Colors.white,
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 13,
                                                  ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              inv.customerName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: isSelected
                                                    ? ShopBillColors.ink
                                                    : ShopBillColors
                                                          .sidebarMuted,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isOverdue
                                              ? ShopBillColors.dangerBg
                                              : ShopBillColors.surface,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Text(
                                          statusText,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: isOverdue
                                                ? ShopBillColors.dangerInk
                                                : ShopBillColors.primary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        formatRupees(inv.grandTotalPaise),
                                        style: tabularNumberStyle.copyWith(
                                          color: isSelected
                                              ? ShopBillColors.sidebar
                                              : Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              );

              final detailCard = Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: selected == null
                      ? const SizedBox(
                          height: 180,
                          child: Center(
                            child: Text(
                              'Select an invoice to view details, print PDF, or share on WhatsApp.',
                              style: TextStyle(color: ShopBillColors.muted),
                            ),
                          ),
                        )
                      : _InvoicePreviewPanel(
                          invoice: selected,
                          onPrint: () => _printInvoice(selected),
                          onWhatsApp: () async {
                            final shop = await widget.env.store.getShop();
                            await ShareService.openWhatsAppBill(
                              shop: shop,
                              invoice: selected,
                            );
                          },
                        ),
                ),
              );

              if (c.maxWidth >= 900) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 2, child: recentPanel),
                    const SizedBox(width: 12),
                    Expanded(flex: 3, child: detailCard),
                  ],
                );
              }
              return Column(
                children: [recentPanel, const SizedBox(height: 12), detailCard],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DeltaInfo {
  const _DeltaInfo(this.label, this.positive);
  final String label;
  final bool positive;
}

_DeltaInfo? _computeDelta(int current, int previous) {
  if (previous <= 0 && current <= 0) return null;
  if (previous <= 0) return const _DeltaInfo('New', true);
  final pct = (((current - previous) * 100) / previous).round();
  if (pct == 0) return const _DeltaInfo('0%', true);
  return _DeltaInfo(pct > 0 ? '+$pct%' : '$pct%', pct >= 0);
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.background,
    required this.accent,
    this.emphasizeAccent = false,
    this.delta,
    this.sparkline,
  });

  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color background;
  final Color accent;
  final bool emphasizeAccent;
  final _DeltaInfo? delta;
  final List<int>? sparkline;

  @override
  Widget build(BuildContext context) {
    final borderColor = emphasizeAccent
        ? accent.withValues(alpha: 0.35)
        : ShopBillColors.ledgerBorder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: emphasizeAccent ? 4 : 3, color: accent),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: ShopBillColors.muted,
                              ),
                            ),
                          ),
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(
                                ShopBillSpace.radiusSm,
                              ),
                            ),
                            child: Icon(icon, color: accent, size: 17),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Text(
                              value,
                              style: tabularNumberStyle.copyWith(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: emphasizeAccent
                                    ? accent
                                    : ShopBillColors.ink,
                              ),
                            ),
                          ),
                          if (delta != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: delta!.positive
                                    ? ShopBillColors.primary.withValues(
                                        alpha: 0.10,
                                      )
                                    : ShopBillColors.dangerBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                delta!.label,
                                style: tabularNumberStyle.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: delta!.positive
                                      ? ShopBillColors.primary
                                      : ShopBillColors.dangerInk,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Text(
                              subtitle,
                              style: const TextStyle(
                                fontSize: 12,
                                color: ShopBillColors.muted,
                              ),
                            ),
                          ),
                          if (sparkline != null && sparkline!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: MiniSparkline(
                                values: sparkline!,
                                color: accent,
                                width: 64,
                                height: 24,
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
        ),
      ),
    );
  }
}

class _TopSellingProductsCard extends StatelessWidget {
  const _TopSellingProductsCard({
    required this.title,
    required this.rows,
    required this.onViewAll,
  });

  final String title;
  final List<TopProductRow> rows;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ShopBillColors.ink,
                  ),
                ),
                TextButton(
                  onPressed: onViewAll,
                  child: const Text('All Products'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (rows.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 24,
                ),
                decoration: BoxDecoration(
                  color: ShopBillColors.subtleRow,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'No product sales recorded in this period yet.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: ShopBillColors.muted, fontSize: 13),
                ),
              )
            else ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: Text(
                        'Product',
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
                        'Qty',
                        textAlign: TextAlign.right,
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
                        'Revenue',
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
                        'Stock',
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
              const Divider(height: 1),
              ...rows.map((r) {
                final isOut = r.stockMilli <= 0;
                final isLow =
                    !isOut && r.stockMilli <= r.lowStockThreshold * 1000;
                final (pillBg, pillFg, pillText) = isOut
                    ? (ShopBillColors.dangerBg, ShopBillColors.dangerInk, 'Out')
                    : isLow
                    ? (
                        ShopBillColors.warningBg,
                        ShopBillColors.warningInk,
                        'Low',
                      )
                    : (
                        ShopBillColors.primary.withValues(alpha: 0.10),
                        ShopBillColors.primary,
                        'In stock',
                      );
                return Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: ShopBillColors.ledgerBorder,
                        width: 0.6,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: ShopBillColors.subtleRow,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: ShopBillColors.ledgerBorder,
                                ),
                              ),
                              child: const Icon(
                                Icons.inventory_2_outlined,
                                size: 15,
                                color: ShopBillColors.sidebar,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: ShopBillColors.ink,
                                    ),
                                  ),
                                  if (r.size.isNotEmpty || r.unit.isNotEmpty)
                                    Text(
                                      [
                                        r.size,
                                        r.unit,
                                      ].where((s) => s.isNotEmpty).join(' · '),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: ShopBillColors.muted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          formatQtyMilli(r.qtyMilli),
                          textAlign: TextAlign.right,
                          style: tabularNumberStyle.copyWith(fontSize: 13),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          formatRupees(r.revenuePaise),
                          textAlign: TextAlign.right,
                          style: tabularNumberStyle.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 82,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: pillBg,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              pillText,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: pillFg,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuickActionsRailCard extends StatelessWidget {
  const _QuickActionsRailCard({
    required this.title,
    required this.netFlowPaise,
    required this.collectionPct,
    required this.rangeDays,
    required this.onNewInvoice,
    required this.onPurchaseEntry,
  });

  final String title;
  final int netFlowPaise;
  final int collectionPct;
  final int rangeDays;
  final VoidCallback onNewInvoice;
  final VoidCallback onPurchaseEntry;

  @override
  Widget build(BuildContext context) {
    final positive = netFlowPaise >= 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: ShopBillColors.ink,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _ActionTile(
                    icon: Icons.point_of_sale_outlined,
                    label: 'New Invoice',
                    accent: ShopBillColors.primary,
                    onTap: onNewInvoice,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ActionTile(
                    icon: Icons.shopping_cart_checkout,
                    label: 'Purchase Entry',
                    accent: ShopBillColors.secondary,
                    onTap: onPurchaseEntry,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ShopBillColors.subtleRow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ShopBillColors.ledgerBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Net Cash Flow (${rangeDays}d)',
                    style: const TextStyle(
                      fontSize: 12,
                      color: ShopBillColors.muted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${positive ? '' : '-'}${formatRupees(netFlowPaise.abs())}',
                    style: tabularNumberStyle.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: positive
                          ? ShopBillColors.primary
                          : ShopBillColors.dangerInk,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Collection Rate',
                        style: TextStyle(
                          fontSize: 12,
                          color: ShopBillColors.muted,
                        ),
                      ),
                      Text(
                        '$collectionPct%',
                        style: tabularNumberStyle.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ShopBillColors.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: collectionPct / 100.0,
                      minHeight: 6,
                      backgroundColor: ShopBillColors.ledgerBorder,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        ShopBillColors.primary,
                      ),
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
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: accent.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
          child: Column(
            children: [
              Icon(icon, color: accent, size: 22),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniStatCard extends StatelessWidget {
  const _MiniStatCard({
    required this.label,
    required this.count,
    required this.sublabel,
    required this.accent,
    required this.actionLabel,
    required this.onTap,
  });

  final String label;
  final int count;
  final String sublabel;
  final Color accent;
  final String actionLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(ShopBillSpace.radiusMd),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 4,
                height: 44,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 12,
                        color: ShopBillColors.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          '$count',
                          style: tabularNumberStyle.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: ShopBillColors.ink,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            sublabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tabularNumberStyle.copyWith(
                              fontSize: 12,
                              color: ShopBillColors.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Text(
                actionLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.chevron_right, size: 16, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      backgroundColor: ShopBillColors.surface,
      foregroundColor: ShopBillColors.ink,
      side: const BorderSide(color: ShopBillColors.ledgerBorder),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ShopBillSpace.radiusSm),
      ),
      minimumSize: const Size(0, 38),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    ),
    onPressed: onTap,
    icon: Icon(icon, size: 16, color: ShopBillColors.sidebar),
    label: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
  );
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? (danger ? ShopBillColors.dangerInk : ShopBillColors.sidebar)
        : ShopBillColors.surface;
    final fg = selected
        ? Colors.white
        : (danger ? ShopBillColors.dangerInk : ShopBillColors.ink);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? Colors.transparent
                  : ShopBillColors.ledgerBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.2)
                      : ShopBillColors.paper,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: tabularNumberStyle.copyWith(
                    color: fg,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InvoicePreviewPanel extends StatelessWidget {
  const _InvoicePreviewPanel({
    required this.invoice,
    required this.onPrint,
    required this.onWhatsApp,
  });

  final Invoice invoice;
  final VoidCallback onPrint;
  final VoidCallback onWhatsApp;

  @override
  Widget build(BuildContext context) {
    final isOverdue =
        invoice.status != InvoiceStatus.cancelled && invoice.duePaise > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  invoice.invoiceNumber,
                  style: tabularNumberStyle.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ShopBillColors.ink,
                  ),
                ),
                Text(
                  '${invoice.customerName}'
                  '${invoice.customerPhone.isNotEmpty ? ' · ${invoice.customerPhone}' : ''}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: ShopBillColors.muted,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: onWhatsApp,
                  icon: const Icon(Icons.share_outlined, size: 16),
                  label: const Text('WhatsApp'),
                ),
                FilledButton.icon(
                  onPressed: onPrint,
                  icon: const Icon(Icons.print_outlined, size: 16),
                  label: const Text('Print / PDF'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            Text(
              'Date: ${invoice.invoiceDate}',
              style: const TextStyle(fontSize: 12, color: ShopBillColors.muted),
            ),
            Text(
              'Place: ${invoice.placeOfSupply}',
              style: const TextStyle(fontSize: 12, color: ShopBillColors.muted),
            ),
            Text(
              'Status: ${invoice.status == InvoiceStatus.cancelled ? 'Cancelled' : (isOverdue ? 'Due ${formatRupees(invoice.duePaise)}' : 'Paid')}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isOverdue
                    ? ShopBillColors.dangerInk
                    : ShopBillColors.primary,
              ),
            ),
          ],
        ),
        const Divider(height: 20),
        if (invoice.items.isNotEmpty) ...[
          const Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  'Item',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ShopBillColors.muted,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  'Qty',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ShopBillColors.muted,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  'Rate',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ShopBillColors.muted,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  'Amount',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ShopBillColors.muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...invoice.items
              .take(6)
              .map(
                (it) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          it.productName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          formatQtyMilli(it.qtyMilli),
                          textAlign: TextAlign.right,
                          style: tabularNumberStyle,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          formatRupees(it.unitPricePaise, includeSymbol: false),
                          textAlign: TextAlign.right,
                          style: tabularNumberStyle,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          formatRupees(it.lineTotalPaise),
                          textAlign: TextAlign.right,
                          style: tabularNumberStyle.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          const Divider(height: 18),
        ],
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ShopBillColors.sidebarActive.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Grand Total',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              Text(
                formatRupees(invoice.grandTotalPaise),
                style: tabularNumberStyle.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                  color: ShopBillColors.sidebar,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Paid: ${formatRupees(invoice.paidPaise)}',
              style: tabularNumberStyle.copyWith(
                fontSize: 13,
                color: ShopBillColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              'Due: ${formatRupees(invoice.duePaise)}',
              style: tabularNumberStyle.copyWith(
                fontSize: 13,
                color: invoice.duePaise > 0
                    ? ShopBillColors.dangerInk
                    : ShopBillColors.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
