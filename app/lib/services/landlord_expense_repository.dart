import 'backend.dart';

import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

typedef LandlordExpenseDocument = MapEntry<String, Map<String, dynamic>>;
typedef LandlordExpensePropertyStream =
    Stream<List<LandlordExpenseDocument>> Function(String landlordId);
typedef LandlordExpenseDocumentStream =
    Stream<List<LandlordExpenseDocument>> Function(
      String landlordId,
      String propertyId,
    );
typedef LandlordExpenseDocumentGetter = Future<Map<String, dynamic>?> Function(
  String collection,
  String id,
);
typedef LandlordExpenseAuditGetter =
    Future<List<LandlordExpenseDocument>> Function(String expenseId);
typedef LandlordExpenseCallable = Future<Map<String, dynamic>> Function(
  String name,
  Map<String, dynamic> data,
);
typedef LandlordExpenseRoleGetter = Future<String?> Function();

const _maxSafeExpenseAmount = 9007199254740991;
final _expenseUuidPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

int? parseExpenseAmountToPaise(String value) {
  final match = RegExp(r'^(-?)(\d+)(?:\.(\d{1,2}))?$').firstMatch(value.trim());
  if (match == null) return null;

  final rupees = BigInt.tryParse(match.group(2)!);
  final paise = BigInt.tryParse((match.group(3) ?? '').padRight(2, '0'));
  if (rupees == null || paise == null) return null;

  final amount = rupees * BigInt.from(100) + paise;
  final signedAmount = match.group(1) == '-' ? -amount : amount;
  if (signedAmount.abs() > BigInt.from(_maxSafeExpenseAmount)) return null;
  return signedAmount.toInt();
}

String formatExpenseAmountInput(int amountPaise) {
  final absoluteAmount = amountPaise.abs();
  final sign = amountPaise < 0 ? '-' : '';
  return '$sign${absoluteAmount ~/ 100}.'
      '${(absoluteAmount % 100).toString().padLeft(2, '0')}';
}

bool isValidExpenseDateInput(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return false;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (year < 1 || month < 1 || month > 12) return false;
  final date = DateTime.utc(year, month, day);
  return date.year == year && date.month == month && date.day == day;
}

class ExpenseProperty {
  const ExpenseProperty({
    required this.id,
    required this.landlordId,
    required this.name,
  });

  final String id;
  final String landlordId;
  final String name;

  factory ExpenseProperty.fromDocument(
    String id,
    Map<String, dynamic> data,
    String landlordId,
  ) {
    if (data['landlordId'] != landlordId) {
      throw const FormatException(
        'Property list contains a different landlord’s property.',
      );
    }
    return ExpenseProperty(
      id: id,
      landlordId: landlordId,
      name: _optionalString(data['name']) ?? 'Unnamed property',
    );
  }
}

class LandlordExpense {
  const LandlordExpense({
    required this.id,
    required this.propertyId,
    required this.landlordId,
    required this.category,
    required this.amountPaise,
    required this.date,
    required this.status,
    required this.version,
    this.description,
  });

  final String id;
  final String propertyId;
  final String landlordId;
  final String category;
  final String? description;
  final int amountPaise;
  final String date;
  final String status;
  final int version;

  factory LandlordExpense.fromDocument(
    String id,
    Map<String, dynamic> data, {
    required String landlordId,
    required String propertyId,
  }) {
    final documentLandlordId = data['landlordId'];
    final documentPropertyId = data['propertyId'];
    final category = data['category'];
    final amount = data['amount'];
    final date = data['date'];
    final status = data['status'];
    final hasVersion = data.containsKey('version');
    final rawVersion = data['version'];
    final version = hasVersion ? rawVersion : 0;
    final description = data['description'];

    if (documentLandlordId != landlordId ||
        documentPropertyId != propertyId ||
        category is! String ||
        category.trim().isEmpty ||
        amount is! int ||
        amount.abs() > _maxSafeExpenseAmount ||
        date is! String ||
        !isValidExpenseDateInput(date) ||
        (status != 'active' && status != 'archived') ||
        version is! int ||
        version < 0 ||
        version > _maxSafeExpenseAmount ||
        (description != null && description is! String)) {
      throw const FormatException('Expense record is invalid or out of scope.');
    }

    return LandlordExpense(
      id: id,
      propertyId: propertyId,
      landlordId: landlordId,
      category: category.trim(),
      description: _optionalString(description),
      amountPaise: amount,
      date: date,
      status: status as String,
      version: version,
    );
  }
}

class ExpenseAuditEvent {
  const ExpenseAuditEvent({
    required this.id,
    required this.expenseId,
    required this.eventType,
    required this.actorId,
    required this.createdAt,
    required this.version,
    required this.after,
    this.before,
    this.reason,
  });

