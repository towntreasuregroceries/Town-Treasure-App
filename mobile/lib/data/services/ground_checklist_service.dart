import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/models/models.dart';
import 'cloudflare_backend_service.dart';
import 'supabase_service.dart';

/// Manages real-time Ground Checklists between Vero's Owner app and the
/// Casual Workers app (`main_worker.dart`) via `ttg-api` Cloudflare Worker.
class GroundChecklistService {
  GroundChecklistService({
    required this.authGateway,
    this.baseUrl = CloudflareBackendService.defaultBaseUrl,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final SupabaseGateway authGateway;
  final String baseUrl;
  final http.Client _http;

  String get _root => baseUrl.replaceAll(RegExp(r'/+$'), '');
  Uri _uri(String path) => Uri.parse('$_root$path');

  Future<String> _requireAccessToken() async {
    final token = (await authGateway.getAccessToken())?.trim() ?? '';
    if (token.isEmpty) {
      throw const VaultSyncException('Please sign in again to sync checklists.');
    }
    return token;
  }

  Map<String, String> _headers({String? bearerToken}) => {
        'Content-Type': 'application/json',
        if (bearerToken != null && bearerToken.isNotEmpty)
          'Authorization': 'Bearer $bearerToken',
      };

  Map<String, dynamic> _decode(http.Response res, String fallbackError) {
    final raw = res.body.trim();
    final map = raw.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    if (res.statusCode < 200 || res.statusCode >= 300 || map['error'] != null) {
      final msg = map['error']?.toString().trim();
      throw VaultSyncException(
        (msg != null && msg.isNotEmpty) ? msg : '$fallbackError (${res.statusCode})',
      );
    }
    return map;
  }

  // ── Owner API ──────────────────────────────────────────────────────────────

  Future<({String token, String expiresAt})> createWorkerInvite({
    bool revokePrevious = false,
  }) async {
    final token = await _requireAccessToken();
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(bearerToken: token),
          body: jsonEncode({
            'action': 'create_invite',
            'revoke_previous': revokePrevious,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not create casual worker invite link');
    final invite = (data['invite'] as Map?) ?? const {};
    return (
      token: (data['token'] ?? '').toString(),
      expiresAt: (invite['expires_at'] ?? '').toString(),
    );
  }

  Future<({List<GroundChecklist> checklists, List<UnifiedProductChecklist> unified})>
      listOwnerBoard() async {
    final token = await _requireAccessToken();
    final res = await _http
        .get(_uri('/checklists'), headers: _headers(bearerToken: token))
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not load ground checklists');
    final rawLists = data['checklists'];
    final rawUnified = data['unified_products'];
    return (
      checklists: rawLists is List
          ? rawLists
              .whereType<Map>()
              .map((m) => GroundChecklist.fromJson(Map<String, dynamic>.from(m)))
              .toList()
          : const <GroundChecklist>[],
      unified: rawUnified is List
          ? rawUnified
              .whereType<Map>()
              .map((m) => UnifiedProductChecklist.fromJson(
                    Map<String, dynamic>.from(m),
                  ))
              .toList()
          : const <UnifiedProductChecklist>[],
    );
  }

  Future<List<GroundChecklist>> listOwnerChecklists() async =>
      (await listOwnerBoard()).checklists;

  Future<GroundChecklist?> syncInvoiceChecklist(
    Invoice invoice, {
    bool reopen = false,
  }) async {
    final token = await _requireAccessToken();
    final res = await _http
        .post(
          _uri('/checklists/sync'),
          headers: _headers(bearerToken: token),
          body: jsonEncode({
            'invoice_id': invoice.id,
            'invoice_number': invoice.number,
            'restaurant_name': invoice.restaurantName,
            'invoice_date': invoice.date,
            if (reopen) 'reopen': true,
            'items': invoice.items.map((it) {
              final normalizedName =
                  ProduceSpellCorrector.autoCorrectProductName(it.desc);
              final normalizedUnit =
                  ProduceSpellCorrector.canonicalUnit(it.unit);
              return {
                'item_name': normalizedName.isNotEmpty
                    ? normalizedName
                    : it.desc,
                'qty': it.qty,
                'unit': normalizedUnit,
              };
            }).toList(),
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not sync invoice checklist');
    if (data['already_completed'] == true || data['checklist'] == null) {
      return null;
    }
    return GroundChecklist.fromJson(
      Map<String, dynamic>.from(data['checklist'] as Map),
    );
  }

  Future<GroundChecklist?> getOwnerChecklist(String checklistId) async {
    final token = await _requireAccessToken();
    final res = await _http
        .get(
          _uri('/checklists/${Uri.encodeComponent(checklistId)}'),
          headers: _headers(bearerToken: token),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not load checklist');
    if (data['checklist'] == null) return null;
    return GroundChecklist.fromJson(
      Map<String, dynamic>.from(data['checklist'] as Map),
    );
  }

  Future<GroundChecklistItem> updateOwnerItemState({
    required String checklistId,
    required String itemId,
    bool? boughtByOwner,
    double? boughtQty,
    String? boughtLocation,
    bool? delegatedToWorker,
    double? delegatedBudget,
    bool? appliedToInvoiceCost,
    bool? loadedByWorker,
    double? loadedQty,
    String? ownerNote,
    bool? unifiedRetired,
    bool? repacked,
    double? shortageQty,
    String? shortageNote,
  }) async {
    final token = await _requireAccessToken();
    final payload = <String, dynamic>{
      'bought_by_owner': ?boughtByOwner,
      'bought_qty': ?boughtQty,
      'bought_location': ?boughtLocation,
      'delegated_to_worker': ?delegatedToWorker,
      'delegated_budget': ?delegatedBudget,
      'applied_to_invoice_cost': ?appliedToInvoiceCost,
      'loaded_by_worker': ?loadedByWorker,
      'loaded_qty': ?loadedQty,
      'owner_note': ownerNote != null
          ? ProduceSpellCorrector.autoCorrectNoteText(ownerNote)
          : null,
      'unified_retired': ?unifiedRetired,
      'repacked': ?repacked,
      'shortage_qty': ?shortageQty,
      'shortage_note': shortageNote != null
          ? ProduceSpellCorrector.autoCorrectNoteText(shortageNote)
          : null,
    }..removeWhere((_, v) => v == null);
    final res = await _http
        .patch(
          _uri(
            '/checklists/${Uri.encodeComponent(checklistId)}/items/${Uri.encodeComponent(itemId)}',
          ),
          headers: _headers(bearerToken: token),
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not update checklist item');
    return GroundChecklistItem.fromJson(
      Map<String, dynamic>.from(data['item'] as Map),
    );
  }

  Future<void> updateOwnerUnifiedProduct({
    required List<String> itemIds,
    bool? boughtByOwner,
    double? boughtQty,
    String? boughtLocation,
    bool? delegatedToWorker,
    bool? loadedByWorker,
    double? loadedQty,
    String? ownerNote,
    bool? unifiedRetired,
  }) async {
    final token = await _requireAccessToken();
    final payload = <String, dynamic>{
      'item_ids': itemIds,
      'bought_by_owner': ?boughtByOwner,
      'bought_qty': ?boughtQty,
      'bought_location': ?boughtLocation,
      'delegated_to_worker': ?delegatedToWorker,
      'loaded_by_worker': ?loadedByWorker,
      'loaded_qty': ?loadedQty,
      'owner_note': ownerNote != null
          ? ProduceSpellCorrector.autoCorrectNoteText(ownerNote)
          : null,
      'unified_retired': ?unifiedRetired,
    }..removeWhere((_, v) => v == null);
    final res = await _http
        .post(
          _uri('/checklists/unified/update'),
          headers: _headers(bearerToken: token),
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 25));
    _decode(res, 'Could not update unified product');
  }

  Future<bool> confirmChecklistDone(String checklistId) async {
    final token = await _requireAccessToken();
    final res = await _http
        .post(
          _uri('/checklists/${Uri.encodeComponent(checklistId)}/complete'),
          headers: _headers(bearerToken: token),
          body: jsonEncode(const {}),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not complete checklist');
    return data['completed'] == true;
  }

  Future<bool> deleteChecklistByInvoice(String invoiceId) async {
    final token = await _requireAccessToken();
    final res = await _http
        .delete(
          _uri('/checklists/by-invoice/${Uri.encodeComponent(invoiceId)}'),
          headers: _headers(bearerToken: token),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not remove deleted invoice checklist');
    return data['deleted'] == true;
  }

  // ── Casual Worker API (Invite-Token Auth) ──────────────────────────────────

  Future<
      ({
        String ownerName,
        String expiresAt,
        List<GroundChecklist> checklists,
        List<UnifiedProductChecklist> unified,
      })> workerListChecklists(String inviteToken) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'list',
            'invite_token': inviteToken.trim(),
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not load ground checklists');
    final raw = data['checklists'];
    final rawUnified = data['unified_products'];
    return (
      ownerName: (data['owner_name'] ?? 'Vero').toString(),
      expiresAt: (data['expires_at'] ?? '').toString(),
      checklists: raw is List
          ? raw
              .whereType<Map>()
              .map((m) => GroundChecklist.fromJson(Map<String, dynamic>.from(m)))
              .toList()
          : const <GroundChecklist>[],
      unified: rawUnified is List
          ? rawUnified
              .whereType<Map>()
              .map((m) => UnifiedProductChecklist.fromJson(
                    Map<String, dynamic>.from(m),
                  ))
              .toList()
          : const <UnifiedProductChecklist>[],
    );
  }

  Future<GroundChecklistItem> workerRecordDelegatedPurchase({
    required String inviteToken,
    required String itemId,
    required String workerName,
    required double amountSpent,
    double? qtyBought,
  }) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'record_delegated_purchase',
            'invite_token': inviteToken.trim(),
            'item_id': itemId,
            'worker_name': workerName.trim(),
            'amount_spent': amountSpent,
            if (qtyBought != null && qtyBought > 0) 'qty_bought': qtyBought,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not save delegated purchase');
    return GroundChecklistItem.fromJson(
      Map<String, dynamic>.from(data['item'] as Map),
    );
  }

  Future<void> workerRecordUnifiedDelegated({
    required String inviteToken,
    required List<String> itemIds,
    required String workerName,
    required double amountSpent,
    double? qtyBought,
  }) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'record_unified_delegated',
            'invite_token': inviteToken.trim(),
            'item_ids': itemIds,
            'worker_name': workerName.trim(),
            'amount_spent': amountSpent,
            if (qtyBought != null && qtyBought > 0) 'qty_bought': qtyBought,
          }),
        )
        .timeout(const Duration(seconds: 25));
    _decode(res, 'Could not save unified delegated purchase');
  }

  Future<GroundChecklistItem> workerSetItemLoaded({
    required String inviteToken,
    required String itemId,
    required String workerName,
    bool? loaded,
    double? loadedQty,
  }) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'mark_loaded',
            'invite_token': inviteToken.trim(),
            'item_id': itemId,
            'worker_name': workerName.trim(),
            'loaded': ?loaded,
            'loaded_qty': ?loadedQty,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not update loading status');
    return GroundChecklistItem.fromJson(
      Map<String, dynamic>.from(data['item'] as Map),
    );
  }

  Future<void> workerSetUnifiedLoaded({
    required String inviteToken,
    required List<String> itemIds,
    required String workerName,
    required double loadedQty,
  }) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'mark_unified_loaded',
            'invite_token': inviteToken.trim(),
            'item_ids': itemIds,
            'worker_name': workerName.trim(),
            'loaded_qty': loadedQty,
          }),
        )
        .timeout(const Duration(seconds: 25));
    _decode(res, 'Could not update unified loading quantity');
  }

  Future<void> workerUpdateItemNote({
    required String inviteToken,
    required String itemId,
    required String workerName,
    required String note,
  }) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'update_note',
            'invite_token': inviteToken.trim(),
            'item_id': itemId,
            'worker_name': workerName.trim(),
            'worker_note': ProduceSpellCorrector.autoCorrectNoteText(note.trim()),
          }),
        )
        .timeout(const Duration(seconds: 25));
    _decode(res, 'Could not save note');
  }

  Future<void> workerUpdateUnifiedNote({
    required String inviteToken,
    required List<String> itemIds,
    required String workerName,
    required String note,
  }) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'update_unified_note',
            'invite_token': inviteToken.trim(),
            'item_ids': itemIds,
            'worker_name': workerName.trim(),
            'worker_note': ProduceSpellCorrector.autoCorrectNoteText(note.trim()),
          }),
        )
        .timeout(const Duration(seconds: 25));
    _decode(res, 'Could not save unified note');
  }

  Future<void> workerMarkRepacked({
    required String inviteToken,
    required String itemId,
    required String workerName,
    required bool repacked,
  }) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'mark_repacked',
            'invite_token': inviteToken.trim(),
            'item_id': itemId,
            'worker_name': workerName.trim(),
            'repacked': repacked,
          }),
        )
        .timeout(const Duration(seconds: 25));
    _decode(res, 'Could not update repack status');
  }

  Future<void> workerReportShortage({
    required String inviteToken,
    required String itemId,
    required String workerName,
    required double shortageQty,
    required String shortageNote,
  }) async {
    final res = await _http
        .post(
          _uri('/worker'),
          headers: _headers(),
          body: jsonEncode({
            'action': 'report_shortage',
            'invite_token': inviteToken.trim(),
            'item_id': itemId,
            'worker_name': workerName.trim(),
            'shortage_qty': shortageQty,
            'shortage_note': ProduceSpellCorrector.autoCorrectNoteText(shortageNote.trim()),
          }),
        )
        .timeout(const Duration(seconds: 25));
    _decode(res, 'Could not save shortage report');
  }
}
