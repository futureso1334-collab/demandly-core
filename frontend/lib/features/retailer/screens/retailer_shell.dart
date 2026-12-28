import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/money/money.dart';
import 'package:uuid/uuid.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/connectivity/connectivity_provider.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/offline_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../data/retailer_providers.dart';
import 'retailer_more_screen.dart';
import 'retailer_orders_screen.dart';

class RetailerShell extends ConsumerStatefulWidget {
  const RetailerShell({super.key});
  @override
  ConsumerState<RetailerShell> createState() => _RetailerShellState();
}

class _RetailerShellState extends ConsumerState<RetailerShell> {
  int tab = 0;
  bool _syncing = false;
  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<bool>>(isOnlineProvider, (previous, next) {
      final cameOnline = next.asData?.value == true && previous?.asData?.value != true;
      if (cameOnline && !_syncing) {
        _syncing = true;
        ref.read(offlineSaleQueueProvider).sync().whenComplete(() { _syncing = false; });
      }
    });
    final s = ref.watch(stringsProvider);
    final labels = ['retailer.home','retailer.orders','retailer.stock','retailer.scan','retailer.wallet','retailer.support'];
    final icons = [Icons.home_outlined,Icons.receipt_long_outlined,Icons.inventory_2_outlined,Icons.qr_code_scanner,Icons.account_balance_wallet_outlined,Icons.support_agent];
    return Scaffold(
      appBar: AppBar(title: const Text('Demandly'), actions: [IconButton(icon: const Icon(Icons.language), onPressed: () => context.go('/language?change=1'))]),
      body: OfflineBanner(child: IndexedStack(index: tab, children: const [RetailerHome(), RetailerOrdersScreen(), RetailerStock(), RetailerScan(), RetailerWallet(), RetailerSupport()])),
      bottomNavigationBar: NavigationBar(selectedIndex: tab, onDestinationSelected: (v) => setState(() => tab=v), destinations: [for (var i=0;i<labels.length;i++) NavigationDestination(icon: Icon(icons[i]), label: s.t(labels[i]))]),
    );
  }
}

class RetailerHome extends ConsumerStatefulWidget { const RetailerHome({super.key}); @override ConsumerState<RetailerHome> createState()=>_RetailerHomeState(); }
class _RetailerHomeState extends ConsumerState<RetailerHome> {
  Map<String,dynamic>? data; bool loading=true; String? error;
  @override void initState(){super.initState(); _load();}
  Future<void> _load() async { setState(() { loading=true; error=null; }); try { final d=await ref.read(apiClientProvider).get('/home'); if(mounted)setState(()=>data=d); } catch(e){if(mounted)setState(()=>error=e is ApiException?e.code:'UNKNOWN');} finally{if(mounted)setState(()=>loading=false);} }
  @override Widget build(BuildContext context){final s=ref.watch(stringsProvider); if(loading&&data==null)return const LoadingView(); if(error!=null&&data==null)return ErrorView(error:ApiException(error!,s.t('error.$error')),onRetry:_load); final d=data??{}; final sales=(d['today_sales_paise'] as num?)?.toInt()??0; final balance=(d['balance_paise'] as num?)?.toInt()??0; final alerts=(d['alerts'] as List?)??[]; return RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(16),children:[Text(s.t('retailer.today_sales'),style:Theme.of(context).textTheme.titleMedium),const SizedBox(height:8),_MetricCard(value:Money.inr(sales).format(),icon:Icons.point_of_sale),const SizedBox(height:16),Text(s.t('retailer.balance'),style:Theme.of(context).textTheme.titleMedium),const SizedBox(height:8),_MetricCard(value:Money.inr(balance).format(),icon:Icons.account_balance_wallet),const SizedBox(height:20),Text(s.t('retailer.alerts'),style:Theme.of(context).textTheme.titleLarge),const SizedBox(height:8),if(alerts.isEmpty) const Text('—') else ...alerts.map((a)=>Card(child:ListTile(leading:const Icon(Icons.notifications_active_outlined,color:AppColors.warning),title:Text((a as Map)['kind'].toString().replaceAll('_',' ')),subtitle:Text(a.toString())))),const SizedBox(height:16),OutlinedButton.icon(onPressed:_load,icon:const Icon(Icons.refresh),label:Text(s.t('retailer.refresh')))]));}
}

class RetailerScan extends ConsumerStatefulWidget {
  const RetailerScan({super.key});
  @override ConsumerState<RetailerScan> createState() => _RetailerScanState();
}

