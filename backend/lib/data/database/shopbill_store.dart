/// Complete SQLite repository implementation for ShopBill (pure Dart + drift).
library;

import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/invoice_numbering.dart';
import '../../core/money.dart';
import '../../core/product_import.dart';
import '../../core/stock_rules.dart';
import '../../core/tax_calculator.dart';
import '../../domain/entities.dart';
import '../../domain/repositories.dart';
import '../crypto/security.dart';
import 'app_database.dart';
import 'schema_sql.dart';

class UnauthorizedException implements Exception {
  UnauthorizedException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ShopBillStore
    implements
        AuthRepository,
        ShopRepository,
        TemplateRepository,
        ProductRepository,
        CustomerRepository,
        SupplierRepository,
        SequenceRepository,
        BillingRepository,
        ReportRepository {
  ShopBillStore({
    required this.db,
    required this.deviceId,
    this.seriesCode = 'A',
    this.seriesPendingRegistration = false,
  });

  final AppDatabase db;
  final String deviceId;
  final String seriesCode;
  final bool seriesPendingRegistration;

  void _requireSeriesRegistered() {
    if (seriesPendingRegistration) {
      throw StateError(
        'Second device must register online once to receive a unique series '
        'code before creating bills, notes, or receipts.',
      );
    }
  }

  static const _uuid = Uuid();
  static const int _maxFailedAttempts = 5;
  static const Duration _lockDuration = Duration(minutes: 15);

  String _nowIso() => DateTime.now().toUtc().toIso8601String();
  String _todayIso() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  void _requireAdmin(AppUser actor) {
    if (actor.role != UserRole.admin) {
      throw UnauthorizedException('Admin permission required for this action.');
    }
  }

  Future<void> _audit({
    required String shopId,
    required AppUser? actor,
    required String action,
    required String entityType,
    String entityId = '',
    String summary = '',
  }) async {
    final now = _nowIso();
    // Never write customer name, phone, or GSTIN to audit_log.
    await db.customStatement(
      'INSERT INTO audit_log (id, shop_id, actor_user_id, actor_role, action, '
      'entity_type, entity_id, summary, created_at, updated_at, device_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        _uuid.v4(),
        shopId,
        actor?.id,
        actor?.role.name ?? '',
        action,
        entityType,
        entityId,
        summary,
        now,
        now,
        deviceId,
      ],
    );
  }

  Future<String> _ensureShopId() async {
    final rows = await db
        .customSelect(
          'SELECT id FROM shops WHERE deleted_at IS NULL ORDER BY created_at LIMIT 1',
        )
        .get();
    if (rows.isNotEmpty) return rows.first.read<String>('id');
    final now = _nowIso();
    final id = _uuid.v4();
    await db.customStatement(
      'INSERT INTO shops (id, name, created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?)',
      [id, 'My Retail Shop', now, now, deviceId],
    );
    await _seedTemplatesForShop(id);
    return id;
  }

