import 'package:app/design_system/rently_currency.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formats paise with Indian grouping without floating-point math', () {
    expect(formatIndianRupeesFromPaise(0), '₹0');
    expect(formatIndianRupeesFromPaise(1), '₹0.01');
    expect(formatIndianRupeesFromPaise(123450), '₹1,234.50');
    expect(formatIndianRupeesFromPaise(120000), '₹1,200');
    expect(formatIndianRupeesFromPaise(123456789), '₹12,34,567.89');
    expect(formatIndianRupeesFromPaise(-123456789), '-₹12,34,567.89');
  });
}
