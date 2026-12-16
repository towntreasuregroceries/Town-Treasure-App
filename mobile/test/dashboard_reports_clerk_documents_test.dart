import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:town_treasure_groceries/data/repositories/auth_repository.dart';
import 'package:town_treasure_groceries/data/repositories/staging_repository.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/data/services/duplicate_detector_service.dart';
import 'package:town_treasure_groceries/data/services/local_storage_service.dart';
import 'package:town_treasure_groceries/data/services/ocr_consensus_service.dart';
import 'package:town_treasure_groceries/data/services/remote_update_service.dart';
import 'package:town_treasure_groceries/data/services/supabase_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/main_clerk.dart';
import 'package:town_treasure_groceries/ui/core/app_lock_guard.dart';
import 'package:town_treasure_groceries/ui/core/latest_update_notes.dart';
import 'package:town_treasure_groceries/ui/core/theme/app_theme.dart';
import 'package:town_treasure_groceries/ui/features/clerk/clerk_phone_lock.dart';
import 'package:town_treasure_groceries/ui/features/clerk/clerk_portal_screen.dart';
import 'package:town_treasure_groceries/ui/features/clerk/clerk_view_model.dart';
import 'package:town_treasure_groceries/ui/features/dashboard/dashboard_screen.dart';
import 'package:town_treasure_groceries/ui/features/dashboard/dashboard_view_model.dart';
import 'package:town_treasure_groceries/ui/features/dashboard/overdue_notification_service.dart';
import 'package:town_treasure_groceries/ui/features/documents/document_studio_screen.dart';
import 'package:town_treasure_groceries/ui/features/documents/pdf_form_filler_screen.dart';
import 'package:town_treasure_groceries/ui/features/reports/reports_screen.dart';
import 'package:town_treasure_groceries/ui/features/reports/reports_view_model.dart';

import 'test_fakes.dart';

class _InMemoryLocalStorage extends LocalStorageService {
  _InMemoryLocalStorage() : super(secureStore: InMemorySecureKeyStore());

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
  Future<void> clearVaultData() async {
    for (final key in LocalStorageService.allVaultDataKeys) {
      _kv.remove(key);
    }
  }

  @override
  Future<void> close() async {}
}

class _FakeNotifications
    implements OverdueNotificationGateway, SmartNotificationGateway {
  @override
  Future<void> cancelAll() async {}

  @override
  Future<bool> initializeAndRequestPermission() async => false;

  @override
  Future<void> showOverdueSummary({
    required int overdueCount,
    required int pendingCount,
  }) async {}

  @override
  Future<void> showCategoryNotification({
    required NotificationCategory category,
    required String title,
    required String body,
  }) async {}
}

class _FakeBiometrics implements BiometricGateway {
  _FakeBiometrics({this.supported = false, this.authResult = true});

  bool supported;
  bool authResult;
  int authCalls = 0;

  @override
  Future<bool> authenticate({required String localizedReason}) async {
    authCalls++;
    return authResult;
  }

  @override
  Future<bool> canCheckBiometrics() async => supported;

  @override
  Future<bool> isDeviceSupported() async => supported;
}

class _PairingFakeSupabaseGateway extends FakeSupabaseGateway {
  final String inviteToken = 'test_clerk_invite_token_123';

  @override
  Future<Map<String, dynamic>> invokeClerkApi(Map<String, dynamic> body) async {
    final action = body['action'];
    if (action == 'verify_invite' && body['invite_token'] == inviteToken) {
      return {
        'valid': true,
        'owner_email': 'vero@ttg.test',
        'owner_name': 'Veronica',
        'expires_at': DateTime.now()
            .add(const Duration(days: 30))
            .toUtc()
            .toIso8601String(),
      };
    }
    if (action == 'clerk_list') {
      return {'records': <Map<String, dynamic>>[]};
    }
    return {};
  }
}

Uint8List _makeSolidPng({int width = 120, int height = 160}) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgba(x, y, 255, 255, 255, 255);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

