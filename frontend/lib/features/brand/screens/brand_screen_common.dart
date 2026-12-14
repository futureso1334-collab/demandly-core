import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/connectivity/connectivity_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/money/money.dart';

class BrandScreenFrame extends ConsumerWidget {
  const BrandScreenFrame({super.key, required this.title, required this.child, this.offline = false, this.loading = false, this.error, this.onRetry, this.onRefresh});
  final String title;
  final Widget child;
  final bool offline, loading;
  final String? error;
  final VoidCallback? onRetry;
  final Future<void> Function()? onRefresh;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final connection = ref.watch(isOnlineProvider);
    final showOffline = offline || connection.asData?.value == false;
    return Scaffold(
    appBar: AppBar(title: Text(title)),
    body: RefreshIndicator(onRefresh: onRefresh ?? () async {}, child: ListView(padding: const EdgeInsets.all(16), children: [
      if (showOffline) Card(color: AppColors.sand, child: ListTile(leading: const Icon(Icons.cloud_off), title: Text(s.t('brand.offline.title')), subtitle: Text(s.t('brand.offline.detail')))),
      if (loading) const LinearProgressIndicator(),
      if (error != null) Card(child: ListTile(leading: const Icon(Icons.error_outline, color: AppColors.danger), title: Text(error!), trailing: IconButton(onPressed: onRetry, icon: const Icon(Icons.refresh)))),
      child,
    ])),
  );
  }
}

class BrandMetricCard extends StatelessWidget {
  const BrandMetricCard({super.key, required this.label, required this.value, this.icon = Icons.insights_outlined});
  final String label, value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Row(children: [Icon(icon, color: AppColors.primary, size: 28), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: Theme.of(context).textTheme.bodyMedium), const SizedBox(height: 4), Text(value, style: Theme.of(context).textTheme.headlineSmall)]))])));
}

class BrandSectionTitle extends StatelessWidget {
  const BrandSectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 8), child: Text(text, style: Theme.of(context).textTheme.titleMedium));
}

class BrandEmptyState extends StatelessWidget {
  const BrandEmptyState({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(24), child: Center(child: Column(children: [const Icon(Icons.inbox_outlined, size: 42, color: AppColors.mutedText), const SizedBox(height: 8), Text(text)])));
}

String brandMoney(Object? paise) {
  final value = paise is num ? paise.toInt() : int.tryParse(paise?.toString() ?? '') ?? 0;
  return Money.inr(value).format(alwaysShowDecimals: true);
}
