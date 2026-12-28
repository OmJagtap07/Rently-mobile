import 'backend.dart';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

typedef FinancialReportCaller = Future<Object?> Function(
  Map<String, dynamic> input,
);

typedef CurrentUidProvider = String? Function();

class FinancialReportMetric {
  const FinancialReportMetric({required this.amountPaise, required this.count});

  final int amountPaise;
  final int count;

  static const zero = FinancialReportMetric(amountPaise: 0, count: 0);

  FinancialReportMetric add(FinancialReportMetric other) {
    return FinancialReportMetric(
      amountPaise: _addSafeIntegers(amountPaise, other.amountPaise),
      count: _addSafeIntegers(count, other.count),
    );
  }
}

class LandlordFinancialReportTotals {
  const LandlordFinancialReportTotals({
    required this.billed,
    required this.verifiedCollections,
    required this.pendingVerification,
    required this.outstanding,
    required this.overdue,
    required this.expenses,
    required this.securityDepositsReceived,
    required this.securityDepositsPending,
  });

  final FinancialReportMetric billed;
  final FinancialReportMetric verifiedCollections;
  final FinancialReportMetric pendingVerification;
  final FinancialReportMetric outstanding;
  final FinancialReportMetric overdue;
  final FinancialReportMetric expenses;
  final FinancialReportMetric securityDepositsReceived;
  final FinancialReportMetric securityDepositsPending;

  static const zero = LandlordFinancialReportTotals(
    billed: FinancialReportMetric.zero,
    verifiedCollections: FinancialReportMetric.zero,
    pendingVerification: FinancialReportMetric.zero,
    outstanding: FinancialReportMetric.zero,
    overdue: FinancialReportMetric.zero,
    expenses: FinancialReportMetric.zero,
    securityDepositsReceived: FinancialReportMetric.zero,
    securityDepositsPending: FinancialReportMetric.zero,
  );

  LandlordFinancialReportTotals add(LandlordFinancialReportTotals other) {
    return LandlordFinancialReportTotals(
      billed: billed.add(other.billed),
      verifiedCollections: verifiedCollections.add(other.verifiedCollections),
      pendingVerification: pendingVerification.add(other.pendingVerification),
      outstanding: outstanding.add(other.outstanding),
      overdue: overdue.add(other.overdue),
      expenses: expenses.add(other.expenses),
      securityDepositsReceived: securityDepositsReceived.add(
        other.securityDepositsReceived,
      ),
      securityDepositsPending: securityDepositsPending.add(
        other.securityDepositsPending,
      ),
    );
  }
}

abstract interface class LandlordFinancialReportRepository {
  Future<LandlordFinancialReportTotals> loadForProperties({
    required String landlordId,
    required String month,
    required List<String> propertyIds,
  });
}

class FirebaseLandlordFinancialReportRepository
    implements LandlordFinancialReportRepository {
  FirebaseLandlordFinancialReportRepository(this._currentUid, this._call);

  factory FirebaseLandlordFinancialReportRepository.firebase({
    FirebaseAuth? auth,
    FirebaseFunctions? functions,
  }) {
    final firebaseAuth = auth ?? FirebaseAuth.instance;
    final firebaseFunctions = functions ?? FirebaseFunctions.instance;
    return FirebaseLandlordFinancialReportRepository(
      () => firebaseAuth.currentUser?.uid,
      (input) async {
        final result = await firebaseFunctions
            .backendCallable('getPropertyFinancialReport')
            .call(input);
        return result.data;
      },
    );
  }

  static const _pageSize = 10;
  static const _metricNames = [
    'billed',
    'verifiedCollections',
    'pendingVerification',
    'outstanding',
    'overdue',
    'expenses',
    'securityDeposits',
  ];
  static const _cursorNames = [
    'bills',
    'payments',
    'expenses',
    'depositAttempts',
  ];

  final CurrentUidProvider _currentUid;
  final FinancialReportCaller _call;

  @override
  Future<LandlordFinancialReportTotals> loadForProperties({
    required String landlordId,
    required String month,
    required List<String> propertyIds,
  }) async {
    if (landlordId.trim().isEmpty) {
      throw ArgumentError.value(landlordId, 'landlordId');
    }
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      throw ArgumentError.value(month, 'month');
    }
    if (propertyIds.toSet().length != propertyIds.length) {
      throw ArgumentError.value(propertyIds, 'propertyIds');
    }

    _requireCurrentLandlord(landlordId);
    var totals = LandlordFinancialReportTotals.zero;
    for (final propertyId in propertyIds) {
      if (propertyId.trim().isEmpty) {
        throw ArgumentError.value(propertyId, 'propertyIds');
      }
      final propertyTotals = await _loadPropertyMonth(
        landlordId: landlordId,
        propertyId: propertyId,
        month: month,
      );
      totals = totals.add(propertyTotals);
    }
    _requireCurrentLandlord(landlordId);
    return totals;
  }

  Future<LandlordFinancialReportTotals> _loadPropertyMonth({
    required String landlordId,
    required String propertyId,
    required String month,
  }) async {
    Map<String, dynamic>? cursors;
    final pageKeys = <String>{};
    var totals = LandlordFinancialReportTotals.zero;
    var complete = false;

    while (!complete) {
      _requireCurrentLandlord(landlordId);
      final input = <String, dynamic>{
        'propertyId': propertyId,
        'month': month,
        'pageSize': _pageSize,
      };
      if (cursors != null) input['cursors'] = cursors;
      final rawResponse = await _call(input);
      _requireCurrentLandlord(landlordId);
      final page = _ReportPage.fromResponse(
        rawResponse,
        propertyId: propertyId,
        month: month,
      );
      if (!pageKeys.add(page.pageKey)) {
        throw const FormatException(
          'Financial report returned a repeated page key.',
        );
      }
      totals = totals.add(page.totals);
      complete = page.complete;
      cursors = page.cursors;
    }
    return totals;
  }

  void _requireCurrentLandlord(String landlordId) {
    if (_currentUid() != landlordId) {
      throw StateError(
        'The authenticated account changed while loading the report.',
      );
    }
  }
}

