import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/models/models.dart';
import 'supabase_service.dart';

class OscuTaxpayerLookupResult {
  const OscuTaxpayerLookupResult({
    required this.found,
    required this.custmTin,
    required this.sandbox,
    this.taxpayerName = '',
    this.status = '',
    this.message = '',
  });

  final bool found;
  final String custmTin;
  final bool sandbox;
  final String taxpayerName;
  final String status;
  final String message;
}

class OscuFiscalResult {
  const OscuFiscalResult({
    required this.cuInvoiceNumber,
    required this.receiptSignature,
    required this.internalData,
    required this.qrCodeUrl,
    required this.sdcDateTime,
    this.invcNo,
  });

  final String cuInvoiceNumber;
  final String receiptSignature;
  final String internalData;
  final String qrCodeUrl;
  final String sdcDateTime;
  final int? invcNo;
}

class EtimsQrVerifyResult {
  const EtimsQrVerifyResult({
    required this.verified,
    required this.checkedUrl,
    required this.message,
    this.suggestedFixedUrl,
    this.receiptSnippet = '',
  });

  final bool verified;
  final String checkedUrl;
  final String message;
  final String? suggestedFixedUrl;
  final String receiptSnippet;
}

/// Calls the Cloudflare KRA eTIMS OSCU relay (`ttg-kra-oscu`) so KRA CMC
/// credentials remain off mobile devices while returning the signed CU invoice number,
/// sequential `invcNo`, SDC timestamp, and official KRA verification QR URL.
class KraOscuService {
  KraOscuService({
    required this._supabase,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  static const String defaultOscuRelayUrl =
      'https://ttg-kra-oscu.towntreasuregroceries.workers.dev';

  final SupabaseGateway _supabase;
  final http.Client _http;

  String _resolveRelayUrl(KraCompanyProfile profile) {
    final customUrl = profile.oscuRelayUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return customUrl.isNotEmpty ? customUrl : defaultOscuRelayUrl;
  }

  Future<String> _requireAccessToken(KraCompanyProfile profile) async {
    if (!profile.hasValidSellerPin) {
      throw StateError(
        'Set a valid 11-character Company KRA PIN before contacting KRA eTIMS OSCU.',
      );
    }
    final token = await _supabase.getAccessToken();
    if (token == null || token.isEmpty) {
      throw StateError('Sign in first to connect with KRA eTIMS OSCU.');
    }
    return token;
  }

  Future<Map<String, dynamic>> _postJson(
    String url, {
    required String token,
    required Map<String, dynamic> body,
  }) async {
    final res = await _http
        .post(
          Uri.parse(url),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 30));

    final decoded = jsonDecode(res.body);
    if (res.statusCode < 200 || res.statusCode >= 300 || decoded is! Map) {
      final err = decoded is Map
          ? (decoded['error'] ?? decoded['resultMsg'] ?? 'KRA eTIMS request failed.')
          : 'KRA eTIMS request failed (HTTP ${res.statusCode}).';
      throw StateError(err.toString());
    }
    return Map<String, dynamic>.from(decoded);
  }

  OscuFiscalResult _parseFiscalResult(
    Map<String, dynamic> decoded,
    KraCompanyProfile profile,
  ) {
    final data = decoded['data'] is Map
        ? Map<String, dynamic>.from(decoded['data'] as Map)
        : Map<String, dynamic>.from(decoded);

    final rcptSign = (data['rcptSign'] ?? '').toString().trim();
    final intrData = (data['intrData'] ?? data['intrlData'] ?? '').toString().trim();
    final sdcDateTime = (data['sdcDateTime'] ?? data['vsdcRcptPbctDate'] ?? '').toString().trim();
    final invcNo = (decoded['invcNo'] as num?)?.toInt() ??
        (data['invcNo'] as num?)?.toInt() ??
        (data['rcptNo'] as num?)?.toInt();
    final rawCuNo = (decoded['cuInvoiceNumber'] ??
            data['cuInvoiceNumber'] ??
            data['rcptNo'] ??
            '')
        .toString()
        .trim();

    if (rawCuNo.isEmpty || rcptSign.isEmpty) {
      throw StateError(
        'KRA eTIMS did not return a receipt signature or CU invoice number.',
      );
    }

    final explicitQr = (decoded['qrCodeUrl'] ?? data['qrCodeUrl'] ?? '')
        .toString()
        .trim();
    final qrUrl = explicitQr.isNotEmpty
        ? explicitQr
        : KraTaxCalculator.buildEtimsQrUrl(
            sellerKraPin: profile.normalizedSellerPin,
            branchId: profile.etimsBranchId,
            receiptSignature: rcptSign,
            sandbox: profile.oscuSandbox,
          );

    return OscuFiscalResult(
      cuInvoiceNumber: rawCuNo,
      receiptSignature: rcptSign,
      internalData: intrData,
      qrCodeUrl: qrUrl,
      sdcDateTime: sdcDateTime,
      invcNo: invcNo,
    );
  }

  Future<OscuFiscalResult> submitSalesInvoice({
    required Invoice invoice,
    required KraCompanyProfile profile,
    Restaurant? buyer,
  }) async {
    final token = await _requireAccessToken(profile);
    final relayUrl = _resolveRelayUrl(profile);
    final payload = KraTaxCalculator.buildOscuSalesPayload(
      invoice: invoice,
      profile: profile,
      buyer: buyer,
      sequentialInvcNo: invoice.etimsInvcNo ?? 0,
    );

    final decoded = await _postJson(
      '$relayUrl/oscu/sales',
      token: token,
      body: {
        'sandbox': profile.oscuSandbox,
        'cuSerial': profile.cuSerialNumber.trim(),
        'saveTrnsSalesReq': payload,
      },
    );
    return _parseFiscalResult(decoded, profile);
  }

  Future<OscuFiscalResult> submitCreditNote({
    required Invoice originalInvoice,
    required KraCompanyProfile profile,
    Restaurant? buyer,
    String refundReasonCode = '01',
  }) async {
    final token = await _requireAccessToken(profile);
    final relayUrl = _resolveRelayUrl(profile);
    final origNo = originalInvoice.etimsInvcNo ?? 0;
    if (origNo <= 0) {
      throw StateError(
        'A Credit Note requires the original OSCU invoice sequence number.',
      );
    }
    final payload = KraTaxCalculator.buildOscuSalesPayload(
      invoice: originalInvoice,
      profile: profile,
      buyer: buyer,
      isCreditNote: true,
      originalInvcNo: origNo,
      refundReasonCode: refundReasonCode,
    );

    final decoded = await _postJson(
      '$relayUrl/oscu/credit-note',
      token: token,
      body: {
        'sandbox': profile.oscuSandbox,
        'cuSerial': profile.cuSerialNumber.trim(),
        'originalInvcNo': origNo,
        'saveTrnsSalesReq': payload,
      },
    );
    return _parseFiscalResult(decoded, profile);
  }

  Future<Map<String, dynamic>> initializeDevice({
    required KraCompanyProfile profile,
  }) async {
    final token = await _requireAccessToken(profile);
    final relayUrl = _resolveRelayUrl(profile);
    final serial = profile.cuSerialNumber.trim();
    if (serial.isEmpty) {
      throw StateError('Enter your OSCU Device Serial first before initializing.');
    }
    return _postJson(
      '$relayUrl/oscu/init',
      token: token,
      body: {
        'sandbox': profile.oscuSandbox,
        'tin': profile.normalizedSellerPin,
        'bhfId': profile.etimsBranchId.trim().isEmpty ? '00' : profile.etimsBranchId.trim(),
        'dvcSrlNo': serial,
      },
    );
  }

  Future<Map<String, dynamic>> syncProduceCategories({
    required KraCompanyProfile profile,
  }) async {
    final token = await _requireAccessToken(profile);
    final relayUrl = _resolveRelayUrl(profile);
    final categories = KraTaxCalculator.coreOscuCategories
        .map((c) => {
              'itemCd': c.itemCd,
              'itemClsCd': c.itemClsCd,
              'itemNm': c.label,
              'taxTyCd': !profile.vatRegistered
                  ? 'D'
                  : (c.itemCd == 'TTG-TAX-16' ? 'B' : 'A'),
            })
        .toList();
    return _postJson(
      '$relayUrl/oscu/items/sync',
      token: token,
      body: {
        'sandbox': profile.oscuSandbox,
        'tin': profile.normalizedSellerPin,
        'bhfId': profile.etimsBranchId.trim().isEmpty ? '00' : profile.etimsBranchId.trim(),
        'items': categories,
      },
    );
  }

  /// Queries KRA `/selectCustomer` via `ttg-kra-oscu` to verify that a buyer KRA PIN
  /// is real and returns the official KRA-registered legal name for name-matching.
  Future<OscuTaxpayerLookupResult> verifyCustomerKraPin({
    required String customerPin,
    required KraCompanyProfile profile,
  }) async {
    final cleanCustPin = Restaurant.normalizeKraPin(customerPin);
    if (!Restaurant.isValidKraPin(cleanCustPin)) {
      throw StateError(
        'Enter a valid 11-character Kenyan KRA PIN (e.g. P051234567X).',
      );
    }
    final token = await _requireAccessToken(profile);
    final relayUrl = _resolveRelayUrl(profile);
    final decoded = await _postJson(
      '$relayUrl/oscu/customer/verify',
      token: token,
      body: {
        'sandbox': profile.oscuSandbox,
        'tin': profile.normalizedSellerPin,
        'bhfId': profile.etimsBranchId.trim().isEmpty ? '00' : profile.etimsBranchId.trim(),
        'custmTin': cleanCustPin,
      },
    );
    return OscuTaxpayerLookupResult(
      found: decoded['found'] == true,
      custmTin: cleanCustPin,
      sandbox: decoded['sandbox'] == true,
      taxpayerName: (decoded['taxprNm'] ?? '').toString().trim(),
      status: (decoded['status'] ?? '').toString().trim(),
      message: (decoded['message'] ?? '').toString().trim(),
    );
  }

  /// Sends an HTTP GET to a KRA eTIMS verification QR URL (`etims.kra.go.ke` /
  /// `etims-sbx.kra.go.ke`) to verify whether KRA confirms the receipt live.
  ///
  /// When an `indexEtimsInvoiceData` or hyphenated signature link fails with
  /// KRA's *"could not be verified"* page, automatically probes the normalized
  /// `indexEtimsReceiptData` URL and returns it in `suggestedFixedUrl` if valid.
  Future<EtimsQrVerifyResult> verifyEtimsQrUrl(String rawUrl) async {
    final cleanUrl = rawUrl.trim();
    if (cleanUrl.isEmpty) {
      return const EtimsQrVerifyResult(
        verified: false,
        checkedUrl: '',
        message: 'Enter or import a KRA Receipt Signature / QR link first.',
      );
    }
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        (uri.host != 'etims.kra.go.ke' && uri.host != 'etims-sbx.kra.go.ke')) {
      return EtimsQrVerifyResult(
        verified: false,
        checkedUrl: cleanUrl,
        message:
            'QR link must start with https://etims.kra.go.ke/ or https://etims-sbx.kra.go.ke/.',
      );
    }

    Future<({bool valid, String snippet, String errorMsg})> probe(Uri u) async {
      final res = await _http.get(u).timeout(const Duration(seconds: 12));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (
          valid: false,
          snippet: '',
          errorMsg: 'KRA server returned HTTP ${res.statusCode}.',
        );
      }
      final cleanText = res.body
          .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll('&nbsp;', ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final lower = cleanText.toLowerCase();
      if (lower.contains('could not be verified at this time') ||
          lower.contains('contact the supplier to confirm')) {
        return (
          valid: false,
          snippet: cleanText,
          errorMsg:
              'KRA could not verify that link. Make sure the link uses indexEtimsReceiptData, https://etims.kra.go.ke (live), and a signature without hyphens.',
        );
      }
      if (lower.contains('scu information') ||
          lower.contains('invoice number') ||
          lower.contains('receipt signature') ||
          lower.contains('kracu')) {
        return (
          valid: true,
          snippet: cleanText.length > 260
              ? '${cleanText.substring(0, 260)}...'
              : cleanText,
          errorMsg: '',
        );
      }
      return (
        valid: false,
        snippet: cleanText,
        errorMsg: 'Unexpected response from KRA verification portal.',
      );
    }

    try {
      final first = await probe(uri);
      if (first.valid) {
        return EtimsQrVerifyResult(
          verified: true,
          checkedUrl: cleanUrl,
          message: 'Verified live on KRA eTIMS portal!',
          receiptSnippet: first.snippet,
        );
      }

      // Build normalized Live Portal candidate (`indexEtimsReceiptData` + no hyphens)
      final dataParam = uri.queryParameters['Data'] ?? '';
      if (dataParam.isNotEmpty) {
        final normalizedData = dataParam.replaceAll(RegExp(r'[\s\-]+'), '');
        final candidate = Uri(
          scheme: 'https',
          host: uri.host == 'etims-sbx.kra.go.ke'
              ? 'etims.kra.go.ke'
              : uri.host,
          path: '/common/link/etims/receipt/indexEtimsReceiptData',
          queryParameters: {'Data': normalizedData},
        );
        if (candidate.toString() != cleanUrl) {
          final fallback = await probe(candidate);
          if (fallback.valid) {
            return EtimsQrVerifyResult(
              verified: false,
              checkedUrl: cleanUrl,
              suggestedFixedUrl: candidate.toString(),
              message:
                  'Found working Live KRA Portal link! Tap Fix & Apply to update the QR URL.',
              receiptSnippet: fallback.snippet,
            );
          }
        }
      }

      return EtimsQrVerifyResult(
        verified: false,
        checkedUrl: cleanUrl,
        message: first.errorMsg,
        receiptSnippet: first.snippet,
      );
    } catch (_) {
      return EtimsQrVerifyResult(
        verified: false,
        checkedUrl: cleanUrl,
        message:
            'Could not reach etims.kra.go.ke right now. Check internet connection and try again.',
      );
    }
  }
}
