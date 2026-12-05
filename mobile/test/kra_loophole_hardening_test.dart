import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/data/services/kra_oscu_service.dart';
import 'package:town_treasure_groceries/data/services/local_storage_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/core/latest_update_notes.dart';
import 'package:town_treasure_groceries/ui/features/invoices/invoices_list_screen.dart';
import 'package:town_treasure_groceries/ui/features/invoices/invoices_view_model.dart';
import 'package:town_treasure_groceries/ui/features/kra/kra_tax_center_screen.dart';

import 'test_fakes.dart';

class _InMemoryLocalStorageService extends LocalStorageService {
  _InMemoryLocalStorageService() : super(secureStore: InMemorySecureKeyStore());

  final Map<String, String> _kv = {};

  @override
  Future<void> init() async {}

  @override
  Future<String?> getRaw(String key) async => _kv[key];

  @override
  Future<void> setRaw(String key, String value) async {
    _kv[key] = value;
  }

  @override
  Future<void> deleteKey(String key) async {
    _kv.remove(key);
  }

  @override
  Future<void> close() async {}
}

class _CapturingOscuService extends KraOscuService {
  _CapturingOscuService() : super(supabase: FakeSupabaseGateway());

  String? lastCreditNoteReason;
  int salesCalls = 0;

  @override
  Future<OscuFiscalResult> submitSalesInvoice({
    required Invoice invoice,
    required KraCompanyProfile profile,
    Restaurant? buyer,
  }) async {
    salesCalls++;
    return const OscuFiscalResult(
      cuInvoiceNumber: 'KRA-LIVE-0042',
      receiptSignature: 'ABCD1234EFGH5678',
      internalData: 'INTR-42',
      qrCodeUrl:
          'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsInvoiceData?Data=P052406510R00ABCD1234EFGH5678',
      sdcDateTime: '20261204160000',
      invcNo: 42,
    );
  }

  @override
  Future<OscuFiscalResult> submitCreditNote({
    required Invoice originalInvoice,
    required KraCompanyProfile profile,
    Restaurant? buyer,
    String refundReasonCode = '01',
  }) async {
    lastCreditNoteReason = refundReasonCode;
    return const OscuFiscalResult(
      cuInvoiceNumber: 'KRA-CN-0043',
      receiptSignature: 'CN99887766554433',
      internalData: 'INTR-CN-43',
      qrCodeUrl:
          'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsInvoiceData?Data=P052406510R00CN99887766554433',
      sdcDateTime: '20261204160500',
      invcNo: 43,
    );
  }
}

VaultRepository _buildTestVault() {
  final storage = _InMemoryLocalStorageService();
  final supabase = FakeSupabaseGateway();
  return VaultRepository(
    cryptoService: CryptoService(),
    localStorage: storage,
    supabase: supabase,
    syncDebounceDuration: const Duration(milliseconds: 10),
  );
}

