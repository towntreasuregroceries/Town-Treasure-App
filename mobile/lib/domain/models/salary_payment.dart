import 'app_helpers.dart';

/// Monthly salary or daily casual wage disbursement entity matching `salaryPayments` in `data.js` and `payroll.js`.
class SalaryPayment {
  const SalaryPayment({
    required this.id,
    required this.staffId,
    required this.staffName,
    required this.month,
    required this.amount,
    required this.datePaid,
    this.payType = 'monthly',
    this.daysWorked = 1.0,
    this.notes = '',
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String staffId;
  final String staffName;
  final String month;
  final double amount;
  final String datePaid;
  final String payType;
  final double daysWorked;
  final String notes;
  final String? createdAt;
  final String? updatedAt;

  bool get isDaily => payType.trim().toLowerCase() == 'daily';

  factory SalaryPayment.fromJson(Map<String, dynamic> json) {
    final rawType = (json['payType'] ?? 'monthly').toString().trim().toLowerCase();
    final parsedDays = AppHelpers.parseDouble(json['daysWorked']);
    return SalaryPayment(
      id: (json['id'] ?? '').toString(),
      staffId: (json['staffId'] ?? '').toString(),
      staffName: (json['staffName'] ?? '').toString(),
      month: (json['month'] ?? '').toString(),
      amount: AppHelpers.parseDouble(json['amount']),
      datePaid: (json['datePaid'] ?? '').toString(),
      payType: rawType == 'daily' ? 'daily' : 'monthly',
      daysWorked: parsedDays > 0 ? parsedDays : 1.0,
      notes: (json['notes'] ?? '').toString(),
      createdAt: json['createdAt']?.toString(),
      updatedAt: json['updatedAt']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'staffId': staffId,
      'staffName': staffName,
      'month': month,
      'amount': amount,
      'datePaid': datePaid,
      if (isDaily) 'payType': 'daily',
      if (isDaily) 'daysWorked': daysWorked,
      if (notes.trim().isNotEmpty) 'notes': notes.trim(),
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
    };
  }

  SalaryPayment copyWith({
    String? id,
    String? staffId,
    String? staffName,
    String? month,
    double? amount,
    String? datePaid,
    String? payType,
    double? daysWorked,
    String? notes,
    String? createdAt,
    String? updatedAt,
  }) {
    return SalaryPayment(
      id: id ?? this.id,
      staffId: staffId ?? this.staffId,
      staffName: staffName ?? this.staffName,
      month: month ?? this.month,
      amount: amount ?? this.amount,
      datePaid: datePaid ?? this.datePaid,
      payType: payType ?? this.payType,
      daysWorked: daysWorked ?? this.daysWorked,
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
