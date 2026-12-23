class TenantJoinApplication {
  const TenantJoinApplication({
    required this.fullName,
    required this.phoneNumber,
    required this.peopleStaying,
    required this.expectedMoveInDate,
    required this.occupation,
    required this.organizationName,
    required this.message,
  });

  final String fullName;
  final String phoneNumber;
  final String peopleStaying;
  final String expectedMoveInDate;
  final String occupation;
  final String organizationName;
  final String message;

  Map<String, dynamic> toCallableDetails() => {
    'fullName': fullName.trim(),
    'phoneNumber': phoneNumber.trim(),
    'peopleStaying': peopleStaying,
    'expectedMoveInDate': expectedMoveInDate,
    'occupation': occupation,
    'organizationName': organizationName.trim(),
  };
}
