import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/config/app_config.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/connectivity/connectivity_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/state_views.dart';
import '../../account/account_screens.dart';
import '../../auth/state/auth_controller.dart';
import '../../agents/agent_center_screen.dart';

class RoleModule {
  const RoleModule(this.id, this.path, {this.method = 'GET', this.actionPath, this.actionMethod = 'POST', this.flag, this.icon = Icons.grid_view});
  final String id, path, method;
  final String? actionPath;
  final String actionMethod;
  final String? flag;
  final IconData icon;
}

const List<RoleModule> commonModules = [
  // /me is the only common menu endpoint currently implemented in OpenAPI.
  RoleModule('profile','/me',icon:Icons.person_outline),
];

// Populate only after a role module's exact method/path is verified in OpenAPI.
// Empty by design in this release: all unverified role-specific entries stay hidden.
const Set<String> backendVerifiedRoleModuleIds = <String>{};

const Map<String, List<RoleModule>> roleModules = {
  'brand': [
    RoleModule('dashboard','/brand/dashboard',icon:Icons.dashboard_outlined),
    RoleModule('documents','/brand/documents',method:'POST',icon:Icons.verified_outlined),
    RoleModule('catalog','/products',icon:Icons.category_outlined),
    RoleModule('batches','/products',method:'POST',icon:Icons.qr_code_2),
    RoleModule('stock_map','/brand/stock-map',icon:Icons.map_outlined),
    RoleModule('sell_through','/insights/sell-through',icon:Icons.trending_up),
    RoleModule('heatmap','/insights/heatmap',icon:Icons.pin_drop_outlined),
    RoleModule('weekly_report','/insights/weekly',icon:Icons.calendar_month),
    RoleModule('promotions','/promotions',method:'POST',icon:Icons.local_offer_outlined),
    RoleModule('price_rules','/price-rules',method:'POST',icon:Icons.price_change_outlined),
    RoleModule('launches','/products',method:'POST',icon:Icons.rocket_launch_outlined),
    RoleModule('returns','/returns',icon:Icons.assignment_return),
    RoleModule('wallet','/wallet',icon:Icons.account_balance_wallet_outlined),
    RoleModule('payouts','/settlements',icon:Icons.payments_outlined),
    RoleModule('invoices','/invoices',flag:'einvoicing',icon:Icons.receipt_long),
    RoleModule('exports','/exports',method:'POST',icon:Icons.download_outlined),
    RoleModule('api_keys','/api-keys',method:'POST',icon:Icons.key_outlined),
  ],
  'admin': [
    RoleModule('approvals','/admin/approvals',actionPath:'dynamic_approval',actionMethod:'PATCH',icon:Icons.fact_check_outlined),
    RoleModule('control_map','/admin/map',icon:Icons.map_outlined),
    RoleModule('dispatch','/admin/dispatch',method:'POST',icon:Icons.local_shipping_outlined),
    RoleModule('hubs','/hubs',method:'POST',icon:Icons.warehouse_outlined),
    RoleModule('allocations','/allocations',method:'POST',icon:Icons.inventory_2_outlined),
    RoleModule('transfers','/transfers',method:'POST',icon:Icons.swap_horiz),
    RoleModule('router','/router/suggestions',icon:Icons.alt_route),
    RoleModule('routes','/routes',icon:Icons.route_outlined),
    RoleModule('disputes','/disputes',icon:Icons.report_problem_outlined),
    RoleModule('claims','/claims',icon:Icons.assignment_late_outlined),
    RoleModule('risk_pool','/risk-pool',flag:'risk_pool',icon:Icons.shield_outlined),
    RoleModule('fraud','/admin/fraud',icon:Icons.security_outlined),
    RoleModule('rankings','/admin/rankings',icon:Icons.leaderboard_outlined),
    RoleModule('settlements','/settlements',icon:Icons.payments_outlined),
    RoleModule('feature_flags','/admin/settings',method:'POST',icon:Icons.toggle_on_outlined),
    RoleModule('settings','/admin/settings',icon:Icons.settings_outlined),
    RoleModule('platform','/reports/platform',icon:Icons.insights_outlined),
    RoleModule('cohorts','/reports/cohorts',icon:Icons.groups_outlined),
    RoleModule('pilot','/reports/pilot',icon:Icons.assessment_outlined),
  ],
  'partner': [
    RoleModule('assigned_retailers','/partner/retailers',icon:Icons.storefront_outlined),
    RoleModule('visit_checklist','/partner/visits',method:'POST',icon:Icons.checklist),
    RoleModule('stock_audit','/stock/audits',method:'POST',icon:Icons.fact_check_outlined),
    RoleModule('shelf_photos','/uploads',method:'POST',icon:Icons.photo_camera_outlined),
    RoleModule('onboarding','/partner/retailers',method:'POST',icon:Icons.person_add_alt),
    RoleModule('returns_collection','/returns',icon:Icons.assignment_return),
    RoleModule('commissions','/partner/commissions',icon:Icons.currency_rupee),
  ],
  'rider': [
    RoleModule('jobs','/rider/jobs',icon:Icons.delivery_dining),
    RoleModule('route','/routes',icon:Icons.route_outlined),
    RoleModule('pickup','/rider/pickup',method:'POST',icon:Icons.inventory_outlined),
    RoleModule('delivery_proof','/rider/delivery-proof',method:'POST',icon:Icons.verified_user_outlined),
    RoleModule('return_pickup','/rider/return-pickup',method:'POST',icon:Icons.assignment_return),
  ],
  'customer': [
    RoleModule('nearby_products','/public/products',icon:Icons.shopping_bag_outlined),
    RoleModule('store_locator','/public/stores',icon:Icons.store_mall_directory_outlined),
    RoleModule('local_brands','/public/brands',icon:Icons.storefront_outlined),
    RoleModule('maker_stories','/public/brands',icon:Icons.auto_stories_outlined),
    RoleModule('samples','/samples',method:'POST',icon:Icons.card_giftcard),
    RoleModule('passport','/public/passport',icon:Icons.qr_code_scanner),
    RoleModule('authenticity','/public/passport',icon:Icons.verified_outlined),
    RoleModule('orders_tracking','/orders',icon:Icons.local_shipping_outlined),
    RoleModule('returns','/returns',method:'POST',icon:Icons.assignment_return),
    RoleModule('referrals','/referrals',icon:Icons.share_outlined),
    RoleModule('feedback','/feedback',method:'POST',icon:Icons.rate_review_outlined),
  ],
};

