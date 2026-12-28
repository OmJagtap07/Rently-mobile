const tenantInviteScheme = 'rently';
const tenantInviteHost = 'join';
const tenantInviteHttpsHost = 'rently07.web.app';

bool isValidTenantJoinCode(String code) =>
    RegExp(r'^[A-HJ-NP-Z2-9]{8}$').hasMatch(code.trim().toUpperCase());

Uri tenantInviteUri(String joinCode) {
  final code = joinCode.trim().toUpperCase();
  if (!isValidTenantJoinCode(code)) {
    throw ArgumentError.value(joinCode, 'joinCode');
  }
  return Uri.https(tenantInviteHttpsHost, '/join', {'code': code});
}

String? tenantJoinCodeFromUri(Uri uri) {
  final isAppScheme =
      uri.scheme == tenantInviteScheme && uri.host == tenantInviteHost;
  final isHttpsInvite =
      uri.scheme == 'https' &&
      uri.host == tenantInviteHttpsHost &&
      uri.path == '/join';
  if (!isAppScheme && !isHttpsInvite) {
    return null;
  }
  final code = uri.queryParameters['code']?.trim().toUpperCase();
  return code != null && isValidTenantJoinCode(code) ? code : null;
}

Uri tenantInviteWhatsAppUri({
  required String propertyName,
  required String joinCode,
}) {
  final code = joinCode.trim().toUpperCase();
  final inviteLink = tenantInviteUri(code);
  final message =
      'You are invited to apply for $propertyName on Rently.\n'
      'Open this Rently invite link:\n'
      '$inviteLink\n'
      'If the link does not open, enter this code in the app: $code';
  return Uri.https('wa.me', '/', {'text': message});
}
