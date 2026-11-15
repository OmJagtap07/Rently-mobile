import 'package:app/services/landlord_expense_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = '123e4567-e89b-42d3-a456-426614174000';

Map<String, dynamic> _expenseData({
  String landlordId = 'landlord-1',
  String propertyId = 'property-1',
}) => {
  'landlordId': landlordId,
  'propertyId': propertyId,
  'category': 'repair',
  'description': 'Kitchen tap',
  'amount': 125050,
  'date': '2026-03-05',
  'status': 'active',
  'version': 2,
};

void main() {
  test('parses rupee input into integer paise without floating point', () {
    expect(parseExpenseAmountToPaise('1250'), 125000);
    expect(parseExpenseAmountToPaise('1250.5'), 125050);
    expect(parseExpenseAmountToPaise('1250.50'), 125050);
    expect(parseExpenseAmountToPaise('1.001'), isNull);
    expect(parseExpenseAmountToPaise('₹1250'), isNull);
    expect(parseExpenseAmountToPaise('90071992547409.92'), isNull);
    expect(formatExpenseAmountInput(125050), '1250.50');
  });

  test('validates actual calendar dates', () {
    expect(isValidExpenseDateInput('2024-02-29'), isTrue);
    expect(isValidExpenseDateInput('2025-02-29'), isFalse);
    expect(isValidExpenseDateInput('2025-2-09'), isFalse);
  });

  test(
    'queries expenses only after checking selected property ownership',
    () async {
      String? watchedLandlord;
      String? watchedProperty;
      final repository = FirebaseLandlordExpenseRepository(
        uidProvider: () => 'landlord-1',
        roleProvider: () async => 'landlord',
        getDocument: (collection, id) async {
          expect(collection, 'properties');
          expect(id, 'property-1');
          return {'landlordId': 'landlord-1'};
        },
        watchExpenseDocuments: (landlordId, propertyId) {
          watchedLandlord = landlordId;
          watchedProperty = propertyId;
          return Stream.value([MapEntry('expense-1', _expenseData())]);
        },
      );

      final expenses = await repository.watchExpenses('property-1').first;

      expect(watchedLandlord, 'landlord-1');
      expect(watchedProperty, 'property-1');
      expect(expenses.single.id, 'expense-1');
    },
  );

  test('rejects expense data returned outside the selected owner/property', () {
    final repository = FirebaseLandlordExpenseRepository(
      uidProvider: () => 'landlord-1',
      roleProvider: () async => 'landlord',
      getDocument: (_, _) async => {'landlordId': 'landlord-1'},
      watchExpenseDocuments: (_, _) => Stream.value([
        MapEntry('foreign', _expenseData(propertyId: 'property-2')),
      ]),
    );

    expect(
      repository.watchExpenses('property-1'),
      emitsError(isA<FormatException>()),
    );
  });

  test('treats a missing legacy version as zero but rejects explicit null', () {
    final legacyData = _expenseData()..remove('version');
    final legacy = LandlordExpense.fromDocument(
      'legacy-expense',
      legacyData,
      landlordId: 'landlord-1',
      propertyId: 'property-1',
    );
    expect(legacy.version, 0);

    expect(
      () => LandlordExpense.fromDocument(
        'invalid-expense',
        _expenseData()..['version'] = null,
        landlordId: 'landlord-1',
        propertyId: 'property-1',
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('creates through the callable without sending a landlord ID', () async {
    Map<String, dynamic>? sentData;
    final repository = FirebaseLandlordExpenseRepository(
      uidProvider: () => 'landlord-1',
      roleProvider: () async => 'landlord',
      getDocument: (_, _) async => {'landlordId': 'landlord-1'},
      callable: (name, data) async {
        expect(name, 'createExpense');
        sentData = data;
        return {
          'success': true,
          'expenseId': _key,
          'eventId': _key,
          'version': 0,
        };
      },
      idempotencyKeyGenerator: () => _key,
    );

    final result = await repository.createExpense(
      propertyId: 'property-1',
      category: 'repair',
      description: 'Kitchen tap',
      amountPaise: 125050,
      date: '2026-03-05',
    );

    expect(result.expenseId, _key);
    expect(sentData, {
      'propertyId': 'property-1',
      'category': 'repair',
      'amount': 125050,
      'date': '2026-03-05',
      'idempotencyKey': _key,
      'description': 'Kitchen tap',
    });
    expect(sentData!.containsKey('landlordId'), isFalse);
  });

  test('sends corrections and archive actions to trusted callables', () async {
    final calls = <MapEntry<String, Map<String, dynamic>>>[];
    final repository = FirebaseLandlordExpenseRepository(
      uidProvider: () => 'landlord-1',
      roleProvider: () async => 'landlord',
      getDocument: (_, _) async => {'landlordId': 'landlord-1'},
      callable: (name, data) async {
        calls.add(MapEntry(name, data));
        return {
          'success': true,
          'expenseId': 'expense-1',
          'eventId': _key,
          'version': 3,
        };
      },
      idempotencyKeyGenerator: () => _key,
    );
    final expense = LandlordExpense.fromDocument(
      'expense-1',
      _expenseData(),
      landlordId: 'landlord-1',
      propertyId: 'property-1',
    );

    await repository.correctExpense(
      expense: expense,
      changes: {'date': '2026-03-06', 'amount': 130000},
      reason: 'Corrected invoice total',
    );
    await repository.archiveExpense(expense);
    await repository.unarchiveExpense(expense);

    expect(calls.map((call) => call.key), [
      'correctExpense',
      'archiveExpense',
      'unarchiveExpense',
    ]);
    expect(calls[0].value['expectedVersion'], 2);
    expect(calls[0].value['changes'], {'date': '2026-03-06', 'amount': 130000});
    expect(calls[0].value['reason'], 'Corrected invoice total');
    expect(calls[0].value['idempotencyKey'], _key);
  });

  test(
    'rejects unknown correction fields before calling the backend',
    () async {
      var callableInvoked = false;
      final repository = FirebaseLandlordExpenseRepository(
        uidProvider: () => 'landlord-1',
        roleProvider: () async => 'landlord',
        getDocument: (_, _) async => {'landlordId': 'landlord-1'},
        callable: (_, _) async {
          callableInvoked = true;
          return {};
        },
      );
      final expense = LandlordExpense.fromDocument(
        'expense-1',
        _expenseData(),
        landlordId: 'landlord-1',
        propertyId: 'property-1',
      );

      await expectLater(
        repository.correctExpense(
          expense: expense,
          changes: {'status': 'archived'},
          reason: 'Not an allowed correction',
        ),
        throwsA(isA<FormatException>()),
      );
      expect(callableInvoked, isFalse);
    },
  );

  test(
    'parses authorized audit events and keeps snapshots available',
    () async {
      final repository = FirebaseLandlordExpenseRepository(
        uidProvider: () => 'landlord-1',
        roleProvider: () async => 'landlord',
        getDocument: (collection, _) async => switch (collection) {
          'expenses' => _expenseData(),
          'properties' => {'landlordId': 'landlord-1'},
          _ => null,
        },
        getAuditDocuments: (_) async => [
          MapEntry(_key, {
            'expenseId': 'expense-1',
            'eventType': 'correction',
            'actorId': 'landlord-1',
            'createdAt': Timestamp.fromDate(DateTime.utc(2026, 3, 6)),
            'version': 3,
            'idempotencyKey': _key,
            'reason': 'Corrected invoice',
            'before': {'amount': 125050, 'date': '2026-03-05', 'version': 2},
            'after': {'amount': 130000, 'date': '2026-03-06', 'version': 3},
          }),
        ],
      );
      final expense = LandlordExpense.fromDocument(
        'expense-1',
        _expenseData(),
        landlordId: 'landlord-1',
        propertyId: 'property-1',
      );

      final events = await repository.getAuditHistory(expense);

      expect(events.single.eventType, 'correction');
      expect(events.single.actorId, 'landlord-1');
      expect(events.single.reason, 'Corrected invoice');
      expect(events.single.before!['date'], '2026-03-05');
      expect(events.single.after['amount'], 130000);
    },
  );
}
