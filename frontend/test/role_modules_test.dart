import 'package:flutter_test/flutter_test.dart';
import 'package:demandly/features/roles/screens/role_portal.dart';

void main() {
  test('all non-retailer roles have a navigation module list', () {
    for (final role in ['brand', 'admin', 'partner', 'rider', 'customer']) {
      expect(roleModules[role], isNotNull);
      expect(roleModules[role], isNotEmpty);
    }
  });

  test('common modules are available to every role portal', () {
    expect(commonModules.map((e) => e.id), ['profile']);
    expect(backendVerifiedRoleModuleIds, isEmpty, reason: 'unverified role-specific modules stay hidden');
  });

  test('sensitive admin and brand modules are explicitly feature gated', () {
    final admin = roleModules['admin']!;
    final brand = roleModules['brand']!;
    expect(admin.firstWhere((e) => e.id == 'risk_pool').flag, 'risk_pool');
    expect(brand.firstWhere((e) => e.id == 'invoices').flag, 'einvoicing');
  });
}
