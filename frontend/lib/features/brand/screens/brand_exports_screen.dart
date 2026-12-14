import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/i18n/locale_controller.dart';
import '../data/brand_repository.dart';
import '../data/csv.dart';
import 'brand_screen_common.dart';

class BrandExportsScreen extends ConsumerStatefulWidget {
  const BrandExportsScreen({super.key});
  @override
  ConsumerState<BrandExportsScreen> createState() => _State();
}

class _State extends ConsumerState<BrandExportsScreen> {
  String kind = 'sell_through';
  String? csv, error;
  bool loading = false;

  Future<void> generate() async {
    setState(() {
      loading = true;
      csv = null;
      error = null;
    });
    try {
      final repo = BrandRepository(ref);
      final rows = <Map<String, dynamic>>[];
      String? cursor;
      do {
        final data = await repo.get(
          kind == 'payouts' ? '/wallet' : '/brand/dashboard',
          query: cursor == null ? null : {'cursor': cursor},
          mock: const {},
        );
        final list = switch (kind) {
          'payouts' => data['entries'] ?? data['items'],
          'stock' => data['by_pincode'],
          _ => data['by_product'],
        };
        rows.addAll([
          for (final e in (list as List? ?? const []))
            Map<String, dynamic>.from(e as Map),
        ]);
        cursor = data['next_cursor'] as String?;
      } while (cursor != null && cursor.isNotEmpty);
      if (rows.isNotEmpty) csv = toCsv(rows);
    } catch (e) {
      error = e.toString();
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    return BrandScreenFrame(
      title: s.t('brand.nav.exports'),
      loading: loading,
      error: error,
      onRetry: generate,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BrandSectionTitle(s.t('brand.exports.create')),
          DropdownButtonFormField<String>(
            value: kind,
            decoration: InputDecoration(labelText: s.t('brand.exports.type')),
            items: [
              for (final v in ['sell_through', 'stock', 'payouts'])
                DropdownMenuItem(value: v, child: Text(s.t('brand.exports.$v'))),
            ],
            onChanged: loading
                ? null
                : (v) => setState(() {
                      kind = v ?? kind;
                      csv = null;
                    }),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: loading ? null : generate,
            child: Text(s.t('brand.exports.generate')),
          ),
          if (csv != null)
            Card(
              child: ListTile(
                title: Text(s.t('brand.exports.csv_ready')),
                subtitle: Text(csv!, maxLines: 6, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: const Icon(Icons.copy),
                  onPressed: () => Clipboard.setData(ClipboardData(text: csv!)),
                ),
              ),
            )
          else if (!loading && error == null)
            BrandEmptyState(text: s.t('brand.empty.exports')),
        ],
      ),
    );
  }
}
