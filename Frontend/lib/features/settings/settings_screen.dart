/// Settings: Shop Profile, Logo/Signature, 5 JSON Templates + Test Print, Backup/Restore, Users.
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/i18n/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/app_update_service.dart';
import '../../platform/invoice_pdf_renderer.dart';
import '../../platform/secure_key_store.dart';
import '../../state/app_providers.dart';
import '../auth/license_activation_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, required this.env, required this.user});
  final AppEnv env;
  final AppUser user;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  Shop? _shop;
  List<InvoiceTemplate> _templates = [];
  List<DocumentSequence> _sequences = [];
  List<AppUser> _users = [];
  String? _backupFolder;
  PriceRoundMode _roundMode = PriceRoundMode.roundUp5;
  bool _loading = true;

  final _nameCtrl = TextEditingController();
  final _ownerCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addrCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  final _bankCtrl = TextEditingController();
  final _termsCtrl = TextEditingController();
  final _footerCtrl = TextEditingController();
  final _prefixCtrl = TextEditingController();
  String _stateCode = '09';
  DocMode _docMode = DocMode.taxInvoice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _nameCtrl,
      _ownerCtrl,
      _phoneCtrl,
      _addrCtrl,
      _gstinCtrl,
      _upiCtrl,
      _bankCtrl,
      _termsCtrl,
      _footerCtrl,
      _prefixCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final shop = await widget.env.store.getShop();
    final tpls = await widget.env.store.listTemplates();
    final seqs = await widget.env.store.listDocumentSequences();
    final users = await widget.env.store.listUsers();
    final folder = await widget.env.store.getSetting('backup_folder');
    final roundKey = await widget.env.store.getSetting('price_round_mode');
    if (!mounted) return;
    setState(() {
      _shop = shop;
      _templates = tpls;
      _sequences = seqs;
      _users = users;
      _roundMode = PriceRoundMode.fromKey(roundKey);
      _backupFolder = folder ?? widget.env.backupsDir;
      _nameCtrl.text = shop.name;
      _ownerCtrl.text = shop.ownerName;
      _phoneCtrl.text = shop.phone;
      _addrCtrl.text = shop.address;
      _gstinCtrl.text = shop.gstin;
      _upiCtrl.text = shop.upiId;
      _bankCtrl.text = shop.bankDetails;
      _termsCtrl.text = shop.termsText;
      _footerCtrl.text = shop.footerNote;
      _prefixCtrl.text = shop.invoicePrefix;
      _stateCode = shop.stateCode;
      _docMode = shop.docMode;
      _loading = false;
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _saveShop() async {
    if (_shop == null) return;
    try {
      final updated = await widget.env.store.updateShop(
        actor: widget.user,
        shop: _shop!.copyWith(
          name: _nameCtrl.text,
          ownerName: _ownerCtrl.text,
          phone: _phoneCtrl.text,
          address: _addrCtrl.text,
          gstin: _gstinCtrl.text,
          upiId: _upiCtrl.text,
          bankDetails: _bankCtrl.text,
          termsText: _termsCtrl.text,
          footerNote: _footerCtrl.text,
          invoicePrefix: _prefixCtrl.text,
          stateCode: _stateCode,
          docMode: _docMode,
        ),
      );
      await widget.env.store.setSetting(
        'price_round_mode',
        _roundMode.storageKey,
      );
      setState(() => _shop = updated);
      ref.read(dataRevisionProvider.notifier).bump();
      _toast('Shop profile saved.');
    } catch (e) {
      _toast('Error: $e');
    }
  }

  Future<void> _uploadImage(MediaBucket bucket) async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return;
    final path = files.single.path;
    if (path == null) return;
    try {
      final bytes = await File(path).readAsBytes();
      final store = ImageStore(widget.env.mediaDir);
      final relPath = await store.saveCompressed(
        inputBytes: bytes,
        bucket: bucket,
      );
      final updated = _shop!.copyWith(
        logoPath: bucket == MediaBucket.logos ? relPath : _shop!.logoPath,
        signaturePath: bucket == MediaBucket.signatures
            ? relPath
            : _shop!.signaturePath,
      );
      await widget.env.store.updateShop(actor: widget.user, shop: updated);
      await widget.env.store.setSetting(
        'price_round_mode',
        _roundMode.storageKey,
      );
      setState(() => _shop = updated);
      _toast(
        bucket == MediaBucket.logos
            ? 'Logo saved (<=400px).'
            : 'Signature saved (<=400px).',
      );
    } catch (e) {
      _toast('Image error: $e');
    }
  }

  Future<void> _customizeTemplate(InvoiceTemplate tpl) async {
    final cfg = Map<String, dynamic>.from(tpl.config);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text('Customize ${tpl.name}'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: (cfg['logo_position'] as String?) ?? 'left',
                    decoration: const InputDecoration(
                      labelText: 'Logo Position',
                    ),
                    items: const [
                      DropdownMenuItem(value: 'left', child: Text('Left')),
                      DropdownMenuItem(value: 'center', child: Text('Center')),
                      DropdownMenuItem(value: 'right', child: Text('Right')),
                    ],
                    onChanged: (v) {
                      if (v != null) setModal(() => cfg['logo_position'] = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  if (tpl.paperSize == 'A4' || tpl.paperSize == 'A5') ...[
                    DropdownButtonFormField<String>(
                      initialValue:
                          (cfg['orientation'] as String?) == 'landscape'
                          ? 'landscape'
                          : 'portrait',
                      decoration: const InputDecoration(
                        labelText: 'Orientation',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'portrait',
                          child: Text('Portrait'),
                        ),
                        DropdownMenuItem(
                          value: 'landscape',
                          child: Text('Landscape'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setModal(() => cfg['orientation'] = v);
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  DropdownButtonFormField<String>(
                    initialValue:
                        [
                          '#0F6B4E',
                          '#165A8A',
                          '#1A2630',
                          '#1C242B',
                          '#8B3A2B',
                        ].contains(cfg['accent_color'])
                        ? cfg['accent_color'] as String
                        : '#0F6B4E',
                    decoration: const InputDecoration(
                      labelText: 'Accent Color',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: '#0F6B4E',
                        child: Text('Ledger Green (#0F6B4E)'),
                      ),
                      DropdownMenuItem(
                        value: '#165A8A',
                        child: Text('Steel Blue (#165A8A)'),
                      ),
                      DropdownMenuItem(
                        value: '#1A2630',
                        child: Text('Slate Navy (#1A2630)'),
                      ),
                      DropdownMenuItem(
                        value: '#1C242B',
                        child: Text('Print Black (#1C242B)'),
                      ),
                      DropdownMenuItem(
                        value: '#8B3A2B',
                        child: Text('Terracotta (#8B3A2B)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setModal(() => cfg['accent_color'] = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  for (final entry in const <String, String>{
                    'show_hsn': 'Show HSN / SAC column',
                    'show_mrp': 'Show MRP column',
                    'show_discount': 'Show Discount',
                    'show_tax_split': 'Show CGST/SGST/IGST split',
                    'show_upi_qr': 'Show UPI Payment QR',
                    'show_signature': 'Show Signature',
                    'show_bank_details': 'Show Bank Details',
                    'show_amount_words': 'Show Amount in Words',
                    'show_terms': 'Show Terms & Conditions',
                  }.entries)
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        entry.value,
                        style: const TextStyle(fontSize: 13),
                      ),
                      value: cfg[entry.key] as bool? ?? true,
                      onChanged: (v) => setModal(() => cfg[entry.key] = v),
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
    if (saved == true) {
      await widget.env.store.saveTemplateConfig(
        actor: widget.user,
        templateId: tpl.id,
        config: cfg,
        setDefault: tpl.isDefault,
      );
      await _load();
      _toast('Template updated.');
    }
  }

  Invoice _buildSampleInvoice({DocMode? docModeOverride}) {
    final mode = docModeOverride ?? _docMode;
    final isTax = mode == DocMode.taxInvoice;
    return Invoice(
      id: 'preview',
      shopId: _shop!.id,
      invoiceNumber: '${_shop!.invoicePrefix}-2627-00001',
      invoiceSeq: 1,
      financialYear: '2627',
      docMode: mode,
      supplyType: SupplyType.intra,
      placeOfSupply: '${_shop!.stateCode}-${_shop!.stateName}',
      invoiceDate: '2026-12-20',
      customerName: 'Sample Customer',
      customerPhone: '9876543210',
      subtotalPaise: 158000,
      itemDiscountPaise: 5000,
      billDiscountType: DiscountType.amount,
      billDiscountValue: 0,
      billDiscountPaise: 0,
      taxableTotalPaise: isTax ? 145714 : 153000,
      cgstPaise: isTax ? 3643 : 0,
      sgstPaise: isTax ? 3643 : 0,
      igstPaise: 0,
      roundOffPaise: 0,
      grandTotalPaise: 153000,
      paidPaise: 120000,
      duePaise: 33000,
      paymentStatus: 'partial',
      status: InvoiceStatus.active,
      termsSnapshot: _shop!.termsText,
      items: [
        InvoiceItem(
          id: '1',
          productName: 'Cotton Printed Saree',
          hsnCode: '5208',
          unit: 'PCS',
          qtyMilli: 1000,
          mrpPaise: 140000,
          costPricePaise: 70000,
          unitPricePaise: 120000,
          discountPaise: 5000,
          taxablePaise: isTax ? 109524 : 115000,
          gstRateBps: isTax ? 500 : 0,
          cgstPaise: isTax ? 2738 : 0,
          sgstPaise: isTax ? 2738 : 0,
          igstPaise: 0,
          lineTotalPaise: 115000,
        ),
        InvoiceItem(
          id: '2',
          productName: 'Silk Blouse Piece',
          hsnCode: '5007',
          unit: 'PCS',
          qtyMilli: 1000,
          mrpPaise: 45000,
          costPricePaise: 24000,
          unitPricePaise: 38000,
          discountPaise: 0,
          taxablePaise: isTax ? 36190 : 38000,
          gstRateBps: isTax ? 500 : 0,
          cgstPaise: isTax ? 905 : 0,
          sgstPaise: isTax ? 905 : 0,
          igstPaise: 0,
          lineTotalPaise: 38000,
        ),
      ],
    );
  }

  Future<void> _testPrint(InvoiceTemplate tpl) async {
    await InvoicePdfRenderer.printInvoice(
      shop: _shop!,
      invoice: _buildSampleInvoice(),
      template: tpl,
      mediaRootDir: widget.env.mediaDir,
    );
  }

  Future<void> _createBackup() async {
    final pwdCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Password-Encrypted Backup'),
        content: TextField(
          controller: pwdCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Backup Password (10+ chars, Aa1!)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Encrypt & Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        final targetDir = _backupFolder ?? widget.env.backupsDir;
        final stamp = DateTime.now()
            .toIso8601String()
            .replaceAll(':', '-')
            .split('.')
            .first;
        final outFile = p.join(targetDir, 'shopbill-$stamp.sbk');
        const service = BackupService();
        final keyHex = await SecureKeyStore().getOrCreateDbKeyHex(
          dbAlreadyExists: true,
        );
        await service.createEncryptedBackup(
          dbFilePath: widget.env.dbPath,
          mediaDirPath: widget.env.mediaDir,
          outputFilePath: outFile,
          password: pwdCtrl.text,
          deviceId: widget.env.deviceId,
          encryptionKeyHex: keyHex,
          liveDb: widget.env.store.db,
        );
        _toast('Encrypted backup created: $outFile');
      } catch (e) {
        _toast('Backup failed: $e');
      }
    }
    pwdCtrl.dispose();
  }

  Future<void> _restoreBackup() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || picked.single.path == null || !mounted) return;
    final pwdCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore Encrypted Backup'),
        content: TextField(
          controller: pwdCtrl,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Backup Password'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        const service = BackupService();
        final manifest = await service.inspectBackupManifest(
          backupFilePath: picked.single.path!,
          password: pwdCtrl.text,
        );
        if (!mounted) return;
        final createdAt = (manifest['created_at'] as String?) ?? 'Unknown date';
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Confirm Restore & Device Role'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Backup date: $createdAt',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Warning: Restoring replaces all current data. Any bills or entries created after this backup date will be permanently lost.',
                  style: TextStyle(color: ShopBillColors.dangerInk),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Is this replacing the old device, or adding a second one?',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Both options assign a new invoice series so numbers never collide. A second device must register online once before billing.',
                  style: TextStyle(fontSize: 12, color: ShopBillColors.muted),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, null),
                child: const Text('Cancel'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx, 'second'),
                child: const Text('Adding a Second Device'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, 'replace'),
                child: const Text('Replacing Old Device'),
              ),
            ],
          ),
        );
        if (choice == null || !mounted) return;

        final keyStore = SecureKeyStore();
        final keyHex = await keyStore.getOrCreateDbKeyHex(
          dbAlreadyExists: await File(widget.env.dbPath).exists(),
        );
        await service.restoreEncryptedBackup(
          backupFilePath: picked.single.path!,
          password: pwdCtrl.text,
          targetDbFilePath: widget.env.dbPath,
          targetMediaDirPath: widget.env.mediaDir,
          targetEncryptionKeyHex: keyHex,
          closeConnections: () => widget.env.store.db.close(),
        );
        final nextCode = nextLocalSeriesCode(widget.env.seriesCode);
        await keyStore.setSeriesCode(nextCode);
        await keyStore.setSeriesPendingRegistration(choice == 'second');
        ref.invalidate(appEnvProvider);
        _toast(
          choice == 'second'
              ? 'Backup restored. Register series online in Settings -> Cloud Sync before billing.'
              : 'Backup restored on new series $nextCode.',
        );
      } catch (e) {
        _toast('Restore failed: $e');
      }
    }
    pwdCtrl.dispose();
  }

  Future<void> _addUser() async {
    final userCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final pwdCtrl = TextEditingController();
    UserRole role = UserRole.cashier;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Add Staff User'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Full Name'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: userCtrl,
                decoration: const InputDecoration(labelText: 'Username'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: pwdCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password (min 6)',
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<UserRole>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Role'),
                items: UserRole.values
                    .map(
                      (r) => DropdownMenuItem(
                        value: r,
                        child: Text(r.name.toUpperCase()),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setModal(() => role = v);
                },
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
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        await widget.env.store.createUser(
          actor: widget.user,
          username: userCtrl.text,
          fullName: nameCtrl.text,
          role: role,
          password: pwdCtrl.text,
        );
        await _load();
      } catch (e) {
        _toast('Error: $e');
      }
    }
    userCtrl.dispose();
    nameCtrl.dispose();
    pwdCtrl.dispose();
  }

  Future<void> _editSequence(DocumentSequence seq) async {
    final prefixCtrl = TextEditingController(text: seq.prefix);
    final patternCtrl = TextEditingController(text: seq.formatPattern);
    final nextCtrl = TextEditingController(text: '${seq.nextSeq}');
    bool resetMonthly = seq.resetMonthly;
    String? error;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          String preview = '-';
          try {
            preview = formatDocumentSequence(
              pattern: patternCtrl.text,
              prefix: '${prefixCtrl.text.trim()}${widget.env.seriesCode}',
              sequence: int.tryParse(nextCtrl.text.trim()) ?? 1,
              date: DateTime.now(),
              minDigits: seq.minDigits,
              enforceRule46Limit: false,
            );
          } catch (_) {
            preview = 'Invalid';
          }
          return AlertDialog(
            title: Text('Sequence — ${seq.label}'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: prefixCtrl,
                          onChanged: (_) => setModal(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Prefix',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: nextCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setModal(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Next Seq *',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: patternCtrl,
                    onChanged: (_) => setModal(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Format Pattern',
                      helperText: 'Tokens: PREFIX, FY, YYYY, YY, MM, MMM, SEQ',
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: resetMonthly,
                    onChanged: (v) => setModal(() => resetMonthly = v ?? false),
                    title: const Text(
                      'Reset Monthly (when MM/MMM token is used)',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: ShopBillColors.sidebarActive.withValues(
                        alpha: 0.45,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Preview: $preview (${preview.length} chars)',
                      style: tabularNumberStyle.copyWith(
                        fontWeight: FontWeight.w700,
                        color: ShopBillColors.sidebar,
                      ),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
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
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  try {
                    await widget.env.store.saveDocumentSequence(
                      actor: widget.user,
                      sequence: DocumentSequence(
                        id: seq.id,
                        docKey: seq.docKey,
                        label: seq.label,
                        prefix: prefixCtrl.text.trim(),
                        nextSeq: int.parse(nextCtrl.text.trim()),
                        formatPattern: patternCtrl.text.trim(),
                        minDigits: seq.minDigits,
                        resetMonthly: resetMonthly,
                      ),
                    );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    setModal(() => error = '$e');
                  }
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    prefixCtrl.dispose();
    patternCtrl.dispose();
    nextCtrl.dispose();
    if (saved == true) {
      await _load();
      _toast('Sequence saved.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S(ref.watch(langProvider));
    final isAdmin = widget.user.role == UserRole.admin;
    if (_loading) return const Center(child: CircularProgressIndicator());

    return DefaultTabController(
      length: 6,
      child: Column(
        children: [
          Container(
            color: ShopBillColors.surface,
            child: TabBar(
              isScrollable: true,
              tabs: [
                Tab(text: s.t('shop_profile')),
                Tab(text: s.t('templates')),
                const Tab(text: 'Sequences'),
                Tab(text: s.t('storage_backup')),
                Tab(text: s.t('users')),
                const Tab(text: 'Cloud Sync'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                // 1. Shop Profile
                ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    TextField(
                      controller: _nameCtrl,
                      decoration: InputDecoration(labelText: s.t('shop_name')),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _ownerCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Owner Name',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _phoneCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Phone',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _addrCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Shop Address',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _stateCode,
                            decoration: InputDecoration(
                              labelText: s.t('state'),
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
                              if (v != null) setState(() => _stateCode = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _gstinCtrl,
                            decoration: const InputDecoration(
                              labelText: 'GSTIN (optional)',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<DocMode>(
                            initialValue: _docMode,
                            decoration: const InputDecoration(
                              labelText: 'Default Document Mode',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: DocMode.taxInvoice,
                                child: Text('Tax Invoice (GST Registered)'),
                              ),
                              DropdownMenuItem(
                                value: DocMode.billOfSupply,
                                child: Text(
                                  'Bill of Supply (Composition / Unregistered)',
                                ),
                              ),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _docMode = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 140,
                          child: TextField(
                            controller: _prefixCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Bill Prefix',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _upiCtrl,
                            decoration: const InputDecoration(
                              labelText: 'UPI ID (for QR)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _bankCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Bank Details',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _termsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Terms & Conditions',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _footerCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Footer Note',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<PriceRoundMode>(
                      initialValue: _roundMode,
                      decoration: const InputDecoration(
                        labelText: 'Default Margin Price Round-Off',
                      ),
                      items: PriceRoundMode.values
                          .map(
                            (m) => DropdownMenuItem(
                              value: m,
                              child: Text(m.label),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _roundMode = v);
                      },
                    ),
                    const SizedBox(height: 14),
                    if (isAdmin)
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _uploadImage(MediaBucket.logos),
                            icon: const Icon(Icons.image_outlined, size: 18),
                            label: Text(s.t('upload_logo')),
                          ),
                          OutlinedButton.icon(
                            onPressed: () =>
                                _uploadImage(MediaBucket.signatures),
                            icon: const Icon(Icons.draw_outlined, size: 18),
                            label: Text(s.t('upload_signature')),
                          ),
                          FilledButton(
                            onPressed: _saveShop,
                            child: Text(s.t('save_changes')),
                          ),
                        ],
                      ),
                  ],
                ),

                // 2. Invoice Templates Gallery + Live PDF Preview
                _TemplatesGalleryView(
                  templates: _templates,
                  shop: _shop!,
                  mediaRootDir: widget.env.mediaDir,
                  isAdmin: isAdmin,
                  defaultDocMode: _docMode,
                  testPrintLabel: s.t('test_print'),
                  buildSampleInvoice: (mode) =>
                      _buildSampleInvoice(docModeOverride: mode),
                  onTestPrint: _testPrint,
                  onCustomize: _customizeTemplate,
                  onSetDefault: (tpl) async {
                    await widget.env.store.saveTemplateConfig(
                      actor: widget.user,
                      templateId: tpl.id,
                      config: tpl.config,
                      setDefault: true,
                    );
                    await _load();
                    _toast('${tpl.name} set as default template.');
                  },
                ),

                // 3. Document Sequences (HiTech-inspired configurable series)
                ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _sequences.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final seq = _sequences[i];
                    final sample = formatDocumentSequence(
                      pattern: seq.formatPattern,
                      prefix: seq.prefix,
                      sequence: seq.nextSeq,
                      date: DateTime.now(),
                      minDigits: seq.minDigits,
                      enforceRule46Limit: false,
                    );
                    return Card(
                      child: ListTile(
                        title: Text(
                          seq.label,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          'Pattern: ${seq.formatPattern} · Next: ${seq.nextSeq}'
                          '${seq.resetMonthly ? ' · Reset Monthly' : ''}',
                          style: tabularNumberStyle.copyWith(fontSize: 12),
                        ),
                        trailing: Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: ShopBillColors.sidebarActive,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                sample,
                                style: tabularNumberStyle.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: ShopBillColors.sidebar,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            if (isAdmin)
                              OutlinedButton(
                                onPressed: () => _editSequence(seq),
                                child: const Text('Edit'),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),

                // 4. Storage & Encrypted Backup
                ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Local Data Storage (SQLite3MultipleCiphers)',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Database: ${widget.env.dbPath}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            Text(
                              'Backup Folder: $_backupFolder',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton(
                                  onPressed: () async {
                                    final chosen =
                                        await FilePicker.getDirectoryPath();
                                    if (chosen != null) {
                                      await widget.env.store.setSetting(
                                        'backup_folder',
                                        chosen,
                                      );
                                      setState(() => _backupFolder = chosen);
                                    }
                                  },
                                  child: const Text('Choose Backup Folder'),
                                ),
                                FilledButton.icon(
                                  onPressed: _createBackup,
                                  icon: const Icon(
                                    Icons.lock_outline,
                                    size: 18,
                                  ),
                                  label: Text(s.t('create_backup')),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _restoreBackup,
                                  icon: const Icon(Icons.restore, size: 18),
                                  label: Text(s.t('restore_backup')),
                                ),
                                OutlinedButton(
                                  onPressed: () async {
                                    await widget.env.store.vacuum();
                                    _toast('Database compacted (VACUUM).');
                                  },
                                  child: const Text('Compact DB'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),

                // 4. Users
                ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (isAdmin)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.icon(
                          onPressed: _addUser,
                          icon: const Icon(Icons.person_add_outlined, size: 18),
                          label: const Text('Add Cashier / Admin'),
                        ),
                      ),
                    const SizedBox(height: 12),
                    ..._users.map(
                      (u) => Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          title: Text(u.fullName),
                          subtitle: Text(
                            '@${u.username} · ${u.role.name.toUpperCase()}',
                          ),
                          trailing:
                              (isAdmin && u.isActive && u.id != widget.user.id)
                              ? TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: ShopBillColors.dangerInk,
                                  ),
                                  onPressed: () async {
                                    final confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text(
                                          'Remove Staff Access',
                                        ),
                                        content: Text(
                                          'Disable @${u.username}? They will not be able to log in again. Their name stays on all old bills.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text('Cancel'),
                                          ),
                                          FilledButton(
                                            style: FilledButton.styleFrom(
                                              backgroundColor:
                                                  ShopBillColors.dangerInk,
                                            ),
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: const Text('Remove staff'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirm != true) return;
                                    try {
                                      await widget.env.store.deactivateUser(
                                        actor: widget.user,
                                        userId: u.id,
                                      );
                                      await _load();
                                      _toast(
                                        'Staff removed. Historical bills kept.',
                                      );
                                    } catch (e) {
                                      _toast('Failed: $e');
                                    }
                                  },
                                  child: const Text('Remove staff'),
                                )
                              : Text(u.isActive ? 'Active' : 'Disabled'),
                        ),
                      ),
                    ),
                  ],
                ),

                // 6. Optional Cloud Sync (Supabase Free Tier)
                _CloudSyncTab(
                  env: widget.env,
                  shopId: _shop?.id ?? widget.user.shopId,
                  isAdmin: isAdmin,
                  onSynced: () {
                    ref.read(dataRevisionProvider.notifier).bump();
                    _load();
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

class _CloudSyncTab extends ConsumerStatefulWidget {
  const _CloudSyncTab({
    required this.env,
    required this.shopId,
    required this.isAdmin,
    required this.onSynced,
  });

  final AppEnv env;
  final String shopId;
  final bool isAdmin;
  final VoidCallback onSynced;

  @override
  ConsumerState<_CloudSyncTab> createState() => _CloudSyncTabState();
}

class _CloudSyncTabState extends ConsumerState<_CloudSyncTab> {
  final _keyStore = SecureKeyStore();
  final _urlCtrl = TextEditingController();
  final _anonKeyCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  SupabaseSession? _session;
  String? _lastSyncedAt;
  String? _linkedShopId;
  String? _statusMsg;
  List<NegativeStockAlert> _negativeAlerts = const [];
  List<String> _syncConflicts = const [];
  bool _busy = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _anonKeyCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadState() async {
    final url = await widget.env.store.getSetting('supabase_url') ?? '';
    final anon = await widget.env.store.getSetting('supabase_anon_key') ?? '';
    final email = await widget.env.store.getSetting('supabase_email') ?? '';
    final last = await widget.env.store.getSetting('sync_last_at');
    final linked = await widget.env.store.getSetting('sync_shop_id');
    final session = await _keyStore.readSupabaseSession();
    if (!mounted) return;
    setState(() {
      _urlCtrl.text = (url.isNotEmpty && url.contains('.neon.tech'))
          ? url
          : kDefaultNeonApiUrl;
      _anonKeyCtrl.text = anon;
      _emailCtrl.text = email;
      _lastSyncedAt = last;
      _linkedShopId = linked;
      _session = session;
      _loading = false;
    });
  }

  void _setStatus(String msg) {
    if (!mounted) return;
    setState(() => _statusMsg = msg);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<bool> _ensureCloudSyncAllowed() async {
    try {
      final license = await ref.read(licenseStatusProvider.future);
      if (license.canUseCloudSync) return true;
      _setStatus(
        'Cloud Sync requires a Sync Pro license (or active 7-day trial).',
      );
      return false;
    } catch (_) {
      _setStatus('Could not verify license status for Cloud Sync.');
      return false;
    }
  }

  Future<void> _connect({required bool isSignUp}) async {
    if (!await _ensureCloudSyncAllowed()) return;
    final url = _urlCtrl.text.trim();
    final isNeon = url.contains('.neon.tech');
    final anon = isNeon ? '' : _anonKeyCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    final pwd = _passwordCtrl.text;
    if (url.isEmpty ||
        (!isNeon && anon.isEmpty) ||
        email.isEmpty ||
        pwd.isEmpty) {
      _setStatus(
        isNeon
            ? 'Fill Cloud API URL, Email, and Password.'
            : 'Fill Project URL, Anon Key, Email, and Password.',
      );
      return;
    }
    setState(() => _busy = true);
    final svc = SupabaseSyncService(projectUrl: url, anonKey: anon);
    try {
      final session = isSignUp
          ? await svc.signUp(email: email, password: pwd)
          : await svc.signIn(email: email, password: pwd);
      final shopId = await svc.ensureShopMembership(
        session: session,
        localShopId: widget.shopId,
      );
      await widget.env.store.setSetting('supabase_url', url);
      if (!isNeon) {
        await widget.env.store.setSetting('supabase_anon_key', anon);
      }
      await widget.env.store.setSetting('supabase_email', session.email);
      await widget.env.store.setSetting('sync_shop_id', shopId);
      await _keyStore.saveSupabaseSession(session);
      if (!mounted) return;
      setState(() {
        _session = session;
        _linkedShopId = shopId;
        _passwordCtrl.clear();
      });
      _setStatus(
        'Connected to ${isNeon ? 'Neon Cloud' : 'Supabase'} as ${session.email}.',
      );
    } catch (e) {
      _setStatus('Cloud connect failed: $e');
    } finally {
      svc.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncNow() async {
    if (!await _ensureCloudSyncAllowed()) return;
    final url = _urlCtrl.text.trim();
    final isNeon = url.contains('.neon.tech');
    final anon = isNeon ? '' : _anonKeyCtrl.text.trim();
    var session = _session;
    if (session == null || url.isEmpty || (!isNeon && anon.isEmpty)) {
      _setStatus('Sign in to Cloud Sync first.');
      return;
    }
    setState(() => _busy = true);
    final svc = SupabaseSyncService(projectUrl: url, anonKey: anon);
    try {
      final lastSeq =
          int.tryParse(
            await widget.env.store.getSetting('sync_last_seq') ?? '',
          ) ??
          0;
      SyncReport report;
      try {
        report = await svc.syncNow(
          db: widget.env.store.db,
          session: session,
          localShopId: widget.shopId,
          lastSyncedAt: _lastSyncedAt,
          lastServerSeq: lastSeq,
        );
      } on SyncException catch (e) {
        if (!e.isUnauthorized || session.refreshToken.isEmpty) rethrow;
        session = await svc.refreshSession(session);
        await _keyStore.saveSupabaseSession(session);
        report = await svc.syncNow(
          db: widget.env.store.db,
          session: session,
          localShopId: widget.shopId,
          lastSyncedAt: _lastSyncedAt,
          lastServerSeq: lastSeq,
        );
      }
      await widget.env.store.setSetting('sync_last_at', report.syncedAt);
      await widget.env.store.setSetting(
        'sync_last_seq',
        '${report.lastServerSeq}',
      );
      await widget.env.store.setSetting('sync_shop_id', report.shopId);
      if (!mounted) return;
      setState(() {
        _session = session;
        _lastSyncedAt = report.syncedAt;
        _linkedShopId = report.shopId;
        _negativeAlerts = report.negativeStockAlerts;
        _syncConflicts = report.conflicts;
      });
      widget.onSynced();
      final suffix = [
        if (report.negativeStockAlerts.isNotEmpty)
          '${report.negativeStockAlerts.length} negative stock alert(s)',
        if (report.conflicts.isNotEmpty)
          '${report.conflicts.length} conflict(s)',
      ].join(' · ');
      _setStatus(
        'Synced! Pushed ${report.pushedCount} · Pulled ${report.pulledCount} row(s)'
        '${suffix.isEmpty ? '.' : ' ($suffix).'}',
      );
    } catch (e) {
      _setStatus('Sync failed: $e');
    } finally {
      svc.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkForUpdates() async {
    setState(() => _busy = true);
    final info = await AppUpdateService.fetchLatest();
    if (!mounted) return;
    setState(() => _busy = false);
    if (info == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not check for updates right now. Check your internet connection.',
          ),
        ),
      );
      return;
    }
    if (info.isNewerThan()) {
      await showAppUpdateDialog(context, info);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'ShopBill is up to date (${AppUpdateService.currentDisplayLabel}).',
        ),
      ),
    );
  }

  Future<void> _registerSecondDeviceSeries() async {
    final serialCtrl = TextEditingController();
    final actCtrl = TextEditingController();
    final anonCtrl = TextEditingController(
      text: kDefaultSupabaseAnonKey.isNotEmpty
          ? kDefaultSupabaseAnonKey
          : _anonKeyCtrl.text.trim(),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Register Device Series Online'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (kDefaultSupabaseAnonKey.isEmpty) ...[
              TextField(
                controller: anonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Supabase Anon Key',
                ),
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: serialCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Serial Key'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: actCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Activation Key'),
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
            child: const Text('Allocate Series'),
          ),
        ],
      ),
    );
    if (ok == true) {
      setState(() => _busy = true);
      final url = _urlCtrl.text.trim().isEmpty
          ? kDefaultNeonApiUrl
          : _urlCtrl.text.trim();
      final svc = LicenseService(
        projectUrl: url,
        anonKey: anonCtrl.text.trim(),
      );
      try {
        final code = await svc.allocateSeriesCode(
          licenseKey: serialCtrl.text,
          activationKey: actCtrl.text,
          deviceId: widget.env.deviceId,
          platform: Platform.isAndroid
              ? 'android'
              : (Platform.isWindows ? 'windows' : 'linux'),
          session: _session,
        );
        await _keyStore.setSeriesCode(code);
        await _keyStore.setSeriesPendingRegistration(false);
        ref.invalidate(appEnvProvider);
        _setStatus('Registered unique device series: $code');
      } catch (e) {
        _setStatus('Series registration failed: $e');
      } finally {
        svc.close();
        if (mounted) setState(() => _busy = false);
      }
    }
    serialCtrl.dispose();
    actCtrl.dispose();
    anonCtrl.dispose();
  }

  Future<void> _disconnect() async {
    await _keyStore.clearSupabaseSession();
    await widget.env.store.setSetting('sync_last_at', '');
    await widget.env.store.setSetting('sync_last_seq', '0');
    await widget.env.store.setSetting('sync_shop_id', '');
    if (!mounted) return;
    setState(() {
      _session = null;
      _lastSyncedAt = null;
      _linkedShopId = null;
    });
    _setStatus('Disconnected. Local offline billing continues unaffected.');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final connected = _session != null;
    final license = ref.watch(licenseStatusProvider).asData?.value;
    final canSync = license?.canUseCloudSync ?? false;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (license != null)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: ListTile(
              leading: Icon(
                license.canWrite ? Icons.verified_outlined : Icons.lock_clock,
                color: license.canWrite
                    ? ShopBillColors.primary
                    : ShopBillColors.dangerInk,
              ),
              title: Text(
                'Plan: ${license.plan.label}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '${license.licenseKeyMasked != null ? '${license.licenseKeyMasked} · ' : ''}'
                '${license.message}\nDevice ID: ${widget.env.deviceId} · Series: ${widget.env.seriesCode}',
              ),
              trailing: OutlinedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => LicenseActivationScreen(
                        env: widget.env,
                        allowBack: true,
                      ),
                    ),
                  );
                },
                child: const Text('Activate / Move'),
              ),
            ),
          ),
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: ListTile(
            leading: const Icon(
              Icons.system_update_outlined,
              color: ShopBillColors.primary,
            ),
            title: const Text(
              'App Updates',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'Installed: ${AppUpdateService.currentDisplayLabel}',
            ),
            trailing: Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => AppUpdateService.openUrl(kReleasesPageUrl),
                  child: const Text('Releases'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _checkForUpdates,
                  child: const Text('Check now'),
                ),
              ],
            ),
          ),
        ),
        if (widget.env.seriesPendingRegistration)
          Card(
            color: ShopBillColors.warningBg,
            margin: const EdgeInsets.only(bottom: 12),
            child: ListTile(
              leading: const Icon(
                Icons.confirmation_number_outlined,
                color: ShopBillColors.warningInk,
              ),
              title: const Text(
                'Second Device Series Registration Required',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Register online once to receive an unused series code before billing.',
              ),
              trailing: FilledButton(
                onPressed: _busy ? null : _registerSecondDeviceSeries,
                child: const Text('Register Online'),
              ),
            ),
          ),
        if (license != null && !canSync)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShopBillColors.warningBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: ShopBillColors.ledgerBorder),
            ),
            child: const Text(
              'Cloud Sync requires a Sync Pro license (or active 7-day trial). Local offline billing & backups continue working.',
              style: TextStyle(
                fontSize: 12.5,
                color: ShopBillColors.warningInk,
              ),
            ),
          ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: ShopBillColors.subtleRow,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ShopBillColors.ledgerBorder),
          ),
          child: const Text(
            'Optional Desktop <-> Android sync using Neon Lakebase Postgres (shared DB with strict shop_id isolation).\n'
            'Local encrypted SQLite is always primary — billing works 100% offline.',
            style: TextStyle(fontSize: 13, color: ShopBillColors.ink),
          ),
        ),
        const SizedBox(height: 12),
        if (connected)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Connected: ${_session!.email}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: ShopBillColors.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('Shop ID: ${_linkedShopId ?? widget.shopId}'),
                  Text(
                    'Last synced: ${(_lastSyncedAt == null || _lastSyncedAt!.isEmpty) ? 'Never' : _lastSyncedAt}',
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tip: Set unique invoice prefixes (e.g. PC on desktop, MB on phone) in Sequences tab.',
                    style: TextStyle(fontSize: 12, color: ShopBillColors.muted),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: (_busy || !canSync) ? null : _syncNow,
                        icon: const Icon(Icons.sync, size: 18),
                        label: Text(_busy ? 'Syncing...' : 'Sync Now'),
                      ),
                      if (widget.isAdmin)
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _disconnect,
                          icon: const Icon(Icons.link_off, size: 18),
                          label: const Text('Disconnect'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          )
        else ...[
          TextField(
            controller: _urlCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Cloud API URL (Neon Function)',
              hintText: kDefaultNeonApiUrl,
            ),
          ),
          if (!_urlCtrl.text.trim().contains('.neon.tech')) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _anonKeyCtrl,
              decoration: const InputDecoration(
                labelText: 'Supabase Anon Public Key (legacy only)',
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email (same ID on PC & Mobile)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _passwordCtrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Password'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: (_busy || !canSync)
                    ? null
                    : () => _connect(isSignUp: false),
                icon: const Icon(Icons.login, size: 18),
                label: Text(_busy ? 'Connecting...' : 'Sign In & Link'),
              ),
              OutlinedButton.icon(
                onPressed: (_busy || !canSync)
                    ? null
                    : () => _connect(isSignUp: true),
                icon: const Icon(Icons.person_add_outlined, size: 18),
                label: const Text('Create Account'),
              ),
            ],
          ),
        ],
        if (_negativeAlerts.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (final alert in _negativeAlerts)
            Card(
              color: ShopBillColors.warningBg,
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(
                  Icons.warning_amber_rounded,
                  color: ShopBillColors.warningInk,
                ),
                title: Text(
                  'Negative stock: check this item — ${alert.productName} (${formatQtyMilli(alert.stockMilli)})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ShopBillColors.warningInk,
                  ),
                ),
                subtitle: Text(
                  alert.invoiceNumbers.isEmpty
                      ? 'Reconcile stock or add a purchase entry.'
                      : 'Invoices: ${alert.invoiceNumbers.join(', ')} (arrange stock or issue a credit note)',
                ),
              ),
            ),
        ],
        if (_syncConflicts.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final conflict in _syncConflicts)
            Card(
              color: ShopBillColors.dangerBg,
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(
                  Icons.error_outline,
                  color: ShopBillColors.dangerInk,
                ),
                title: const Text(
                  'Sync conflict rolled back',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ShopBillColors.dangerInk,
                  ),
                ),
                subtitle: Text(conflict),
              ),
            ),
        ],
        if (_statusMsg != null) ...[
          const SizedBox(height: 12),
          Text(
            _statusMsg!,
            style: const TextStyle(fontSize: 12.5, color: ShopBillColors.muted),
          ),
        ],
      ],
    );
  }
}

