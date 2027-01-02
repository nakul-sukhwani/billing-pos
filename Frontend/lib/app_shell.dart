/// Adaptive shell: deep forest-teal sidebar on PC (`>=900px`), 5-tab bar on phone.
/// Opens directly onto Dashboard (index 0).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import 'core/i18n/strings.dart';
import 'core/theme/app_theme.dart';
import 'core/update/app_update_service.dart';
import 'features/auth/license_activation_screen.dart';
import 'features/billing/billing_screen.dart';
import 'features/customers/customers_screen.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/invoices/invoices_screen.dart';
import 'features/products/products_screen.dart';
import 'features/reports/reports_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/suppliers/suppliers_screen.dart';
import 'state/app_providers.dart';

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.env, required this.user});

  final AppEnv env;
  final AppUser user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(langProvider);
    final s = S(lang);
    final index = ref.watch(navIndexProvider);
    final shopAsync = ref.watch(shopProvider);
    final shopName = shopAsync.asData?.value.name ?? s.t('app_title');
    final license = ref.watch(licenseStatusProvider).asData?.value;

    final items = <_NavItem>[
      _NavItem(icon: Icons.dashboard_outlined, label: s.t('nav_dashboard')),
      _NavItem(icon: Icons.point_of_sale, label: s.t('nav_billing')),
      _NavItem(icon: Icons.receipt_long, label: s.t('nav_invoices')),
      _NavItem(icon: Icons.inventory_2_outlined, label: s.t('nav_products')),
      _NavItem(icon: Icons.people_outline, label: s.t('nav_customers')),
      _NavItem(
        icon: Icons.local_shipping_outlined,
        label: s.t('nav_suppliers'),
      ),
      _NavItem(icon: Icons.analytics_outlined, label: s.t('nav_reports')),
      _NavItem(icon: Icons.settings_outlined, label: s.t('nav_settings')),
    ];

    final pages = <Widget>[
      DashboardScreen(env: env, user: user),
      BillingScreen(env: env, user: user),
      InvoicesScreen(env: env, user: user),
      ProductsScreen(env: env, user: user),
      CustomersScreen(env: env, user: user),
      SuppliersScreen(env: env, user: user),
      ReportsScreen(env: env, user: user),
      SettingsScreen(env: env, user: user),
    ];

    return _UpdateCheckHost(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 900;
          if (isWide) {
            return Scaffold(
              body: Row(
                children: [
                  Container(
                    width: 228,
                    color: ShopBillColors.sidebar,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.t('app_title'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                shopName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: ShopBillColors.sidebarMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(color: Color(0xFF1F6359), height: 1),
                        const SizedBox(height: 8),
                        Expanded(
                          child: ListView.builder(
                            itemCount: items.length,
                            itemBuilder: (_, i) {
                              final selected = i == index;
                              final item = items[i];
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 2,
                                ),
                                child: Material(
                                  color: selected
                                      ? ShopBillColors.sidebarActive
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  child: ListTile(
                                    dense: true,
                                    minLeadingWidth: 28,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    leading: Icon(
                                      item.icon,
                                      color: selected
                                          ? ShopBillColors.sidebar
                                          : ShopBillColors.sidebarMuted,
                                      size: 20,
                                    ),
                                    title: Text(
                                      item.label,
                                      style: TextStyle(
                                        color: selected
                                            ? ShopBillColors.sidebar
                                            : ShopBillColors.sidebarText,
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        fontSize: 14,
                                      ),
                                    ),
                                    onTap: () => ref
                                        .read(navIndexProvider.notifier)
                                        .select(i),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const Divider(color: Color(0xFF1F6359), height: 1),
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '${user.fullName} (${user.role.name.toUpperCase()})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: ShopBillColors.sidebarMuted,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.white,
                                        backgroundColor:
                                            ShopBillColors.sidebarHover,
                                      ),
                                      onPressed: () => ref
                                          .read(langProvider.notifier)
                                          .toggle(),
                                      child: Text(
                                        lang == AppLang.en ? 'हिंदी' : 'EN',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: const Color(
                                          0xFFFFD8D0,
                                        ),
                                      ),
                                      onPressed: () => ref
                                          .read(currentUserProvider.notifier)
                                          .signOut(),
                                      child: Text(s.t('sign_out')),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        if (env.seriesPendingRegistration)
                          _SeriesPendingBanner(
                            onRegister: () =>
                                ref.read(navIndexProvider.notifier).select(7),
                          ),
                        if (license != null &&
                            license.kind != LicenseStateKind.activePaid)
                          _LicenseBanner(env: env, status: license),
                        Expanded(child: pages[index]),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }

          // Mobile / narrow Android layout (<= 5 bottom nav destinations)
          final mobileNavIndex = index >= 4 ? 4 : index;
          return Scaffold(
            appBar: AppBar(
              title: Text(
                shopName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                TextButton(
                  onPressed: () => ref.read(langProvider.notifier).toggle(),
                  child: Text(lang == AppLang.en ? 'हिंदी' : 'EN'),
                ),
                IconButton(
                  tooltip: s.t('sign_out'),
                  onPressed: () =>
                      ref.read(currentUserProvider.notifier).signOut(),
                  icon: const Icon(Icons.logout),
                ),
              ],
            ),
            body: Column(
              children: [
                if (env.seriesPendingRegistration)
                  _SeriesPendingBanner(
                    onRegister: () =>
                        ref.read(navIndexProvider.notifier).select(7),
                  ),
                if (license != null &&
                    license.kind != LicenseStateKind.activePaid)
                  _LicenseBanner(env: env, status: license),
                Expanded(child: pages[index]),
              ],
            ),
            bottomNavigationBar: Container(
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: ShopBillColors.ledgerBorder),
                ),
              ),
              child: NavigationBar(
                selectedIndex: mobileNavIndex,
                onDestinationSelected: (i) {
                  if (i < 4) {
                    ref.read(navIndexProvider.notifier).select(i);
                    return;
                  }
                  showModalBottomSheet<void>(
                    context: context,
                    builder: (ctx) => SafeArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ListTile(
                            leading: const Icon(Icons.people_outline),
                            title: Text(s.t('nav_customers')),
                            onTap: () {
                              Navigator.pop(ctx);
                              ref.read(navIndexProvider.notifier).select(4);
                            },
                          ),
                          ListTile(
                            leading: const Icon(Icons.local_shipping_outlined),
                            title: Text(s.t('nav_suppliers')),
                            onTap: () {
                              Navigator.pop(ctx);
                              ref.read(navIndexProvider.notifier).select(5);
                            },
                          ),
                          ListTile(
                            leading: const Icon(Icons.analytics_outlined),
                            title: Text(s.t('nav_reports')),
                            onTap: () {
                              Navigator.pop(ctx);
                              ref.read(navIndexProvider.notifier).select(6);
                            },
                          ),
                          ListTile(
                            leading: const Icon(Icons.settings_outlined),
                            title: Text(s.t('nav_settings')),
                            onTap: () {
                              Navigator.pop(ctx);
                              ref.read(navIndexProvider.notifier).select(7);
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                },
                destinations: [
                  NavigationDestination(
                    icon: const Icon(Icons.dashboard_outlined),
                    label: s.t('nav_dashboard'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.point_of_sale),
                    label: s.t('nav_billing'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.receipt_long),
                    label: s.t('nav_invoices'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: s.t('nav_products'),
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.more_horiz),
                    label: 'More',
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _UpdateCheckHost extends StatefulWidget {
  const _UpdateCheckHost({required this.child});
  final Widget child;

  @override
  State<_UpdateCheckHost> createState() => _UpdateCheckHostState();
}

class _UpdateCheckHostState extends State<_UpdateCheckHost> {
  static bool _checkedThisSession = false;

  @override
  void initState() {
    super.initState();
    if (!_checkedThisSession) {
      _checkedThisSession = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkSilently());
    }
  }

  Future<void> _checkSilently() async {
    final info = await AppUpdateService.fetchLatest();
    if (!mounted || info == null || !info.isNewerThan()) return;
    await showAppUpdateDialog(context, info);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _NavItem {
  const _NavItem({required this.icon, required this.label});
  final IconData icon;
  final String label;
}

class _SeriesPendingBanner extends StatelessWidget {
  const _SeriesPendingBanner({required this.onRegister});
  final VoidCallback onRegister;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    color: ShopBillColors.warningBg,
    child: Row(
      children: [
        const Icon(
          Icons.confirmation_number_outlined,
          size: 16,
          color: ShopBillColors.warningInk,
        ),
        const SizedBox(width: 8),
        const Expanded(
          child: Text(
            'Second device: register an unused series code online once before billing.',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: ShopBillColors.warningInk,
            ),
          ),
        ),
        TextButton(onPressed: onRegister, child: const Text('Register Series')),
      ],
    ),
  );
}

class _LicenseBanner extends StatelessWidget {
  const _LicenseBanner({required this.env, required this.status});
  final AppEnv env;
  final LicenseStatus status;

  @override
  Widget build(BuildContext context) {
    final isExpired = !status.canWrite;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: isExpired ? ShopBillColors.dangerBg : ShopBillColors.warningBg,
        border: const Border(
          bottom: BorderSide(color: ShopBillColors.ledgerBorder),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isExpired ? Icons.lock_clock_outlined : Icons.hourglass_bottom,
            size: 16,
            color: isExpired
                ? ShopBillColors.dangerInk
                : ShopBillColors.warningInk,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              status.message,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isExpired
                    ? ShopBillColors.dangerInk
                    : ShopBillColors.warningInk,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: isExpired
                  ? ShopBillColors.dangerInk
                  : ShopBillColors.warningInk,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      LicenseActivationScreen(env: env, allowBack: true),
                ),
              );
            },
            child: Text(isExpired ? 'Activate / Renew' : 'Activate License'),
          ),
        ],
      ),
    );
  }
}
