import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../../../data/repositories/vault_repository.dart';
import '../../../domain/models/models.dart';

/// Daily fuel spend aggregate for the selected month.
class DailyFuelSummary {
  const DailyFuelSummary({
    required this.date,
    required this.totalAmount,
    required this.totalLiters,
    required this.entryCount,
  });

  final String date;
  final double totalAmount;
  final double totalLiters;
  final int entryCount;

  double? get avgPricePerLiter =>
      totalLiters > 0 ? totalAmount / totalLiters : null;
}

/// Monthly KPI snapshot for the Delivery Vehicle / Fleet panel.
class VehicleMonthSummary {
  const VehicleMonthSummary({
    required this.todayFuelTotal,
    required this.monthFuelTotal,
    required this.monthFuelLiters,
    required this.monthGarageTotal,
    required this.monthOtherTotal,
    required this.monthTotalExpenses,
    required this.overallMonthExpenses,
    required this.upcomingChecksCount,
    required this.overdueChecksCount,
    this.avgPricePerLiter,
    this.estimatedKmPerLiter,
    this.categoryTotals = const {},
  });

  final double todayFuelTotal;
  final double monthFuelTotal;
  final double monthFuelLiters;
  final double monthGarageTotal;
  final double monthOtherTotal;
  final double monthTotalExpenses;
  final double overallMonthExpenses;
  final int upcomingChecksCount;
  final int overdueChecksCount;
  final double? avgPricePerLiter;
  final double? estimatedKmPerLiter;
  final Map<String, double> categoryTotals;

  double? get percentOfOverallExpenses => overallMonthExpenses > 0
      ? (monthTotalExpenses / overallMonthExpenses) * 100.0
      : null;
}

/// Alert item shown on the Garage Checks / Overview panel.
class VehicleAlert {
  const VehicleAlert({
    required this.title,
    required this.subtitle,
    required this.isUrgent,
  });

  final String title;
  final String subtitle;
  final bool isUrgent;
}

/// Summary snapshot for the standalone delivery vehicle savings cash pot.
/// Intentionally separate from overall business expenses and accounts.
class VehicleSavingsSummary {
  const VehicleSavingsSummary({
    required this.currentBalance,
    required this.totalSaved,
    required this.totalSpent,
    required this.monthSaved,
    required this.monthSpent,
    required this.depositCount,
    required this.expenseCount,
    this.expenseCategoryTotals = const {},
  });

  final double currentBalance;
  final double totalSaved;
  final double totalSpent;
  final double monthSaved;
  final double monthSpent;
  final int depositCount;
  final int expenseCount;
  final Map<String, double> expenseCategoryTotals;

  bool get isNegative => currentBalance < 0;
}

/// Single savings transaction paired with the running balance immediately after it.
class VehicleSavingsLedgerItem {
  const VehicleSavingsLedgerItem({
    required this.entry,
    required this.runningBalance,
  });

  final VehicleSavingsEntry entry;
  final double runningBalance;
}

/// MVVM ViewModel for delivery vehicle profiles, daily fuel tracking,
/// garage check scheduling, and automatic syncing into overall Dashboard expenses.
class VehicleViewModel extends ChangeNotifier {
  VehicleViewModel({
    required VaultRepository vault,
    DateTime Function()? clock,
  })  : _vault = vault,
        _clock = clock ?? DateTime.now,
        _selectedMonth = DateFormat('yyyy-MM').format((clock ?? DateTime.now)()) {
    _vault.addListener(_onVaultChanged);
  }

  final VaultRepository _vault;
  final DateTime Function() _clock;
  String _selectedMonth;
  String? _selectedVehicleId;
  String _selectedCategoryFilter = 'all';
  String _selectedSavingsFilter = 'all';

  static final NumberFormat _moneyFormat = NumberFormat('#,##0.00', 'en_US');
  static final NumberFormat _kmFormat = NumberFormat('#,##0', 'en_US');

  void _onVaultChanged() {
    notifyListeners();
  }

  @override
  void dispose() {
    _vault.removeListener(_onVaultChanged);
    super.dispose();
  }

