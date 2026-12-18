import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/data/services/ground_checklist_service.dart';
import 'package:town_treasure_groceries/data/services/local_storage_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/features/invoices/invoices_view_model.dart';

import 'test_fakes.dart';

class _InMemoryStorage extends LocalStorageService {
  _InMemoryStorage() : super(secureStore: InMemorySecureKeyStore());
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

class _SignedInFakeGateway extends FakeSupabaseGateway {
  @override
  Future<String?> getAccessToken() async => 'test-owner-token';
}

void main() {
  group('GroundChecklistService & Casual Worker Flow', () {
    test('syncs invoice checklist, records delegated purchase, marks loaded, and applies cost', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.method == 'POST' && req.url.path == '/checklists/sync') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'ok': true,
              'checklist': {
                'id': 'chk_inv-1',
                'invoice_id': body['invoice_id'],
                'invoice_number': body['invoice_number'],
                'restaurant_name': body['restaurant_name'],
                'invoice_date': body['invoice_date'],
                'status': 'active',
                'items': [
                  {
                    'id': 'chkitem_inv-1_0',
                    'checklist_id': 'chk_inv-1',
                    'sort_order': 0,
                    'item_name': 'Roma Tomatoes',
                    'qty': 10,
                    'unit': 'kgs',
                    'bought_by_owner': false,
                    'delegated_to_worker': true,
                    'delegated_amount_spent': 0,
                    'loaded_by_worker': false,
                  },
                ],
              },
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path == '/worker') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (body['action'] == 'record_delegated_purchase') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'item': {
                  'id': 'chkitem_inv-1_0',
                  'checklist_id': 'chk_inv-1',
                  'item_name': 'Roma Tomatoes',
                  'qty': 10,
                  'unit': 'kgs',
                  'bought_by_owner': false,
                  'delegated_to_worker': true,
                  'delegated_amount_spent': body['amount_spent'],
                  'delegated_qty_bought': body['qty_bought'],
                  'delegated_bought_by': body['worker_name'],
                  'loaded_by_worker': false,
                },
              }),
              200,
            );
          }
          if (body['action'] == 'mark_loaded') {
            return http.Response(
              jsonEncode({
                'ok': true,
                'item': {
                  'id': 'chkitem_inv-1_0',
                  'checklist_id': 'chk_inv-1',
                  'item_name': 'Roma Tomatoes',
                  'qty': 10,
                  'unit': 'kgs',
                  'bought_by_owner': false,
                  'delegated_to_worker': true,
                  'delegated_amount_spent': 1200,
                  'delegated_qty_bought': 10,
                  'delegated_bought_by': 'Brian',
                  'loaded_by_worker': true,
                  'loaded_by_name': body['worker_name'],
                },
              }),
              200,
            );
          }
        }
        if (req.method == 'PATCH' &&
            req.url.path == '/checklists/chk_inv-1/items/chkitem_inv-1_0') {
          return http.Response(
            jsonEncode({
              'ok': true,
              'item': {
                'id': 'chkitem_inv-1_0',
                'checklist_id': 'chk_inv-1',
                'item_name': 'Roma Tomatoes',
                'qty': 10,
                'unit': 'kgs',
                'applied_to_invoice_cost': true,
              },
            }),
            200,
          );
        }
        return http.Response('{"error":"unexpected"}', 404);
      });

      final vault = VaultRepository(
        cryptoService: CryptoService(),
        localStorage: _InMemoryStorage(),
        supabase: _SignedInFakeGateway(),
        syncDebounceDuration: const Duration(milliseconds: 10),
      );
      addTearDown(vault.dispose);

      await vault.setInvoices([
        const Invoice(
          id: 'inv-1',
          number: 'TTG-101',
          restaurantId: 'r1',
          restaurantName: 'Artcaffe',
          date: '2026-12-17',
          totalSell: 2000,
          totalBuy: 0,
          items: [
            InvoiceLineItem(
              desc: 'Roma Tomatoes',
              qty: 10,
              unit: 'kgs',
              buyPrice: 0,
              sellPrice: 200,
              total: 2000,
            ),
          ],
        ),
      ], sync: false);

      final service = GroundChecklistService(
        authGateway: _SignedInFakeGateway(),
        httpClient: client,
      );
      final vm = InvoicesViewModel(vault: vault, checklistService: service);
      addTearDown(vm.dispose);

      final synced = await service.syncInvoiceChecklist(vault.invoices.first);
      expect(synced, isNotNull);
      expect(synced!.items.single.delegatedToWorker, isTrue);

      final bought = await service.workerRecordDelegatedPurchase(
        inviteToken: 'tok-123',
        itemId: synced.items.single.id,
        workerName: 'Brian',
        amountSpent: 1200,
        qtyBought: 10,
      );
      expect(bought.hasDelegatedPurchase, isTrue);
      expect(bought.isReadyForLoading, isTrue);

      final loaded = await service.workerSetItemLoaded(
        inviteToken: 'tok-123',
        itemId: bought.id,
        workerName: 'Brian',
        loaded: true,
      );
      expect(loaded.loadedByWorker, isTrue);
      expect(loaded.loadedByName, 'Brian');

      final outcome = await vm.applyDelegatedPurchaseToInvoice(
        invoiceId: 'inv-1',
        item: loaded,
      );
      expect(outcome.ok, isTrue);
      expect(vault.invoices.first.totalBuy, 1200);
      expect(vault.invoices.first.items.first.buyPrice, 120);
      expect(vault.invoices.first.profit, 800);
      expect(calls, contains('POST /checklists/sync'));
      expect(calls, contains('POST /worker'));
      expect(calls, contains('PATCH /checklists/chk_inv-1/items/chkitem_inv-1_0'));
    });

    test('UnifiedProductChecklist explains restaurant split, partial loading %, notes, and pickup spot', () {
      final unified = UnifiedProductChecklist.fromJson({
        'key': 'potatoes::kgs',
        'item_name': 'Potatoes',
        'unit': 'kgs',
        'total_qty': 100,
        'bought_qty': 60,
        'delegated_qty_bought': 0,
        'delegated_amount_spent': 0,
        'loaded_qty': 40,
        'remaining_to_buy': 40,
        'remaining_to_load': 60,
        'loaded_percent': 40,
        'bought_location': 'Wakulima Stall 14',
        'owner_note': '40 kgs at dock, 60 kgs coming at 4pm',
        'worker_note': 'Loaded 40 kgs to bay 2',
        'worker_note_by': 'Brian',
        'item_ids': ['i1', 'i2', 'i3'],
        'breakdown': [
          {
            'item_id': 'i1',
            'checklist_id': 'c1',
            'invoice_id': 'inv1',
            'invoice_number': 'TTG-101',
            'restaurant_name': 'Artcaffe',
            'qty': 50,
          },
          {
            'item_id': 'i2',
            'checklist_id': 'c2',
            'invoice_id': 'inv2',
            'invoice_number': 'TTG-102',
            'restaurant_name': 'Java',
            'qty': 30,
          },
          {
            'item_id': 'i3',
            'checklist_id': 'c3',
            'invoice_id': 'inv3',
            'invoice_number': 'TTG-103',
            'restaurant_name': 'Thrive',
            'qty': 20,
          },
        ],
      });

      expect(unified.loadedPercent, 40);
      expect(unified.remainingToBuy, 40);
      expect(unified.remainingToLoad, 60);
      expect(unified.boughtLocation, 'Wakulima Stall 14');
      expect(
        unified.breakdownExplanation,
        '100 kgs = Artcaffe (50 kgs · TTG-101) + Java (30 kgs · TTG-102) + Thrive (20 kgs · TTG-103)',
      );
    });

    test('GroundChecklistItem parses repacked, unifiedRetired, and shortage fields', () {
      final item = GroundChecklistItem.fromJson({
        'id': 'i1',
        'checklist_id': 'c1',
        'item_name': 'Potatoes',
        'qty': 50,
        'unit': 'kgs',
        'unified_retired': true,
        'repacked': 1,
        'repacked_by': 'Brian',
        'shortage_qty': 2.5,
        'shortage_note': 'Supplier short 2.5 kgs',
      });
      expect(item.unifiedRetired, isTrue);
      expect(item.repacked, isTrue);
      expect(item.repackedBy, 'Brian');
      expect(item.shortageQty, 2.5);
      expect(item.shortageNote, 'Supplier short 2.5 kgs');
    });

    test('loaded quantity implies bought/paid so remainingToBuy stays 0', () {
      final item = GroundChecklistItem.fromJson({
        'id': 'i2',
        'checklist_id': 'c1',
        'item_name': 'Tomatoes',
        'qty': 40,
        'unit': 'kgs',
        'bought_by_owner': false,
        'loaded_by_worker': true,
        'loaded_qty': 40,
      });
      expect(item.effectiveLoadedQty, 40);
      expect(item.effectiveBoughtQty, 40);
      expect(item.remainingToBuy, 0);
      expect(item.remainingToLoad, 0);
    });
  });
}
