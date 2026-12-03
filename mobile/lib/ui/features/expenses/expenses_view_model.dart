import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../../../data/repositories/vault_repository.dart';
import '../../../domain/models/models.dart';

/// KPI summary for Capital & Finance Hub matching `renderExpenses()` in `views.js`.
class FinanceHubSummary {
  const FinanceHubSummary({
    required this.totalCapital,
    required this.totalExpenses,
    required this.paidRevenue,
    required this.netBalance,
    this.activeBankDebt = 0,
    this.totalLoanPrincipalRepaid = 0,
  });

  final double totalCapital;
  final double totalExpenses;
  final double paidRevenue;
  final double netBalance;
  final double activeBankDebt;
  final double totalLoanPrincipalRepaid;
}

/// Payroll KPI summary matching `updatePayrollSummary()` in `payroll.js`,
/// extended with daily casual labourer payouts.
class PayrollSummary {
  const PayrollSummary({
    required this.totalStaff,
    required this.monthlyPayroll,
    required this.paidCount,
    required this.paidAmount,
    required this.outstanding,
    this.monthlyStaffCount = 0,
    this.dailyStaffCount = 0,
    this.dailyPaidTotal = 0,
    this.dailyPaidCount = 0,
  });

  final int totalStaff;
  final double monthlyPayroll;
  final int paidCount;
  final double paidAmount;
  final double outstanding;
  final int monthlyStaffCount;
  final int dailyStaffCount;
  final double dailyPaidTotal;
  final int dailyPaidCount;

  double get totalDisbursed => paidAmount + dailyPaidTotal;
}

/// Boss's Account (Borrowings) KPI summary matching `renderBorrowingsTab()`.
class BorrowingsSummary {
  const BorrowingsSummary({
    required this.totalBorrowed,
    required this.totalRepaid,
    required this.outstandingBalance,
  });

  final double totalBorrowed;
  final double totalRepaid;
  final double outstandingBalance;
}

/// MVVM ViewModel for Capital, Expenses, Payroll, Recurring Bills, Personal, and Borrowings.
class ExpensesViewModel extends ChangeNotifier {
  ExpensesViewModel({required this._vault, DateTime? now})
      : _selectedMonth =
            DateFormat('yyyy-MM').format(now ?? DateTime.now()) {
    _vault.addListener(_onVaultChanged);
  }

  final VaultRepository _vault;
  String _selectedMonth;

  static const List<String> expenseCategories = [
    'transport',
    'rent',
    'utilities',
    'supplies',
    'wages',
    'inventory',
    'capital',
    'other',
  ];

  static const List<String> recurringCategories = [
    'rent',
    'utilities',
    'software',
    'insurance',
    'other',
  ];

  static const Map<String, String> personalCategoryLabels = {
    'personal': 'Company General',
    'airtime': 'Office Airtime & Data',
    'food_personal': 'Staff & Business Meals',
    'personal_transport': 'Local Errands & Transport',
    'family': 'Staff Welfare',
    'medical': 'Staff Welfare / Medical',
    'clothing': 'Uniforms & Protective Gear',
    'entertainment': 'Client Hospitality',
    'savings': 'Company Reserve',
    'other_personal': 'Other Company Expense',
  };

  static const Set<String> personalCategories = {
    'personal',
    'airtime',
    'food_personal',
    'medical',
    'family',
    'clothing',
    'entertainment',
    'savings',
    'personal_transport',
    'other_personal',
  };

  static final NumberFormat _moneyFormat = NumberFormat('#,##0.00', 'en_US');

  void _onVaultChanged() {
    notifyListeners();
  }

  @override
  void dispose() {
    _vault.removeListener(_onVaultChanged);
    super.dispose();
  }

  String get selectedMonth => _selectedMonth;

  void setSelectedMonth(String month) {
    if (_selectedMonth == month) return;
    _selectedMonth = month;
    notifyListeners();
  }

  static String formatMoney(double amount) => _moneyFormat.format(amount);

  static String formatDate(String? value) {
    if (value == null || value.trim().isEmpty) return '—';
    final parsed = AppHelpers.parseAppDate(value);
    if (parsed == null) return value;
    return DateFormat('dd/MM/yyyy').format(parsed);
  }

  static String getPersonalCategoryLabel(String cat) {
    return personalCategoryLabels[cat] ?? cat;
  }

  static String getCategoryLabel(String cat) {
    if (personalCategoryLabels.containsKey(cat)) {
      return personalCategoryLabels[cat]!;
    }
    const map = {
      'transport': 'Transport',
      'rent': 'Rent',
      'utilities': 'Utilities',
      'supplies': 'Supplies',
      'wages': 'Wages',
      'salaries': 'Salaries',
      'inventory': 'Inventory Purchase',
      'capital': 'Capital Injection',
      'loan_interest': 'Loan Interest & Bank Fees',
      'loan_principal': 'Loan Principal Repayment',
      'software': 'Software/Subscriptions',
      'insurance': 'Insurance',
      'other': 'Other',
    };
    return map[cat] ?? (cat.isEmpty ? 'Other' : cat);
  }

