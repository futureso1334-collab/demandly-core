import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';

class RetailerOrdersScreen extends ConsumerStatefulWidget {
  const RetailerOrdersScreen({super.key});

  @override
  ConsumerState<RetailerOrdersScreen> createState() => _RetailerOrdersScreenState();
}

class _RetailerOrdersScreenState extends ConsumerState<RetailerOrdersScreen> {
  List<Map<String, dynamic>> _orders = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  List<Map<String, dynamic>> _rows(dynamic value) => value is List
      ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(apiClientProvider).get('/retailer/customer-orders');
      if (mounted) setState(() => _orders = _rows(result['items']));
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Unable to load orders.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _advance(Map<String, dynamic> order, String status) async {
    final id = order['id'].toString();
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).patch(
        '/retailer/customer-orders/$id/fulfillment',
        body: {'status': status},
      );
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Order update failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dispatch(Map<String, dynamic> order) async {
    final id = order['id'].toString();
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).post('/retailer/customer-orders/$id/dispatch');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Dispatch creation failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _completePickup(Map<String, dynamic> order) async {
    final id = order['id'].toString();
    final controller = TextEditingController();
    final otp = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Complete customer pickup'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          maxLength: 6,
          decoration: const InputDecoration(labelText: 'Customer OTP'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Complete pickup')),
        ],
      ),
    );
    if (otp == null || otp.length != 6) {
      controller.dispose();
      return;
    }
    setState(() => _busy = true);
    try {
      final action = 'retailer-pickup-$id';
      final key = await ref.read(idempotencyKeysProvider).keyFor(action);
      await ref.read(apiClientProvider).post('/orders/fulfil',
          idempotencyKey: key, body: {'order_id': id, 'otp': otp});
      await ref.read(idempotencyKeysProvider).complete(action);
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Pickup completion failed.');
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Customer orders', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Card(color: AppColors.sand, child: ListTile(
              leading: const Icon(Icons.error_outline, color: AppColors.danger),
              title: Text(_error!),
            )),
          if (!_loading && _orders.isEmpty)
            const Card(child: ListTile(
              leading: Icon(Icons.receipt_long_outlined),
              title: Text('No paid customer orders yet'),
            )),
          for (final order in _orders)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Order ${order['id']}',
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text('${order['fulfilment']} · ${_money(order['total_paise'])}'),
                    Text('Order status: ${order['status']} · Fulfillment: ${order['fulfillment_status']}'),
                    const SizedBox(height: 8),
                    if (order['fulfillment_status'] == 'awaiting_payment')
                      FilledButton(
                        onPressed: _busy ? null : () => _advance(order, 'accepted'),
                        child: const Text('Accept order'),
                      ),
                    if (order['fulfillment_status'] == 'accepted')
                      FilledButton(
                        onPressed: _busy ? null : () => _advance(order, 'preparing'),
                        child: const Text('Start preparing'),
                      ),
                    if (order['fulfillment_status'] == 'preparing')
                      FilledButton(
                        onPressed: _busy ? null : () => _advance(order, 'ready'),
                        child: const Text('Mark ready'),
                      ),
                    if (order['fulfillment_status'] == 'ready' && order['fulfilment'] == 'delivery')
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _dispatch(order),
                        icon: const Icon(Icons.local_shipping_outlined),
                        label: const Text('Create delivery dispatch'),
                      ),
                    if (order['fulfillment_status'] == 'ready' && order['fulfilment'] == 'pickup')
                      FilledButton(
                        onPressed: _busy ? null : () => _completePickup(order),
                        child: const Text('Complete pickup with OTP'),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
