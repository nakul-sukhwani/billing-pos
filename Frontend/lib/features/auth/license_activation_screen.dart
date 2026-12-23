/// License activation screen: free Supabase Email OTP + License Key + Device Transfer.
/// Shown when upgrading from the 7-day trial, renewing, or moving to a new device.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/theme/app_theme.dart';
import '../../platform/secure_key_store.dart';
import '../../state/app_providers.dart';

class LicenseActivationScreen extends ConsumerStatefulWidget {
  const LicenseActivationScreen({
    super.key,
    required this.env,
    this.onCompleted,
    this.allowBack = false,
  });

  final AppEnv env;
  final VoidCallback? onCompleted;
  final bool allowBack;

  @override
  ConsumerState<LicenseActivationScreen> createState() =>
      _LicenseActivationScreenState();
}

class _LicenseActivationScreenState
    extends ConsumerState<LicenseActivationScreen> {
  final _keyStore = SecureKeyStore();
  final _serialKeyCtrl = TextEditingController();
  final _activationKeyCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();
  final _licenseKeyCtrl = TextEditingController();
  final _anonKeyCtrl = TextEditingController();

  bool _useKeyPair = true;
  SupabaseSession? _session;
  List<LicenseDeviceInfo> _limitDevices = const [];
  bool _otpSent = false;
  bool _busy = false;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDefaults();
  }

  @override
  void dispose() {
    _serialKeyCtrl.dispose();
    _activationKeyCtrl.dispose();
    _emailCtrl.dispose();
    _otpCtrl.dispose();
    _licenseKeyCtrl.dispose();
    _anonKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDefaults() async {
    final savedAnon = await widget.env.store.getSetting('supabase_anon_key');
    final savedEmail = await widget.env.store.getSetting('supabase_email');
    final session = await _keyStore.readSupabaseSession();
    if (!mounted) return;
    setState(() {
      _anonKeyCtrl.text = kDefaultSupabaseAnonKey.isNotEmpty
          ? kDefaultSupabaseAnonKey
          : (savedAnon ?? '');
      _emailCtrl.text = savedEmail ?? (session?.email ?? '');
      _session = session;
    });
  }

  String _anonKey() => kDefaultSupabaseAnonKey.isNotEmpty
      ? kDefaultSupabaseAnonKey
      : _anonKeyCtrl.text.trim();

  String _platformName() {
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    return 'linux';
  }

  Future<String> _projectUrl() async {
    final saved = await widget.env.store.getSetting('supabase_url');
    return (saved != null && saved.trim().isNotEmpty)
        ? saved.trim()
        : kDefaultSupabaseUrl;
  }

  Future<void> _activateWithKeyPair() async {
    final anon = _anonKey();
    final serial = _serialKeyCtrl.text.trim().toUpperCase();
    final activation = _activationKeyCtrl.text.trim().toUpperCase();
    if (anon.isEmpty) {
      setState(() => _error = 'Enter your Supabase Anon Public Key.');
      return;
    }
    if (serial.isEmpty || activation.isEmpty) {
      setState(() => _error = 'Enter both Serial Key and Activation Key.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
      _limitDevices = const [];
    });
    final svc = LicenseService(projectUrl: await _projectUrl(), anonKey: anon);
    try {
      final result = await svc.activateWithKeys(
        serialKey: serial,
        activationKey: activation,
        deviceId: widget.env.deviceId,
        platform: _platformName(),
        deviceLabel: Platform.localHostname,
      );
      final token = result.token;
      final now = DateTime.now().toUtc();
      final verified = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: widget.env.deviceId,
        nowUtc: now,
      );
      if (!verified.canWrite) {
        if (mounted) setState(() => _error = verified.message);
        return;
      }
      if (kDefaultSupabaseAnonKey.isEmpty) {
        await widget.env.store.setSetting('supabase_anon_key', anon);
      }
      await _keyStore.saveLicenseToken(token);
      await _keyStore.writeLastSeenUtc(now);
      ref.invalidate(licenseStatusProvider);

      var appliedProfile = false;
      final profile = result.companyProfile;
      if (profile != null) {
        final actor = ref.read(currentUserProvider);
        if (actor != null && actor.role == UserRole.admin) {
          final current = await widget.env.store.getShop();
          await widget.env.store.updateShop(
            actor: actor,
            shop: current.copyWith(
              name: profile.name.isNotEmpty ? profile.name : null,
              ownerName: profile.ownerName.isNotEmpty
                  ? profile.ownerName
                  : null,
              phone: profile.phone.isNotEmpty ? profile.phone : null,
              email: profile.email.isNotEmpty ? profile.email : null,
              address: profile.address.isNotEmpty ? profile.address : null,
              stateCode: profile.stateCode.isNotEmpty
                  ? profile.stateCode
                  : null,
              gstin: profile.gstin.isNotEmpty ? profile.gstin : null,
            ),
          );
          ref.read(dataRevisionProvider.notifier).bump();
          appliedProfile = true;
        }
      }

      if (!mounted) return;
      final note = appliedProfile
          ? ' Company settings applied.'
          : (profile != null
                ? ' Sign in as Admin to apply company settings.'
                : '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('License activated: ${token.payload.plan.label}.$note'),
        ),
      );
      if (widget.onCompleted != null) {
        widget.onCompleted!();
      } else if (Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      svc.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendOtp() async {
    final anon = _anonKey();
    final email = _emailCtrl.text.trim();
    if (anon.isEmpty || email.isEmpty) {
      setState(() => _error = 'Enter your Supabase Anon Key and Email.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    final svc = LicenseService(projectUrl: await _projectUrl(), anonKey: anon);
    try {
      await svc.sendEmailOtp(email: email);
      await widget.env.store.setSetting('supabase_anon_key', anon);
      await widget.env.store.setSetting('supabase_email', email);
      if (!mounted) return;
      setState(() {
        _otpSent = true;
        _status = '6-digit code sent to $email. Check your inbox.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      svc.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyOtp() async {
    final svc = LicenseService(
      projectUrl: await _projectUrl(),
      anonKey: _anonKey(),
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = await svc.verifyEmailOtp(
        email: _emailCtrl.text.trim(),
        otpCode: _otpCtrl.text.trim(),
      );
      await _keyStore.saveSupabaseSession(session);
      if (!mounted) return;
      setState(() {
        _session = session;
        _status = 'Email verified: ${session.email}';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      svc.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeEmail() async {
    await _keyStore.clearSupabaseSession();
    if (!mounted) return;
    setState(() {
      _session = null;
      _otpSent = false;
      _otpCtrl.clear();
      _limitDevices = const [];
      _status = null;
      _error = null;
    });
  }

  Future<void> _activate({String? transferFromDeviceId}) async {
    final session = _session;
    final key = _licenseKeyCtrl.text.trim().toUpperCase();
    if (session == null) {
      setState(() => _error = 'Verify your email first.');
      return;
    }
    if (key.isEmpty) {
      setState(() => _error = 'Enter your License Key (e.g. SB-XXXX-XXXX).');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _limitDevices = const [];
    });
    final svc = LicenseService(
      projectUrl: await _projectUrl(),
      anonKey: _anonKey(),
    );
    try {
      final token = transferFromDeviceId == null
          ? await svc.activateLicense(
              session: session,
              licenseKey: key,
              deviceId: widget.env.deviceId,
              platform: _platformName(),
              deviceLabel: Platform.localHostname,
            )
          : await svc.transferLicense(
              session: session,
              licenseKey: key,
              oldDeviceId: transferFromDeviceId,
              newDeviceId: widget.env.deviceId,
              platform: _platformName(),
              deviceLabel: Platform.localHostname,
            );
      await _keyStore.saveLicenseToken(token);
      await _keyStore.writeLastSeenUtc(DateTime.now().toUtc());
      ref.invalidate(licenseStatusProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('License activated: ${token.payload.plan.label}'),
        ),
      );
      if (widget.onCompleted != null) {
        widget.onCompleted!();
      } else if (Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    } on DeviceLimitException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _limitDevices = e.existingDevices;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      svc.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.allowBack
          ? AppBar(title: const Text('Activate / Transfer License'))
          : null,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'ShopBill License Activation',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: ShopBillColors.sidebar,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Device ID: ${widget.env.deviceId}  ·  Internet needed once; daily billing stays offline.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: ShopBillColors.muted,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment<bool>(
                          value: true,
                          label: Text('Serial + Activation Key'),
                          icon: Icon(Icons.key, size: 16),
                        ),
                        ButtonSegment<bool>(
                          value: false,
                          label: Text('Email OTP'),
                          icon: Icon(Icons.email_outlined, size: 16),
                        ),
                      ],
                      selected: {_useKeyPair},
                      onSelectionChanged: _busy
                          ? null
                          : (s) => setState(() {
                              _useKeyPair = s.first;
                              _error = null;
                              _status = null;
                            }),
                    ),
                    const SizedBox(height: 16),
                    if (_useKeyPair) ...[
                      if (kDefaultSupabaseAnonKey.isEmpty) ...[
                        TextField(
                          controller: _anonKeyCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Supabase Anon Public Key',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        controller: _serialKeyCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Serial Key',
                          hintText: 'SB-SER-XXXX-XXXX',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _activationKeyCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Activation Key',
                          hintText: 'SB-ACT-XXXX-XXXX',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _busy ? null : _activateWithKeyPair,
                        style: FilledButton.styleFrom(
                          backgroundColor: ShopBillColors.sidebar,
                        ),
                        icon: const Icon(Icons.verified_outlined, size: 18),
                        label: Text(
                          _busy
                              ? 'Verifying...'
                              : 'Verify & Activate Permanently',
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Both keys are verified once and pre-fill your company settings (editable in Settings). Daily billing stays 100% offline.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ShopBillColors.muted,
                        ),
                      ),
                    ] else if (_session == null) ...[
                      if (kDefaultSupabaseAnonKey.isEmpty) ...[
                        TextField(
                          controller: _anonKeyCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Supabase Anon Public Key',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        controller: _emailCtrl,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          labelText: 'Owner Email',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (!_otpSent)
                        FilledButton(
                          onPressed: _busy ? null : _sendOtp,
                          style: FilledButton.styleFrom(
                            backgroundColor: ShopBillColors.sidebar,
                          ),
                          child: Text(_busy ? 'Sending...' : 'Send Email OTP'),
                        )
                      else ...[
                        TextField(
                          controller: _otpCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: '6-digit Email OTP',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            TextButton(
                              onPressed: _busy ? null : _sendOtp,
                              child: const Text('Resend'),
                            ),
                            const Spacer(),
                            FilledButton(
                              onPressed: _busy ? null : _verifyOtp,
                              style: FilledButton.styleFrom(
                                backgroundColor: ShopBillColors.sidebar,
                              ),
                              child: Text(
                                _busy ? 'Verifying...' : 'Verify OTP',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: ShopBillColors.subtleRow,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: ShopBillColors.ledgerBorder,
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.verified_user_outlined,
                              size: 18,
                              color: ShopBillColors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _session!.email,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _busy ? null : _changeEmail,
                              child: const Text('Change'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _licenseKeyCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'License Key',
                          hintText: 'SB-XXXX-XXXX',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _activate(),
                        style: FilledButton.styleFrom(
                          backgroundColor: ShopBillColors.sidebar,
                        ),
                        icon: const Icon(Icons.key, size: 18),
                        label: Text(
                          _busy ? 'Activating...' : 'Activate This Device',
                        ),
                      ),
                    ],
                    if (_limitDevices.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Move license from an existing device (max 2 transfers / 30 days):',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final d in _limitDevices)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${d.platform.toUpperCase()} · ${d.deviceLabel.isEmpty ? d.deviceId : d.deviceLabel}',
                          ),
                          subtitle: Text(d.deviceId),
                          trailing: OutlinedButton(
                            onPressed: _busy
                                ? null
                                : () => _activate(
                                    transferFromDeviceId: d.deviceId,
                                  ),
                            child: const Text('Move Here'),
                          ),
                        ),
                    ],
                    if (_status != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _status!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: ShopBillColors.primary,
                        ),
                      ),
                    ],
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
          ),
        ),
      ),
    );
  }
}