  static String formatMoney(double amount) => _moneyFormat.format(amount);
  static String formatKm(double km) => _kmFormat.format(km);

  static String formatDate(String? value) {
    if (value == null || value.trim().isEmpty) return '—';
    final parsed = AppHelpers.parseAppDate(value);
    if (parsed == null) return value;
    return DateFormat('dd/MM/yyyy').format(parsed);
  }

  static String formatDayShort(String? value) {
    if (value == null || value.trim().isEmpty) return '—';
    final parsed = AppHelpers.parseAppDate(value);
    if (parsed == null) return value;
    return DateFormat('EEE, d MMM').format(parsed);
  }

  DateTime get now => _clock();
  String get todayIso => DateFormat('yyyy-MM-dd').format(_clock());
  String get selectedMonth => _selectedMonth;
  String get selectedCategoryFilter => _selectedCategoryFilter;
  String get selectedSavingsFilter => _selectedSavingsFilter;

  void setSelectedMonth(String month) {
    if (_selectedMonth == month) return;
    _selectedMonth = month;
    notifyListeners();
  }

  void setSelectedCategoryFilter(String category) {
    if (_selectedCategoryFilter == category) return;
    _selectedCategoryFilter = category;
    notifyListeners();
  }

  void setSelectedSavingsFilter(String filter) {
    if (_selectedSavingsFilter == filter) return;
    _selectedSavingsFilter = filter;
    notifyListeners();
  }

  void setSelectedVehicle(String? vehicleId) {
    if (_selectedVehicleId == vehicleId) return;
    _selectedVehicleId = vehicleId;
    notifyListeners();
  }

  List<DeliveryVehicle> get vehicles => _vault.settings.deliveryVehicles;

  DeliveryVehicle? get activeVehicle {
    final list = vehicles;
    if (list.isEmpty) return null;
    if (_selectedVehicleId != null) {
      for (final v in list) {
        if (v.id == _selectedVehicleId) return v;
      }
    }
    return list.first;
  }

  List<VehicleLog> get allLogsForActiveVehicle {
    final vehicle = activeVehicle;
    final list = _vault.settings.vehicleLogs;
    if (vehicle == null) return list;
    return list.where((l) => l.vehicleId == vehicle.id).toList();
  }

  List<VehicleLog> get monthLogs {
    return allLogsForActiveVehicle
        .where((l) => l.date.startsWith(_selectedMonth))
        .toList();
  }

  List<VehicleLog> get filteredMonthLogs {
    final logs = monthLogs;
    if (_selectedCategoryFilter == 'all') return logs;
    return logs.where((l) => l.category == _selectedCategoryFilter).toList();
  }

  List<GarageCheckSchedule> get allSchedulesForActiveVehicle {
    final vehicle = activeVehicle;
    final list = _vault.settings.garageSchedules;
    if (vehicle == null) return list;
    return list.where((s) => s.vehicleId == vehicle.id).toList();
  }

  List<GarageCheckSchedule> get upcomingSchedules =>
      allSchedulesForActiveVehicle.where((s) => s.isScheduled).toList();

  List<GarageCheckSchedule> get completedSchedules {
    final list =
        allSchedulesForActiveVehicle.where((s) => !s.isScheduled).toList();
    list.sort((a, b) => (b.completedDate ?? b.scheduledDate)
        .compareTo(a.completedDate ?? a.scheduledDate));
    return list;
  }

  /// Daily fuel entries grouped by date (newest first) for the selected month.
  List<DailyFuelSummary> get dailyFuelSummaries {
    final byDate = <String, ({double amount, double liters, int count})>{};
    for (final log in monthLogs) {
      if (!log.isFuel) continue;
      final cur = byDate[log.date] ?? (amount: 0.0, liters: 0.0, count: 0);
      byDate[log.date] = (
        amount: cur.amount + log.amount,
        liters: cur.liters + (log.liters ?? 0),
        count: cur.count + 1,
      );
    }
    final summaries = byDate.entries
        .map(
          (e) => DailyFuelSummary(
            date: e.key,
            totalAmount: e.value.amount,
            totalLiters: e.value.liters,
            entryCount: e.value.count,
          ),
        )
        .toList();
    summaries.sort((a, b) => b.date.compareTo(a.date));
    return summaries;
  }

