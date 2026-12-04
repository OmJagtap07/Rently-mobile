import 'dart:async';

import 'package:app/dashboards/landlord/landlord_expense_management_screen.dart';
import 'package:app/services/landlord_expense_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _historyKey = '123e4567-e89b-42d3-a456-426614174000';

LandlordExpense _expense({
  String id = 'expense-1',
  String propertyId = 'property-1',
  String category = 'Repair',
  String? description = 'Kitchen tap',
  int amountPaise = 125050,
  String date = '2026-03-05',
  String status = 'active',
  int version = 0,
}) => LandlordExpense(
  id: id,
  propertyId: propertyId,
  landlordId: 'landlord-1',
  category: category,
  description: description,
  amountPaise: amountPaise,
  date: date,
  status: status,
  version: version,
);

class FakeLandlordExpenseRepository implements LandlordExpenseRepository {
  FakeLandlordExpenseRepository({
    this.propertyStream,
    List<LandlordExpense>? expenses,
  }) : expenses = expenses ?? [_expense()];

  Stream<List<ExpenseProperty>>? propertyStream;
  final List<LandlordExpense> expenses;
  final List<String> watchedPropertyIds = [];
  final List<Map<String, dynamic>> createCalls = [];
  final List<Map<String, dynamic>> correctionCalls = [];
  int archiveCalls = 0;
  int unarchiveCalls = 0;
  Object? correctionError;
  List<ExpenseAuditEvent> auditEvents = [];

  @override
  Stream<List<ExpenseProperty>> watchProperties() =>
      propertyStream ??
      Stream.value(const [
        ExpenseProperty(
          id: 'property-1',
          landlordId: 'landlord-1',
          name: 'Maple House',
        ),
        ExpenseProperty(
          id: 'property-2',
          landlordId: 'landlord-1',
          name: 'Pine Court',
        ),
      ]);

  @override
  Stream<List<LandlordExpense>> watchExpenses(String propertyId) {
    watchedPropertyIds.add(propertyId);
    return Stream.value(
      expenses.where((expense) => expense.propertyId == propertyId).toList(),
    );
  }

  @override
  Future<List<ExpenseAuditEvent>> getAuditHistory(
    LandlordExpense expense,
  ) async => auditEvents;

  @override
  Future<ExpenseOperationResult> createExpense({
    required String propertyId,
    required String category,
    required String? description,
    required int amountPaise,
    required String date,
  }) async {
    createCalls.add({
      'propertyId': propertyId,
      'category': category,
      'description': description,
      'amount': amountPaise,
      'date': date,
    });
    expenses.add(
      _expense(
        id: 'new-expense',
        propertyId: propertyId,
        category: category,
        description: description,
        amountPaise: amountPaise,
        date: date,
      ),
    );
    return const ExpenseOperationResult(
      expenseId: 'new-expense',
      eventId: _historyKey,
      version: 0,
    );
  }

  @override
  Future<ExpenseOperationResult> correctExpense({
    required LandlordExpense expense,
    required Map<String, dynamic> changes,
    required String reason,
  }) async {
    if (correctionError != null) throw correctionError!;
    correctionCalls.add({'changes': changes, 'reason': reason});
    final index = expenses.indexWhere((item) => item.id == expense.id);
    expenses[index] = _expense(
      id: expense.id,
      propertyId: expense.propertyId,
      category: changes['category'] as String? ?? expense.category,
      description: changes.containsKey('description')
          ? changes['description'] as String?
          : expense.description,
      amountPaise: changes['amount'] as int? ?? expense.amountPaise,
      date: changes['date'] as String? ?? expense.date,
      status: expense.status,
      version: expense.version + 1,
    );
    return ExpenseOperationResult(
      expenseId: expense.id,
      eventId: _historyKey,
      version: expense.version + 1,
    );
  }

  @override
  Future<ExpenseOperationResult> archiveExpense(LandlordExpense expense) async {
    archiveCalls++;
    _updateStatus(expense, 'archived');
    return ExpenseOperationResult(
      expenseId: expense.id,
      eventId: _historyKey,
      version: expense.version + 1,
    );
  }

  @override
  Future<ExpenseOperationResult> unarchiveExpense(
    LandlordExpense expense,
  ) async {
    unarchiveCalls++;
    _updateStatus(expense, 'active');
    return ExpenseOperationResult(
      expenseId: expense.id,
      eventId: _historyKey,
      version: expense.version + 1,
    );
  }

