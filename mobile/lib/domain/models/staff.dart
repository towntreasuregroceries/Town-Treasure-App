import 'app_helpers.dart';

/// Staff member entity matching `staff` and `deletedStaff` in `data.js` and `payroll.js`.
/// Supports both salaried (`payType == 'monthly'`) and casual/daily (`payType == 'daily'`) workers.
class Staff {
  const Staff({
    required this.id,
    required this.name,
    this.role = '',
    required this.salary,
    this.phone = '',
    this.payDay = '5',
    this.payType = 'monthly',
    this.status = 'active',
    this.deletedAt,
    this.createdAt,
    this.updatedAt,
  });

  static const String payTypeMonthly = 'monthly';
  static const String payTypeDaily = 'daily';

  final String id;
  final String name;
  final String role;
  /// Monthly salary (KES) when [isMonthly], or daily wage rate (KES/day) when [isDaily].
  final double salary;
  final String phone;
  final String payDay;
  final String payType;
  final String status;
  final String? deletedAt;
  final String? createdAt;
  final String? updatedAt;

  bool get isActive => status == 'active';
  bool get isDaily => payType.trim().toLowerCase() == payTypeDaily;
  bool get isMonthly => !isDaily;

  factory Staff.fromJson(Map<String, dynamic> json) {
    final rawPayType = (json['payType'] ?? payTypeMonthly).toString().trim().toLowerCase();
    return Staff(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      role: (json['role'] ?? '').toString(),
      salary: AppHelpers.parseDouble(json['salary']),
      phone: (json['phone'] ?? '').toString(),
      payDay: (json['payDay'] ?? '5').toString(),
      payType: rawPayType == payTypeDaily ? payTypeDaily : payTypeMonthly,
      status: (json['status'] ?? 'active').toString(),
      deletedAt: json['deletedAt']?.toString(),
      createdAt: json['createdAt']?.toString(),
      updatedAt: json['updatedAt']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'role': role,
      'salary': salary,
      'phone': phone,
      'payDay': payDay,
      if (isDaily) 'payType': payTypeDaily,
      'status': status,
      if (deletedAt != null) 'deletedAt': deletedAt,
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
    };
  }

  Staff copyWith({
    String? id,
    String? name,
    String? role,
    double? salary,
    String? phone,
    String? payDay,
    String? payType,
    String? status,
    String? deletedAt,
    bool clearDeletedAt = false,
    String? createdAt,
    String? updatedAt,
  }) {
    return Staff(
      id: id ?? this.id,
      name: name ?? this.name,
      role: role ?? this.role,
      salary: salary ?? this.salary,
      phone: phone ?? this.phone,
      payDay: payDay ?? this.payDay,
      payType: payType ?? this.payType,
      status: status ?? this.status,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