bool _enabled(String? flag) {
  if (flag == null) return true;
  return switch (flag) {
    'finance' => AppConfig.financeEnabled,
    'risk_pool' => AppConfig.riskPoolEnabled,
    'einvoicing' => AppConfig.eInvoicingEnabled,
    _ => false,
  };
}

class RolePortalScreen extends ConsumerWidget {
  const RolePortalScreen({super.key, required this.role});
  final String role;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    // All role-specific entries remain hidden until their matching API contract
    // has been verified. The opt-in is demo-only; real mode never exposes them.
    final roleEntriesVisible = AppConfig.useMock &&
        AppConfig.roleSpecificPortalsEnabled;
    final modules = [
      ...(roleEntriesVisible
          ? (roleModules[role] ?? const <RoleModule>[]).where(
              (module) => backendVerifiedRoleModuleIds.contains(module.id),
            )
          : const <RoleModule>[]),
      ...commonModules,
    ].where((m) => _enabled(m.flag)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(s.t('portal.role.$role')), actions: [
        IconButton(tooltip:s.t('common.change_language'), icon:const Icon(Icons.language), onPressed:()=>context.go('/language?change=1')),
        IconButton(tooltip:s.t('common.sign_out'), icon:const Icon(Icons.logout), onPressed:()=>ref.read(authControllerProvider.notifier).signOut()),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Stock moves where demand lives.', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height:12),
        if (role == 'admin' || role == 'brand') Card(child: ListTile(
          leading: CircleAvatar(backgroundColor:AppColors.sand, child:Icon(Icons.auto_awesome,color:AppColors.primary)),
          title:const Text('AI Agents'),
          subtitle:const Text('Sales insights, stock advice and business reports from live records.'),
          trailing:const Icon(Icons.chevron_right),
          onTap:()=>Navigator.of(context).push(MaterialPageRoute(builder:(_)=>const AgentCenterScreen())),
        )),
        for (final module in modules) Card(child: ListTile(
          leading: CircleAvatar(backgroundColor:AppColors.sand, child:Icon(module.icon,color:AppColors.primary)),
          title:Text(s.t('portal.${module.id}')),
          subtitle:Text(s.t('portal.open_module')),
          trailing:const Icon(Icons.chevron_right),
          onTap:()=>Navigator.of(context).push(MaterialPageRoute(builder:(_)=>RoleFeatureScreen(role:role,module:module))),
        )),
        if (modules.isEmpty) EmptyView(title:s.t('common.empty.title'),message:s.t('portal.empty')),
      ]),
    );
  }
}