  final String id;
  final String expenseId;
  final String eventType;
  final String actorId;
  final DateTime createdAt;
  final int version;
  final Map<String, dynamic>? before;
  final Map<String, dynamic> after;
  final String? reason;

  factory ExpenseAuditEvent.fromDocument(
    String id,
    Map<String, dynamic> data, {
    required String expenseId,
  }) {
    final eventExpenseId = data['expenseId'];
    final eventType = data['eventType'];
    final actorId = data['actorId'];
    final createdAt = data['createdAt'];
    final version = data['version'];
    final idempotencyKey = data['idempotencyKey'];
    final beforeData = data['before'];
    final afterData = data['after'];
    final reason = data['reason'];
    const eventTypes = {'creation', 'correction', 'archive', 'unarchive'};

    if (eventExpenseId != expenseId ||
        eventType is! String ||
        !eventTypes.contains(eventType) ||
        actorId is! String ||
        actorId.trim().isEmpty ||
        createdAt is! Timestamp ||
        version is! int ||
        version < 0 ||
        idempotencyKey != id ||
        !_expenseUuidPattern.hasMatch(id) ||
        afterData is! Map ||
        (beforeData != null && beforeData is! Map) ||
        (eventType == 'creation' && beforeData != null) ||
        (eventType != 'creation' && beforeData is! Map) ||
        (eventType == 'correction' &&
            (reason is! String || reason.trim().isEmpty)) ||
        (eventType != 'correction' && reason != null)) {
      throw const FormatException('Expense audit event is invalid.');
    }

    final after = Map<String, dynamic>.from(afterData);
    final before = beforeData == null
        ? null
        : Map<String, dynamic>.from(beforeData as Map);
    if (after['version'] != version) {
      throw const FormatException('Expense audit version is inconsistent.');
    }

    return ExpenseAuditEvent(
      id: id,
      expenseId: expenseId,
      eventType: eventType,
      actorId: actorId.trim(),
      createdAt: createdAt.toDate(),
      version: version,
      after: after,
      before: before,
      reason: _optionalString(reason),
    );
  }
}

class ExpenseOperationResult {
  const ExpenseOperationResult({
    required this.expenseId,
    required this.eventId,
    required this.version,
  });

  final String expenseId;
  final String eventId;
  final int version;

  factory ExpenseOperationResult.fromMap(Map<String, dynamic> data) {
    final expenseId = data['expenseId'];
    final eventId = data['eventId'];
    final version = data['version'];
    if (data['success'] != true ||
        expenseId is! String ||
        eventId is! String ||
        version is! int ||
        version < 0) {
      throw const FormatException('Expense operation result is invalid.');
    }
    return ExpenseOperationResult(
      expenseId: expenseId,
      eventId: eventId,
      version: version,
    );
  }
}

abstract interface class LandlordExpenseRepository {
  Stream<List<ExpenseProperty>> watchProperties();

  Stream<List<LandlordExpense>> watchExpenses(String propertyId);

  Future<List<ExpenseAuditEvent>> getAuditHistory(LandlordExpense expense);

  Future<ExpenseOperationResult> createExpense({
    required String propertyId,
    required String category,
    required String? description,
    required int amountPaise,
    required String date,
  });

  Future<ExpenseOperationResult> correctExpense({
    required LandlordExpense expense,
    required Map<String, dynamic> changes,
    required String reason,
  });

  Future<ExpenseOperationResult> archiveExpense(LandlordExpense expense);

  Future<ExpenseOperationResult> unarchiveExpense(LandlordExpense expense);
}

class FirebaseLandlordExpenseRepository implements LandlordExpenseRepository {
  factory FirebaseLandlordExpenseRepository({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    FirebaseFunctions? functions,
    String? Function()? uidProvider,
    LandlordExpenseRoleGetter? roleProvider,
    LandlordExpensePropertyStream? watchPropertyDocuments,
    LandlordExpenseDocumentStream? watchExpenseDocuments,
    LandlordExpenseDocumentGetter? getDocument,
    LandlordExpenseAuditGetter? getAuditDocuments,
    LandlordExpenseCallable? callable,
    String Function()? idempotencyKeyGenerator,
  }) => FirebaseLandlordExpenseRepository._(
    auth,
    firestore,
    functions,
    uidProvider,
    roleProvider,
    watchPropertyDocuments,
    watchExpenseDocuments,
    getDocument,
    getAuditDocuments,
    callable,
    idempotencyKeyGenerator ?? _generateUuidV4,
  );

  FirebaseLandlordExpenseRepository._(
    this._auth,
    this._firestore,
    this._functions,
    this._uidProvider,
    this._roleProvider,
    this._watchPropertyDocuments,
    this._watchExpenseDocuments,
    this._getDocument,
    this._getAuditDocuments,
    this._callable,
    this._idempotencyKeyGenerator,
  );

