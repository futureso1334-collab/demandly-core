import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import 'api_exception.dart';
import 'api_transport.dart';

/// In-memory fake backend that follows the contract in Parts A and B.
///
/// Test phones (last 10 digits):
///   9000000001 retailer (approved)    9000000002 brand (approved)
///   9000000003 admin                  9000000004 retailer (pending approval)
///   9000000005 partner                9000000006 rider
///   9000000007 customer               9000000008 retailer (suspended)
///   9000000099 always returns OTP_RATE_LIMIT
/// Any other number is a new user and goes to registration.
/// The OTP is always [AppConfig.mockOtp].
class MockTransport implements ApiTransport {
  MockTransport({this.latency = const Duration(milliseconds: 450)}) {
    _seed('9000000001', 'Lakshmi Stores', 'retailer', 'approved', 'te');
    _seed('9000000002', 'Green Leaf Foods', 'brand', 'approved', 'en');
    _seed('9000000003', 'Demandly Admin', 'admin', 'approved', 'en');
    _seed('9000000004', 'Ravi Kirana', 'retailer', 'pending', 'hi');
    _seed('9000000005', 'Suresh Partner', 'partner', 'approved', 'te');
    _seed('9000000006', 'Imran Rider', 'rider', 'approved', 'hi');
    _seed('9000000007', 'Anita Customer', 'customer', 'approved', 'en');
    _seed('9000000008', 'Old Shop', 'retailer', 'suspended', 'en');
  }

  final Duration latency;
  final _uuid = const Uuid();
  final Map<String, Map<String, dynamic>> _usersByPhone = {};
  final Map<String, int> _otpRequests = {};
  final List<Map<String, dynamic>> _mockDisputes = [];
  final List<Map<String, dynamic>> _mockReturns = [];
  final List<Map<String, dynamic>> _mockKyc = [];
  final List<Map<String, dynamic>> _mockProducts = [];
  final List<Map<String, dynamic>> _mockBatches = [];
  final List<Map<String, dynamic>> _mockBrandSettlements = [];
  final List<Map<String, dynamic>> _mockBrandReturns = [];
  final List<Map<String, dynamic>> _mockBrandPromotions = [];
  final Map<String, Map<String, dynamic>> _mockBatchIdempotency = {};
  int _mockCapacity = 80;

  void _seed(String phone, String name, String role, String status, String lang) {
    _usersByPhone[phone] = {
      'id': _uuid.v4(),
      'phone': '${AppConfig.defaultCountryCode}$phone',
      'name': name,
      'role': role,
      'language': lang,
      'status': status,
    };
    if (role == 'brand' && _mockProducts.isEmpty) {
      _mockProducts.addAll([
        {'id':'DEMO-PROD-001','sku':'GLF-100','name':'Green Tea 100g','mrp_paise':14900,'retailer_margin_bps':1500,'platform_fee_bps':500,'currency_code':'INR','active':true},
        {'id':'DEMO-PROD-002','sku':'MM-500','name':'Millet Mix 500g','mrp_paise':22500,'retailer_margin_bps':1500,'platform_fee_bps':500,'currency_code':'INR','active':true},
      ]);
      _mockBrandSettlements.addAll([
        {'id':'SET-DEMO-01','amount_paise':425000,'currency_code':'INR','status':'paid','created_at':'2026-12-08T12:00:00Z','confirmed_at':'2026-12-08T12:01:00Z'},
        {'id':'SET-DEMO-02','amount_paise':180000,'currency_code':'INR','status':'pending','created_at':'2026-12-10T08:00:00Z'},
      ]);
    }
  }

