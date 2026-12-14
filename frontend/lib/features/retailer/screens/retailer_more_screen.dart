import 'package:flutter/material.dart';
import '../../account/account_screens.dart';
import '../../agents/agent_center_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/api/api_exception.dart';
import '../../auth/state/auth_controller.dart';
import '../../../core/config/app_config.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/state_views.dart';

/// Retailer tools not placed in the five-item primary navigation.
/// Every request goes through the shared ApiClient. Endpoints absent from the
/// current backend OpenAPI are mock-backed and listed in STATUS.md.
class RetailerMoreScreen extends ConsumerWidget {
  const RetailerMoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final entries = <(String, IconData, String)>[
      // Only routes with a matching backend/OpenAPI operation are exposed.
      ('retailer.disputes_claims', Icons.report_problem_outlined, 'disputes'),
      ('retailer.shelf_capacity', Icons.inventory_2_outlined, 'capacity'),
      ('retailer.trust_score', Icons.stars, 'score'),
      ('portal.profile', Icons.person_outline, 'profile'),
    ];
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(s.t('retailer.more_title'), style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      Text(s.t('retailer.more_description')),
      const SizedBox(height: 12),
      for (final item in entries)
        Card(child: ListTile(
          leading: Icon(item.$2, color: AppColors.primary),
          title: Text(s.t(item.$1)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => item.$3 == 'agents'
                ? const AgentCenterScreen()
                : item.$3 == 'profile'
                ? const ProfileScreen()
                : item.$3 == 'settings'
                    ? const SettingsScreen()
                    : RetailerFeatureScreen(feature: item.$3),
          )),
        )),
      const SizedBox(height: 16),
      Text(s.t('retailer.support_text'), textAlign: TextAlign.center),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: () => ref.read(authControllerProvider.notifier).signOut(), icon: const Icon(Icons.logout), label: Text(s.t('common.sign_out'))),
    ]);
  }
}

class RetailerFeatureScreen extends ConsumerStatefulWidget {
  const RetailerFeatureScreen({super.key, required this.feature});
  final String feature;
  @override
  ConsumerState<RetailerFeatureScreen> createState() => _RetailerFeatureScreenState();
}

class _RetailerFeatureScreenState extends ConsumerState<RetailerFeatureScreen> {
  final _qr = TextEditingController();
  final _reason = TextEditingController();
  final _photoUrl = TextEditingController();
  final _docType = TextEditingController();
  final _docRef = TextEditingController();
  XFile? _photo;
  bool _loading = true, _submitting = false, _loadingMore = false;
  String? _error, _cursor;
  Map<String, dynamic> _data = {};
  List<dynamic> _items = [];

  String get _path => switch (widget.feature) {
    'history' => '/units/${Uri.encodeComponent(_qr.text.trim())}/history',
    'returns' => '/returns',
    'disputes' => '/disputes',
    'kyc' => '/retailer/kyc',
    'capacity' => '/retailer/capacity',
    'score' => '/retailer/score',
    'orders' => '/orders',
    'finance' => '/finance/offers',
    'support' => '/support/tickets',
    'exports' => '/reports/retailer',
    'notifications' => '/notifications',
    'profile' => '/me',
    'settings' => '/settings',
    'offers' => '/promotions',
    _ => '/reports/retailer',
  };

