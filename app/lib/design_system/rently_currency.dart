String formatIndianRupeesFromPaise(int amountPaise) {
  final absoluteAmount = amountPaise.abs();
  final rupees = absoluteAmount ~/ 100;
  final paise = absoluteAmount % 100;
  final sign = amountPaise < 0 ? '-' : '';
  final formattedRupees = _groupIndianDigits(rupees.toString());
  final fraction = paise == 0 ? '' : '.${paise.toString().padLeft(2, '0')}';
  return '$sign₹$formattedRupees$fraction';
}

String _groupIndianDigits(String digits) {
  if (digits.length <= 3) return digits;

  var remaining = digits.substring(0, digits.length - 3);
  final groups = <String>[digits.substring(digits.length - 3)];
  while (remaining.length > 2) {
    groups.insert(0, remaining.substring(remaining.length - 2));
    remaining = remaining.substring(0, remaining.length - 2);
  }
  groups.insert(0, remaining);
  return groups.join(',');
}
