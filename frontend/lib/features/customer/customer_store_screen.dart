import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../auth/state/auth_controller.dart';

class CustomerStoreScreen extends ConsumerStatefulWidget {
  const CustomerStoreScreen({super.key});

  @override
  ConsumerState<CustomerStoreScreen> createState() => _CustomerStoreScreenState();
}

class _CustomerStoreScreenState extends ConsumerState<CustomerStoreScreen> {
  List<Map<String, dynamic>> _retailers = [];
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _cart = [];
  List<Map<String, dynamic>> _orders = [];
  String? _retailerId;
  String _fulfilment = 'delivery';
  String _paymentStatus = '';
  String? _paymentUrl;
  String _paymentMode = 'mock';
  String? _orderId;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  final _address = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _rows(dynamic value) => value is List
      ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : <Map<String, dynamic>>[];

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      final stores = await api.get('/customer/retailers');
      final cart = await api.get('/customer/cart');
      final orders = await api.get('/customer/orders');
      Map<String, dynamic>? currentOrder;
      if (_orderId != null) {
        currentOrder = await api.get('/customer/orders/$_orderId');
      }
      final retailers = _rows(stores['items']);
      final cartItems = _rows(cart['items']);
      final selected = _retailerId ?? cart['retailer_id']?.toString();
      List<Map<String, dynamic>> products = [];
      if (selected != null && selected.isNotEmpty) {
        final catalog = await api.get('/customer/catalog',
            query: {'retailer_id': selected});
        products = _rows(catalog['items']);
      }
      if (!mounted) return;
      setState(() {
        _retailers = retailers;
        _cart = cartItems;
        _orders = _rows(orders['items']);
        if (currentOrder != null) {
          _paymentStatus = currentOrder['payment_status']?.toString() ?? _paymentStatus;
        }
        _retailerId = selected;
        _products = products;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ApiException ? e.code : 'Could not load store.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectRetailer(String? value) async {
    if (value == null) return;
    if (_cart.isNotEmpty && _retailerId != null && _retailerId != value) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Change store?'),
          content: const Text('Changing stores will clear the items currently in your cart.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep cart')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear and change')),
          ],
        ),
      );
      if (replace != true) return;
      await ref.read(apiClientProvider).delete('/customer/cart');
      if (!mounted) return;
      setState(() => _cart = []);
    }
    setState(() {
      _retailerId = value;
      _products = [];
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref.read(apiClientProvider).get('/customer/catalog',
          query: {'retailer_id': value});
      if (!mounted) return;
      setState(() => _products = _rows(result['items']));
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Catalog unavailable.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveCart(Map<String, dynamic> product) async {
    final retailerId = _retailerId;
    if (retailerId == null) return;
    final productId = product['product_id'].toString();
    final items = <String, int>{};
    for (final item in _cart) {
      items[item['product_id'].toString()] = (item['quantity'] as num).toInt();
    }
    items[productId] = (items[productId] ?? 0) + 1;
    if (items[productId]! > (product['available_quantity'] as num).toInt()) {
      setState(() => _error = 'Requested quantity is not available.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(apiClientProvider).post('/customer/cart', body: {
        'retailer_id': retailerId,
        'items': items.entries
            .map((e) => {'product_id': e.key, 'quantity': e.value})
            .toList(),
      });
      final result = await ref.read(apiClientProvider).get('/customer/cart');
      if (mounted) setState(() => _cart = _rows(result['items']));
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Cart update failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty) return;
    if (_fulfilment == 'delivery' && _address.text.trim().length < 8) {
      setState(() => _error = 'Enter a complete delivery address.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      const action = 'customer-checkout';
      final key = await ref.read(idempotencyKeysProvider).keyFor(action);
      final result = await ref.read(apiClientProvider).post('/customer/checkout',
          idempotencyKey: key,
          body: {
            'fulfilment': _fulfilment,
            if (_fulfilment == 'delivery') 'delivery_address': _address.text.trim(),
          });
      await ref.read(idempotencyKeysProvider).complete(action);
      final id = result['order_id']?.toString();
      final payment = result['payment'] is Map
          ? Map<String, dynamic>.from(result['payment'] as Map)
          : <String, dynamic>{};
      if (mounted) {
        setState(() {
          _orderId = id;
          _paymentStatus = payment['status']?.toString() ?? 'pending';
          _paymentUrl = result['payment_url']?.toString();
          _paymentMode = result['mode']?.toString() ?? 'mock';
          _cart = [];
        });
      }
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Checkout failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPayment() async {
    final value = _paymentUrl;
    if (value == null || value.isEmpty) return;
    final ok = await launchUrl(Uri.parse(value), mode: LaunchMode.externalApplication);
    if (!ok && mounted) setState(() => _error = 'Could not open the secure payment page.');
  }

  Future<void> _mockPayment(String outcome) async {
    final id = _orderId;
    if (id == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final action = 'customer-payment-$id-$outcome';
      final key = await ref.read(idempotencyKeysProvider).keyFor(action);
      final result = await ref.read(apiClientProvider).post(
        '/customer/orders/$id/payment/mock',
        idempotencyKey: key,
        body: {'outcome': outcome},
      );
      await ref.read(idempotencyKeysProvider).complete(action);
      if (mounted) {
        setState(() {
          _paymentStatus = result['payment_status']?.toString() ?? outcome;
        });
      }
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.code : 'Payment action failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _money(dynamic paise) {
    final value = paise is num ? paise.toInt() : int.tryParse('$paise') ?? 0;
    return '₹${(value / 100).toStringAsFixed(2)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Demandly Store'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Sign out',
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
            Text('Shop verified local products',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text('Live stock from approved Demandly retailers.',
                style: Theme.of(context).textTheme.bodyMedium),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Card(
                color: AppColors.sand,
                child: ListTile(
                  leading: const Icon(Icons.error_outline, color: AppColors.danger),
                  title: Text(_error!),
                ),
              ),
            ],
            if (_loading) const LinearProgressIndicator(),
            const SizedBox(height: 16),
            Text('Choose a store', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _retailers.any((r) => r['id']?.toString() == _retailerId)
                  ? _retailerId
                  : null,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'Select an approved retailer',
              ),
              items: _retailers.map((r) => DropdownMenuItem<String>(
                value: r['id'].toString(),
                child: Text('${r['shop_name']} · ${r['city'] ?? r['pincode'] ?? ''}'),
              )).toList(),
              onChanged: _busy ? null : _selectRetailer,
            ),
            const SizedBox(height: 16),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: _retailerId == null || _products.isEmpty
                  ? Card(
                      key: const ValueKey('empty-catalog'),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            const Icon(Icons.inventory_2_outlined, size: 42,
                                color: AppColors.mutedText),
                            const SizedBox(height: 10),
                            Text(
                              _retailerId == null
                                  ? 'No approved stores with available stock yet.'
                                  : 'This store has no available products right now.',
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    )
                  : Column(
                      key: ValueKey(_retailerId),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Available products',
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        for (final product in _products)
                          Card(
                            child: ListTile(
                              leading: const CircleAvatar(
                                backgroundColor: AppColors.sand,
                                child: Icon(Icons.shopping_bag_outlined,
                                    color: AppColors.primary),
                              ),
                              title: Text(product['name']?.toString() ?? ''),
                              subtitle: Text(
                                '${product['brand_name'] ?? ''} · ${product['available_quantity']} available',
                              ),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(_money(product['mrp_paise']),
                                      style: const TextStyle(fontWeight: FontWeight.w700)),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _busy ? null : () => _saveCart(product),
                                    icon: const Icon(Icons.add_circle_outline),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 16),
            Text('Your cart (${_cart.length} items)',
                style: Theme.of(context).textTheme.titleMedium),
            if (_cart.isEmpty)
              const Card(child: ListTile(
                leading: Icon(Icons.shopping_cart_outlined),
                title: Text('Your cart is empty'),
              ))
            else ...[
              for (final item in _cart)
                Card(
                  child: ListTile(
                    title: Text(item['name']?.toString() ?? ''),
                    subtitle: Text('Qty: ${item['quantity']}'),
                    trailing: Text(_money(item['line_total_paise'])),
                  ),
                ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _fulfilment,
                decoration: const InputDecoration(labelText: 'Fulfilment'),
                items: const [
                  DropdownMenuItem(value: 'delivery', child: Text('Home delivery')),
                  DropdownMenuItem(value: 'pickup', child: Text('Store pickup')),
                ],
                onChanged: _busy ? null : (v) => setState(() => _fulfilment = v ?? 'delivery'),
              ),
              if (_fulfilment == 'delivery') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _address,
                  minLines: 2,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Delivery address',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _checkout,
                icon: const Icon(Icons.lock_outline),
                label: Text(_busy ? 'Please wait…' : 'Checkout'),
              ),
            ],
            if (_orderId != null) ...[
              const SizedBox(height: 18),
              Card(
                color: AppColors.sand,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Order created',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      SelectableText(_orderId!),
                      Text('Payment status: $_paymentStatus'),
                      if (_paymentStatus == 'pending' && _paymentMode == 'live') ...[
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _busy ? null : _openPayment,
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('Open secure Razorpay checkout'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh payment status'),
                        ),
                      ],
                      if (_paymentStatus == 'pending' && _paymentMode == 'mock') ...[
                        const SizedBox(height: 12),
                        const Text('Mock payment testing is enabled for this environment.'),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: _busy ? null : () => _mockPayment('success'),
                              child: const Text('Simulate success'),
                            ),
                            OutlinedButton(
                              onPressed: _busy ? null : () => _mockPayment('failure'),
                              child: const Text('Simulate failure'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
            Text('Your orders', style: Theme.of(context).textTheme.titleMedium),
            if (_orders.isEmpty)
              const Card(child: ListTile(
                leading: Icon(Icons.receipt_long_outlined),
                title: Text('No orders yet'),
              ))
            else
              for (final order in _orders)
                Card(
                  child: ListTile(
                    title: Text('Order ${order['id']}'),
                    subtitle: Text(
                      '${order['status']} · payment ${order['payment_status'] ?? 'pending'} · ${order['fulfillment_status'] ?? 'awaiting payment'}',
                    ),
                    trailing: Text(_money(order['total_paise'])),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
