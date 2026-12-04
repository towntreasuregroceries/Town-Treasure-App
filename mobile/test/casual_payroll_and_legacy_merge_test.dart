import 'package:flutter_test/flutter_test.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/data/services/local_storage_service.dart';
import 'package:town_treasure_groceries/data/services/supabase_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/features/expenses/expenses_view_model.dart';

class _MemStorage extends LocalStorageService {
  final Map<String, String> _kv = {};
  Map<String, dynamic>? _key;

  @override
  Future<void> init() async {}

  @override
  Future<String?> getRaw(String key) async => _kv[key];

  @override
  Future<void> setRaw(String key, String value) async => _kv[key] = value;

  @override
  Future<Map<String, dynamic>?> getE2eKey() async => _key;

  @override
  Future<void> setE2eKey(Map<String, dynamic> jwk) async => _key = jwk;
}

class _FakeGateway implements SupabaseGateway {
  _FakeGateway({this.remoteRow});

  RemoteVaultRow? remoteRow;
  int savedCount = 0;

  @override
  Future<AuthUserInfo?> getCurrentUser() async =>
      const AuthUserInfo(id: 'user-1', email: 'vero@example.com');

  @override
  Future<String?> getAccessToken() async => 'tok';

  @override
  Future<RemoteVaultRow?> readVaultRow(String userId) async => remoteRow;

  @override
  Future<int?> readVaultRevision(String userId) async => remoteRow?.revision;

  @override
  Future<String?> readVaultDataOnly(String userId) async => remoteRow?.data;