class _RetailerScanState extends ConsumerState<RetailerScan> {
  final qr = TextEditingController();
  final price = TextEditingController();
  bool busy = false;
  String? error;
  Map<String, dynamic>? unit;
  @override void dispose() { qr.dispose(); price.dispose(); super.dispose(); }

  Future<void> _camera() async {
    final value = await showModalBottomSheet<String>(
      context: context, isScrollControlled: true,
      builder: (ctx) => SizedBox(height: MediaQuery.of(ctx).size.height * .72,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(16), child: Text(ref.read(stringsProvider).t('retailer.camera_title'), style: Theme.of(ctx).textTheme.titleLarge)),
          Expanded(child: MobileScanner(onDetect: (capture) {
            final code = capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
            if (code != null && code.isNotEmpty) Navigator.pop(ctx, code);
          })),
          Padding(padding: const EdgeInsets.all(16), child: TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ref.read(stringsProvider).t('common.back')))),
        ])),
    );
    if (value != null && mounted) { qr.text = value; await _lookupUnit(); }
  }

  Future<void> _lookupUnit() async {
    final code = qr.text.trim();
    if (code.isEmpty) return;
    setState(() { busy = true; error = null; unit = null; });
    try {
      final result = await ref.read(apiClientProvider).get('/units/${Uri.encodeComponent(code)}');
      final product = result['product'] is Map ? Map<String,dynamic>.from(result['product']) : <String,dynamic>{};
      if (result['status'] != 'at_retailer') {
        throw ApiException('NOT_IN_YOUR_STOCK', ref.read(stringsProvider).t('retailer.unit_not_sellable'));
      }
      unit = result;
      final mrp = (product['mrp_paise'] as num?)?.toInt();
      if (mrp != null && mrp > 0) price.text = Money.inr(mrp).format().replaceAll('₹', '').replaceAll(',', '');
    } catch (e) {
      error = e is ApiException ? (e.code == 'NETWORK' ? ref.read(stringsProvider).t('retailer.offline_lookup') : errorMessage(ref.read(stringsProvider), e)) : e.toString();
    } finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> _save() async {
    final amount = Money.tryParse(price.text.trim());
    if (qr.text.trim().isEmpty || amount == null || amount.minorUnits < 1) {
      setState(() => error = ref.read(stringsProvider).t('retailer.scan_error')); return;
    }
    if (unit == null) {
      await _lookupUnit();
      final offlineAllowed = error == ref.read(stringsProvider).t('retailer.offline_lookup');
      if (unit == null && !offlineAllowed) return;
    }
    setState(() { busy = true; error = null; });
    try {
      final queue = ref.read(offlineSaleQueueProvider);
      await queue.enqueue(qrCode: qr.text, pricePaise: amount.minorUnits);
      await queue.sync();
      if (mounted) {
        final latest = queue.all.last;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(latest['status'] == 'rejected'
          ? '${ref.read(stringsProvider).t('retailer.rejected')}: ${latest['error']}'
          : ref.read(stringsProvider).t('retailer.offline_saved'))));
        qr.clear(); price.clear(); setState(() => unit = null);
      }
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
    finally { if (mounted) setState(() => busy = false); }
  }

  @override Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider); final queue = ref.watch(offlineSaleQueueProvider); final entries = queue.all;
    final pending = entries.where((e) => e['status'] == 'pending').length;
    final rejected = entries.where((e) => e['status'] == 'rejected').length;
    final product = unit?['product'] is Map ? unit!['product'] as Map : const {};
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(s.t('retailer.scan_title'), style: Theme.of(context).textTheme.headlineSmall), const SizedBox(height: 16),
      SizedBox(height: 54, child: FilledButton.icon(onPressed: busy ? null : _camera, icon: const Icon(Icons.qr_code_scanner), label: Text(s.t('retailer.open_camera')))),
      const SizedBox(height: 14), TextField(controller: qr, onSubmitted: (_) => _lookupUnit(), decoration: InputDecoration(labelText: s.t('retailer.manual_qr'), prefixIcon: const Icon(Icons.keyboard))),
      const SizedBox(height: 8), OutlinedButton.icon(onPressed: busy ? null : _lookupUnit, icon: const Icon(Icons.search), label: Text(s.t('retailer.check_unit'))),
      if (busy) const LinearProgressIndicator(),
      if (unit != null) Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.t('retailer.price_confirmation'), style: Theme.of(context).textTheme.titleMedium),
        Text('${product['name'] ?? '—'} · ${s.t('retailer.mrp')}: ${Money.inr((product['mrp_paise'] as num?)?.toInt() ?? 0).format()}'),
        Text('${s.t('retailer.batch')}: ${unit!['batch_no'] ?? '—'}  ·  ${s.t('retailer.expiry')}: ${unit!['expiry_date'] ?? '—'}'),
      ]))),
      const SizedBox(height: 12), TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: s.t('retailer.confirm_sale_price'), prefixIcon: const Icon(Icons.currency_rupee))),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error!, style: const TextStyle(color: AppColors.danger))),
      const SizedBox(height: 18), SizedBox(height: 54, child: FilledButton(onPressed: busy ? null : _save, child: busy ? const CircularProgressIndicator() : Text(s.t('retailer.confirm_sale')))),
      const SizedBox(height: 22), Text('${s.t('retailer.pending')}: $pending'), Text('${s.t('retailer.rejected')}: $rejected'),
      OutlinedButton.icon(onPressed: busy ? null : () async { await queue.sync(); if (mounted) setState(() {}); }, icon: const Icon(Icons.sync), label: Text(s.t('retailer.retry'))),
      ...entries.asMap().entries.where((e) => e.value['status'] == 'pending' || e.value['status'] == 'rejected').map((wrapped) { final e = wrapped.value; final rejectedSale = e['status'] == 'rejected'; return Card(child: ListTile(leading: Icon(rejectedSale ? Icons.error_outline : Icons.cloud_upload_outlined, color: rejectedSale ? AppColors.danger : AppColors.warning), title: Text((e['payload'] as Map)['qr_code'].toString()), subtitle: Text('${s.t('retailer.sale_${e['status']}')} · ${e['error'] == null ? '' : s.t('error.${e['error']}')}'), trailing: rejectedSale ? IconButton(tooltip: s.t('retailer.correct_sale'), icon: const Icon(Icons.edit), onPressed: () async { final controller = TextEditingController(text: (((e['payload'] as Map)['price_paise'] as num) / 100).toStringAsFixed(2)); final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(title: Text(s.t('retailer.correct_sale')), content: TextField(controller: controller, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: s.t('retailer.confirm_sale_price'))), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.t('common.back'))), FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text(s.t('common.continue')))])); if (value != null) { final parsed = Money.tryParse(value); if (parsed != null && parsed.minorUnits > 0) { await queue.createCorrectedSale(rejectedIndex: wrapped.key, pricePaise: parsed.minorUnits); await queue.sync(); if (mounted) setState(() {}); } } controller.dispose(); }) : null)); }),
    ]);
  }
}

