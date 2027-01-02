/// Saved invoice history: reprint, WhatsApp share, Cancel, Credit Note, Debit Note.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/i18n/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../platform/invoice_pdf_renderer.dart';
import '../../platform/share_service.dart';
import '../../state/app_providers.dart';
import 'edit_invoice_dialog.dart';

class InvoicesScreen extends ConsumerStatefulWidget {
  const InvoicesScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends ConsumerState<InvoicesScreen> {
  final _searchCtrl = TextEditingController();
  List<Invoice> _invoices = [];
  List<CreditNote> _creditNotes = [];
  List<DebitNote> _debitNotes = [];
  Set<String> _rewindableIds = {};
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
    final invs = await widget.env.store.listInvoices(query: query);
    final cns = await widget.env.store.listCreditNotes();
    final dns = await widget.env.store.listDebitNotes();
    final rewindable = <String>{};
    for (final inv in invs) {
      if (inv.invoiceSeq > 0 &&
          await widget.env.store.canRewindInvoiceSequence(inv.id)) {
        rewindable.add(inv.id);
      }
    }
    if (!mounted) return;
    setState(() {
      _invoices = invs;
      _creditNotes = cns;
      _debitNotes = dns;
      _rewindableIds = rewindable;
      _loading = false;
    });
  }

