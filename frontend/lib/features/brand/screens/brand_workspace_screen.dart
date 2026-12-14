import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/config/app_config.dart';
import '../../../features/auth/state/auth_controller.dart';
import '../../roles/screens/role_portal.dart';
import '../../agents/agent_center_screen.dart';
import 'brand_dashboard_screen.dart';
import 'brand_catalog_screen.dart';
import 'brand_batches_screen.dart';
import 'brand_launches_screen.dart';
import 'brand_wallet_screen.dart';
import 'brand_payouts_screen.dart';
import 'brand_api_keys_screen.dart';

class BrandWorkspaceScreen extends ConsumerWidget {
  const BrandWorkspaceScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!AppConfig.brandScreensEnabled) return const RolePortalScreen(role: 'brand');
    final s = ref.watch(stringsProvider);
    final modules = <(String, IconData, Widget)>[
      ('dashboard', Icons.dashboard_outlined, const BrandDashboardScreen()),
      ('catalog', Icons.category_outlined, const BrandCatalogScreen()),
      ('batches', Icons.qr_code_2, const BrandBatchesScreen()),
      ('launches', Icons.rocket_launch_outlined, const BrandLaunchesScreen()),
      ('wallet', Icons.account_balance_wallet_outlined, const BrandWalletScreen()),
      ('payouts', Icons.payments_outlined, const BrandPayoutsScreen()),
      ('api_keys', Icons.key_outlined, const BrandApiKeysScreen()),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(s.t('portal.role.brand')), actions: [
        IconButton(tooltip:s.t('common.change_language'),icon:const Icon(Icons.language),onPressed:()=>context.go('/language?change=1')),
        IconButton(tooltip:s.t('common.sign_out'),icon:const Icon(Icons.logout),onPressed:()=>ref.read(authControllerProvider.notifier).signOut()),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Stock moves where demand lives.', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        Card(child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.auto_awesome)),
          title: const Text('AI Agents'),
          subtitle: const Text('Sales insights, stock advice and business reports from live records.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AgentCenterScreen())),
        )),
        for (final module in modules)
          Card(child: ListTile(
            leading: CircleAvatar(child: Icon(module.$2)),
            title: Text(s.t('brand.nav.${module.$1}')),
            subtitle: Text(s.t('brand.nav.open')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => module.$3)),
          )),
        const SizedBox(height: 12),
        Text(s.t('portal.common_tools'), style: Theme.of(context).textTheme.titleMedium),
        for (final module in commonModules) Card(child: ListTile(leading:Icon(module.icon),title:Text(s.t('portal.${module.id}')),onTap:()=>Navigator.of(context).push(MaterialPageRoute(builder:(_)=>RoleFeatureScreen(role:'brand',module:module))))),
      ]),
    );
  }
}