Color _parseAccentColor(String hex) {
  final clean = hex.replaceAll('#', '').trim();
  if (clean.length == 6) {
    final val = int.tryParse(clean, radix: 16);
    if (val != null) return Color(0xFF000000 | val);
  }
  return ShopBillColors.primary;
}

class _TemplatesGalleryView extends StatefulWidget {
  const _TemplatesGalleryView({
    required this.templates,
    required this.shop,
    required this.mediaRootDir,
    required this.isAdmin,
    required this.defaultDocMode,
    required this.testPrintLabel,
    required this.buildSampleInvoice,
    required this.onTestPrint,
    required this.onCustomize,
    required this.onSetDefault,
  });

  final List<InvoiceTemplate> templates;
  final Shop shop;
  final String mediaRootDir;
  final bool isAdmin;
  final DocMode defaultDocMode;
  final String testPrintLabel;
  final Invoice Function(DocMode) buildSampleInvoice;
  final Future<void> Function(InvoiceTemplate) onTestPrint;
  final Future<void> Function(InvoiceTemplate) onCustomize;
  final Future<void> Function(InvoiceTemplate) onSetDefault;

  @override
  State<_TemplatesGalleryView> createState() => _TemplatesGalleryViewState();
}

class _TemplatesGalleryViewState extends State<_TemplatesGalleryView> {
  static const _filters = ['All', 'A4', 'A5', '80mm', '58mm'];
  String _paperFilter = 'All';
  String? _selectedId;
  late DocMode _previewDocMode;

