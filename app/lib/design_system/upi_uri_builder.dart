import '../models/landlord_profile.dart';

String buildUpiUri({
  required String upiId,
  required String payeeName,
  required double amount,
  required String note,
}) {
  final normalizedUpiId = upiId.trim();
  final upiError = validateLandlordUpiId(normalizedUpiId);
  if (upiError != null) {
    throw ArgumentError.value(upiId, 'upiId', upiError);
  }
  if (!amount.isFinite || amount <= 0) {
    throw ArgumentError.value(amount, 'amount', 'Amount must be positive.');
  }

  final normalizedPayeeName = payeeName.trim();
  if (normalizedPayeeName.isEmpty || normalizedPayeeName.length > 100) {
    throw ArgumentError.value(
      payeeName,
      'payeeName',
      'Payee name must contain 1-100 characters.',
    );
  }
  final safeNote = note
      .replaceAll(RegExp(r'[^a-zA-Z0-9 -]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final shortNote = safeNote.length > 50
      ? safeNote.substring(0, 50).trimRight()
      : safeNote;

  return 'upi://pay?pa=$normalizedUpiId'
      '&pn=${Uri.encodeComponent(normalizedPayeeName)}'
      '&am=${amount.toStringAsFixed(2)}'
      '&cu=INR'
      '&tn=${Uri.encodeComponent(shortNote)}';
}
