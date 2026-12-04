import 'package:flutter_test/flutter_test.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/data/services/local_storage_service.dart';
import 'package:town_treasure_groceries/data/services/supabase_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/features/invoices/invoices_view_model.dart';
import 'package:town_treasure_groceries/ui/features/reports/reports_view_model.dart';

class _MemStorage extends LocalStorageService {
  final Map<String, String> _kv = {};

  @override
  Future<void> init() async {}

  @override
  Future<String?> getRaw(String key) async => _kv[key];

  @override
  Future<void> setRaw(String key, String value) async => _kv[key] = value;

  @override
  Future<Map<String, dynamic>?> getE2eKey() async => null;
}

class _NoopGateway implements SupabaseGateway {
  @override
  Future<AuthUserInfo?> getCurrentUser() async => null;

  @override
  Future<String?> getAccessToken() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Partial Invoice Payments', () {
    test('tracks instalments, updates status pending -> partial -> paid, and reflects exact balance in Statements', () async {
      final vault = VaultRepository(
        cryptoService: CryptoService(),
        localStorage: _MemStorage(),
        supabase: _NoopGateway(),
      );

      const hotel = Restaurant(
        id: 'rest-1',
        name: 'Villa Rosa Kempinski',
        kraPin: 'P051123456Z',
        etimsCadence: EtimsCadence.weekly,
      );
      await vault.setRestaurants([hotel], sync: false);
      await vault.setInvoices([
        const Invoice(
          id: 'inv-1',
          number: 'TTG-9001',
          restaurantId: 'rest-1',
          restaurantName: 'Villa Rosa Kempinski',
          date: '2026-12-03',
          totalSell: 85000,
          totalBuy: 60000,
          profit: 25000,
          status: 'pending',
        ),
      ], sync: false);

      final vm = InvoicesViewModel(vault: vault);

      // 1. Record first partial payment of KES 50,000 via M-Pesa
      final r1 = await vm.recordPartialPayment(
        invoiceId: 'inv-1',
        amount: 50000,
        date: '2026-12-04',
        method: 'M-Pesa',
        reference: 'SK42XYZ99',
      );
      expect(r1.ok, isTrue);

      var inv = vault.invoices.first;
      expect(inv.status, 'partial');
      expect(inv.isPartiallyPaid, isTrue);
      expect(inv.isPaid, isFalse);
      expect(inv.effectivePaidAmount, 50000);
      expect(inv.balanceDue, 35000);
      expect(inv.payments.length, 1);

      // Statement reflects KES 50,000 paid and KES 35,000 closing balance
      final reportsVm = ReportsViewModel(vault: vault);
      final stmt = reportsVm.buildStatement(hotel, '2026-12');
      expect(stmt.monthInvoicedTotal, 85000);
      expect(stmt.monthPaidTotal, 50000);
      expect(stmt.closingBalance, 35000);
      expect(stmt.transactions.any((t) => t.desc.contains('SK42XYZ99')), isTrue);

      // 2. Record final balance of KES 35,000 -> auto-marks Paid
      final r2 = await vm.recordPartialPayment(
        invoiceId: 'inv-1',
        amount: 35000,
        date: '2026-12-05',
        method: 'Bank / EFT',
      );
      expect(r2.ok, isTrue);
      inv = vault.invoices.first;
      expect(inv.status, 'paid');
      expect(inv.isPaid, isTrue);
      expect(inv.isPartiallyPaid, isFalse);
      expect(inv.balanceDue, 0);
      expect(inv.payments.length, 2);

      // 3. Undo final payment reverts cleanly back to partial with KES 35,000 balance
      final lastPaymentId = inv.payments.last.id;
      await vm.undoPartialPayment(invoiceId: 'inv-1', paymentId: lastPaymentId);
      inv = vault.invoices.first;
      expect(inv.status, 'partial');
      expect(inv.isPartiallyPaid, isTrue);
      expect(inv.balanceDue, 35000);

      // JSON round-trip preserves partial payments cleanly
      final roundTrip = Invoice.fromJson(inv.toJson());
      expect(roundTrip.effectivePaidAmount, 50000);
      expect(roundTrip.balanceDue, 35000);
      expect(roundTrip.payments.length, 1);
    });
  });

  group('Weekly eTIMS Cadence & Consolidated Credit Notes', () {
    test('parses weekly cadence, computes week buckets W1..W5, and persists Credit Note fields', () {
      expect(EtimsCadence.fromCode('weekly'), EtimsCadence.weekly);
      expect(MonthlyClientEtims.weekBucketForDate('2026-12-03').code, 'W1');
      expect(MonthlyClientEtims.weekBucketForDate('2026-12-10').code, 'W2');
      expect(MonthlyClientEtims.weekBucketForDate('2026-12-18').code, 'W3');
      expect(MonthlyClientEtims.weekBucketForDate('2026-12-25').code, 'W4');
      expect(MonthlyClientEtims.weekBucketForDate('2026-12-30').code, 'W5');

      const hotel = Restaurant(
        id: 'rest-wk',
        name: 'Ibis Styles',
        etimsCadence: EtimsCadence.weekly,
      );
      final weeklyId = MonthlyClientEtims.buildId('2026-12', hotel, null, 'W1');
      expect(weeklyId, '2026-12-W1_rest-wk');

      final rec = MonthlyClientEtims(
        id: weeklyId,
        month: '2026-12',
        restaurantId: 'rest-wk',
        restaurantName: 'Ibis Styles',
        periodType: 'weekly',
        periodLabel: 'Week 1 (01–07) Dec 2026',
        cuInvoiceNumber: 'KRACU0400001379/21',
        qrCodeUrl: 'https://etims-sbx.kra.go.ke/common/link/etims/receipt/indexEtimsInvoiceData?Data=TEST',
        invcNo: 21,
        totalAmount: 120000,
        creditNoteCuNo: 'KRACU0400001379/22',
        creditNoteQrUrl: 'https://etims-sbx.kra.go.ke/common/link/etims/receipt/indexEtimsInvoiceData?Data=CNTEST',
        creditNoteAt: '2026-12-04T09:00:00Z',
      );

      final roundTrip = MonthlyClientEtims.fromJson(rec.toJson());
      expect(roundTrip.isWeekly, isTrue);
      expect(roundTrip.isFiscalized, isTrue);
      expect(roundTrip.hasCreditNote, isTrue);
      expect(roundTrip.creditNoteCuNo, 'KRACU0400001379/22');

      final settings = const VaultSettings().withMonthlyEtims([roundTrip]);
      final found = settings.findConsolidatedEtimsForMonth('2026-12', hotel);
      expect(found.length, 1);
      expect(found.first.id, weeklyId);
    });
  });
}
