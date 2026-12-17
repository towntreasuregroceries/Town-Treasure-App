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
    this.suggestedFixedSignature,
    this.receiptSnippet = '',
  });

  final bool verified;
  final String checkedUrl;
  final String message;
  final String? suggestedFixedUrl;
  final String? suggestedFixedSignature;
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

    Future<({bool valid, String snippet, String errorMsg, bool networkError})> probe(
      Uri u,
    ) async {
      try {
        final res = await _http.get(
          u,
          headers: const {
            'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
          },
        ).timeout(const Duration(seconds: 20));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          return (
            valid: false,
            snippet: '',
            errorMsg: 'KRA server returned HTTP ${res.statusCode}.',
            networkError: false,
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
            networkError: false,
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
            networkError: false,
          );
        }
        return (
          valid: false,
          snippet: cleanText,
          errorMsg: 'Unexpected response from KRA verification portal.',
          networkError: false,
        );
      } catch (_) {
        return (
          valid: false,
          snippet: '',
          errorMsg:
              'Could not reach etims.kra.go.ke right now. Check internet connection and try again.',
          networkError: true,
        );
      }
    }

    final first = await probe(uri);
    if (first.valid) {
      return EtimsQrVerifyResult(
        verified: true,
        checkedUrl: cleanUrl,
        message: 'Verified live on KRA eTIMS portal!',
        receiptSnippet: first.snippet,
      );
    }
    if (first.networkError) {
      return EtimsQrVerifyResult(
        verified: false,
        checkedUrl: cleanUrl,
        message: first.errorMsg,
      );
    }

    // Build normalized Live Portal candidate (`indexEtimsReceiptData` + no hyphens)
    // plus common OCR-confusable swaps (`1<->I`, `0<->O`, `7<->T`, `5<->S`, `8<->B`, `2<->Z`, `6<->G`).
    final dataParam = uri.queryParameters['Data'] ?? '';
    if (dataParam.isNotEmpty) {
      final normalizedData = dataParam.replaceAll(RegExp(r'[\s\-]+'), '');
      final baseHost = uri.host == 'etims-sbx.kra.go.ke'
          ? 'etims.kra.go.ke'
          : uri.host;

      Uri buildPortalUri(String data) => Uri(
            scheme: 'https',
            host: baseHost,
            path: '/common/link/etims/receipt/indexEtimsReceiptData',
            queryParameters: {'Data': data},
          );

      final candidate = buildPortalUri(normalizedData);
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

      // If Data starts with 11-char PIN + 2-char branch (13 chars) + 16-char sig
      if (normalizedData.length == 29) {
        final prefix = normalizedData.substring(0, 13);
        final sig = normalizedData.substring(13).toUpperCase();
        final variants = _buildConfusableSignatureVariants(sig, maxCount: 24);
        // Probe in small batches of 4 so KRA WAF never drops parallel bursts,
        // and stop immediately on the first verified match.
        for (var start = 0; start < variants.length; start += 4) {
          final chunk = variants.sublist(
            start,
            (start + 4) > variants.length ? variants.length : start + 4,
          );
          final results = await Future.wait(
            chunk.map((vSig) async {
              final u = buildPortalUri('$prefix$vSig');
              final r = await probe(u);
              return (sig: vSig, url: u.toString(), res: r);
            }),
          );
          for (final hit in results) {
            if (hit.res.valid) {
              final formattedSig =
                  KraTaxCalculator.formatReceiptSignatureForDisplay(hit.sig);
              return EtimsQrVerifyResult(
                verified: false,
                checkedUrl: cleanUrl,
                suggestedFixedUrl: hit.url,
                suggestedFixedSignature: formattedSig,
                message:
                    'Found verified KRA match ($formattedSig)! Tap Fix & Apply to update.',
                receiptSnippet: hit.res.snippet,
              );
            }
          }
        }
      }
    }

    return EtimsQrVerifyResult(
      verified: false,
      checkedUrl: cleanUrl,
      message: first.errorMsg,
      receiptSnippet: first.snippet,
    );
  }

  static List<String> _buildConfusableSignatureVariants(
    String sig, {
    int maxCount = 24,
  }) {
    const swaps = <String, String>{
      '1': 'I',
      'I': '1',
      '0': 'O',
      'O': '0',
      '7': 'T',
      'T': '7',
      '5': 'S',
      'S': '5',
      '8': 'B',
      'B': '8',
      '2': 'Z',
      'Z': '2',
      '6': 'G',
      'G': '6',
    };
    final out = <String>[];
    final seen = <String>{sig};
    final singleEditIndices = <int>[];

    // Priority 1: single-character swaps, prioritizing common font confusions
    // (`1/0/7/T/I/O`), then `5/8/2/6/S/B/Z/G`.
    for (final priorityGroup in const [
      {'1', '0', '7', 'T'},
      {'I', 'O'},
      {'5', '8', '2', '6'},
      {'S', 'B', 'Z', 'G'},
    ]) {
      for (var i = 0; i < sig.length; i++) {
        final ch = sig[i];
        if (!priorityGroup.contains(ch)) continue;
        final alt = swaps[ch];
        if (alt == null) continue;
        singleEditIndices.add(i);
        final next = '${sig.substring(0, i)}$alt${sig.substring(i + 1)}';
        if (seen.add(next)) {
          out.add(next);
          if (out.length >= maxCount) return out;
        }
      }
    }

    // Priority 2: 2-character combinations among confusable positions (e.g. `10YS` -> `IOYS`).
    for (var a = 0; a < singleEditIndices.length; a++) {
      for (var b = a + 1; b < singleEditIndices.length; b++) {
        final i = singleEditIndices[a];
        final j = singleEditIndices[b];
        final altI = swaps[sig[i]];
        final altJ = swaps[sig[j]];
        if (altI == null || altJ == null) continue;
        final chars = sig.split('');
        chars[i] = altI;
        chars[j] = altJ;
        final next = chars.join();
        if (seen.add(next)) {
          out.add(next);
          if (out.length >= maxCount) return out;
        }
      }
    }
    return out;
  }
}
