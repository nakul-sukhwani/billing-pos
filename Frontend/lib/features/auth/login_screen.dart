/// Local login & first-run shop admin setup (PBKDF2 + 5-try lockout).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/i18n/strings.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, required this.env});
  final AppEnv env;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _shopCtrl = TextEditingController();
  final _fullNameCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  String _stateCode = '09';
  bool _needsSetup = false;
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _checkSetup();
  }

  Future<void> _checkSetup() async {
    final hasUsers = await widget.env.store.hasAnyUser();
    if (!mounted) return;
    setState(() {
      _needsSetup = !hasUsers;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _shopCtrl.dispose();
    _fullNameCtrl.dispose();
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _error = null;
      _submitting = true;
    });
    try {
      final user = _needsSetup
          ? await widget.env.store.registerInitialAdmin(
              shopName: _shopCtrl.text.trim(),
              username: _usernameCtrl.text.trim(),
              fullName: _fullNameCtrl.text.trim(),
              password: _passwordCtrl.text,
              stateCode: _stateCode,
            )
          : await widget.env.store.login(
              username: _usernameCtrl.text.trim(),
              password: _passwordCtrl.text,
            );
      if (_needsSetup) {
        final code = await widget.env.store.issueAdminRecoveryCode(actor: user);
        if (mounted) {
          await _showRecoveryCodeDialog(
            title: 'Save Your Admin Recovery Code',
            code: code,
            subtitle:
                'Write this down and keep it offline. It lets you reset the '
                'admin password without internet, and will not be shown again.',
          );
        }
      }
      ref.read(dataRevisionProvider.notifier).bump();
      ref.read(currentUserProvider.notifier).setUser(user);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _showRecoveryCodeDialog({
    required String title,
    required String code,
    required String subtitle,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(subtitle, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ShopBillColors.subtleRow,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: ShopBillColors.ledgerBorder),
                ),
                child: SelectableText(
                  code,
                  style: tabularNumberStyle.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: ShopBillColors.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('Recovery code copied.')),
              );
            },
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('I Saved It'),
          ),
        ],
      ),
    );
  }

  Future<void> _openForgotAdminPassword() async {
    final userCtrl = TextEditingController(text: _usernameCtrl.text.trim());
    final codeCtrl = TextEditingController();
    final newPwdCtrl = TextEditingController();
    String? modalErr;
    bool busy = false;

    final newCode = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Reset Admin Password'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: userCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Admin Username',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'One-Time Recovery Code',
                    hintText: 'SBREC-...',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: newPwdCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'New Password (6+ chars)',
                  ),
                ),
                if (modalErr != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    modalErr!,
                    style: const TextStyle(
                      color: ShopBillColors.dangerInk,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      setModal(() {
                        busy = true;
                        modalErr = null;
                      });
                      try {
                        final rotated = await widget.env.store
                            .resetAdminPasswordWithRecoveryCode(
                              username: userCtrl.text.trim(),
                              recoveryCode: codeCtrl.text.trim(),
                              newPassword: newPwdCtrl.text,
                            );
                        if (ctx.mounted) Navigator.pop(ctx, rotated);
                      } catch (e) {
                        setModal(() {
                          busy = false;
                          modalErr = e.toString();
                        });
                      }
                    },
              child: Text(busy ? '...' : 'Reset Password'),
            ),
          ],
        ),
      ),
    );
    userCtrl.dispose();
    codeCtrl.dispose();
    newPwdCtrl.dispose();

    if (newCode != null && mounted) {
      await _showRecoveryCodeDialog(
        title: 'Password Reset — Save New Recovery Code',
        code: newCode,
        subtitle:
            'Your old recovery code has been invalidated. Write down this '
            'new code and sign in with your new password.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(langProvider);
    final s = S(lang);

    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          s.t('app_title'),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: ShopBillColors.primary,
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              ref.read(langProvider.notifier).toggle(),
                          child: Text(lang == AppLang.en ? 'हिंदी' : 'English'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _needsSetup ? s.t('setup_title') : s.t('login_title'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Offline encrypted billing ledger (SQLite3MultipleCiphers)',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 20),
                    if (_needsSetup) ...[
                      TextField(
                        controller: _shopCtrl,
                        decoration: InputDecoration(
                          labelText: s.t('shop_name'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _fullNameCtrl,
                        decoration: InputDecoration(
                          labelText: s.t('full_name'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _stateCode,
                        decoration: InputDecoration(labelText: s.t('state')),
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
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      controller: _usernameCtrl,
                      decoration: InputDecoration(labelText: s.t('username')),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passwordCtrl,
                      obscureText: true,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(labelText: s.t('password')),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: ShopBillColors.dangerBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: ShopBillColors.dangerInk.withValues(
                              alpha: 0.3,
                            ),
                          ),
                        ),
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            color: ShopBillColors.dangerInk,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _submitting ? null : _submit,
                      child: Text(
                        _submitting
                            ? '...'
                            : (_needsSetup ? s.t('start_app') : s.t('sign_in')),
                      ),
                    ),
                    if (!_needsSetup) ...[
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _submitting
                            ? null
                            : _openForgotAdminPassword,
                        child: const Text('Forgot Admin Password?'),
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
