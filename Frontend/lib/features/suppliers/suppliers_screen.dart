/// Full Supplier directory (HiTech-inspired profile), Account Balances, and Payment Out history.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';

Future<Supplier?> showSupplierFormDialog({
  required BuildContext context,
  required AppEnv env,
  required AppUser actor,
  Supplier? existing,
}) async {
  final nameCtrl = TextEditingController(text: existing?.name ?? '');
  final addressCtrl = TextEditingController(text: existing?.address ?? '');
  final cityCtrl = TextEditingController(text: existing?.city ?? '');
  final pinCtrl = TextEditingController(text: existing?.pinCode ?? '');
  final countryCtrl = TextEditingController(
    text: existing?.country.isNotEmpty == true ? existing!.country : 'India',
  );
  final emailCtrl = TextEditingController(text: existing?.email ?? '');
  final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
  final panCtrl = TextEditingController(text: existing?.panNo ?? '');
  final gstinCtrl = TextEditingController(text: existing?.gstin ?? '');
  final openBalCtrl = TextEditingController(
    text: existing != null && existing.openingBalancePaise > 0
        ? formatRupees(existing.openingBalancePaise, includeSymbol: false)
        : '0',
  );
  final contactPersonCtrl = TextEditingController(
    text: existing?.contactPerson ?? '',
  );
  final contactNoCtrl = TextEditingController(text: existing?.contactNo ?? '');
  final bankNameCtrl = TextEditingController(text: existing?.bankName ?? '');
  final bankAcCtrl = TextEditingController(text: existing?.bankAccountNo ?? '');
  final ifscCtrl = TextEditingController(text: existing?.ifscCode ?? '');
  final notesCtrl = TextEditingController(text: existing?.notes ?? '');
  String stateCode = existing?.stateCode ?? '09';
  String openType = existing?.openingBalanceType ?? 'credit';
  String? error;

  final result = await showDialog<Supplier?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModal) => AlertDialog(
        title: Text(
          existing == null ? 'New Supplier Information' : 'Edit Supplier',
        ),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 560,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Company & Location',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Company Name *',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: addressCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Address'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: cityCtrl,
                        decoration: const InputDecoration(labelText: 'City *'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: stateCode,
                        decoration: const InputDecoration(labelText: 'State *'),
                        items: indianStateCodes.entries
                            .map(
                              (e) => DropdownMenuItem(
                                value: e.key,
                                child: Text('${e.key} - ${e.value}'),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setModal(() => stateCode = v);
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
                        controller: pinCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Pin Code',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: countryCtrl,
                        decoration: const InputDecoration(labelText: 'Country'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: phoneCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Phone No.',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: emailCtrl,
                  decoration: const InputDecoration(labelText: 'Email'),
                ),
                const Divider(height: 22),
                const Text(
                  'Tax & Account Details',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: gstinCtrl,
                        onChanged: (_) => setModal(() {}),
                        decoration: InputDecoration(
                          labelText: 'GSTIN',
                          helperText:
                              gstinStateMismatch(gstinCtrl.text, stateCode)
                              ? 'Warning: prefix differs from state $stateCode'
                              : 'Offline format check (15 chars)',
                          helperStyle: TextStyle(
                            color: gstinStateMismatch(gstinCtrl.text, stateCode)
                                ? ShopBillColors.warningInk
                                : ShopBillColors.muted,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: panCtrl,
                        decoration: const InputDecoration(labelText: 'PAN No.'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: openBalCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Opening Balance (₹)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'credit', label: Text('Credit')),
                        ButtonSegment(value: 'debit', label: Text('Debit')),
                      ],
                      selected: {openType},
                      onSelectionChanged: (s) =>
                          setModal(() => openType = s.first),
                    ),
                  ],
                ),
                const Divider(height: 22),
                const Text(
                  'Contact & Bank Details',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: contactPersonCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Contact Person',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: contactNoCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Contact No. *',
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
                        controller: bankNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Bank Name',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: bankAcCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Bank A/c No.',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: ifscCtrl,
                        decoration: const InputDecoration(
                          labelText: 'IFSC Code',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(labelText: 'Remark / Note'),
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    error!,
                    style: const TextStyle(
                      color: ShopBillColors.dangerInk,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                final openPaise = parseRupeesToPaise(
                  openBalCtrl.text.trim().isEmpty ? '0' : openBalCtrl.text,
                );
                final saved = await env.store.upsertSupplier(
                  actor: actor,
                  supplier: Supplier(
                    id: existing?.id ?? '',
                    shopId: actor.shopId,
                    name: nameCtrl.text.trim(),
                    address: addressCtrl.text.trim(),
                    city: cityCtrl.text.trim(),
                    pinCode: pinCtrl.text.trim(),
                    country: countryCtrl.text.trim(),
                    email: emailCtrl.text.trim(),
                    phone: phoneCtrl.text.trim(),
                    stateCode: stateCode,
                    gstin: gstinCtrl.text.trim().toUpperCase(),
                    panNo: panCtrl.text.trim().toUpperCase(),
                    contactPerson: contactPersonCtrl.text.trim(),
                    contactNo: contactNoCtrl.text.trim(),
                    bankName: bankNameCtrl.text.trim(),
                    bankAccountNo: bankAcCtrl.text.trim(),
                    ifscCode: ifscCtrl.text.trim().toUpperCase(),
                    openingBalancePaise: openPaise,
                    openingBalanceType: openType,
                    notes: notesCtrl.text.trim(),
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx, saved);
              } catch (e) {
                setModal(() => error = '$e');
              }
            },
            child: const Text('Save Supplier'),
          ),
        ],
      ),
    ),
  );

  for (final c in [
    nameCtrl,
    addressCtrl,
    cityCtrl,
    pinCtrl,
    countryCtrl,
    emailCtrl,
    phoneCtrl,
    panCtrl,
    gstinCtrl,
    openBalCtrl,
    contactPersonCtrl,
    contactNoCtrl,
    bankNameCtrl,
    bankAcCtrl,
    ifscCtrl,
    notesCtrl,
  ]) {
    c.dispose();
  }
  return result;
}