class RoleFeatureScreen extends ConsumerStatefulWidget {
  const RoleFeatureScreen({super.key, required this.role, required this.module});
  final String role;
  final RoleModule module;
  @override ConsumerState<RoleFeatureScreen> createState()=>_RoleFeatureScreenState();
}
class _RoleFeatureScreenState extends ConsumerState<RoleFeatureScreen> {
  bool _loading=true, _saving=false, _more=false;
  String? _error, _cursor;
  Map<String,dynamic> _data={};
  List<dynamic> _items=[];
  final _input=TextEditingController();
  bool _offline=false;
  @override void initState(){super.initState();_load();}
  @override void dispose(){_input.dispose();super.dispose();}
  bool get _usesList => widget.module.path != '/brand/dashboard' && widget.module.path != '/home';
  Future<void> _load({bool more=false}) async {
    if(more && (_cursor==null || _cursor!.isEmpty)) return;
    if(['passport','authenticity'].contains(widget.module.id) && _input.text.trim().isEmpty){setState(()=>_loading=false);return;}
    _offline = ref.read(isOnlineProvider).asData?.value == false;
    setState(()=>more?_more=true:_loading=true);
    if(!more){_error=null;_cursor=null;_items=[];}
    try {
      final query=<String,String>{'limit':'25'}; if(more) query['cursor']=_cursor!;
      final requestPath = ['passport','authenticity'].contains(widget.module.id) ? '/public/passport/${Uri.encodeComponent(_input.text.trim())}' : widget.module.path;
      final result=await ref.read(apiClientProvider).get(requestPath,query:query);
      if(!mounted)return;
      setState(()=>_accept(result,more));
    } catch(e) {
      if(e is ApiException && e.code=='NETWORK') _offline=true;
      if(AppConfig.useMock && e is ApiException && (e.code=='NOT_AVAILABLE'||e.code=='NOT_FOUND')) {
        if(mounted)setState(()=>_accept(const <String,dynamic>{},more));
      } else if(mounted) setState(()=>_error=e is ApiException?e.code:'INTERNAL');
    } finally {if(mounted)setState(()=>_loading=false); if(mounted)setState(()=>_more=false);}
  }
  void _accept(Map<String,dynamic> result,bool more){
    _data=result;
    final raw=result['items']??result['entries'];
    if(raw is List) _items=[..._items,...raw];
    else if(result['brands'] is List || result['retailers'] is List) {
      _items=[...(result['brands'] as List? ?? const []),...(result['retailers'] as List? ?? const [])];
    }
    _cursor=result['next_cursor']?.toString();
  }
  Future<void> _act() async {
    setState(()=>_saving=true);
    try {
      final raw=_input.text.trim();
      var actionPath=widget.module.actionPath ?? widget.module.path;
      var actionMethod=widget.module.actionPath==null?widget.module.method:widget.module.actionMethod;
      final payload=<String,dynamic>{'details':raw,'status':'submitted'};
      if(widget.module.id=='dispatch') {
        final parts=raw.split('|');
        if(parts.length<2) throw const ApiException('BAD_REQUEST','Enter retailer_id | QR codes');
        payload..clear()..['retailer_id']=parts.first.trim()..['qr_codes']=parts.skip(1).join('|').split(RegExp(r'[\s,]+')).where((x)=>x.isNotEmpty).toList();
      }
      if(widget.module.id=='approvals') {
        final parts=raw.split(':');
        if(parts.length!=2 || !['brand','retailer'].contains(parts.first)) throw const ApiException('BAD_REQUEST','Enter brand:<id> or retailer:<id>');
        actionPath='/admin/${parts.first}/${parts.last}'; payload..clear()..['status']='approved';
      }
      if(widget.module.id=='batches') {
        final parts=raw.split('|');
        if(parts.length!=5) throw const ApiException('BAD_REQUEST','Enter product_id | batch_no | mfg_date | expiry_date | quantity');
        actionPath='/products/${parts[0].trim()}/batches';
        payload..clear()..['batch_no']=parts[1].trim()..['mfg_date']=parts[2].trim()..['expiry_date']=parts[3].trim()..['quantity']=int.tryParse(parts[4].trim()) ?? 0;
      }
      try { final api=ref.read(apiClientProvider); if(actionMethod=='POST'){await api.post(actionPath,body:payload);} else if(actionMethod=='PATCH'){await api.patch(actionPath,body:payload);} else {await api.get(actionPath);} }
      catch(e) { if(!AppConfig.useMock || e is! ApiException || !['NOT_AVAILABLE','NOT_FOUND'].contains(e.code)) rethrow; }
      if(mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(ref.read(stringsProvider).t('portal.action_saved'))));_input.clear();await _load();}
    } catch(e) {if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e is ApiException?e.message:e.toString())));}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  @override Widget build(BuildContext context) {
    if(widget.module.id=='profile') return const ProfileScreen();
    if(widget.module.id=='settings'&&widget.module.path=='/settings') return const SettingsScreen();
    final s=ref.watch(stringsProvider);
    if(_loading && _items.isEmpty && _data.isEmpty) return Scaffold(appBar:AppBar(title:Text(s.t('portal.${widget.module.id}'))),body:const LoadingView());
    if(_error!=null && _items.isEmpty && _data.isEmpty && !_offline) return Scaffold(appBar:AppBar(title:Text(s.t('portal.${widget.module.id}'))),body:ErrorView(error:ApiException(_error!,s.t('error.${_error!}')),onRetry:_load));
    return Scaffold(appBar:AppBar(title:Text(s.t('portal.${widget.module.id}'))),body:RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(16),children:[
      if(_offline) MaterialBanner(content:Text(s.t('portal.offline')),actions:[TextButton(onPressed:_load,child:Text(s.t('common.retry')))]),
      if(_data.isNotEmpty && widget.module.id=='dashboard') ...[
        _metric(s.t('portal.stocked_units'),_data['stocked_units']),_metric(s.t('portal.sold_7d'),_data['sold_7d']),
      ],
      if(['passport','authenticity'].contains(widget.module.id)) ...[
        TextField(controller:_input,decoration:InputDecoration(labelText:s.t('portal.passport_qr'))),
        const SizedBox(height:8), FilledButton(onPressed:_loading?null:_load,child:Text(s.t('portal.lookup'))),
        const SizedBox(height:12),
      ],
      if(widget.module.method!='GET' || widget.module.actionPath!=null) ...[
        TextField(controller:_input,minLines:2,maxLines:4,decoration:InputDecoration(labelText:s.t('portal.action_input'),hintText:s.t('portal.action_hint'))),
        const SizedBox(height:10), SizedBox(height:48,child:FilledButton(onPressed:_saving?null:_act,child:_saving?const CircularProgressIndicator():Text(s.t('portal.submit')))),
        const SizedBox(height:16),
      ],
      if(_error!=null && _offline) ErrorView(error:ApiException(_error!,s.t('portal.offline')),onRetry:_load)
      else if(_items.isEmpty && _data.isEmpty) EmptyView(title:s.t('common.empty.title'),message:s.t('portal.empty'))
      else if(_items.isEmpty && _data.isNotEmpty && widget.module.id!='dashboard') ..._data.entries.map((e)=>Card(child:ListTile(title:Text(e.key.replaceAll('_',' ')),subtitle:Text(e.value.toString()))))
      else for(final item in _items) Card(child:ListTile(leading:const Icon(Icons.article_outlined,color:AppColors.primary),title:Text(_title(item)),subtitle:Text(_subtitle(item)),onTap:()=>_showDetail(context,item))),
      if(_cursor!=null && _cursor!.isNotEmpty) OutlinedButton(onPressed:_more?null:()=>_load(more:true),child:_more?const CircularProgressIndicator():Text(s.t('common.load_more'))),
      if(_error!=null) TextButton.icon(onPressed:_load,icon:const Icon(Icons.refresh),label:Text(s.t('common.retry'))),
    ])));
  }
  Widget _metric(String title,Object? value)=>Card(child:ListTile(title:Text(title),trailing:Text('${value??0}',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:22))));
  String _title(dynamic item){if(item is! Map)return item.toString();return (item['name']??item['title']??item['id']??item['product']??ref.read(stringsProvider).t('portal.record')).toString();}
  String _label(String k){final w=k.replaceAll('_',' ').trim();return w.isEmpty?k:w[0].toUpperCase()+w.substring(1);}
  String _val(String k,Object? v){
    if(v is num&&k.endsWith('_paise'))return Money.inr(v.toInt()).format();
    final d=v is String?DateTime.tryParse(v):null;
    if(d!=null&&v is String&&v.length>=10&&v[4]=='-'){final l=d.toLocal();String two(int x)=>x.toString().padLeft(2,'0');return '${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:${two(l.minute)}';}
    return v.toString();
  }
  String _subtitle(dynamic item){if(item is! Map)return '';return [if(item['status']!=null)'${ref.read(stringsProvider).t('portal.status')}: ${item['status']}',if(item['updated_at']!=null)_val('updated_at',item['updated_at']),if(item['pincode']!=null)'PIN ${item['pincode']}'].join(' · ');}
  void _showDetail(BuildContext context,dynamic item){
    final rows=item is Map?item.entries.where((e)=>e.key!='id'&&e.value!=null).toList():const <MapEntry>[];
    showDialog(context:context,builder:(ctx)=>AlertDialog(
      title:Text(_title(item)),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(item is! Map) Text(item.toString()),
        for(final e in rows) Padding(padding:const EdgeInsets.only(bottom:10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(_label('${e.key}'),style:Theme.of(ctx).textTheme.bodySmall),
          Text(_val('${e.key}',e.value),style:Theme.of(ctx).textTheme.bodyLarge),
        ])),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.of(ctx).pop(),child:Text(MaterialLocalizations.of(ctx).closeButtonLabel))]));
  }
}