  @override
  Future<CasSaveResult> saveEncryptedVaultCas({
    required String userId,
    required int expectedRevision,
    required String encryptedData,
  }) async {
    savedCount++;
    final nextRev = expectedRevision + 1;
    remoteRow = RemoteVaultRow(data: encryptedData, revision: nextRev);
    return CasSaveResult(saved: true, revision: nextRev);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Casual / Daily Labourer Payroll', () {
    test('separates monthly salaried staff from daily casual labourers and logs linked expenses', () async {
      final storage = _MemStorage();
      final crypto = CryptoService();
      final gw = _FakeGateway();
      final vault = VaultRepository(
        cryptoService: crypto,
        localStorage: storage,
        supabase: gw,
      );
      final vm = ExpensesViewModel(vault: vault);
      vm.setSelectedMonth('2026-12');

      await vm.saveStaff(
        name: 'John Logistics',
        role: 'Store Logistics Manager',
        salary: 35000,
        phone: '0700111222',
        payDay: '5',
        payType: Staff.payTypeMonthly,
      );
      await vm.saveStaff(
        name: 'Peter Otieno',
        role: 'Casual Loader',
        salary: 800,
        phone: '0700333444',
        payDay: '5',
        payType: Staff.payTypeDaily,
      );

      expect(vm.monthlyStaff.length, 1);
      expect(vm.dailyStaff.length, 1);
      final casual = vm.dailyStaff.first;
      expect(casual.isDaily, isTrue);
      expect(vm.isSalaryOverdue(casual, '2026-12'), isFalse);

      // Pay 1 day (800) + half day (400)
      await vm.recordDailyWagePayment(
        staffId: casual.id,
        daysWorked: 1.0,
        datePaid: '2026-12-03',
        notes: 'Morning sorting & loading',
      );
      await vm.recordDailyWagePayment(
        staffId: casual.id,
        daysWorked: 0.5,
        datePaid: '2026-12-02',
        notes: 'Half day market run',
      );

      expect(vm.getStaffPaidTotalForMonth(casual.id, '2026-12'), 1200);
      expect(vm.getStaffDaysWorkedForMonth(casual.id, '2026-12'), 1.5);
      expect(
        vm.isPaidToday(casual.id, now: DateTime(2026, 12, 3)),
        isTrue,
      );

      final summary = vm.getPayrollSummary('2026-12');
      expect(summary.monthlyPayroll, 35000);
      expect(summary.dailyPaidTotal, 1200);
      expect(summary.outstanding, 35000); // casuals never inflate monthly outstanding
      expect(vault.expenses.where((e) => e.category == 'salaries').length, 2);

      // Undo one daily payout removes both payment & linked expense
      final firstPayment = vm.getStaffPaymentsForMonth(casual.id, '2026-12').first;
      await vm.undoPaymentById(firstPayment.id);
      expect(vm.getStaffPaidTotalForMonth(casual.id, '2026-12'), 400);
      expect(vault.expenses.where((e) => e.category == 'salaries').length, 1);

      // Variable-rate casual worker (salary == 0) paid different amounts on different days
      await vm.saveStaff(
        name: 'Mary Wanjiku',
        role: 'Casual Sorter',
        salary: 0,
        phone: '',
        payDay: '5',
        payType: Staff.payTypeDaily,
      );
      final varWorker = vm.dailyStaff.firstWhere((w) => w.name == 'Mary Wanjiku');
      expect(varWorker.salary, 0);
      await vm.recordDailyWagePayment(
        staffId: varWorker.id,
        daysWorked: 1.0,
        customAmount: 700,
        datePaid: '2026-12-03',
        notes: 'Light sorting day',
      );
      await vm.recordDailyWagePayment(
        staffId: varWorker.id,
        daysWorked: 1.0,
        customAmount: 1200,
        datePaid: '2026-12-04',
        notes: 'Heavy lorry offload',
      );
      expect(vm.getStaffPaidTotalForMonth(varWorker.id, '2026-12'), 1900);
    });
  });

  group('Legacy Web App Sync & Merge', () {
    test('detects missing October invoices, skips OCR-rescanned duplicates, and merges safely', () async {
      final storage = _MemStorage();
      final crypto = CryptoService();
      final key = await crypto.deriveKey('TestPass123!', 'user-1');
      await storage.setE2eKey(key);

      final cfGw = _FakeGateway();
      final vault = VaultRepository(
        cryptoService: crypto,
        localStorage: storage,
        supabase: cfGw,
      );

      // Android already has 1 OCR-rescanned October invoice (same date/client/total, different ID)
      await vault.setInvoices([
        const Invoice(
          id: 'android_ocr_1',
          number: 'TTG-OCR-1',
          date: '2026-10-14',
          restaurantId: 'r1',
          restaurantName: 'Villa Rosa Kempinski',
          totalSell: 42000,
          totalBuy: 30000,
          status: 'paid',
        ),
      ], sync: false);

      // Legacy Web App (Supabase) has the original + 1 truly missing October invoice
      final legacyVault = const VaultData(
        invoices: [
          Invoice(
            id: 'web_old_1',
            number: 'TTG-WEB-1',
            date: '2026-10-14',
            restaurantId: 'r1',
            restaurantName: 'Villa Rosa Kempinski',
            totalSell: 42000,
            totalBuy: 30000,
            status: 'paid',
          ),
          Invoice(
            id: 'web_missing_oct',
            number: 'TTG-WEB-2',
            date: '2026-10-19',
            restaurantId: 'r2',
            restaurantName: 'Safari Park Hotel',
            totalSell: 28500,
            totalBuy: 20000,
            status: 'pending',
          ),
        ],
      );
      final encryptedLegacy = await crypto.encrypt(legacyVault.toJson(), key);
      final legacyGw = _FakeGateway(
        remoteRow: RemoteVaultRow(data: encryptedLegacy, revision: 1267),
      );

      final preview = await vault.inspectAndMergeLegacyWebVault(
        applyMerge: false,
        legacyGateway: legacyGw,
      );
      expect(preview.legacyFound, isTrue);
      expect(preview.missingInvoices.length, 1);
      expect(preview.missingInvoices.first.id, 'web_missing_oct');
      expect(preview.missingInvoicesByMonth['2026-10'], 1);
      expect(vault.invoices.length, 1); // dry-run did not mutate

      final merged = await vault.inspectAndMergeLegacyWebVault(
        applyMerge: true,
        legacyGateway: legacyGw,
      );
      expect(merged.merged, isTrue);
      expect(vault.invoices.length, 2);
      expect(vault.invoices.any((i) => i.id == 'web_missing_oct'), isTrue);
    });
  });
}