  final FirebaseAuth? _auth;
  final FirebaseFirestore? _firestore;
  final FirebaseFunctions? _functions;
  final String? Function()? _uidProvider;
  final LandlordExpenseRoleGetter? _roleProvider;
  final LandlordExpensePropertyStream? _watchPropertyDocuments;
  final LandlordExpenseDocumentStream? _watchExpenseDocuments;
  final LandlordExpenseDocumentGetter? _getDocument;
  final LandlordExpenseAuditGetter? _getAuditDocuments;
  final LandlordExpenseCallable? _callable;
  final String Function() _idempotencyKeyGenerator;

  @override
  Stream<List<ExpenseProperty>> watchProperties() async* {
    final landlordId = await _requireLandlordUid();
    final documents =
        _watchPropertyDocuments?.call(landlordId) ??
        (_firestore ?? FirebaseFirestore.instance)
            .collection('properties')
            .where('landlordId', isEqualTo: landlordId)
            .snapshots()
            .map(
              (snapshot) => snapshot.docs
                  .map((doc) => MapEntry(doc.id, doc.data()))
                  .toList(growable: false),
            );

    await for (final records in documents) {
      final properties =
          records
              .map(
                (record) => ExpenseProperty.fromDocument(
                  record.key,
                  record.value,
                  landlordId,
                ),
              )
              .toList()
            ..sort((left, right) => left.name.compareTo(right.name));
      yield List.unmodifiable(properties);
    }
  }

  @override
  Stream<List<LandlordExpense>> watchExpenses(String propertyId) async* {
    final landlordId = await _requireLandlordUid();
    await _requireOwnedProperty(landlordId, propertyId);
    final documents =
        _watchExpenseDocuments?.call(landlordId, propertyId) ??
        (_firestore ?? FirebaseFirestore.instance)
            .collection('expenses')
            .where('landlordId', isEqualTo: landlordId)
            .where('propertyId', isEqualTo: propertyId)
            .snapshots()
            .map(
              (snapshot) => snapshot.docs
                  .map((doc) => MapEntry(doc.id, doc.data()))
                  .toList(growable: false),
            );

    await for (final records in documents) {
      final expenses =
          records
              .map(
                (record) => LandlordExpense.fromDocument(
                  record.key,
                  record.value,
                  landlordId: landlordId,
                  propertyId: propertyId,
                ),
              )
              .toList()
            ..sort((left, right) {
              final dateOrder = right.date.compareTo(left.date);
              return dateOrder == 0 ? left.id.compareTo(right.id) : dateOrder;
            });
      yield List.unmodifiable(expenses);
    }
  }

  @override
  Future<List<ExpenseAuditEvent>> getAuditHistory(
    LandlordExpense expense,
  ) async {
    final landlordId = await _requireLandlordUid();
    final current = await _readDocument('expenses', expense.id);
    if (current == null ||
        current['landlordId'] != landlordId ||
        current['propertyId'] != expense.propertyId) {
      throw StateError('This expense is unavailable or no longer accessible.');
    }
    await _requireOwnedProperty(landlordId, expense.propertyId);

    final records =
        _getAuditDocuments?.call(expense.id) ??
        _defaultAuditDocuments(expense.id);
    final events = await records;
    final history =
        events
            .map(
              (record) => ExpenseAuditEvent.fromDocument(
                record.key,
                record.value,
                expenseId: expense.id,
              ),
            )
            .toList()
          ..sort((left, right) => right.version.compareTo(left.version));
    return List.unmodifiable(history);
  }

  @override
  Future<ExpenseOperationResult> createExpense({
    required String propertyId,
    required String category,
    required String? description,
    required int amountPaise,
    required String date,
  }) async {
    final landlordId = await _requireLandlordUid();
    await _requireOwnedProperty(landlordId, propertyId);
    if (category.trim().isEmpty ||
        !_isSafeAmount(amountPaise) ||
        !isValidExpenseDateInput(date) ||
        (description != null && description.trim().isEmpty)) {
      throw const FormatException('Expense fields are invalid.');
    }

    final data = <String, dynamic>{
      'propertyId': propertyId,
      'category': category.trim(),
      'amount': amountPaise,
      'date': date,
      'idempotencyKey': _newIdempotencyKey(),
    };
    if (description != null) data['description'] = description.trim();
    return ExpenseOperationResult.fromMap(
      await _invokeCallable('createExpense', data),
    );
  }

  @override
  Future<ExpenseOperationResult> correctExpense({
    required LandlordExpense expense,
    required Map<String, dynamic> changes,
    required String reason,
  }) async {
    final landlordId = await _requireLandlordUid();
    await _requireOwnedProperty(landlordId, expense.propertyId);
    _validateChanges(changes, reason);
    return ExpenseOperationResult.fromMap(
      await _invokeCallable('correctExpense', {
        'expenseId': expense.id,
        'expectedVersion': expense.version,
        'changes': changes,
        'reason': reason.trim(),
        'idempotencyKey': _newIdempotencyKey(),
      }),
    );
  }

