import 'package:app/design_system/upi_uri_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('builds a UPI URI with a normal two-decimal amount', () {
    expect(
      buildUpiUri(
        upiId: 'owner@bank',
        payeeName: 'Rently Owner',
        amount: 12000,
        note: 'Rent Dec 2026',
      ),
      'upi://pay?pa=owner@bank&pn=Rently%20Owner&am=12000.00'
      '&cu=INR&tn=Rent%20Dec%202026',
    );
  });

  test('keeps decimal rupee amounts to exactly two places', () {
    expect(
      buildUpiUri(
        upiId: 'owner@bank',
        payeeName: 'Owner',
        amount: 12000.5,
        note: 'Monthly rent',
      ),
      'upi://pay?pa=owner@bank&pn=Owner&am=12000.50'
      '&cu=INR&tn=Monthly%20rent',
    );
  });

  test('encodes special characters in the payee name', () {
    final uri = buildUpiUri(
      upiId: 'owner@bank',
      payeeName: 'Ravi & Sons',
      amount: 100,
      note: 'Rent',
    );

    expect(uri, contains('pn=Ravi%20%26%20Sons'));
    expect(uri, isNot(contains('+')));
  });

  test('strips note punctuation, limits note length, and encodes spaces', () {
    final uri = buildUpiUri(
      upiId: 'owner@bank',
      payeeName: 'Owner',
      amount: 100,
      note: 'Rent #12 / Dec! 2026',
    );

    expect(uri, contains('tn=Rent%2012%20Dec%202026'));
    expect(
      Uri.decodeComponent(uri.split('&tn=').last).length,
      lessThanOrEqualTo(50),
    );
    expect(uri, isNot(contains('+')));
  });

  test('rejects invalid UPI IDs', () {
    expect(
      () => buildUpiUri(
        upiId: 'not-a-upi-id',
        payeeName: 'Owner',
        amount: 100,
        note: 'Rent',
      ),
      throwsArgumentError,
    );
  });

  test('limits very long payment notes to 50 characters', () {
    final uri = buildUpiUri(
      upiId: 'owner@bank',
      payeeName: 'Owner',
      amount: 100,
      note: List.filled(60, 'rent').join(' '),
    );

    expect(
      Uri.decodeComponent(uri.split('&tn=').last).length,
      lessThanOrEqualTo(50),
    );
  });
}