  @override
  void initState() { super.initState(); if (widget.feature != 'history') _load(); }
  @override
  void dispose() {
    _qr.dispose(); _reason.dispose(); _photoUrl.dispose();
    _docType.dispose(); _docRef.dispose(); super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_cursor == null || _cursor!.isEmpty)) return;
    setState(() { if (more) { _loadingMore = true; } else { _loading = true; _error = null; _cursor = null; _items = []; } });
    try {
      final q = <String, String>{'limit': '25'};
      if (more) q['cursor'] = _cursor!;
      final result = await ref.read(apiClientProvider).get(_path, query: q);
      if (mounted) setState(() {
        _data = result;
        final incoming = (result['items'] as List?) ?? (result['entries'] as List?) ?? [];
        _items = [..._items, ...incoming];
        _cursor = result['next_cursor']?.toString();
      });
    } catch (e) {
      if (AppConfig.useMock && e is ApiException && ['NOT_AVAILABLE','NOT_FOUND'].contains(e.code)) {
        final mock = switch (widget.feature) {
          'orders' => {'items':[{'id':'ORD-1001','product':'Cargo Jacket','quantity':2,'status':'ready_for_pickup'}],'next_cursor':null},
          'finance' => {'items':[{'id':'FIN-01','name':'Working capital offer','status':'eligible','description':'Demo only; regulated lender integration required'}],'next_cursor':null},
          'support' => {'items':[{'id':'TKT-001','subject':'Retailer support','status':'open','updated_at':'2026-12-10'}],'next_cursor':null},
          'notifications' => {'items':[],'next_cursor':null},
          'profile' => {'name':'Retailer profile','status':'approved'},
          'settings' => {'language':'en'},
          _ => {'items':[{'id':'RPT-7D','name':'Last 7 days report','status':'ready'}],'next_cursor':null},
        };
        if (mounted) setState(() { _data=mock; _items=List<dynamic>.from(mock['items'] as List); _cursor=null; });
      } else if (mounted) setState(() => _error = e is ApiException ? e.code : 'UNKNOWN');
    } finally { if (mounted) setState(() { _loading = false; _loadingMore = false; }); }
  }

  Future<void> _lookupHistory() async {
    if (_qr.text.trim().isEmpty) return;
    await _load();
  }

  Future<void> _pickPhoto() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (file != null && mounted) setState(() => _photo = file);
  }

  Future<void> _submit() async {
    final api = ref.read(apiClientProvider);
    final feature = widget.feature;
    setState(() => _submitting = true);
    try {
      if (feature == 'disputes') {
        final reason = _reason.text.trim();
        if (reason.length < 3) throw const ApiException('BAD_REQUEST', 'Reason is required');
        // The backend contract accepts an HTTPS photo_url. The current OpenAPI
        // has no upload endpoint; real mode therefore requires a hosted URL.
        final photoUrl = AppConfig.useMock ? (_photo?.path ?? _photoUrl.text.trim()) : _photoUrl.text.trim();
        if (!AppConfig.useMock && _photo != null && photoUrl.isEmpty) {
          throw const ApiException('BAD_REQUEST', 'Upload the photo to secure storage and enter its HTTPS URL');
        }
        if (!AppConfig.useMock && photoUrl.isNotEmpty && !photoUrl.startsWith('https://')) {
          throw const ApiException('BAD_REQUEST', 'Photo URL must use HTTPS');
        }
        await api.post('/disputes', body: {
          if (_qr.text.trim().isNotEmpty) 'qr_code': _qr.text.trim(),
          'reason': reason,
          if (photoUrl.isNotEmpty) 'photo_url': photoUrl,
        });
      } else if (feature == 'returns') {
        await api.post('/returns', body: {'qr_code': _qr.text.trim(), 'reason': _reason.text.trim()});
      } else if (feature == 'kyc') {
        await api.post('/retailer/kyc', body: {'document_type': _docType.text.trim(), 'document_reference': _docRef.text.trim()});
      } else if (feature == 'orders') {
        await api.post('/orders/fulfil', body: {'order_reference': _reason.text.trim()});
      } else if (feature == 'support') {
        await api.post('/support/tickets', body: {'subject': _reason.text.trim(), 'message': _docRef.text.trim()});
      } else if (feature == 'exports') {
        await api.post('/exports', body: {'report_type':'retailer','period':'last_7_days'});
      }
      if (mounted) {
        _reason.clear(); _qr.clear(); _photoUrl.clear(); _docType.clear(); _docRef.clear();
        setState(() => _photo = null);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ref.read(stringsProvider).t('retailer.saved_success'))));
        await _load();
      }
    } catch (e) {
      if (AppConfig.useMock && e is ApiException && ['NOT_AVAILABLE','NOT_FOUND'].contains(e.code)) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ref.read(stringsProvider).t('retailer.saved_success'))));
        await _load();
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? ref.read(stringsProvider).t('error.${e.code}') : e.toString())));
      }
    } finally { if (mounted) setState(() => _submitting = false); }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final titleKey = switch (widget.feature) {
      'history' => 'retailer.unit_history', 'returns' => 'retailer.returns',
      'disputes' => 'retailer.disputes_claims', 'kyc' => 'retailer.kyc',
      'capacity' => 'retailer.shelf_capacity', 'score' => 'retailer.trust_score',
      'offers' => 'retailer.offers', 'orders'=>'retailer.orders', 'finance'=>'retailer.finance', 'support'=>'retailer.support_center', 'exports'=>'retailer.report_exports', 'notifications'=>'portal.notifications', 'profile'=>'portal.profile', 'settings'=>'portal.settings', _ => 'retailer.reports',
    };
    if (_loading && _items.isEmpty && _data.isEmpty && widget.feature != 'history') return const LoadingView();
    if (_error != null && _items.isEmpty && _data.isEmpty) return ErrorView(error: ApiException(_error!, s.t('error.$_error')), onRetry: _load);
    return Scaffold(
      appBar: AppBar(title: Text(s.t(titleKey))),
      body: RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(16), children: [
        if (widget.feature == 'history') ...[
          TextField(controller: _qr, decoration: InputDecoration(labelText: s.t('retailer.qr'))),
          const SizedBox(height: 8), FilledButton(onPressed: _lookupHistory, child: Text(s.t('retailer.view_history'))),
        ],
        if (widget.feature == 'returns' || widget.feature == 'disputes') ...[
          TextField(controller: _qr, decoration: InputDecoration(labelText: s.t('retailer.qr_optional'))),
          const SizedBox(height: 8),
          TextField(controller: _reason, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: s.t('retailer.reason'), helperText: widget.feature == 'returns' ? s.t('retailer.return_reason_hint') : null)),
          if (widget.feature == 'disputes') ...[
            const SizedBox(height: 8), OutlinedButton.icon(onPressed: _pickPhoto, icon: const Icon(Icons.photo_library_outlined), label: Text(s.t('retailer.attach_photo'))),
            if (_photo != null) ListTile(leading: const Icon(Icons.image), title: Text(_photo!.name), subtitle: Text(s.t('retailer.photo_selected'))),
            if (!AppConfig.useMock) TextField(controller: _photoUrl, decoration: InputDecoration(labelText: s.t('retailer.photo_https_url'), helperText: s.t('retailer.photo_upload_note'))),
          ],
          const SizedBox(height: 8), FilledButton(onPressed: _submitting ? null : _submit, child: Text(s.t(widget.feature == 'returns' ? 'retailer.request_return' : 'retailer.submit_dispute'))),
        ],
        if (widget.feature == 'orders') ...[
          TextField(controller:_reason, decoration:InputDecoration(labelText:s.t('retailer.order_reference'))),
          const SizedBox(height:8), FilledButton(onPressed:_submitting?null:_submit, child:Text(s.t('retailer.fulfil_order'))),
        ],
        if (widget.feature == 'support') ...[
          TextField(controller:_reason, decoration:InputDecoration(labelText:s.t('retailer.support_subject'))),
          const SizedBox(height:8), TextField(controller:_docRef, minLines:3, maxLines:5, decoration:InputDecoration(labelText:s.t('retailer.support_message'))),
          const SizedBox(height:8), FilledButton(onPressed:_submitting?null:_submit, child:Text(s.t('retailer.create_ticket'))),
        ],
        if (widget.feature == 'exports') ...[
          FilledButton.icon(onPressed:_submitting?null:_submit, icon:const Icon(Icons.download), label:Text(s.t('retailer.export_report'))),
        ],
        if (widget.feature == 'kyc') ...[
          TextField(controller: _docType, decoration: InputDecoration(labelText: s.t('retailer.document_type'))),
          const SizedBox(height: 8), TextField(controller: _docRef, decoration: InputDecoration(labelText: s.t('retailer.document_reference'))),
          const SizedBox(height: 8), FilledButton(onPressed: _submitting ? null : _submit, child: Text(s.t('retailer.submit_kyc'))),
        ],
        if (widget.feature == 'score' && _data.isNotEmpty) ...[
          Card(child: ListTile(leading: const Icon(Icons.stars, color: AppColors.primary), title: Text('${_data['score'] ?? _data['trust_score'] ?? '—'}'), subtitle: Text(s.t('retailer.trust_score')))),
          for (final entry in _data.entries.where((e) => e.key != 'score' && e.key != 'trust_score')) ListTile(title: Text(entry.key.replaceAll('_', ' ')), trailing: Text('${entry.value}')),
        ],
        if (widget.feature == 'capacity' && _data.isNotEmpty) Text('${s.t('retailer.current_capacity')}: ${_data['shelf_capacity_units'] ?? '—'}'),
        if (widget.feature == 'kyc' && _data.isNotEmpty) Text('${s.t('retailer.kyc_status')}: ${_data['status'] ?? '—'}'),
        if (widget.feature == 'offers' && _items.isEmpty && _data.isNotEmpty) ...[
          for (final offer in (_data['offers'] as List? ?? [])) _itemCard(offer, s),
        ],
        if (_loading) const LinearProgressIndicator(),
        if (_items.isEmpty && ['history','disputes','returns','offers'].contains(widget.feature) && !_loading)
          Padding(padding: const EdgeInsets.all(20), child: Text(s.t('common.empty.message'))),
        for (final item in _items) _itemCard(item, s),
        if (_cursor != null && _cursor!.isNotEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: OutlinedButton(onPressed: _loadingMore ? null : () => _load(more: true), child: _loadingMore ? const CircularProgressIndicator() : Text(s.t('common.load_more')))),
        if (widget.feature == 'reports' && _data.isNotEmpty && _items.isEmpty)
          for (final entry in _data.entries) Card(child: ListTile(title: Text(entry.key.replaceAll('_', ' ')), trailing: Text('${entry.value}'))),
      ])),
    );
  }

  Widget _itemCard(dynamic raw, dynamic s) {
    final item = raw is Map ? raw : {'value': raw};
    final title = item['product_name'] ?? item['title'] ?? item['kind'] ?? item['qr_code'] ?? item['id'] ?? item['name'] ?? s.t('retailer.record');
    final subtitle = item.entries.where((e) => e.key != 'id').map((e) => '${e.key.replaceAll('_', ' ')}: ${e.value}').take(3).join(' · ');
    final paise = item['amount_paise'];
    return Card(child: ListTile(
      leading: Icon(widget.feature == 'offers' ? Icons.local_offer : widget.feature == 'returns' ? Icons.assignment_return : Icons.receipt_long),
      title: Text(title.toString()),
      subtitle: Text([if (subtitle.isNotEmpty) subtitle, if (paise is num) Money.inr(paise.toInt()).format()].join('\n')),
      isThreeLine: true,
    ));
  }
}
