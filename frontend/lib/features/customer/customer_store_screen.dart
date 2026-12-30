import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_chip.dart';
import '../../../core/widgets/app_skeleton.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../core/widgets/demora_logo.dart';
import '../../../core/i18n/locale_controller.dart';
import 'customer_delivery_scene.dart';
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
  int _tab = 0;
  bool _cartFly = false;
  Map<String, dynamic>? _flyProduct;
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
      if (mounted) {
        setState(() {
          _cart = _rows(result['items']);
          _flyProduct = product;
          _cartFly = true;
        });
        Future<void>.delayed(const Duration(milliseconds: 650), () {
          if (mounted) setState(() => _cartFly = false);
        });
        AppToast.show(context, 'Added to your cart');
      }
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

  Widget _productImage(Map<String, dynamic> product, {double height = 112}) {
    final raw = product['image_url'] ?? product['imageUrl'] ?? product['photo_url'];
    final url = raw?.toString() ?? '';
    final tag = 'customer-product-${product['product_id'] ?? product['id'] ?? product['name']}';
    final image = url.startsWith('https://')
        ? Image.network(url, width: double.infinity, height: height, fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const Icon(Icons.inventory_2_rounded, size: 46, color: AppColors.primary))
        : const Icon(Icons.inventory_2_rounded, size: 46, color: AppColors.primary);
    return Hero(tag: tag, child: Container(
      height: height, width: double.infinity,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.sand, borderRadius: BorderRadius.circular(16)),
      child: ClipRRect(borderRadius: BorderRadius.circular(16), child: image),
    ));
  }

  Widget _productCard(Map<String, dynamic> product) {
    final available = (product['available_quantity'] as num?)?.toInt() ?? 0;
    return AppCard(
      padding: const EdgeInsets.all(14),
      onTap: () => _showProduct(product),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _productImage(product),
          const SizedBox(height: 12),
          Text(product['name']?.toString() ?? 'Product',
            maxLines: 2, overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(product['brand_name']?.toString() ?? 'Verified brand',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall),
          const Spacer(),
          Row(
            children: [
              Expanded(child: Text(_money(product['mrp_paise']),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
              IconButton.filledTonal(
                tooltip: 'Add to cart',
                onPressed: _busy || available <= 0 ? null : () => _saveCart(product),
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          AppChip(label: '$available available', selected: available > 0),
        ],
      ),
    );
  }

  void _showProduct(Map<String, dynamic> product) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 42, height: 4,
                decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(9)))),
              const SizedBox(height: 22),
              _productImage(product, height: 180),
              const SizedBox(height: 18),
              Text(product['name']?.toString() ?? 'Product', style: Theme.of(context).textTheme.headlineSmall),
              Text(product['brand_name']?.toString() ?? 'Verified brand'),
              const SizedBox(height: 12),
              Text(_money(product['mrp_paise']), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text('Available quantity: ${product['available_quantity'] ?? 0}'),
              const SizedBox(height: 18),
              AppButton(label: 'Add to cart', onPressed: _busy ? null : () {
                Navigator.pop(sheetContext);
                _saveCart(product);
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _shopTab(bool isTelugu) {
    return ListView(
      key: const PageStorageKey('customer-shop'),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      children: [
        CustomerDeliveryScene(isTelugu: isTelugu),
        const SizedBox(height: 22),
        Text(isTelugu ? 'మీ దుకాణాన్ని ఎంచుకోండి' : 'Choose your neighbourhood store',
          style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          value: _retailers.any((r) => r['id']?.toString() == _retailerId) ? _retailerId : null,
          decoration: InputDecoration(
            hintText: isTelugu ? 'ధృవీకరించిన దుకాణాన్ని ఎంచుకోండి' : 'Select an approved retailer',
            prefixIcon: const Icon(Icons.storefront_outlined),
          ),
          items: _retailers.map((r) => DropdownMenuItem<String>(
            value: r['id'].toString(),
            child: Text('${r['shop_name']} · ${r['city'] ?? r['pincode'] ?? ''}'),
          )).toList(),
          onChanged: _busy ? null : _selectRetailer,
        ),
        const SizedBox(height: 22),
        Row(children: [
          Expanded(child: Text(isTelugu ? 'మీ కోసం ఎంపిక చేసినవి' : 'Picked for you',
            style: Theme.of(context).textTheme.titleLarge)),
          Text('${_products.length} items', style: Theme.of(context).textTheme.bodySmall),
        ]),
        const SizedBox(height: 12),
        if (_loading && _products.isEmpty)
          const Wrap(spacing: 12, runSpacing: 12, children: [
            SizedBox(width: 160, height: 220, child: AppSkeleton(height: 220)),
            SizedBox(width: 160, height: 220, child: AppSkeleton(height: 220)),
          ])
        else if (_retailerId == null || _products.isEmpty)
          AppCard(child: Column(children: [
            const Icon(Icons.store_mall_directory_outlined, size: 42),
            const SizedBox(height: 10),
            Text(isTelugu ? 'స్టాక్ ఉన్న దుకాణాన్ని ఎంచుకోండి.' : 'Choose a store to explore available products.',
              textAlign: TextAlign.center),
          ]))
        else
          LayoutBuilder(builder: (context, constraints) {
            final columns = constraints.maxWidth > 760 ? 3 : constraints.maxWidth > 440 ? 2 : 2;
            final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
            return Wrap(spacing: 12, runSpacing: 12,
              children: _products.map((p) => SizedBox(width: width, height: 312, child: _productCard(p))).toList());
          }),
      ],
    );
  }

  Widget _cartTab(bool isTelugu) {
    final total = _cart.fold<int>(0, (sum, item) {
      final value = item['line_total_paise'];
      return sum + (value is num ? value.toInt() : int.tryParse('$value') ?? 0);
    });
    return ListView(
      key: const PageStorageKey('customer-cart'),
      padding: const EdgeInsets.all(18),
      children: [
        Text(isTelugu ? 'మీ కార్ట్' : 'Your cart', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 14),
        if (_cart.isEmpty)
          AppCard(child: Column(children: [
            const Icon(Icons.shopping_bag_outlined, size: 48),
            const SizedBox(height: 10),
            Text(isTelugu ? 'మీ కార్ట్ ఖాళీగా ఉంది' : 'Your cart is waiting for something good.',
              style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 14),
            AppButton(label: isTelugu ? 'షాపింగ్ కొనసాగించండి' : 'Continue shopping',
              onPressed: () => setState(() => _tab = 0)),
          ]))
        else ...[
          for (final item in _cart)
            AppCard(padding: const EdgeInsets.all(14), child: Row(children: [
              Container(width: 58, height: 58, decoration: BoxDecoration(color: AppColors.sand, borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.inventory_2_outlined)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item['name']?.toString() ?? 'Product', style: Theme.of(context).textTheme.titleMedium),
                Text('Qty: ${item['quantity']}'),
              ])),
              Text(_money(item['line_total_paise']), style: Theme.of(context).textTheme.titleMedium),
            ])),
          const SizedBox(height: 10),
          AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(isTelugu ? 'డెలివరీ వివరాలు' : 'Delivery details', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _fulfilment,
              decoration: InputDecoration(labelText: isTelugu ? 'ఆర్డర్ అందుకునే విధానం' : 'Fulfilment'),
              items: [
                DropdownMenuItem(value: 'delivery', child: Text(isTelugu ? 'హోమ్ డెలివరీ' : 'Home delivery')),
                DropdownMenuItem(value: 'pickup', child: Text(isTelugu ? 'దుకాణం నుంచి తీసుకోండి' : 'Store pickup')),
              ],
              onChanged: _busy ? null : (v) => setState(() => _fulfilment = v ?? 'delivery'),
            ),
            if (_fulfilment == 'delivery') ...[
              const SizedBox(height: 12),
              TextField(controller: _address, minLines: 2, maxLines: 3,
                decoration: InputDecoration(labelText: isTelugu ? 'డెలివరీ చిరునామా' : 'Delivery address',
                  prefixIcon: const Icon(Icons.location_on_outlined))),
            ],
            const Divider(height: 28),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(isTelugu ? 'మొత్తం' : 'Total', style: Theme.of(context).textTheme.titleLarge),
              Text(_money(total), style: Theme.of(context).textTheme.titleLarge),
            ]),
            const SizedBox(height: 16),
            AppButton(label: _busy ? 'Please wait…' : (isTelugu ? 'చెక్అవుట్‌కు వెళ్లండి' : 'Continue to checkout'),
              onPressed: _busy ? null : _checkout),
          ])),
        ],
      ],
    );
  }

  Widget _trackingTab(bool isTelugu) {
    return ListView(
      key: const PageStorageKey('customer-tracking'),
      padding: const EdgeInsets.all(18),
      children: [
        Text(isTelugu ? 'మీ ఆర్డర్లు' : 'Orders & tracking',
          style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        if (_orderId != null)
          AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(isTelugu ? 'తాజా ఆర్డర్' : 'Latest order', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            SelectableText(_orderId!),
            const SizedBox(height: 8),
            AppChip(label: 'Payment: $_paymentStatus', selected: _paymentStatus == 'paid' || _paymentStatus == 'success'),
            if (_paymentStatus == 'pending' && _paymentMode == 'mock') ...[
              const SizedBox(height: 14),
              const Text('Mock payment mode is enabled. No real Razorpay charge will be made.'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                AppButton(label: 'Simulate success', onPressed: _busy ? null : () => _mockPayment('success')),
                AppButton.outline(label: 'Simulate failure', onPressed: _busy ? null : () => _mockPayment('failure')),
              ]),
            ],
          ])),
        if (_orders.isEmpty)
          AppCard(child: Column(children: [
            const Icon(Icons.receipt_long_outlined, size: 44),
            const SizedBox(height: 8),
            Text(isTelugu ? 'ఇంకా ఆర్డర్లు లేవు' : 'Your orders will appear here.',
              textAlign: TextAlign.center),
          ]))
        else
          for (final order in _orders)
            AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('Order ${order['id']}', style: Theme.of(context).textTheme.titleMedium)),
                Text(_money(order['total_paise']), style: Theme.of(context).textTheme.titleMedium),
              ]),
              const SizedBox(height: 8),
              AppChip(label: '${order['status'] ?? 'pending'}', selected: order['status'] == 'delivered'),
              const SizedBox(height: 6),
              Text('Payment: ${order['payment_status'] ?? 'pending'} · Delivery: ${order['fulfillment_status'] ?? 'pending'}'),
            ])),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: _busy ? null : _load,
          icon: const Icon(Icons.refresh), label: Text(isTelugu ? 'స్థితిని రిఫ్రెష్ చేయండి' : 'Refresh tracking')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final locale = ref.watch(localeControllerProvider);
    final isTelugu = locale.code == 'te';
    final titles = isTelugu ? ['షాప్', 'కార్ట్', 'ట్రాకింగ్'] : ['Shop', 'Cart', 'Tracking'];
    return Scaffold(
      appBar: AppBar(
        title: const DemoraLogo(size: 34, onDark: true),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Language',
            icon: const Icon(Icons.language_rounded),
            onSelected: (code) => ref.read(localeControllerProvider.notifier).select(code),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'te', child: Text('తెలుగు')),
              PopupMenuItem(value: 'hi', child: Text('हिन्दी')),
              PopupMenuItem(value: 'en', child: Text('English')),
            ],
          ),
          IconButton(tooltip: 'Refresh', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
          IconButton(tooltip: 'Sign out', onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
            icon: const Icon(Icons.logout)),
        ],
      ),
      body: Stack(children: [
        Column(children: [
          if (_error != null)
            Material(color: AppColors.danger, child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                const Icon(Icons.error_outline, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(child: Text(_error!, style: const TextStyle(color: Colors.white))),
                IconButton(onPressed: () => setState(() => _error = null),
                  icon: const Icon(Icons.close, color: Colors.white)),
              ]),
            )),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: IndexedStack(index: _tab, children: [
            _shopTab(isTelugu),
            _cartTab(isTelugu),
            _trackingTab(isTelugu),
          ])),
        ]),
        if (_cartFly && _flyProduct != null)
          Positioned(
            left: MediaQuery.sizeOf(context).width / 2 - 24,
            top: MediaQuery.sizeOf(context).height * .34,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 620),
              curve: Curves.easeInOutCubic,
              builder: (context, value, child) => Transform.translate(
                offset: Offset(0, value * MediaQuery.sizeOf(context).height * .36),
                child: Opacity(opacity: 1 - value, child: child),
              ),
              child: Container(
                width: 48, height: 48, clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: AppColors.lime,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 12)]),
                child: (_flyProduct!['image_url'] ?? _flyProduct!['imageUrl']) is String
                    ? Image.network((_flyProduct!['image_url'] ?? _flyProduct!['imageUrl']).toString(),
                        fit: BoxFit.cover, errorBuilder: (_, __, ___) =>
                          const Icon(Icons.inventory_2_rounded, color: AppColors.primary))
                    : const Icon(Icons.inventory_2_rounded, color: AppColors.primary),
              ),
            ),
          ),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: [
          NavigationDestination(icon: const Icon(Icons.storefront_outlined), selectedIcon: const Icon(Icons.storefront), label: titles[0]),
          NavigationDestination(icon: const Icon(Icons.shopping_bag_outlined), selectedIcon: const Icon(Icons.shopping_bag), label: '${titles[1]} ${_cart.length}'),
          NavigationDestination(icon: const Icon(Icons.local_shipping_outlined), selectedIcon: const Icon(Icons.local_shipping), label: titles[2]),
        ],
      ),
    );
  }
}
