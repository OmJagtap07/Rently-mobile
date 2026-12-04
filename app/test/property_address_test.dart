import 'package:app/models/property_address.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const address = PropertyAddress(
    streetAddress: ' 12 Main Road ',
    locality: ' Indiranagar ',
    city: ' Bengaluru ',
    state: ' Karnataka ',
    pinCode: '560001',
  );

  test('validates required address fields and six-digit PIN codes', () {
    expect(validateStreetAddress('12 Main Road'), isNull);
    expect(validatePropertyLocality('Indiranagar'), isNull);
    expect(validatePropertyCity('Bengaluru'), isNull);
    expect(validatePropertyState('Karnataka'), isNull);
    expect(validatePropertyPinCode('560001'), isNull);
    expect(validatePropertyPinCode('56001'), isNotNull);
    expect(validatePropertyPinCode('56000A'), isNotNull);
    expect(validatePropertyPinCode(' 560001 '), isNull);
  });

  test('requires an HTTPS Google Maps host when a link is supplied', () {
    expect(validateGoogleMapsLink(null), isNull);
    expect(validateGoogleMapsLink(''), isNull);
    expect(
      validateGoogleMapsLink('https://maps.google.com/?q=12+Main+Road'),
      isNull,
    );
    expect(validateGoogleMapsLink('https://maps.app.goo.gl/example'), isNull);
    expect(validateGoogleMapsLink('http://maps.google.com/'), isNotNull);
    expect(validateGoogleMapsLink('https://example.com/map'), isNotNull);
  });

  test('formats structured addresses and falls back for legacy properties', () {
    expect(
      address.formatted,
      '12 Main Road, Indiranagar, Bengaluru, Karnataka, 560001',
    );
    expect(
      displayPropertyAddress(address.toMap()),
      '12 Main Road, Indiranagar, Bengaluru, Karnataka, 560001',
    );
    expect(
      displayPropertyAddress({'address': 'Old free-form address'}),
      'Old free-form address',
    );
    expect(displayPropertyAddress(const {}), '');
  });
}