class _ReportPage {
  const _ReportPage({
    required this.pageKey,
    required this.totals,
    required this.cursors,
    required this.complete,
  });

  final String pageKey;
  final LandlordFinancialReportTotals totals;
  final Map<String, dynamic> cursors;
  final bool complete;

  factory _ReportPage.fromResponse(
    Object? response, {
    required String propertyId,
    required String month,
  }) {
    if (response is! Map) {
      throw const FormatException(
        'getPropertyFinancialReport returned a non-object response.',
      );
    }
    final data = Map<String, dynamic>.from(response);
    if (data['propertyId'] != propertyId || data['month'] != month) {
      throw const FormatException(
        'getPropertyFinancialReport returned a different report scope.',
      );
    }
    final pageKey = data['pageKey'];
    final complete = data['complete'];
    final rawTotals = data['pageTotals'];
    final rawCursors = data['cursors'];
    if (pageKey is! String ||
        pageKey.isEmpty ||
        complete is! bool ||
        rawTotals is! Map ||
        rawCursors is! Map) {
      throw const FormatException(
        'getPropertyFinancialReport returned an invalid page.',
      );
    }

    final pageTotals = Map<String, dynamic>.from(rawTotals);
    final cursors = Map<String, dynamic>.from(rawCursors);
    if (pageTotals.keys.toSet().containsAll(
          FirebaseLandlordFinancialReportRepository._metricNames,
        ) ==
        false) {
      throw const FormatException(
        'getPropertyFinancialReport omitted a page total.',
      );
    }
    final securityDepositTotals = pageTotals['securityDeposits'];
    if (securityDepositTotals is! Map) {
      throw const FormatException(
        'getPropertyFinancialReport returned invalid security-deposit totals.',
      );
    }
    final deposits = Map<String, dynamic>.from(securityDepositTotals);
    if (!deposits.keys.toSet().containsAll(['verified', 'pending'])) {
      throw const FormatException(
        'getPropertyFinancialReport omitted a security-deposit total.',
      );
    }
    if (cursors.keys.toSet().containsAll(
          FirebaseLandlordFinancialReportRepository._cursorNames,
        ) ==
        false) {
      throw const FormatException(
        'getPropertyFinancialReport omitted a cursor.',
      );
    }
    for (final cursorName
        in FirebaseLandlordFinancialReportRepository._cursorNames) {
      final cursor = cursors[cursorName];
      if (cursor != null && (cursor is! String || cursor.isEmpty)) {
        throw const FormatException(
          'getPropertyFinancialReport returned an invalid cursor.',
        );
      }
    }
    final allCursorsComplete = FirebaseLandlordFinancialReportRepository
        ._cursorNames
        .every((name) => cursors[name] == null);
    if (complete != allCursorsComplete) {
      throw const FormatException(
        'getPropertyFinancialReport returned inconsistent pagination state.',
      );
    }

    return _ReportPage(
      pageKey: pageKey,
      totals: LandlordFinancialReportTotals(
        billed: _parseMetric(pageTotals['billed']),
        verifiedCollections: _parseMetric(pageTotals['verifiedCollections']),
        pendingVerification: _parseMetric(pageTotals['pendingVerification']),
        outstanding: _parseMetric(pageTotals['outstanding']),
        overdue: _parseMetric(pageTotals['overdue']),
        expenses: _parseMetric(pageTotals['expenses']),
        securityDepositsReceived: _parseMetric(deposits['verified']),
        securityDepositsPending: _parseMetric(deposits['pending']),
      ),
      cursors: cursors,
      complete: complete,
    );
  }
}

FinancialReportMetric _parseMetric(Object? value) {
  if (value is! Map) {
    throw const FormatException(
      'getPropertyFinancialReport returned an invalid metric.',
    );
  }
  final metric = Map<String, dynamic>.from(value);
  final amount = metric['amountPaise'];
  final count = metric['count'];
  if (amount is! int ||
      count is! int ||
      amount.abs() > 9007199254740991 ||
      count < 0 ||
      count > 9007199254740991) {
    throw const FormatException(
      'getPropertyFinancialReport returned an invalid metric value.',
    );
  }
  return FinancialReportMetric(amountPaise: amount, count: count);
}

int _addSafeIntegers(int left, int right) {
  const max = 9007199254740991;
  const min = -max;
  final result = left + right;
  if (result < min || result > max) {
    throw const FormatException(
      'Financial report totals exceed the supported integer range.',
    );
  }
  return result;
}
