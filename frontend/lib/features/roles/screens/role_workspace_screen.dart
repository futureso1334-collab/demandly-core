import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/state/auth_controller.dart';

class RoleWorkspaceScreen extends ConsumerStatefulWidget {
  const RoleWorkspaceScreen({super.key, required this.role});
  final String role;

  @override
  ConsumerState<RoleWorkspaceScreen> createState() => _RoleWorkspaceScreenState();
}

class _RoleWorkspaceScreenState extends ConsumerState<RoleWorkspaceScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<Map<String, dynamic>> _brands = [];
  List<Map<String, dynamic>> _retailers = [];
  List<Map<String, dynamic>> _partners = [];
  List<Map<String, dynamic>> _approvedPartners = [];
  List<Map<String, dynamic>> _approvedRetailers = [];
  List<Map<String, dynamic>> _riders = [];
  List<Map<String, dynamic>> _pendingRiders = [];
  List<Map<String, dynamic>> _dispatches = [];
  List<Map<String, dynamic>> _jobs = [];
  List<Map<String, dynamic>> _commissions = [];
  List<Map<String, dynamic>> _payouts = [];
  String? _selectedPartner;
  String? _selectedRider;
  final _payoutAmount = TextEditingController();
  final _reportEmail = TextEditingController();
  String? _reportDeliveryId;
  final Map<String, TextEditingController> _commissionInputs = {};

  List<Map<String, dynamic>> _rows(dynamic value) => value is List
      ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _payoutAmount.dispose();
    _reportEmail.dispose();
    for (final c in _commissionInputs.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      if (widget.role == 'admin') {
        final results = await Future.wait([
          api.get('/admin/approvals', query: {'status': 'pending'}),
          api.get('/admin/approvals', query: {'status': 'approved'}),
          api.get('/admin/riders'),
          api.get('/admin/order-dispatches'),
        ]);
        if (!mounted) return;
        setState(() {
          _brands = _rows(results[0]['brands']);
          _retailers = _rows(results[0]['retailers']);
          _partners = _rows(results[0]['partners']);
          _approvedRetailers = _rows(results[1]['retailers']);
          _approvedPartners = _rows(results[1]['partners']);
          final allRiders = _rows(results[2]['items']);
          _riders = allRiders.where((r) => r['active'] == true).toList();
          _pendingRiders = allRiders.where((r) => r['active'] != true).toList();
          _dispatches = _rows(results[3]['items']);
          _selectedRider ??= _riders.isNotEmpty ? _riders.first['user_id']?.toString() : null;
          _selectedPartner ??= _approvedPartners.isNotEmpty ? _approvedPartners.first['id']?.toString() : null;
        });
      } else if (widget.role == 'partner') {
        final results = await Future.wait([
          api.get('/partner/retailers'),
          api.get('/partner/commissions'),
          api.get('/partner/payouts'),
        ]);
        if (!mounted) return;
        setState(() {
          _retailers = _rows(results[0]['items']);
          _commissions = _rows(results[1]['items']);
          _payouts = _rows(results[2]['items']);
        });
      } else if (widget.role == 'rider') {
        final result = await api.get('/rider/jobs');
        if (!mounted) return;
        setState(() => _jobs = _rows(result['items']));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ApiException ? e.code : 'Unable to load workspace.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _approve(String type, String id) async {
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).patch('/admin/$type/$id',
          body: {'status': 'approved'});
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Approval failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _assignPartner(String retailerId) async {
    final partnerId = _selectedPartner;
    if (partnerId == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).post('/admin/retailers/$retailerId/partner',
          body: {'partner_user_id': partnerId});
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Partner assignment failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveCommission(Map<String, dynamic> partner) async {
    final id = partner['id'].toString();
    final bps = int.tryParse(_commissionInputs[id]?.text.trim() ?? '');
    if (bps == null || bps < 0 || bps > 10000) {
      setState(() => _error = 'Commission must be between 0 and 10000 basis points.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).patch('/admin/partners/$id/commission',
          body: {'commission_bps': bps});
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Commission update failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approveRider(String riderId) async {
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).patch('/admin/riders/$riderId',
          body: {'active': true});
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Rider approval failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _assignRider(String dispatchId) async {
    final riderId = _selectedRider;
    if (riderId == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).post('/admin/order-dispatches/$dispatchId/assign',
          body: {'rider_user_id': riderId});
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Rider assignment failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendTestReport() async {
    final email = _reportEmail.text.trim();
    if (!email.contains('@') || !email.contains('.')) {
      setState(() => _error = 'Enter a valid recipient email address.');
      return;
    }
    setState(() => _busy = true);
    try {
      const action = 'admin-report-email-test';
      final key = await ref.read(idempotencyKeysProvider).keyFor(action);
      final result = await ref.read(apiClientProvider).post(
        '/admin/reports/test-email',
        idempotencyKey: key,
        body: {'to': email, 'period': 'daily'},
      );
      await ref.read(idempotencyKeysProvider).complete(action);
      if (mounted) setState(() => _reportDeliveryId = result['provider_id']?.toString());
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Report email test failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestPayout() async {
    final rupees = double.tryParse(_payoutAmount.text.trim());
    if (rupees == null || rupees <= 0) {
      setState(() => _error = 'Enter a valid payout amount.');
      return;
    }
    setState(() => _busy = true);
    try {
      final action = 'partner-payout-${rupees.toStringAsFixed(2)}';
      final key = await ref.read(idempotencyKeysProvider).keyFor(action);
      await ref.read(apiClientProvider).post('/partner/payouts',
          idempotencyKey: key,
          body: {'amount_paise': (rupees * 100).round()});
      await ref.read(idempotencyKeysProvider).complete(action);
      _payoutAmount.clear();
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Payout request failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickup(Map<String, dynamic> job) async {
    final id = job['dispatch_id'].toString();
    setState(() => _busy = true);
    try {
      final action = 'rider-pickup-$id';
      final key = await ref.read(idempotencyKeysProvider).keyFor(action);
      await ref.read(apiClientProvider).post('/rider/jobs/$id/pickup',
          idempotencyKey: key);
      await ref.read(idempotencyKeysProvider).complete(action);
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Pickup failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deliver(Map<String, dynamic> job) async {
    final id = job['dispatch_id'].toString();
    final controller = TextEditingController();
    final otp = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm delivery'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          maxLength: 6,
          decoration: const InputDecoration(labelText: 'Customer delivery OTP'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Complete delivery')),
        ],
      ),
    );
    if (otp == null || otp.length != 6) {
      controller.dispose();
      return;
    }
    setState(() => _busy = true);
    try {
      final action = 'rider-deliver-$id';
      final key = await ref.read(idempotencyKeysProvider).keyFor(action);
      await ref.read(apiClientProvider).post('/rider/jobs/$id/deliver',
          idempotencyKey: key, body: {'otp': otp});
      await ref.read(idempotencyKeysProvider).complete(action);
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Delivery confirmation failed.');
    } finally {
      controller.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  String _money(dynamic paise) {
    final n = paise is num ? paise.toInt() : int.tryParse('$paise') ?? 0;
    return '₹${(n / 100).toStringAsFixed(2)}';
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (widget.role) {
      'admin' => 'Operations control',
      'partner' => 'Partner workspace',
      _ => 'Rider workspace',
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(onPressed: _loading || _busy ? null : _load,
              icon: const Icon(Icons.refresh)),
          IconButton(
            onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Card(color: AppColors.sand, child: ListTile(
                leading: const Icon(Icons.error_outline, color: AppColors.danger),
                title: Text(_error!),
              )),
            if (widget.role == 'admin') ..._adminView(),
            if (widget.role == 'partner') ..._partnerView(),
            if (widget.role == 'rider') ..._riderView(),
          ],
        ),
      ),
    );
  }

  List<Widget> _adminView() => [
    Text('Pending brand approvals', style: Theme.of(context).textTheme.titleMedium),
    if (_brands.isEmpty) const _EmptyLine('No pending brands'),
    for (final item in _brands)
      Card(child: ListTile(
        title: Text(item['name']?.toString() ?? ''),
        subtitle: Text(item['owner_name']?.toString() ?? ''),
        trailing: TextButton(
          onPressed: _busy ? null : () => _approve('brands', item['id'].toString()),
          child: const Text('Approve'),
        ),
      )),
    const SizedBox(height: 16),
    Text('Pending retailer approvals', style: Theme.of(context).textTheme.titleMedium),
    if (_retailers.isEmpty) const _EmptyLine('No pending retailers'),
    for (final item in _retailers)
      Card(child: ListTile(
        title: Text(item['shop_name']?.toString() ?? ''),
        subtitle: Text(item['owner_name']?.toString() ?? ''),
        trailing: TextButton(
          onPressed: _busy ? null : () => _approve('retailers', item['id'].toString()),
          child: const Text('Approve'),
        ),
      )),
    const SizedBox(height: 16),
    Text('Pending partner approvals', style: Theme.of(context).textTheme.titleMedium),
    if (_partners.isEmpty) const _EmptyLine('No pending partners'),
    for (final item in _partners)
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(item['name']?.toString() ?? '', style: Theme.of(context).textTheme.titleMedium),
            Text(item['owner_name']?.toString() ?? ''),
            TextFormField(
              controller: _commissionInputs.putIfAbsent(
                item['id'].toString(),
                () => TextEditingController(text: item['commission_bps']?.toString() ?? '0'),
              ),
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Commission (basis points)'),
            ),
            Wrap(spacing: 8, children: [
              OutlinedButton(
                onPressed: _busy ? null : () => _saveCommission(item),
                child: const Text('Save commission'),
              ),
              FilledButton(
                onPressed: _busy ? null : () => _approve('partners', item['id'].toString()),
                child: const Text('Approve partner'),
              ),
            ]),
          ]),
        ),
      ),
    const SizedBox(height: 16),
    Text('Assign partners to approved retailers', style: Theme.of(context).textTheme.titleMedium),
    if (_approvedPartners.isEmpty)
      const _EmptyLine('Approve a partner before assigning retailers'),
    if (_approvedPartners.isNotEmpty)
      DropdownButtonFormField<String>(
        value: _selectedPartner,
        decoration: const InputDecoration(labelText: 'Approved partner'),
        items: _approvedPartners.map((p) =>
          DropdownMenuItem(value: p['id'].toString(), child: Text(p['name'].toString()))).toList(),
        onChanged: _busy ? null : (v) => setState(() => _selectedPartner = v),
      ),
    for (final item in _approvedRetailers)
      Card(child: ListTile(
        title: Text(item['shop_name']?.toString() ?? ''),
        trailing: TextButton(
          onPressed: _busy ? null : () => _assignPartner(item['id'].toString()),
          child: const Text('Assign partner'),
        ),
      )),
    const SizedBox(height: 16),
    const SizedBox(height: 16),
    Text('Pending rider approvals', style: Theme.of(context).textTheme.titleMedium),
    if (_pendingRiders.isEmpty) const _EmptyLine('No pending rider approvals'),
    for (final rider in _pendingRiders)
      Card(child: ListTile(
        title: Text(rider['name']?.toString() ?? 'Rider'),
        subtitle: Text(rider['user_id'].toString()),
        trailing: TextButton(
          onPressed: _busy ? null : () => _approveRider(rider['user_id'].toString()),
          child: const Text('Activate rider'),
        ),
      )),
    const SizedBox(height: 16),
    Text('Resend report delivery test', style: Theme.of(context).textTheme.titleMedium),
    TextField(
      controller: _reportEmail,
      keyboardType: TextInputType.emailAddress,
      decoration: const InputDecoration(
        labelText: 'Test recipient email',
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 8),
    FilledButton(
      onPressed: _busy ? null : _sendTestReport,
      child: const Text('Send real report email'),
    ),
    if (_reportDeliveryId != null)
      SelectableText('Resend provider ID: $_reportDeliveryId'),
    Text('Order dispatches', style: Theme.of(context).textTheme.titleMedium),
    if (_dispatches.isEmpty) const _EmptyLine('No dispatches waiting for rider assignment'),
    if (_riders.isNotEmpty)
      DropdownButtonFormField<String>(
        value: _selectedRider,
        decoration: const InputDecoration(labelText: 'Active rider'),
        items: _riders.map((r) => DropdownMenuItem(
          value: r['user_id'].toString(),
          child: Text(r['name']?.toString() ?? r['user_id'].toString()),
        )).toList(),
        onChanged: _busy ? null : (v) => setState(() => _selectedRider = v),
      ),
    for (final item in _dispatches)
      Card(child: ListTile(
        title: Text(item['shop_name']?.toString() ?? 'Retailer dispatch'),
        subtitle: Text('${item['order_id']} · ${item['dispatch_status']}'),
        trailing: item['dispatch_status'] == 'created'
            ? TextButton(
                onPressed: _busy || _riders.isEmpty ? null : () => _assignRider(item['dispatch_id'].toString()),
                child: const Text('Assign rider'),
              )
            : Text(item['rider_name']?.toString() ?? 'Assigned'),
      )),
  ];

  List<Widget> _partnerView() => [
    Text('Assigned retailers', style: Theme.of(context).textTheme.titleMedium),
    if (_retailers.isEmpty) const _EmptyLine('No retailers assigned yet'),
    for (final r in _retailers)
      Card(child: ListTile(
        title: Text(r['shop_name']?.toString() ?? ''),
        subtitle: Text('${r['city'] ?? ''} · ${r['pincode'] ?? ''}'),
        trailing: Icon(r['onboarded'] == true ? Icons.verified : Icons.pending_outlined),
      )),
    const SizedBox(height: 16),
    Text('Commission ledger', style: Theme.of(context).textTheme.titleMedium),
    if (_commissions.isEmpty) const _EmptyLine('No commissions recorded yet'),
    for (final c in _commissions)
      Card(child: ListTile(
        title: Text(c['source_type']?.toString() ?? 'Commission'),
        subtitle: Text(c['source_id']?.toString() ?? ''),
        trailing: Text(_money(c['amount_paise'])),
      )),
    const SizedBox(height: 16),
    Text('Request payout', style: Theme.of(context).textTheme.titleMedium),
    TextField(
      controller: _payoutAmount,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: const InputDecoration(
        labelText: 'Amount in rupees',
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 8),
    FilledButton(
      onPressed: _busy ? null : _requestPayout,
      child: const Text('Request payout'),
    ),
    const SizedBox(height: 16),
    Text('Payout history', style: Theme.of(context).textTheme.titleMedium),
    if (_payouts.isEmpty) const _EmptyLine('No payout requests yet'),
    for (final p in _payouts)
      Card(child: ListTile(
        title: Text(_money(p['amount_paise'])),
        subtitle: Text(p['requested_at']?.toString() ?? ''),
        trailing: Text(p['status']?.toString() ?? ''),
      )),
  ];

  List<Widget> _riderView() => [
    Text('Assigned deliveries', style: Theme.of(context).textTheme.titleMedium),
    if (_jobs.isEmpty) const _EmptyLine('No deliveries assigned to you'),
    for (final job in _jobs)
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(job['shop_name']?.toString() ?? 'Pickup location',
                style: Theme.of(context).textTheme.titleMedium),
            Text(job['pickup_address']?.toString() ?? ''),
            const SizedBox(height: 4),
            Text('Order ${job['order_id']} · ${_money(job['total_paise'])}'),
            Text(job['delivery_address']?.toString() ?? ''),
            const SizedBox(height: 8),
            if (job['dispatch_status'] == 'assigned')
              FilledButton(
                onPressed: _busy ? null : () => _pickup(job),
                child: const Text('Confirm pickup'),
              ),
            if (job['dispatch_status'] == 'picked_up')
              FilledButton(
                onPressed: _busy ? null : () => _deliver(job),
                child: const Text('Complete delivery with OTP'),
              ),
            if (job['dispatch_status'] == 'delivered')
              const Chip(label: Text('Delivered')),
          ]),
        ),
      ),
  ];
}

class _EmptyLine extends StatelessWidget {
  const _EmptyLine(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}