void main() {
  const nonVatProfile = KraCompanyProfile(
    sellerKraPin: 'P052406510R',
    vatRegistered: false,
    cuSerialNumber: 'TTG-OSCU-001',
    etimsBranchId: '00',
    oscuSandbox: true,
  );

  const buyer = Restaurant(
    id: 'r1',
    name: 'Villa Rosa Kempinski',
    kraPin: 'P051111111Z',
  );

  group('KRA Loophole #4: Non-VAT Tax Code D & Empty-Items Reconciliation', () {
    test('Non-VAT seller never divides stale standard16 items by 1.16', () {
      const inv = Invoice(
        id: 'inv_nonvat_1',
        number: 'TTG-4001',
        restaurantId: 'r1',
        restaurantName: 'Villa Rosa Kempinski',
        date: '2026-12-04',
        items: [
          InvoiceLineItem(
            desc: 'Cooking Oil 20L',
            qty: 1,
            unit: 'ltr',
            buyPrice: 3000,
            sellPrice: 4640,
            total: 4640,
            taxRate: 'standard16', // Stale legacy VAT tag!
          ),
          InvoiceLineItem(
            desc: 'Fresh Tomatoes',
            qty: 10,
            unit: 'kg',
            buyPrice: 100,
            sellPrice: 150,
            total: 1500,
            taxRate: 'exempt',
          ),
        ],
        totalSell: 6140,
      );

      final summary = KraTaxCalculator.computeInvoiceTaxSummary(
        inv,
        profile: nonVatProfile,
      );
      expect(summary.exemptTotal, 6140.0);
      expect(summary.taxableNetTotal, 0.0);
      expect(summary.outputVatTotal, 0.0);
      expect(summary.grandTotalWithVat, 6140.0);

      final payload = KraTaxCalculator.buildOscuSalesPayload(
        invoice: inv,
        profile: nonVatProfile,
        buyer: buyer,
        sequentialInvcNo: 10,
      );
      expect(payload['taxblAmtD'], 6140.0);
      expect(payload['taxblAmtA'], 0);
      expect(payload['taxblAmtB'], 0);
      expect(payload['totTaxblAmt'], 6140.0);
      expect(payload['totTaxAmt'], 0.0);
      expect(payload['totAmt'], 6140.0);

      final items = payload['itemList'] as List<Map<String, dynamic>>;
      expect(items.length, 2);
      expect(items[0]['taxTyCd'], 'D');
      expect(items[0]['totAmt'], 4640.0);
      expect(items[0]['taxAmt'], 0.0);
      expect(items[1]['taxTyCd'], 'D');
      expect(items[1]['totAmt'], 1500.0);
    });

    test('Empty items invoice with positive totalSell produces valid fallback KRA line', () {
      const inv = Invoice(
        id: 'inv_ocr_only',
        number: 'TTG-4002',
        restaurantId: 'r1',
        restaurantName: 'Villa Rosa Kempinski',
        date: '2026-12-04',
        items: [],
        totalSell: 8500,
      );

      final summary = KraTaxCalculator.computeInvoiceTaxSummary(
        inv,
        profile: nonVatProfile,
      );
      expect(summary.grandTotalWithVat, 8500.0);

      final payload = KraTaxCalculator.buildOscuSalesPayload(
        invoice: inv,
        profile: nonVatProfile,
        buyer: buyer,
        sequentialInvcNo: 11,
      );
      final items = payload['itemList'] as List<Map<String, dynamic>>;
      expect(payload['totItemCnt'], 1);
      expect(items.length, 1);
      expect(items.first['taxTyCd'], 'D');
      expect(items.first['totAmt'], 8500.0);
      expect(payload['totAmt'], 8500.0);
      expect(payload['taxblAmtD'], 8500.0);
    });
  });

  group('KRA Loophole #3: Monthly Report Excludes Credit-Noted Invoices', () {
    test('excludes reversed daily and consolidated monthly eTIMS from active sales totals', () {
      const activeInv = Invoice(
        id: 'i1',
        number: 'TTG-5001',
        restaurantId: 'r1',
        restaurantName: 'Villa Rosa Kempinski',
        date: '2026-12-02',
        items: [
          InvoiceLineItem(desc: 'Spinach', qty: 10, buyPrice: 50, sellPrice: 100, total: 1000),
        ],
        totalSell: 1000,
      );
      const reversedDailyInv = Invoice(
        id: 'i2',
        number: 'TTG-5002',
        restaurantId: 'r1',
        restaurantName: 'Villa Rosa Kempinski',
        date: '2026-12-03',
        items: [
          InvoiceLineItem(desc: 'Avocados', qty: 10, buyPrice: 100, sellPrice: 200, total: 2000),
        ],
        totalSell: 2000,
        cuInvoiceNumber: 'KRA-001',
        etimsCreditNoteCuNo: 'KRA-CN-001',
      );
      const monthlyCoveredInv = Invoice(
        id: 'i3',
        number: 'TTG-5003',
        restaurantId: 'r2',
        restaurantName: 'Fairmont Hotel',
        date: '2026-12-04',
        items: [
          InvoiceLineItem(desc: 'Potatoes', qty: 50, buyPrice: 60, sellPrice: 100, total: 5000),
        ],
        totalSell: 5000,
      );
      const reversedMonthlyRec = MonthlyClientEtims(
        id: '2026-12:r2',
        month: '2026-12',
        restaurantId: 'r2',
        restaurantName: 'Fairmont Hotel',
        cuInvoiceNumber: 'KRA-M-01',
        qrCodeUrl: 'https://etims.kra.go.ke/qr',
        totalAmount: 5000,
        exemptAmount: 5000,
        invoiceIds: ['i3'],
        creditNoteCuNo: 'KRA-M-CN-01',
      );

      final monthly = KraTaxCalculator.computeMonthlySummary(
        monthYm: '2026-12',
        invoices: const [activeInv, reversedDailyInv, monthlyCoveredInv],
        expenses: const <Expense>[],
        restaurants: const [buyer],
        profile: nonVatProfile,
        monthlyEtimsRecords: const [reversedMonthlyRec],
      );

      expect(monthly.invoiceCount, 1);
      expect(monthly.exemptSalesTotal, 1000.0);
      expect(monthly.creditNoteCount, 2);
      expect(monthly.creditNoteTotal, 7000.0);
    });
  });

  group('KRA Loophole #6: Credit Note Reason Code Forwarding', () {
    test('forwards valid rfdRsnCd and falls back safely on unknown code', () {
      const inv = Invoice(
        id: 'i_cn',
        number: 'TTG-6001',
        restaurantId: 'r1',
        restaurantName: 'Villa Rosa Kempinski',
        date: '2026-12-04',
        items: [
          InvoiceLineItem(desc: 'Mangoes', qty: 5, buyPrice: 100, sellPrice: 200, total: 1000),
        ],
        totalSell: 1000,
        etimsInvcNo: 9,
      );

      final damaged = KraTaxCalculator.buildOscuSalesPayload(
        invoice: inv,
        profile: nonVatProfile,
        buyer: buyer,
        isCreditNote: true,
        originalInvcNo: 9,
        refundReasonCode: '03',
      );
      expect(damaged['rcptTyCd'], 'R');
      expect(damaged['rfdRsnCd'], '03');

      final fallback = KraTaxCalculator.buildOscuSalesPayload(
        invoice: inv,
        profile: nonVatProfile,
        buyer: buyer,
        isCreditNote: true,
        originalInvcNo: 9,
        refundReasonCode: '99',
      );
      expect(fallback['rfdRsnCd'], '01');
    });
  });

  group('Widget Safeguards: Auto-Save, Read-Only Signed Fields, Reason Picker & List Locks', () {
    testWidgets(
      'OSCU signing auto-saves immediately and locks CU/Signature/QR fields',
      (tester) async {
        final vault = _buildTestVault();
        addTearDown(vault.dispose);
        await vault.setSettings(
          vault.settings.withKraProfile(nonVatProfile),
          sync: false,
        );
        await vault.setRestaurants(const [buyer], sync: false);
        await vault.setInvoices(const [
          Invoice(
            id: 'inv_auto',
            number: 'TTG-7001',
            restaurantId: 'r1',
            restaurantName: 'Villa Rosa Kempinski',
            date: '2026-12-04',
            items: [
              InvoiceLineItem(desc: 'Carrots', qty: 10, buyPrice: 50, sellPrice: 100, total: 1000),
            ],
            totalSell: 1000,
          ),
        ], sync: false);
        final oscu = _CapturingOscuService();

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      KraTaxCenterScreen.showInvoiceEtimsSheet(
                        ctx,
                        vault: vault,
                        oscuService: oscu,
                        invoice: vault.invoices.first,
                      );
                    },
                    child: const Text('Open Sheet'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Sheet'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('btn_issue_oscu')));
        await tester.tap(find.byKey(const Key('btn_issue_oscu')));
        await tester.pumpAndSettle();

        // Loophole #1: Already auto-saved to Vault BEFORE tapping Save!
        expect(oscu.salesCalls, 1);
        expect(vault.invoices.first.cuInvoiceNumber, 'KRA-LIVE-0042');
        expect(vault.invoices.first.etimsInvcNo, 42);
        expect(vault.invoices.first.isFiscalized, isTrue);

        // Loophole #5: Signed fields are now readOnly!
        final cuField = tester.widget<TextField>(
          find.byKey(const Key('field_etims_cu_number')),
        );
        final signField = tester.widget<TextField>(
          find.byKey(const Key('field_etims_rcpt_sign')),
        );
        final qrField = tester.widget<TextField>(
          find.byKey(const Key('field_etims_qr_url')),
        );
        expect(cuField.readOnly, isTrue);
        expect(signField.readOnly, isTrue);
        expect(qrField.readOnly, isTrue);
      },
    );

    testWidgets(
      'Credit Note dialog lets user choose KRA Reason Code (e.g. 03 Damaged Goods) and forwards it',
      (tester) async {
        final vault = _buildTestVault();
        addTearDown(vault.dispose);
        await vault.setSettings(
          vault.settings.withKraProfile(nonVatProfile),
          sync: false,
        );
        await vault.setRestaurants(const [buyer], sync: false);
        await vault.setInvoices(const [
          Invoice(
            id: 'inv_cn_ui',
            number: 'TTG-7002',
            restaurantId: 'r1',
            restaurantName: 'Villa Rosa Kempinski',
            date: '2026-12-04',
            items: [
              InvoiceLineItem(desc: 'Tomatoes', qty: 10, buyPrice: 50, sellPrice: 100, total: 1000),
            ],
            totalSell: 1000,
            cuInvoiceNumber: 'KRA-LIVE-0042',
            etimsRcptSign: 'ABCD1234EFGH5678',
            etimsQrData: 'https://etims.kra.go.ke/qr/42',
            etimsInvcNo: 42,
          ),
        ], sync: false);
        final oscu = _CapturingOscuService();

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      KraTaxCenterScreen.showInvoiceEtimsSheet(
                        ctx,
                        vault: vault,
                        oscuService: oscu,
                        invoice: vault.invoices.first,
                      );
                    },
                    child: const Text('Open CN Sheet'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open CN Sheet'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('btn_issue_credit_note')));
        await tester.tap(find.byKey(const Key('btn_issue_credit_note')));
        await tester.pumpAndSettle();

        // Pick reason 03 · Damaged Goods
        await tester.tap(find.byKey(const Key('dropdown_credit_note_reason')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('03 · Damaged Goods').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Confirm Credit Note'));
        await tester.pumpAndSettle();

        expect(oscu.lastCreditNoteReason, '03');
        expect(vault.invoices.first.hasCreditNote, isTrue);
        expect(vault.invoices.first.etimsCreditNoteCuNo, 'KRA-CN-0043');
      },
    );

    testWidgets(
      'InvoicesListScreen blocks editing and deleting KRA-fiscalized invoices',
      (tester) async {
        final vault = _buildTestVault();
        addTearDown(vault.dispose);
        await vault.setRestaurants(const [buyer], sync: false);
        await vault.setInvoices(const [
          Invoice(
            id: 'inv_locked',
            number: 'TTG-8001',
            restaurantId: 'r1',
            restaurantName: 'Villa Rosa Kempinski',
            date: '2026-12-04',
            items: [
              InvoiceLineItem(desc: 'Onions', qty: 10, buyPrice: 60, sellPrice: 120, total: 1200),
            ],
            totalSell: 1200,
            cuInvoiceNumber: 'KRA-LOCKED-99',
            etimsQrData: 'https://etims.kra.go.ke/qr/99',
          ),
        ], sync: false);

        final vm = InvoicesViewModel(vault: vault);
        addTearDown(vm.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: InvoicesListScreen(viewModel: vm),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Edit button on the fiscalized invoice card
        await tester.tap(find.text('Edit').first);
        await tester.pumpAndSettle();
        expect(find.text('KRA eTIMS Locked — Cannot Edit'), findsOneWidget);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // Tap Delete icon on the fiscalized invoice card
        await tester.tap(find.byTooltip('Delete invoice').first);
        await tester.pumpAndSettle();
        expect(find.text('KRA eTIMS Locked — Cannot Delete'), findsOneWidget);
        expect(vault.invoices.length, 1); // Still intact!
      },
    );

    test('LatestUpdateNotes uses brand-native copy with zero vendor jargon', () {
      expect(LatestUpdateNotes.updateId, startsWith('1.2.19-u'));
      final joined = [
        LatestUpdateNotes.versionLabel,
        LatestUpdateNotes.headline,
        ...LatestUpdateNotes.highlights,
      ].join(' ').toLowerCase();
      expect(joined, isNot(contains('shorebird')));
      expect(joined, isNot(contains('cloudflare')));
      expect(joined, isNot(contains('supabase')));
      expect(joined, isNot(contains('gemini')));
    });
  });
}