  @override
  Future<ExpenseOperationResult> archiveExpense(LandlordExpense expense) async {
    return _changeArchiveStatus('archiveExpense', expense);
  }

  @override
  Future<ExpenseOperationResult> unarchiveExpense(
    LandlordExpense expense,
  ) async {
    return _changeArchiveStatus('unarchiveExpense', expense);
  }

  Future<ExpenseOperationResult> _changeArchiveStatus(
    String callableName,
    LandlordExpense expense,
  ) async {
    final landlordId = await _requireLandlordUid();
    await _requireOwnedProperty(landlordId, expense.propertyId);
    return ExpenseOperationResult.fromMap(
      await _invokeCallable(callableName, {
        'expenseId': expense.id,
        'expectedVersion': expense.version,
        'idempotencyKey': _newIdempotencyKey(),
      }),
    );
  }

  Future<String> _requireLandlordUid() async {
    final user =
        _auth?.currentUser ??
        ((_uidProvider == null || _roleProvider == null)
            ? FirebaseAuth.instance.currentUser
            : null);
    final landlordId = _uidProvider?.call() ?? user?.uid;
    if (landlordId == null) {
      throw StateError('Sign in with a landlord account to manage expenses.');
    }
    final role = _roleProvider != null
        ? await _roleProvider()
        : (await user?.getIdTokenResult())?.claims?['role'];
    if (role != 'landlord') {
      throw StateError('Only landlords can manage expenses.');
    }
    return landlordId;
  }

  Future<Map<String, dynamic>?> _readDocument(
    String collection,
    String id,
  ) async {
    if (_getDocument != null) return _getDocument(collection, id);
    final snapshot = await (_firestore ?? FirebaseFirestore.instance)
        .collection(collection)
        .doc(id)
        .get();
    return snapshot.data();
  }

  Future<void> _requireOwnedProperty(
    String landlordId,
    String propertyId,
  ) async {
    if (propertyId.trim().isEmpty || propertyId.contains('/')) {
      throw const FormatException('A valid property is required.');
    }
    final property = await _readDocument('properties', propertyId);
    if (property == null || property['landlordId'] != landlordId) {
      throw StateError('Selected property is unavailable or not owned by you.');
    }
  }

  Future<List<LandlordExpenseDocument>> _defaultAuditDocuments(
    String expenseId,
  ) async {
    final snapshot = await (_firestore ?? FirebaseFirestore.instance)
        .collection('expenses')
        .doc(expenseId)
        .collection('auditEvents')
        .get();
    return snapshot.docs
        .map((doc) => MapEntry(doc.id, doc.data()))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> _invokeCallable(
    String name,
    Map<String, dynamic> data,
  ) async {
    if (_callable != null) return _callable(name, data);
    final result = await (_functions ?? FirebaseFunctions.instance)
        .backendCallable(name)
        .call(data);
    if (result.data is! Map) {
      throw const FormatException('Expense callable returned invalid data.');
    }
    return Map<String, dynamic>.from(result.data as Map);
  }

  String _newIdempotencyKey() {
    final key = _idempotencyKeyGenerator().toLowerCase();
    if (!_expenseUuidPattern.hasMatch(key)) {
      throw StateError(
        'Expense idempotency key generator returned an invalid UUID.',
      );
    }
    return key;
  }

  static void _validateChanges(Map<String, dynamic> changes, String reason) {
    const allowed = {'category', 'description', 'amount', 'date'};
    if (changes.isEmpty ||
        changes.keys.any((key) => !allowed.contains(key)) ||
        reason.trim().isEmpty) {
      throw const FormatException('Correction fields and reason are required.');
    }
    final category = changes['category'];
    final description = changes['description'];
    final amount = changes['amount'];
    final date = changes['date'];
    if ((changes.containsKey('category') &&
            (category is! String || category.trim().isEmpty)) ||
        (changes.containsKey('description') &&
            description != null &&
            description is! String) ||
        (changes.containsKey('amount') &&
            (amount is! int || !_isSafeAmount(amount))) ||
        (changes.containsKey('date') &&
            (date is! String || !isValidExpenseDateInput(date)))) {
      throw const FormatException('Correction fields are invalid.');
    }
  }
}

String? _optionalString(Object? value) {
  if (value == null) return null;
  if (value is! String) {
    throw const FormatException('Optional expense text is invalid.');
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

bool _isSafeAmount(int value) => value.abs() <= _maxSafeExpenseAmount;

String _generateUuidV4() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0'));
  final value = hex.join();
  return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
      '${value.substring(12, 16)}-${value.substring(16, 20)}-'
      '${value.substring(20)}';
}