  // --- Summary KPIs ---

  FinanceHubSummary get hubSummary {
    final totalCap = _vault.expenses
        .where((e) => e.type == 'capital')
        .fold<double>(0, (s, e) => s + e.amount);
    final totalExp = _vault.expenses
        .where((e) => e.type == 'expense')
        .fold<double>(0, (s, e) => s + e.amount);
    final totalPrincipalPaid = _vault.expenses
        .where((e) => e.type == 'loan_principal')
        .fold<double>(0, (s, e) => s + e.amount);
    final totalRev = _vault.invoices
        .where((i) => i.status == 'paid')
        .fold<double>(0, (s, i) => s + i.totalSell);
    final activeDebt = _vault.settings.companyLoans
        .fold<double>(0, (s, l) => s + l.remainingPrincipal);
    return FinanceHubSummary(
      totalCapital: totalCap,
      totalExpenses: totalExp,
      paidRevenue: totalRev,
      netBalance: totalCap + totalRev - totalExp - totalPrincipalPaid,
      activeBankDebt: activeDebt,
      totalLoanPrincipalRepaid: totalPrincipalPaid,
    );
  }

  // --- Expenses & Capital ---

  List<Expense> get businessExpenses => _vault.expenses
      .where((e) => e.type == 'expense')
      .toList()
      .reversed
      .toList();

  List<Expense> get capitalEntries => _vault.expenses
      .where((e) => e.type == 'capital')
      .toList()
      .reversed
      .toList();

