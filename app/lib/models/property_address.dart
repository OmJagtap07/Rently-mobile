class PropertyAddress {
  const PropertyAddress({
    required this.streetAddress,
    required this.locality,
    required this.city,
    required this.state,
    required this.pinCode,
  });

  static const maxStreetAddressLength = 160;
  static const maxLocalityLength = 100;
  static const maxCityLength = 100;
  static const maxStateLength = 100;

  final String streetAddress;
  final String locality;
  final String city;
  final String state;
  final String pinCode;

  String get formatted => [
    streetAddress,
    locality,
    city,
    state,
    pinCode,
  ].map((part) => part.trim()).where((part) => part.isNotEmpty).join(', ');

  Map<String, String> toMap() => {
    'streetAddress': streetAddress.trim(),
    'locality': locality.trim(),
    'city': city.trim(),
    'state': state.trim(),
    'pinCode': pinCode.trim(),
  };

  static PropertyAddress? fromMap(Map<String, dynamic> data) {
    final streetAddress = data['streetAddress'];
    final locality = data['locality'];
    final city = data['city'];
    final state = data['state'];
    final pinCode = data['pinCode'];
    if (streetAddress is! String ||
        locality is! String ||
        city is! String ||
        state is! String ||
        pinCode is! String) {
      return null;
    }
    return PropertyAddress(
      streetAddress: streetAddress,
      locality: locality,
      city: city,
      state: state,
      pinCode: pinCode,
    );
  }
}

String? validatePropertyName(String? value) {
  final name = value?.trim() ?? '';
  if (name.isEmpty) return 'Enter a property name';
  if (name.length > 100) return 'Use 100 characters or fewer';
  return null;
}

String? validateStreetAddress(String? value) {
  final address = value?.trim() ?? '';
  if (address.isEmpty) return 'Enter the street address';
  if (address.length > PropertyAddress.maxStreetAddressLength) {
    return 'Use 160 characters or fewer';
  }
  return null;
}

String? validatePropertyLocality(String? value) {
  final locality = value?.trim() ?? '';
  if (locality.isEmpty) return 'Enter the locality';
  if (locality.length > PropertyAddress.maxLocalityLength) {
    return 'Use 100 characters or fewer';
  }
  return null;
}

String? validatePropertyCity(String? value) {
  final city = value?.trim() ?? '';
  if (city.isEmpty) return 'Enter the city';
  if (city.length > PropertyAddress.maxCityLength) {
    return 'Use 100 characters or fewer';
  }
  return null;
}

String? validatePropertyState(String? value) {
  final state = value?.trim() ?? '';
  if (state.isEmpty) return 'Enter the state';
  if (state.length > PropertyAddress.maxStateLength) {
    return 'Use 100 characters or fewer';
  }
  return null;
}

String? validatePropertyPinCode(String? value) {
  if (!RegExp(r'^[0-9]{6}$').hasMatch(value?.trim() ?? '')) {
    return 'Enter a 6-digit PIN code';
  }
  return null;
}

String? validateGoogleMapsLink(String? value) {
  final link = value?.trim() ?? '';
  if (link.isEmpty) return null;
  final uri = Uri.tryParse(link);
  final host = uri?.host.toLowerCase() ?? '';
  final isGoogleMapsHost =
      host == 'google.com' ||
      host.endsWith('.google.com') ||
      host == 'goo.gl' ||
      host.endsWith('.goo.gl');
  if (uri == null ||
      uri.scheme.toLowerCase() != 'https' ||
      uri.userInfo.isNotEmpty ||
      !isGoogleMapsHost) {
    return 'Enter a valid Google Maps HTTPS link';
  }
  return null;
}

List<String> propertyAddressErrors(PropertyAddress address) {
  return [
    validateStreetAddress(address.streetAddress),
    validatePropertyLocality(address.locality),
    validatePropertyCity(address.city),
    validatePropertyState(address.state),
    validatePropertyPinCode(address.pinCode),
  ].whereType<String>().toList(growable: false);
}

String displayPropertyAddress(Map<String, dynamic> data) {
  final structured = PropertyAddress.fromMap(data);
  if (structured != null && structured.formatted.isNotEmpty) {
    return structured.formatted;
  }
  final legacyAddress = data['address'];
  return legacyAddress is String ? legacyAddress.trim() : '';
}