Future<VaultRepository> _createTestVault() async {
  final storage = _InMemoryLocalStorage();
  final supabase = FakeSupabaseGateway();
  return VaultRepository(
    cryptoService: CryptoService(),
    localStorage: storage,
    supabase: supabase,
    syncDebounceDuration: const Duration(milliseconds: 10),
  );
}

void main() {
  group('Dashboard Profit & Expense Clarity', () {
    testWidgets(
      'Hero card displays Gross Profit minus Expenses equal Net Profit & separates Ops Cost',
      (tester) async {
        final now = DateTime.now();
        final todayStr = DateFormat('yyyy-MM-dd').format(now);
        final storage = _InMemoryLocalStorage();
        final supabase = FakeSupabaseGateway()
          ..user = const AuthUserInfo(id: 'u1', email: 'vero@ttg.test');
        final crypto = CryptoService();
        final vault = VaultRepository(
          cryptoService: crypto,
          localStorage: storage,
          supabase: supabase,
          syncDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(vault.dispose);

        await vault.setRestaurants(
          const [Restaurant(id: 'r1', name: 'Villa Rosa Kempinski')],
          sync: false,
        );
        await vault.setInvoices([
          Invoice(
            id: 'inv-1',
            number: 'TTG-001',
            restaurantId: 'r1',
            restaurantName: 'Villa Rosa Kempinski',
            date: todayStr,
            items: const [
              InvoiceLineItem(
                desc: 'Tomatoes',
                qty: 100,
                unit: 'kgs',
                buyPrice: 300,
                sellPrice: 500,
                total: 50000,
              ),
            ],
            totalSell: 50000,
            totalBuy: 30000,
            deliveryCost: 2000,
            otherCost: 500,
            profit: 17500,
            status: 'paid',
          ),
        ], sync: false);
        await vault.setExpenses([
          Expense(
            id: 'exp-1',
            type: 'expense',
            date: todayStr,
            desc: 'Truck Diesel',
            category: 'Fuel',
            amount: 4500,
          ),
        ], sync: false);

        final auth = AuthRepository(
          supabase: supabase,
          localStorage: storage,
          cryptoService: crypto,
          vaultRepository: vault,
          biometrics: _FakeBiometrics(),
        );
        final staging = StagingRepository(
          supabase: supabase,
          localStorage: storage,
          vaultRepository: vault,
        );
        final fakeNotifs = _FakeNotifications();
        final vm = DashboardViewModel(
          vaultRepository: vault,
          authRepository: auth,
          stagingRepository: staging,
          localStorage: storage,
          notificationGateway: fakeNotifs,
          smartNotificationGateway: fakeNotifs,
        );
        addTearDown(vm.dispose);
        await vm.initialize(syncRemote: false);

        final m = vm.metrics;
        expect(m.thisMonthRevenue, 50000);
        expect(m.thisMonthCostOfGoods, 30000);
        expect(m.thisMonthOperationsCost, 2500);
        expect(m.thisMonthGrossProfit, 17500);
        expect(m.thisMonthExpenses, 4500);
        expect(m.thisMonthProfit, 13000);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<VaultRepository>.value(value: vault),
              ChangeNotifierProvider<DashboardViewModel>.value(value: vm),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: DashboardScreen(
                viewModel: vm,
                autoInitialize: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('hero_profit_breakdown_strip')),
          findsOneWidget,
        );
        expect(find.text('GROSS (AFTER OPS)'), findsOneWidget);
        expect(find.text('KES 17,500.00'), findsWidgets);
        expect(find.text('− EXPENSES'), findsOneWidget);
        expect(find.text('KES 4,500.00'), findsWidgets);
        expect(find.text('= NET PROFIT'), findsOneWidget);
        expect(find.text('KES 13,000.00'), findsWidgets);
        expect(find.text('EXPENSES'), findsOneWidget);
        expect(find.text('+ Ops KES 2,500.00'), findsOneWidget);
      },
    );
  });

  group('Report Builder Operation Cost, Expenses & Net Profit', () {
    testWidgets(
      'Report Builder includes Operations Cost, Expenses, Net Profit & Category Breakdown on screen, PDF, and Excel',
      (tester) async {
        final now = DateTime.now();
        final ym = DateFormat('yyyy-MM').format(now);
        final monthEndDay =
            DateTime(now.year, now.month + 1, 0).day.toString().padLeft(2, '0');
        final dayStr = DateFormat('yyyy-MM-dd').format(now);
        final vault = await _createTestVault();
        addTearDown(vault.dispose);

        await vault.setRestaurants(
          const [Restaurant(id: 'r1', name: 'Sankara Nairobi')],
          sync: false,
        );
        await vault.setInvoices([
          Invoice(
            id: 'inv-1',
            number: 'TTG-101',
            restaurantId: 'r1',
            restaurantName: 'Sankara Nairobi',
            date: dayStr,
            items: const [
              InvoiceLineItem(
                desc: 'Onions',
                qty: 100,
                unit: 'kgs',
                buyPrice: 300,
                sellPrice: 500,
                total: 50000,
              ),
            ],
            totalSell: 50000,
            totalBuy: 30000,
            deliveryCost: 2000,
            otherCost: 500,
            profit: 17500,
            status: 'paid',
          ),
        ], sync: false);
        await vault.setExpenses([
          Expense(
            id: 'exp-fuel',
            type: 'expense',
            date: dayStr,
            desc: 'Van Fuel',
            category: 'Fuel',
            amount: 4500,
          ),
          Expense(
            id: 'exp-inv',
            invId: 'inv-1',
            type: 'expense',
            date: dayStr,
            desc: 'Market Loading Casual',
            category: 'Labor',
            amount: 1200,
          ),
          Expense(
            id: 'cap-1',
            type: 'capital',
            date: dayStr,
            desc: 'Owner Topup',
            category: 'Capital',
            amount: 10000,
          ),
        ], sync: false);

        final vm = ReportsViewModel(vault: vault);

        final pnl = vm.buildMonthlyPnL(ym);
        expect(pnl.operationsCost, 2500);
        expect(pnl.grossProfit, 17500);
        expect(pnl.totalExpenses, 5700);
        expect(pnl.netProfit, 11800);

        final generalReport = vm.generateReport(
          type: 'general',
          dateType: 'range',
          fromDate: '$ym-01',
          toDate: '$ym-$monthEndDay',
        );
        expect(generalReport.operationsCost, 2500);
        expect(generalReport.totalProfit, 17500);
        expect(generalReport.totalExpenses, 5700);
        expect(generalReport.netProfit, 11800);
        expect(generalReport.netPosition, 21800);
        expect(generalReport.expensesByCategory.length, 2);

        final restReport = vm.generateReport(
          type: 'restaurant',
          dateType: 'range',
          fromDate: '$ym-01',
          toDate: '$ym-$monthEndDay',
          restaurantId: 'r1',
        );
        expect(restReport.operationsCost, 2500);
        expect(restReport.totalExpenses, 1200);
        expect(restReport.netProfit, 16300);

        final pdfBytes = await vm.buildReportPdfBytes(generalReport);
        expect(pdfBytes.length, greaterThan(500));
        expect(ascii.decode(pdfBytes.take(4).toList()), '%PDF');

        final xlsxBytes = vm.buildReportExcelBytes(generalReport);
        final workbook = xls.Excel.decodeBytes(xlsxBytes);
        expect(workbook.sheets.containsKey('Summary'), isTrue);
        expect(
          workbook.sheets['Invoices']!.rows.first.last?.value.toString(),
          'Operation Cost (KES)',
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<VaultRepository>.value(
            value: vault,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const ReportsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Report Builder'));
        await tester.pumpAndSettle();

        expect(find.text('Operation Cost'), findsOneWidget);
        expect(find.text('Gross Profit'), findsOneWidget);
        expect(find.text('Expenses'), findsOneWidget);
        expect(find.text('Net Profit'), findsOneWidget);
        expect(
          find.byKey(const Key('report_profit_formula_box')),
          findsOneWidget,
        );
        await tester.drag(find.byType(ListView).first, const Offset(0, -450));
        await tester.pumpAndSettle();
        expect(find.text('Expenses by Category'), findsOneWidget);
        expect(find.text('Van Fuel'), findsOneWidget);
      },
    );
  });

  group('Clerk Document Studio & PDF Form Filler Integration', () {
    testWidgets(
      'Standalone Clerk hides Document tools until paired, then opens Document Studio & inline signature capture in PDF Filler',
      (tester) async {
        final storage = _InMemoryLocalStorage();
        final supabase = _PairingFakeSupabaseGateway();
        final vault = VaultRepository(
          cryptoService: CryptoService(),
          localStorage: storage,
          supabase: supabase,
          syncDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(vault.dispose);

        final staging = StagingRepository(
          supabase: supabase,
          localStorage: storage,
          vaultRepository: vault,
        );
        final clerkVm = ClerkViewModel(
          stagingRepository: staging,
          vaultRepository: vault,
          supabase: supabase,
          localStorage: storage,
          ocrService: OcrConsensusService(),
          duplicateDetector: DuplicateDetectorService(),
        );
        addTearDown(clerkVm.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider<VaultRepository>.value(
            value: vault,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: ClerkPortalScreen(
                viewModel: clerkVm,
                standaloneClerkApp: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Locked while unpaired
        expect(
          find.byKey(const Key('card_clerk_documents_tools')),
          findsNothing,
        );

        // Pair Clerk with owner invite token
        await tester.runAsync(
          () => clerkVm.pairWithInviteToken(supabase.inviteToken),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('card_clerk_documents_tools')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('btn_clerk_open_doc_studio')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('btn_clerk_open_pdf_filler')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('btn_clerk_open_doc_studio')));
        await tester.pumpAndSettle();

        expect(find.byType(DocumentStudioScreen), findsOneWidget);
        expect(find.text('Branded Document Studio'), findsOneWidget);
      },
    );

    testWidgets(
      'PdfFormFillerScreen opens inline SignatureScannerSheet when no saved signature exists',
      (tester) async {
        final vault = await _createTestVault();
        addTearDown(vault.dispose);

        final pagePng = _makeSolidPng();
        final fakePdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\n%fake'));
        await tester.pumpWidget(
          ChangeNotifierProvider<VaultRepository>.value(
            value: vault,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: PdfFormFillerScreen(
                vault: vault,
                initialPdfBytes: fakePdfBytes,
                initialTitle: 'Supplier Letter',
                initialMimeType: 'application/pdf',
                rasterizer: (_, _) async => [
                  PdfFormPageImage(pngBytes: pagePng, width: 120, height: 160),
                ],
                stampBytesOverride: _makeSolidPng(width: 40, height: 20),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('tool_pdf_add_sign')));
        await tester.pumpAndSettle();

        expect(find.text('My Signature'), findsOneWidget);
      },
    );

    test('LatestUpdateNotes reflects current release notes without internal vendor strings',
        () {
      expect(LatestUpdateNotes.updateId, isNotEmpty);
      expect(LatestUpdateNotes.highlights.length, 3);
      final combined = [
        LatestUpdateNotes.versionLabel,
        LatestUpdateNotes.headline,
        ...LatestUpdateNotes.highlights,
      ].join(' ').toLowerCase();
      expect(combined, isNot(contains('shorebird')));
      expect(combined, isNot(contains('cloudflare')));
      expect(combined, isNot(contains('supabase')));
      expect(combined, isNot(contains('gemini')));
    });
  });

  group('Clerk Security Phone Lock', () {
    testWidgets(
      'Prompts Clerk to set up Phone Lock on first open, locks on startup & background resume, and unlocks with Phone Lock',
      (tester) async {
        final storage = _InMemoryLocalStorage();
        final supabase = _PairingFakeSupabaseGateway();
        final vault = VaultRepository(
          cryptoService: CryptoService(),
          localStorage: storage,
          supabase: supabase,
          syncDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(vault.dispose);
        final staging = StagingRepository(
          supabase: supabase,
          localStorage: storage,
          vaultRepository: vault,
        );
        final clerkVm = ClerkViewModel(
          stagingRepository: staging,
          vaultRepository: vault,
          supabase: supabase,
          localStorage: storage,
          ocrService: OcrConsensusService(),
          duplicateDetector: DuplicateDetectorService(),
        );
        addTearDown(clerkVm.dispose);

        final biometrics = _FakeBiometrics(supported: true, authResult: true);
        final lockCtrl = ClerkPhoneLockController(
          localStorage: storage,
          biometrics: biometrics,
        );
        addTearDown(lockCtrl.dispose);
        final appLockCtrl = AppLockController();
        addTearDown(appLockCtrl.dispose);

        await tester.pumpWidget(
          TownTreasureClerkApp(
            localStorageService: storage,
            supabaseService: supabase,
            vaultRepository: vault,
            stagingRepository: staging,
            ocrService: OcrConsensusService(),
            duplicateDetectorService: DuplicateDetectorService(),
            remoteUpdateService: RemoteUpdateService(),
            clerkViewModel: clerkVm,
            biometricGateway: biometrics,
            phoneLockController: lockCtrl,
            appLockController: appLockCtrl,
          ),
        );
        await tester.pumpAndSettle();

        // First-time prompt dialog appears automatically when not configured.
        expect(
          find.byKey(const Key('dialog_clerk_setup_phone_lock')),
          findsOneWidget,
        );
        expect(find.text('Set Up Security Phone Lock'), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_clerk_setup_phone_lock')));
        await tester.pumpAndSettle();

        expect(biometrics.authCalls, 1);
        expect(lockCtrl.isEnabled, isTrue);
        expect(await storage.isBiometricEnabled(), isTrue);

        // Android delivers resumed when the biometric prompt closes, clearing the handoff window.
        AppLockGuard.notifyAppResumed();
        await tester.pumpAndSettle();

        // Valid Flutter lifecycle transition: resumed -> inactive -> hidden -> paused.
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.paused);
        expect(appLockCtrl.isLocked, isTrue);

        // Resuming from background shows ClerkLockScreen cleanly before Portal.
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('btn_clerk_quick_unlock')),
          findsOneWidget,
        );
        expect(find.text('Town Treasure Clerk Locked'), findsOneWidget);

        await tester.tap(find.byKey(const Key('btn_clerk_quick_unlock')));
        await tester.pumpAndSettle();

        expect(biometrics.authCalls, 2);
        expect(find.byKey(const Key('btn_clerk_quick_unlock')), findsNothing);

        // Cold restart with phone lock already enabled starts locked.
        final lockCtrl2 = ClerkPhoneLockController(
          localStorage: storage,
          biometrics: biometrics,
        );
        addTearDown(lockCtrl2.dispose);
        final appLockCtrl2 = AppLockController(initialLocked: true);
        addTearDown(appLockCtrl2.dispose);

        await tester.pumpWidget(
          TownTreasureClerkApp(
            key: const Key('clerk_cold_restart_app'),
            localStorageService: storage,
            supabaseService: supabase,
            vaultRepository: vault,
            stagingRepository: staging,
            ocrService: OcrConsensusService(),
            duplicateDetectorService: DuplicateDetectorService(),
            remoteUpdateService: RemoteUpdateService(),
            clerkViewModel: clerkVm,
            biometricGateway: biometrics,
            phoneLockController: lockCtrl2,
            appLockController: appLockCtrl2,
            initialLocked: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('btn_clerk_quick_unlock')),
          findsOneWidget,
        );
      },
    );
  });
}