  Future<void> addExpenseEntry({
    required String type,
    required String date,
    required String desc,
    required String category,
    required double amount,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final entry = Expense(
      id: AppHelpers.genId(),
      type: type,
      date: date.isEmpty ? DateFormat('yyyy-MM-dd').format(DateTime.now()) : date,
      desc: desc.trim(),
      category: category,
      amount: amount,
      createdAt: nowIso,
      updatedAt: nowIso,
    );
    await _vault.setExpenses([..._vault.expenses, entry]);
  }

  Future<bool> deleteExpense(String id) async {
    await _vault.markRecordDeleted('expenses', id, sync: false);
    await _vault.setExpenses(
      _vault.expenses.where((e) => e.id != id).toList(),
      sync: false,
    );
    return _vault.syncNow();
  }

  // --- Monthly Salaries & Daily Casual Workers / Staff ---

  List<Staff> get activeStaff =>
      _vault.staff.where((s) => s.status == 'active').toList();

  List<Staff> get monthlyStaff =>
      activeStaff.where((s) => s.isMonthly).toList();

  List<Staff> get dailyStaff =>
      activeStaff.where((s) => s.isDaily).toList();

  bool isSalaryPaid(String staffId, [String? month]) {
    final m = month ?? _selectedMonth;
    return _vault.salaryPayments.any(
      (p) => p.staffId == staffId && p.month == m && !p.isDaily,
    );
  }

  SalaryPayment? getSalaryPayment(String staffId, [String? month]) {
    final m = month ?? _selectedMonth;
    for (final p in _vault.salaryPayments) {
      if (p.staffId == staffId && p.month == m && !p.isDaily) return p;
    }
    return null;
  }

  List<SalaryPayment> getStaffPaymentsForMonth(String staffId, [String? month]) {
    final m = month ?? _selectedMonth;
    final list = _vault.salaryPayments
        .where((p) => p.staffId == staffId && p.month == m)
        .toList();
    list.sort((a, b) {
      final dc = b.datePaid.compareTo(a.datePaid);
      if (dc != 0) return dc;
      return (b.createdAt ?? '').compareTo(a.createdAt ?? '');
    });
    return list;
  }

  double getStaffPaidTotalForMonth(String staffId, [String? month]) {
    return getStaffPaymentsForMonth(staffId, month)
        .fold<double>(0, (s, p) => s + p.amount);
  }

  double getStaffDaysWorkedForMonth(String staffId, [String? month]) {
    return getStaffPaymentsForMonth(staffId, month)
        .fold<double>(0, (s, p) => s + (p.isDaily ? p.daysWorked : 1.0));
  }

  bool isPaidToday(String staffId, {DateTime? now}) {
    final today = DateFormat('yyyy-MM-dd').format(now ?? DateTime.now());
    return _vault.salaryPayments.any(
      (p) => p.staffId == staffId && p.datePaid == today,
    );
  }

  bool isSalaryOverdue(Staff staff, [String? month, DateTime? clockNow]) {
    if (staff.isDaily) return false;
    final m = month ?? _selectedMonth;
    if (isSalaryPaid(staff.id, m)) return false;
    final parts = m.split('-');
    if (parts.length != 2) return false;
    final yr = int.tryParse(parts[0]) ?? DateTime.now().year;
    final mo = int.tryParse(parts[1]) ?? DateTime.now().month;
    final dueDay = int.tryParse(staff.payDay) ?? 5;
    final now = clockNow ?? DateTime.now();
    final payMonthDate = DateTime(yr, mo, 1);
    final dueDate = DateTime(yr, mo, dueDay);
    return now.isAfter(dueDate) &&
        now.month >= payMonthDate.month &&
        now.year >= payMonthDate.year;
  }

  PayrollSummary getPayrollSummary([String? month]) {
    final m = month ?? _selectedMonth;
    final staffList = activeStaff;
    final salaried = staffList.where((s) => s.isMonthly).toList();
    final casuals = staffList.where((s) => s.isDaily).toList();

    final totalMonthlyPayroll =
        salaried.fold<double>(0, (s, x) => s + x.salary);
    final paidMonthlyStaff =
        salaried.where((s) => isSalaryPaid(s.id, m)).toList();
    final paidMonthlyAmount =
        paidMonthlyStaff.fold<double>(0, (s, x) => s + x.salary);

    final dailyPayments = _vault.salaryPayments
        .where((p) => p.month == m && p.isDaily)
        .toList();
    final dailyPaidTotal =
        dailyPayments.fold<double>(0, (s, p) => s + p.amount);

    return PayrollSummary(
      totalStaff: staffList.length,
      monthlyPayroll: totalMonthlyPayroll,
      paidCount: paidMonthlyStaff.length,
      paidAmount: paidMonthlyAmount,
      outstanding: totalMonthlyPayroll - paidMonthlyAmount,
      monthlyStaffCount: salaried.length,
      dailyStaffCount: casuals.length,
      dailyPaidTotal: dailyPaidTotal,
      dailyPaidCount: dailyPayments.length,
    );
  }

  Future<void> saveStaff({
    String? id,
    required String name,
    required String role,
    required double salary,
    required String phone,
    required String payDay,
    String payType = Staff.payTypeMonthly,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final normPayType = payType.trim().toLowerCase() == Staff.payTypeDaily
        ? Staff.payTypeDaily
        : Staff.payTypeMonthly;
    final list = List<Staff>.from(_vault.staff);
    final idx = id == null || id.isEmpty
        ? -1
        : list.indexWhere((x) => x.id == id);

    if (idx >= 0) {
      list[idx] = list[idx].copyWith(
        name: name.trim(),
        role: role.trim(),
        salary: salary,
        phone: phone.trim(),
        payDay: payDay.isEmpty ? '5' : payDay,
        payType: normPayType,
        updatedAt: nowIso,
      );
    } else {
      list.add(
        Staff(
          id: AppHelpers.genId(),
          name: name.trim(),
          role: role.trim(),
          salary: salary,
          phone: phone.trim(),
          payDay: payDay.isEmpty ? '5' : payDay,
          payType: normPayType,
          status: 'active',
          createdAt: nowIso,
          updatedAt: nowIso,
        ),
      );
    }
    await _vault.setStaff(list);
  }

  /// Records a daily casual labourer wage payout (supports 0.5, 1, 2+ days or custom KES)
  /// and automatically creates the linked `salaries` expense so P&L and cash flow stay accurate.
  Future<bool> recordDailyWagePayment({
    required String staffId,
    double daysWorked = 1.0,
    double? customAmount,
    String? datePaid,
    String notes = '',
    DateTime? now,
  }) async {
    final staff = _vault.staff.where((x) => x.id == staffId).firstOrNull;
    if (staff == null) return false;
    final effectiveDays = daysWorked <= 0 ? 1.0 : daysWorked;
    final amount =
        (customAmount != null && customAmount > 0)
            ? customAmount
            : (staff.salary * effectiveDays);
    if (amount <= 0) return false;

    final current = now ?? DateTime.now();
    final effectiveDate = (datePaid != null && datePaid.trim().length >= 10)
        ? datePaid.trim().substring(0, 10)
        : DateFormat('yyyy-MM-dd').format(current);
    final paymentMonth = effectiveDate.substring(0, 7);
    final createdAt = current.toUtc().toIso8601String();

    final payment = SalaryPayment(
      id: AppHelpers.genId(),
      staffId: staff.id,
      staffName: staff.name,
      month: paymentMonth,
      amount: amount,
      datePaid: effectiveDate,
      payType: Staff.payTypeDaily,
      daysWorked: effectiveDays,
      notes: notes.trim(),
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    await _vault.setSalaryPayments(
      [..._vault.salaryPayments, payment],
      sync: false,
    );

    final daysText = effectiveDays == 1.0
        ? '1 day'
        : (effectiveDays == 0.5
            ? 'Half day'
            : '${effectiveDays % 1 == 0 ? effectiveDays.toInt() : effectiveDays} days');
    final noteSuffix = notes.trim().isNotEmpty ? ' · ${notes.trim()}' : '';
    final linkedExpense = Expense(
      id: AppHelpers.genId(),
      type: 'expense',
      date: effectiveDate,
      desc: 'Casual Wage — ${staff.name} ($daysText)$noteSuffix',
      category: 'salaries',
      amount: amount,
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    await _vault.setExpenses([..._vault.expenses, linkedExpense]);
    return true;
  }

  /// Removes a specific daily or monthly salary payment and its matching linked expense.
  Future<bool> undoPaymentById(String paymentId) async {
    final payment =
        _vault.salaryPayments.where((p) => p.id == paymentId).firstOrNull;
    if (payment == null) return false;

    await _vault.markRecordDeleted('salaryPayments', payment.id, sync: false);
    await _vault.setSalaryPayments(
      _vault.salaryPayments.where((p) => p.id != payment.id).toList(),
      sync: false,
    );

    Expense? linkedMatch;
    for (final e in _vault.expenses) {
      if (e.category == 'salaries' &&
          e.desc.contains(payment.staffName) &&
          e.date == payment.datePaid &&
          e.amount == payment.amount) {
        linkedMatch = e;
        break;
      }
    }
    if (linkedMatch != null) {
      await _vault.markRecordDeleted('expenses', linkedMatch.id, sync: false);
      await _vault.setExpenses(
        _vault.expenses.where((e) => e.id != linkedMatch!.id).toList(),
        sync: false,
      );
    }
    return _vault.syncNow();
  }

  Future<bool> deleteStaff(String id) async {
    final target = _vault.staff.where((x) => x.id == id).firstOrNull;
    if (target != null) {
      final deleted = target.copyWith(
        deletedAt: DateTime.now().toUtc().toIso8601String(),
      );
      await _vault.setDeletedStaff(
        [..._vault.deletedStaff, deleted],
        sync: false,
      );
    }
    await _vault.setStaff(
      _vault.staff.where((x) => x.id != id).toList(),
      sync: false,
    );
    await _vault.markRecordDeleted('staff', id, sync: false);
    return _vault.syncNow();
  }

  Future<bool> markSalaryPaid(String staffId, {DateTime? now}) async {
    final month = _selectedMonth;
    final staff = _vault.staff.where((x) => x.id == staffId).firstOrNull;
    if (staff == null) return false;
    if (isSalaryPaid(staffId, month)) return false;

    final current = now ?? DateTime.now();
    final datePaid = DateFormat('yyyy-MM-dd').format(current);
    final createdAt = current.toUtc().toIso8601String();
    final payment = SalaryPayment(
      id: AppHelpers.genId(),
      staffId: staff.id,
      staffName: staff.name,
      month: month,
      amount: staff.salary,
      datePaid: datePaid,
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    await _vault.setSalaryPayments(
      [..._vault.salaryPayments, payment],
      sync: false,
    );

    final roleLabel = staff.role.trim().isEmpty ? 'Staff' : staff.role.trim();
    final linkedExpense = Expense(
      id: AppHelpers.genId(),
      type: 'expense',
      date: datePaid,
      desc: 'Salary — ${staff.name} ($roleLabel)',
      category: 'salaries',
      amount: staff.salary,
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    await _vault.setExpenses([..._vault.expenses, linkedExpense]);
    return true;
  }

  Future<bool> undoSalaryPayment(String staffId) async {
    final month = _selectedMonth;
    final payment = getSalaryPayment(staffId, month);
    if (payment == null) return false;

    await _vault.markRecordDeleted('salaryPayments', payment.id, sync: false);
    await _vault.setSalaryPayments(
      _vault.salaryPayments.where((p) => p.id != payment.id).toList(),
      sync: false,
    );

    bool matchesLinked(Expense e) {
      return e.category == 'salaries' &&
          e.desc.contains(payment.staffName) &&
          e.date == payment.datePaid &&
          e.amount == payment.amount;
    }

    for (final exp in _vault.expenses.where(matchesLinked)) {
      await _vault.markRecordDeleted('expenses', exp.id, sync: false);
    }
    await _vault.setExpenses(
      _vault.expenses.where((e) => !matchesLinked(e)).toList(),
      sync: false,
    );
    return _vault.syncNow();
  }

  // --- Recurring Expenses ---

  List<RecurringExpense> get recurringExpenses => _vault.recurringExpenses;

  bool isRecurringPaid(RecurringExpense r, [String? month]) {
    final m = month ?? _selectedMonth;
    return _vault.expenses.any(
      (e) =>
          e.category == r.category &&
          e.desc == r.desc &&
          e.date.startsWith(m),
    );
  }

  bool isRecurringOverdue(
    RecurringExpense r, [
    String? month,
    DateTime? clockNow,
  ]) {
    final m = month ?? _selectedMonth;
    if (isRecurringPaid(r, m)) return false;
    final parts = m.split('-');
    if (parts.length != 2) return false;
    final yr = int.tryParse(parts[0]) ?? DateTime.now().year;
    final mo = int.tryParse(parts[1]) ?? DateTime.now().month;
    final dueDay = int.tryParse(r.dueDay) ?? 1;
    final now = clockNow ?? DateTime.now();
    final dueDate = DateTime(yr, mo, dueDay);
    return now.isAfter(dueDate);
  }

  Future<void> saveRecurring({
    String? id,
    required String desc,
    required String category,
    required double amount,
    required String dueDay,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final list = List<RecurringExpense>.from(_vault.recurringExpenses);
    final idx = id == null || id.isEmpty
        ? -1
        : list.indexWhere((x) => x.id == id);

    if (idx >= 0) {
      list[idx] = list[idx].copyWith(
        desc: desc.trim(),
        category: category,
        amount: amount,
        dueDay: dueDay.isEmpty ? '1' : dueDay,
        updatedAt: nowIso,
      );
    } else {
      list.add(
        RecurringExpense(
          id: AppHelpers.genId(),
          desc: desc.trim(),
          category: category,
          amount: amount,
          dueDay: dueDay.isEmpty ? '1' : dueDay,
          createdAt: nowIso,
          updatedAt: nowIso,
        ),
      );
    }
    await _vault.setRecurringExpenses(list);
  }

  Future<bool> deleteRecurring(String id) async {
    await _vault.markRecordDeleted('recurringExpenses', id, sync: false);
    await _vault.setRecurringExpenses(
      _vault.recurringExpenses.where((x) => x.id != id).toList(),
      sync: false,
    );
    return _vault.syncNow();
  }

  Future<bool> payRecurring(String recurringId, {DateTime? now}) async {
    final r = _vault.recurringExpenses
        .where((x) => x.id == recurringId)
        .firstOrNull;
    if (r == null) return false;
    if (isRecurringPaid(r, _selectedMonth)) return false;

    final current = now ?? DateTime.now();
    final dateStr = DateFormat('yyyy-MM-dd').format(current);
    final nowIso = current.toUtc().toIso8601String();
    final expense = Expense(
      id: AppHelpers.genId(),
      type: 'expense',
      date: dateStr,
      desc: r.desc,
      category: r.category,
      amount: r.amount,
      createdAt: nowIso,
      updatedAt: nowIso,
    );
    await _vault.setExpenses([..._vault.expenses, expense]);
    return true;
  }

  // --- Personal Expenses ---

  List<Expense> get monthlyPersonalExpenses {
    return _vault.expenses
        .where(
          (e) =>
              personalCategories.contains(e.category) &&
              e.date.startsWith(_selectedMonth),
        )
        .toList()
        .reversed
        .toList();
  }

  double get monthlyPersonalTotal => monthlyPersonalExpenses.fold<double>(
        0,
        (s, e) => s + e.amount,
      );

  Future<void> addPersonalExpense({
    required String desc,
    required String category,
    required double amount,
    required String date,
  }) async {
    await addExpenseEntry(
      type: 'expense',
      date: date,
      desc: desc,
      category: category,
      amount: amount,
    );
  }

  // --- Debt-Financed Capital Facilities (Bank / SACCO / Credit Loans) ---

  List<CompanyLoan> get companyLoans => _vault.settings.companyLoans;

  double get totalMonthlyDebtService => companyLoans
      .where((l) => !l.isFullySettled)
      .fold<double>(0, (s, l) => s + l.monthlyInstallment);

  /// Computes trailing 3-month Operating Cash Flow divided by active monthly
  /// bank loan installments (`DSCR >= 1.5x` healthy, `< 1.15x` tight).
  double? get debtServiceCoverageRatio {
    final debtService = totalMonthlyDebtService;
    if (debtService <= 0) return null;
    final parts = _selectedMonth.split('-');
    final yr = int.tryParse(parts.firstOrNull ?? '') ?? DateTime.now().year;
    final mo = int.tryParse(parts.elementAtOrNull(1) ?? '') ?? DateTime.now().month;

    var totalSurplus = 0.0;
    var activeMonths = 0;
    for (var k = 0; k < 3; k++) {
      final d = DateTime(yr, mo - k, 1);
      final ym = DateFormat('yyyy-MM').format(d);
      final monthInvs = _vault.invoices
          .where((i) => !i.isDraft && i.date.startsWith(ym))
          .toList();
      final monthExps = _vault.expenses
          .where(
            (e) =>
                e.type == 'expense' &&
                e.category != 'loan_interest' &&
                e.date.startsWith(ym),
          )
          .toList();
      if (monthInvs.isEmpty && monthExps.isEmpty) continue;
      final gross = monthInvs.fold<double>(
        0,
        (s, i) => s + (i.totalSell - i.totalBuy),
      );
      final opEx = monthExps.fold<double>(0, (s, e) => s + e.amount);
      totalSurplus += (gross - opEx);
      activeMonths++;
    }
    if (activeMonths == 0) return null;
    final avgMonthlySurplus = totalSurplus / activeMonths;
    return avgMonthlySurplus / debtService;
  }

  /// Disburses a new Bank / Credit Facility into `Capital Input` (+Principal cash)
  /// while booking any upfront bank/excise fee as a Finance Expense and initializing
  /// the amortized liability ledger.
  Future<CompanyLoan> addBankCapitalFacility({
    required String lenderName,
    String facilityName = 'Working Capital Facility',
    required String disbursementDate,
    required double principal,
    double upfrontFees = 0,
    required CompanyLoanMode mode,
    double annualRatePct = 0,
    required int tenureMonths,
    double? monthlyInstallmentOverride,
    int debitDayOfMonth = 5,
    String accountLabel = 'Company Bank Account',
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final cleanLender = lenderName.trim().isEmpty ? 'Bank' : lenderName.trim();
    final cleanFacility = facilityName.trim().isEmpty
        ? 'Working Capital Facility'
        : facilityName.trim();
    final resolvedDate = disbursementDate.trim().isEmpty
        ? DateFormat('yyyy-MM-dd').format(DateTime.now())
        : disbursementDate.trim();
    final safeTenure = tenureMonths < 1 ? 1 : tenureMonths;

    final computedInstallment = (mode == CompanyLoanMode.fixedInstallment &&
            (monthlyInstallmentOverride ?? 0) > 0)
        ? monthlyInstallmentOverride!
        : CompanyLoan.computeMonthlyInstallment(
            principal: principal,
            annualRatePct: annualRatePct,
            tenureMonths: safeTenure,
            mode: mode,
          );

    final effectiveNominalRate = mode == CompanyLoanMode.fixedInstallment
        ? CompanyLoan.solveEffectiveAnnualRatePct(
            principal: principal,
            monthlyInstallment: computedInstallment,
            tenureMonths: safeTenure,
            upfrontFees: 0,
          )
        : annualRatePct;

    final loanId = 'loan_${AppHelpers.genId()}';
    final capExpId = AppHelpers.genId();
    final feeExpId = upfrontFees > 0 ? AppHelpers.genId() : null;

    final nextExpenses = List<Expense>.from(_vault.expenses)
      ..add(
        Expense(
          id: capExpId,
          refId: loanId,
          refType: 'company_loan_disbursement',
          type: 'capital',
          date: resolvedDate,
          desc: 'Bank Loan Capital — $cleanLender ($cleanFacility)',
          category: 'capital',
          amount: principal,
          createdAt: nowIso,
          updatedAt: nowIso,
        ),
      );

    if (upfrontFees > 0 && feeExpId != null) {
      nextExpenses.add(
        Expense(
          id: feeExpId,
          refId: loanId,
          refType: 'company_loan_fee',
          type: 'expense',
          date: resolvedDate,
          desc: 'Loan Arrangement & Excise Fee — $cleanLender',
          category: 'loan_interest',
          amount: upfrontFees,
          createdAt: nowIso,
          updatedAt: nowIso,
        ),
      );
    }

    final loan = CompanyLoan(
      id: loanId,
      lenderName: cleanLender,
      facilityName: cleanFacility,
      disbursementDate: resolvedDate,
      principal: principal,
      upfrontFees: upfrontFees < 0 ? 0 : upfrontFees,
      mode: mode,
      annualRatePct: effectiveNominalRate,
      tenureMonths: safeTenure,
      monthlyInstallment: computedInstallment,
      debitDayOfMonth: debitDayOfMonth.clamp(1, 28),
      accountLabel: accountLabel.trim().isEmpty
          ? 'Company Bank Account'
          : accountLabel.trim(),
      capitalExpenseId: capExpId,
      upfrontFeeExpenseId: feeExpId,
      payments: const [],
      createdAt: nowIso,
      updatedAt: nowIso,
    );

    await _vault.saveCompanyLoan(loan, sync: false);
    await _vault.setExpenses(nextExpenses);
    return loan;
  }

  /// Records a monthly or lump-sum installment on [loanId], automatically
  /// bifurcating the cash outflow into:
  /// 1. Balance-sheet Principal Reduction (`type: 'loan_principal'` — reduces cash & debt without distorting P&L Net Profit)
  /// 2. Deductible Finance Cost (`type: 'expense', category: 'loan_interest'` — reduces cash & P&L Net Profit)
  Future<CompanyLoanPayment?> recordCompanyLoanInstallment({
    required String loanId,
    required double amount,
    required String date,
    String notes = '',
  }) async {
    if (amount <= 0) return null;
    final loan = companyLoans.where((l) => l.id == loanId).firstOrNull;
    if (loan == null) return null;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final resolvedDate = date.trim().isEmpty
        ? DateFormat('yyyy-MM-dd').format(DateTime.now())
        : date.trim();
    final split = loan.splitPaymentAmount(amount);
    final paymentId = 'lpay_${AppHelpers.genId()}';

    final payment = CompanyLoanPayment(
      id: paymentId,
      date: resolvedDate,
      totalAmount: amount,
      principalComponent: split.principal,
      interestComponent: split.interest,
      notes: notes.trim(),
      createdAt: nowIso,
    );

    final updatedLoan = loan.copyWith(
      payments: [...loan.payments, payment],
      updatedAt: nowIso,
    );

    final nextExpenses = List<Expense>.from(_vault.expenses);
    if (split.principal > 0) {
      nextExpenses.add(
        Expense(
          id: AppHelpers.genId(),
          refId: paymentId,
          refType: 'company_loan_principal',
          type: 'loan_principal',
          date: resolvedDate,
          desc: 'Loan Principal — ${loan.lenderName} (${loan.facilityName})',
          category: 'loan_principal',
          amount: split.principal,
          createdAt: nowIso,
          updatedAt: nowIso,
        ),
      );
    }
    if (split.interest > 0) {
      nextExpenses.add(
        Expense(
          id: AppHelpers.genId(),
          refId: paymentId,
          refType: 'company_loan_interest',
          type: 'expense',
          date: resolvedDate,
          desc: 'Loan Interest — ${loan.lenderName} (${loan.facilityName})',
          category: 'loan_interest',
          amount: split.interest,
          createdAt: nowIso,
          updatedAt: nowIso,
        ),
      );
    }

    await _vault.saveCompanyLoan(updatedLoan, sync: false);
    await _vault.setExpenses(nextExpenses);
    return payment;
  }

  Future<bool> deleteCompanyLoanPayment(String loanId, String paymentId) async {
    final loan = companyLoans.where((l) => l.id == loanId).firstOrNull;
    if (loan == null) return false;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final updatedLoan = loan.copyWith(
      payments: loan.payments.where((p) => p.id != paymentId).toList(),
      updatedAt: nowIso,
    );

    var expenses = List<Expense>.from(_vault.expenses);
    expenses = await _deleteLinkedExpenseFromList(
      expenses,
      refId: paymentId,
      refType: 'company_loan_principal',
    );
    expenses = await _deleteLinkedExpenseFromList(
      expenses,
      refId: paymentId,
      refType: 'company_loan_interest',
    );

    await _vault.saveCompanyLoan(updatedLoan, sync: false);
    await _vault.setExpenses(expenses, sync: false);
    return _vault.syncNow();
  }

  Future<bool> deleteCompanyLoan(String loanId) async {
    final loan = _vault.settings.allCompanyLoansRaw
        .where((l) => l.id == loanId)
        .firstOrNull;
    var expenses = List<Expense>.from(_vault.expenses);
    if (loan != null) {
      expenses = await _deleteLinkedExpenseFromList(
        expenses,
        refId: loan.id,
        refType: 'company_loan_disbursement',
      );
      expenses = await _deleteLinkedExpenseFromList(
        expenses,
        refId: loan.id,
        refType: 'company_loan_fee',
      );
      for (final p in loan.payments) {
        expenses = await _deleteLinkedExpenseFromList(
          expenses,
          refId: p.id,
          refType: 'company_loan_principal',
        );
        expenses = await _deleteLinkedExpenseFromList(
          expenses,
          refId: p.id,
          refType: 'company_loan_interest',
        );
      }
    }
    await _vault.deleteCompanyLoanRecord(loanId, sync: false);
    await _vault.setExpenses(expenses, sync: false);
    return _vault.syncNow();
  }

  // --- Boss's Account (Borrowings & Linked Expenses) ---

  List<Borrowing> get loans => _vault.borrowings
      .where((b) => b.type != 'repay')
      .toList()
      .reversed
      .toList();

  BorrowingsSummary get borrowingsSummary {
    var totalBorrowed = 0.0;
    var totalRepaid = 0.0;
    for (final loan in loans) {
      totalBorrowed += loan.amount;
      totalRepaid += loan.totalRepaid;
    }
    return BorrowingsSummary(
      totalBorrowed: totalBorrowed,
      totalRepaid: totalRepaid,
      outstandingBalance: totalBorrowed - totalRepaid,
    );
  }

  Future<void> saveBorrowing({
    String? id,
    required String date,
    required String desc,
    required double amount,
  }) async {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final resolvedDate =
        date.isEmpty ? DateFormat('yyyy-MM-dd').format(DateTime.now()) : date;
    final list = List<Borrowing>.from(_vault.borrowings);
    final idx = id == null || id.isEmpty
        ? -1
        : list.indexWhere((x) => x.id == id);

    var expenses = List<Expense>.from(_vault.expenses);
    if (idx >= 0) {
      final updated = list[idx].copyWith(
        date: resolvedDate,
        desc: desc.trim(),
        amount: amount,
        updatedAt: nowIso,
      );
      list[idx] = updated;
      expenses = _updateLinkedExpenseInList(
        expenses,
        refId: updated.id,
        refType: 'boss_loan',
        amount: amount,
        date: resolvedDate,
        desc: 'Boss Loan: ${desc.trim()}',
        updatedAt: nowIso,
      );
    } else {
      final item = Borrowing(
        id: AppHelpers.genId(),
        date: resolvedDate,
        desc: desc.trim(),
        amount: amount,
        repayments: const [],
        createdAt: nowIso,
        updatedAt: nowIso,
      );
      list.add(item);
      expenses.add(
        Expense(
          id: AppHelpers.genId(),
          refId: item.id,
          refType: 'boss_loan',
          type: 'expense',
          date: resolvedDate,
          desc: 'Boss Loan: ${desc.trim()}',
          category: 'personal',
          amount: amount,
          createdAt: nowIso,
          updatedAt: nowIso,
        ),
      );
    }

    await _vault.setBorrowings(list, sync: false);
    await _vault.setExpenses(expenses);
  }

  Future<bool> deleteBorrowing(String id) async {
    final loan = _vault.borrowings.where((x) => x.id == id).firstOrNull;
    var expenses = List<Expense>.from(_vault.expenses);
    if (loan != null) {
      expenses = await _deleteLinkedExpenseFromList(
        expenses,
        refId: loan.id,
        refType: 'boss_loan',
      );
      for (final repay in loan.repayments) {
        expenses = await _deleteLinkedExpenseFromList(
          expenses,
          refId: repay.id,
          refType: 'boss_repay',
        );
      }
    }
    await _vault.markRecordDeleted('borrowings', id, sync: false);
    await _vault.setBorrowings(
      _vault.borrowings.where((x) => x.id != id).toList(),
      sync: false,
    );
    await _vault.setExpenses(expenses, sync: false);
    return _vault.syncNow();
  }

  Future<void> saveRepayment({
    required String loanId,
    required String date,
    required double amount,
    required String desc,
  }) async {
    final list = List<Borrowing>.from(_vault.borrowings);
    final idx = list.indexWhere((x) => x.id == loanId);
    if (idx < 0) return;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final resolvedDate =
        date.isEmpty ? DateFormat('yyyy-MM-dd').format(DateTime.now()) : date;
    final repayId = AppHelpers.genId();
    final repayment = Repayment(
      id: repayId,
      date: resolvedDate,
      amount: amount,
      desc: desc.trim(),
    );
    final loan = list[idx];
    list[idx] = loan.copyWith(
      repayments: [...loan.repayments, repayment],
      updatedAt: nowIso,
    );

    final linkedExpense = Expense(
      id: AppHelpers.genId(),
      refId: repayId,
      refType: 'boss_repay',
      type: 'capital',
      date: resolvedDate,
      desc: 'Boss Repayment',
      category: 'capital',
      amount: amount,
      createdAt: nowIso,
      updatedAt: nowIso,
    );

    await _vault.setBorrowings(list, sync: false);
    await _vault.setExpenses([..._vault.expenses, linkedExpense]);
  }

  Future<bool> deleteRepayment(String loanId, String repayId) async {
    final list = List<Borrowing>.from(_vault.borrowings);
    final idx = list.indexWhere((x) => x.id == loanId);
    if (idx < 0) return false;

    final loan = list[idx];
    list[idx] = loan.copyWith(
      repayments: loan.repayments.where((r) => r.id != repayId).toList(),
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );

    final expenses = await _deleteLinkedExpenseFromList(
      List<Expense>.from(_vault.expenses),
      refId: repayId,
      refType: 'boss_repay',
    );

    await _vault.setBorrowings(list, sync: false);
    await _vault.setExpenses(expenses, sync: false);
    return _vault.syncNow();
  }

  List<Expense> _updateLinkedExpenseInList(
    List<Expense> list, {
    required String refId,
    required String refType,
    required double amount,
    required String date,
    required String desc,
    required String updatedAt,
  }) {
    final idx = list.indexWhere(
      (e) => e.refId == refId && e.refType == refType,
    );
    if (idx >= 0) {
      list[idx] = list[idx].copyWith(
        amount: amount,
        date: date,
        desc: refType == 'boss_loan' ? desc : list[idx].desc,
        updatedAt: updatedAt,
      );
    }
    return list;
  }

  Future<List<Expense>> _deleteLinkedExpenseFromList(
    List<Expense> list, {
    required String refId,
    required String refType,
  }) async {
    final matching = list
        .where((e) => e.refId == refId && e.refType == refType)
        .toList();
    for (final exp in matching) {
      await _vault.markRecordDeleted('expenses', exp.id, sync: false);
    }
    return list
        .where((e) => !(e.refId == refId && e.refType == refType))
        .toList();
  }
}