  /// Estimates fuel efficiency (`km / L`) from chronological fuel logs that include
  /// both odometer readings and liters.
  double? get estimatedKmPerLiter {
    final fuelWithOdo = allLogsForActiveVehicle
        .where((l) => l.isFuel && (l.odometerKm ?? 0) > 0 && (l.liters ?? 0) > 0)
        .toList()
      ..sort((a, b) {
        final dc = a.date.compareTo(b.date);
        if (dc != 0) return dc;
        return a.odometerKm!.compareTo(b.odometerKm!);
      });
    if (fuelWithOdo.length < 2) return null;
    final first = fuelWithOdo.first;
    final last = fuelWithOdo.last;
    final distanceKm = last.odometerKm! - first.odometerKm!;
    if (distanceKm <= 0) return null;
    // Sum fuel added after the initial baseline fill-up.
    var totalLiters = 0.0;
    for (var i = 1; i < fuelWithOdo.length; i++) {
      totalLiters += fuelWithOdo[i].liters ?? 0;
    }
    if (totalLiters <= 0) return null;
    return distanceKm / totalLiters;
  }

  /// Active alerts for overdue/due-soon garage checks, service km, insurance, and inspection.
  List<VehicleAlert> get activeAlerts {
    final refNow = _clock();
    final alerts = <VehicleAlert>[];

    for (final sched in upcomingSchedules) {
      if (sched.isOverdue(refNow)) {
        final overdueDays = (sched.daysUntilDue(refNow) ?? 0).abs();
        alerts.add(
          VehicleAlert(
            title: 'Overdue garage check: ${sched.title}',
            subtitle:
                'Scheduled ${formatDate(sched.scheduledDate)} ($overdueDays day${overdueDays == 1 ? '' : 's'} overdue)',
            isUrgent: true,
          ),
        );
      } else if (sched.isDueSoon(refNow)) {
        final days = sched.daysUntilDue(refNow) ?? 0;
        alerts.add(
          VehicleAlert(
            title: 'Upcoming garage check: ${sched.title}',
            subtitle: days == 0
                ? 'Due today (${formatDate(sched.scheduledDate)})'
                : 'Due in $days day${days == 1 ? '' : 's'} (${formatDate(sched.scheduledDate)})',
            isUrgent: false,
          ),
        );
      }
    }

    final vehicle = activeVehicle;
    if (vehicle != null) {
      final kmLeft = vehicle.kmUntilNextService;
      if (kmLeft != null) {
        if (kmLeft <= 0) {
          alerts.add(
            VehicleAlert(
              title: 'Service interval reached',
              subtitle:
                  'Odometer is ${formatKm(kmLeft.abs())} km past the scheduled service target',
              isUrgent: true,
            ),
          );
        } else if (kmLeft <= 500) {
          alerts.add(
            VehicleAlert(
              title: 'Service due soon',
              subtitle: 'Only ${formatKm(kmLeft)} km left before next service',
              isUrgent: false,
            ),
          );
        }
      }

      final insDays = vehicle.daysUntilInsuranceExpiry(refNow);
      if (insDays != null && insDays <= 30) {
        alerts.add(
          VehicleAlert(
            title: insDays < 0
                ? 'Insurance expired'
                : 'Insurance expiring soon',
            subtitle: insDays < 0
                ? 'Expired on ${formatDate(vehicle.insuranceExpiryDate)}'
                : 'Expires in $insDays day${insDays == 1 ? '' : 's'} (${formatDate(vehicle.insuranceExpiryDate)})',
            isUrgent: insDays <= 7,
          ),
        );
      }

      final inspDays = vehicle.daysUntilInspectionExpiry(refNow);
      if (inspDays != null && inspDays <= 30) {
        alerts.add(
          VehicleAlert(
            title: inspDays < 0
                ? 'Inspection / NTSA expired'
                : 'Inspection / NTSA expiring soon',
            subtitle: inspDays < 0
                ? 'Expired on ${formatDate(vehicle.inspectionExpiryDate)}'
                : 'Expires in $inspDays day${inspDays == 1 ? '' : 's'} (${formatDate(vehicle.inspectionExpiryDate)})',
            isUrgent: inspDays <= 7,
          ),
        );
      }
    }

    return alerts;
  }

