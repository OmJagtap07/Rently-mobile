import 'package:cloud_firestore/cloud_firestore.dart';

import '../design_system/rently_currency.dart';

class BillingLease {
  const BillingLease({
    required this.id,
    required this.tenantId,
    required this.landlordId,
    required this.propertyId,
    required this.unitId,
    required this.tenantName,
    required this.propertyName,
    required this.roomNumber,
    required this.currentBaseRent,
    required this.rentDueDay,
    this.joiningDate = '',
    this.status = 'active',
  });

  final String id;
  final String tenantId;
  final String landlordId;
  final String propertyId;
  final String unitId;
  final String tenantName;
  final String propertyName;
  final String roomNumber;
  final int currentBaseRent;
  final int rentDueDay;
  final String joiningDate;
  final String status;

  factory BillingLease.fromMap(String id, Map<String, dynamic> data) {
    final rentDueDay = rentDueDayFromLeaseData(data);
    if (rentDueDay == null) {
      throw FormatException('Lease $id has an invalid rent due day.');
    }
    return BillingLease(
      id: id,
      tenantId: data['tenantId'] as String? ?? '',
      landlordId: data['landlordId'] as String? ?? '',
      propertyId: data['propertyId'] as String? ?? '',
      unitId: data['unitId'] as String? ?? '',
      tenantName: data['tenantName'] as String? ?? 'Tenant',
      propertyName: data['propertyName'] as String? ?? 'Property',
      roomNumber: data['roomNumber'] as String? ?? '',
      currentBaseRent: data['currentBaseRent'] as int? ?? 0,
      rentDueDay: rentDueDay,
      joiningDate: data['joiningDate'] as String? ?? '',
      status: data['status'] as String? ?? 'active',
    );
  }
}

int? rentDueDayFromLeaseData(Map<String, dynamic> data) {
  if (data.containsKey('rentDueDay')) {
    final dueDay = data['rentDueDay'];
    return dueDay is int && dueDay >= 1 && dueDay <= 31 ? dueDay : null;
  }

  final joiningDate = data['joiningDate'];
  if (joiningDate is! String) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(joiningDate);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (year < 1 || month < 1 || month > 12) return null;
  final leapYear = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
  final daysInMonth = switch (month) {
    2 => leapYear ? 29 : 28,
    4 || 6 || 9 || 11 => 30,
    _ => 31,
  };
  return day >= 1 && day <= daysInMonth ? day : null;
}

String rentDueDateForBillingMonth(String billingMonth, int dueDay) {
  final match = RegExp(r'^(\d{4})-(0[1-9]|1[0-2])$').firstMatch(billingMonth);
  if (match == null || dueDay < 1 || dueDay > 31) {
    throw ArgumentError('A valid billing month and rent due day are required.');
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  if (year < 1) {
    throw ArgumentError('A valid billing month and rent due day are required.');
  }
  final leapYear = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
  final daysInMonth = switch (month) {
    2 => leapYear ? 29 : 28,
    4 || 6 || 9 || 11 => 30,
    _ => 31,
  };
  final day = dueDay > daysInMonth ? daysInMonth : dueDay;
  return '$billingMonth-${day.toString().padLeft(2, '0')}';
}

String formatRentDueDay(int day) {
  final suffix = day % 100 >= 11 && day % 100 <= 13
      ? 'th'
      : switch (day % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '$day$suffix';
}

String formatLeaseJoiningDate(String value) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return 'Unknown';
  final year = int.parse(match.group(1)!);
  final day = int.parse(match.group(3)!);
  final month = int.parse(match.group(2)!);
  final rentDueDay = rentDueDayFromLeaseData({'joiningDate': value});
  if (year < 1 || rentDueDay == null || month < 1 || month > 12) {
    return 'Unknown';
  }
  return '$day ${months[month - 1]} $year';
}

class BillingLineItem {
  const BillingLineItem({
    required this.type,
    required this.label,
    required this.amount,
  });

  final String type;
  final String label;
  final int amount;

  factory BillingLineItem.fromMap(Map<String, dynamic> data) {
    return BillingLineItem(
      type: data['type'] as String,
      label: data['label'] as String,
      amount: data['amount'] as int,
    );
  }

  Map<String, dynamic> toMap() => {
    'type': type,
    'label': label,
    'amount': amount,
  };
}

class RentChargeRecord {
  const RentChargeRecord({
    required this.id,
    required this.status,
    required this.lineItems,
    required this.subtotal,
    required this.total,
    required this.dueDate,
    this.updatedAt,
  });

  final String id;
  final String status;
  final List<BillingLineItem> lineItems;
  final int subtotal;
  final int total;
  final String dueDate;
  final Timestamp? updatedAt;

  factory RentChargeRecord.fromMap(String id, Map<String, dynamic> data) {
    final rawItems = data['lineItems'] as List<dynamic>? ?? const [];
    return RentChargeRecord(
      id: id,
      status: data['status'] as String? ?? 'draft',
      lineItems: rawItems
          .map(
            (item) =>
                BillingLineItem.fromMap(Map<String, dynamic>.from(item as Map)),
          )
          .toList(),
      subtotal: data['subtotal'] as int? ?? 0,
      total: data['total'] as int? ?? 0,
      dueDate: data['dueDate'] as String? ?? '',
      updatedAt: data['updatedAt'] as Timestamp?,
    );
  }
}

class FinalizedRentCharge {
  const FinalizedRentCharge({required this.total, required this.dueDate});

  final int total;
  final String dueDate;
}

abstract interface class MonthlyBillingRepository {
  Stream<List<BillingLease>> watchLandlordLeases();

  Stream<Map<String, RentChargeRecord>> watchChargesForMonth(
    String billingMonth,
  );

  Future<String> saveDraft({
    required BillingLease lease,
    required String billingMonth,
    required List<BillingLineItem> lineItems,
    required Timestamp? expectedUpdatedAt,
  });

  Future<FinalizedRentCharge> finalize(String rentChargeId);

  int calculateSubtotal(List<BillingLineItem> lineItems);
}

String formatPaise(int amount) {
  return formatIndianRupeesFromPaise(amount);
}

int? parseRupeesToPaise(String value) {
  final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(value.trim());
  if (match == null) return null;

  final rupees = int.tryParse(match.group(1)!);
  final paise = int.tryParse((match.group(2) ?? '').padRight(2, '0'));
  if (rupees == null || paise == null) return null;

  final total = rupees * 100 + paise;
  return total <= 9007199254740991 ? total : null;
}