  Future<void> _reprint(Invoice inv) async {
    final shop = await widget.env.store.getShop();
    final templates = await widget.env.store.listTemplates();
    final byId = templates.where((t) => t.id == inv.templateId);
    final byDefault = templates.where((t) => t.isDefault);
    final baseTpl = byId.isNotEmpty
        ? byId.first
        : (byDefault.isNotEmpty ? byDefault.first : templates.first);
    final snapshotTpl = inv.templateSnapshot.isNotEmpty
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
      template: snapshotTpl,
      mediaRootDir: widget.env.mediaDir,
    );
  }

  Future<void> _editInvoice(Invoice inv) async {
    final updated = await showEditInvoiceDialog(
      context: context,
      env: widget.env,
      actor: widget.user,
      invoice: inv,
    );
    if (updated == null || !mounted) return;
    ref.read(dataRevisionProvider.notifier).bump();
    await _load(_searchCtrl.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Updated ${updated.invoiceNumber}.')),
    );
  }

  Future<void> _rewindCancelledInvoice(Invoice inv) async {
    try {
      final renamed = await widget.env.store.rewindCancelledInvoiceSequence(
        actor: widget.user,
        invoiceId: inv.id,
      );
      ref.read(dataRevisionProvider.notifier).bump();
      await _load(_searchCtrl.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sequence rewound to #${inv.invoiceSeq} (cancelled bill renamed to $renamed).',
          ),
        ),
      );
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

  Future<void> _cancelInvoice(Invoice inv) async {
    final canRewind = await widget.env.store.canRewindInvoiceSequence(inv.id);
    if (!mounted) return;
    var rewindSeq = canRewind;
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text('Cancel ${inv.invoiceNumber}?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Marks this bill cancelled, restores stock, and issues a Credit Note.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(labelText: 'Reason'),
              ),
              const SizedBox(height: 12),
              if (canRewind)
                CheckboxListTile(
                  value: rewindSeq,
                  onChanged: (v) => setModal(() => rewindSeq = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    'Reuse invoice #${inv.invoiceSeq} for the next new bill',
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: const Text(
                    'Renames this cancelled row with -C so the sequence continues cleanly.',
                    style: TextStyle(fontSize: 11.5),
                  ),
                )
              else
                const Text(
                  'Sequence rewind is only available on the latest bill in the series.',
                  style: TextStyle(fontSize: 11.5, color: ShopBillColors.muted),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Back'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: ShopBillColors.dangerInk,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Cancel Invoice'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        await widget.env.store.cancelInvoice(
          actor: widget.user,
          invoiceId: inv.id,
          reason: reasonCtrl.text.trim().isEmpty
              ? 'Cancelled by admin'
              : reasonCtrl.text.trim(),
          rewindSequence: rewindSeq,
        );
        ref.read(dataRevisionProvider.notifier).bump();
        await _load(_searchCtrl.text);
        if (mounted && rewindSeq) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Cancelled. Next new invoice will reuse #${inv.invoiceSeq}.',
              ),
            ),
          );
        }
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
    reasonCtrl.dispose();
  }

  Future<void> _issueCreditNote(Invoice inv) async {
    final amtCtrl = TextEditingController(
      text: formatRupees(inv.grandTotalPaise, includeSymbol: false),
    );
    final reasonCtrl = TextEditingController(text: 'Sales return');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Credit Note for ${inv.invoiceNumber}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amtCtrl,
              decoration: const InputDecoration(
                labelText: 'Refund / Adjust Amount (₹)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Issue'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        final totalPaise = parseRupeesToPaise(amtCtrl.text);
        await widget.env.store.issueCreditNote(
          actor: widget.user,
          invoiceId: inv.id,
          reason: reasonCtrl.text.trim(),
          totalPaise: totalPaise,
          refundMethod: 'adjust_due',
        );
        ref.read(dataRevisionProvider.notifier).bump();
        await _load(_searchCtrl.text);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
    amtCtrl.dispose();
    reasonCtrl.dispose();
  }

  Future<void> _issueDebitNote() async {
    final partyCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final taxableCtrl = TextEditingController();
    final gstCtrl = TextEditingController(text: '0');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Debit Note'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: partyCtrl,
              decoration: const InputDecoration(labelText: 'Party / Supplier'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: taxableCtrl,
              decoration: const InputDecoration(
                labelText: 'Taxable Amount (₹)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: gstCtrl,
              decoration: const InputDecoration(labelText: 'GST Amount (₹)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        await widget.env.store.issueDebitNote(
          actor: widget.user,
          partyName: partyCtrl.text,
          reason: reasonCtrl.text,
          taxablePaise: parseRupeesToPaise(taxableCtrl.text),
          gstPaise: parseRupeesToPaise(
            gstCtrl.text.trim().isEmpty ? '0' : gstCtrl.text,
          ),
        );
        await _load(_searchCtrl.text);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
    partyCtrl.dispose();
    reasonCtrl.dispose();
    taxableCtrl.dispose();
    gstCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(langProvider));
    final isAdmin = widget.user.role == UserRole.admin;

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
                          hintText: 'Search invoice no or customer...',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                    ),
                    if (isAdmin) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _issueDebitNote,
                        icon: const Icon(Icons.note_add_outlined, size: 18),
                        label: Text(s.t('debit_note')),
                      ),
                    ],
                  ],
                ),
                const TabBar(
                  tabs: [
                    Tab(text: 'Invoices'),
                    Tab(text: 'Credit Notes'),
                    Tab(text: 'Debit Notes'),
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
                      ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: _invoices.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final inv = _invoices[i];
                          final cancelled =
                              inv.status == InvoiceStatus.cancelled;
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        inv.invoiceNumber,
                                        style: tabularNumberStyle.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                        ),
                                      ),
                                      Text(
                                        formatRupees(inv.grandTotalPaise),
                                        style: tabularNumberStyle.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                          color: cancelled
                                              ? ShopBillColors.muted
                                              : ShopBillColors.primary,
                                          decoration: cancelled
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${inv.invoiceDate} · ${inv.customerName} · '
                                    'Due ${formatRupees(inv.duePaise)} · ${inv.status.name.toUpperCase()}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () => _reprint(inv),
                                        icon: const Icon(
                                          Icons.print_outlined,
                                          size: 16,
                                        ),
                                        label: Text(s.t('reprint')),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: () async {
                                          final shop = await widget.env.store
                                              .getShop();
                                          await ShareService.openWhatsAppBill(
                                            shop: shop,
                                            invoice: inv,
                                          );
                                        },
                                        icon: const Icon(
                                          Icons.share_outlined,
                                          size: 16,
                                        ),
                                        label: Text(s.t('whatsapp')),
                                      ),
                                      if (isAdmin && !cancelled)
                                        OutlinedButton.icon(
                                          onPressed: () => _editInvoice(inv),
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 16,
                                          ),
                                          label: const Text('Edit'),
                                        ),
                                      if (!cancelled)
                                        OutlinedButton(
                                          onPressed: () =>
                                              _issueCreditNote(inv),
                                          child: Text(s.t('credit_note')),
                                        ),
                                      if (isAdmin &&
                                          cancelled &&
                                          _rewindableIds.contains(inv.id))
                                        OutlinedButton.icon(
                                          onPressed: () =>
                                              _rewindCancelledInvoice(inv),
                                          icon: const Icon(
                                            Icons.replay,
                                            size: 16,
                                          ),
                                          label: Text(
                                            'Rewind to #${inv.invoiceSeq}',
                                          ),
                                        ),
                                      if (isAdmin && !cancelled)
                                        OutlinedButton(
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor:
                                                ShopBillColors.dangerInk,
                                          ),
                                          onPressed: () => _cancelInvoice(inv),
                                          child: Text(s.t('cancel_inv')),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: _creditNotes.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final cn = _creditNotes[i];
                          return Card(
                            child: ListTile(
                              title: Text(
                                cn.noteNumber,
                                style: tabularNumberStyle.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text('${cn.noteDate} · ${cn.reason}'),
                              trailing: Text(
                                formatRupees(cn.totalPaise),
                                style: tabularNumberStyle.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: _debitNotes.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final dn = _debitNotes[i];
                          return Card(
                            child: ListTile(
                              title: Text(
                                dn.noteNumber,
                                style: tabularNumberStyle.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                '${dn.noteDate} · ${dn.partyName} · ${dn.reason}',
                              ),
                              trailing: Text(
                                formatRupees(dn.totalPaise),
                                style: tabularNumberStyle.copyWith(
                                  fontWeight: FontWeight.w700,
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