  VehicleMonthSummary get monthSummary {
    final refNow = _clock();
    final today = DateFormat('yyyy-MM-dd').format(refNow);

    final todayFuel = allLogsForActiveVehicle
        .where((l) => l.isFuel && l.date == today)
        .fold<double>(0, (s, l) => s + l.amount);

    var monthFuel = 0.0;
    var monthLiters = 0.0;
    var monthGarage = 0.0;
    var monthOther = 0.0;
    final categoryTotals = <String, double>{};

    for (final log in monthLogs) {
      categoryTotals[log.category] =
          (categoryTotals[log.category] ?? 0) + log.amount;
      if (log.isFuel) {
        monthFuel += log.amount;
        monthLiters += log.liters ?? 0;
      } else if (log.isMaintenance) {
        monthGarage += log.amount;
      } else {
        monthOther += log.amount;
      }
    }

    final overallMonthExpenses = _vault.expenses.where((exp) {
      if (exp.type != 'expense') return false;
      return exp.date.startsWith(_selectedMonth);
    }).fold<double>(0, (s, e) => s + e.amount);

    final overdueCount =
        upcomingSchedules.where((s) => s.isOverdue(refNow)).length;

    return VehicleMonthSummary(
      todayFuelTotal: todayFuel,
      monthFuelTotal: monthFuel,
      monthFuelLiters: monthLiters,
      monthGarageTotal: monthGarage,
      monthOtherTotal: monthOther,
      monthTotalExpenses: monthFuel + monthGarage + monthOther,
      overallMonthExpenses: overallMonthExpenses,
      upcomingChecksCount: upcomingSchedules.length,
      overdueChecksCount: overdueCount,
      avgPricePerLiter: monthLiters > 0 ? monthFuel / monthLiters : null,
      estimatedKmPerLiter: estimatedKmPerLiter,
      categoryTotals: categoryTotals,
    );
  }

  String _buildExpenseDescription({
    required DeliveryVehicle? vehicle,
    required String category,
    double? liters,
    String vendorOrGarage = '',
    String notes = '',
  }) {
    final label = VehicleLogCategory.label(category);
    final plate = vehicle?.plateNumber.trim().toUpperCase() ?? '';
    final vehicleTag = plate.isNotEmpty
        ? plate
        : (vehicle?.name.trim().isNotEmpty == true ? vehicle!.name.trim() : 'Vehicle');
    final parts = <String>['$label — $vehicleTag'];
    if (category == VehicleLogCategory.fuel && liters != null && liters > 0) {
      final litText = liters % 1 == 0
          ? liters.toInt().toString()
          : liters.toStringAsFixed(1);
      parts.add('${litText}L');
    }
    if (vendorOrGarage.trim().isNotEmpty) {
      parts.add(vendorOrGarage.trim());
    }
    if (notes.trim().isNotEmpty) {
      parts.add(notes.trim());
    }
    return parts.join(' · ');
  }

  DeliveryVehicle? _findVehicleById(String vehicleId) {
    for (final v in vehicles) {
      if (v.id == vehicleId) return v;
    }
    return null;
  }

  // --- Vehicle Profile CRUD ---

