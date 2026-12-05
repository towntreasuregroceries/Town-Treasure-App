import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:town_treasure_groceries/data/repositories/auth_repository.dart';
import 'package:town_treasure_groceries/data/repositories/staging_repository.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/data/services/local_storage_service.dart';
import 'package:town_treasure_groceries/data/services/supabase_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/core/widgets/lazy_paged_list.dart';
import 'package:town_treasure_groceries/ui/features/dashboard/dashboard_screen.dart';
import 'package:town_treasure_groceries/ui/features/dashboard/dashboard_view_model.dart';

import 'test_fakes.dart';

class _DelayedStorage extends LocalStorageService {
  _DelayedStorage() : super(secureStore: InMemorySecureKeyStore());
  final Map<String, String> _kv = {};
  @override
  Future<void> init() async {}
  @override
  Future<String?> getRaw(String key) async => _kv[key];
  @override
  Future<void> setRaw(String key, String value) async => _kv[key] = value;
  @override
  Future<void> deleteKey(String key) async => _kv.remove(key);
  @override
  Future<void> close() async {}
}

class _SlowRemoteSupabase extends FakeSupabaseGateway {
  final Completer<void> vaultFetchGate = Completer<void>();

  @override
  Future<int?> readVaultRevision(String userId) async {
    await vaultFetchGate.future;
    return super.readVaultRevision(userId);
  }
}

void main() {
  group('Dashboard Animated Loading Shimmer & Nav-Bar Safe Area', () {
    testWidgets(
      'Dashboard shows animated shimmer loaders instead of flashing KES 0.00 while loading metrics',
      (tester) async {
        final storage = _DelayedStorage();
        final supabase = _SlowRemoteSupabase()
          ..user = const AuthUserInfo(id: 'u1', email: 'vero@ttg.test');
        final crypto = CryptoService();
        final vault = VaultRepository(
          cryptoService: crypto,
          localStorage: storage,
          supabase: supabase,
          syncDebounceDuration: const Duration(milliseconds: 10),
        );
        final auth = AuthRepository(
          supabase: supabase,
          localStorage: storage,
          cryptoService: crypto,
          vaultRepository: vault,
        );
        final staging = StagingRepository(
          supabase: supabase,
          localStorage: storage,
          vaultRepository: vault,
        );
        final vm = DashboardViewModel(
          vaultRepository: vault,
          authRepository: auth,
          stagingRepository: staging,
          localStorage: storage,
        );
        addTearDown(() {
          if (!supabase.vaultFetchGate.isCompleted) {
            supabase.vaultFetchGate.complete();
          }
          vm.dispose();
          vault.dispose();
        });

        // Seed E2EE key so loadFromSupabase() actually calls readVaultRow()
        await storage.setE2eKey(const {
          'kty': 'oct',
          'k': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          'alg': 'A256GCM',
        });

        // Pre-seed cached restaurants (the real-device bug case where restaurants
        // were already cached locally while invoices were still loading from cloud!)
        await vault.setRestaurants(
          const [
            Restaurant(
              id: 'r1',
              name: 'Villa Rosa Kempinski',
              kraPin: 'P051111111Z',
            ),
          ],
          sync: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DashboardScreen(
              viewModel: vm,
              autoInitialize: true,
            ),
          ),
        );
        // Pump a short frame while remote hydration is still in flight
        await tester.pump(const Duration(milliseconds: 120));

        // Active shimmer animations MUST appear even with cached restaurants — NEVER KES 0.00!
        expect(find.byKey(const Key('dashboard_hero_loading_badge')), findsOneWidget);
        expect(find.byKey(const Key('dashboard_hero_revenue_shimmer')), findsOneWidget);
        expect(find.byKey(const Key('dashboard_pulse_receivables_shimmer')), findsOneWidget);
        expect(find.text('KES 0.00'), findsNothing);
        expect(vm.isSyncing, isTrue);

        // Now complete vault load with real invoice data
        final today = DateTime.now().toIso8601String().substring(0, 10);
        await vault.setInvoices(
          [
            Invoice(
              id: 'inv_real_1',
              number: 'TTG-9001',
              restaurantId: 'r1',
              restaurantName: 'Villa Rosa Kempinski',
              date: today,
              totalSell: 45000,
              totalBuy: 30000,
              profit: 15000,
            ),
          ],
          sync: false,
        );
        supabase.vaultFetchGate.complete();
        await tester.pumpAndSettle();

        // Shimmer gone, real revenue displayed!
        expect(find.byKey(const Key('dashboard_hero_loading_badge')), findsNothing);
        expect(find.textContaining('45,000.00'), findsWidgets);
      },
    );

    testWidgets(
      'LazyPagedListView and modalSheetBottomPadding add Android nav-bar clearance automatically',
      (tester) async {
        double computedSheetBottom = 0;

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              padding: EdgeInsets.only(bottom: 48),
              viewPadding: EdgeInsets.only(bottom: 48),
            ),
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) {
                    computedSheetBottom = modalSheetBottomPadding(ctx, extra: 20);
                    return LazyPagedListView<String>(
                      items: const ['Item 1', 'Item 2'],
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                      itemBuilder: (_, item, _) => ListTile(title: Text(item)),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 48dp Android nav bar + 20dp extra = 68dp
        expect(computedSheetBottom, 68.0);

        final listView = tester.widget<ListView>(find.byType(ListView));
        final resolved = listView.padding!.resolve(TextDirection.ltr);
        // 20dp base bottom padding + 48dp Android nav bar = 68dp
        expect(resolved.bottom, 68.0);
      },
    );
  });
}
