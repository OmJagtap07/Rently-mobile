import 'package:app/services/landlord_financial_report_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FirebaseLandlordFinancialReportRepository', () {
    late String currentUid;

    setUp(() {
      currentUid = 'landlord-1';
    });

    test(
      'follows report cursors and sums backend page totals as integers',
      () async {
        final calls = <Map<String, dynamic>>[];
        final pages = <Object?>[
          _reportPage(
            pageKey: 'page-1',
            complete: false,
            cursors: {
              'bills': 'bill-cursor',
              'payments': null,
              'expenses': null,
              'depositAttempts': null,
            },
            billed: _metric(1250, 1),
            verifiedCollections: _metric(750, 1),
            pendingVerification: _metric(300, 1),
            outstanding: _metric(500, 1),
            overdue: _metric(200, 1),
            expenses: _metric(-25, 1),
            securityDeposits: {
              'verified': _metric(500, 1),
              'pending': _metric(200, 1),
            },
          ),
          _reportPage(
            pageKey: 'page-2',
            complete: true,
            cursors: {
              'bills': null,
              'payments': null,
              'expenses': null,
              'depositAttempts': null,
            },
            billed: _metric(2500, 1),
            verifiedCollections: _metric(1000, 1),
            pendingVerification: _metric(0, 0),
            outstanding: _metric(1500, 1),
            overdue: _metric(0, 0),
            expenses: _metric(125, 1),
            securityDeposits: {
              'verified': _metric(250, 1),
              'pending': _metric(0, 0),
            },
          ),
        ];
        final repository = FirebaseLandlordFinancialReportRepository(
          () => currentUid,
          (input) async {
            calls.add(Map<String, dynamic>.from(input));
            return pages.removeAt(0);
          },
        );

        final totals = await repository.loadForProperties(
          landlordId: 'landlord-1',
          month: '2026-11',
          propertyIds: const ['property-1'],
        );

        expect(totals.billed.amountPaise, 3750);
        expect(totals.billed.count, 2);
        expect(totals.verifiedCollections.amountPaise, 1750);
        expect(totals.pendingVerification.amountPaise, 300);
        expect(totals.outstanding.amountPaise, 2000);
        expect(totals.overdue.amountPaise, 200);
        expect(totals.expenses.amountPaise, 100);
        expect(totals.securityDepositsReceived.amountPaise, 750);
        expect(totals.securityDepositsPending.amountPaise, 200);
        expect(calls, hasLength(2));
        expect(calls.first, {
          'propertyId': 'property-1',
          'month': '2026-11',
          'pageSize': 10,
        });
        expect(calls[1]['cursors'], {
          'bills': 'bill-cursor',
          'payments': null,
          'expenses': null,
          'depositAttempts': null,
        });
      },
    );

    test('stops report paging if the authenticated UID changes', () async {
      var calls = 0;
      final repository = FirebaseLandlordFinancialReportRepository(
        () => currentUid,
        (input) async {
          calls++;
          currentUid = 'landlord-2';
          return _reportPage(
            pageKey: 'page-1',
            complete: false,
            cursors: {
              'bills': 'next-page',
              'payments': null,
              'expenses': null,
              'depositAttempts': null,
            },
            billed: _metric(1, 1),
            verifiedCollections: _metric(0, 0),
            pendingVerification: _metric(0, 0),
            outstanding: _metric(1, 1),
            overdue: _metric(0, 0),
            expenses: _metric(0, 0),
            securityDeposits: {
              'verified': _metric(0, 0),
              'pending': _metric(0, 0),
            },
          );
        },
      );

      await expectLater(
        repository.loadForProperties(
          landlordId: 'landlord-1',
          month: '2026-11',
          propertyIds: const ['property-1'],
        ),
        throwsA(isA<StateError>()),
      );
      expect(calls, 1);
    });

    test(
      'does not call Functions when the landlord has no properties',
      () async {
        var calls = 0;
        final repository = FirebaseLandlordFinancialReportRepository(
          () => currentUid,
          (_) async {
            calls++;
            return null;
          },
        );

        final totals = await repository.loadForProperties(
          landlordId: 'landlord-1',
          month: '2026-11',
          propertyIds: const [],
        );

        expect(totals.billed.amountPaise, 0);
        expect(calls, 0);
      },
    );

    test(
      'surfaces malformed callable responses instead of defaulting totals',
      () async {
        final repository = FirebaseLandlordFinancialReportRepository(
          () => currentUid,
          (_) async => {'propertyId': 'property-1'},
        );

        await expectLater(
          repository.loadForProperties(
            landlordId: 'landlord-1',
            month: '2026-11',
            propertyIds: const ['property-1'],
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );
  });
}

Map<String, int> _metric(int amountPaise, int count) => {
  'amountPaise': amountPaise,
  'count': count,
};

Map<String, Object?> _reportPage({
  required String pageKey,
  required bool complete,
  required Map<String, Object?> cursors,
  required Map<String, int> billed,
  required Map<String, int> verifiedCollections,
  required Map<String, int> pendingVerification,
  required Map<String, int> outstanding,
  required Map<String, int> overdue,
  required Map<String, int> expenses,
  required Map<String, Object?> securityDeposits,
}) => {
  'propertyId': 'property-1',
  'month': '2026-11',
  'pageKey': pageKey,
  'pageTotals': {
    'billed': billed,
    'verifiedCollections': verifiedCollections,
    'pendingVerification': pendingVerification,
    'outstanding': outstanding,
    'overdue': overdue,
    'expenses': expenses,
    'securityDeposits': securityDeposits,
  },
  'cursors': cursors,
  'complete': complete,
};
