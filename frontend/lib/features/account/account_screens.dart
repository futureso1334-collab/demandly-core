import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n/locale_controller.dart';
import '../auth/state/auth_controller.dart';

String _plain(Object? v) => v == null ? '' : v.toString().split('.').last;

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final u = ref.watch(authControllerProvider).user;
    final rows = <(String, String)>[
      (s.t('account.name'), u?.name ?? ''),
      (s.t('account.phone'), u?.phone ?? ''),
      (s.t('account.email'), u?.email ?? ''),
      (s.t('account.role'), _plain(u?.role)),
      (s.t('account.status'), _plain(u?.status)),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(s.t('portal.profile'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        for (final r in rows)
          Card(child: ListTile(title: Text(r.$1), subtitle: Text(r.$2))),
      ]),
    );
  }
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final current = ref.watch(localeControllerProvider).code;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('portal.settings'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(s.t('account.language'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final c in ['te', 'hi', 'en'])
          Card(
            child: ListTile(
              title: Text(s.t('language.name.$c')),
              trailing: c == current ? const Icon(Icons.check_circle) : null,
              onTap: () => ref.read(localeControllerProvider.notifier).select(c),
            ),
          ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          icon: const Icon(Icons.logout),
          label: Text(s.t('common.sign_out')),
          onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
        ),
      ]),
    );
  }
}
