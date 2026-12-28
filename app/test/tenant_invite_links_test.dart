import 'package:app/services/tenant_invite_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses only valid Rently tenant invite links', () {
    expect(
      tenantJoinCodeFromUri(Uri.parse('rently://join?code=abcd2345')),
      'ABCD2345',
    );
    expect(
      tenantJoinCodeFromUri(
        Uri.parse('https://rently07.web.app/join?code=abcd2345'),
      ),
      'ABCD2345',
    );
    expect(
      tenantJoinCodeFromUri(Uri.parse('rently://join?code=ABC12345')),
      isNull,
    );
    expect(
      tenantJoinCodeFromUri(
        Uri.parse('https://example.com/join?code=ABCD2345'),
      ),
      isNull,
    );
  });

  test('builds a clickable HTTPS WhatsApp invite with a code fallback', () {
    final uri = tenantInviteWhatsAppUri(
      propertyName: 'Sunrise Homes',
      joinCode: 'abcd2345',
    );
    final message = uri.queryParameters['text']!;

    expect(uri.host, 'wa.me');
    expect(message, contains('Sunrise Homes'));
    expect(message, contains('https://rently07.web.app/join?code=ABCD2345'));
    expect(message, contains('enter this code in the app: ABCD2345'));
  });
}
