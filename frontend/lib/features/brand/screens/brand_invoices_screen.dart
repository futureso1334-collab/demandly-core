import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/config/app_config.dart';
import '../../../core/i18n/locale_controller.dart';
import '../data/brand_repository.dart';
import 'brand_screen_common.dart';

class BrandInvoicesScreen extends ConsumerStatefulWidget {
  const BrandInvoicesScreen({super.key});
  @override
  ConsumerState<BrandInvoicesScreen> createState() => _BrandInvoicesScreenState();
}

class _BrandInvoicesScreenState extends ConsumerState<BrandInvoicesScreen> {
  final period = TextEditingController(text: '2026-12');
  final amount = TextEditingController();
  List items = [];
  bool loading = true, saving = false, offline = false;
  String? error;

  Future<void> load() async {
    if (!AppConfig.eInvoicingEnabled) {
      if (mounted) setState(() { loading = false; error = ref.read(stringsProvider).t('brand.invoices.disabled'); });
      return;
    }
    setState(() => loading = true);
    try {
      final r = await BrandRepository(ref).get('/invoices', mock: {
        'items': BrandRepository(ref).store.list('brand_invoices', [
          {'id':'INV-DEMO-01','period':'2026-11','amount_paise':540000,'status':'draft'}
        ])
      });
      items = List.from(r['items'] ?? []); error = null;
    } catch (e) { error = e.toString(); offline = true; }
    if (mounted) setState(() => loading = false);
  }

  Future<void> create() async {
    final value = int.tryParse(amount.text.trim());
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(period.text.trim()) || value == null || value < 1) return;
    setState(() => saving = true);
    try {
      final body = {'period': period.text.trim(), 'amount_paise': value};
      final mock = BrandRepository(ref).store.add('brand_invoices', {...body, 'status':'draft'});
      await BrandRepository(ref).post('/invoices', body, mock: mock);
      amount.clear(); await load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
    finally { if (mounted) setState(() => saving = false); }
  }

  @override void initState() { super.initState(); load(); }
  @override void dispose() { period.dispose(); amount.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    return BrandScreenFrame(title:s.t('brand.nav.invoices'),loading:loading,offline:offline,error:error,onRetry:load,onRefresh:load,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(s.t('brand.invoices.legal_note')),
      BrandSectionTitle(s.t('brand.invoices.create')),
      TextField(controller:period,decoration:InputDecoration(labelText:s.t('brand.invoices.period'))),
      TextField(controller:amount,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:s.t('brand.invoices.amount'))),
      FilledButton(onPressed:saving?null:create,child:Text(saving?s.t('common.saving'):s.t('brand.invoices.create'))),
      BrandSectionTitle(s.t('brand.invoices.list')),
      if(items.isEmpty) BrandEmptyState(text:s.t('brand.empty.invoices')) else ...items.map((e)=>Card(child:ListTile(leading:const Icon(Icons.receipt_long_outlined),title:Text('${e['id']}'),subtitle:Text('${e['period']} · ${brandMoney(e['amount_paise'])}'),trailing:Chip(label:Text('${e['status']}')))))
    ]));
  }
}