class RetailerStock extends ConsumerStatefulWidget{const RetailerStock({super.key});@override ConsumerState<RetailerStock> createState()=>_RetailerStockState();}
class _RetailerStockState extends ConsumerState<RetailerStock> {
  bool loading=true, receiving=false, loadingMore=false; String? error, cursor; List items=[];
  String? _receiveActionId; List<String> _receiveCodes=[];
  @override void initState(){super.initState();_load();}
  Future<void> _load({bool more=false}) async {
    if (more && (cursor == null || cursor!.isEmpty)) return;
    setState(() { if (more) { loadingMore=true; } else { loading=true;error=null;cursor=null;items=[]; } });
    try { final q=<String,String>{}; if(more)q['cursor']=cursor!; final r=await ref.read(apiClientProvider).get('/stock',query:q); items=[...items,...((r['items'] as List?)??[])]; cursor=r['next_cursor']?.toString(); }
    catch(e){error=e is ApiException?e.code:'UNKNOWN';}
    finally{if(mounted)setState(()=>loading=false); if(mounted)setState(()=>loadingMore=false);}
  }
  Future<void> _receive() async {
    if(_receiveCodes.isEmpty){
      final controller=TextEditingController();
      final value=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
        title:Text(ref.read(stringsProvider).t('retailer.receive')),
        content:TextField(controller:controller,maxLines:4,decoration:InputDecoration(hintText:ref.read(stringsProvider).t('retailer.qr'))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text(ref.read(stringsProvider).t('common.back'))),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text),child:Text(ref.read(stringsProvider).t('common.continue')))]));
      if(value==null)return;
      _receiveCodes=value.split(RegExp(r'[\s,]+')).where((v)=>v.trim().isNotEmpty).toSet().toList();
      if(_receiveCodes.isEmpty)return;
      _receiveActionId=const Uuid().v4();
    }
    setState(()=>receiving=true);
    try {
      await ref.read(idempotentActionsProvider).receive(actionId:_receiveActionId!,qrCodes:_receiveCodes);
      _receiveActionId=null;_receiveCodes=[];
      if(mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(ref.read(stringsProvider).t('retailer.stock_received'))));await _load();}
    } catch(e) { if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(errorMessage(ref.read(stringsProvider),e)))); }
    finally{if(mounted)setState(()=>receiving=false);}
  }
  @override Widget build(BuildContext context){
    final s=ref.watch(stringsProvider);
    if(loading)return const LoadingView();
    if(error!=null)return ErrorView(error:ApiException(error!,s.t('error.$error')),onRetry:_load);
    return Column(children:[Padding(padding:const EdgeInsets.all(12),child:SizedBox(width:double.infinity,height:52,child:FilledButton.icon(onPressed:receiving?null:_receive,icon:receiving?const SizedBox(width:18,height:18,child:CircularProgressIndicator()):const Icon(Icons.move_to_inbox),label:Text(s.t('retailer.receive'))))),Expanded(child:items.isEmpty?EmptyView(title:s.t('common.empty.title'),message:s.t('retailer.empty_stock')):RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(12),children:[for(final item in items)Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.inventory_2_outlined)),title:Text((item['product'] is Map?(item['product'] as Map)['name']:item['product']).toString()),subtitle:Text('${s.t('retailer.units')}: ${item['units_left']}\n${s.t('retailer.oldest')}: ${item['oldest_received_at']??'—'}\n${s.t('retailer.expiry')}: ${item['expiry_date']??'—'}'),isThreeLine:true)),if(cursor!=null&&cursor!.isNotEmpty)Padding(padding:const EdgeInsets.all(12),child:OutlinedButton(onPressed:loadingMore?null:()=>_load(more:true),child:loadingMore?const CircularProgressIndicator():Text(s.t('common.load_more'))))])))]);
  }
}

