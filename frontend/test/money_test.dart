import 'package:demandly/core/money/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Money.format (INR)', () {
    test('whole rupees drop decimals', () {
      expect(const Money.inr(1425000).format(), '₹14,250');
    });
    test('paise are shown when present', () {
      expect(const Money.inr(1425050).format(), '₹14,250.50');
      expect(const Money.inr(5).format(), '₹0.05');
    });
    test('Indian grouping', () {
      expect(const Money.inr(100).format(), '₹1');
      expect(const Money.inr(99900).format(), '₹999');
      expect(const Money.inr(100000).format(), '₹1,000');
      expect(const Money.inr(10000000).format(), '₹1,00,000');
      expect(const Money.inr(1234567800).format(), '₹1,23,45,678');
    });
    test('alwaysShowDecimals', () {
      expect(const Money.inr(1425000).format(alwaysShowDecimals: true),
          '₹14,250.00');
    });
    test('negative and signed', () {
      expect(const Money.inr(-25000).format(), '-₹250');
      expect(const Money.inr(25000).formatSigned(), '+₹250');
      expect(const Money.inr(-25000).formatSigned(), '-₹250');
      expect(const Money.inr(0).formatSigned(), '₹0');
    });
    test('zero', () {
      expect(const Money.inr(0).format(), '₹0');
    });
    test('other currencies', () {
      expect(const Money(123456, currency: 'USD').format(), r'$1,234.56');
      expect(const Money(1500, currency: 'JPY').format(), 'JPY 1,500');
    });
  });

  group('Money.tryParse', () {
    test('parses without floating point', () {
      expect(Money.tryParse('142')!.minorUnits, 14200);
      expect(Money.tryParse('142.5')!.minorUnits, 14250);
      expect(Money.tryParse('142.50')!.minorUnits, 14250);
      expect(Money.tryParse('₹1,425.05')!.minorUnits, 142505);
      expect(Money.tryParse('0.07')!.minorUnits, 7);
      expect(Money.tryParse('-3')!.minorUnits, -300);
    });
    test('classic float traps stay exact', () {
      expect(Money.tryParse('0.1')!.minorUnits + Money.tryParse('0.2')!.minorUnits,
          Money.tryParse('0.3')!.minorUnits);
      expect(Money.tryParse('19.99')!.minorUnits, 1999);
      expect(Money.tryParse('1.15')!.minorUnits, 115);
    });
    test('rejects bad input', () {
      expect(Money.tryParse(''), isNull);
      expect(Money.tryParse('abc'), isNull);
      expect(Money.tryParse('1.234'), isNull);
      expect(Money.tryParse('1.2.3'), isNull);
    });
  });

  group('Money arithmetic', () {
    test('add, subtract, times', () {
      const a = Money.inr(1999);
      const b = Money.inr(1);
      expect((a + b).minorUnits, 2000);
      expect((a - b).minorUnits, 1998);
      expect(a.times(3).minorUnits, 5997);
      expect((-a).minorUnits, -1999);
    });
    test('currency mismatch throws', () {
      expect(() => const Money.inr(1) + const Money(1, currency: 'USD'),
          throwsArgumentError);
    });
    test('equality and ordering', () {
      expect(const Money.inr(5), const Money.inr(5));
      expect(const Money.inr(5).compareTo(const Money.inr(9)), lessThan(0));
    });
  });
}