  void _updateStatus(LandlordExpense expense, String status) {
    final index = expenses.indexWhere((item) => item.id == expense.id);
    expenses[index] = _expense(
      id: expense.id,
      propertyId: expense.propertyId,
      category: expense.category,
      description: expense.description,
      amountPaise: expense.amountPaise,
      date: expense.date,
      status: status,
      version: expense.version + 1,
    );
  }
}

Future<void> _pumpExpenseScreen(
  WidgetTester tester,
  LandlordExpenseRepository repository,
) async {
  await tester.pumpWidget(
    MaterialApp(home: LandlordExpenseManagementScreen(repository: repository)),
  );
  await tester.pumpAndSettle();
}

Future<void> _enterCorrection(
  WidgetTester tester, {
  String amount = '1300.00',
  String reason = 'Corrected invoice',
}) async {
  await tester.tap(find.byKey(const Key('expense-edit-expense-1')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('expense-amount-field')), amount);
  await tester.enterText(
    find.byKey(const Key('expense-correction-reason-field')),
    reason,
  );
}

void main() {
  testWidgets('shows expense loading state then empty state', (tester) async {
    final controller = StreamController<List<ExpenseProperty>>();
    final repository = FakeLandlordExpenseRepository(
      propertyStream: controller.stream,
      expenses: [],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LandlordExpenseManagementScreen(repository: repository),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const Key('landlord-expense-properties-loading')),
      findsOneWidget,
    );

    controller.add(const [
      ExpenseProperty(
        id: 'property-1',
        landlordId: 'landlord-1',
        name: 'Maple House',
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('landlord-expense-empty')), findsOneWidget);
    await controller.close();
  });

  testWidgets('shows property loading errors and a retry action', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository(
      propertyStream: Stream.error(
        FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
          message: 'Denied',
        ),
      ),
    );
    await _pumpExpenseScreen(tester, repository);

    expect(find.byKey(const Key('landlord-expense-error')), findsOneWidget);
    expect(
      find.text('Only the owning landlord can view these expenses.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('retry-landlord-expenses')), findsOneWidget);
  });

  testWidgets('shows active and archived expenses in the selected property', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository(
      expenses: [
        _expense(),
        _expense(
          id: 'archived-expense',
          category: 'Utility',
          status: 'archived',
        ),
        _expense(id: 'other-property', propertyId: 'property-2'),
      ],
    );
    await _pumpExpenseScreen(tester, repository);

    expect(find.byKey(const Key('expense-card-expense-1')), findsOneWidget);
    expect(
      find.byKey(const Key('expense-card-archived-expense')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('expense-card-other-property')), findsNothing);
    expect(find.text('Amount: ₹1,250.50'), findsWidgets);
    expect(repository.watchedPropertyIds, ['property-1']);
  });

  testWidgets('switches the authorized property filter', (tester) async {
    final repository = FakeLandlordExpenseRepository();
    await _pumpExpenseScreen(tester, repository);

    await tester.tap(find.byKey(const Key('landlord-expense-property-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pine Court').last);
    await tester.pumpAndSettle();

    expect(repository.watchedPropertyIds, ['property-1', 'property-2']);
    expect(find.byKey(const Key('landlord-expense-empty')), findsOneWidget);
  });

  testWidgets('filters property expenses by category and archive status', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository(
      expenses: [
        _expense(),
        _expense(
          id: 'archived-utility',
          category: 'Utility',
          status: 'archived',
        ),
        _expense(id: 'active-utility', category: 'Utility'),
      ],
    );
    await _pumpExpenseScreen(tester, repository);

    await tester.tap(find.byKey(const Key('landlord-expense-status-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('landlord-expense-category-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Utility').last);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('expense-card-archived-utility')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('expense-card-expense-1')), findsNothing);
    expect(find.byKey(const Key('expense-card-active-utility')), findsNothing);
  });

  testWidgets('validates creation and submits integer paise to repository', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository(expenses: []);
    await _pumpExpenseScreen(tester, repository);
    await tester.tap(find.byKey(const Key('create-expense')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-expense')));
    await tester.pumpAndSettle();

    expect(find.text('Enter a category.'), findsOneWidget);
    expect(repository.createCalls, isEmpty);

    await tester.enterText(
      find.byKey(const Key('expense-category-field')),
      '  Repair  ',
    );
    await tester.enterText(
      find.byKey(const Key('expense-description-field')),
      'Kitchen tap',
    );
    await tester.enterText(
      find.byKey(const Key('expense-amount-field')),
      '1250.50',
    );
    await tester.tap(find.byKey(const Key('save-expense')));
    await tester.pumpAndSettle();

    expect(repository.createCalls, hasLength(1));
    expect(repository.createCalls.single['propertyId'], 'property-1');
    expect(repository.createCalls.single['category'], 'Repair');
    expect(repository.createCalls.single['amount'], 125050);
    expect(find.byKey(const Key('expense-card-new-expense')), findsOneWidget);
  });

  testWidgets('requires a correction reason and permits archived corrections', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository(
      expenses: [_expense(status: 'archived')],
    );
    await _pumpExpenseScreen(tester, repository);
    await tester.tap(find.byKey(const Key('expense-edit-expense-1')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('expense-amount-field')),
      '1300.00',
    );
    await tester.tap(find.byKey(const Key('save-expense')));
    await tester.pumpAndSettle();

    expect(find.text('Enter a correction reason.'), findsOneWidget);
    expect(repository.correctionCalls, isEmpty);

    await tester.enterText(
      find.byKey(const Key('expense-correction-reason-field')),
      'Updated invoice',
    );
    await tester.tap(find.byKey(const Key('save-expense')));
    await tester.pumpAndSettle();

    expect(repository.correctionCalls, hasLength(1));
    expect(repository.correctionCalls.single['reason'], 'Updated invoice');
    expect(repository.correctionCalls.single['changes'], {'amount': 130000});
    expect(find.text('Archived'), findsOneWidget);
  });

  testWidgets('requires confirmation for archive and unarchive', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository();
    await _pumpExpenseScreen(tester, repository);

    await tester.tap(find.byKey(const Key('expense-archive-expense-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repository.archiveCalls, 0);

    await tester.tap(find.byKey(const Key('expense-archive-expense-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-expense-status')));
    await tester.pumpAndSettle();
    expect(repository.archiveCalls, 1);
    expect(find.text('Archived'), findsOneWidget);

    await tester.tap(find.byKey(const Key('expense-archive-expense-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-expense-status')));
    await tester.pumpAndSettle();
    expect(repository.unarchiveCalls, 1);
    expect(find.text('Active'), findsOneWidget);
  });

  testWidgets('shows stale-version errors without closing correction dialog', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository()
      ..correctionError = FirebaseFunctionsException(
        code: 'failed-precondition',
        message: 'Stale expense version',
      );
    await _pumpExpenseScreen(tester, repository);
    await _enterCorrection(tester);
    await tester.tap(find.byKey(const Key('save-expense')));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This expense changed or its status is no longer valid. '
        'Close this form and reopen the expense before retrying.',
      ),
      findsOneWidget,
    );
    expect(find.text('Correct expense'), findsOneWidget);
  });

  testWidgets('shows authorization errors returned by the backend', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository()
      ..correctionError = FirebaseFunctionsException(
        code: 'permission-denied',
        message: 'Not owner',
      );
    await _pumpExpenseScreen(tester, repository);
    await _enterCorrection(tester);
    await tester.tap(find.byKey(const Key('save-expense')));
    await tester.pumpAndSettle();

    expect(
      find.text('You are not authorized to manage this expense.'),
      findsOneWidget,
    );
  });

  testWidgets('shows authorized audit metadata and before/after values', (
    tester,
  ) async {
    final repository = FakeLandlordExpenseRepository()
      ..auditEvents = [
        ExpenseAuditEvent(
          id: _historyKey,
          expenseId: 'expense-1',
          eventType: 'correction',
          actorId: 'landlord-1',
          createdAt: DateTime.utc(2026, 3, 6, 9, 30),
          version: 1,
          reason: 'Corrected invoice',
          before: const {
            'category': 'Repair',
            'amount': 125050,
            'date': '2026-03-05',
            'version': 0,
          },
          after: const {
            'category': 'Repair',
            'amount': 130000,
            'date': '2026-03-06',
            'version': 1,
          },
        ),
      ];
    await _pumpExpenseScreen(tester, repository);
    await tester.tap(find.byKey(const Key('expense-history-expense-1')));
    await tester.pumpAndSettle();

    expect(find.text('Actor: landlord-1'), findsOneWidget);
    expect(find.text('Reason: Corrected invoice'), findsOneWidget);
    expect(find.text('Recorded: 2026-03-06 09:30 UTC'), findsOneWidget);
    await tester.tap(find.byKey(Key('expense-audit-event-$_historyKey')));
    await tester.pumpAndSettle();
    expect(find.text('amount: ₹1,250.50'), findsOneWidget);
    expect(find.text('amount: ₹1,300'), findsOneWidget);
  });
}