  Future<void> _seedTemplatesForShop(String shopId) async {
    final existingRows = await db
        .customSelect(
          'SELECT name, is_default FROM templates WHERE shop_id = ? AND deleted_at IS NULL',
          variables: [Variable.withString(shopId)],
        )
        .get();
    final existingNames = existingRows
        .map((r) => r.read<String>('name').trim().toLowerCase())
        .toSet();
    final hasAnyDefault = existingRows.any(
      (r) => r.read<int>('is_default') == 1,
    );
    final now = _nowIso();
    for (final tpl in defaultTemplatesSeed) {
      final name = tpl['name'] as String;
      if (existingNames.contains(name.trim().toLowerCase())) continue;
      final isDefault =
          !hasAnyDefault && existingRows.isEmpty && (tpl['is_default'] as bool);
      await db.customStatement(
        'INSERT INTO templates (id, shop_id, name, paper_size, doc_type, version, '
        'is_default, config_json, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          _uuid.v4(),
          shopId,
          name,
          tpl['paper_size'] as String,
          tpl['doc_type'] as String,
          tpl['version'] as int,
          isDefault ? 1 : 0,
          jsonEncode(tpl['config']),
          now,
          now,
          deviceId,
        ],
      );
    }
  }

  /// Optionally inserts the 8 realistic Indian sample products if catalog is empty.
  Future<void> seedSampleCatalogIfEmpty(AppUser actor) async {
    _requireAdmin(actor);
    final existing = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM products WHERE shop_id = ? AND deleted_at IS NULL',
          variables: [Variable.withString(actor.shopId)],
        )
        .getSingle();
    if (existing.read<int>('cnt') > 0) return;
    for (final item in sampleCatalogSeed) {
      await upsertProduct(
        actor: actor,
        product: Product(
          id: '',
          shopId: actor.shopId,
          name: item['name'] as String,
          nameHi: item['name_hi'] as String,
          barcode: item['barcode'] as String,
          category: item['category'] as String,
          unit: item['unit'] as String,
          hsnCode: item['hsn_code'] as String,
          gstRateBps: item['gst_rate_bps'] as int,
          mrpPaise: item['mrp_paise'] as int,
          costPricePaise: item['cost_price_paise'] as int,
          sellingPricePaise: item['selling_price_paise'] as int,
        ),
        openingStockMilli: (item['opening_qty'] as int) * 1000,
      );
    }
  }

  // ---------------- AuthRepository ----------------

  @override
  Future<bool> hasAnyUser() async {
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM users WHERE deleted_at IS NULL',
        )
        .getSingle();
    return row.read<int>('cnt') > 0;
  }

  @override
  Future<AppUser> registerInitialAdmin({
    required String shopName,
    required String username,
    required String fullName,
    required String password,
    String stateCode = '09',
  }) async {
    if (await hasAnyUser()) {
      throw StateError('Initial admin is already configured.');
    }
    final cleanUser = username.trim().toLowerCase();
    if (cleanUser.length < 3) {
      throw ArgumentError('Username must be at least 3 characters.');
    }
    final hashed = await SecurityCrypto.hashPassword(password);
    final now = _nowIso();
    final shopId = await _ensureShopId();
    final userId = _uuid.v4();
    final stateName = indianStateCodes[stateCode] ?? 'Uttar Pradesh';

    await db.transaction(() async {
      await db.customStatement(
        'UPDATE shops SET name = ?, owner_name = ?, state_code = ?, state_name = ?, updated_at = ? '
        'WHERE id = ?',
        [shopName.trim(), fullName.trim(), stateCode, stateName, now, shopId],
      );
      await _seedTemplatesForShop(shopId);
      await db.customStatement(
        'INSERT INTO users (id, shop_id, username, full_name, role, password_hash, '
        'password_salt, is_active, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?)',
        [
          userId,
          shopId,
          cleanUser,
          fullName.trim(),
          UserRole.admin.name,
          hashed.hashB64,
          hashed.saltB64,
          now,
          now,
          deviceId,
        ],
      );
      await _audit(
        shopId: shopId,
        actor: null,
        action: 'setup_admin',
        entityType: 'user',
        entityId: userId,
        summary: 'Initial admin account created',
      );
    });

    return AppUser(
      id: userId,
      shopId: shopId,
      username: cleanUser,
      fullName: fullName.trim(),
      role: UserRole.admin,
    );
  }

  @override
  Future<AppUser> login({
    required String username,
    required String password,
  }) async {
    final cleanUser = username.trim().toLowerCase();
    final rows = await db
        .customSelect(
          'SELECT id, shop_id, username, full_name, role, password_hash, password_salt, '
          'failed_attempts, locked_until, is_active FROM users '
          'WHERE username = ? AND deleted_at IS NULL LIMIT 1',
          variables: [Variable.withString(cleanUser)],
        )
        .get();

    if (rows.isEmpty) {
      throw UnauthorizedException('Invalid username or password.');
    }
    final r = rows.first;
    if (r.read<int>('is_active') == 0) {
      throw UnauthorizedException('This account is disabled.');
    }

    final lockedUntilRaw = r.readNullable<String>('locked_until');
    if (lockedUntilRaw != null && lockedUntilRaw.isNotEmpty) {
      final lockedUntil = DateTime.tryParse(lockedUntilRaw);
      if (lockedUntil != null && lockedUntil.isAfter(DateTime.now().toUtc())) {
        throw UnauthorizedException(
          'Account temporarily locked. Try again later.',
        );
      }
    }

    final ok = await SecurityCrypto.verifyPassword(
      password: password,
      storedHashB64: r.read<String>('password_hash'),
      storedSaltB64: r.read<String>('password_salt'),
    );
    final userId = r.read<String>('id');
    final now = _nowIso();

    if (!ok) {
      final attempts = r.read<int>('failed_attempts') + 1;
      final lockIso = attempts >= _maxFailedAttempts
          ? DateTime.now().toUtc().add(_lockDuration).toIso8601String()
          : null;
      await db.customStatement(
        'UPDATE users SET failed_attempts = ?, locked_until = ?, updated_at = ? WHERE id = ?',
        [attempts, lockIso, now, userId],
      );
      throw UnauthorizedException('Invalid username or password.');
    }

    await db.customStatement(
      'UPDATE users SET failed_attempts = 0, locked_until = NULL, last_login_at = ?, updated_at = ? '
      'WHERE id = ?',
      [now, now, userId],
    );
    final role = r.read<String>('role') == 'admin'
        ? UserRole.admin
        : UserRole.cashier;
    final user = AppUser(
      id: userId,
      shopId: r.read<String>('shop_id'),
      username: r.read<String>('username'),
      fullName: r.read<String>('full_name'),
      role: role,
      lastLoginAt: now,
    );
    await _audit(
      shopId: user.shopId,
      actor: user,
      action: 'login',
      entityType: 'user',
      entityId: user.id,
      summary: 'Sign in succeeded',
    );
    return user;
  }

  @override
  Future<List<AppUser>> listUsers() async {
    final rows = await db
        .customSelect(
          'SELECT id, shop_id, username, full_name, role, is_active, last_login_at '
          'FROM users WHERE deleted_at IS NULL ORDER BY role, username',
        )
        .get();
    return rows
        .map(
          (r) => AppUser(
            id: r.read<String>('id'),
            shopId: r.read<String>('shop_id'),
            username: r.read<String>('username'),
            fullName: r.read<String>('full_name'),
            role: r.read<String>('role') == 'admin'
                ? UserRole.admin
                : UserRole.cashier,
            isActive: r.read<int>('is_active') == 1,
            lastLoginAt: r.readNullable<String>('last_login_at'),
          ),
        )
        .toList();
  }

  @override
  Future<AppUser> createUser({
    required AppUser actor,
    required String username,
    required String fullName,
    required UserRole role,
    required String password,
  }) async {
    _requireAdmin(actor);
    final cleanUser = username.trim().toLowerCase();
    final hashed = await SecurityCrypto.hashPassword(password);
    final now = _nowIso();
    final id = _uuid.v4();
    await db.customStatement(
      'INSERT INTO users (id, shop_id, username, full_name, role, password_hash, '
      'password_salt, is_active, created_at, updated_at, device_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?)',
      [
        id,
        actor.shopId,
        cleanUser,
        fullName.trim(),
        role.name,
        hashed.hashB64,
        hashed.saltB64,
        now,
        now,
        deviceId,
      ],
    );
    await _audit(
      shopId: actor.shopId,
      actor: actor,
      action: 'create_user',
      entityType: 'user',
      entityId: id,
      summary: 'Created ${role.name} account',
    );
    return AppUser(
      id: id,
      shopId: actor.shopId,
      username: cleanUser,
      fullName: fullName.trim(),
      role: role,
    );
  }

  @override
  Future<void> deactivateUser({
    required AppUser actor,
    required String userId,
  }) async {
    _requireAdmin(actor);
    if (userId == actor.id) {
      throw ArgumentError('Cannot remove your own admin account.');
    }
    await db.customStatement(
      'UPDATE users SET is_active = 0, updated_at = ? WHERE id = ? AND shop_id = ?',
      [_nowIso(), userId, actor.shopId],
    );
    await _audit(
      shopId: actor.shopId,
      actor: actor,
      action: 'deactivate_user',
      entityType: 'user',
      entityId: userId,
      summary: 'Removed staff access (kept on historical bills)',
    );
  }

  // ---------------- ShopRepository ----------------

  @override
  Future<Shop> getShop() async {
    final id = await _ensureShopId();
    final r = await db
        .customSelect(
          'SELECT * FROM shops WHERE id = ? LIMIT 1',
          variables: [Variable.withString(id)],
        )
        .getSingle();
    return Shop(
      id: r.read<String>('id'),
      name: r.read<String>('name'),
      ownerName: r.read<String>('owner_name'),
      phone: r.read<String>('phone'),
      email: r.read<String>('email'),
      address: r.read<String>('address'),
      stateCode: r.read<String>('state_code'),
      stateName: r.read<String>('state_name'),
      gstin: r.read<String>('gstin'),
      docMode: r.read<String>('doc_mode') == 'bill_of_supply'
          ? DocMode.billOfSupply
          : DocMode.taxInvoice,
      upiId: r.read<String>('upi_id'),
      bankDetails: r.read<String>('bank_details'),
      termsText: r.read<String>('terms_text'),
      footerNote: r.read<String>('footer_note'),
      logoPath: r.read<String>('logo_path'),
      signaturePath: r.read<String>('signature_path'),
      invoicePrefix: r.read<String>('invoice_prefix'),
    );
  }

  @override
  Future<Shop> updateShop({required AppUser actor, required Shop shop}) async {
    _requireAdmin(actor);
    final now = _nowIso();
    final prefix = normalizePrefix(shop.invoicePrefix);
    formatInvoiceNumber(
      prefix: '$prefix${sanitizePrefix(seriesCode, fallback: '')}',
      fyCode: financialYearCode(DateTime.now()),
      sequence: 1,
    );
    final stateName = indianStateCodes[shop.stateCode] ?? shop.stateName;
    await db.customStatement(
      'UPDATE shops SET name = ?, owner_name = ?, phone = ?, email = ?, address = ?, '
      'state_code = ?, state_name = ?, gstin = ?, doc_mode = ?, upi_id = ?, '
      'bank_details = ?, terms_text = ?, footer_note = ?, logo_path = ?, '
      'signature_path = ?, invoice_prefix = ?, updated_at = ? WHERE id = ?',
      [
        shop.name.trim(),
        shop.ownerName.trim(),
        shop.phone.trim(),
        shop.email.trim(),
        shop.address.trim(),
        shop.stateCode,
        stateName,
        shop.gstin.trim().toUpperCase(),
        shop.docMode == DocMode.billOfSupply ? 'bill_of_supply' : 'tax_invoice',
        shop.upiId.trim(),
        shop.bankDetails.trim(),
        shop.termsText.trim(),
        shop.footerNote.trim(),
        shop.logoPath,
        shop.signaturePath,
        prefix,
        now,
        shop.id,
      ],
    );
    await _audit(
      shopId: shop.id,
      actor: actor,
      action: 'update_shop',
      entityType: 'shop',
      entityId: shop.id,
      summary: 'Updated shop profile',
    );
    return shop.copyWith(invoicePrefix: prefix, stateName: stateName);
  }

  @override
  Future<String?> getSetting(String key) async {
    final rows = await db
        .customSelect(
          'SELECT value FROM settings WHERE key = ? AND deleted_at IS NULL LIMIT 1',
          variables: [Variable.withString(key)],
        )
        .get();
    if (rows.isEmpty) return null;
    return rows.first.read<String>('value');
  }

  @override
  Future<void> setSetting(String key, String value) async {
    final shopId = await _ensureShopId();
    final now = _nowIso();
    await db.customStatement(
      'INSERT INTO settings (id, shop_id, key, value, created_at, updated_at, device_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      [_uuid.v4(), shopId, key, value, now, now, deviceId],
    );
  }

  /// Issues (or rotates) a 128-bit one-time offline admin recovery code.
  /// Stores only the PBKDF2-HMAC-SHA256 hash & salt locally in `settings`
  /// (excluded from cloud sync via `admin_recovery_` prefix).
  Future<String> issueAdminRecoveryCode({AppUser? actor}) async {
    if (actor != null) _requireAdmin(actor);
    final code = SecurityCrypto.generateRecoveryCode();
    final normalized = SecurityCrypto.normalizeRecoveryCode(code);
    final hashed = await SecurityCrypto.hashPassword(normalized);
    await setSetting('admin_recovery_hash', hashed.hashB64);
    await setSetting('admin_recovery_salt', hashed.saltB64);
    await setSetting('admin_recovery_attempts', '0');
    await setSetting('admin_recovery_locked_until', '');
    return code;
  }

  /// Resets an admin's password offline using the one-time recovery code,
  /// enforces a 5-attempt lockout, and immediately rotates to a new code.
  Future<String> resetAdminPasswordWithRecoveryCode({
    required String username,
    required String recoveryCode,
    required String newPassword,
  }) async {
    if (newPassword.length < 6) {
      throw ArgumentError('Password must be at least 6 characters.');
    }
    final lockedUntilStr = await getSetting('admin_recovery_locked_until');
    if (lockedUntilStr != null && lockedUntilStr.isNotEmpty) {
      final lockedUntil = DateTime.tryParse(lockedUntilStr);
      if (lockedUntil != null && lockedUntil.isAfter(DateTime.now().toUtc())) {
        throw StateError('Too many failed recovery attempts. Try again later.');
      }
    }

    final storedHash = await getSetting('admin_recovery_hash');
    final storedSalt = await getSetting('admin_recovery_salt');
    if (storedHash == null ||
        storedHash.isEmpty ||
        storedSalt == null ||
        storedSalt.isEmpty) {
      throw StateError('No admin recovery code is configured on this device.');
    }

    final normalized = SecurityCrypto.normalizeRecoveryCode(recoveryCode);
    final ok = await SecurityCrypto.verifyPassword(
      password: normalized,
      storedHashB64: storedHash,
      storedSaltB64: storedSalt,
    );
    if (!ok) {
      final prev =
          int.tryParse((await getSetting('admin_recovery_attempts')) ?? '0') ??
          0;
      final next = prev + 1;
      await setSetting('admin_recovery_attempts', '$next');
      if (next >= _maxFailedAttempts) {
        final until = DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 15))
            .toIso8601String();
        await setSetting('admin_recovery_locked_until', until);
      }
      throw StateError('Invalid recovery code.');
    }

    final cleanUser = username.trim().toLowerCase();
    final rows = await db
        .customSelect(
          "SELECT id, shop_id FROM users WHERE username = ? AND role = 'admin' "
          'AND is_active = 1 AND deleted_at IS NULL LIMIT 1',
          variables: [Variable.withString(cleanUser)],
        )
        .get();
    if (rows.isEmpty) {
      throw StateError('Active admin username not found.');
    }
    final userId = rows.first.read<String>('id');
    final shopId = rows.first.read<String>('shop_id');
    final hashedPwd = await SecurityCrypto.hashPassword(newPassword);
    final now = _nowIso();

    await db.customStatement(
      'UPDATE users SET password_hash = ?, password_salt = ?, '
      'failed_attempts = 0, locked_until = NULL, updated_at = ? WHERE id = ?',
      [hashedPwd.hashB64, hashedPwd.saltB64, now, userId],
    );
    await _audit(
      shopId: shopId,
      actor: null,
      action: 'admin_password_reset_recovery',
      entityType: 'users',
      entityId: userId,
      summary: 'Offline admin password reset via one-time recovery code',
    );

    // Rotate immediately so the used code can never be replayed.
    return issueAdminRecoveryCode();
  }

  // ---------------- TemplateRepository ----------------

  @override
  Future<List<InvoiceTemplate>> listTemplates() async {
    final shopId = await _ensureShopId();
    await _seedTemplatesForShop(shopId);
    final rows = await db
        .customSelect(
          'SELECT * FROM templates WHERE shop_id = ? AND deleted_at IS NULL '
          'ORDER BY is_default DESC, name ASC',
          variables: [Variable.withString(shopId)],
        )
        .get();
    return rows
        .map(
          (r) => InvoiceTemplate(
            id: r.read<String>('id'),
            shopId: r.read<String>('shop_id'),
            name: r.read<String>('name'),
            paperSize: r.read<String>('paper_size'),
            docType: r.read<String>('doc_type'),
            version: r.read<int>('version'),
            isDefault: r.read<int>('is_default') == 1,
            config:
                jsonDecode(r.read<String>('config_json'))
                    as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  @override
  Future<void> saveTemplateConfig({
    required AppUser actor,
    required String templateId,
    required Map<String, dynamic> config,
    required bool setDefault,
  }) async {
    _requireAdmin(actor);
    final now = _nowIso();
    await db.transaction(() async {
      if (setDefault) {
        await db.customStatement(
          'UPDATE templates SET is_default = 0, updated_at = ? WHERE shop_id = ?',
          [now, actor.shopId],
        );
      }
      await db.customStatement(
        'UPDATE templates SET config_json = ?, version = version + 1, '
        'is_default = CASE WHEN ? = 1 THEN 1 ELSE is_default END, updated_at = ? '
        'WHERE id = ?',
        [jsonEncode(config), setDefault ? 1 : 0, now, templateId],
      );
      await _audit(
        shopId: actor.shopId,
        actor: actor,
        action: 'update_template',
        entityType: 'template',
        entityId: templateId,
        summary: 'Updated invoice template configuration',
      );
    });
  }

  // ---------------- ProductRepository ----------------

  @override
  Future<List<ProductGroup>> listProductGroups() async {
    final rows = await db
        .customSelect(
          'SELECT id, shop_id, group_name, hsn_code, default_gst_rate_bps '
          'FROM product_groups WHERE deleted_at IS NULL '
          'ORDER BY group_name ASC, hsn_code ASC',
        )
        .get();
    return rows
        .map(
          (r) => ProductGroup(
            id: r.read<String>('id'),
            shopId: r.read<String>('shop_id'),
            groupName: r.read<String>('group_name'),
            hsnCode: r.read<String>('hsn_code'),
            defaultGstRateBps: r.read<int>('default_gst_rate_bps'),
          ),
        )
        .toList();
  }

  @override
  Future<ProductGroup> createProductGroup({
    required AppUser actor,
    required String groupName,
    required String hsnCode,
    required int defaultGstRateBps,
  }) async {
    _requireAdmin(actor);
    final cleanName = groupName.trim();
    final cleanHsn = hsnCode.trim().toUpperCase().replaceAll(' ', '');
    if (cleanName.isEmpty) {
      throw ArgumentError('Group name is required.');
    }
    if (cleanHsn.isEmpty) {
      throw ArgumentError('HSN / SAC code is required for a product group.');
    }
    final existing = await db
        .customSelect(
          'SELECT id FROM product_groups WHERE shop_id = ? AND hsn_code = ? '
          'AND deleted_at IS NULL LIMIT 1',
          variables: [
            Variable.withString(actor.shopId),
            Variable.withString(cleanHsn),
          ],
        )
        .get();
    if (existing.isNotEmpty) {
      throw StateError('A group with HSN $cleanHsn already exists.');
    }
    final id = _uuid.v4();
    final now = _nowIso();
    await db.customStatement(
      'INSERT INTO product_groups (id, shop_id, group_name, hsn_code, '
      'default_gst_rate_bps, created_at, updated_at, device_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        id,
        actor.shopId,
        cleanName,
        cleanHsn,
        defaultGstRateBps,
        now,
        now,
        deviceId,
      ],
    );
    await _audit(
      shopId: actor.shopId,
      actor: actor,
      action: 'create_product_group',
      entityType: 'product_group',
      entityId: id,
      summary: 'Created product group HSN $cleanHsn',
    );
    return ProductGroup(
      id: id,
      shopId: actor.shopId,
      groupName: cleanName,
      hsnCode: cleanHsn,
      defaultGstRateBps: defaultGstRateBps,
    );
  }

  @override
  Future<String> generateNextBarcode(String hsnCode) async {
    final prefixRaw = hsnCode.trim().toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '',
    );
    final prefix = prefixRaw.isEmpty ? 'SB' : prefixRaw;
    final rows = await db
        .customSelect(
          'SELECT barcode FROM products WHERE barcode LIKE ?',
          variables: [Variable.withString('$prefix%')],
        )
        .get();
    var maxSeq = 0;
    for (final r in rows) {
      final code = r.readNullable<String>('barcode') ?? '';
      if (!code.startsWith(prefix)) continue;
      final tail = code.substring(prefix.length).replaceAll('-', '');
      final n = int.tryParse(tail);
      if (n != null && n > maxSeq) maxSeq = n;
    }
    return '$prefix${(maxSeq + 1).toString().padLeft(3, '0')}';
  }

  Product _mapProduct(QueryRow r) => Product(
    id: r.read<String>('id'),
    shopId: r.read<String>('shop_id'),
    groupId: r.readNullable<String>('group_id'),
    groupName: r.readNullable<String>('group_name') ?? '',
    supplierId: r.readNullable<String>('supplier_id'),
    supplierName: r.readNullable<String>('supplier_name') ?? '',
    name: r.read<String>('name'),
    nameHi: r.read<String>('name_hi'),
    printName: r.readNullable<String>('print_name') ?? '',
    brand: r.readNullable<String>('brand') ?? '',
    barcode: r.readNullable<String>('barcode') ?? '',
    sku: r.read<String>('sku'),
    category: r.read<String>('category'),
    unit: r.read<String>('unit'),
    size: r.readNullable<String>('size') ?? '',
    hsnCode: r.read<String>('hsn_code'),
    gstRateBps: r.read<int>('gst_rate_bps'),
    mrpPaise: r.read<int>('mrp_paise'),
    costPricePaise: r.read<int>('cost_price_paise'),
    sellingPricePaise: r.read<int>('selling_price_paise'),
    marginBps: r.read<int>('margin_bps'),
    taxInclusive: r.read<int>('tax_inclusive') == 1,
    lowStockThreshold: r.read<int>('low_stock_threshold'),
    imagePath: r.read<String>('image_path'),
    stockMilli: r.read<int>('stock_milli'),
    isActive: r.read<int>('is_active') == 1,
  );

  static const _productSelectSql = '''
SELECT p.*, pg.group_name AS group_name, s.name AS supplier_name, COALESCE(SUM(sm.qty_delta_milli), 0) AS stock_milli
FROM products p
LEFT JOIN product_groups pg ON pg.id = p.group_id AND pg.deleted_at IS NULL
LEFT JOIN suppliers s ON s.id = p.supplier_id AND s.deleted_at IS NULL
LEFT JOIN stock_movements sm ON sm.product_id = p.id AND sm.deleted_at IS NULL
WHERE p.deleted_at IS NULL
''';

  @override
  Future<List<Product>> listProducts({String query = ''}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      final rows = await db
          .customSelect('$_productSelectSql GROUP BY p.id ORDER BY p.name ASC')
          .get();
      return rows.map(_mapProduct).toList();
    }
    final like = '%$trimmed%';
    final rows = await db
        .customSelect(
          "$_productSelectSql AND (p.name LIKE ? OR p.name_hi LIKE ? OR COALESCE(p.print_name, '') LIKE ? OR COALESCE(p.brand, '') LIKE ? OR p.category LIKE ? OR p.barcode LIKE ? OR p.hsn_code LIKE ? OR p.size LIKE ? OR COALESCE(pg.group_name, '') LIKE ? OR COALESCE(s.name, '') LIKE ?) "
          'GROUP BY p.id ORDER BY p.name ASC',
          variables: [
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
          ],
        )
        .get();
    return rows.map(_mapProduct).toList();
  }

  @override
  Future<Product?> findByBarcode(String barcode) async {
    final clean = barcode.trim();
    if (clean.isEmpty) return null;
    final rows = await db
        .customSelect(
          '$_productSelectSql AND p.barcode = ? GROUP BY p.id LIMIT 1',
          variables: [Variable.withString(clean)],
        )
        .get();
    return rows.isEmpty ? null : _mapProduct(rows.first);
  }

  @override
  Future<Product> upsertProduct({
    required AppUser actor,
    required Product product,
    int openingStockMilli = 0,
  }) async {
    _requireAdmin(actor);
    final now = _nowIso();
    final id = product.id.isEmpty ? _uuid.v4() : product.id;

    await db.transaction(() async {
      final barcodeVal = product.barcode.trim().isEmpty
          ? await generateNextBarcode(product.hsnCode)
          : product.barcode.trim();
      final groupIdVal =
          (product.groupId == null || product.groupId!.trim().isEmpty)
          ? null
          : product.groupId!.trim();
      final supplierIdVal =
          (product.supplierId == null || product.supplierId!.trim().isEmpty)
          ? null
          : product.supplierId!.trim();
      final effectiveMarginBps = product.marginBps > 0
          ? product.marginBps
          : marginBpsOnCost(product.costPricePaise, product.sellingPricePaise);

      if (product.id.isEmpty) {
        await db.customStatement(
          'INSERT INTO products (id, shop_id, group_id, supplier_id, name, name_hi, print_name, brand, barcode, sku, category, '
          'unit, size, hsn_code, gst_rate_bps, mrp_paise, cost_price_paise, selling_price_paise, margin_bps, '
          'tax_inclusive, low_stock_threshold, image_path, is_active, created_at, updated_at, device_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?)',
          [
            id,
            actor.shopId,
            groupIdVal,
            supplierIdVal,
            product.name.trim(),
            product.nameHi.trim(),
            product.printName.trim(),
            product.brand.trim(),
            barcodeVal,
            product.sku.trim(),
            product.category.trim(),
            product.unit.trim().toUpperCase(),
            product.size.trim(),
            product.hsnCode.trim(),
            product.gstRateBps,
            product.mrpPaise,
            product.costPricePaise,
            product.sellingPricePaise,
            effectiveMarginBps,
            product.taxInclusive ? 1 : 0,
            product.lowStockThreshold,
            product.imagePath,
            now,
            now,
            deviceId,
          ],
        );
        if (openingStockMilli > 0) {
          await db.customStatement(
            'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
            'qty_delta_milli, unit_cost_paise, ref_type, ref_id, note, created_by, '
            'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
            'ON CONFLICT(id) DO NOTHING',
            [
              'opening-$id',
              actor.shopId,
              id,
              'opening',
              openingStockMilli,
              product.costPricePaise,
              'product',
              id,
              'Opening stock',
              actor.id,
              now,
              now,
              deviceId,
            ],
          );
        }
      } else {
        await db.customStatement(
          'UPDATE products SET group_id = ?, supplier_id = ?, name = ?, name_hi = ?, print_name = ?, brand = ?, barcode = ?, sku = ?, category = ?, '
          'unit = ?, size = ?, hsn_code = ?, gst_rate_bps = ?, mrp_paise = ?, cost_price_paise = ?, '
          'selling_price_paise = ?, margin_bps = ?, tax_inclusive = ?, low_stock_threshold = ?, image_path = ?, '
          'updated_at = ? WHERE id = ?',
          [
            groupIdVal,
            supplierIdVal,
            product.name.trim(),
            product.nameHi.trim(),
            product.printName.trim(),
            product.brand.trim(),
            barcodeVal,
            product.sku.trim(),
            product.category.trim(),
            product.unit.trim().toUpperCase(),
            product.size.trim(),
            product.hsnCode.trim(),
            product.gstRateBps,
            product.mrpPaise,
            product.costPricePaise,
            product.sellingPricePaise,
            effectiveMarginBps,
            product.taxInclusive ? 1 : 0,
            product.lowStockThreshold,
            product.imagePath,
            now,
            id,
          ],
        );
      }
      await _audit(
        shopId: actor.shopId,
        actor: actor,
        action: product.id.isEmpty ? 'create_product' : 'update_product',
        entityType: 'product',
        entityId: id,
        summary: 'Product catalog saved',
      );
    });

    final rows = await db
        .customSelect(
          '$_productSelectSql AND p.id = ? GROUP BY p.id LIMIT 1',
          variables: [Variable.withString(id)],
        )
        .getSingle();
    return _mapProduct(rows);
  }

  /// Classifies parsed Excel/CSV rows against active products without writing.
  /// Matches existing rows by: barcode -> SKU/item code -> case-insensitive name.
  @override
  Future<ProductImportSummary> previewProductImport({
    required ProductImportSheet sheet,
    bool updateExisting = true,
  }) async {
    final existingRows = await db
        .customSelect(
          'SELECT id, barcode, sku, name FROM products WHERE deleted_at IS NULL',
        )
        .get();
    final byBarcode = <String, String>{};
    final bySku = <String, String>{};
    final skuAmbiguous = <String>{};
    final byName = <String, String>{};
    for (final r in existingRows) {
      final id = r.read<String>('id');
      final bc = (r.readNullable<String>('barcode') ?? '').trim();
      final sku = r.read<String>('sku').trim().toLowerCase();
      final name = r.read<String>('name').trim().toLowerCase();
      if (bc.isNotEmpty) byBarcode[bc] = id;
      if (sku.isNotEmpty) {
        if (bySku.containsKey(sku)) {
          skuAmbiguous.add(sku);
        } else {
          bySku[sku] = id;
        }
      }
      if (name.isNotEmpty) byName.putIfAbsent(name, () => id);
    }

    final items = <ProductImportPreviewItem>[];
    for (final row in sheet.rows) {
      if (!row.isValid) {
        items.add(
          ProductImportPreviewItem(
            row: row,
            status: ProductImportStatus.error,
            reason: row.error,
          ),
        );
        continue;
      }
      String? matchId;
      String matchBy = '';
      if (row.barcode.isNotEmpty && byBarcode.containsKey(row.barcode)) {
        matchId = byBarcode[row.barcode];
        matchBy = 'Matched barcode';
      } else if (row.sku.isNotEmpty) {
        final key = row.sku.toLowerCase();
        if (!skuAmbiguous.contains(key) && bySku.containsKey(key)) {
          matchId = bySku[key];
          matchBy = 'Matched item code';
        }
      }
      if (matchId == null) {
        final nameKey = row.name.toLowerCase();
        if (byName.containsKey(nameKey)) {
          matchId = byName[nameKey];
          matchBy = 'Matched product name';
        }
      }
      if (matchId != null) {
        items.add(
          ProductImportPreviewItem(
            row: row,
            status: updateExisting
                ? ProductImportStatus.update
                : ProductImportStatus.skip,
            existingProductId: matchId,
            reason: updateExisting
                ? '$matchBy — details will update (stock unchanged)'
                : '$matchBy — skipped',
          ),
        );
      } else {
        items.add(
          ProductImportPreviewItem(
            row: row,
            status: ProductImportStatus.create,
          ),
        );
      }
    }

    return ProductImportSummary(
      fileName: sheet.fileName,
      sheetName: sheet.sheetName,
      items: items,
    );
  }

  /// Atomically imports valid rows in one SQLite transaction.
  /// Opening stock is inserted ONLY for brand-new products so re-imports never double-count.
  @override
  Future<ProductImportResult> importProductsBatch({
    required AppUser actor,
    required ProductImportSheet sheet,
    bool updateExisting = true,
  }) async {
    _requireAdmin(actor);
    final summary = await previewProductImport(
      sheet: sheet,
      updateExisting: updateExisting,
    );

    final groupRows = await db
        .customSelect(
          'SELECT id, hsn_code FROM product_groups '
          'WHERE shop_id = ? AND deleted_at IS NULL',
          variables: [Variable.withString(actor.shopId)],
        )
        .get();
    final groupByHsn = <String, String>{
      for (final r in groupRows)
        r.read<String>('hsn_code').trim().toUpperCase(): r.read<String>('id'),
    };

    // Preload all existing barcodes once so auto-barcode assignment is O(1) in memory.
    final bcRows = await db
        .customSelect('SELECT barcode FROM products WHERE barcode IS NOT NULL')
        .get();
    final usedBarcodes = <String>{
      for (final r in bcRows) (r.readNullable<String>('barcode') ?? '').trim(),
    };
    final prefixCounters = <String, int>{};

    String nextAutoBarcode(String hsnCode) {
      final raw = hsnCode.trim().toUpperCase().replaceAll(
        RegExp(r'[^A-Z0-9]'),
        '',
      );
      final prefix = raw.isEmpty ? 'SB' : raw;
      var seq = prefixCounters[prefix];
      if (seq == null) {
        var maxSeq = 0;
        for (final code in usedBarcodes) {
          if (!code.startsWith(prefix)) continue;
          final tail = code.substring(prefix.length).replaceAll('-', '');
          final n = int.tryParse(tail);
          if (n != null && n > maxSeq) maxSeq = n;
        }
        seq = maxSeq;
      }
      String candidate;
      do {
        seq = seq! + 1;
        candidate = '$prefix${seq.toString().padLeft(3, '0')}';
      } while (!usedBarcodes.add(candidate));
      prefixCounters[prefix] = seq;
      return candidate;
    }

    // Reserve explicit barcodes from new rows first so auto-generated codes never collide.
    for (final item in summary.items) {
      if (item.status == ProductImportStatus.create &&
          item.row.barcode.isNotEmpty) {
        usedBarcodes.add(item.row.barcode);
      }
    }

    final now = _nowIso();
    var created = 0;
    var updated = 0;
    var skipped = 0;
    var errors = 0;

    await db.transaction(() async {
      for (final item in summary.items) {
        final row = item.row;
        if (item.status == ProductImportStatus.error) {
          errors++;
          continue;
        }
        if (item.status == ProductImportStatus.skip) {
          skipped++;
          continue;
        }
        final groupId = row.hsnCode.isNotEmpty ? groupByHsn[row.hsnCode] : null;
        final marginBps = marginBpsOnCost(
          row.costPricePaise,
          row.sellingPricePaise,
        );
        if (item.status == ProductImportStatus.update &&
            item.existingProductId != null) {
          await db.customStatement(
            'UPDATE products SET '
            'group_id = COALESCE(group_id, ?), '
            'name = ?, print_name = ?, brand = ?, '
            "sku = CASE WHEN ? != '' THEN ? ELSE sku END, "
            'category = ?, unit = ?, hsn_code = ?, gst_rate_bps = ?, '
            'mrp_paise = ?, cost_price_paise = ?, selling_price_paise = ?, '
            'margin_bps = ?, low_stock_threshold = ?, updated_at = ? '
            'WHERE id = ?',
            [
              groupId,
              row.name,
              row.printName,
              row.brand,
              row.sku,
              row.sku,
              row.group,
              row.unit,
              row.hsnCode,
              row.gstRateBps,
              row.mrpPaise,
              row.costPricePaise,
              row.sellingPricePaise,
              marginBps,
              row.lowStockThreshold,
              now,
              item.existingProductId,
            ],
          );
          updated++;
        } else {
          final id = _uuid.v4();
          final barcodeVal = row.barcode.isNotEmpty
              ? row.barcode
              : nextAutoBarcode(row.hsnCode);
          await db.customStatement(
            'INSERT INTO products (id, shop_id, group_id, supplier_id, name, name_hi, print_name, brand, barcode, sku, category, '
            'unit, size, hsn_code, gst_rate_bps, mrp_paise, cost_price_paise, selling_price_paise, margin_bps, '
            'tax_inclusive, low_stock_threshold, image_path, is_active, created_at, updated_at, device_id) '
            'VALUES (?, ?, ?, NULL, ?, \'\', ?, ?, ?, ?, ?, ?, \'\', ?, ?, ?, ?, ?, ?, ?, ?, \'\', 1, ?, ?, ?)',
            [
              id,
              actor.shopId,
              groupId,
              row.name,
              row.printName,
              row.brand,
              barcodeVal,
              row.sku,
              row.group,
              row.unit,
              row.hsnCode,
              row.gstRateBps,
              row.mrpPaise,
              row.costPricePaise,
              row.sellingPricePaise,
              marginBps,
              row.taxInclusive ? 1 : 0,
              row.lowStockThreshold,
              now,
              now,
              deviceId,
            ],
          );
          if (row.openingQtyMilli > 0) {
            await db.customStatement(
              'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
              'qty_delta_milli, unit_cost_paise, ref_type, ref_id, note, created_by, '
              'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
              'ON CONFLICT(id) DO NOTHING',
              [
                'opening-$id',
                actor.shopId,
                id,
                'opening',
                row.openingQtyMilli,
                row.costPricePaise,
                'product',
                id,
                'Opening stock (Excel import)',
                actor.id,
                now,
                now,
                deviceId,
              ],
            );
          }
          created++;
        }
      }
      await _audit(
        shopId: actor.shopId,
        actor: actor,
        action: 'bulk_import_products',
        entityType: 'product',
        summary: 'Imported $created new, $updated updated, $skipped skipped',
      );
    });

    return ProductImportResult(
      createdCount: created,
      updatedCount: updated,
      skippedCount: skipped,
      errorCount: errors,
    );
  }

  @override
  Future<void> recordPurchase({
    required AppUser actor,
    String? supplierId,
    required String supplierName,
    required String supplierInvoiceNo,
    required List<PurchaseDraftItem> items,
    int paidPaise = 0,
    PaymentMethod paymentMethod = PaymentMethod.cash,
    String referenceNo = '',
    String? purchaseDate,
    String notes = '',
  }) async {
    _requireAdmin(actor);
    if (items.isEmpty) {
      throw ArgumentError('Add at least one item to the purchase entry.');
    }
    final nowDt = DateTime.now();
    final now = nowDt.toUtc().toIso8601String();
    final pDate = (purchaseDate == null || purchaseDate.trim().isEmpty)
        ? _todayIso()
        : purchaseDate.trim();
    final purchaseId = _uuid.v4();
    final cleanSupplierId = (supplierId == null || supplierId.trim().isEmpty)
        ? null
        : supplierId.trim();

    await db.transaction(() async {
      _requireSeriesRegistered();
      final allocated = await _allocateSequence(
        shopId: actor.shopId,
        docKey: 'purchase',
        date: nowDt,
        fallbackPrefix: 'PO',
        enforceRule46Limit: false,
      );
      final purchaseNo = allocated.number;

      var total = 0;
      for (final i in items) {
        total += roundDivHalfUp(i.costPricePaise * i.qtyMilli, 1000);
      }
      final clampedPaid = paidPaise.clamp(0, total);
      await db.customStatement(
        'INSERT INTO purchases (id, shop_id, purchase_number, purchase_date, supplier_id, '
        'supplier_name_snapshot, supplier_invoice_no, total_paise, paid_paise, due_paise, notes, '
        'created_by, created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          purchaseId,
          actor.shopId,
          purchaseNo,
          pDate,
          cleanSupplierId,
          supplierName.trim(),
          supplierInvoiceNo.trim(),
          total,
          clampedPaid,
          total - clampedPaid,
          notes.trim(),
          actor.id,
          now,
          now,
          deviceId,
        ],
      );

      for (final i in items) {
        final lineTotal = roundDivHalfUp(i.costPricePaise * i.qtyMilli, 1000);
        await db.customStatement(
          'INSERT INTO purchase_items (id, purchase_id, product_id, hsn_code, qty_milli, '
          'cost_price_paise, selling_price_paise, margin_bps, gst_rate_bps, line_total_paise, '
          'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            _uuid.v4(),
            purchaseId,
            i.productId,
            i.hsnCode,
            i.qtyMilli,
            i.costPricePaise,
            i.sellingPricePaise,
            i.marginBps,
            i.gstRateBps,
            lineTotal,
            now,
            now,
            deviceId,
          ],
        );
        await db.customStatement(
          'UPDATE products SET cost_price_paise = ?, selling_price_paise = ?, margin_bps = ?, '
          'supplier_id = COALESCE(?, supplier_id), updated_at = ? WHERE id = ?',
          [
            i.costPricePaise,
            i.sellingPricePaise,
            i.marginBps,
            cleanSupplierId,
            now,
            i.productId,
          ],
        );
        await db.customStatement(
          'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
          'qty_delta_milli, unit_cost_paise, ref_type, ref_id, note, created_by, '
          'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            _uuid.v4(),
            actor.shopId,
            i.productId,
            'purchase',
            i.qtyMilli,
            i.costPricePaise,
            'purchase',
            purchaseId,
            'Wholesale purchase $purchaseNo',
            actor.id,
            now,
            now,
            deviceId,
          ],
        );
      }

      if (cleanSupplierId != null && clampedPaid > 0) {
        await db.customStatement(
          'INSERT INTO supplier_payments (id, shop_id, supplier_id, purchase_id, payment_date, '
          'method, amount_paise, reference_no, notes, created_by, created_at, updated_at, device_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            _uuid.v4(),
            actor.shopId,
            cleanSupplierId,
            purchaseId,
            pDate,
            paymentMethod.name,
            clampedPaid,
            referenceNo.trim(),
            'Paid with $purchaseNo',
            actor.id,
            now,
            now,
            deviceId,
          ],
        );
      }

      await _audit(
        shopId: actor.shopId,
        actor: actor,
        action: 'record_purchase',
        entityType: 'purchase',
        entityId: purchaseId,
        summary: 'Purchase $purchaseNo recorded',
      );
    });
  }

  @override
  Future<List<PurchaseRecord>> listPurchases({
    String query = '',
    int limit = 100,
  }) async {
    final clean = query.trim();
    const baseSql =
        'SELECT p.*, (SELECT COUNT(*) FROM purchase_items pi WHERE pi.purchase_id = p.id AND pi.deleted_at IS NULL) AS item_count '
        'FROM purchases p WHERE p.deleted_at IS NULL ';
    final rows = clean.isEmpty
        ? await db
              .customSelect(
                '$baseSql ORDER BY p.purchase_date DESC, p.created_at DESC LIMIT ?',
                variables: [Variable.withInt(limit)],
              )
              .get()
        : await db
              .customSelect(
                '$baseSql AND (p.purchase_number LIKE ? OR p.supplier_name_snapshot LIKE ? OR p.supplier_invoice_no LIKE ?) '
                'ORDER BY p.purchase_date DESC, p.created_at DESC LIMIT ?',
                variables: [
                  Variable.withString('%$clean%'),
                  Variable.withString('%$clean%'),
                  Variable.withString('%$clean%'),
                  Variable.withInt(limit),
                ],
              )
              .get();
    return rows
        .map(
          (r) => PurchaseRecord(
            id: r.read<String>('id'),
            purchaseNumber: r.read<String>('purchase_number'),
            purchaseDate: r.read<String>('purchase_date'),
            supplierId: r.readNullable<String>('supplier_id'),
            supplierName: r.read<String>('supplier_name_snapshot'),
            supplierInvoiceNo: r.read<String>('supplier_invoice_no'),
            totalPaise: r.read<int>('total_paise'),
            paidPaise: r.read<int>('paid_paise'),
            duePaise: r.read<int>('due_paise'),
            itemCount: r.read<int>('item_count'),
            notes: r.read<String>('notes'),
          ),
        )
        .toList();
  }

  @override
  Future<void> adjustStock({
    required AppUser actor,
    required String productId,
    required int qtyDeltaMilli,
    required String note,
  }) async {
    _requireAdmin(actor);
    if (qtyDeltaMilli == 0) return;
    final now = _nowIso();
    await db.customStatement(
      'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
      'qty_delta_milli, ref_type, ref_id, note, created_by, created_at, updated_at, device_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        _uuid.v4(),
        actor.shopId,
        productId,
        'adjustment',
        qtyDeltaMilli,
        'adjustment',
        productId,
        note.trim(),
        actor.id,
        now,
        now,
        deviceId,
      ],
    );
  }

  // ---------------- CustomerRepository ----------------

  static const _customerSelectSql = '''
SELECT c.*,
  COALESCE((
    SELECT SUM(i.due_paise) FROM invoices i
    WHERE i.customer_id = c.id AND i.status != 'cancelled' AND i.deleted_at IS NULL
  ), 0) AS due_paise
FROM customers c
WHERE c.deleted_at IS NULL
''';

  Customer _mapCustomer(QueryRow r) => Customer(
    id: r.read<String>('id'),
    shopId: r.read<String>('shop_id'),
    name: r.read<String>('name'),
    phone: r.read<String>('phone'),
    address: r.read<String>('address'),
    stateCode: r.read<String>('state_code'),
    gstin: r.read<String>('gstin'),
    consentGiven: r.read<int>('consent_given') == 1,
    consentAt: r.readNullable<String>('consent_at'),
    notes: r.read<String>('notes'),
    duePaise: r.read<int>('due_paise'),
  );

  @override
  Future<List<Customer>> listCustomers({String query = ''}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      final rows = await db
          .customSelect('$_customerSelectSql ORDER BY c.name ASC')
          .get();
      return rows.map(_mapCustomer).toList();
    }
    final like = '%$trimmed%';
    final rows = await db
        .customSelect(
          '$_customerSelectSql AND (c.name LIKE ? OR c.phone LIKE ?) ORDER BY c.name ASC',
          variables: [Variable.withString(like), Variable.withString(like)],
        )
        .get();
    return rows.map(_mapCustomer).toList();
  }

  @override
  Future<Customer> upsertCustomer(Customer customer) async {
    final shopId = await _ensureShopId();
    final now = _nowIso();
    final id = customer.id.isEmpty ? _uuid.v4() : customer.id;
    final consentAt = customer.consentGiven
        ? (customer.consentAt ?? now)
        : null;

    if (customer.id.isEmpty) {
      await db.customStatement(
        'INSERT INTO customers (id, shop_id, name, phone, address, state_code, gstin, '
        'consent_given, consent_at, notes, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          id,
          shopId,
          customer.name.trim(),
          customer.phone.trim(),
          customer.address.trim(),
          customer.stateCode,
          customer.gstin.trim().toUpperCase(),
          customer.consentGiven ? 1 : 0,
          consentAt,
          customer.notes.trim(),
          now,
          now,
          deviceId,
        ],
      );
    } else {
      await db.customStatement(
        'UPDATE customers SET name = ?, phone = ?, address = ?, state_code = ?, '
        'gstin = ?, consent_given = ?, consent_at = ?, notes = ?, updated_at = ? WHERE id = ?',
        [
          customer.name.trim(),
          customer.phone.trim(),
          customer.address.trim(),
          customer.stateCode,
          customer.gstin.trim().toUpperCase(),
          customer.consentGiven ? 1 : 0,
          consentAt,
          customer.notes.trim(),
          now,
          id,
        ],
      );
    }
    final r = await db
        .customSelect(
          '$_customerSelectSql AND c.id = ? LIMIT 1',
          variables: [Variable.withString(id)],
        )
        .getSingle();
    return _mapCustomer(r);
  }

  @override
  Future<void> recordPayment({
    required AppUser actor,
    required String customerId,
    String? invoiceId,
    required int amountPaise,
    required PaymentMethod method,
    String referenceNo = '',
    String notes = '',
  }) async {
    if (amountPaise <= 0) {
      throw ArgumentError('Payment amount must be greater than zero.');
    }
    final now = _nowIso();
    final today = _todayIso();
    await db.transaction(() async {
      await db.customStatement(
        'INSERT INTO payments (id, shop_id, invoice_id, customer_id, payment_date, '
        'method, amount_paise, reference_no, notes, created_by, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          _uuid.v4(),
          actor.shopId,
          invoiceId,
          customerId,
          today,
          method.name,
          amountPaise,
          referenceNo.trim(),
          notes.trim(),
          actor.id,
          now,
          now,
          deviceId,
        ],
      );

      // Apply payment FIFO against oldest open invoices for this customer (or targeted invoice).
      var remaining = amountPaise;
      final openInvoices = invoiceId != null
          ? await db
                .customSelect(
                  'SELECT id, grand_total_paise, paid_paise, due_paise FROM invoices '
                  "WHERE id = ? AND status != 'cancelled'",
                  variables: [Variable.withString(invoiceId)],
                )
                .get()
          : await db
                .customSelect(
                  'SELECT id, grand_total_paise, paid_paise, due_paise FROM invoices '
                  "WHERE customer_id = ? AND due_paise > 0 AND status != 'cancelled' "
                  'ORDER BY invoice_date ASC, created_at ASC',
                  variables: [Variable.withString(customerId)],
                )
                .get();

      for (final inv in openInvoices) {
        if (remaining <= 0) break;
        final due = inv.read<int>('due_paise');
        final applied = remaining < due ? remaining : due;
        final newPaid = inv.read<int>('paid_paise') + applied;
        final newDue = due - applied;
        final status = newDue == 0 ? 'paid' : 'partial';
        await db.customStatement(
          'UPDATE invoices SET paid_paise = ?, due_paise = ?, payment_status = ?, updated_at = ? '
          'WHERE id = ?',
          [newPaid, newDue, status, now, inv.read<String>('id')],
        );
        remaining -= applied;
      }

      await _audit(
        shopId: actor.shopId,
        actor: actor,
        action: 'record_payment',
        entityType: 'payment',
        entityId: customerId,
        summary: 'Payment received via ${method.name}',
      );
    });
  }

  @override
  Future<void> anonymizeCustomer({
    required AppUser actor,
    required String customerId,
  }) async {
    _requireAdmin(actor);
    final now = _nowIso();
    final placeholder = 'Deleted Customer';
    await db.transaction(() async {
      // DPDP erase/anonymize PII while preserving immutable GST invoice totals.
      await db.customStatement(
        "UPDATE customers SET name = ?, phone = '', address = '', gstin = '', "
        "notes = '', consent_given = 0, deleted_at = ?, updated_at = ? WHERE id = ?",
        [placeholder, now, now, customerId],
      );
      await db.customStatement(
        "UPDATE invoices SET customer_name_snapshot = ?, customer_phone_snapshot = '', "
        "customer_gstin_snapshot = '', updated_at = ? WHERE customer_id = ?",
        [placeholder, now, customerId],
      );
      await _audit(
        shopId: actor.shopId,
        actor: actor,
        action: 'dpdp_anonymize',
        entityType: 'customer',
        entityId: customerId,
        summary: 'Customer PII erased per DPDP request',
      );
    });
  }

  // ---------------- BillingRepository ----------------

  @override
  Future<Invoice> saveInvoice({
    required AppUser actor,
    required List<CartLineDraft> cart,
    required DocMode docMode,
    required SupplyType supplyType,
    String placeOfSupply = '09-Uttar Pradesh',
    String? invoiceDate,
    String? customInvoiceNumber,
    Customer? customer,
    String? customerNameOverride,
    String? customerPhoneOverride,
    String? customerGstinOverride,
    DiscountType billDiscountType = DiscountType.amount,
    int billDiscountValue = 0,
    int paidPaise = 0,
    PaymentMethod paymentMethod = PaymentMethod.cash,
    List<InvoicePaymentDraft> payments = const [],
    String referenceNo = '',
    String? termsOverride,
    String notes = '',
    InvoiceTemplate? template,
  }) async {
    if (cart.isEmpty) {
      throw ArgumentError('Cannot save an empty bill.');
    }
    final shop = await getShop();
    final lineInputs = cart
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
        .toList();

    final bill = calculateBill(
      items: lineInputs,
      supplyType: supplyType,
      docMode: docMode,
      billDiscountType: billDiscountType,
      billDiscountValue: billDiscountValue,
    );

    final nowDt = DateTime.now();
    final now = nowDt.toUtc().toIso8601String();
    final cleanInvDate = (invoiceDate ?? '').trim();
    final effectiveDate = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(cleanInvDate)
        ? cleanInvDate
        : _todayIso();
    final fy = financialYearCode(nowDt);
    final invoiceId = _uuid.v4();
    final validPayments = payments.where((p) => p.amountPaise > 0).toList();
    final rawPaidTotal = validPayments.isNotEmpty
        ? validPayments.fold<int>(0, (sum, p) => sum + p.amountPaise)
        : paidPaise;
    final clampedPaid = rawPaidTotal.clamp(0, bill.grandTotalPaise);
    final due = bill.grandTotalPaise - clampedPaid;
    final paymentStatus = due == 0
        ? 'paid'
        : clampedPaid > 0
        ? 'partial'
        : 'unpaid';
    final effectiveCustomerName =
        (customerNameOverride != null && customerNameOverride.trim().isNotEmpty)
        ? customerNameOverride.trim()
        : (customer?.name ?? 'Walk-in Customer');
    final effectiveCustomerPhone =
        customerPhoneOverride?.trim() ?? (customer?.phone ?? '');
    final effectiveCustomerGstin =
        (customerGstinOverride?.trim() ?? (customer?.gstin ?? ''))
            .toUpperCase();
    final effectiveTerms = termsOverride != null
        ? termsOverride.trim()
        : shop.termsText;

    final manualInvNo = (customInvoiceNumber ?? '').trim();
    if (manualInvNo.length > 16) {
      throw ArgumentError(
        'Invoice number must be 16 characters or fewer (CGST Rule 46).',
      );
    }

    late Invoice created;

    await db.transaction(() async {
      final docKey = docMode == DocMode.billOfSupply
          ? 'bill_of_supply'
          : 'tax_invoice';
      final int nextSeq;
      final String invNo;
      if (manualInvNo.isNotEmpty) {
        nextSeq = 0;
        invNo = manualInvNo;
      } else {
        final allocated = await _allocateSequence(
          shopId: shop.id,
          docKey: docKey,
          date: nowDt,
          fallbackPrefix: docMode == DocMode.billOfSupply
              ? 'BOS'
              : shop.invoicePrefix,
          enforceRule46Limit: true,
        );
        nextSeq = allocated.seq;
        invNo = allocated.number;
      }

      final tplJson = template != null ? jsonEncode(template.config) : '{}';
      await db.customStatement(
        'INSERT INTO invoices (id, shop_id, invoice_number, invoice_seq, financial_year, '
        'doc_type, supply_type, place_of_supply, invoice_date, customer_id, '
        'customer_name_snapshot, customer_phone_snapshot, customer_gstin_snapshot, '
        'subtotal_paise, item_discount_paise, bill_discount_type, bill_discount_value, '
        'bill_discount_paise, taxable_total_paise, cgst_paise, sgst_paise, igst_paise, '
        'round_off_paise, grand_total_paise, paid_paise, due_paise, payment_status, '
        'status, terms_snapshot, notes, template_id, template_version, template_snapshot_json, '
        'created_by, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          invoiceId,
          shop.id,
          invNo,
          nextSeq,
          fy,
          docMode == DocMode.billOfSupply ? 'bill_of_supply' : 'tax_invoice',
          supplyType.name,
          placeOfSupply,
          effectiveDate,
          customer?.id,
          effectiveCustomerName,
          effectiveCustomerPhone,
          effectiveCustomerGstin,
          bill.subtotalPaise,
          bill.itemDiscountPaise,
          billDiscountType.name,
          billDiscountValue,
          bill.billDiscountPaise,
          bill.taxableTotalPaise,
          bill.cgstPaise,
          bill.sgstPaise,
          bill.igstPaise,
          bill.roundOffPaise,
          bill.grandTotalPaise,
          clampedPaid,
          due,
          paymentStatus,
          'active',
          effectiveTerms,
          notes.trim(),
          template?.id,
          template?.version ?? 1,
          tplJson,
          actor.id,
          now,
          now,
          deviceId,
        ],
      );

      final savedItems = <InvoiceItem>[];
      for (var i = 0; i < cart.length; i++) {
        final draft = cart[i];
        final res = bill.lines[i];
        final itemId = _uuid.v4();
        final baseName = draft.product.size.trim().isEmpty
            ? draft.product.name
            : '${draft.product.name} (${draft.product.size.trim()})';
        final snapshotName = draft.description.trim().isEmpty
            ? baseName
            : '$baseName - ${draft.description.trim()}';
        final snapshotBarcode = draft.tag.trim().isNotEmpty
            ? draft.tag.trim()
            : draft.product.barcode;
        final unitSnap = draft.effectiveUnit;
        final unitPriceSnap = draft.effectiveUnitPricePaise;
        final gstSnap = docMode == DocMode.billOfSupply
            ? 0
            : draft.effectiveGstRateBps;
        final productIdVal = draft.isCharge ? null : draft.product.id;

        await db.customStatement(
          'INSERT INTO invoice_items (id, invoice_id, product_id, product_name_snapshot, '
          'hsn_snapshot, unit_snapshot, barcode_snapshot, qty_milli, mrp_paise, '
          'cost_price_paise, unit_price_paise, discount_type, discount_value, discount_paise, '
          'taxable_paise, gst_rate_bps, cgst_paise, sgst_paise, igst_paise, line_total_paise, '
          'created_at, updated_at, device_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            itemId,
            invoiceId,
            productIdVal,
            snapshotName,
            draft.product.hsnCode,
            unitSnap,
            snapshotBarcode,
            draft.qtyMilli,
            draft.product.mrpPaise,
            draft.product.costPricePaise,
            unitPriceSnap,
            draft.discountType.name,
            draft.discountValue,
            res.itemDiscountPaise,
            res.taxablePaise,
            gstSnap,
            res.cgstPaise,
            res.sgstPaise,
            res.igstPaise,
            res.lineTotalPaise,
            now,
            now,
            deviceId,
          ],
        );

        if (!draft.isCharge) {
          await db.customStatement(
            'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
            'qty_delta_milli, unit_cost_paise, ref_type, ref_id, note, created_by, '
            'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              _uuid.v4(),
              shop.id,
              draft.product.id,
              'sale',
              -draft.qtyMilli,
              draft.product.costPricePaise,
              'invoice',
              invoiceId,
              invNo,
              actor.id,
              now,
              now,
              deviceId,
            ],
          );
        }

        savedItems.add(
          InvoiceItem(
            id: itemId,
            productId: productIdVal,
            productName: snapshotName,
            hsnCode: draft.product.hsnCode,
            unit: unitSnap,
            barcode: snapshotBarcode,
            qtyMilli: draft.qtyMilli,
            mrpPaise: draft.product.mrpPaise,
            costPricePaise: draft.product.costPricePaise,
            unitPricePaise: unitPriceSnap,
            discountType: draft.discountType,
            discountValue: draft.discountValue,
            discountPaise: res.itemDiscountPaise,
            taxablePaise: res.taxablePaise,
            gstRateBps: gstSnap,
            cgstPaise: res.cgstPaise,
            sgstPaise: res.sgstPaise,
            igstPaise: res.igstPaise,
            lineTotalPaise: res.lineTotalPaise,
          ),
        );
      }

      if (validPayments.isNotEmpty) {
        var remainingCap = clampedPaid;
        for (final p in validPayments) {
          if (remainingCap <= 0) break;
          final applied = p.amountPaise < remainingCap
              ? p.amountPaise
              : remainingCap;
          final pDate = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(p.paymentDate)
              ? p.paymentDate
              : effectiveDate;
          await db.customStatement(
            'INSERT INTO payments (id, shop_id, invoice_id, customer_id, payment_date, '
            'method, amount_paise, reference_no, notes, created_by, created_at, updated_at, device_id) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              _uuid.v4(),
              shop.id,
              invoiceId,
              customer?.id,
              pDate,
              p.method.name,
              applied,
              p.referenceNo.trim(),
              'Against $invNo',
              actor.id,
              now,
              now,
              deviceId,
            ],
          );
          remainingCap -= applied;
        }
      } else if (clampedPaid > 0) {
        await db.customStatement(
          'INSERT INTO payments (id, shop_id, invoice_id, customer_id, payment_date, '
          'method, amount_paise, reference_no, notes, created_by, created_at, updated_at, device_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            _uuid.v4(),
            shop.id,
            invoiceId,
            customer?.id,
            effectiveDate,
            paymentMethod.name,
            clampedPaid,
            referenceNo.trim(),
            'Against $invNo',
            actor.id,
            now,
            now,
            deviceId,
          ],
        );
      }

      await _audit(
        shopId: shop.id,
        actor: actor,
        action: 'create_invoice',
        entityType: 'invoice',
        entityId: invoiceId,
        summary: 'Saved $invNo',
      );

      created = Invoice(
        id: invoiceId,
        shopId: shop.id,
        invoiceNumber: invNo,
        invoiceSeq: nextSeq,
        financialYear: fy,
        docMode: docMode,
        supplyType: supplyType,
        placeOfSupply: placeOfSupply,
        invoiceDate: effectiveDate,
        customerId: customer?.id,
        customerName: effectiveCustomerName,
        customerPhone: effectiveCustomerPhone,
        customerGstin: effectiveCustomerGstin,
        subtotalPaise: bill.subtotalPaise,
        itemDiscountPaise: bill.itemDiscountPaise,
        billDiscountType: billDiscountType,
        billDiscountValue: billDiscountValue,
        billDiscountPaise: bill.billDiscountPaise,
        taxableTotalPaise: bill.taxableTotalPaise,
        cgstPaise: bill.cgstPaise,
        sgstPaise: bill.sgstPaise,
        igstPaise: bill.igstPaise,
        roundOffPaise: bill.roundOffPaise,
        grandTotalPaise: bill.grandTotalPaise,
        paidPaise: clampedPaid,
        duePaise: due,
        paymentStatus: paymentStatus,
        status: InvoiceStatus.active,
        termsSnapshot: effectiveTerms,
        notes: notes.trim(),
        templateId: template?.id,
        templateVersion: template?.version ?? 1,
        templateSnapshot: template?.config ?? const {},
        items: savedItems,
      );
    });

    return created;
  }

  Invoice _mapInvoiceHeader(QueryRow r, List<InvoiceItem> items) {
    final statusRaw = r.read<String>('status');
    final status = switch (statusRaw) {
      'cancelled' => InvoiceStatus.cancelled,
      'returned_partial' => InvoiceStatus.returnedPartial,
      'returned_full' => InvoiceStatus.returnedFull,
      _ => InvoiceStatus.active,
    };
    return Invoice(
      id: r.read<String>('id'),
      shopId: r.read<String>('shop_id'),
      invoiceNumber: r.read<String>('invoice_number'),
      invoiceSeq: r.read<int>('invoice_seq'),
      financialYear: r.read<String>('financial_year'),
      docMode: r.read<String>('doc_type') == 'bill_of_supply'
          ? DocMode.billOfSupply
          : DocMode.taxInvoice,
      supplyType: r.read<String>('supply_type') == 'inter'
          ? SupplyType.inter
          : SupplyType.intra,
      placeOfSupply: r.read<String>('place_of_supply'),
      invoiceDate: r.read<String>('invoice_date'),
      customerId: r.readNullable<String>('customer_id'),
      customerName: r.read<String>('customer_name_snapshot'),
      customerPhone: r.read<String>('customer_phone_snapshot'),
      customerGstin: r.read<String>('customer_gstin_snapshot'),
      subtotalPaise: r.read<int>('subtotal_paise'),
      itemDiscountPaise: r.read<int>('item_discount_paise'),
      billDiscountType: r.read<String>('bill_discount_type') == 'percent'
          ? DiscountType.percent
          : DiscountType.amount,
      billDiscountValue: r.read<int>('bill_discount_value'),
      billDiscountPaise: r.read<int>('bill_discount_paise'),
      taxableTotalPaise: r.read<int>('taxable_total_paise'),
      cgstPaise: r.read<int>('cgst_paise'),
      sgstPaise: r.read<int>('sgst_paise'),
      igstPaise: r.read<int>('igst_paise'),
      roundOffPaise: r.read<int>('round_off_paise'),
      grandTotalPaise: r.read<int>('grand_total_paise'),
      paidPaise: r.read<int>('paid_paise'),
      duePaise: r.read<int>('due_paise'),
      paymentStatus: r.read<String>('payment_status'),
      status: status,
      cancelReason: r.read<String>('cancel_reason'),
      termsSnapshot: r.read<String>('terms_snapshot'),
      notes: r.read<String>('notes'),
      templateId: r.readNullable<String>('template_id'),
      templateVersion: r.read<int>('template_version'),
      templateSnapshot:
          jsonDecode(r.read<String>('template_snapshot_json'))
              as Map<String, dynamic>,
      items: items,
    );
  }

  Future<List<InvoiceItem>> _loadInvoiceItems(String invoiceId) async {
    final rows = await db
        .customSelect(
          'SELECT * FROM invoice_items WHERE invoice_id = ? AND deleted_at IS NULL',
          variables: [Variable.withString(invoiceId)],
        )
        .get();
    return rows
        .map(
          (r) => InvoiceItem(
            id: r.read<String>('id'),
            productId: r.readNullable<String>('product_id'),
            productName: r.read<String>('product_name_snapshot'),
            hsnCode: r.read<String>('hsn_snapshot'),
            unit: r.read<String>('unit_snapshot'),
            barcode: r.read<String>('barcode_snapshot'),
            qtyMilli: r.read<int>('qty_milli'),
            mrpPaise: r.read<int>('mrp_paise'),
            costPricePaise: r.read<int>('cost_price_paise'),
            unitPricePaise: r.read<int>('unit_price_paise'),
            discountType: r.read<String>('discount_type') == 'percent'
                ? DiscountType.percent
                : DiscountType.amount,
            discountValue: r.read<int>('discount_value'),
            discountPaise: r.read<int>('discount_paise'),
            taxablePaise: r.read<int>('taxable_paise'),
            gstRateBps: r.read<int>('gst_rate_bps'),
            cgstPaise: r.read<int>('cgst_paise'),
            sgstPaise: r.read<int>('sgst_paise'),
            igstPaise: r.read<int>('igst_paise'),
            lineTotalPaise: r.read<int>('line_total_paise'),
          ),
        )
        .toList();
  }

  @override
  Future<List<Invoice>> listInvoices({
    String query = '',
    int limit = 100,
  }) async {
    final trimmed = query.trim();
    final rows = trimmed.isEmpty
        ? await db
              .customSelect(
                'SELECT * FROM invoices WHERE deleted_at IS NULL '
                'ORDER BY created_at DESC LIMIT ?',
                variables: [Variable.withInt(limit)],
              )
              .get()
        : await db
              .customSelect(
                'SELECT * FROM invoices WHERE deleted_at IS NULL '
                'AND (invoice_number LIKE ? OR customer_name_snapshot LIKE ?) '
                'ORDER BY created_at DESC LIMIT ?',
                variables: [
                  Variable.withString('%$trimmed%'),
                  Variable.withString('%$trimmed%'),
                  Variable.withInt(limit),
                ],
              )
              .get();
    final out = <Invoice>[];
    for (final r in rows) {
      final items = await _loadInvoiceItems(r.read<String>('id'));
      out.add(_mapInvoiceHeader(r, items));
    }
    return out;
  }

  @override
  Future<Invoice?> getInvoiceById(String invoiceId) async {
    final rows = await db
        .customSelect(
          'SELECT * FROM invoices WHERE id = ? AND deleted_at IS NULL LIMIT 1',
          variables: [Variable.withString(invoiceId)],
        )
        .get();
    if (rows.isEmpty) return null;
    final items = await _loadInvoiceItems(invoiceId);
    return _mapInvoiceHeader(rows.first, items);
  }

  /// Generates a unique `<= 16`-char cancelled invoice number (e.g. `PC-2627-00003-C`)
  /// so rewinding the sequence never collides with `UNIQUE(invoice_number)`.
  Future<String> _allocateCancelledInvoiceNumber(String original) async {
    final rows = await db
        .customSelect('SELECT invoice_number FROM invoices')
        .get();
    final taken = rows.map((r) => r.read<String>('invoice_number')).toSet();
    for (var n = 1; n <= 999; n++) {
      final suffix = n == 1 ? '-C' : '-C$n';
      final maxBase = 16 - suffix.length;
      final base = original.length > maxBase
          ? original.substring(0, maxBase)
          : original;
      final candidate = '$base$suffix';
      if (!taken.contains(candidate)) return candidate;
    }
    throw StateError('Could not allocate a unique cancelled invoice number.');
  }

  /// True if [invoiceId] is the highest sequence number in its series & FY,
  /// meaning its sequence can be rewound safely when cancelled.
  @override
  Future<bool> canRewindInvoiceSequence(String invoiceId) async {
    final inv = await getInvoiceById(invoiceId);
    if (inv == null || inv.invoiceSeq <= 0) return false;
    final docKey = inv.docMode == DocMode.billOfSupply
        ? 'bill_of_supply'
        : 'tax_invoice';
    final seqRows = await db
        .customSelect(
          'SELECT next_seq FROM document_sequences '
          'WHERE shop_id = ? AND doc_key = ? LIMIT 1',
          variables: [
            Variable.withString(inv.shopId),
            Variable.withString(docKey),
          ],
        )
        .get();
    if (seqRows.isEmpty) return false;
    final nextSeq = seqRows.first.read<int>('next_seq');
    if (nextSeq != inv.invoiceSeq + 1) return false;
    final higher = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM invoices '
          'WHERE financial_year = ? AND invoice_seq > ? AND id != ? AND deleted_at IS NULL',
          variables: [
            Variable.withString(inv.financialYear),
            Variable.withInt(inv.invoiceSeq),
            Variable.withString(inv.id),
          ],
        )
        .getSingle();
    return higher.read<int>('cnt') == 0;
  }

  Future<String> _rewindSequenceForCancelledRow({
    required AppUser actor,
    required Invoice inv,
    required String baseReason,
    required String now,
  }) async {
    if (inv.invoiceSeq <= 0) {
      throw StateError('Custom-numbered invoices cannot rewind the sequence.');
    }
    final canRewind = await canRewindInvoiceSequence(inv.id);
    if (!canRewind) {
      throw StateError(
        'Only the latest invoice in the sequence can rewind the next number.',
      );
    }
    final docKey = inv.docMode == DocMode.billOfSupply
        ? 'bill_of_supply'
        : 'tax_invoice';
    final cancelledNo = await _allocateCancelledInvoiceNumber(
      inv.invoiceNumber,
    );
    final updatedReason = baseReason.contains('was ${inv.invoiceNumber}')
        ? baseReason
        : 'Cancelled (was ${inv.invoiceNumber})${baseReason.isEmpty ? '' : ': $baseReason'}';
    await db.customStatement(
      'UPDATE invoices SET invoice_number = ?, invoice_seq = 0, cancel_reason = ?, updated_at = ? '
      'WHERE id = ?',
      [cancelledNo, updatedReason, now, inv.id],
    );
    await db.customStatement(
      'UPDATE document_sequences SET next_seq = ?, updated_at = ? '
      'WHERE shop_id = ? AND doc_key = ?',
      [inv.invoiceSeq, now, inv.shopId, docKey],
    );
    return cancelledNo;
  }

  @override
  Future<String> rewindCancelledInvoiceSequence({
    required AppUser actor,
    required String invoiceId,
  }) async {
    _requireAdmin(actor);
    final inv = await getInvoiceById(invoiceId);
    if (inv == null) throw StateError('Invoice not found.');
    if (inv.status != InvoiceStatus.cancelled) {
      throw StateError('Cancel the invoice before rewinding its sequence.');
    }
    final now = _nowIso();
    late String cancelledNo;
    await db.transaction(() async {
      cancelledNo = await _rewindSequenceForCancelledRow(
        actor: actor,
        inv: inv,
        baseReason: inv.cancelReason,
        now: now,
      );
      await _audit(
        shopId: inv.shopId,
        actor: actor,
        action: 'rewind_invoice_sequence',
        entityType: 'invoice',
        entityId: inv.id,
        summary: 'Rewound sequence to #${inv.invoiceSeq} ($cancelledNo)',
      );
    });
    return cancelledNo;
  }

  @override
  Future<void> cancelInvoice({
    required AppUser actor,
    required String invoiceId,
    required String reason,
    bool rewindSequence = false,
  }) async {
    _requireAdmin(actor);
    _requireSeriesRegistered();
    final inv = await getInvoiceById(invoiceId);
    if (inv == null) throw StateError('Invoice not found.');
    if (inv.status == InvoiceStatus.cancelled) return;
    final now = _nowIso();
    final today = _todayIso();

    await db.transaction(() async {
      await db.customStatement(
        "UPDATE invoices SET status = 'cancelled', cancel_reason = ?, due_paise = 0, updated_at = ? "
        'WHERE id = ?',
        [reason.trim(), now, invoiceId],
      );
      if (rewindSequence) {
        await _rewindSequenceForCancelledRow(
          actor: actor,
          inv: inv,
          baseReason: reason.trim(),
          now: now,
        );
      }
      for (final item in inv.items) {
        if (item.productId == null) continue;
        await db.customStatement(
          'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
          'qty_delta_milli, unit_cost_paise, ref_type, ref_id, note, created_by, '
          'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            _uuid.v4(),
            inv.shopId,
            item.productId,
            'sale_cancel',
            item.qtyMilli,
            item.costPricePaise,
            'invoice',
            inv.id,
            'Cancel ${inv.invoiceNumber}',
            actor.id,
            now,
            now,
            deviceId,
          ],
        );
      }
      _requireSeriesRegistered();
      final allocatedCn = await _allocateSequence(
        shopId: inv.shopId,
        docKey: 'credit_note',
        date: DateTime.now(),
        fallbackPrefix: 'CN',
        enforceRule46Limit: true,
      );
      final cnNo = allocatedCn.number;
      await db.customStatement(
        'INSERT INTO credit_notes (id, shop_id, note_number, note_date, invoice_id, '
        'customer_id, reason, taxable_paise, cgst_paise, sgst_paise, igst_paise, '
        'total_paise, refund_method, created_by, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          _uuid.v4(),
          inv.shopId,
          cnNo,
          today,
          inv.id,
          inv.customerId,
          'Cancelled: ${reason.trim()}',
          inv.taxableTotalPaise,
          inv.cgstPaise,
          inv.sgstPaise,
          inv.igstPaise,
          inv.grandTotalPaise,
          'adjust_due',
          actor.id,
          now,
          now,
          deviceId,
        ],
      );
      await _audit(
        shopId: inv.shopId,
        actor: actor,
        action: 'cancel_invoice',
        entityType: 'invoice',
        entityId: inv.id,
        summary: rewindSequence
            ? 'Cancelled ${inv.invoiceNumber} via $cnNo (seq rewound to #${inv.invoiceSeq})'
            : 'Cancelled ${inv.invoiceNumber} via $cnNo',
      );
    });
  }

  /// Edits a saved non-cancelled invoice atomically (Admin only).
  /// Recomputes GST totals in integer paise, reverses old stock movements and
  /// posts fresh sale movements so stock stays append-only and accurate.
  @override
  Future<Invoice> updateInvoice({
    required AppUser actor,
    required String invoiceId,
    required List<InvoiceItemEditDraft> items,
    required SupplyType supplyType,
    required String placeOfSupply,
    required String invoiceDate,
    String? customerId,
    required String customerName,
    String customerPhone = '',
    String customerGstin = '',
    DiscountType billDiscountType = DiscountType.amount,
    int billDiscountValue = 0,
    required int paidPaise,
    String notes = '',
  }) async {
    _requireAdmin(actor);
    if (items.isEmpty) {
      throw ArgumentError('Invoice must have at least one item.');
    }
    final existing = await getInvoiceById(invoiceId);
    if (existing == null) throw StateError('Invoice not found.');
    if (existing.status == InvoiceStatus.cancelled) {
      throw StateError('Cancelled invoices cannot be edited.');
    }
    final cleanDate = invoiceDate.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(cleanDate)) {
      throw ArgumentError('Invoice date must be YYYY-MM-DD.');
    }
    final bill = calculateBill(
      items: items
          .map(
            (i) => LineInput(
              unitPricePaise: i.unitPricePaise,
              qtyMilli: i.qtyMilli,
              gstRateBps: i.gstRateBps,
              taxInclusive: i.taxInclusive,
              discountType: i.discountType,
              discountValue: i.discountValue,
            ),
          )
          .toList(),
      supplyType: supplyType,
      docMode: existing.docMode,
      billDiscountType: billDiscountType,
      billDiscountValue: billDiscountValue,
    );
    final clampedPaid = paidPaise.clamp(0, bill.grandTotalPaise);
    final due = bill.grandTotalPaise - clampedPaid;
    final paymentStatus = due == 0
        ? 'paid'
        : clampedPaid > 0
        ? 'partial'
        : 'unpaid';
    final now = _nowIso();

    await db.transaction(() async {
      // 1. Reverse previous stock movements (append-only).
      for (final old in existing.items) {
        if (old.productId == null || old.productId!.isEmpty) continue;
        await db.customStatement(
          'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
          'qty_delta_milli, unit_cost_paise, ref_type, ref_id, note, created_by, '
          'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            _uuid.v4(),
            existing.shopId,
            old.productId,
            'adjustment',
            old.qtyMilli,
            old.costPricePaise,
            'invoice',
            existing.id,
            'Edit reversal ${existing.invoiceNumber}',
            actor.id,
            now,
            now,
            deviceId,
          ],
        );
      }

      // 2. Soft-delete previous line items & insert updated lines + sale stock movements.
      await db.customStatement(
        'UPDATE invoice_items SET deleted_at = ?, updated_at = ? '
        'WHERE invoice_id = ? AND deleted_at IS NULL',
        [now, now, existing.id],
      );
      for (var i = 0; i < items.length; i++) {
        final draft = items[i];
        final res = bill.lines[i];
        final itemId = _uuid.v4();
        final pid = (draft.productId == null || draft.productId!.isEmpty)
            ? null
            : draft.productId;
        await db.customStatement(
          'INSERT INTO invoice_items (id, invoice_id, product_id, product_name_snapshot, '
          'hsn_snapshot, unit_snapshot, barcode_snapshot, qty_milli, mrp_paise, '
          'cost_price_paise, unit_price_paise, discount_type, discount_value, discount_paise, '
          'taxable_paise, gst_rate_bps, cgst_paise, sgst_paise, igst_paise, line_total_paise, '
          'created_at, updated_at, device_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            itemId,
            existing.id,
            pid,
            draft.productName.trim(),
            draft.hsnCode.trim(),
            draft.unit.trim().isEmpty ? 'PCS' : draft.unit.trim().toUpperCase(),
            draft.barcode.trim(),
            draft.qtyMilli,
            draft.mrpPaise,
            draft.costPricePaise,
            draft.unitPricePaise,
            draft.discountType.name,
            draft.discountValue,
            res.itemDiscountPaise,
            res.taxablePaise,
            existing.docMode == DocMode.billOfSupply ? 0 : draft.gstRateBps,
            res.cgstPaise,
            res.sgstPaise,
            res.igstPaise,
            res.lineTotalPaise,
            now,
            now,
            deviceId,
          ],
        );
        if (pid != null) {
          await db.customStatement(
            'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
            'qty_delta_milli, unit_cost_paise, ref_type, ref_id, note, created_by, '
            'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              _uuid.v4(),
              existing.shopId,
              pid,
              'sale',
              -draft.qtyMilli,
              draft.costPricePaise,
              'invoice',
              existing.id,
              'Edited ${existing.invoiceNumber}',
              actor.id,
              now,
              now,
              deviceId,
            ],
          );
        }
      }

      // 3. Update invoice header & reconcile primary payment delta if needed.
      final cleanCustName = customerName.trim().isEmpty
          ? 'Walk-in Customer'
          : customerName.trim();
      await db.customStatement(
        'UPDATE invoices SET supply_type = ?, place_of_supply = ?, invoice_date = ?, '
        'customer_id = ?, customer_name_snapshot = ?, customer_phone_snapshot = ?, '
        'customer_gstin_snapshot = ?, subtotal_paise = ?, item_discount_paise = ?, '
        'bill_discount_type = ?, bill_discount_value = ?, bill_discount_paise = ?, '
        'taxable_total_paise = ?, cgst_paise = ?, sgst_paise = ?, igst_paise = ?, '
        'round_off_paise = ?, grand_total_paise = ?, paid_paise = ?, due_paise = ?, '
        'payment_status = ?, notes = ?, updated_at = ? WHERE id = ?',
        [
          supplyType.name,
          placeOfSupply.trim().isEmpty
              ? existing.placeOfSupply
              : placeOfSupply.trim(),
          cleanDate,
          (customerId == null || customerId.isEmpty) ? null : customerId,
          cleanCustName,
          customerPhone.trim(),
          customerGstin.trim().toUpperCase(),
          bill.subtotalPaise,
          bill.itemDiscountPaise,
          billDiscountType.name,
          billDiscountValue,
          bill.billDiscountPaise,
          bill.taxableTotalPaise,
          bill.cgstPaise,
          bill.sgstPaise,
          bill.igstPaise,
          bill.roundOffPaise,
          bill.grandTotalPaise,
          clampedPaid,
          due,
          paymentStatus,
          notes.trim(),
          now,
          existing.id,
        ],
      );

      if (clampedPaid != existing.paidPaise) {
        await db.customStatement(
          'UPDATE payments SET deleted_at = ?, updated_at = ? '
          'WHERE invoice_id = ? AND deleted_at IS NULL',
          [now, now, existing.id],
        );
        if (clampedPaid > 0) {
          await db.customStatement(
            'INSERT INTO payments (id, shop_id, invoice_id, customer_id, payment_date, '
            'method, amount_paise, reference_no, notes, created_by, created_at, updated_at, device_id) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              _uuid.v4(),
              existing.shopId,
              existing.id,
              (customerId == null || customerId.isEmpty) ? null : customerId,
              cleanDate,
              'cash',
              clampedPaid,
              '',
              'Updated via Edit Invoice ${existing.invoiceNumber}',
              actor.id,
              now,
              now,
              deviceId,
            ],
          );
        }
      }

      // Never log customer name, phone, or GSTIN in audit_log.
      await _audit(
        shopId: existing.shopId,
        actor: actor,
        action: 'edit_invoice',
        entityType: 'invoice',
        entityId: existing.id,
        summary: 'Edited ${existing.invoiceNumber} (${items.length} items)',
      );
    });

    return (await getInvoiceById(existing.id))!;
  }

  @override
  Future<CreditNote> issueCreditNote({
    required AppUser actor,
    required String invoiceId,
    required String reason,
    required int totalPaise,
    required String refundMethod,
    bool restoreStock = true,
  }) async {
    _requireSeriesRegistered();
    final inv = await getInvoiceById(invoiceId);
    if (inv == null) throw StateError('Invoice not found.');
    if (totalPaise <= 0 || totalPaise > inv.grandTotalPaise) {
      throw ArgumentError(
        'Credit note amount must be between ₹0.01 and invoice total.',
      );
    }
    final now = _nowIso();
    final today = _todayIso();
    final id = _uuid.v4();
    late String noteNo;

    await db.transaction(() async {
      final allocatedCn = await _allocateSequence(
        shopId: inv.shopId,
        docKey: 'credit_note',
        date: DateTime.now(),
        fallbackPrefix: 'CN',
        enforceRule46Limit: true,
      );
      noteNo = allocatedCn.number;
      await db.customStatement(
        'INSERT INTO credit_notes (id, shop_id, note_number, note_date, invoice_id, '
        'customer_id, reason, taxable_paise, total_paise, refund_method, created_by, '
        'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          id,
          inv.shopId,
          noteNo,
          today,
          inv.id,
          inv.customerId,
          reason.trim(),
          totalPaise,
          totalPaise,
          refundMethod,
          actor.id,
          now,
          now,
          deviceId,
        ],
      );
      final newStatus = totalPaise == inv.grandTotalPaise
          ? 'returned_full'
          : 'returned_partial';
      await db.customStatement(
        'UPDATE invoices SET status = ?, updated_at = ? WHERE id = ?',
        [newStatus, now, inv.id],
      );
      if (restoreStock && totalPaise == inv.grandTotalPaise) {
        for (final item in inv.items) {
          if (item.productId == null) continue;
          await db.customStatement(
            'INSERT INTO stock_movements (id, shop_id, product_id, movement_type, '
            'qty_delta_milli, unit_cost_paise, ref_type, ref_id, note, created_by, '
            'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              _uuid.v4(),
              inv.shopId,
              item.productId,
              'sale_return',
              item.qtyMilli,
              item.costPricePaise,
              'credit_note',
              id,
              noteNo,
              actor.id,
              now,
              now,
              deviceId,
            ],
          );
        }
      }
      await _audit(
        shopId: inv.shopId,
        actor: actor,
        action: 'issue_credit_note',
        entityType: 'credit_note',
        entityId: id,
        summary: 'Issued $noteNo',
      );
    });

    return CreditNote(
      id: id,
      noteNumber: noteNo,
      noteDate: today,
      invoiceId: invoiceId,
      reason: reason.trim(),
      totalPaise: totalPaise,
      refundMethod: refundMethod,
    );
  }

  @override
  Future<DebitNote> issueDebitNote({
    required AppUser actor,
    required String partyName,
    required String reason,
    required int taxablePaise,
    required int gstPaise,
  }) async {
    _requireAdmin(actor);
    _requireSeriesRegistered();
    final now = _nowIso();
    final today = _todayIso();
    final id = _uuid.v4();
    final total = taxablePaise + gstPaise;
    final allocatedDn = await _allocateSequence(
      shopId: actor.shopId,
      docKey: 'debit_note',
      date: DateTime.now(),
      fallbackPrefix: 'DN',
      enforceRule46Limit: true,
    );
    final noteNo = allocatedDn.number;
    await db.customStatement(
      'INSERT INTO debit_notes (id, shop_id, note_number, note_date, party_name, '
      'reason, taxable_paise, gst_paise, total_paise, created_by, created_at, updated_at, device_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        id,
        actor.shopId,
        noteNo,
        today,
        partyName.trim(),
        reason.trim(),
        taxablePaise,
        gstPaise,
        total,
        actor.id,
        now,
        now,
        deviceId,
      ],
    );
    await _audit(
      shopId: actor.shopId,
      actor: actor,
      action: 'issue_debit_note',
      entityType: 'debit_note',
      entityId: id,
      summary: 'Issued $noteNo',
    );
    return DebitNote(
      id: id,
      noteNumber: noteNo,
      noteDate: today,
      partyName: partyName.trim(),
      reason: reason.trim(),
      taxablePaise: taxablePaise,
      gstPaise: gstPaise,
      totalPaise: total,
    );
  }

  @override
  Future<List<CreditNote>> listCreditNotes() async {
    final rows = await db
        .customSelect(
          'SELECT * FROM credit_notes WHERE deleted_at IS NULL ORDER BY created_at DESC LIMIT 100',
        )
        .get();
    return rows
        .map(
          (r) => CreditNote(
            id: r.read<String>('id'),
            noteNumber: r.read<String>('note_number'),
            noteDate: r.read<String>('note_date'),
            invoiceId: r.read<String>('invoice_id'),
            reason: r.read<String>('reason'),
            totalPaise: r.read<int>('total_paise'),
            refundMethod: r.read<String>('refund_method'),
          ),
        )
        .toList();
  }

  @override
  Future<List<DebitNote>> listDebitNotes() async {
    final rows = await db
        .customSelect(
          'SELECT * FROM debit_notes WHERE deleted_at IS NULL ORDER BY created_at DESC LIMIT 100',
        )
        .get();
    return rows
        .map(
          (r) => DebitNote(
            id: r.read<String>('id'),
            noteNumber: r.read<String>('note_number'),
            noteDate: r.read<String>('note_date'),
            partyName: r.read<String>('party_name'),
            reason: r.read<String>('reason'),
            taxablePaise: r.read<int>('taxable_paise'),
            gstPaise: r.read<int>('gst_paise'),
            totalPaise: r.read<int>('total_paise'),
          ),
        )
        .toList();
  }

  // ---------------- ReportRepository ----------------

  @override
  Future<DailyReport> getDailyReport(String isoDate) async {
    final inv = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt, COALESCE(SUM(grand_total_paise), 0) AS sales, '
          'COALESCE(SUM(due_paise), 0) AS due, COALESCE(SUM(cgst_paise), 0) AS cgst, '
          'COALESCE(SUM(sgst_paise), 0) AS sgst, COALESCE(SUM(igst_paise), 0) AS igst '
          "FROM invoices WHERE invoice_date = ? AND status != 'cancelled' AND deleted_at IS NULL",
          variables: [Variable.withString(isoDate)],
        )
        .getSingle();
    final pay = await db
        .customSelect(
          'SELECT COALESCE(SUM(amount_paise), 0) AS total FROM payments '
          'WHERE payment_date = ? AND deleted_at IS NULL',
          variables: [Variable.withString(isoDate)],
        )
        .getSingle();
    final cn = await db
        .customSelect(
          'SELECT COALESCE(SUM(total_paise), 0) AS total FROM credit_notes '
          'WHERE note_date = ? AND deleted_at IS NULL',
          variables: [Variable.withString(isoDate)],
        )
        .getSingle();
    final dn = await db
        .customSelect(
          'SELECT COALESCE(SUM(total_paise), 0) AS total FROM debit_notes '
          'WHERE note_date = ? AND deleted_at IS NULL',
          variables: [Variable.withString(isoDate)],
        )
        .getSingle();

    return DailyReport(
      date: isoDate,
      invoiceCount: inv.read<int>('cnt'),
      salesPaise: inv.read<int>('sales'),
      collectedPaise: pay.read<int>('total'),
      duePaise: inv.read<int>('due'),
      creditNotesPaise: cn.read<int>('total'),
      debitNotesPaise: dn.read<int>('total'),
      cgstPaise: inv.read<int>('cgst'),
      sgstPaise: inv.read<int>('sgst'),
      igstPaise: inv.read<int>('igst'),
    );
  }

  @override
  Future<MonthlyReport> getMonthlyReport(String yearMonth) async {
    final like = '$yearMonth%';
    final inv = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt, COALESCE(SUM(grand_total_paise), 0) AS sales, '
          'COALESCE(SUM(due_paise), 0) AS due FROM invoices '
          "WHERE invoice_date LIKE ? AND status != 'cancelled' AND deleted_at IS NULL",
          variables: [Variable.withString(like)],
        )
        .getSingle();
    final pay = await db
        .customSelect(
          'SELECT COALESCE(SUM(amount_paise), 0) AS total FROM payments '
          'WHERE payment_date LIKE ? AND deleted_at IS NULL',
          variables: [Variable.withString(like)],
        )
        .getSingle();
    final cn = await db
        .customSelect(
          'SELECT COALESCE(SUM(total_paise), 0) AS total FROM credit_notes '
          'WHERE note_date LIKE ? AND deleted_at IS NULL',
          variables: [Variable.withString(like)],
        )
        .getSingle();
    final dn = await db
        .customSelect(
          'SELECT COALESCE(SUM(total_paise), 0) AS total FROM debit_notes '
          'WHERE note_date LIKE ? AND deleted_at IS NULL',
          variables: [Variable.withString(like)],
        )
        .getSingle();
    final prof = await db
        .customSelect(
          'SELECT COALESCE(SUM(ii.taxable_paise - (ii.cost_price_paise * ii.qty_milli) / 1000), 0) AS profit '
          'FROM invoice_items ii JOIN invoices i ON i.id = ii.invoice_id '
          "WHERE i.invoice_date LIKE ? AND i.status != 'cancelled' AND i.deleted_at IS NULL",
          variables: [Variable.withString(like)],
        )
        .getSingle();

    return MonthlyReport(
      month: yearMonth,
      invoiceCount: inv.read<int>('cnt'),
      salesPaise: inv.read<int>('sales'),
      collectedPaise: pay.read<int>('total'),
      duePaise: inv.read<int>('due'),
      creditNotesPaise: cn.read<int>('total'),
      debitNotesPaise: dn.read<int>('total'),
      estimatedProfitPaise: prof.read<int>('profit'),
    );
  }

  @override
  Future<List<ProfitRow>> getProfitReport({
    required String fromDate,
    required String toDate,
  }) async {
    final rows = await db
        .customSelect(
          'SELECT ii.product_name_snapshot AS name, '
          'SUM(ii.qty_milli) AS qty_milli, '
          'SUM(ii.taxable_paise) AS revenue, '
          'SUM((ii.cost_price_paise * ii.qty_milli) / 1000) AS cost '
          'FROM invoice_items ii JOIN invoices i ON i.id = ii.invoice_id '
          'WHERE i.invoice_date >= ? AND i.invoice_date <= ? '
          "AND i.status != 'cancelled' AND i.deleted_at IS NULL "
          'GROUP BY ii.product_name_snapshot ORDER BY revenue DESC',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    return rows.map((r) {
      final rev = r.read<int>('revenue');
      final cost = r.read<int>('cost');
      return ProfitRow(
        productName: r.read<String>('name'),
        qtyMilli: r.read<int>('qty_milli'),
        revenuePaise: rev,
        costPaise: cost,
        profitPaise: rev - cost,
      );
    }).toList();
  }

  @override
  Future<String> exportGstr1Csv({
    required String fromDate,
    required String toDate,
  }) async {
    final rows = await db
        .customSelect(
          'SELECT invoice_number, invoice_date, doc_type, place_of_supply, '
          'customer_gstin_snapshot, taxable_total_paise, cgst_paise, sgst_paise, '
          'igst_paise, grand_total_paise, status FROM invoices '
          'WHERE invoice_date >= ? AND invoice_date <= ? AND deleted_at IS NULL '
          'ORDER BY invoice_date ASC, invoice_seq ASC',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();

    final csvRows = <List<Object>>[
      [
        'Invoice No',
        'Date',
        'Doc Type',
        'Place of Supply',
        'Customer GSTIN',
        'Taxable Value (INR)',
        'CGST (INR)',
        'SGST (INR)',
        'IGST (INR)',
        'Grand Total (INR)',
        'Status',
      ],
      ...rows.map(
        (r) => [
          r.read<String>('invoice_number'),
          r.read<String>('invoice_date'),
          r.read<String>('doc_type'),
          r.read<String>('place_of_supply'),
          r.read<String>('customer_gstin_snapshot'),
          formatRupees(
            r.read<int>('taxable_total_paise'),
            includeSymbol: false,
          ),
          formatRupees(r.read<int>('cgst_paise'), includeSymbol: false),
          formatRupees(r.read<int>('sgst_paise'), includeSymbol: false),
          formatRupees(r.read<int>('igst_paise'), includeSymbol: false),
          formatRupees(r.read<int>('grand_total_paise'), includeSymbol: false),
          r.read<String>('status'),
        ],
      ),
    ];
    return const CsvEncoder().convert(csvRows);
  }

  @override
  Future<void> vacuum() async {
    await db.customStatement('VACUUM');
  }

  @override
  Future<Expense> addExpense({
    required AppUser actor,
    required String category,
    required String description,
    String paidTo = '',
    String paidBy = '',
    String paymentRefNo = '',
    required int amountPaise,
    required PaymentMethod paymentMethod,
    String? expenseDate,
  }) async {
    if (amountPaise <= 0) {
      throw ArgumentError('Expense amount must be greater than zero.');
    }
    final now = _nowIso();
    final date = (expenseDate == null || expenseDate.trim().isEmpty)
        ? _todayIso()
        : expenseDate.trim();
    final id = _uuid.v4();
    final cleanCat = category.trim().isEmpty ? 'General' : category.trim();
    final cleanDesc = description.trim();
    await db.customStatement(
      'INSERT INTO expenses (id, shop_id, expense_date, category, description, '
      'paid_to, paid_by, payment_ref_no, amount_paise, payment_method, created_by, '
      'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        id,
        actor.shopId,
        date,
        cleanCat,
        cleanDesc,
        paidTo.trim(),
        paidBy.trim(),
        paymentRefNo.trim(),
        amountPaise,
        paymentMethod.name,
        actor.id,
        now,
        now,
        deviceId,
      ],
    );
    await _audit(
      shopId: actor.shopId,
      actor: actor,
      action: 'add_expense',
      entityType: 'expense',
      entityId: id,
      summary: 'Recorded $cleanCat expense',
    );
    return Expense(
      id: id,
      expenseDate: date,
      category: cleanCat,
      description: cleanDesc,
      paidTo: paidTo.trim(),
      paidBy: paidBy.trim(),
      paymentRefNo: paymentRefNo.trim(),
      amountPaise: amountPaise,
      paymentMethod: paymentMethod,
    );
  }

  @override
  Future<List<Expense>> listExpenses({int limit = 50}) async {
    final rows = await db
        .customSelect(
          'SELECT * FROM expenses WHERE deleted_at IS NULL '
          'ORDER BY expense_date DESC, created_at DESC LIMIT ?',
          variables: [Variable.withInt(limit)],
        )
        .get();
    return rows.map((r) {
      final methodRaw = r.read<String>('payment_method');
      final method = PaymentMethod.values.firstWhere(
        (m) => m.name == methodRaw,
        orElse: () => PaymentMethod.cash,
      );
      return Expense(
        id: r.read<String>('id'),
        expenseDate: r.read<String>('expense_date'),
        category: r.read<String>('category'),
        description: r.read<String>('description'),
        paidTo: r.readNullable<String>('paid_to') ?? '',
        paidBy: r.readNullable<String>('paid_by') ?? '',
        paymentRefNo: r.readNullable<String>('payment_ref_no') ?? '',
        amountPaise: r.read<int>('amount_paise'),
        paymentMethod: method,
      );
    }).toList();
  }

  @override
  Future<DashboardSnapshot> getDashboardSnapshot({int days = 7}) async {
    final safeDays = days < 1 ? 7 : (days > 90 ? 90 : days);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dateKeys = <String>[
      for (var i = safeDays - 1; i >= 0; i--)
        () {
          final d = today.subtract(Duration(days: i));
          return '${d.year.toString().padLeft(4, '0')}-'
              '${d.month.toString().padLeft(2, '0')}-'
              '${d.day.toString().padLeft(2, '0')}';
        }(),
    ];
    final fromDate = dateKeys.first;
    final toDate = dateKeys.last;

    final salesRows = await db
        .customSelect(
          'SELECT invoice_date AS d, COALESCE(SUM(grand_total_paise), 0) AS total '
          'FROM invoices WHERE invoice_date >= ? AND invoice_date <= ? '
          "AND status != 'cancelled' AND deleted_at IS NULL GROUP BY invoice_date",
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    final purchaseRows = await db
        .customSelect(
          'SELECT purchase_date AS d, COALESCE(SUM(total_paise), 0) AS total '
          'FROM purchases WHERE purchase_date >= ? AND purchase_date <= ? '
          'AND deleted_at IS NULL GROUP BY purchase_date',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    final expenseRows = await db
        .customSelect(
          'SELECT expense_date AS d, COALESCE(SUM(amount_paise), 0) AS total '
          'FROM expenses WHERE expense_date >= ? AND expense_date <= ? '
          'AND deleted_at IS NULL GROUP BY expense_date',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    final payRow = await db
        .customSelect(
          'SELECT COALESCE(SUM(amount_paise), 0) AS total FROM payments '
          'WHERE payment_date >= ? AND payment_date <= ? AND deleted_at IS NULL',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .getSingle();
    final overdueRow = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt, '
          'COALESCE(SUM(due_paise), 0) AS total, '
          'COUNT(DISTINCT COALESCE(customer_id, customer_name_snapshot)) AS custs '
          "FROM invoices WHERE due_paise > 0 AND status != 'cancelled' AND deleted_at IS NULL",
        )
        .getSingle();
    final statusRows = await db
        .customSelect(
          'SELECT payment_status AS ps, COUNT(*) AS cnt FROM invoices '
          "WHERE status != 'cancelled' AND deleted_at IS NULL GROUP BY payment_status",
        )
        .get();

    // Previous window (immediately preceding [fromDate, toDate]) for real % deltas.
    String fmtDate(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    final prevEnd = today.subtract(Duration(days: safeDays));
    final prevStart = prevEnd.subtract(Duration(days: safeDays - 1));
    final prevFromDate = fmtDate(prevStart);
    final prevToDate = fmtDate(prevEnd);

    final prevSalesRow = await db
        .customSelect(
          'SELECT COALESCE(SUM(grand_total_paise), 0) AS total FROM invoices '
          'WHERE invoice_date >= ? AND invoice_date <= ? '
          "AND status != 'cancelled' AND deleted_at IS NULL",
          variables: [
            Variable.withString(prevFromDate),
            Variable.withString(prevToDate),
          ],
        )
        .getSingle();
    final prevPurchaseRow = await db
        .customSelect(
          'SELECT COALESCE(SUM(total_paise), 0) AS total FROM purchases '
          'WHERE purchase_date >= ? AND purchase_date <= ? AND deleted_at IS NULL',
          variables: [
            Variable.withString(prevFromDate),
            Variable.withString(prevToDate),
          ],
        )
        .getSingle();
    final prevExpenseRow = await db
        .customSelect(
          'SELECT COALESCE(SUM(amount_paise), 0) AS total FROM expenses '
          'WHERE expense_date >= ? AND expense_date <= ? AND deleted_at IS NULL',
          variables: [
            Variable.withString(prevFromDate),
            Variable.withString(prevToDate),
          ],
        )
        .getSingle();

    // Top 5 selling products in the selected window + live stock level.
    final topRows = await db
        .customSelect(
          'SELECT '
          "COALESCE(ii.product_id, '') AS pid, "
          'MAX(ii.product_name_snapshot) AS name, '
          "COALESCE(MAX(p.size), '') AS size, "
          'MAX(ii.unit_snapshot) AS unit, '
          'COALESCE(SUM(ii.qty_milli), 0) AS qty_milli, '
          'COALESCE(SUM(ii.line_total_paise), 0) AS revenue_paise, '
          'COALESCE(MAX(p.low_stock_threshold), 0) AS low_thr, '
          'COALESCE((SELECT SUM(sm.qty_delta_milli) FROM stock_movements sm '
          '  WHERE sm.product_id = ii.product_id AND sm.deleted_at IS NULL), 0) AS stock_milli '
          'FROM invoice_items ii '
          'JOIN invoices i ON i.id = ii.invoice_id '
          'LEFT JOIN products p ON p.id = ii.product_id '
          'WHERE i.invoice_date >= ? AND i.invoice_date <= ? '
          "AND i.status != 'cancelled' AND i.deleted_at IS NULL AND ii.deleted_at IS NULL "
          'GROUP BY COALESCE(ii.product_id, ii.product_name_snapshot) '
          'ORDER BY revenue_paise DESC LIMIT 5',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    final topProducts = topRows
        .map(
          (r) => TopProductRow(
            productId: r.read<String>('pid'),
            name: r.read<String>('name'),
            size: r.read<String>('size'),
            unit: r.read<String>('unit'),
            qtyMilli: r.read<int>('qty_milli'),
            revenuePaise: r.read<int>('revenue_paise'),
            stockMilli: r.read<int>('stock_milli'),
            lowStockThreshold: r.read<int>('low_thr'),
          ),
        )
        .toList();

    final lowStockRow = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM ('
          '  SELECT p.id, p.low_stock_threshold, '
          '  COALESCE(SUM(sm.qty_delta_milli), 0) AS stock_milli '
          '  FROM products p '
          '  LEFT JOIN stock_movements sm ON sm.product_id = p.id AND sm.deleted_at IS NULL '
          '  WHERE p.is_active = 1 AND p.deleted_at IS NULL '
          '  GROUP BY p.id '
          '  HAVING stock_milli <= p.low_stock_threshold * 1000'
          ')',
        )
        .getSingle();

    final creditNoteRow = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM credit_notes '
          'WHERE note_date >= ? AND note_date <= ? AND deleted_at IS NULL',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .getSingle();

    final salesMap = <String, int>{
      for (final r in salesRows) r.read<String>('d'): r.read<int>('total'),
    };
    final purchaseMap = <String, int>{
      for (final r in purchaseRows) r.read<String>('d'): r.read<int>('total'),
    };
    final expenseMap = <String, int>{
      for (final r in expenseRows) r.read<String>('d'): r.read<int>('total'),
    };

    var totalSales = 0;
    var totalPurchases = 0;
    var totalExpenses = 0;
    final series = <DailySeriesPoint>[];
    for (final k in dateKeys) {
      final s = salesMap[k] ?? 0;
      final p = purchaseMap[k] ?? 0;
      final e = expenseMap[k] ?? 0;
      totalSales += s;
      totalPurchases += p;
      totalExpenses += e;
      series.add(
        DailySeriesPoint(
          date: k,
          salesPaise: s,
          purchasesPaise: p,
          expensesPaise: e,
        ),
      );
    }

    var paidCount = 0;
    var partialCount = 0;
    var unpaidCount = 0;
    for (final r in statusRows) {
      final ps = r.read<String>('ps');
      final cnt = r.read<int>('cnt');
      if (ps == 'paid') {
        paidCount = cnt;
      } else if (ps == 'partial') {
        partialCount = cnt;
      } else {
        unpaidCount = cnt;
      }
    }

    return DashboardSnapshot(
      rangeDays: safeDays,
      totalSalesPaise: totalSales,
      totalCollectedPaise: payRow.read<int>('total'),
      totalPurchasesPaise: totalPurchases,
      totalExpensesPaise: totalExpenses,
      overdueTotalPaise: overdueRow.read<int>('total'),
      overdueInvoiceCount: overdueRow.read<int>('cnt'),
      overdueCustomerCount: overdueRow.read<int>('custs'),
      allInvoiceCount: paidCount + partialCount + unpaidCount,
      paidInvoiceCount: paidCount,
      partialInvoiceCount: partialCount,
      unpaidInvoiceCount: unpaidCount,
      series: series,
      prevSalesPaise: prevSalesRow.read<int>('total'),
      prevPurchasesPaise: prevPurchaseRow.read<int>('total'),
      prevExpensesPaise: prevExpenseRow.read<int>('total'),
      lowStockCount: lowStockRow.read<int>('cnt'),
      creditNoteCount: creditNoteRow.read<int>('cnt'),
      topProducts: topProducts,
    );
  }

  // ---------------- SequenceRepository ----------------

  static const _defaultSequences =
      <
        ({
          String key,
          String label,
          String prefix,
          String pattern,
          int minDigits,
        })
      >[
        (
          key: 'tax_invoice',
          label: 'GST Tax Invoice',
          prefix: 'PC',
          pattern: 'PREFIX-FY-SEQ',
          minDigits: 5,
        ),
        (
          key: 'bill_of_supply',
          label: 'Bill of Supply',
          prefix: 'BOS',
          pattern: 'PREFIX-FY-SEQ',
          minDigits: 5,
        ),
        (
          key: 'credit_note',
          label: 'Credit Note / Sale Return',
          prefix: 'CN',
          pattern: 'PREFIX-FY-SEQ',
          minDigits: 5,
        ),
        (
          key: 'debit_note',
          label: 'Debit Note',
          prefix: 'DN',
          pattern: 'PREFIX-FY-SEQ',
          minDigits: 5,
        ),
        (
          key: 'purchase',
          label: 'Purchase Bill',
          prefix: 'PO',
          pattern: 'PREFIX-FY-SEQ',
          minDigits: 5,
        ),
        (
          key: 'payment_receipt',
          label: 'Payment Receipt',
          prefix: 'REC',
          pattern: 'PREFIX-SEQ',
          minDigits: 4,
        ),
        (
          key: 'quotation',
          label: 'Quotation',
          prefix: 'QT',
          pattern: 'PREFIX-FY-SEQ',
          minDigits: 4,
        ),
        (
          key: 'delivery_challan',
          label: 'Delivery Challan',
          prefix: 'DC',
          pattern: 'PREFIX-FY-SEQ',
          minDigits: 4,
        ),
        (
          key: 'sale_order',
          label: 'Sale Order',
          prefix: 'SO',
          pattern: 'PREFIX-FY-SEQ',
          minDigits: 4,
        ),
      ];

  Future<void> _seedSequencesIfMissing(String shopId) async {
    final now = _nowIso();
    for (final def in _defaultSequences) {
      await db.customStatement(
        'INSERT OR IGNORE INTO document_sequences (id, shop_id, doc_key, label, '
        'prefix, next_seq, format_pattern, min_digits, reset_monthly, last_reset_ym, '
        'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, 1, ?, ?, 0, ?, ?, ?, ?)',
        [
          _uuid.v4(),
          shopId,
          def.key,
          def.label,
          def.prefix,
          def.pattern,
          def.minDigits,
          '',
          now,
          now,
          deviceId,
        ],
      );
    }
  }

  Future<({int seq, String number})> _allocateSequence({
    required String shopId,
    required String docKey,
    required DateTime date,
    required String fallbackPrefix,
    required bool enforceRule46Limit,
  }) async {
    await _seedSequencesIfMissing(shopId);
    final row = await db
        .customSelect(
          'SELECT * FROM document_sequences WHERE shop_id = ? AND doc_key = ? LIMIT 1',
          variables: [Variable.withString(shopId), Variable.withString(docKey)],
        )
        .getSingle();

    final ym =
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';
    final pattern = row.read<String>('format_pattern');
    final resetMonthly = row.read<int>('reset_monthly') == 1;
    final lastYm = row.read<String>('last_reset_ym');
    final usesMonthToken = pattern.contains('MM');

    var seq = row.read<int>('next_seq');
    if (resetMonthly && usesMonthToken && lastYm.isNotEmpty && lastYm != ym) {
      seq = 1;
    }

    // For invoices/purchases, guard against colliding with pre-existing legacy rows.
    if (docKey == 'tax_invoice' || docKey == 'bill_of_supply') {
      final fy = financialYearCode(date);
      final maxRow = await db
          .customSelect(
            'SELECT COALESCE(MAX(invoice_seq), 0) AS max_seq FROM invoices WHERE financial_year = ?',
            variables: [Variable.withString(fy)],
          )
          .getSingle();
      final minNext = maxRow.read<int>('max_seq') + 1;
      if (seq < minNext) seq = minNext;
    } else if (docKey == 'purchase') {
      final cntRow = await db
          .customSelect('SELECT COUNT(*) AS cnt FROM purchases')
          .getSingle();
      final minNext = cntRow.read<int>('cnt') + 1;
      if (seq < minNext) seq = minNext;
    }

    _requireSeriesRegistered();
    final basePrefix = row.read<String>('prefix').isEmpty
        ? fallbackPrefix
        : row.read<String>('prefix');
    final prefix = '$basePrefix${sanitizePrefix(seriesCode, fallback: '')}';
    final number = formatDocumentSequence(
      pattern: pattern,
      prefix: prefix,
      sequence: seq,
      date: date,
      minDigits: row.read<int>('min_digits'),
      enforceRule46Limit: enforceRule46Limit,
    );
    await db.customStatement(
      'UPDATE document_sequences SET next_seq = ?, last_reset_ym = ?, updated_at = ? '
      'WHERE id = ?',
      [seq + 1, ym, _nowIso(), row.read<String>('id')],
    );
    return (seq: seq, number: number);
  }

  @override
  Future<List<DocumentSequence>> listDocumentSequences() async {
    final shopId = await _ensureShopId();
    await _seedSequencesIfMissing(shopId);
    final rows = await db
        .customSelect(
          'SELECT * FROM document_sequences WHERE shop_id = ? AND deleted_at IS NULL '
          'ORDER BY rowid ASC',
          variables: [Variable.withString(shopId)],
        )
        .get();
    return rows
        .map(
          (r) => DocumentSequence(
            id: r.read<String>('id'),
            docKey: r.read<String>('doc_key'),
            label: r.read<String>('label'),
            prefix: r.read<String>('prefix'),
            nextSeq: r.read<int>('next_seq'),
            formatPattern: r.read<String>('format_pattern'),
            minDigits: r.read<int>('min_digits'),
            resetMonthly: r.read<int>('reset_monthly') == 1,
            lastResetYm: r.read<String>('last_reset_ym'),
          ),
        )
        .toList();
  }

  @override
  Future<void> saveDocumentSequence({
    required AppUser actor,
    required DocumentSequence sequence,
  }) async {
    _requireAdmin(actor);
    if (sequence.nextSeq < 1) {
      throw ArgumentError('Next sequence must be >= 1.');
    }
    final isStatutory = const {
      'tax_invoice',
      'bill_of_supply',
      'credit_note',
      'debit_note',
    }.contains(sequence.docKey);
    final cleanPrefix = normalizePrefix(sequence.prefix, fallback: 'DOC');
    // Validate formatted preview WITH this device's seriesCode before saving
    // so longer custom prefixes are rejected instead of breaking Rule 46 at billing time.
    formatDocumentSequence(
      pattern: sequence.formatPattern,
      prefix: '$cleanPrefix${sanitizePrefix(seriesCode, fallback: '')}',
      sequence: sequence.nextSeq,
      date: DateTime.now(),
      minDigits: sequence.minDigits,
      enforceRule46Limit: isStatutory,
    );
    await db.customStatement(
      'UPDATE document_sequences SET prefix = ?, next_seq = ?, format_pattern = ?, '
      'min_digits = ?, reset_monthly = ?, updated_at = ? WHERE id = ?',
      [
        cleanPrefix,
        sequence.nextSeq,
        sequence.formatPattern.trim().toUpperCase(),
        sequence.minDigits.clamp(1, 8),
        sequence.resetMonthly ? 1 : 0,
        _nowIso(),
        sequence.id,
      ],
    );
    await _audit(
      shopId: actor.shopId,
      actor: actor,
      action: 'update_sequence',
      entityType: 'document_sequence',
      entityId: sequence.id,
      summary: 'Updated sequence ${sequence.docKey}',
    );
  }

  // ---------------- SupplierRepository ----------------

  static const _supplierSelectSql = '''
SELECT s.*,
  COALESCE((
    SELECT SUM(p.total_paise) FROM purchases p
    WHERE p.supplier_id = s.id AND p.deleted_at IS NULL
  ), 0) AS total_purchased_paise,
  COALESCE((
    SELECT SUM(sp.amount_paise) FROM supplier_payments sp
    WHERE sp.supplier_id = s.id AND sp.deleted_at IS NULL
  ), 0) AS total_paid_paise
FROM suppliers s
WHERE s.deleted_at IS NULL
''';

  Supplier _mapSupplier(QueryRow r) {
    final openAmt = r.read<int>('opening_balance_paise');
    final openType = r.read<String>('opening_balance_type');
    final signedOpen = openType == 'debit' ? -openAmt : openAmt;
    final purchased = r.read<int>('total_purchased_paise');
    final paid = r.read<int>('total_paid_paise');
    return Supplier(
      id: r.read<String>('id'),
      shopId: r.read<String>('shop_id'),
      name: r.read<String>('name'),
      phone: r.read<String>('phone'),
      address: r.read<String>('address'),
      city: r.readNullable<String>('city') ?? '',
      pinCode: r.readNullable<String>('pin_code') ?? '',
      country: r.readNullable<String>('country') ?? 'India',
      email: r.readNullable<String>('email') ?? '',
      stateCode: r.read<String>('state_code'),
      gstin: r.read<String>('gstin'),
      panNo: r.readNullable<String>('pan_no') ?? '',
      contactPerson: r.readNullable<String>('contact_person') ?? '',
      contactNo: r.readNullable<String>('contact_no') ?? '',
      bankName: r.readNullable<String>('bank_name') ?? '',
      bankAccountNo: r.readNullable<String>('bank_account_no') ?? '',
      ifscCode: r.readNullable<String>('ifsc_code') ?? '',
      openingBalancePaise: openAmt,
      openingBalanceType: openType,
      notes: r.readNullable<String>('notes') ?? '',
      totalPurchasedPaise: purchased,
      totalPaidPaise: paid,
      balancePayablePaise: signedOpen + purchased - paid,
    );
  }

  @override
  Future<List<Supplier>> listSuppliers({String query = ''}) async {
    final clean = query.trim();
    if (clean.isEmpty) {
      final rows = await db
          .customSelect('$_supplierSelectSql ORDER BY s.name ASC')
          .get();
      return rows.map(_mapSupplier).toList();
    }
    final like = '%$clean%';
    final rows = await db
        .customSelect(
          '$_supplierSelectSql AND (s.name LIKE ? OR s.gstin LIKE ? OR s.phone LIKE ? OR s.city LIKE ?) '
          'ORDER BY s.name ASC',
          variables: [
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
            Variable.withString(like),
          ],
        )
        .get();
    return rows.map(_mapSupplier).toList();
  }

  @override
  Future<Supplier> upsertSupplier({
    required AppUser actor,
    required Supplier supplier,
  }) async {
    _requireAdmin(actor);
    if (supplier.name.trim().isEmpty) {
      throw ArgumentError('Company / Supplier name is required.');
    }
    final cleanGstin = supplier.gstin.trim().toUpperCase();
    if (!isValidGstin(cleanGstin)) {
      throw const FormatException(
        'Invalid GSTIN format. Expected 15 characters like 09ABCDE1234F1Z5.',
      );
    }
    final now = _nowIso();
    final id = supplier.id.isEmpty ? _uuid.v4() : supplier.id;
    if (supplier.id.isEmpty) {
      await db.customStatement(
        'INSERT INTO suppliers (id, shop_id, name, phone, address, city, pin_code, country, '
        'email, state_code, gstin, pan_no, contact_person, contact_no, bank_name, '
        'bank_account_no, ifsc_code, opening_balance_paise, opening_balance_type, notes, '
        'created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          id,
          actor.shopId,
          supplier.name.trim(),
          supplier.phone.trim(),
          supplier.address.trim(),
          supplier.city.trim(),
          supplier.pinCode.trim(),
          supplier.country.trim().isEmpty ? 'India' : supplier.country.trim(),
          supplier.email.trim(),
          supplier.stateCode,
          cleanGstin,
          supplier.panNo.trim().toUpperCase(),
          supplier.contactPerson.trim(),
          supplier.contactNo.trim(),
          supplier.bankName.trim(),
          supplier.bankAccountNo.trim(),
          supplier.ifscCode.trim().toUpperCase(),
          supplier.openingBalancePaise.abs(),
          supplier.openingBalanceType == 'debit' ? 'debit' : 'credit',
          supplier.notes.trim(),
          now,
          now,
          deviceId,
        ],
      );
    } else {
      await db.customStatement(
        'UPDATE suppliers SET name = ?, phone = ?, address = ?, city = ?, pin_code = ?, '
        'country = ?, email = ?, state_code = ?, gstin = ?, pan_no = ?, contact_person = ?, '
        'contact_no = ?, bank_name = ?, bank_account_no = ?, ifsc_code = ?, '
        'opening_balance_paise = ?, opening_balance_type = ?, notes = ?, updated_at = ? '
        'WHERE id = ?',
        [
          supplier.name.trim(),
          supplier.phone.trim(),
          supplier.address.trim(),
          supplier.city.trim(),
          supplier.pinCode.trim(),
          supplier.country.trim().isEmpty ? 'India' : supplier.country.trim(),
          supplier.email.trim(),
          supplier.stateCode,
          cleanGstin,
          supplier.panNo.trim().toUpperCase(),
          supplier.contactPerson.trim(),
          supplier.contactNo.trim(),
          supplier.bankName.trim(),
          supplier.bankAccountNo.trim(),
          supplier.ifscCode.trim().toUpperCase(),
          supplier.openingBalancePaise.abs(),
          supplier.openingBalanceType == 'debit' ? 'debit' : 'credit',
          supplier.notes.trim(),
          now,
          id,
        ],
      );
    }
    await _audit(
      shopId: actor.shopId,
      actor: actor,
      action: supplier.id.isEmpty ? 'create_supplier' : 'update_supplier',
      entityType: 'supplier',
      entityId: id,
      summary: 'Supplier record saved',
    );
    final row = await db
        .customSelect(
          '$_supplierSelectSql AND s.id = ? LIMIT 1',
          variables: [Variable.withString(id)],
        )
        .getSingle();
    return _mapSupplier(row);
  }

  @override
  Future<SupplierPayment> recordSupplierPayment({
    required AppUser actor,
    required String supplierId,
    String? purchaseId,
    required int amountPaise,
    required PaymentMethod method,
    String referenceNo = '',
    String notes = '',
    String? paymentDate,
  }) async {
    _requireAdmin(actor);
    if (amountPaise <= 0) {
      throw ArgumentError('Payment amount must be greater than zero.');
    }
    final now = _nowIso();
    final pDate = (paymentDate == null || paymentDate.trim().isEmpty)
        ? _todayIso()
        : paymentDate.trim();
    final id = _uuid.v4();
    var supplierName = '';

    await db.transaction(() async {
      final sRow = await db
          .customSelect(
            'SELECT name FROM suppliers WHERE id = ? LIMIT 1',
            variables: [Variable.withString(supplierId)],
          )
          .getSingle();
      supplierName = sRow.read<String>('name');

      await db.customStatement(
        'INSERT INTO supplier_payments (id, shop_id, supplier_id, purchase_id, '
        'payment_date, method, amount_paise, reference_no, notes, created_by, '
        'created_at, updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          id,
          actor.shopId,
          supplierId,
          purchaseId,
          pDate,
          method.name,
          amountPaise,
          referenceNo.trim(),
          notes.trim(),
          actor.id,
          now,
          now,
          deviceId,
        ],
      );

      // Apply Payment Out FIFO against open purchase bills for this supplier.
      var rem = amountPaise;
      final openBills = purchaseId != null
          ? await db
                .customSelect(
                  'SELECT id, paid_paise, due_paise FROM purchases WHERE id = ? AND due_paise > 0',
                  variables: [Variable.withString(purchaseId)],
                )
                .get()
          : await db
                .customSelect(
                  'SELECT id, paid_paise, due_paise FROM purchases '
                  'WHERE supplier_id = ? AND due_paise > 0 AND deleted_at IS NULL '
                  'ORDER BY purchase_date ASC, created_at ASC',
                  variables: [Variable.withString(supplierId)],
                )
                .get();
      for (final b in openBills) {
        if (rem <= 0) break;
        final due = b.read<int>('due_paise');
        final applied = rem < due ? rem : due;
        await db.customStatement(
          'UPDATE purchases SET paid_paise = ?, due_paise = ?, updated_at = ? WHERE id = ?',
          [
            b.read<int>('paid_paise') + applied,
            due - applied,
            now,
            b.read<String>('id'),
          ],
        );
        rem -= applied;
      }

      await _audit(
        shopId: actor.shopId,
        actor: actor,
        action: 'supplier_payment_out',
        entityType: 'supplier_payment',
        entityId: id,
        summary: 'Payment out via ${method.name}',
      );
    });

    return SupplierPayment(
      id: id,
      supplierId: supplierId,
      supplierName: supplierName,
      purchaseId: purchaseId,
      paymentDate: pDate,
      method: method,
      amountPaise: amountPaise,
      referenceNo: referenceNo.trim(),
      notes: notes.trim(),
    );
  }

  @override
  Future<List<SupplierPayment>> listSupplierPayments({
    String? supplierId,
    int limit = 100,
  }) async {
    final rows = supplierId == null
        ? await db
              .customSelect(
                'SELECT sp.*, s.name AS supplier_name FROM supplier_payments sp '
                'JOIN suppliers s ON s.id = sp.supplier_id '
                'WHERE sp.deleted_at IS NULL ORDER BY sp.payment_date DESC, sp.created_at DESC LIMIT ?',
                variables: [Variable.withInt(limit)],
              )
              .get()
        : await db
              .customSelect(
                'SELECT sp.*, s.name AS supplier_name FROM supplier_payments sp '
                'JOIN suppliers s ON s.id = sp.supplier_id '
                'WHERE sp.supplier_id = ? AND sp.deleted_at IS NULL '
                'ORDER BY sp.payment_date DESC, sp.created_at DESC LIMIT ?',
                variables: [
                  Variable.withString(supplierId),
                  Variable.withInt(limit),
                ],
              )
              .get();
    return rows.map((r) {
      final raw = r.read<String>('method');
      final method = PaymentMethod.values.firstWhere(
        (m) => m.name == raw,
        orElse: () => PaymentMethod.cash,
      );
      return SupplierPayment(
        id: r.read<String>('id'),
        supplierId: r.read<String>('supplier_id'),
        supplierName: r.read<String>('supplier_name'),
        purchaseId: r.readNullable<String>('purchase_id'),
        paymentDate: r.read<String>('payment_date'),
        method: method,
        amountPaise: r.read<int>('amount_paise'),
        referenceNo: r.read<String>('reference_no'),
        notes: r.read<String>('notes'),
      );
    }).toList();
  }

  // ---------------- Extended Reports Hub ----------------

  @override
  Future<List<CashBookEntry>> getCashBook({
    required String fromDate,
    required String toDate,
  }) async {
    final entries = <CashBookEntry>[];
    final payIn = await db
        .customSelect(
          'SELECT payment_date, method, amount_paise, notes FROM payments '
          'WHERE payment_date >= ? AND payment_date <= ? AND deleted_at IS NULL',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    for (final r in payIn) {
      entries.add(
        CashBookEntry(
          date: r.read<String>('payment_date'),
          kind: 'Payment In',
          label: r.read<String>('notes').isEmpty
              ? 'Customer receipt'
              : r.read<String>('notes'),
          method: r.read<String>('method').toUpperCase(),
          inPaise: r.read<int>('amount_paise'),
          outPaise: 0,
        ),
      );
    }

    final payOut = await db
        .customSelect(
          'SELECT sp.payment_date, sp.method, sp.amount_paise, s.name AS supplier_name '
          'FROM supplier_payments sp JOIN suppliers s ON s.id = sp.supplier_id '
          'WHERE sp.payment_date >= ? AND sp.payment_date <= ? AND sp.deleted_at IS NULL',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    for (final r in payOut) {
      entries.add(
        CashBookEntry(
          date: r.read<String>('payment_date'),
          kind: 'Payment Out',
          label: r.read<String>('supplier_name'),
          method: r.read<String>('method').toUpperCase(),
          inPaise: 0,
          outPaise: r.read<int>('amount_paise'),
        ),
      );
    }

    final exp = await db
        .customSelect(
          'SELECT expense_date, category, paid_to, payment_method, amount_paise '
          'FROM expenses WHERE expense_date >= ? AND expense_date <= ? AND deleted_at IS NULL',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    for (final r in exp) {
      final paidTo = r.readNullable<String>('paid_to') ?? '';
      entries.add(
        CashBookEntry(
          date: r.read<String>('expense_date'),
          kind: 'Expense',
          label: paidTo.isNotEmpty
              ? '${r.read<String>('category')} · $paidTo'
              : r.read<String>('category'),
          method: r.read<String>('payment_method').toUpperCase(),
          inPaise: 0,
          outPaise: r.read<int>('amount_paise'),
        ),
      );
    }

    entries.sort((a, b) => b.date.compareTo(a.date));
    return entries;
  }

  @override
  Future<TaxSummary> getTaxSummary({
    required String fromDate,
    required String toDate,
  }) async {
    final outRow = await db
        .customSelect(
          'SELECT COALESCE(SUM(cgst_paise), 0) AS cgst, '
          'COALESCE(SUM(sgst_paise), 0) AS sgst, '
          'COALESCE(SUM(igst_paise), 0) AS igst '
          'FROM invoices WHERE invoice_date >= ? AND invoice_date <= ? '
          "AND status != 'cancelled' AND deleted_at IS NULL",
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .getSingle();
    final inRow = await db
        .customSelect(
          'SELECT COALESCE(SUM(((pi.line_total_paise * pi.gst_rate_bps) + 5000) / 10000), 0) AS in_gst '
          'FROM purchase_items pi JOIN purchases p ON p.id = pi.purchase_id '
          'WHERE p.purchase_date >= ? AND p.purchase_date <= ? '
          'AND p.deleted_at IS NULL AND pi.deleted_at IS NULL',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .getSingle();
    return TaxSummary(
      outputCgstPaise: outRow.read<int>('cgst'),
      outputSgstPaise: outRow.read<int>('sgst'),
      outputIgstPaise: outRow.read<int>('igst'),
      inputGstPaise: inRow.read<int>('in_gst'),
    );
  }

  AgingSummary _computeAging(List<QueryRow> rows, String dateCol) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    var b1 = 0, b2 = 0, b3 = 0, c1 = 0, c2 = 0, c3 = 0;
    for (final r in rows) {
      final due = r.read<int>('due_paise');
      final dt = DateTime.tryParse(r.read<String>(dateCol)) ?? today;
      final age = today.difference(DateTime(dt.year, dt.month, dt.day)).inDays;
      if (age <= 30) {
        b1 += due;
        c1++;
      } else if (age <= 60) {
        b2 += due;
        c2++;
      } else {
        b3 += due;
        c3++;
      }
    }
    return AgingSummary(
      bucket0to30Paise: b1,
      bucket31to60Paise: b2,
      bucket60PlusPaise: b3,
      count0to30: c1,
      count31to60: c2,
      count60Plus: c3,
    );
  }

  @override
  Future<AgingSummary> getSalesAging() async {
    final rows = await db
        .customSelect(
          'SELECT invoice_date, due_paise FROM invoices '
          "WHERE due_paise > 0 AND status != 'cancelled' AND deleted_at IS NULL",
        )
        .get();
    return _computeAging(rows, 'invoice_date');
  }

  @override
  Future<AgingSummary> getPurchaseAging() async {
    final rows = await db
        .customSelect(
          'SELECT purchase_date, due_paise FROM purchases '
          'WHERE due_paise > 0 AND deleted_at IS NULL',
        )
        .get();
    return _computeAging(rows, 'purchase_date');
  }

  @override
  Future<List<PartySummaryRow>> getCustomerSummary({
    required String fromDate,
    required String toDate,
  }) async {
    final rows = await db
        .customSelect(
          'SELECT i.customer_name_snapshot AS name, COUNT(DISTINCT i.id) AS bills, '
          'COALESCE(SUM(i.grand_total_paise), 0) AS total, '
          'COALESCE(SUM(i.due_paise), 0) AS due, '
          'COALESCE((SELECT SUM(ii.taxable_paise - (ii.cost_price_paise * ii.qty_milli) / 1000) '
          'FROM invoice_items ii JOIN invoices i2 ON i2.id = ii.invoice_id '
          'WHERE i2.customer_name_snapshot = i.customer_name_snapshot '
          'AND i2.invoice_date >= ? AND i2.invoice_date <= ? '
          "AND i2.status != 'cancelled' AND i2.deleted_at IS NULL), 0) AS profit "
          'FROM invoices i WHERE i.invoice_date >= ? AND i.invoice_date <= ? '
          "AND i.status != 'cancelled' AND i.deleted_at IS NULL "
          'GROUP BY i.customer_name_snapshot ORDER BY total DESC',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    return rows
        .map(
          (r) => PartySummaryRow(
            partyName: r.read<String>('name'),
            billCount: r.read<int>('bills'),
            totalPaise: r.read<int>('total'),
            duePaise: r.read<int>('due'),
            profitPaise: r.read<int>('profit'),
          ),
        )
        .toList();
  }

  @override
  Future<List<PartySummaryRow>> getSupplierSummary({
    required String fromDate,
    required String toDate,
  }) async {
    final rows = await db
        .customSelect(
          'SELECT supplier_name_snapshot AS name, COUNT(*) AS bills, '
          'COALESCE(SUM(total_paise), 0) AS total, COALESCE(SUM(due_paise), 0) AS due '
          'FROM purchases WHERE purchase_date >= ? AND purchase_date <= ? '
          'AND deleted_at IS NULL GROUP BY supplier_name_snapshot ORDER BY total DESC',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    return rows
        .map(
          (r) => PartySummaryRow(
            partyName: r.read<String>('name').isEmpty
                ? 'Unspecified Supplier'
                : r.read<String>('name'),
            billCount: r.read<int>('bills'),
            totalPaise: r.read<int>('total'),
            duePaise: r.read<int>('due'),
          ),
        )
        .toList();
  }

  @override
  Future<List<StockVelocityRow>> getStockVelocity({int days = 30}) async {
    final cutoffDt = DateTime.now().subtract(Duration(days: days));
    final cutoff =
        '${cutoffDt.year.toString().padLeft(4, '0')}-'
        '${cutoffDt.month.toString().padLeft(2, '0')}-'
        '${cutoffDt.day.toString().padLeft(2, '0')}';
    final rows = await db
        .customSelect(
          'SELECT p.id, p.name, '
          'COALESCE((SELECT SUM(sm.qty_delta_milli) FROM stock_movements sm WHERE sm.product_id = p.id AND sm.deleted_at IS NULL), 0) AS stock_milli, '
          'COALESCE((SELECT SUM(ii.qty_milli) FROM invoice_items ii JOIN invoices i ON i.id = ii.invoice_id '
          'WHERE ii.product_id = p.id AND i.invoice_date >= ? '
          "AND i.status != 'cancelled' AND i.deleted_at IS NULL), 0) AS sold_milli "
          'FROM products p WHERE p.deleted_at IS NULL ORDER BY sold_milli DESC, p.name ASC',
          variables: [Variable.withString(cutoff)],
        )
        .get();
    return rows
        .map(
          (r) => StockVelocityRow(
            productId: r.read<String>('id'),
            productName: r.read<String>('name'),
            stockMilli: r.read<int>('stock_milli'),
            soldMilli: r.read<int>('sold_milli'),
          ),
        )
        .toList();
  }

  @override
  Future<List<StockMovementRow>> listStockMovements({
    String? productId,
    int limit = 100,
  }) async {
    final rows = productId == null
        ? await db
              .customSelect(
                'SELECT sm.created_at, p.name AS product_name, sm.movement_type, '
                'sm.qty_delta_milli, sm.note FROM stock_movements sm '
                'JOIN products p ON p.id = sm.product_id '
                'WHERE sm.deleted_at IS NULL ORDER BY sm.created_at DESC LIMIT ?',
                variables: [Variable.withInt(limit)],
              )
              .get()
        : await db
              .customSelect(
                'SELECT sm.created_at, p.name AS product_name, sm.movement_type, '
                'sm.qty_delta_milli, sm.note FROM stock_movements sm '
                'JOIN products p ON p.id = sm.product_id '
                'WHERE sm.product_id = ? AND sm.deleted_at IS NULL '
                'ORDER BY sm.created_at DESC LIMIT ?',
                variables: [
                  Variable.withString(productId),
                  Variable.withInt(limit),
                ],
              )
              .get();
    return rows
        .map(
          (r) => StockMovementRow(
            date: r.read<String>('created_at').split('T').first,
            productName: r.read<String>('product_name'),
            movementType: r.read<String>('movement_type'),
            qtyDeltaMilli: r.read<int>('qty_delta_milli'),
            note: r.read<String>('note'),
          ),
        )
        .toList();
  }

  @override
  Future<String> exportPurchasesCsv({
    required String fromDate,
    required String toDate,
  }) async {
    final rows = await db
        .customSelect(
          'SELECT purchase_number, purchase_date, supplier_name_snapshot, '
          'supplier_invoice_no, total_paise, paid_paise, due_paise FROM purchases '
          'WHERE purchase_date >= ? AND purchase_date <= ? AND deleted_at IS NULL '
          'ORDER BY purchase_date ASC',
          variables: [
            Variable.withString(fromDate),
            Variable.withString(toDate),
          ],
        )
        .get();
    final csvRows = <List<Object>>[
      [
        'Purchase No',
        'Date',
        'Supplier',
        'Supplier Bill No',
        'Total (INR)',
        'Paid (INR)',
        'Due (INR)',
      ],
      ...rows.map(
        (r) => [
          r.read<String>('purchase_number'),
          r.read<String>('purchase_date'),
          r.read<String>('supplier_name_snapshot'),
          r.read<String>('supplier_invoice_no'),
          formatRupees(r.read<int>('total_paise'), includeSymbol: false),
          formatRupees(r.read<int>('paid_paise'), includeSymbol: false),
          formatRupees(r.read<int>('due_paise'), includeSymbol: false),
        ],
      ),
    ];
    return const CsvEncoder().convert(csvRows);
  }
}
