import 'app_helpers.dart';

/// Supported delivery vehicle expense / log categories.
class VehicleLogCategory {
  VehicleLogCategory._();

  static const String fuel = 'fuel';
  static const String garageCheck = 'garage_check';
  static const String repair = 'repair';
  static const String oilChange = 'oil_change';
  static const String tires = 'tires';
  static const String insurance = 'insurance';
  static const String inspection = 'inspection';
  static const String carWash = 'car_wash';
  static const String parkingTolls = 'parking_tolls';
  static const String other = 'other';

  static const List<String> all = [
    fuel,
    garageCheck,
    repair,
    oilChange,
    tires,
    insurance,
    inspection,
    carWash,
    parkingTolls,
    other,
  ];

  static const List<String> garageCheckTypes = [
    garageCheck,
    oilChange,
    tires,
    inspection,
    repair,
    other,
  ];

  static const Set<String> maintenanceCategories = {
    garageCheck,
    repair,
    oilChange,
    tires,
    inspection,
  };

  static String label(String category) {
    switch (category) {
      case fuel:
        return 'Daily Fuel';
      case garageCheck:
        return 'Garage Check';
      case repair:
        return 'Repairs & Parts';
      case oilChange:
        return 'Oil & Filters';
      case tires:
        return 'Tires & Alignment';
      case insurance:
        return 'Insurance & Cover';
      case inspection:
        return 'Inspection / NTSA';
      case carWash:
        return 'Car Wash & Cleaning';
      case parkingTolls:
        return 'Parking, Tolls & Permits';
      case other:
      default:
        return 'Other Vehicle Cost';
    }
  }
}

/// Supported fuel types for delivery vehicles.
class VehicleFuelType {
  VehicleFuelType._();

  static const String petrol = 'petrol';
  static const String diesel = 'diesel';
  static const String hybrid = 'hybrid';
  static const String electric = 'electric';

  static const List<String> all = [petrol, diesel, hybrid, electric];

  static String label(String value) {
    switch (value) {
      case diesel:
        return 'Diesel';
      case hybrid:
        return 'Hybrid';
      case electric:
        return 'Electric';
      case petrol:
      default:
        return 'Petrol';
    }
  }
}