  static String _digits(Object? phone) {
    final d = (phone ?? '').toString().replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  String _tokenFor(String userId) => 'mock-token-$userId';

  Map<String, dynamic>? _userForToken(String? token) {
    if (token == null || !token.startsWith('mock-token-')) return null;
    final id = token.substring('mock-token-'.length);
    for (final u in _usersByPhone.values) {
      if (u['id'] == id) return u;
    }
    return null;
  }

  @override
  Future<Object?> send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    String? bearerToken,
    Map<String, String>? headers,
  }) async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    final data = body is Map ? Map<String, dynamic>.from(body) : <String, dynamic>{};
    if (path == '/products' && method == 'GET') {
      _requireBrand(bearerToken);
      return {'items': List<Map<String,dynamic>>.from(_mockProducts), 'next_cursor': null};
    }
    if (path == '/products' && method == 'POST') {
      _requireBrand(bearerToken);
      if ((data['sku'] ?? '').toString().isEmpty || (data['name'] ?? '').toString().isEmpty || (data['mrp_paise'] as num? ?? 0) <= 0) {
        throw const ApiException('BAD_REQUEST', 'Invalid product', statusCode: 400);
      }
      final product = {'id': _uuid.v4(), ...data, 'currency_code':'INR', 'delivery_fee_paise':data['delivery_fee_paise'] ?? 0, 'min_remaining_days':data['min_remaining_days'] ?? 0, 'moq':data['moq'] ?? 1, 'is_trial_pack':data['is_trial_pack'] ?? false, 'active':true};
      _mockProducts.insert(0, product); return product;
    }
    if (method == 'PATCH' && path.startsWith('/products/')) {
      _requireBrand(bearerToken);
      final id = path.substring('/products/'.length);
      final index = _mockProducts.indexWhere((p) => p['id'] == id);
      if (index < 0) throw const ApiException('NOT_FOUND','Product not found',statusCode:404);
      _mockProducts[index] = {..._mockProducts[index], ...data}; return _mockProducts[index];
    }
    if (method == 'POST' && path.startsWith('/products/') && path.endsWith('/batches')) {
      _requireBrand(bearerToken);
      final key = headers?['Idempotency-Key'];
      if (key == null || key.isEmpty) throw const ApiException('BAD_REQUEST','Idempotency-Key required',statusCode:400);
      if (_mockBatchIdempotency.containsKey(key)) return _mockBatchIdempotency[key]!;
      final parts = path.split('/'); final productId = parts.length > 2 ? parts[2] : '';
      final productExists = _mockProducts.any((p) => p['id'] == productId) || productId.startsWith('DEMO-');
      if (!productExists) throw const ApiException('NOT_FOUND','Product not found',statusCode:404);
      final quantity = (data['quantity'] as num? ?? 0).toInt();
      if (quantity < 1 || quantity > 10000) throw const ApiException('BAD_REQUEST','Invalid quantity',statusCode:400);
      final batch = {'id':_uuid.v4(),'product_id':productId,'batch_no':data['batch_no'],'mfg_date':data['mfg_date'],'expiry_date':data['expiry_date'],'quantity':quantity};
      final codes = List.generate(quantity,(i)=>'DM-${batch['batch_no']}-${(i+1).toString().padLeft(5,'0')}');
      _mockBatches.insert(0,batch);
      final result = {'batch':batch,'qr_codes':codes}; _mockBatchIdempotency[key]=result; return result;
    }
    if (method == 'GET' && path == '/brand/dashboard') {
      _requireBrand(bearerToken);
      return {'stocked_units':1240,'sold_7d':386,'by_product':[{'name':'Green Tea 100g','units':124},{'name':'Millet Mix 500g','units':92}],'by_pincode':[{'pincode':'500001','units':82},{'pincode':'500034','units':61}]};
    }
    if (method == 'GET' && path == '/wallet') {
      final user = _userForToken(bearerToken);
      if (user == null) throw const ApiException('UNAUTHORIZED','Not signed in',statusCode:401);
      if (user['role'] == 'brand') return {'balance_paise':1250000,'payable_paise':875000,'currency_code':'INR','entries':[{'kind':'retailer_sale','amount_paise':425000,'created_at':'2026-12-10T10:00:00Z'}],'next_cursor':null};
      _requireRetailer(bearerToken);
      return {'balance_paise':-325000,'entries':[{'kind':'sale_due','amount_paise':125000,'created_at':'2026-12-10T09:30:00Z'}],'next_cursor':null};
    }
    if (method == 'GET' && path == '/settlements') {
      final user = _userForToken(bearerToken);
      if (user == null) throw const ApiException('UNAUTHORIZED','Not signed in',statusCode:401);
      if (user['role'] == 'brand') return {'items':List<Map<String,dynamic>>.from(_mockBrandSettlements),'next_cursor':null};
      _requireRetailer(bearerToken);
      return {'items':[{'id':_uuid.v4(),'party':'retailer','amount_paise':125000,'currency_code':'INR','status':'paid','created_at':'2026-12-08T12:00:00Z','confirmed_at':'2026-12-08T12:01:00Z'}],'next_cursor':null};
    }
    if (method == 'GET' && path.contains('/history')) {
      _requireRetailer(bearerToken);
      final qr = Uri.decodeComponent(path.split('/')[2]);
      return {'items':[{'event':'received','qr_code':qr,'created_at':'2026-12-06T10:00:00Z','location':'Retailer shop'},{'event':'dispatched','qr_code':qr,'created_at':'2026-12-05T08:30:00Z','location':'Local hub'}], 'next_cursor':null};
    }
    if (method == 'GET' && path.startsWith('/units/')) {
      _requireRetailer(bearerToken);
      final qr = Uri.decodeComponent(path.substring('/units/'.length));
      if (qr.isEmpty) throw const ApiException('UNKNOWN_QR', 'Unknown QR', statusCode: 404);
      return {'qr_code': qr, 'status': 'at_retailer', 'batch_no': 'DEMO-2026-01', 'expiry_date': '2027-06-30', 'received_at': '2026-12-06T10:00:00Z', 'product': {'id': _uuid.v4(), 'sku': 'JKT-001', 'name': 'Cargo Jacket', 'mrp_paise': 149900, 'brand_name': 'Demandly Demo'}};
    }
    switch ('$method $path') {
      case 'GET /disputes':
        _requireRetailer(bearerToken);
        return {'items': List<Map<String,dynamic>>.from(_mockDisputes), 'next_cursor': null};
      case 'POST /disputes':
        _requireRetailer(bearerToken);
        final dispute = {'id':_uuid.v4(),'qr_code':data['qr_code'],'reason':data['reason'],'photo_url':data['photo_url'],'status':'open','created_at':DateTime.now().toUtc().toIso8601String()};
        _mockDisputes.insert(0, dispute); return dispute;
      case 'GET /returns':
        final user = _userForToken(bearerToken);
        if (user == null) throw const ApiException('UNAUTHORIZED','Not signed in',statusCode:401);
        if (user['role'] == 'brand') return {'items':List<Map<String,dynamic>>.from(_mockBrandReturns),'next_cursor':null};
        _requireRetailer(bearerToken);
        return {'items': List<Map<String,dynamic>>.from(_mockReturns), 'next_cursor': null};
      case 'POST /returns':
        final user = _userForToken(bearerToken);
        if (user == null) throw const ApiException('UNAUTHORIZED','Not signed in',statusCode:401);
        final item = {'id':_uuid.v4(),'qr_code':data['qr_code'],'reason':data['reason'],'status':user['role']=='brand'?'review':'requested','created_at':DateTime.now().toUtc().toIso8601String()};
        if (user['role'] == 'brand') {_mockBrandReturns.insert(0,item); return item;}
        _requireRetailer(bearerToken); _mockReturns.insert(0,item); return item;
      case 'GET /retailer/kyc':
        _requireRetailer(bearerToken);
        return {'items':List<Map<String,dynamic>>.from(_mockKyc),'status':_mockKyc.isEmpty?'not_submitted':'submitted'};
      case 'POST /retailer/kyc':
        _requireRetailer(bearerToken);
        final item={'id':_uuid.v4(),'document_type':data['document_type'],'document_reference':data['document_reference'],'status':'submitted'};
        _mockKyc.insert(0,item); return item;
      case 'GET /retailer/capacity':
        _requireRetailer(bearerToken); return {'shelf_capacity_units':_mockCapacity,'used_units':14};
      case 'POST /retailer/capacity':
        _requireRetailer(bearerToken); _mockCapacity=(data['shelf_capacity_units'] as num).toInt(); return {'shelf_capacity_units':_mockCapacity,'used_units':14};
      case 'GET /retailer/score':
        _requireRetailer(bearerToken); return {'trust_score':86,'scan_accuracy':98,'availability':91,'payment_score':82,'returns_score':88};
      case 'GET /promotions':
        _requireRetailer(bearerToken); return {'items':[{'id':'OFFER-01','title':'Launch week bonus','description':'Sell 5 eligible units and earn a fixed ₹100 reward','status':'active','amount_paise':10000},{'id':'OFFER-02','title':'Fast settlement','description':'Complete settlement this week','status':'active'}],'next_cursor':null};
      case 'GET /reports/retailer':
        _requireRetailer(bearerToken); return {'total_sales_paise':1425000,'units_sold':18,'units_available':42,'settlements_paid_paise':325000,'period':'Last 7 days'};
      case 'POST /auth/otp':
        return _requestOtp(data);
      case 'POST /auth/verify':
        return _verify(data);
      case 'POST /auth/register':
        return _register(data);
      case 'GET /me':
        return _me(bearerToken);
      case 'GET /home':
        _requireRetailer(bearerToken);
        return {'today_sales_paise': 142500, 'balance_paise': -325000, 'currency_code':'INR', 'alerts': [{'kind':'receive_pending','units':4}]};
      case 'GET /stock':
        _requireRetailer(bearerToken);
        return {'items':[{'product':{'name':'Cargo Jacket'},'units_left':14,'oldest_received_at':'2026-12-06T10:00:00Z','expiry_date':'2027-06-30'}], 'next_cursor':null};
      case 'POST /stock/receive':
        _requireRetailer(bearerToken);
        return {'units': (data['qr_codes'] as List? ?? []).length, 'status':'at_retailer'};
      case 'POST /settlements':
        _requireRetailer(bearerToken);
        return {'settlement':{'id':_uuid.v4(),'amount_paise':data['amount_paise'],'status':'pending'},'payment_url':'https://payments.example.test/mock'};
      case 'POST /sales':
        _requireRetailer(bearerToken);
        return {'id':_uuid.v4(),'client_sale_id':data['client_sale_id'],'status':'sold'};
    }
    throw ApiException('NOT_AVAILABLE', 'Mock has no route for $method $path',
        statusCode: 404);
  }

  void _requireBrand(String? token) {
    final user = _userForToken(token);
    if (user == null) throw const ApiException('UNAUTHORIZED','Not signed in',statusCode:401);
    if (user['role'] != 'brand') throw const ApiException('NOT_ALLOWED','Brand only',statusCode:403);
  }

  void _requireRetailer(String? token) {
    final user = _userForToken(token);
    if (user == null) throw const ApiException('UNAUTHORIZED','Not signed in',statusCode:401);
    if (user['role'] != 'retailer') throw const ApiException('NOT_ALLOWED','Retailer only',statusCode:403);
  }

  Object? _requestOtp(Map<String, dynamic> data) {
    final phone = _digits(data['phone']);
    if (phone.length != AppConfig.phoneDigits) {
      throw const ApiException('BAD_REQUEST', 'Invalid phone', statusCode: 400);
    }
    final count = (_otpRequests[phone] ?? 0) + 1;
    _otpRequests[phone] = count;
    if (phone == '9000000099' || count > 5) {
      throw const ApiException('OTP_RATE_LIMIT', 'Too many requests',
          statusCode: 429);
    }
    return {'ok': true};
  }

  Object? _verify(Map<String, dynamic> data) {
    final phone = _digits(data['phone']);
    if (data['otp']?.toString() != AppConfig.mockOtp) {
      throw const ApiException('INVALID_OTP', 'Wrong OTP', statusCode: 401);
    }
    final user = _usersByPhone[phone];
    if (user == null) {
      return {'token': null, 'user': null, 'signup_token': 'mock-signup-$phone'};
    }
    return {'token': _tokenFor(user['id'] as String), 'user': user};
  }

  Object? _register(Map<String, dynamic> data) {
    final signup = data['signup_token']?.toString() ?? '';
    if (!signup.startsWith('mock-signup-')) {
      throw const ApiException('NOT_ALLOWED', 'Bad signup token',
          statusCode: 403);
    }
    final role = data['role']?.toString();
    final name = data['name']?.toString().trim() ?? '';
    final profile = data['profile'] is Map ? Map<String,dynamic>.from(data['profile'] as Map) : <String,dynamic>{};
    final retailerInvalid = role == 'retailer' &&
        ['shop_name','category','address','pincode'].any((k) => (profile[k] ?? '').toString().trim().isEmpty) ||
        role == 'retailer' && !RegExp(r'^\d{6}$').hasMatch((profile['pincode'] ?? '').toString());
    final brandInvalid = role == 'brand' && (profile['name'] ?? '').toString().trim().isEmpty;
    if ((role != 'retailer' && role != 'brand') || name.isEmpty || retailerInvalid || brandInvalid || profile.containsKey('business_name')) {
      throw const ApiException('BAD_REQUEST', 'Invalid registration', statusCode: 400);
    }
    final phone = signup.substring('mock-signup-'.length);
    final user = <String, dynamic>{
      'id': _uuid.v4(),
      'phone': '${AppConfig.defaultCountryCode}$phone',
      'name': name,
      'role': role,
      'language': data['language']?.toString() ?? AppConfig.defaultLanguage,
      'status': 'pending',
      'profile': profile,
    };
    _usersByPhone[phone] = user;
    return {'token': _tokenFor(user['id'] as String), 'user': user};
  }

  Object? _me(String? token) {
    final user = _userForToken(token);
    if (user == null) {
      throw const ApiException('UNAUTHORIZED', 'Not signed in', statusCode: 401);
    }
    return {'user': user, 'profile': user['profile'] ?? <String, dynamic>{}};
  }
}
