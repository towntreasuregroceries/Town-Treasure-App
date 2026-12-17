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

  Future<List<GroundChecklist>> listOwnerChecklists() async {
    final token = await _requireAccessToken();
    final res = await _http
        .get(_uri('/checklists'), headers: _headers(bearerToken: token))
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not load ground checklists');
    final raw = data['checklists'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => GroundChecklist.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<GroundChecklist> syncInvoiceChecklist(Invoice invoice) async {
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
            'items': invoice.items
                .map((it) => {
                      'item_name': it.desc,
                      'qty': it.qty,
                      'unit': it.unit,
                    })
                .toList(),
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not sync invoice checklist');
    return GroundChecklist.fromJson(
      Map<String, dynamic>.from(data['checklist'] as Map),
    );
  }

  Future<GroundChecklistItem> updateOwnerItemState({
    required String checklistId,
    required String itemId,
    bool? boughtByOwner,
    bool? delegatedToWorker,
    double? delegatedBudget,
    bool? appliedToInvoiceCost,
    bool? loadedByWorker,
  }) async {
    final token = await _requireAccessToken();
    final payload = <String, dynamic>{
      if (boughtByOwner != null) 'bought_by_owner': boughtByOwner,
      if (delegatedToWorker != null) 'delegated_to_worker': delegatedToWorker,
      if (delegatedBudget != null) 'delegated_budget': delegatedBudget,
      if (appliedToInvoiceCost != null)
        'applied_to_invoice_cost': appliedToInvoiceCost,
      if (loadedByWorker != null) 'loaded_by_worker': loadedByWorker,
    };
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

  Future<({String ownerName, String expiresAt, List<GroundChecklist> checklists})>
      workerListChecklists(String inviteToken) async {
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
    final lists = raw is List
        ? raw
            .whereType<Map>()
            .map((m) => GroundChecklist.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : const <GroundChecklist>[];
    return (
      ownerName: (data['owner_name'] ?? 'Vero').toString(),
      expiresAt: (data['expires_at'] ?? '').toString(),
      checklists: lists,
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

  Future<GroundChecklistItem> workerSetItemLoaded({
    required String inviteToken,
    required String itemId,
    required String workerName,
    required bool loaded,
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
            'loaded': loaded,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = _decode(res, 'Could not update loading status');
    return GroundChecklistItem.fromJson(
      Map<String, dynamic>.from(data['item'] as Map),
    );
  }
}