class SuppliersScreen extends ConsumerStatefulWidget {
  const SuppliersScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends ConsumerState<SuppliersScreen> {
  final _searchCtrl = TextEditingController();
  List<Supplier> _suppliers = [];
  List<SupplierPayment> _payments = [];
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

  Future<void> _load([String q = '']) async {
    final sups = await widget.env.store.listSuppliers(query: q);
    final pays = await widget.env.store.listSupplierPayments();
    if (!mounted) return;
    setState(() {
      _suppliers = sups;
      _payments = pays;
      _loading = false;
    });
  }

  Future<void> _paySupplier(Supplier s) async {
    final amtCtrl = TextEditingController(
      text: s.balancePayablePaise > 0
          ? formatRupees(s.balancePayablePaise, includeSymbol: false)
          : '',
    );
    final refCtrl = TextEditingController();
    PaymentMethod method = PaymentMethod.bank;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text('Payment Out — ${s.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Payable Balance: ${formatRupees(s.balancePayablePaise)}',
                style: tabularNumberStyle,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amtCtrl,
                decoration: const InputDecoration(labelText: 'Amount Paid (₹)'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<PaymentMethod>(
                initialValue: method,
                decoration: const InputDecoration(labelText: 'Method'),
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
              const SizedBox(height: 8),
              TextField(
                controller: refCtrl,
                decoration: const InputDecoration(
                  labelText: 'UTR / Cheque Ref (optional)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save Payment'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        await widget.env.store.recordSupplierPayment(
          actor: widget.user,
          supplierId: s.id,
          amountPaise: parseRupeesToPaise(amtCtrl.text),
          method: method,
          referenceNo: refCtrl.text.trim(),
        );
        ref.read(dataRevisionProvider.notifier).bump();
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
    amtCtrl.dispose();
    refCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = widget.user.role == UserRole.admin;
    final totalPayable = _suppliers.fold<int>(
      0,
      (sum, s) => sum + (s.balancePayablePaise > 0 ? s.balancePayablePaise : 0),
    );

    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          Container(
            color: ShopBillColors.surface,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: _load,
                        decoration: const InputDecoration(
                          hintText:
                              'Search company name, GSTIN, city, or phone...',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                    ),
                    if (isAdmin) ...[
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () async {
                          final created = await showSupplierFormDialog(
                            context: context,
                            env: widget.env,
                            actor: widget.user,
                          );
                          if (created != null) await _load(_searchCtrl.text);
                        },
                        icon: const Icon(Icons.add_business_outlined, size: 18),
                        label: const Text('Add Supplier'),
                      ),
                    ],
                  ],
                ),
                const TabBar(
                  tabs: [
                    Tab(text: 'Suppliers'),
                    Tab(text: 'Account Balances'),
                    Tab(text: 'Payment History'),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    children: [
                      // 1. Directory
                      _suppliers.isEmpty
                          ? const Center(
                              child: Text(
                                'No suppliers yet. Click "Add Supplier" to register wholesalers.',
                                style: TextStyle(color: ShopBillColors.muted),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(12),
                              itemCount: _suppliers.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, i) {
                                final s = _suppliers[i];
                                return Card(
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
                                                s.name,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 15,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '${s.gstin.isNotEmpty ? 'GSTIN ${s.gstin}' : 'Unregistered'}'
                                                '${s.city.isNotEmpty ? ' · ${s.city}' : ''}'
                                                ' · State ${s.stateCode}'
                                                '${s.contactNo.isNotEmpty ? ' · ${s.contactNo}' : (s.phone.isNotEmpty ? ' · ${s.phone}' : '')}',
                                                style: tabularNumberStyle
                                                    .copyWith(
                                                      fontSize: 12,
                                                      color:
                                                          ShopBillColors.muted,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          children: [
                                            Text(
                                              formatRupees(
                                                s.balancePayablePaise,
                                              ),
                                              style: tabularNumberStyle
                                                  .copyWith(
                                                    fontWeight: FontWeight.w700,
                                                    color:
                                                        s.balancePayablePaise >
                                                            0
                                                        ? ShopBillColors
                                                              .dangerInk
                                                        : ShopBillColors
                                                              .primary,
                                                  ),
                                            ),
                                            if (isAdmin)
                                              Wrap(
                                                spacing: 4,
                                                children: [
                                                  if (s.balancePayablePaise > 0)
                                                    OutlinedButton(
                                                      onPressed: () =>
                                                          _paySupplier(s),
                                                      child: const Text(
                                                        'Payment Out',
                                                      ),
                                                    ),
                                                  IconButton(
                                                    tooltip: 'Edit',
                                                    icon: const Icon(
                                                      Icons.edit_outlined,
                                                    ),
                                                    onPressed: () async {
                                                      final updated =
                                                          await showSupplierFormDialog(
                                                            context: context,
                                                            env: widget.env,
                                                            actor: widget.user,
                                                            existing: s,
                                                          );
                                                      if (updated != null) {
                                                        await _load(
                                                          _searchCtrl.text,
                                                        );
                                                      }
                                                    },
                                                  ),
                                                ],
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                      // 2. Account Balances
                      ListView(
                        padding: const EdgeInsets.all(12),
                        children: [
                          Card(
                            color: ShopBillColors.dangerBg,
                            child: ListTile(
                              title: const Text(
                                'Total Payable to Suppliers',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              trailing: Text(
                                formatRupees(totalPayable),
                                style: tabularNumberStyle.copyWith(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: ShopBillColors.dangerInk,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          ..._suppliers.map(
                            (s) => Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                title: Text(s.name),
                                subtitle: Text(
                                  'Purchased ${formatRupees(s.totalPurchasedPaise)} · '
                                  'Paid ${formatRupees(s.totalPaidPaise)} · '
                                  'Open ${s.openingBalanceType.toUpperCase()} ${formatRupees(s.openingBalancePaise)}',
                                  style: tabularNumberStyle.copyWith(
                                    fontSize: 12,
                                  ),
                                ),
                                trailing: Text(
                                  formatRupees(s.balancePayablePaise),
                                  style: tabularNumberStyle.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: s.balancePayablePaise > 0
                                        ? ShopBillColors.dangerInk
                                        : ShopBillColors.primary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      // 3. Payment History
                      _payments.isEmpty
                          ? const Center(
                              child: Text(
                                'No supplier payments recorded yet.',
                                style: TextStyle(color: ShopBillColors.muted),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(12),
                              itemCount: _payments.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, i) {
                                final p = _payments[i];
                                return Card(
                                  child: ListTile(
                                    title: Text(p.supplierName),
                                    subtitle: Text(
                                      '${p.paymentDate} · ${p.method.name.toUpperCase()}'
                                      '${p.referenceNo.isNotEmpty ? ' · Ref ${p.referenceNo}' : ''}',
                                    ),
                                    trailing: Text(
                                      formatRupees(p.amountPaise),
                                      style: tabularNumberStyle.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: ShopBillColors.cta,
                                      ),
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
    );
  }
}
