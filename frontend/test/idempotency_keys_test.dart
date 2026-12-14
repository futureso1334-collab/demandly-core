import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:demandly/core/api/api_client.dart';
import 'package:demandly/core/api/api_transport.dart';
import 'package:demandly/core/api/idempotency_keys.dart';
import 'package:demandly/core/api/idempotent_actions.dart';
import 'package:demandly/core/api/token_store.dart';

class _Capture implements ApiTransport {
  final headers=<Map<String,String>?>[]; bool fail=true;
  @override Future<Object?> send(String method,String path,{Object? body,Map<String,String>? query,String? bearerToken,Map<String,String>? headers}) async {
    this.headers.add(headers);
    if(fail) throw Exception('transient');
    return {'status':'ok'};
  }
}
void main(){
 test('receive reuses the persisted idempotency key after a retry',() async {
  SharedPreferences.setMockInitialValues({}); final prefs=await SharedPreferences.getInstance();
  final transport=_Capture(); final keys=IdempotencyKeys(prefs);
  final actions=IdempotentActions(ApiClient(transport,MemoryTokenStore()),keys);
  await expectLater(actions.receive(actionId:'receive-1',qrCodes:['QR_1234']),throwsException);
  final first=transport.headers.first!['Idempotency-Key'];
  transport.fail=false;
  await actions.receive(actionId:'receive-1',qrCodes:['QR_1234']);
  expect(transport.headers.last!['Idempotency-Key'],first);
  expect(jsonDecode(prefs.getString('idempotency_keys_v1')!),isEmpty);
 });
}