  @override
  void initState() {
    super.initState();
    _previewDocMode = widget.defaultDocMode;
    _ensureSelection();
  }

  @override
  void didUpdateWidget(covariant _TemplatesGalleryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureSelection();
  }

  void _ensureSelection() {
    if (widget.templates.isEmpty) {
      _selectedId = null;
      return;
    }
    if (_selectedId == null ||
        !widget.templates.any((t) => t.id == _selectedId)) {
      final def = widget.templates.where((t) => t.isDefault);
      _selectedId = def.isNotEmpty ? def.first.id : widget.templates.first.id;
    }
  }

  List<InvoiceTemplate> get _filtered => _paperFilter == 'All'
      ? widget.templates
      : widget.templates.where((t) => t.paperSize == _paperFilter).toList();

  String _previewKey(InvoiceTemplate tpl) =>
      '${tpl.id}-v${tpl.version}-${_previewDocMode.name}-'
      '${tpl.theme}-${tpl.orientation}-${tpl.accentHex}-${tpl.logoPosition}-'
      '${tpl.showHsn}-${tpl.showMrp}-${tpl.showDiscount}-${tpl.showTaxSplit}-'
      '${tpl.showSignature}-${tpl.showUpiQr}-${tpl.showBankDetails}-'
      '${tpl.showAmountWords}-${tpl.showTerms}-${tpl.headerTitle}';

