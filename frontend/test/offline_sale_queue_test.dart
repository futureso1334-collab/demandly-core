import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:demandly/core/api/api_client.dart';
import 'package:demandly/core/api/api_exception.dart';
import 'package:demandly/core/api/api_transport.dart';
import 'package:demandly/core/api/token_store.dart';
import 'package:demandly/features/retailer/data/offline_sale_queue.dart';

class _Tokens implements TokenStore {
  @override Future<void> clear() async {}
  @override Future<String?> read() async => null;
  @override Future<void> write(String token) async {}
}
class _Transport implements ApiTransport {
  int calls=0; final List<Object?> bodies=[]; bool failNetwork=true;
  @override Future<Object?> send(String method,String path,{Object? body,Map<String,String>? query,String? bearerToken,Map<String,String>? headers}) async {
    calls++; bodies.add(body);
    if(failNetwork) throw const ApiException('NETWORK','offline');
    return {'status':'sold'};
  }
}
void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('queued sale has stable UUID payload and remains pending on transport failure',() async {
    SharedPreferences.setMockInitialValues({}); final prefs=await SharedPreferences.getInstance();
    final transport=_Transport(); final queue=OfflineSaleQueue(prefs,ApiClient(transport,_Tokens()));
    final item=await queue.enqueue(qrCode:'QR_1234',pricePaise:12500,soldAt:DateTime.utc(2026,12,10));
    final payload=Map<String,dynamic>.from(item['payload'] as Map);
    await queue.sync();
    expect(queue.all.single['status'],'pending');
    expect(transport.bodies.last,payload);
    transport.failNetwork=false; await queue.sync();
    expect(queue.all.single['status'],'synced');
    expect(transport.bodies.last,payload);
  });
  test('rejects invalid price and empty QR',() async {
    SharedPreferences.setMockInitialValues({}); final prefs=await SharedPreferences.getInstance();
    final queue=OfflineSaleQueue(prefs,ApiClient(_Transport(),_Tokens()));
    expect(queue.enqueue(qrCode:'',pricePaise:100),throwsA(isA<ApiException>()));
    expect(queue.enqueue(qrCode:'QR_1234',pricePaise:0),throwsA(isA<ApiException>()));
  });
}