  Future<DeliveryVehicle> saveVehicle({
    String? id,
    required String name,
    required String plateNumber,
    String makeModel = '',
    int? year,
    String fuelType = VehicleFuelType.petrol,
    double? currentOdometerKm,
    double serviceIntervalKm = 5000,
    int serviceIntervalDays = 90,
    String? lastServiceDate,
    double? lastServiceOdometerKm,
    String? insuranceExpiryDate,
    String? inspectionExpiryDate,
    String notes = '',
  }) async {
    final existing = id != null ? _findVehicleById(id) : null;
    final vehicle = (existing ??
            DeliveryVehicle(
              id: AppHelpers.genId(),
              name: name.trim(),
              plateNumber: plateNumber.trim().toUpperCase(),
            ))
        .copyWith(
      name: name.trim().isEmpty ? 'Delivery Car' : name.trim(),
      plateNumber: plateNumber.trim().toUpperCase(),
      makeModel: makeModel.trim(),
      year: year,
      clearYear: year == null,
      fuelType: fuelType,
      currentOdometerKm: currentOdometerKm,
      clearCurrentOdometerKm: currentOdometerKm == null,
      serviceIntervalKm: serviceIntervalKm > 0 ? serviceIntervalKm : 5000,
      serviceIntervalDays: serviceIntervalDays > 0 ? serviceIntervalDays : 90,
      lastServiceDate: lastServiceDate?.trim().isEmpty == true
          ? null
          : lastServiceDate?.trim(),
      clearLastServiceDate:
          lastServiceDate == null || lastServiceDate.trim().isEmpty,
      lastServiceOdometerKm: lastServiceOdometerKm,
      clearLastServiceOdometerKm: lastServiceOdometerKm == null,
      insuranceExpiryDate: insuranceExpiryDate?.trim().isEmpty == true
          ? null
          : insuranceExpiryDate?.trim(),
      clearInsuranceExpiryDate:
          insuranceExpiryDate == null || insuranceExpiryDate.trim().isEmpty,
      inspectionExpiryDate: inspectionExpiryDate?.trim().isEmpty == true
          ? null
          : inspectionExpiryDate?.trim(),
      clearInspectionExpiryDate:
          inspectionExpiryDate == null || inspectionExpiryDate.trim().isEmpty,
      notes: notes.trim(),
    );
    await _vault.saveDeliveryVehicle(vehicle);
    _selectedVehicleId = vehicle.id;
    notifyListeners();
    return vehicle;
  }

  Future<void> deleteVehicle(String vehicleId) async {
    await _vault.deleteDeliveryVehicleRecord(vehicleId);
    if (_selectedVehicleId == vehicleId) {
      _selectedVehicleId = null;
    }
    notifyListeners();
  }

  // --- Vehicle Expense / Fuel Log CRUD (auto-synced to vault.expenses) ---

  /// Creates or updates a [VehicleLog] and automatically creates/updates its
  /// linked `Expense(type: 'expense', category: 'transport', refType: 'vehicle_log')`
  /// so overall Dashboard expenses, P&L, and Reports stay in sync with zero double-counting.
  Future<VehicleLog> addOrUpdateVehicleLog({
    String? id,
    required String vehicleId,
    required String date,
    required String category,
    required double amount,
    double? liters,
    double? odometerKm,
    String vendorOrGarage = '',
    String notes = '',
  }) async {
    final nowIso = _clock().toUtc().toIso8601String();
    final effectiveDate = date.trim().isEmpty ? todayIso : date.trim();
    final vehicle = _findVehicleById(vehicleId);

    VehicleLog? existingLog;
    if (id != null && id.isNotEmpty) {
      for (final l in _vault.settings.allVehicleLogsRaw) {
        if (l.id == id) {
          existingLog = l;
          break;
        }
      }
    }

    final logId = existingLog?.id ?? AppHelpers.genId();
    String? expenseId = existingLog?.expenseId;

    final expenses = List<Expense>.from(_vault.expenses);
    final desc = _buildExpenseDescription(
      vehicle: vehicle,
      category: category,
      liters: liters,
      vendorOrGarage: vendorOrGarage,
      notes: notes,
    );

    if (amount > 0) {
      final idx = expenseId != null
          ? expenses.indexWhere((e) => e.id == expenseId)
          : -1;
      if (idx >= 0) {
        expenses[idx] = expenses[idx].copyWith(
          date: effectiveDate,
          desc: desc,
          category: 'transport',
          amount: amount,
          refId: logId,
          refType: VehicleLog.expenseRefType,
          updatedAt: nowIso,
        );
      } else {
        expenseId = AppHelpers.genId();
        expenses.add(
          Expense(
            id: expenseId,
            refId: logId,
            refType: VehicleLog.expenseRefType,
            type: 'expense',
            date: effectiveDate,
            desc: desc,
            category: 'transport',
            amount: amount,
            createdAt: nowIso,
            updatedAt: nowIso,
          ),
        );
      }
      await _vault.setExpenses(expenses, sync: false);
    }

    final log = (existingLog ??
            VehicleLog(
              id: logId,
              vehicleId: vehicleId,
              date: effectiveDate,
              category: category,
              amount: amount,
              createdAt: nowIso,
            ))
        .copyWith(
      vehicleId: vehicleId,
      date: effectiveDate,
      category: category,
      amount: amount,
      liters: liters,
      clearLiters: liters == null || liters <= 0,
      odometerKm: odometerKm,
      clearOdometerKm: odometerKm == null || odometerKm < 0,
      vendorOrGarage: vendorOrGarage.trim(),
      notes: notes.trim(),
      expenseId: expenseId,
      updatedAt: nowIso,
    );

    // Advance odometer automatically if the logged reading is newer/higher.
    if (vehicle != null &&
        odometerKm != null &&
        (vehicle.currentOdometerKm == null ||
            odometerKm > vehicle.currentOdometerKm!)) {
      await _vault.saveDeliveryVehicle(
        vehicle.copyWith(currentOdometerKm: odometerKm),
        sync: false,
      );
    }

    await _vault.saveVehicleLog(log, sync: true);
    return log;
  }

