/// Customer ledger with due balances, partial payment collection, and DPDP erase.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/i18n/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';

class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  final _searchCtrl = TextEditingController();
  List<Customer> _customers = [];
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
    final rows = await widget.env.store.listCustomers(query: q);
    if (!mounted) return;
    setState(() {
      _customers = rows;
      _loading = false;
    });
  }

  Future<void> _editCustomer([Customer? existing]) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
    final addrCtrl = TextEditingController(text: existing?.address ?? '');
    final gstinCtrl = TextEditingController(text: existing?.gstin ?? '');
    String stateCode = existing?.stateCode ?? '09';
    bool consent = existing?.consentGiven ?? false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text(existing == null ? 'Add Customer' : 'Edit Customer'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Customer Name *',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: phoneCtrl,
                    decoration: const InputDecoration(labelText: 'Phone'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: addrCtrl,
                    decoration: const InputDecoration(labelText: 'Address'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: gstinCtrl,
                    decoration: const InputDecoration(
                      labelText: 'GSTIN (optional)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: stateCode,
                    decoration: const InputDecoration(labelText: 'State'),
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
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: consent,
                    onChanged: (v) => setModal(() => consent = v ?? false),
                    title: const Text(
                      'Customer consents to store phone/details for billing (DPDP)',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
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

    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      await widget.env.store.upsertCustomer(
        Customer(
          id: existing?.id ?? '',
          shopId: widget.user.shopId,
          name: nameCtrl.text.trim(),
          phone: phoneCtrl.text.trim(),
          address: addrCtrl.text.trim(),
          gstin: gstinCtrl.text.trim(),
          stateCode: stateCode,
          consentGiven: consent,
        ),
      );
      await _load(_searchCtrl.text);
    }
    for (final c in [nameCtrl, phoneCtrl, addrCtrl, gstinCtrl]) {
      c.dispose();
    }
  }

  Future<void> _receivePayment(Customer c) async {
    final amtCtrl = TextEditingController(
      text: c.duePaise > 0
          ? formatRupees(c.duePaise, includeSymbol: false)
          : '',
    );
    final refCtrl = TextEditingController();
    PaymentMethod method = PaymentMethod.cash;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text('Receive Payment — ${c.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Pending due: ${formatRupees(c.duePaise)}',
                style: tabularNumberStyle,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amtCtrl,
                decoration: const InputDecoration(
                  labelText: 'Amount Received (₹)',
                ),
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
                  labelText: 'UPI / Cheque Ref (optional)',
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
        await widget.env.store.recordPayment(
          actor: widget.user,
          customerId: c.id,
          amountPaise: parseRupeesToPaise(amtCtrl.text),
          method: method,
          referenceNo: refCtrl.text.trim(),
        );
        await _load(_searchCtrl.text);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
    amtCtrl.dispose();
    refCtrl.dispose();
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
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: _load,
                  decoration: const InputDecoration(
                    hintText: 'Search customer name or phone...',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () => _editCustomer(),
                icon: const Icon(Icons.person_add_outlined, size: 18),
                label: Text(s.t('add_customer')),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _customers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final c = _customers[i];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15,
                                    ),
                                  ),
                                  Text(
                                    '${c.phone.isEmpty ? 'No phone' : c.phone}'
                                    '${c.gstin.isNotEmpty ? ' · GSTIN ${c.gstin}' : ''}'
                                    ' · ${c.consentGiven ? 'DPDP Consent ✓' : 'No consent flag'}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  formatRupees(c.duePaise),
                                  style: tabularNumberStyle.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: c.duePaise > 0
                                        ? ShopBillColors.dangerInk
                                        : ShopBillColors.primary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    if (c.duePaise > 0)
                                      OutlinedButton(
                                        onPressed: () => _receivePayment(c),
                                        child: Text(s.t('receive_payment')),
                                      ),
                                    IconButton(
                                      tooltip: 'Edit',
                                      icon: const Icon(Icons.edit_outlined),
                                      onPressed: () => _editCustomer(c),
                                    ),
                                    if (isAdmin)
                                      IconButton(
                                        tooltip: s.t('dpdp_delete'),
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          color: ShopBillColors.dangerInk,
                                        ),
                                        onPressed: () async {
                                          await widget.env.store
                                              .anonymizeCustomer(
                                                actor: widget.user,
                                                customerId: c.id,
                                              );
                                          await _load(_searchCtrl.text);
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
        ),
      ],
    );
  }
}
