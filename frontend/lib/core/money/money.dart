/// Money as integer minor units (paise for INR). No floating point anywhere.
class Money implements Comparable<Money> {
  const Money(this.minorUnits, {this.currency = 'INR'});

  const Money.inr(int paise) : this(paise, currency: 'INR');

  final int minorUnits;
  final String currency;

  static const Map<String, String> _symbols = {
    'INR': '₹',
    'USD': r'$',
    'EUR': '€',
    'GBP': '£',
    'AED': 'AED ',
  };

  /// Currencies that do not use two decimal places.
  static const Map<String, int> _exponents = {'JPY': 0, 'KRW': 0};

  int get exponent => _exponents[currency] ?? 2;
  int get _factor {
    var f = 1;
    for (var i = 0; i < exponent; i++) {
      f *= 10;
    }
    return f;
  }

  bool get isNegative => minorUnits < 0;
  bool get isZero => minorUnits == 0;

  /// Parses a user-typed major amount such as "142", "142.5" or "1,425.50"
  /// into minor units using string arithmetic only. Returns null if invalid
  /// or if it has more decimals than the currency allows.
  static Money? tryParse(String input, {String currency = 'INR'}) {
    final exp = _exponents[currency] ?? 2;
    var s = input.trim().replaceAll(',', '');
    for (final sym in _symbols.values) {
      s = s.replaceAll(sym.trim(), '');
    }
    s = s.trim();
    var negative = false;
    if (s.startsWith('-')) {
      negative = true;
      s = s.substring(1);
    }
    if (s.isEmpty) return null;
    final match = RegExp(r'^(\d+)(?:\.(\d*))?$').firstMatch(s);
    if (match == null) return null;
    final whole = match.group(1)!;
    final frac = match.group(2) ?? '';
    if (frac.length > exp) return null;
    final fracPadded = frac.padRight(exp, '0');
    final digits = '$whole$fracPadded';
    final value = int.tryParse(digits);
    if (value == null) return null;
    return Money(negative ? -value : value, currency: currency);
  }

  Money operator +(Money other) {
    _sameCurrency(other);
    return Money(minorUnits + other.minorUnits, currency: currency);
  }

  Money operator -(Money other) {
    _sameCurrency(other);
    return Money(minorUnits - other.minorUnits, currency: currency);
  }

  Money operator -() => Money(-minorUnits, currency: currency);

  /// Multiply by a whole number of units (e.g. price x quantity).
  Money times(int quantity) => Money(minorUnits * quantity, currency: currency);

  void _sameCurrency(Money other) {
    if (other.currency != currency) {
      throw ArgumentError('Currency mismatch: $currency vs ${other.currency}');
    }
  }

  @override
  int compareTo(Money other) {
    _sameCurrency(other);
    return minorUnits.compareTo(other.minorUnits);
  }

  @override
  bool operator ==(Object other) =>
      other is Money &&
      other.minorUnits == minorUnits &&
      other.currency == currency;

  @override
  int get hashCode => Object.hash(minorUnits, currency);

  /// Formats for display. INR uses Indian digit grouping (1,42,500).
  /// Whole amounts drop the decimals unless [alwaysShowDecimals] is true.
  String format({bool alwaysShowDecimals = false}) {
    final symbol = _symbols[currency] ?? '$currency ';
    final abs = minorUnits.abs();
    final major = abs ~/ _factor;
    final minor = abs % _factor;
    final grouped = currency == 'INR'
        ? _groupIndian(major.toString())
        : _groupWestern(major.toString());
    var out = '$symbol$grouped';
    if (exponent > 0 && (minor != 0 || alwaysShowDecimals)) {
      out = '$out.${minor.toString().padLeft(exponent, '0')}';
    }
    return isNegative ? '-$out' : out;
  }

  /// Signed format for ledger lines: "+₹250" or "-₹250".
  String formatSigned({bool alwaysShowDecimals = false}) {
    final base = Money(minorUnits.abs(), currency: currency)
        .format(alwaysShowDecimals: alwaysShowDecimals);
    if (minorUnits > 0) return '+$base';
    if (minorUnits < 0) return '-$base';
    return base;
  }

  @override
  String toString() => format();

  static String _groupIndian(String digits) {
    if (digits.length <= 3) return digits;
    final last3 = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    return '${parts.join(',')},$last3';
  }

  static String _groupWestern(String digits) {
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
      buf.write(digits[i]);
    }
    return buf.toString();
  }
}