  /// Soft-deletes a [VehicleLog] and removes its linked `Expense` from overall totals.
  Future<bool> deleteVehicleLog(String logId) async {
    VehicleLog? target;
    for (final l in _vault.settings.allVehicleLogsRaw) {
      if (l.id == logId) {
        target = l;
        break;
      }
    }
    if (target == null) return false;

    final linkedExpenseId = target.expenseId;
    if (linkedExpenseId != null && linkedExpenseId.isNotEmpty) {
      await _vault.markRecordDeleted('expenses', linkedExpenseId, sync: false);
      await _vault.setExpenses(
        _vault.expenses.where((e) => e.id != linkedExpenseId).toList(),
        sync: false,
      );
    }
    await _vault.deleteVehicleLogRecord(logId, sync: false);
    return _vault.syncNow();
  }

  // --- Garage Check Schedule CRUD ---

  Future<GarageCheckSchedule> saveGarageSchedule({
    String? id,
    required String vehicleId,
    required String title,
    String checkType = VehicleLogCategory.garageCheck,
    required String scheduledDate,
    double? dueOdometerKm,
    double estimatedCost = 0,
    String garageName = '',
    String notes = '',
  }) async {
    GarageCheckSchedule? existing;
    if (id != null && id.isNotEmpty) {
      for (final s in _vault.settings.allGarageSchedulesRaw) {
        if (s.id == id) {
          existing = s;
          break;
        }
      }
    }

    final schedule = (existing ??
            GarageCheckSchedule(
              id: AppHelpers.genId(),
              vehicleId: vehicleId,
              title: title.trim(),
              scheduledDate:
                  scheduledDate.trim().isEmpty ? todayIso : scheduledDate.trim(),
            ))
        .copyWith(
      vehicleId: vehicleId,
      title: title.trim().isEmpty ? 'Garage Check' : title.trim(),
      checkType: checkType,
      scheduledDate:
          scheduledDate.trim().isEmpty ? todayIso : scheduledDate.trim(),
      dueOdometerKm: dueOdometerKm,
      clearDueOdometerKm: dueOdometerKm == null || dueOdometerKm < 0,
      estimatedCost: estimatedCost < 0 ? 0 : estimatedCost,
      garageName: garageName.trim(),
      notes: notes.trim(),
    );

    await _vault.saveGarageSchedule(schedule);
    return schedule;
  }

