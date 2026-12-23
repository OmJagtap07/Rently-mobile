class LandlordProfile {
  const LandlordProfile({
    required this.uid,
    required this.fullName,
    required this.upiId,
    required this.upiPayeeName,
  });

  final String uid;
  final String fullName;
  final String upiId;
  final String upiPayeeName;

  factory LandlordProfile.fromMap(String uid, Map<String, dynamic> data) {
    final upiId = data['upiId'] ?? '';
    final upiPayeeName = data['upiPayeeName'] ?? '';
    final fullName = data['fullName'] ?? '';
    if (upiId is! String || upiPayeeName is! String || fullName is! String) {
      throw const FormatException('Landlord profile fields are invalid.');
    }
    return LandlordProfile(
      uid: uid,
      fullName: fullName,
      upiId: upiId,
      upiPayeeName: upiPayeeName,
    );
  }
}

class LandlordPaymentProfile {
  const LandlordPaymentProfile({
    required this.landlordId,
    required this.upiId,
    required this.upiPayeeName,
  });

  final String landlordId;
  final String upiId;
  final String upiPayeeName;
  bool get isConfigured => upiId.isNotEmpty && upiPayeeName.isNotEmpty;

  factory LandlordPaymentProfile.fromMap(
    String landlordId,
    Map<String, dynamic> data,
  ) {
    final id = data['upiId'];
    final name = data['upiPayeeName'];
    if (id is! String || name is! String) {
      throw const FormatException('Landlord payment details are invalid.');
    }
    if ((id.isEmpty && name.isNotEmpty) ||
        (id.isNotEmpty &&
            (validateLandlordUpiId(id) != null ||
                validateUpiPayeeName(name) != null))) {
      throw const FormatException('Landlord payment details are invalid.');
    }
    return LandlordPaymentProfile(
      landlordId: landlordId,
      upiId: id,
      upiPayeeName: name,
    );
  }
}

String? validateLandlordUpiId(String? value) {
  final upiId = value?.trim() ?? '';
  if (!RegExp(r'^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$').hasMatch(upiId)) {
    return 'Enter a valid UPI ID, such as name@bank';
  }
  return null;
}

String? validateUpiPayeeName(String? value) {
  final name = value?.trim() ?? '';
  if (name.isEmpty || name.length > 100) {
    return 'Enter a payee name up to 100 characters';
  }
  return null;
}