class RetailerWallet extends ConsumerStatefulWidget {
  const RetailerWallet({super.key});
  @override ConsumerState<RetailerWallet> createState() => _RetailerWalletState();
}
class _RetailerWalletState extends ConsumerState<RetailerWallet> {
  bool loading = true, paying = false, loadingMoreEntries=false, loadingMoreSettlements=false; String? error, paymentUrl, _settleActionId; int? _settleAmountPaise;
  Map<String,dynamic> data = {}; List settlements = [], entries = []; String? settlementCursor, walletCursor;
  final amount = TextEditingController();
  @override void initState() { super.initState(); _load(); }
  @override void dispose() { amount.dispose(); super.dispose(); }
  Future<void> _load() async {
    setState(() { loading = true; error = null; });
    try {
      final api = ref.read(apiClientProvider);
      data = await api.get('/wallet');
      entries = (data['entries'] as List?) ?? []; walletCursor = data['next_cursor']?.toString();
      final result = await api.get('/settlements');
      settlements = (result['items'] as List?) ?? []; settlementCursor = result['next_cursor']?.toString();
    } catch (e) { error = e is ApiException ? e.code : 'UNKNOWN'; }
    finally { if (mounted) setState(() => loading = false); }
  }
  Future<void> _loadMoreWallet() async {
    if(walletCursor==null||walletCursor!.isEmpty)return; setState(()=>loadingMoreEntries=true);
    try { final r=await ref.read(apiClientProvider).get('/wallet',query:{'cursor':walletCursor!}); entries=[...entries,...((r['entries'] as List?)??[])]; walletCursor=r['next_cursor']?.toString(); }
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(errorMessage(ref.read(stringsProvider),e))));}
    finally{if(mounted)setState(()=>loadingMoreEntries=false);}
  }
  Future<void> _loadMoreSettlements() async {
    if(settlementCursor==null||settlementCursor!.isEmpty)return; setState(()=>loadingMoreSettlements=true);
    try { final r=await ref.read(apiClientProvider).get('/settlements',query:{'cursor':settlementCursor!}); settlements=[...settlements,...((r['items'] as List?)??[])]; settlementCursor=r['next_cursor']?.toString(); }
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(errorMessage(ref.read(stringsProvider),e))));}
    finally{if(mounted)setState(()=>loadingMoreSettlements=false);}
  }
  Future<void> _pay() async {
    final money = Money.tryParse(amount.text);
    if (money == null || money.minorUnits < 1) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ref.read(stringsProvider).t('retailer.invalid_amount')))); return; }
    _settleActionId ??= const Uuid().v4(); _settleAmountPaise ??= money.minorUnits; setState(() => paying = true);
    try {
      final result = await ref.read(idempotentActionsProvider).settle(actionId: _settleActionId!, amountPaise: _settleAmountPaise!);
      _settleActionId = null; _settleAmountPaise = null; paymentUrl = result['payment_url']?.toString(); amount.clear(); await _load();
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(ref.read(stringsProvider), e)))); }
    finally { if (mounted) setState(() => paying = false); }
  }
  Future<void> _openPayment() async {
    final url = paymentUrl; if (url == null || url.isEmpty) return;
    final uri = Uri.tryParse(url); if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ref.read(stringsProvider).t('retailer.payment_open_error'))));
    }
  }
  @override Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    if (loading) return const LoadingView();
    if (error != null) return ErrorView(error: ApiException(error!, s.t('error.$error')), onRetry: _load);
    final balance = (data['balance_paise'] as num?)?.toInt() ?? 0;
    
    return RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(16), children: [
      Text(s.t('retailer.dues'), style: Theme.of(context).textTheme.titleLarge), const SizedBox(height: 8),
      _MetricCard(value: Money.inr(balance).format(), icon: Icons.account_balance_wallet), const SizedBox(height: 14),
      TextField(controller: amount, enabled: _settleActionId == null, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: s.t('retailer.pay_amount'), prefixIcon: const Icon(Icons.currency_rupee))),
      const SizedBox(height: 8), SizedBox(height: 50, child: FilledButton(onPressed: paying ? null : _pay, child: paying ? const CircularProgressIndicator() : Text(s.t('retailer.pay_dues')))),
      if (paymentUrl != null) Padding(padding: const EdgeInsets.only(top: 10), child: OutlinedButton.icon(onPressed: _openPayment, icon: const Icon(Icons.open_in_new), label: Text(s.t('retailer.open_payment')))),
      const SizedBox(height: 22), Text(s.t('retailer.settlement_history'), style: Theme.of(context).textTheme.titleLarge),
      if (settlements.isEmpty) Padding(padding: const EdgeInsets.all(14), child: Text(s.t('retailer.no_settlements')))
      else ...settlements.map((e) { final item = e as Map; return Card(child: ListTile(leading: const Icon(Icons.receipt_long), title: Text(Money.inr((item['amount_paise'] as num?)?.toInt() ?? 0).format()), subtitle: Text('${item['created_at'] ?? ''}\n${item['id'] ?? ''}'), isThreeLine: true, trailing: Chip(label: Text(s.t('retailer.status.${item['status'] ?? 'pending'}'))))); }),
      if(settlementCursor!=null&&settlementCursor!.isNotEmpty) OutlinedButton(onPressed:loadingMoreSettlements?null:_loadMoreSettlements,child:loadingMoreSettlements?const CircularProgressIndicator():Text(s.t('common.load_more'))),
      const SizedBox(height: 18), Text(s.t('retailer.wallet_history'), style: Theme.of(context).textTheme.titleLarge),
      if (entries.isEmpty) Padding(padding: const EdgeInsets.all(14), child: Text(s.t('retailer.no_entries')))
      else ...entries.map((e) { final item = e as Map; return Card(child: ListTile(title: Text(s.t('retailer.entry.${item['kind'] ?? 'payment'}')), subtitle: Text(item['created_at']?.toString() ?? ''), trailing: Text(Money.inr((item['amount_paise'] as num?)?.toInt() ?? 0).format()))); }),
      if(walletCursor!=null&&walletCursor!.isNotEmpty) OutlinedButton(onPressed:loadingMoreEntries?null:_loadMoreWallet,child:loadingMoreEntries?const CircularProgressIndicator():Text(s.t('common.load_more'))),
    ]));
  }
}

class RetailerSupport extends ConsumerWidget {
  const RetailerSupport({super.key});
  @override Widget build(BuildContext context, WidgetRef ref) => const RetailerMoreScreen();
}

class _MetricCard extends StatelessWidget{const _MetricCard({required this.value,required this.icon});final String value;final IconData icon;@override Widget build(BuildContext context)=>Card(child:Padding(padding:const EdgeInsets.all(20),child:Row(children:[Icon(icon,size:34,color:AppColors.primary),const SizedBox(width:16),Expanded(child:Text(value,style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.w700)))])));}