/// Delivery vehicle profile stored encrypted inside `VaultSettings`.
class DeliveryVehicle {
  const DeliveryVehicle({
    required this.id,
    required this.name,
    required this.plateNumber,
    this.makeModel = '',
    this.year,
    this.fuelType = VehicleFuelType.petrol,
    this.currentOdometerKm,
    this.serviceIntervalKm = 5000,
    this.serviceIntervalDays = 90,
    this.lastServiceDate,
    this.lastServiceOdometerKm,
    this.insuranceExpiryDate,
    this.inspectionExpiryDate,
    this.notes = '',
    this.createdAt,
    this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String name;
  final String plateNumber;
  final String makeModel;
  final int? year;
  final String fuelType;
  final double? currentOdometerKm;
  final double serviceIntervalKm;
  final int serviceIntervalDays;
  final String? lastServiceDate;
  final double? lastServiceOdometerKm;
  final String? insuranceExpiryDate;
  final String? inspectionExpiryDate;
  final String notes;
  final String? createdAt;
  final String? updatedAt;
  final String? deletedAt;

  bool get isDeleted => deletedAt != null && deletedAt!.trim().isNotEmpty;

  String get displayTitle {
    final trimmedName = name.trim();
    final trimmedPlate = plateNumber.trim().toUpperCase();
    if (trimmedName.isNotEmpty && trimmedPlate.isNotEmpty) {
      return '$trimmedName ($trimmedPlate)';
    }
    if (trimmedPlate.isNotEmpty) return trimmedPlate;
    if (trimmedName.isNotEmpty) return trimmedName;
    return 'Delivery Vehicle';
  }

  double? get nextServiceOdometerKm {
    final lastKm = lastServiceOdometerKm;
    if (lastKm == null || serviceIntervalKm <= 0) return null;
    return lastKm + serviceIntervalKm;
  }

  double? get kmUntilNextService {
    final nextKm = nextServiceOdometerKm;
    final current = currentOdometerKm;
    if (nextKm == null || current == null) return null;
    return nextKm - current;
  }

  int? daysUntilInsuranceExpiry([DateTime? now]) =>
      _daysUntil(insuranceExpiryDate, now);

  int? daysUntilInspectionExpiry([DateTime? now]) =>
      _daysUntil(inspectionExpiryDate, now);

  static int? _daysUntil(String? isoDate, DateTime? now) {
    final parsed = AppHelpers.parseAppDate(isoDate);
    if (parsed == null) return null;
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final target = DateTime(parsed.year, parsed.month, parsed.day);
    return target.difference(today).inDays;
  }

  factory DeliveryVehicle.fromJson(Map<String, dynamic> json) {
    double? optDouble(Object? raw) {
      if (raw == null || raw.toString().trim().isEmpty) return null;
      return AppHelpers.parseDouble(raw);
    }

    int? optInt(Object? raw) {
      if (raw == null || raw.toString().trim().isEmpty) return null;
      final v = AppHelpers.parseInt(raw);
      return v == 0 ? null : v;
    }

    String? optStr(Object? raw) {
      final s = raw?.toString().trim();
      return (s != null && s.isNotEmpty) ? s : null;
    }

    return DeliveryVehicle(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      plateNumber: (json['plateNumber'] ?? '').toString(),
      makeModel: (json['makeModel'] ?? '').toString(),
      year: optInt(json['year']),
      fuelType: (json['fuelType'] ?? VehicleFuelType.petrol).toString(),
      currentOdometerKm: optDouble(json['currentOdometerKm']),
      serviceIntervalKm: json['serviceIntervalKm'] != null
          ? AppHelpers.parseDouble(json['serviceIntervalKm'])
          : 5000,
      serviceIntervalDays: json['serviceIntervalDays'] != null
          ? AppHelpers.parseInt(json['serviceIntervalDays'])
          : 90,
      lastServiceDate: optStr(json['lastServiceDate']),
      lastServiceOdometerKm: optDouble(json['lastServiceOdometerKm']),
      insuranceExpiryDate: optStr(json['insuranceExpiryDate']),
      inspectionExpiryDate: optStr(json['inspectionExpiryDate']),
      notes: (json['notes'] ?? '').toString(),
      createdAt: optStr(json['createdAt']),
      updatedAt: optStr(json['updatedAt']),
      deletedAt: optStr(json['deletedAt']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'plateNumber': plateNumber,
      if (makeModel.isNotEmpty) 'makeModel': makeModel,
      if (year != null) 'year': year,
      'fuelType': fuelType,
      if (currentOdometerKm != null) 'currentOdometerKm': currentOdometerKm,
      'serviceIntervalKm': serviceIntervalKm,
      'serviceIntervalDays': serviceIntervalDays,
      if (lastServiceDate != null) 'lastServiceDate': lastServiceDate,
      if (lastServiceOdometerKm != null)
        'lastServiceOdometerKm': lastServiceOdometerKm,
      if (insuranceExpiryDate != null)
        'insuranceExpiryDate': insuranceExpiryDate,
      if (inspectionExpiryDate != null)
        'inspectionExpiryDate': inspectionExpiryDate,
      if (notes.isNotEmpty) 'notes': notes,
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (deletedAt != null) 'deletedAt': deletedAt,
    };
  }

  DeliveryVehicle copyWith({
    String? id,
    String? name,
    String? plateNumber,
    String? makeModel,
    int? year,
    bool clearYear = false,
    String? fuelType,
    double? currentOdometerKm,
    bool clearCurrentOdometerKm = false,
    double? serviceIntervalKm,
    int? serviceIntervalDays,
    String? lastServiceDate,
    bool clearLastServiceDate = false,
    double? lastServiceOdometerKm,
    bool clearLastServiceOdometerKm = false,
    String? insuranceExpiryDate,
    bool clearInsuranceExpiryDate = false,
    String? inspectionExpiryDate,
    bool clearInspectionExpiryDate = false,
    String? notes,
    String? createdAt,
    String? updatedAt,
    String? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return DeliveryVehicle(
      id: id ?? this.id,
      name: name ?? this.name,
      plateNumber: plateNumber ?? this.plateNumber,
      makeModel: makeModel ?? this.makeModel,
      year: clearYear ? null : (year ?? this.year),
      fuelType: fuelType ?? this.fuelType,
      currentOdometerKm: clearCurrentOdometerKm
          ? null
          : (currentOdometerKm ?? this.currentOdometerKm),
      serviceIntervalKm: serviceIntervalKm ?? this.serviceIntervalKm,
      serviceIntervalDays: serviceIntervalDays ?? this.serviceIntervalDays,
      lastServiceDate:
          clearLastServiceDate ? null : (lastServiceDate ?? this.lastServiceDate),
      lastServiceOdometerKm: clearLastServiceOdometerKm
          ? null
          : (lastServiceOdometerKm ?? this.lastServiceOdometerKm),
      insuranceExpiryDate: clearInsuranceExpiryDate
          ? null
          : (insuranceExpiryDate ?? this.insuranceExpiryDate),
      inspectionExpiryDate: clearInspectionExpiryDate
          ? null
          : (inspectionExpiryDate ?? this.inspectionExpiryDate),
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }
}

/// Logged daily fuel fill-up, garage check expense, repair, or other vehicle cost.
/// Linked to a vault `Expense` via [expenseId] so it flows into Dashboard & P&L totals.
class VehicleLog {
  const VehicleLog({
    required this.id,
    required this.vehicleId,
    required this.date,
    required this.category,
    required this.amount,
    this.liters,
    this.odometerKm,
    this.vendorOrGarage = '',
    this.notes = '',
    this.expenseId,
    this.createdAt,
    this.updatedAt,
    this.deletedAt,
  });

  static const String expenseRefType = 'vehicle_log';

  final String id;
  final String vehicleId;
  final String date;
  final String category;
  final double amount;
  final double? liters;
  final double? odometerKm;
  final String vendorOrGarage;
  final String notes;
  final String? expenseId;
  final String? createdAt;
  final String? updatedAt;
  final String? deletedAt;

  bool get isDeleted => deletedAt != null && deletedAt!.trim().isNotEmpty;
  bool get isFuel => category == VehicleLogCategory.fuel;
  bool get isMaintenance =>
      VehicleLogCategory.maintenanceCategories.contains(category);

  double? get pricePerLiter {
    final l = liters;
    if (l == null || l <= 0 || amount <= 0) return null;
    return amount / l;
  }

  factory VehicleLog.fromJson(Map<String, dynamic> json) {
    double? optDouble(Object? raw) {
      if (raw == null || raw.toString().trim().isEmpty) return null;
      return AppHelpers.parseDouble(raw);
    }

    String? optStr(Object? raw) {
      final s = raw?.toString().trim();
      return (s != null && s.isNotEmpty) ? s : null;
    }

    return VehicleLog(
      id: (json['id'] ?? '').toString(),
      vehicleId: (json['vehicleId'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      category: (json['category'] ?? VehicleLogCategory.other).toString(),
      amount: AppHelpers.parseDouble(json['amount']),
      liters: optDouble(json['liters']),
      odometerKm: optDouble(json['odometerKm']),
      vendorOrGarage: (json['vendorOrGarage'] ?? '').toString(),
      notes: (json['notes'] ?? '').toString(),
      expenseId: optStr(json['expenseId']),
      createdAt: optStr(json['createdAt']),
      updatedAt: optStr(json['updatedAt']),
      deletedAt: optStr(json['deletedAt']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'vehicleId': vehicleId,
      'date': date,
      'category': category,
      'amount': amount,
      if (liters != null && liters! > 0) 'liters': liters,
      if (odometerKm != null && odometerKm! >= 0) 'odometerKm': odometerKm,
      if (vendorOrGarage.isNotEmpty) 'vendorOrGarage': vendorOrGarage,
      if (notes.isNotEmpty) 'notes': notes,
      if (expenseId != null) 'expenseId': expenseId,
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (deletedAt != null) 'deletedAt': deletedAt,
    };
  }

  VehicleLog copyWith({
    String? id,
    String? vehicleId,
    String? date,
    String? category,
    double? amount,
    double? liters,
    bool clearLiters = false,
    double? odometerKm,
    bool clearOdometerKm = false,
    String? vendorOrGarage,
    String? notes,
    String? expenseId,
    bool clearExpenseId = false,
    String? createdAt,
    String? updatedAt,
    String? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return VehicleLog(
      id: id ?? this.id,
      vehicleId: vehicleId ?? this.vehicleId,
      date: date ?? this.date,
      category: category ?? this.category,
      amount: amount ?? this.amount,
      liters: clearLiters ? null : (liters ?? this.liters),
      odometerKm: clearOdometerKm ? null : (odometerKm ?? this.odometerKm),
      vendorOrGarage: vendorOrGarage ?? this.vendorOrGarage,
      notes: notes ?? this.notes,
      expenseId: clearExpenseId ? null : (expenseId ?? this.expenseId),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }
}

/// Scheduled garage check / service reminder with estimated and actual costs.
class GarageCheckSchedule {
  const GarageCheckSchedule({
    required this.id,
    required this.vehicleId,
    required this.title,
    this.checkType = VehicleLogCategory.garageCheck,
    required this.scheduledDate,
    this.dueOdometerKm,
    this.estimatedCost = 0,
    this.actualCost,
    this.garageName = '',
    this.status = statusScheduled,
    this.completedDate,
    this.linkedLogId,
    this.notes = '',
    this.createdAt,
    this.updatedAt,
    this.deletedAt,
  });

  static const String statusScheduled = 'scheduled';
  static const String statusCompleted = 'completed';
  static const String statusCancelled = 'cancelled';

  final String id;
  final String vehicleId;
  final String title;
  final String checkType;
  final String scheduledDate;
  final double? dueOdometerKm;
  final double estimatedCost;
  final double? actualCost;
  final String garageName;
  final String status;
  final String? completedDate;
  final String? linkedLogId;
  final String notes;
  final String? createdAt;
  final String? updatedAt;
  final String? deletedAt;

  bool get isDeleted => deletedAt != null && deletedAt!.trim().isNotEmpty;
  bool get isScheduled => status == statusScheduled;
  bool get isCompleted => status == statusCompleted;
  bool get isCancelled => status == statusCancelled;

  int? daysUntilDue([DateTime? now]) {
    final parsed = AppHelpers.parseAppDate(scheduledDate);
    if (parsed == null) return null;
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final due = DateTime(parsed.year, parsed.month, parsed.day);
    return due.difference(today).inDays;
  }

  bool isOverdue([DateTime? now]) {
    if (!isScheduled) return false;
    final days = daysUntilDue(now);
    return days != null && days < 0;
  }

  bool isDueSoon([DateTime? now, int thresholdDays = 7]) {
    if (!isScheduled) return false;
    final days = daysUntilDue(now);
    return days != null && days >= 0 && days <= thresholdDays;
  }

  factory GarageCheckSchedule.fromJson(Map<String, dynamic> json) {
    double? optDouble(Object? raw) {
      if (raw == null || raw.toString().trim().isEmpty) return null;
      return AppHelpers.parseDouble(raw);
    }

    String? optStr(Object? raw) {
      final s = raw?.toString().trim();
      return (s != null && s.isNotEmpty) ? s : null;
    }

    return GarageCheckSchedule(
      id: (json['id'] ?? '').toString(),
      vehicleId: (json['vehicleId'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      checkType: (json['checkType'] ?? VehicleLogCategory.garageCheck).toString(),
      scheduledDate: (json['scheduledDate'] ?? '').toString(),
      dueOdometerKm: optDouble(json['dueOdometerKm']),
      estimatedCost: AppHelpers.parseDouble(json['estimatedCost']),
      actualCost: optDouble(json['actualCost']),
      garageName: (json['garageName'] ?? '').toString(),
      status: (json['status'] ?? statusScheduled).toString(),
      completedDate: optStr(json['completedDate']),
      linkedLogId: optStr(json['linkedLogId']),
      notes: (json['notes'] ?? '').toString(),
      createdAt: optStr(json['createdAt']),
      updatedAt: optStr(json['updatedAt']),
      deletedAt: optStr(json['deletedAt']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'vehicleId': vehicleId,
      'title': title,
      'checkType': checkType,
      'scheduledDate': scheduledDate,
      if (dueOdometerKm != null) 'dueOdometerKm': dueOdometerKm,
      'estimatedCost': estimatedCost,
      if (actualCost != null) 'actualCost': actualCost,
      if (garageName.isNotEmpty) 'garageName': garageName,
      'status': status,
      if (completedDate != null) 'completedDate': completedDate,
      if (linkedLogId != null) 'linkedLogId': linkedLogId,
      if (notes.isNotEmpty) 'notes': notes,
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (deletedAt != null) 'deletedAt': deletedAt,
    };
  }

  GarageCheckSchedule copyWith({
    String? id,
    String? vehicleId,
    String? title,
    String? checkType,
    String? scheduledDate,
    double? dueOdometerKm,
    bool clearDueOdometerKm = false,
    double? estimatedCost,
    double? actualCost,
    bool clearActualCost = false,
    String? garageName,
    String? status,
    String? completedDate,
    bool clearCompletedDate = false,
    String? linkedLogId,
    bool clearLinkedLogId = false,
    String? notes,
    String? createdAt,
    String? updatedAt,
    String? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return GarageCheckSchedule(
      id: id ?? this.id,
      vehicleId: vehicleId ?? this.vehicleId,
      title: title ?? this.title,
      checkType: checkType ?? this.checkType,
      scheduledDate: scheduledDate ?? this.scheduledDate,
      dueOdometerKm:
          clearDueOdometerKm ? null : (dueOdometerKm ?? this.dueOdometerKm),
      estimatedCost: estimatedCost ?? this.estimatedCost,
      actualCost: clearActualCost ? null : (actualCost ?? this.actualCost),
      garageName: garageName ?? this.garageName,
      status: status ?? this.status,
      completedDate:
          clearCompletedDate ? null : (completedDate ?? this.completedDate),
      linkedLogId: clearLinkedLogId ? null : (linkedLogId ?? this.linkedLogId),
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }
}

/// Direction of a vehicle savings cash-pot entry.
class VehicleSavingsType {
  VehicleSavingsType._();

  static const String deposit = 'in';
  static const String expense = 'out';
}

/// Categories for unscheduled deposits into, and expenses paid from,
/// the standalone delivery vehicle savings pot.
/// These entries are strictly isolated from main app accounts and P&L expenses.
class VehicleSavingsCategory {
  VehicleSavingsCategory._();

  // Money In (deposits / savings)
  static const String cashSaved = 'cash_saved';
  static const String mpesaSaved = 'mpesa_saved';
  static const String tripLeftover = 'trip_leftover';
  static const String topUp = 'top_up';
  static const String otherIn = 'other_in';

  static const List<String> depositCategories = [
    cashSaved,
    mpesaSaved,
    tripLeftover,
    topUp,
    otherIn,
  ];

  // Money Out (vehicle, garage & logistics expenses paid from savings)
  static const String garage = 'garage';
  static const String repair = 'repair';
  static const String oilService = 'oil_service';
  static const String tires = 'tires';
  static const String logistics = 'logistics';
  static const String fuel = 'fuel';
  static const String insurance = 'insurance';
  static const String inspection = 'inspection';
  static const String carWash = 'car_wash';
  static const String parkingTolls = 'parking_tolls';
  static const String other = 'other';

  static const List<String> expenseCategories = [
    garage,
    repair,
    oilService,
    tires,
    logistics,
    fuel,
    insurance,
    inspection,
    carWash,
    parkingTolls,
    other,
  ];

  static String label(String category) {
    switch (category) {
      case cashSaved:
        return 'Cash Saved';
      case mpesaSaved:
        return 'M-Pesa Saved';
      case tripLeftover:
        return 'Delivery Leftover';
      case topUp:
        return 'Manual Top-Up';
      case otherIn:
        return 'Other Deposit';
      case garage:
        return 'Garage & Mechanic';
      case repair:
        return 'Repairs & Parts';
      case oilService:
        return 'Oil & Service';
      case tires:
        return 'Tires & Alignment';
      case logistics:
        return 'Logistics & Transport';
      case fuel:
        return 'Fuel (from Savings)';
      case insurance:
        return 'Insurance & Cover';
      case inspection:
        return 'Inspection / NTSA';
      case carWash:
        return 'Car Wash & Cleaning';
      case parkingTolls:
        return 'Parking, Tolls & Permits';
      case other:
      default:
        return 'Other Car Expense';
    }
  }
}

/// Standalone cash-savings entry (Money In or Money Out) scoped to a vehicle.
/// Intentionally has NO `expenseId` or `refType` link to main `vault.expenses`
/// so vehicle savings cash and expenses paid from it never affect Dashboard,
/// P&L, Reports, or main business accounts.
class VehicleSavingsEntry {
  const VehicleSavingsEntry({
    required this.id,
    required this.vehicleId,
    required this.date,
    required this.type,
    required this.category,
    required this.amount,
    this.vendorOrSource = '',
    this.notes = '',
    this.createdAt,
    this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String vehicleId;
  final String date;
  final String type;
  final String category;
  final double amount;
  final String vendorOrSource;
  final String notes;
  final String? createdAt;
  final String? updatedAt;
  final String? deletedAt;

  bool get isDeleted => deletedAt != null && deletedAt!.trim().isNotEmpty;
  bool get isDeposit => type == VehicleSavingsType.deposit;
  bool get isExpense => type != VehicleSavingsType.deposit;

  factory VehicleSavingsEntry.fromJson(Map<String, dynamic> json) {
    String? optStr(Object? raw) {
      final s = raw?.toString().trim();
      return (s != null && s.isNotEmpty) ? s : null;
    }

    final rawType = (json['type'] ?? VehicleSavingsType.deposit).toString();
    final normalizedType = rawType == VehicleSavingsType.expense
        ? VehicleSavingsType.expense
        : VehicleSavingsType.deposit;

    return VehicleSavingsEntry(
      id: (json['id'] ?? '').toString(),
      vehicleId: (json['vehicleId'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      type: normalizedType,
      category: (json['category'] ??
              (normalizedType == VehicleSavingsType.deposit
                  ? VehicleSavingsCategory.cashSaved
                  : VehicleSavingsCategory.garage))
          .toString(),
      amount: AppHelpers.parseDouble(json['amount']),
      vendorOrSource: (json['vendorOrSource'] ?? '').toString(),
      notes: (json['notes'] ?? '').toString(),
      createdAt: optStr(json['createdAt']),
      updatedAt: optStr(json['updatedAt']),
      deletedAt: optStr(json['deletedAt']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'vehicleId': vehicleId,
      'date': date,
      'type': type,
      'category': category,
      'amount': amount,
      if (vendorOrSource.isNotEmpty) 'vendorOrSource': vendorOrSource,
      if (notes.isNotEmpty) 'notes': notes,
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (deletedAt != null) 'deletedAt': deletedAt,
    };
  }

  VehicleSavingsEntry copyWith({
    String? id,
    String? vehicleId,
    String? date,
    String? type,
    String? category,
    double? amount,
    String? vendorOrSource,
    String? notes,
    String? createdAt,
    String? updatedAt,
    String? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return VehicleSavingsEntry(
      id: id ?? this.id,
      vehicleId: vehicleId ?? this.vehicleId,
      date: date ?? this.date,
      type: type ?? this.type,
      category: category ?? this.category,
      amount: amount ?? this.amount,
      vendorOrSource: vendorOrSource ?? this.vendorOrSource,
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }
}