  /// Marks a scheduled garage check as completed, logs the actual expense into
  /// `vehicleLogs` + `vault.expenses` (so it appears in Dashboard overall expenses),
  /// and updates the vehicle's last service tracking when applicable.
  Future<GarageCheckSchedule?> completeGarageSchedule({
    required String scheduleId,
    required double actualCost,
    String? completedDate,
    double? odometerKm,
    String? garageName,
    String notes = '',
  }) async {
    GarageCheckSchedule? sched;
    for (final s in _vault.settings.allGarageSchedulesRaw) {
      if (s.id == scheduleId) {
        sched = s;
        break;
      }
    }
    if (sched == null) return null;

    final effectiveDate =
        (completedDate != null && completedDate.trim().isNotEmpty)
            ? completedDate.trim()
            : todayIso;
    final effectiveGarage = (garageName != null && garageName.trim().isNotEmpty)
        ? garageName.trim()
        : sched.garageName;
    final combinedNotes = [
      sched.title,
      if (notes.trim().isNotEmpty) notes.trim(),
    ].join(' — ');

    String? linkedLogId = sched.linkedLogId;
    if (actualCost > 0) {
      final log = await addOrUpdateVehicleLog(
        id: linkedLogId,
        vehicleId: sched.vehicleId,
        date: effectiveDate,
        category: sched.checkType,
        amount: actualCost,
        odometerKm: odometerKm,
        vendorOrGarage: effectiveGarage,
        notes: combinedNotes,
      );
      linkedLogId = log.id;
    }

    // Update last service metadata for routine garage checks / oil changes.
    final vehicle = _findVehicleById(sched.vehicleId);
    if (vehicle != null &&
        (sched.checkType == VehicleLogCategory.garageCheck ||
            sched.checkType == VehicleLogCategory.oilChange)) {
      await _vault.saveDeliveryVehicle(
        vehicle.copyWith(
          lastServiceDate: effectiveDate,
          lastServiceOdometerKm: odometerKm ?? vehicle.lastServiceOdometerKm,
          currentOdometerKm: (odometerKm != null &&
                  (vehicle.currentOdometerKm == null ||
                      odometerKm > vehicle.currentOdometerKm!))
              ? odometerKm
              : vehicle.currentOdometerKm,
        ),
        sync: false,
      );
    }

    final updated = sched.copyWith(
      status: GarageCheckSchedule.statusCompleted,
      actualCost: actualCost,
      completedDate: effectiveDate,
      garageName: effectiveGarage,
      linkedLogId: linkedLogId,
      notes: notes.trim().isNotEmpty ? notes.trim() : sched.notes,
    );
    await _vault.saveGarageSchedule(updated);
    return updated;
  }

  Future<void> cancelGarageSchedule(String scheduleId) async {
    for (final s in _vault.settings.allGarageSchedulesRaw) {
      if (s.id == scheduleId) {
        await _vault.saveGarageSchedule(
          s.copyWith(status: GarageCheckSchedule.statusCancelled),
        );
        return;
      }
    }
  }

  Future<void> deleteGarageSchedule(String scheduleId) async {
    await _vault.deleteGarageScheduleRecord(scheduleId);
  }

  // --- Standalone Vehicle Savings Pot (NOT linked to main accounts / expenses) ---

  /// All active savings entries (Money In & Money Out) for the active vehicle.
  /// Intentionally NOT filtered to `_selectedMonth` because savings carry over.
  List<VehicleSavingsEntry> get allSavingsForActiveVehicle {
    final vehicle = activeVehicle;
    final list = _vault.settings.vehicleSavings;
    if (vehicle == null) return list;
    return list.where((e) => e.vehicleId == vehicle.id).toList();
  }

