/// Entry point for ShopBill (Windows `.exe`, Linux, Android).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_shell.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/login_screen.dart';
import 'state/app_providers.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: ShopBillApp()));
}

class ShopBillApp extends ConsumerWidget {
  const ShopBillApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final envAsync = ref.watch(appEnvProvider);
    final currentUser = ref.watch(currentUserProvider);

    return MaterialApp(
      title: 'ShopBill',
      debugShowCheckedModeBanner: false,
      theme: buildShopBillTheme(),
      home: envAsync.when(
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (err, _) => Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Could not open local encrypted database:\n$err',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
        data: (env) => currentUser == null
            ? LoginScreen(env: env)
            : AppShell(env: env, user: currentUser),
      ),
    );
  }
}
