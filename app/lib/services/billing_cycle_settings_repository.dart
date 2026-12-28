import 'backend.dart';

import 'package:cloud_functions/cloud_functions.dart';

class BillingCycleSettings {
  const BillingCycleSettings({
    required this.draftDay,
    required this.sendDay,
    required this.timeZone,
    required this.configured,
  });

  static const defaults = BillingCycleSettings(
    draftDay: 25,
    sendDay: 1,
    timeZone: 'Asia/Kolkata',
    configured: false,
  );

  final int draftDay;
  final int sendDay;
  final String timeZone;
  final bool configured;

  factory BillingCycleSettings.fromCallableResponse(Object? response) {
    if (response is! Map ||
        response['draftDay'] is! int ||
        response['sendDay'] is! int ||
        response['timeZone'] != 'Asia/Kolkata' ||
        response['configured'] is! bool) {
      throw const FormatException(
        'Billing-cycle callable returned invalid settings.',
      );
    }
    final settings = BillingCycleSettings(
      draftDay: response['draftDay'] as int,
      sendDay: response['sendDay'] as int,
      timeZone: response['timeZone'] as String,
      configured: response['configured'] as bool,
    );
    settings.validate();
    return settings;
  }

  void validate() {
    if (draftDay < 1 || draftDay > 31 || sendDay < 1 || sendDay > 31) {
      throw const FormatException(
        'Billing-cycle days must be between 1 and 31.',
      );
    }
  }
}

typedef BillingCycleCallable = Future<Object?> Function(
  String name,
  Map<String, Object?> data,
);

abstract interface class BillingCycleSettingsRepository {
  Future<BillingCycleSettings> load();

  Future<BillingCycleSettings> save({
    required int draftDay,
    required int sendDay,
  });
}

class FirebaseBillingCycleSettingsRepository
    implements BillingCycleSettingsRepository {
  FirebaseBillingCycleSettingsRepository({BillingCycleCallable? call})
    : _call = call ?? _firebaseCall;

  final BillingCycleCallable _call;

  static Future<Object?> _firebaseCall(
    String name,
    Map<String, Object?> data,
  ) async {
    final response = await FirebaseFunctions.instance
        .backendCallable(name)
        .call(data);
    return response.data;
  }

  @override
  Future<BillingCycleSettings> load() async {
    return BillingCycleSettings.fromCallableResponse(
      await _call('getLandlordBillingCycleSettings', const {}),
    );
  }

  @override
  Future<BillingCycleSettings> save({
    required int draftDay,
    required int sendDay,
  }) async {
    final settings = BillingCycleSettings(
      draftDay: draftDay,
      sendDay: sendDay,
      timeZone: 'Asia/Kolkata',
      configured: true,
    );
    settings.validate();
    return BillingCycleSettings.fromCallableResponse(
      await _call('saveLandlordBillingCycleSettings', {
        'draftDay': draftDay,
        'sendDay': sendDay,
      }),
    );
  }
}