  Future<void> _openMobilePreview(InvoiceTemplate tpl) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text(tpl.name),
            actions: [
              IconButton(
                tooltip: widget.testPrintLabel,
                onPressed: () => widget.onTestPrint(tpl),
                icon: const Icon(Icons.print_outlined),
              ),
            ],
          ),
          body: _buildPreviewPane(
            tpl,
            compact: true,
            onClose: () {
              Navigator.pop(ctx);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewPane(
    InvoiceTemplate tpl, {
    bool compact = false,
    VoidCallback? onClose,
  }) {
    final accent = _parseAccentColor(tpl.accentHex);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${tpl.name} (v${tpl.version})',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: ShopBillColors.ink,
                          ),
                        ),
                        Text(
                          'Paper: ${tpl.paperSize} (${tpl.orientation}) · Theme: ${tpl.theme} · Logo: ${tpl.logoPosition}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: ShopBillColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                SegmentedButton<DocMode>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    selectedBackgroundColor: ShopBillColors.sidebar,
                    selectedForegroundColor: Colors.white,
                  ),
                  segments: const [
                    ButtonSegment(
                      value: DocMode.taxInvoice,
                      label: Text('Tax Invoice'),
                    ),
                    ButtonSegment(
                      value: DocMode.billOfSupply,
                      label: Text('Bill of Supply'),
                    ),
                  ],
                  selected: {_previewDocMode},
                  onSelectionChanged: (sel) =>
                      setState(() => _previewDocMode = sel.first),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (tpl.isDefault)
                  const Chip(
                    label: Text('DEFAULT TEMPLATE'),
                    visualDensity: VisualDensity.compact,
                  )
                else if (widget.isAdmin)
                  FilledButton.icon(
                    onPressed: () async {
                      await widget.onSetDefault(tpl);
                      onClose?.call();
                    },
                    icon: const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text('Use as Default'),
                  ),
                if (widget.isAdmin)
                  OutlinedButton.icon(
                    onPressed: () => widget.onCustomize(tpl),
                    icon: const Icon(Icons.tune, size: 16),
                    label: const Text('Customize'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => widget.onTestPrint(tpl),
                  icon: const Icon(Icons.print_outlined, size: 16),
                  label: Text(widget.testPrintLabel),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Container(
              color: ShopBillColors.paper,
              child: PdfPreview(
                key: ValueKey(_previewKey(tpl)),
                canChangeOrientation: false,
                canChangePageFormat: false,
                canDebug: false,
                allowPrinting: !compact,
                allowSharing: false,
                useActions: false,
                loadingWidget: const Center(child: CircularProgressIndicator()),
                pdfPreviewPageDecoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(4),
                  boxShadow: [
                    BoxShadow(
                      color: ShopBillColors.ink.withValues(alpha: 0.12),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                build: (_) => InvoicePdfRenderer.buildInvoicePdf(
                  shop: widget.shop,
                  invoice: widget.buildSampleInvoice(_previewDocMode),
                  template: tpl,
                  mediaRootDir: widget.mediaRootDir,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final f in _filters)
          ChoiceChip(
            label: Text(f),
            selected: _paperFilter == f,
            selectedColor: ShopBillColors.sidebarActive,
            visualDensity: VisualDensity.compact,
            onSelected: (_) {
              setState(() {
                _paperFilter = f;
                final list = _filtered;
                if (list.isNotEmpty && !list.any((t) => t.id == _selectedId)) {
                  _selectedId = list.first.id;
                }
              });
            },
          ),
      ],
    );
  }

  Widget _buildTemplateTile(InvoiceTemplate tpl, {required bool isWide}) {
    final selected = tpl.id == _selectedId;
    final accent = _parseAccentColor(tpl.accentHex);
    return Material(
      color: selected
          ? ShopBillColors.sidebarActive.withValues(alpha: 0.35)
          : ShopBillColors.surface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          setState(() => _selectedId = tpl.id);
          if (!isWide) _openMobilePreview(tpl);
        },
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? ShopBillColors.sidebar
                  : ShopBillColors.ledgerBorder,
              width: selected ? 1.5 : 1,
            ),
          ),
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
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tpl.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                              color: ShopBillColors.ink,
                            ),
                          ),
                        ),
                        if (tpl.isDefault)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: ShopBillColors.sidebar,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text(
                              'DEFAULT',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${tpl.paperSize} · ${tpl.orientation == 'landscape' ? 'Landscape' : 'Portrait'} · ${tpl.theme}',
                      style: tabularNumberStyle.copyWith(
                        fontSize: 11.5,
                        color: ShopBillColors.muted,
                      ),
                    ),
                    if (!isWide) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text(
                            'Tap to Preview',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                          const Spacer(),
                          if (widget.isAdmin && !tpl.isDefault)
                            TextButton(
                              onPressed: () => widget.onSetDefault(tpl),
                              child: const Text('Set Default'),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _filtered;
    final selectedMatches = list.where((t) => t.id == _selectedId);
    final selected = selectedMatches.isNotEmpty
        ? selectedMatches.first
        : (list.isNotEmpty ? list.first : null);

    return LayoutBuilder(
      builder: (_, c) {
        final isWide = c.maxWidth >= 900;
        final listPane = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildFilterBar(),
            const SizedBox(height: 8),
            Text(
              '${list.length} template${list.length == 1 ? '' : 's'} — click any to preview live',
              style: const TextStyle(
                fontSize: 11.5,
                color: ShopBillColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) =>
                    _buildTemplateTile(list[i], isWide: isWide),
              ),
            ),
          ],
        );

        if (!isWide) {
          return Padding(padding: const EdgeInsets.all(16), child: listPane);
        }

        return Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 340, child: listPane),
              const SizedBox(width: 14),
              Expanded(
                child: selected == null
                    ? const Card(
                        child: Center(
                          child: Text(
                            'No templates match this paper size.',
                            style: TextStyle(color: ShopBillColors.muted),
                          ),
                        ),
                      )
                    : _buildPreviewPane(selected),
              ),
            ],
          ),
        );
      },
    );
  }
}
