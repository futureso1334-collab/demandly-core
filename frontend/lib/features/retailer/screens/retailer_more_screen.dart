import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../account/account_screens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../auth/state/auth_controller.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/config/app_config.dart';
import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/state_views.dart';

/// Retailer tools not placed in the five-item primary navigation.
/// Every visible feature is backed by an authenticated backend endpoint; this
/// screen never substitutes seeded demo data when an API request fails.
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
      ('retailer.kyc', Icons.verified_user_outlined, 'kyc'),
      ('retailer.orders', Icons.shopping_bag_outlined, 'orders'),
      ('retailer.finance', Icons.account_balance_outlined, 'finance'),
      ('retailer.support_center', Icons.support_agent, 'support'),
      ('retailer.report_exports', Icons.download_outlined, 'exports'),
      ('portal.notifications', Icons.notifications_outlined, 'notifications'),
      ('portal.profile', Icons.person_outline, 'profile'),
    ];
    if (!AppConfig.financeEnabled) entries.removeWhere((item) => item.$3 == 'finance');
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
            builder: (_) => item.$3 == 'profile'
                ? const ProfileScreen()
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
  bool _loading = true, _submitting = false, _loadingMore = false;
  String? _error, _cursor, _orderActionId;
  bool _kycConsent = false;
  Map<String, dynamic> _data = {};
  List<dynamic> _items = [];

  String get _path => switch (widget.feature) {
    'history' => '/units/${Uri.encodeComponent(_qr.text.trim())}/history',
    'returns' => '/retailer/history',
    'disputes' => '/disputes',
    'kyc' => '/retailer/kyc',
    'capacity' => '/retailer/capacity',
    'score' => '/retailer/score',
    'orders' => '/orders',
    'finance' => '/finance/offers',
    'support' => '/support/tickets',
    'exports' => '/reports/retailer/daily',
    'notifications' => '/notifications',
    'profile' => '/me',
    _ => '/reports/retailer/daily',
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
    setState(() {
      if (more) { _loadingMore = true; }
      else { _loading = true; _error = null; _cursor = null; _items = []; _data = {}; }
    });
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
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'UNKNOWN');
    } finally {
      if (mounted) setState(() { _loading = false; _loadingMore = false; });
    }
  }

  Future<void> _lookupHistory() async {
    if (_qr.text.trim().isEmpty) return;
    await _load();
  }

  Future<void> _submit() async {
    final api = ref.read(apiClientProvider);
    final feature = widget.feature;
    setState(() => _submitting = true);
    try {
      if (feature == 'disputes') {
        final reason = _reason.text.trim();
        if (reason.length < 3) throw const ApiException('BAD_REQUEST', 'Reason is required');
        final photoUrl = _photoUrl.text.trim();
        if (photoUrl.isNotEmpty && !photoUrl.startsWith('https://')) {
          throw const ApiException('BAD_REQUEST', 'Photo URL must use HTTPS');
        }
        await api.post('/disputes', body: {
          if (_qr.text.trim().isNotEmpty) 'qr_code': _qr.text.trim(),
          'reason': reason,
          if (photoUrl.isNotEmpty) 'photo_url': photoUrl,
        });
      } else if (feature == 'kyc') {
        if (!_kycConsent) throw const ApiException('BAD_REQUEST', 'Explicit KYC consent is required');
        final docType = _docType.text.trim().toLowerCase();
        const allowed = {'aadhaar', 'pan', 'gstin', 'shop_license', 'bank'};
        if (!allowed.contains(docType)) throw const ApiException('BAD_REQUEST', 'Choose a supported document type');
        final last4 = _docRef.text.trim().toUpperCase();
        if (last4.isNotEmpty && !RegExp(r'^[0-9A-Z]{4}$').hasMatch(last4)) {
          throw const ApiException('BAD_REQUEST', 'Enter only the final four characters, not the full document number');
        }
        await api.post('/retailer/kyc', body: {
          'doc_type': docType,
          'consent': true,
          if (last4.isNotEmpty) 'last4': last4,
        });
      } else if (feature == 'orders') {
        final orderId = _reason.text.trim();
        final otp = _docRef.text.trim();
        if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(orderId) || !RegExp(r'^[0-9]{6}$').hasMatch(otp)) {
          throw const ApiException('BAD_REQUEST', 'Enter the order ID and six-digit customer pickup OTP');
        }
        _orderActionId ??= const Uuid().v4();
        await api.post('/orders/fulfil', body: {'order_id': orderId, 'otp': otp}, idempotencyKey: _orderActionId);
        _orderActionId = null;
      } else if (feature == 'support') {
        final subject = _reason.text.trim(), message = _docRef.text.trim();
        if (subject.length < 3 || message.isEmpty) throw const ApiException('BAD_REQUEST', 'Subject and message are required');
        await api.post('/support/tickets', body: {'subject': subject, 'message': message});
      } else if (feature == 'exports') {
        await api.post('/exports', body: {'kind': 'report', 'params': {'scope': 'retailer', 'period': 'last_7_days'}});
      }
      if (mounted) {
        _reason.clear(); _qr.clear(); _photoUrl.clear(); _docType.clear(); _docRef.clear(); _kycConsent = false;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ref.read(stringsProvider).t('retailer.saved_success'))));
        await _load();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? ref.read(stringsProvider).t('error.${e.code}') : e.toString())));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final titleKey = switch (widget.feature) {
      'history' => 'retailer.unit_history', 'returns' => 'retailer.returns',
      'disputes' => 'retailer.disputes_claims', 'kyc' => 'retailer.kyc',
      'capacity' => 'retailer.shelf_capacity', 'score' => 'retailer.trust_score',
      'orders'=>'retailer.orders', 'finance'=>'retailer.finance', 'support'=>'retailer.support_center', 'exports'=>'retailer.report_exports', 'notifications'=>'portal.notifications', 'profile'=>'portal.profile', _ => 'retailer.reports',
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
            const SizedBox(height: 8), TextField(controller: _photoUrl, decoration: InputDecoration(labelText: s.t('retailer.photo_https_url'), helperText: s.t('retailer.photo_upload_note'))),
          ],
          const SizedBox(height: 8), FilledButton(onPressed: _submitting ? null : _submit, child: Text(s.t(widget.feature == 'returns' ? 'retailer.request_return' : 'retailer.submit_dispute'))),
        ],
        if (widget.feature == 'orders') ...[
          TextField(controller:_reason, onChanged: (_) => _orderActionId = null, decoration:const InputDecoration(labelText:'Order ID (UUID)')),
          const SizedBox(height:8), TextField(controller:_docRef, onChanged: (_) => _orderActionId = null, keyboardType:TextInputType.number, maxLength:6, decoration:const InputDecoration(labelText:'Customer pickup OTP')),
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
          TextField(controller: _docType, decoration: const InputDecoration(labelText: 'Document type: aadhaar, pan, gstin, shop_license or bank')),
          const SizedBox(height: 8), TextField(controller: _docRef, maxLength:4, decoration: const InputDecoration(labelText: 'Last 4 characters only (optional)')),
          CheckboxListTile(value: _kycConsent, onChanged: (value) => setState(() => _kycConsent = value ?? false), contentPadding: EdgeInsets.zero, title: const Text('I consent to processing this KYC submission')),
          const SizedBox(height: 8), FilledButton(onPressed: _submitting ? null : _submit, child: Text(s.t('retailer.submit_kyc'))),
        ],
        if (widget.feature == 'score' && _data.isNotEmpty) ...[
          Card(child: ListTile(leading: const Icon(Icons.stars, color: AppColors.primary), title: Text('${_data['score'] ?? '—'}'), subtitle: Text(s.t('retailer.trust_score')))),
          for (final key in ['scan_accuracy','availability','conversion','payment','damage_returns','feedback','computed_at']) if (_data[key] != null) ListTile(title: Text(key.replaceAll('_', ' ')), trailing: Text('${_data[key]}')),
        ],
        if (widget.feature == 'capacity' && _data.isNotEmpty) Text('${s.t('retailer.current_capacity')}: ${_data['shelf_capacity_units'] ?? '—'} · Used: ${_data['used_units'] ?? '—'}'),
        if (widget.feature == 'kyc' && _data.isNotEmpty) Text('${s.t('retailer.kyc_status')}: ${_data['status'] ?? '—'}'),
        if (_loading) const LinearProgressIndicator(),
        if (_items.isEmpty && ['history','disputes','returns','orders','finance','support','exports','notifications','kyc'].contains(widget.feature) && !_loading)
          Padding(padding: const EdgeInsets.all(20), child: Text(s.t('common.empty.message'))),
        for (final item in _items) _itemCard(item, s),
        if (_cursor != null && _cursor!.isNotEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: OutlinedButton(onPressed: _loadingMore ? null : () => _load(more: true), child: _loadingMore ? const CircularProgressIndicator() : Text(s.t('common.load_more')))),
      ])),
    );
  }

  Widget _itemCard(dynamic raw, dynamic s) {
    final item = raw is Map ? raw : {'value': raw};
    final title = item['product_name'] ?? item['title'] ?? item['kind'] ?? item['qr_code'] ?? item['id'] ?? item['name'] ?? s.t('retailer.record');
    final subtitle = item.entries.where((e) => e.key != 'id').map((e) => '${e.key.replaceAll('_', ' ')}: ${e.value}').take(3).join(' · ');
    final paise = item['amount_paise'];
    return Card(child: ListTile(
      leading: Icon(widget.feature == 'returns' ? Icons.assignment_return : Icons.receipt_long),
      title: Text(title.toString()),
      subtitle: Text([if (subtitle.isNotEmpty) subtitle, if (paise is num) Money.inr(paise.toInt()).format()].join('\n')),
      isThreeLine: true,
    ));
  }
}
