import 'package:app/services/security_deposit_utr_ocr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('extracts UTR when it follows a labeled field', () {
    expect(
      extractSecurityDepositUtr(
        'Payment successful\nUPI transaction ID: 123456789012',
      ),
      '123456789012',
    );
  });

  test('extracts reference values on the line after the label', () {
    expect(
      extractSecurityDepositUtr('Transaction Reference Number:\n123456789012'),
      '123456789012',
    );
  });

  test('joins digits split by OCR spaces or hyphens', () {
    expect(
      extractSecurityDepositUtr(
        'Payment successful\nUPI transaction ID: 1234 5678-9012',
      ),
      '123456789012',
    );
  });

  test('does not mistake unlabeled amounts and dates for a UTR', () {
    expect(
      extractSecurityDepositUtr('Paid ₹4,500.50\nDate: 07 Dec 2026'),
      isNull,
    );
  });

  test('uses the labeled UTR when multiple 12-digit values are visible', () {
    expect(
      extractSecurityDepositUtr(
        'Payment ID: 202612071111\nUPI Ref No: 2026 1207 1234',
      ),
      '202612071234',
    );
  });

  test('leaves the UTR empty when multiple values cannot be distinguished', () {
    expect(
      extractSecurityDepositUtr('Ref No: 202612071111\nUTR: 202612071234'),
      isNull,
    );
  });

  test('does not extract 12 digits embedded in a longer code', () {
    expect(extractSecurityDepositUtr('Reference: AB123456789012X'), isNull);
  });

  test('extracts a single currency amount in paise', () {
    final result = extractPaymentProofData(
      'Paid ₹12,000.50\nUPI transaction ID: 123456789012',
    );
    expect(result.transactionRef, '123456789012');
    expect(result.amountPaise, 1200050);
  });
}
