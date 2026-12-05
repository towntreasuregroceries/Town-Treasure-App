import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/data/services/local_storage_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/features/restaurants/restaurants_screen.dart';
import 'package:town_treasure_groceries/ui/features/restaurants/restaurants_view_model.dart';

import 'test_fakes.dart';

class _MemStorage extends LocalStorageService {
  _MemStorage() : super(secureStore: InMemorySecureKeyStore());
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

void main() {
  group('RestaurantsViewModel O(1) Indexing & Scroll Performance', () {
    test(
      'computes exact totals, counts, and similar names for 60 clients x 1,500 invoices rapidly and invalidates cleanly',
      () async {
        final vault = VaultRepository(
          cryptoService: CryptoService(),
          localStorage: _MemStorage(),
          supabase: FakeSupabaseGateway(),
          syncDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(vault.dispose);

        final restaurants = List<Restaurant>.generate(
          60,
          (i) => Restaurant(
            id: 'r_$i',
            name: 'Nairobi Hospitality Kitchen ${i + 1}',
            aliases: i == 0 ? const ['Kempinski Annex'] : const [],
            kraPin: 'P051000${i.toString().padLeft(3, '0')}A',
          ),
        );

        final invoices = <Invoice>[];
        for (var i = 0; i < 1500; i++) {
          final targetIdx = i % 60;
          if (i % 15 == 0) {
            // Unmatched legacy OCR invoice (no matching restaurantId)
            invoices.add(
              Invoice(
                id: 'inv_$i',
                number: 'TTG-$i',
                restaurantId: '',
                restaurantName: 'Walk-in Mystery Cafe $i',
                date: '2026-12-01',
                totalSell: 500,
              ),
            );
          } else if (i % 10 == 1) {
            // Legacy alias-matched invoice for r_0
            invoices.add(
              Invoice(
                id: 'inv_$i',
                number: 'TTG-$i',
                restaurantId: '',
                restaurantName: 'Kempinski Annex',
                date: '2026-12-02',
                totalSell: 1000,
              ),
            );
          } else {
            invoices.add(
              Invoice(
                id: 'inv_$i',
                number: 'TTG-$i',
                restaurantId: 'r_$targetIdx',
                restaurantName: restaurants[targetIdx].name,
                date: '2026-12-03',
                totalSell: 2000,
                status: i == 3 ? 'draft' : 'unpaid', // One draft should be excluded
              ),
            );
          }
        }

        await vault.setRestaurants(restaurants, sync: false);
        await vault.setInvoices(invoices, sync: false);

        final vm = RestaurantsViewModel(vault: vault);
        addTearDown(vm.dispose);

        // Measure full pass across all 60 clients (totals + counts + similar names)
        final sw = Stopwatch()..start();
        for (final r in restaurants) {
          vm.totalSalesFor(r);
          vm.invoiceCountFor(r);
          vm.similarNamesFor(r);
        }
        sw.stop();

        // Second pass (simulating scrolling back up) should hit cache near-instantly
        final swCached = Stopwatch()..start();
        for (final r in restaurants) {
          vm.totalSalesFor(r);
          vm.invoiceCountFor(r);
          vm.similarNamesFor(r);
        }
        swCached.stop();

        expect(sw.elapsedMilliseconds, lessThan(1500));
        expect(swCached.elapsedMilliseconds, lessThan(25));

        // Verify 100% parity with Restaurant.invoiceBelongsToRestaurant on sampled clients
        for (final idx in [0, 3, 15, 59]) {
          final r = restaurants[idx];
          var expectedSales = 0.0;
          var expectedCount = 0;
          for (final inv in invoices) {
            if (inv.isDraft) continue;
            if (Restaurant.invoiceBelongsToRestaurant(inv, r, restaurants)) {
              expectedSales += inv.totalSell;
              expectedCount++;
            }
          }
          expect(vm.totalSalesFor(r), expectedSales);
          expect(vm.invoiceCountFor(r), expectedCount);
        }

        // Verify cache invalidates immediately when a new invoice is saved
        final beforeSales = vm.totalSalesFor(restaurants[5]);
        final beforeCount = vm.invoiceCountFor(restaurants[5]);
        await vault.setInvoices(
          [
            ...invoices,
            const Invoice(
              id: 'inv_new',
              number: 'TTG-9999',
              restaurantId: 'r_5',
              restaurantName: 'Nairobi Hospitality Kitchen 6',
              date: '2026-12-05',
              totalSell: 7500,
            ),
          ],
          sync: false,
        );
        expect(vm.totalSalesFor(restaurants[5]), beforeSales + 7500);
        expect(vm.invoiceCountFor(restaurants[5]), beforeCount + 1);
      },
    );

    testWidgets(
      'RestaurantsScreen scrolls smoothly and filters without crashing or duplicating lists',
      (tester) async {
        final vault = VaultRepository(
          cryptoService: CryptoService(),
          localStorage: _MemStorage(),
          supabase: FakeSupabaseGateway(),
          syncDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(vault.dispose);

        final restaurants = List<Restaurant>.generate(
          30,
          (i) => Restaurant(
            id: 'c_$i',
            name: i == 25 ? 'Serena Safari Lodge' : 'Hotel Client ${i + 1}',
            kraPin: 'P051100${i.toString().padLeft(3, '0')}Z',
          ),
        );
        await vault.setRestaurants(restaurants, sync: false);

        final vm = RestaurantsViewModel(vault: vault);
        addTearDown(vm.dispose);

        await tester.pumpWidget(
          MaterialApp(home: RestaurantsScreen(viewModel: vm)),
        );
        await tester.pumpAndSettle();

        expect(find.text('30 clients registered'), findsOneWidget);
        // Lazy loading starts with first 20 clients and exposes the Load more footer
        expect(find.text('Hotel Client 1'), findsOneWidget);
        expect(find.text('Serena Safari Lodge'), findsNothing);

        // Search narrows list cleanly without cross-fading duplicate ListViews
        await tester.enterText(find.byType(TextField), 'Serena');
        await tester.pumpAndSettle();

        expect(find.text('Serena Safari Lodge'), findsOneWidget);
        expect(find.byType(ListView), findsOneWidget);

        // Clearing search returns to lazy-paged list and scrolling/loading reveals item #26
        await tester.enterText(find.byType(TextField), '');
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Serena Safari Lodge'),
          400,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Serena Safari Lodge'), findsOneWidget);
      },
    );
  });
}
