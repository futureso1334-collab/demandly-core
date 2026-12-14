import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/config/app_config.dart';
import '../../../core/i18n/locale_controller.dart';
import '../data/brand_repository.dart';
import 'brand_screen_common.dart';

class BrandDashboardScreen extends ConsumerStatefulWidget { const BrandDashboardScreen({super.key}); @override ConsumerState<BrandDashboardScreen> createState()=>_BrandDashboardScreenState(); }
class _BrandDashboardScreenState extends ConsumerState<BrandDashboardScreen> {
  Map<String,dynamic> data={}; bool loading=true,offline=false; String? error;
  Future<void> load() async { setState(()=>loading=true); offline=false; error=null; try { data=await BrandRepository(ref).get('/brand/dashboard',mock:{'stocked_units':1240,'sold_7d':386,'by_product':[{'name':'Green Tea 100g','units':124},{'name':'Millet Mix 500g','units':92}],'by_pincode':[{'pincode':'500001','units':82},{'pincode':'500034','units':61}]}); } catch(e){error=e.toString();offline=true;} if(mounted)setState(()=>loading=false); }
  @override void initState(){super.initState();load();}
  @override Widget build(BuildContext context){final s=ref.watch(stringsProvider); final products=(data['by_product'] as List? ?? []); final pins=(data['by_pincode'] as List? ?? []); return BrandScreenFrame(title:s.t('brand.nav.dashboard'),loading:loading,offline:offline,error:error,onRetry:load,onRefresh:load,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    if(data.isEmpty&&!loading)BrandEmptyState(text:s.t('brand.empty.dashboard')),
    BrandMetricCard(label:s.t('brand.metric.stocked'),value:'${data['stocked_units']??'—'}'), BrandMetricCard(label:s.t('brand.metric.sold7'),value:'${data['sold_7d']??'—'}'),
    BrandSectionTitle(s.t('brand.dashboard.products')), if(products.isEmpty) BrandEmptyState(text:s.t('brand.empty.products')) else ...products.map((e)=>Card(child:ListTile(leading:const Icon(Icons.inventory_2_outlined),title:Text('${e['name']??e['product']??'—'}'),trailing:Text('${e['units']??0} ${s.t('brand.units')}')))),
    BrandSectionTitle(s.t('brand.dashboard.pincodes')), if(pins.isEmpty) BrandEmptyState(text:s.t('brand.empty.pincodes')) else ...pins.map((e)=>Card(child:ListTile(leading:const Icon(Icons.location_on_outlined),title:Text('${e['pincode']??'—'}'),trailing:Text('${e['units']??0} ${s.t('brand.units')}')))),
  ]));}
}