  /// All-time running balance and selected-month cashflow for the vehicle savings pot.
  VehicleSavingsSummary get savingsSummary {
    var totalSaved = 0.0;
    var totalSpent = 0.0;
    var monthSaved = 0.0;
    var monthSpent = 0.0;
    var depositCount = 0;
    var expenseCount = 0;
    final categoryTotals = <String, double>{};

    for (final entry in allSavingsForActiveVehicle) {
      final isThisMonth = entry.date.startsWith(_selectedMonth);
      if (entry.isDeposit) {
        totalSaved += entry.amount;
        depositCount++;
        if (isThisMonth) monthSaved += entry.amount;
      } else {
        totalSpent += entry.amount;
        expenseCount++;
        categoryTotals[entry.category] =
            (categoryTotals[entry.category] ?? 0) + entry.amount;
        if (isThisMonth) monthSpent += entry.amount;
      }
    }

    return VehicleSavingsSummary(
      currentBalance: totalSaved - totalSpent,
      totalSaved: totalSaved,
      totalSpent: totalSpent,
      monthSaved: monthSaved,
      monthSpent: monthSpent,
      depositCount: depositCount,
      expenseCount: expenseCount,
      expenseCategoryTotals: categoryTotals,
    );
  }

  /// Returns savings entries sorted newest-first, each paired with the exact
  /// running balance immediately after that transaction, filtered by
  /// [selectedSavingsFilter] (`'all'`, `'in'`, or `'out'`).
  List<VehicleSavingsLedgerItem> get savingsLedger {
    final chronological = List<VehicleSavingsEntry>.from(
      allSavingsForActiveVehicle,
    )..sort((a, b) {
        final dc = a.date.compareTo(b.date);
        if (dc != 0) return dc;
        final cc = (a.createdAt ?? '').compareTo(b.createdAt ?? '');
        if (cc != 0) return cc;
        return a.id.compareTo(b.id);
      });

    var running = 0.0;
    final items = <VehicleSavingsLedgerItem>[];
    for (final entry in chronological) {
      running += entry.isDeposit ? entry.amount : -entry.amount;
      items.add(VehicleSavingsLedgerItem(entry: entry, runningBalance: running));
    }

    final newestFirst = items.reversed.toList();
    if (_selectedSavingsFilter == VehicleSavingsType.deposit) {
      return newestFirst.where((i) => i.entry.isDeposit).toList();
    }
    if (_selectedSavingsFilter == VehicleSavingsType.expense) {
      return newestFirst.where((i) => i.entry.isExpense).toList();
    }
    return newestFirst;
  }

  /// Saves an unscheduled deposit (`in`) or savings-paid expense (`out`) strictly
  /// inside `vault.settings.vehicleSavings`. NEVER creates or modifies any
  /// record in `vault.expenses` or `vault.settings.vehicleLogs`.
  Future<VehicleSavingsEntry> addOrUpdateSavingsEntry({
    String? id,
    required String vehicleId,
    required String date,
    required String type,
    required String category,
    required double amount,
    String vendorOrSource = '',
    String notes = '',
  }) async {
    final nowIso = _clock().toUtc().toIso8601String();
    final effectiveDate = date.trim().isEmpty ? todayIso : date.trim();
    final normalizedType = type == VehicleSavingsType.expense
        ? VehicleSavingsType.expense
        : VehicleSavingsType.deposit;

    VehicleSavingsEntry? existing;
    if (id != null && id.isNotEmpty) {
      for (final e in _vault.settings.allVehicleSavingsRaw) {
        if (e.id == id) {
          existing = e;
          break;
        }
      }
    }

    final entry = (existing ??
            VehicleSavingsEntry(
              id: AppHelpers.genId(),
              vehicleId: vehicleId,
              date: effectiveDate,
              type: normalizedType,
              category: category,
              amount: amount,
              createdAt: nowIso,
            ))
        .copyWith(
      vehicleId: vehicleId,
      date: effectiveDate,
      type: normalizedType,
      category: category,
      amount: amount,
      vendorOrSource: vendorOrSource.trim(),
      notes: notes.trim(),
      updatedAt: nowIso,
    );

    await _vault.saveVehicleSavingsEntry(entry, sync: true);
    return entry;
  }

  /// Soft-deletes a savings entry strictly within `vault.settings.vehicleSavings`.
  /// Never touches `vault.expenses` or main app accounts.
  Future<void> deleteSavingsEntry(String entryId) async {
    await _vault.deleteVehicleSavingsEntryRecord(entryId, sync: true);
  }
}
