import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/i18n/locale_controller.dart';
import '../data/brand_repository.dart';
import 'brand_screen_common.dart';

class BrandApiKeysScreen extends ConsumerStatefulWidget {
  const BrandApiKeysScreen({super.key});
  @override
  ConsumerState<BrandApiKeysScreen> createState() => _BrandApiKeysScreenState();
}

class _BrandApiKeysScreenState extends ConsumerState<BrandApiKeysScreen> {
  List<Map<String, dynamic>> items = [];
  bool loading = true, saving = false, offline = false;
  String? error, oneTimeSecret;

  Future<void> load() async {
    setState(() => loading = true);
    offline = false;
    try {
      final result = await BrandRepository(ref).get('/api-keys');
      items = List<Map<String, dynamic>>.from(result['items'] ?? const []);
      error = null;
    } catch (e) {
      error = e.toString();
      offline = true;
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> create() async {
    setState(() => saving = true);
    try {
      final result = await BrandRepository(ref).post('/api-keys', {
        'scopes': ['read'],
      });
      final key = result['api_key']?.toString();
      if (key == null || key.isEmpty) {
        throw StateError('The API did not return the one-time key.');
      }
      oneTimeSecret = key;
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> revoke(Map<String, dynamic> item) async {
    final id = item['id']?.toString();
    if (id == null || id.isEmpty) return;
    try {
      await BrandRepository(ref).delete('/api-keys/$id');
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  @override
  void initState() { super.initState(); load(); }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    return BrandScreenFrame(
      title: s.t('brand.nav.api_keys'),
      loading: loading,
      offline: offline,
      error: error,
      onRetry: load,
      onRefresh: load,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BrandSectionTitle(s.t('brand.keys.create')),
          FilledButton(
            onPressed: saving ? null : create,
            child: Text(saving ? s.t('common.saving') : s.t('brand.keys.create')),
          ),
          if (oneTimeSecret != null)
            Card(
              child: ListTile(
                title: Text(s.t('brand.keys.one_time')),
                subtitle: SelectableText(oneTimeSecret!),
                trailing: IconButton(
                  icon: const Icon(Icons.copy),
                  onPressed: () => Clipboard.setData(ClipboardData(text: oneTimeSecret!)),
                ),
              ),
            ),
          BrandSectionTitle(s.t('brand.keys.list')),
          if (items.isEmpty)
            BrandEmptyState(text: s.t('brand.empty.keys'))
          else
            ...items.map((item) {
              final revoked = item['revoked_at'] != null;
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.key_outlined),
                  title: Text(item['key_prefix']?.toString() ?? 'API key'),
                  subtitle: Text((item['scopes'] as List? ?? const []).join(', ')),
                  trailing: TextButton(
                    onPressed: revoked ? null : () => revoke(item),
                    child: Text(revoked ? s.t('brand.keys.revoked') : s.t('brand.keys.revoke')),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}
