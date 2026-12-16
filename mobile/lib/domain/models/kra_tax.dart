import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'expense.dart';
import 'invoice.dart';
import 'invoice_line_item.dart';
import 'restaurant.dart';

/// Kenyan VAT tax classifications per invoice line item.
enum KraTaxRate {
  exempt('exempt', 'VAT Exempt', 0.0),
  zeroRated('zero_rated', 'Zero-Rated (0%)', 0.0),
  standard16('standard_16', 'Standard VAT (16%)', 0.16);

  const KraTaxRate(this.code, this.label, this.rate);
  final String code;
  final String label;
  final double rate;

  static KraTaxRate fromCode(String? raw, {KraTaxRate fallback = KraTaxRate.exempt}) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final value in KraTaxRate.values) {
      if (value.code == norm) return value;
    }
    return fallback;
  }
}

/// Controls whether line prices entered already include 16% VAT or add 16% VAT on top.
enum KraVatMode {
  inclusive('inclusive', 'VAT Inclusive'),
  exclusive('exclusive', 'VAT Exclusive');

  const KraVatMode(this.code, this.label);
  final String code;
  final String label;

  static KraVatMode fromCode(String? raw) {
    return (raw ?? '').trim().toLowerCase() == 'exclusive'
        ? KraVatMode.exclusive
        : KraVatMode.inclusive;
  }
}

/// Company KRA tax & eTIMS OSCU configuration stored inside `VaultSettings` (`kraProfile`).
class KraCompanyProfile {
  const KraCompanyProfile({
    this.sellerKraPin = '',
    this.vatNumber = '',
    this.vatRegistered = true,
    this.defaultTaxRate = KraTaxRate.exempt,
    this.defaultVatMode = KraVatMode.inclusive,
    this.cuSerialNumber = '',
    this.etimsBranchId = '00',
    this.oscuSandbox = true,
    this.oscuRelayUrl = '',
    this.setupLockSalt = '',
    this.setupLockHash = '',
    this.updatedAt,
  });

  final String sellerKraPin;
  final String vatNumber;
  final bool vatRegistered;
  final KraTaxRate defaultTaxRate;
  final KraVatMode defaultVatMode;
  final String cuSerialNumber;
  final String etimsBranchId;
  final bool oscuSandbox;
  final String oscuRelayUrl;
  final String setupLockSalt;
  final String setupLockHash;
  final String? updatedAt;

  bool get isSetupPasswordProtected => setupLockHash.trim().isNotEmpty;

  static String generateSetupSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64Url.encode(bytes);
  }

  static String hashSetupPassword(String password, String salt) {
    List<int> digest = utf8.encode('$salt:${password.trim()}');
    for (var i = 0; i < 4096; i++) {
      digest = sha256.convert(digest).bytes;
    }
    return base64Url.encode(digest);
  }

  bool verifySetupPassword(String candidate) {
    if (!isSetupPasswordProtected) return true;
    final actual = hashSetupPassword(candidate, setupLockSalt);
    if (actual.length != setupLockHash.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual.codeUnitAt(i) ^ setupLockHash.codeUnitAt(i);
    }
    return diff == 0;
  }

  String get normalizedSellerPin => Restaurant.normalizeKraPin(sellerKraPin);
  bool get hasValidSellerPin =>
      normalizedSellerPin.isNotEmpty &&
      Restaurant.isValidKraPin(normalizedSellerPin);

  factory KraCompanyProfile.fromJson(Map<String, dynamic> json) {
    return KraCompanyProfile(
      sellerKraPin: (json['sellerKraPin'] ?? '').toString(),
      vatNumber: (json['vatNumber'] ?? '').toString(),
      vatRegistered: json['vatRegistered'] != false,
      defaultTaxRate: KraTaxRate.fromCode(json['defaultTaxRate']?.toString()),
      defaultVatMode: KraTaxRate.values.isNotEmpty
          ? KraVatMode.fromCode(json['defaultVatMode']?.toString())
          : KraVatMode.inclusive,
      cuSerialNumber: (json['cuSerialNumber'] ?? '').toString(),
      etimsBranchId: (json['etimsBranchId'] ?? '00').toString(),
      oscuSandbox: json['oscuSandbox'] != false,
      oscuRelayUrl: (json['oscuRelayUrl'] ?? '').toString(),
      setupLockSalt: (json['setupLockSalt'] ?? '').toString(),
      setupLockHash: (json['setupLockHash'] ?? '').toString(),
      updatedAt: json['updatedAt']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'sellerKraPin': normalizedSellerPin,
      'vatNumber': vatNumber.trim().toUpperCase(),
      'vatRegistered': vatRegistered,
      'defaultTaxRate': defaultTaxRate.code,
      'defaultVatMode': defaultVatMode.code,
      'cuSerialNumber': cuSerialNumber.trim().toUpperCase(),
      'etimsBranchId': etimsBranchId.trim().isEmpty ? '00' : etimsBranchId.trim(),
      'oscuSandbox': oscuSandbox,
      if (oscuRelayUrl.trim().isNotEmpty)
        'oscuRelayUrl': oscuRelayUrl.trim().replaceAll(RegExp(r'/+$'), ''),
      if (setupLockSalt.trim().isNotEmpty) 'setupLockSalt': setupLockSalt.trim(),
      if (setupLockHash.trim().isNotEmpty) 'setupLockHash': setupLockHash.trim(),
      if (updatedAt != null) 'updatedAt': updatedAt,
    };
  }

  KraCompanyProfile copyWith({
    String? sellerKraPin,
    String? vatNumber,
    bool? vatRegistered,
    KraTaxRate? defaultTaxRate,
    KraVatMode? defaultVatMode,
    String? cuSerialNumber,
    String? etimsBranchId,
    bool? oscuSandbox,
    String? oscuRelayUrl,
    String? setupLockSalt,
    String? setupLockHash,
    String? updatedAt,
  }) {
    return KraCompanyProfile(
      sellerKraPin: sellerKraPin ?? this.sellerKraPin,
      vatNumber: vatNumber ?? this.vatNumber,
      vatRegistered: vatRegistered ?? this.vatRegistered,
      defaultTaxRate: defaultTaxRate ?? this.defaultTaxRate,
      defaultVatMode: defaultVatMode ?? this.defaultVatMode,
      cuSerialNumber: cuSerialNumber ?? this.cuSerialNumber,
      etimsBranchId: etimsBranchId ?? this.etimsBranchId,
      oscuSandbox: oscuSandbox ?? this.oscuSandbox,
      oscuRelayUrl: oscuRelayUrl ?? this.oscuRelayUrl,
      setupLockSalt: setupLockSalt ?? this.setupLockSalt,
      setupLockHash: setupLockHash ?? this.setupLockHash,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class KraLineTaxBreakdown {
  const KraLineTaxBreakdown({
    required this.rate,
    required this.netAmount,
    required this.vatAmount,
    required this.grossAmount,
  });

  final KraTaxRate rate;
  final double netAmount;
  final double vatAmount;
  final double grossAmount;
}

class KraInvoiceTaxSummary {
  const KraInvoiceTaxSummary({
    required this.exemptTotal,
    required this.zeroRatedTotal,
    required this.taxableNetTotal,
    required this.outputVatTotal,
    required this.subtotalNet,
    required this.grandTotalWithVat,
    required this.hasTaxableVatLines,
  });

  final double exemptTotal;
  final double zeroRatedTotal;
  final double taxableNetTotal;
  final double outputVatTotal;
  final double subtotalNet;
  final double grandTotalWithVat;
  final bool hasTaxableVatLines;
}

class KraMonthlyVat3Summary {
  const KraMonthlyVat3Summary({
    required this.month,
    required this.invoiceCount,
    required this.vatInvoiceCount,
    required this.exemptSalesTotal,
    required this.zeroRatedSalesTotal,
    required this.taxableNetSalesTotal,
    required this.outputVatTotal,
    required this.inputVatTotal,
    required this.netVatPayable,
    required this.filingDeadline,
    required this.invoicesMissingClientPin,
    this.creditNoteCount = 0,
    this.creditNoteTotal = 0.0,
  });

  final String month;
  final int invoiceCount;
  final int vatInvoiceCount;
  final double exemptSalesTotal;
  final double zeroRatedSalesTotal;
  final double taxableNetSalesTotal;
  final double outputVatTotal;
  final double inputVatTotal;
  final double netVatPayable;
  final DateTime filingDeadline;
  final List<Invoice> invoicesMissingClientPin;
  final int creditNoteCount;
  final double creditNoteTotal;
}

/// Broad KRA UNSPSC category mapping so daily fresh produce items never need manual
/// individual product registration while keeping KRA `saveTrnsSalesOsdc` valid.
class KraOscuCategory {
  const KraOscuCategory({
    required this.itemCd,
    required this.itemClsCd,
    required this.label,
  });

  final String itemCd;
  final String itemClsCd;
  final String label;
}

/// Pure Kenyan VAT3, smart produce-vs-VAT exception heuristics, and KRA OSCU helpers.
class KraTaxCalculator {
  KraTaxCalculator._();

  static const List<String> defaultTaxableGroceryKeywords = [
    'cooking oil',
    'vegetable oil',
    'sunflower oil',
    'olive oil',
    'corn oil',
    'margarine',
    'butter',
    'cheese',
    'yoghurt',
    'yogurt',
    'sugar',
    'sauce',
    'ketchup',
    'mayonnaise',
    'vinegar',
    'foil',
    'cling film',
    'packaging',
    'serviette',
    'napkin',
    'tissue',
    'detergent',
    'soap',
    'bleach',
    'soda',
    'juice',
    'bottled water',
    'charcoal',
    'salt',
    'pasta',
    'spaghetti',
    'noodles',
    'jam',
    'honey',
    'coffee',
    'tea leaves',
    'cream',
    'royco',
    'baking',
    'mustard',
  ];

  static const List<KraOscuCategory> coreOscuCategories = [
    KraOscuCategory(itemCd: 'TTG-VEG-01', itemClsCd: '5040150000', label: 'Fresh Vegetables'),
    KraOscuCategory(itemCd: 'TTG-FRT-01', itemClsCd: '5030150000', label: 'Fresh Fruits'),
    KraOscuCategory(itemCd: 'TTG-HRB-01', itemClsCd: '5040560000', label: 'Fresh Herbs & Spices'),
    KraOscuCategory(itemCd: 'TTG-ROT-01', itemClsCd: '5040570000', label: 'Roots & Tubers'),
    KraOscuCategory(itemCd: 'TTG-TAX-16', itemClsCd: '5015150000', label: 'Taxable Groceries & Oils'),
    KraOscuCategory(itemCd: 'TTG-FEE-01', itemClsCd: '7810220000', label: 'Delivery & Handling'),
  ];

  /// Official KRA eTIMS OSCU Credit Note / Refund Reason Codes (`rfdRsnCd`).
  static const Map<String, String> creditNoteReasonCodes = {
    '01': '01 · Missing Quantity',
    '02': '02 · Wrong Price / Missing Data',
    '03': '03 · Damaged Goods',
    '04': '04 · Wasted / Spoiled Produce',
    '05': '05 · Raw Material Shortage',
    '06': '06 · Customer Refund / Cancellation',
  };

  static double _round2(double value) => (value * 100).roundToDouble() / 100;

  /// Suggests a KRA VAT rate using self-learning exception keywords plus company defaults.
  /// Unprocessed agricultural produce stays `exempt` unless matched by 16% keywords.
  static KraTaxRate suggestTaxRate(
    String desc, {
    KraCompanyProfile profile = const KraCompanyProfile(),
    List<String> learnedKeywords = const [],
  }) {
    if (!profile.vatRegistered) return KraTaxRate.exempt;
    final norm = desc.trim().toLowerCase();
    if (norm.isNotEmpty) {
      for (final kw in learnedKeywords) {
        final k = kw.trim().toLowerCase();
        if (k.length >= 3 && norm.contains(k)) return KraTaxRate.standard16;
      }
      for (final kw in defaultTaxableGroceryKeywords) {
        if (norm.contains(kw)) return KraTaxRate.standard16;
      }
    }
    return profile.defaultTaxRate;
  }

  /// Normalizes a product name into a clean lowercase keyword for self-learning 16% VAT rules.
  static String normalizeTaxableKeyword(String rawDesc) {
    final cleaned = rawDesc
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'^st[mt\d-]*\s*·\s*'), '')
        .replaceAll(RegExp(r'^ttg-\d+\s*·\s*'), '')
        .replaceAll(RegExp(r'\b\d+(?:\.\d+)?\s*(?:kgs?|g|l|ltrs?|pcs?|crates?)\b'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned;
  }

  static KraOscuCategory mapProduceCategory(String desc, KraTaxRate rate) {
    final d = desc.toLowerCase();
    if (rate == KraTaxRate.standard16) {
      return coreOscuCategories[4]; // TTG-TAX-16
    }
    if (RegExp(r'\b(potato|potatoes|waru|sweet potato|cassava|arrow|yam|carrot|beet|ginger|garlic|onion|shallot)\b')
        .hasMatch(d)) {
      return coreOscuCategories[3]; // TTG-ROT-01
    }
    if (RegExp(r'\b(apple|mango|orange|banana|pineapple|melon|watermelon|pawpaw|papaya|passion|lemon|lime|avocado|strawberry|grape|pear|plum|peach|kiwi|berry)\b')
        .hasMatch(d)) {
      return coreOscuCategories[1]; // TTG-FRT-01
    }
    if (RegExp(r'\b(dhania|coriander|parsley|rosemary|mint|basil|thyme|sage|chives|dill|oregano)\b')
        .hasMatch(d)) {
      return coreOscuCategories[2]; // TTG-HRB-01
    }
    return coreOscuCategories[0]; // TTG-VEG-01
  }

  static String mapUnitCode(String unit) {
    final u = unit.trim().toLowerCase();
    if (u.startsWith('l') || u.contains('ltr') || u.contains('litre')) return 'LTR';
    if (u.startsWith('crate') || u.startsWith('box') || u.startsWith('carton')) return 'BX';
    if (u.startsWith('bag') || u.startsWith('sack')) return 'BG';
    if (u.startsWith('pc') || u == 'each' || u.startsWith('bunch') || u.startsWith('tray')) {
      return 'U';
    }
    return 'KG';
  }

  static KraLineTaxBreakdown computeLineBreakdown(
    InvoiceLineItem item, {
    required KraVatMode vatMode,
    KraTaxRate defaultRate = KraTaxRate.exempt,
  }) {
    final rate = KraTaxRate.fromCode(item.taxRate, fallback: defaultRate);
    final rawTotal = item.total;
    if (rate != KraTaxRate.standard16) {
      return KraLineTaxBreakdown(
        rate: rate,
        netAmount: _round2(rawTotal),
        vatAmount: 0.0,
        grossAmount: _round2(rawTotal),
      );
    }

    if (vatMode == KraVatMode.exclusive) {
      final net = _round2(rawTotal);
      final vat = _round2(rawTotal * 0.16);
      return KraLineTaxBreakdown(
        rate: rate,
        netAmount: net,
        vatAmount: vat,
        grossAmount: _round2(net + vat),
      );
    }

    // VAT Inclusive (16 / 116)
    final gross = _round2(rawTotal);
    final net = _round2(rawTotal / 1.16);
    final vat = _round2(gross - net);
    return KraLineTaxBreakdown(
      rate: rate,
      netAmount: net,
      vatAmount: vat,
      grossAmount: gross,
    );
  }

  /// Splits an invoice cleanly into VAT-Exempt, 0% Zero-Rated, 16% Net, and Output VAT.
  /// Delivery/other charges are treated as VAT-exempt ancillary fees.
  static KraInvoiceTaxSummary computeInvoiceTaxSummary(
    Invoice invoice, {
    KraCompanyProfile profile = const KraCompanyProfile(),
  }) {
    final vatMode = KraVatMode.fromCode(
      invoice.vatMode ?? profile.defaultVatMode.code,
    );
    final fallbackRate =
        profile.vatRegistered ? profile.defaultTaxRate : KraTaxRate.exempt;

    var exempt = 0.0;
    var zeroRated = 0.0;
    var taxableNet = 0.0;
    var outputVat = 0.0;
    var hasTaxable = false;

    for (final item in invoice.items) {
      // Non-VAT taxpayers (Tax Code D) NEVER charge or back-out 16% VAT even if
      // a legacy line item still carries `taxRate: 'standard16'`.
      if (!profile.vatRegistered) {
        exempt += _round2(item.total);
        continue;
      }
      final line = computeLineBreakdown(
        item,
        vatMode: vatMode,
        defaultRate: fallbackRate,
      );
      switch (line.rate) {
        case KraTaxRate.exempt:
          exempt += line.netAmount;
        case KraTaxRate.zeroRated:
          zeroRated += line.netAmount;
        case KraTaxRate.standard16:
          hasTaxable = true;
          taxableNet += line.netAmount;
          outputVat += line.vatAmount;
      }
    }

    final extraFees = _round2(invoice.deliveryCost + invoice.otherCost);
    if (invoice.items.isEmpty && invoice.totalSell > 0) {
      final fallbackBase = _round2(invoice.totalSell - extraFees);
      if (fallbackBase > 0) {
        exempt += fallbackBase;
      }
    }
    exempt += extraFees;

    final subtotalNet = _round2(exempt + zeroRated + taxableNet);
    final cleanOutputVat = _round2(outputVat);

    return KraInvoiceTaxSummary(
      exemptTotal: _round2(exempt),
      zeroRatedTotal: _round2(zeroRated),
      taxableNetTotal: _round2(taxableNet),
      outputVatTotal: cleanOutputVat,
      subtotalNet: subtotalNet,
      grandTotalWithVat: _round2(subtotalNet + cleanOutputVat),
      hasTaxableVatLines: hasTaxable,
    );
  }

  /// Returns Kenyan VAT3 filing deadline: 20th of the month following [monthYm].
  static DateTime filingDeadlineForMonth(String monthYm) {
    final parts = monthYm.split('-');
    if (parts.length == 2) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (y != null && m != null && m >= 1 && m <= 12) {
        final nextMonth = m == 12 ? 1 : m + 1;
        final nextYear = m == 12 ? y + 1 : y;
        return DateTime(nextYear, nextMonth, 20);
      }
    }
    final now = DateTime.now();
    return DateTime(now.year, now.month, 20);
  }

  /// Aggregates monthly Output VAT, Exempt Produce Sales, Input VAT, and unique hotels missing KRA PINs.
  /// Incorporates saved [monthlyEtimsRecords] without double counting underlying invoices.
  static KraMonthlyVat3Summary computeMonthlySummary({
    required String monthYm,
    required List<Invoice> invoices,
    required List<Expense> expenses,
    required List<Restaurant> restaurants,
    KraCompanyProfile profile = const KraCompanyProfile(),
    List<MonthlyClientEtims> monthlyEtimsRecords = const [],
  }) {
    final monthInvoices = invoices
        .where((inv) => !inv.isDraft && inv.date.startsWith(monthYm))
        .toList();

    final monthlyByInvoiceId = <String, MonthlyClientEtims>{};
    for (final rec in monthlyEtimsRecords) {
      if (rec.month == monthYm && (rec.hasQr || rec.cuInvoiceNumber.isNotEmpty)) {
        for (final id in rec.invoiceIds) {
          monthlyByInvoiceId[id] = rec;
        }
      }
    }

    var exempt = 0.0;
    var zeroRated = 0.0;
    var taxableNet = 0.0;
    var outputVat = 0.0;
    var vatInvCount = 0;
    var activeInvoiceCount = 0;
    var creditNoteCount = 0;
    var creditNoteTotal = 0.0;
    final missingPins = <Invoice>[];
    final seenMissingClientKeys = <String>{};
    final appliedMonthlyIds = <String>{};
    final countedCreditNoteMonthlyIds = <String>{};

    for (final inv in monthInvoices) {
      // Exclude individually reversed (Credit-Noted) invoices from active sales/VAT totals.
      if (inv.hasCreditNote) {
        creditNoteCount++;
        creditNoteTotal += computeInvoiceTaxSummary(inv, profile: profile).grandTotalWithVat;
        continue;
      }

      final hasDailyExplicitTax = inv.isFiscalized ||
          (profile.vatRegistered &&
              inv.items.any((it) => KraTaxRate.fromCode(it.taxRate) == KraTaxRate.standard16));
      final monthlyRec = monthlyByInvoiceId[inv.id];

      // If this hotel's consolidated monthly/weekly eTIMS was reversed by a Credit Note,
      // exclude those invoices from active monthly sales/VAT totals and track the reversal once.
      if (!hasDailyExplicitTax && monthlyRec != null && monthlyRec.hasCreditNote) {
        if (countedCreditNoteMonthlyIds.add(monthlyRec.id)) {
          creditNoteCount++;
          creditNoteTotal += monthlyRec.totalAmount;
        }
        continue;
      }

      activeInvoiceCount++;

      final rest = Restaurant.resolveInvoiceRestaurant(inv, restaurants).restaurant;
      final pin = Restaurant.normalizeKraPin(rest?.kraPin);
      if (pin.isEmpty || !Restaurant.isValidKraPin(pin)) {
        final clientKey = (rest != null && rest.id.isNotEmpty)
            ? rest.id
            : Restaurant.normalizeRestaurantName(inv.restaurantName);
        if (seenMissingClientKeys.add(clientKey)) {
          missingPins.add(inv);
        }
      }

      // If this hotel is covered by a consolidated monthly eTIMS record and the invoice itself
      // wasn't individually fiscalized as daily eTIMS, aggregate the monthly record once instead.
      if (!hasDailyExplicitTax && monthlyRec != null) {
        if (appliedMonthlyIds.add(monthlyRec.id)) {
          if (!profile.vatRegistered) {
            exempt += monthlyRec.totalAmount;
          } else {
            exempt += monthlyRec.exemptAmount;
            taxableNet += monthlyRec.taxableNetAmount;
            outputVat += monthlyRec.outputVatAmount;
            if (monthlyRec.outputVatAmount > 0) {
              vatInvCount++;
            }
          }
        }
        continue;
      }

      final summary = computeInvoiceTaxSummary(inv, profile: profile);
      exempt += summary.exemptTotal;
      zeroRated += summary.zeroRatedTotal;
      taxableNet += summary.taxableNetTotal;
      outputVat += summary.outputVatTotal;
      if (summary.hasTaxableVatLines) {
        vatInvCount++;
      }
    }

    var inputVat = 0.0;
    for (final exp in expenses) {
      if (!exp.isCapital && !exp.isLoanPrincipal && exp.date.startsWith(monthYm)) {
        inputVat += exp.inputVatAmount ?? 0.0;
      }
    }

    final cleanOutput = _round2(outputVat);
    final cleanInput = _round2(inputVat);

    return KraMonthlyVat3Summary(
      month: monthYm,
      invoiceCount: activeInvoiceCount,
      vatInvoiceCount: vatInvCount,
      exemptSalesTotal: _round2(exempt),
      zeroRatedSalesTotal: _round2(zeroRated),
      taxableNetSalesTotal: _round2(taxableNet),
      outputVatTotal: cleanOutput,
      inputVatTotal: cleanInput,
      netVatPayable: _round2(cleanOutput - cleanInput),
      filingDeadline: filingDeadlineForMonth(monthYm),
      invoicesMissingClientPin: missingPins,
      creditNoteCount: creditNoteCount,
      creditNoteTotal: _round2(creditNoteTotal),
    );
  }

  /// Strips hyphens and spaces from a formatted KRA Receipt Signature
  /// (`IUAO-376W-IOYS-Z7CB` -> `IUAO376WIOYSZ7CB`) because KRA's `?Data=` query
  /// parameter rejects embedded hyphens.
  static String normalizeReceiptSignatureForQr(String raw) {
    return raw.trim().replaceAll(RegExp(r'[\s\-_]+'), '').toUpperCase();
  }

  /// Formats a raw 16-character alphanumeric KRA signature into canonical
  /// 4-character hyphenated groups for readable display (`IUAO-376W-IOYS-Z7CB`).
  static String formatReceiptSignatureForDisplay(String raw) {
    final compact = normalizeReceiptSignatureForQr(raw);
    if (compact.length != 16) return raw.trim().toUpperCase();
    return '${compact.substring(0, 4)}-${compact.substring(4, 8)}-'
        '${compact.substring(8, 12)}-${compact.substring(12, 16)}';
  }

  /// Returns `true` when [cuNumber] belongs to a KRA eTIMS Online Portal SCU
  /// invoice (e.g. `KRACU0200140788/570`) rather than an OSCU API device.
  static bool isPortalScuNumber(String? cuNumber) {
    final upper = (cuNumber ?? '').trim().toUpperCase();
    return upper.startsWith('KRACU');
  }

  /// Builds the official KRA eTIMS verification QR URL from Seller PIN, Branch ID (`00`),
  /// and the KRA Receipt Signature (`rcptSign`).
  ///
  /// KRA eTIMS Online Portal (`KRACU...`) receipts verify on `indexEtimsReceiptData`
  /// (`portalReceipt: true`), whereas direct OSCU API receipts use `indexEtimsInvoiceData`.
  static String buildEtimsQrUrl({
    required String sellerKraPin,
    required String branchId,
    required String receiptSignature,
    bool sandbox = false,
    bool portalReceipt = false,
  }) {
    final raw = receiptSignature.trim();
    if (raw.isEmpty) return '';
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return raw;
    }
    final cleanPin = Restaurant.normalizeKraPin(sellerKraPin);
    if (cleanPin.isEmpty) return '';
    final cleanBranch = branchId.trim().isEmpty ? '00' : branchId.trim();
    final compactSig = raw.replaceAll(RegExp(r'[\s\-]+'), '');
    final host = sandbox
        ? 'https://etims-sbx.kra.go.ke'
        : 'https://etims.kra.go.ke';
    final endpoint =
        portalReceipt ? 'indexEtimsReceiptData' : 'indexEtimsInvoiceData';
    return '$host/common/link/etims/receipt/$endpoint?Data=$cleanPin$cleanBranch$compactSig';
  }

  /// Maps internal tax rate to KRA eTIMS OSCU `taxTyCd`:
  /// - When the seller is NON-VAT (`vatRegistered == false`), KRA requires `D` (Non-VAT).
  /// - When VAT-registered: `A` Exempt, `B` 16% VAT, `C` Zero-Rated.
  static String oscuTaxCode(KraTaxRate rate, {bool vatRegistered = true}) {
    if (!vatRegistered) return 'D';
    return switch (rate) {
      KraTaxRate.exempt => 'A',
      KraTaxRate.standard16 => 'B',
      KraTaxRate.zeroRated => 'C',
    };
  }

  /// Compares a KRA-registered legal taxpayer name (`taxprNm`) against a local
  /// restaurant/hotel name in the app so typos are caught without blocking legitimate
  /// parent/holding company names (e.g. "Simba Hospitality Ltd" trading as "Villa Rosa").
  static KraNameMatchResult matchLegalName(
    String kraRegisteredName,
    String localClientName,
  ) {
    const stopWords = {
      'ltd',
      'limited',
      'kenya',
      'ke',
      'ea',
      'east',
      'africa',
      'co',
      'company',
      'enterprises',
      'enterprise',
      'holdings',
      'holding',
      'group',
      'the',
      'and',
      'hotel',
      'hotels',
      'restaurant',
      'restaurants',
      'resort',
      'resorts',
      'lodge',
      'lodges',
      'club',
      'cafe',
      'kitchen',
      'bar',
      'grill',
      'lounge',
      'hospitality',
      'investments',
      'services',
      'traders',
      'supplies',
      'suppliers',
    };

    Set<String> tokenize(String raw) {
      return raw
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .split(RegExp(r'\s+'))
          .where((t) => t.length >= 2 && !stopWords.contains(t))
          .toSet();
    }

    final cleanKra = kraRegisteredName.trim();
    final cleanLocal = localClientName.trim();
    if (cleanKra.isEmpty || cleanLocal.isEmpty) {
      return const KraNameMatchResult(
        isStrongMatch: false,
        score: 0,
        summary: 'Unable to compare names.',
      );
    }

    final normKra = cleanKra.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final normLocal = cleanLocal.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (normKra == normLocal ||
        (normLocal.length >= 4 && normKra.contains(normLocal)) ||
        (normKra.length >= 4 && normLocal.contains(normKra))) {
      return KraNameMatchResult(
        isStrongMatch: true,
        score: 1.0,
        summary: 'Matches "$cleanLocal" on KRA.',
      );
    }

    final kraTokens = tokenize(cleanKra);
    final localTokens = tokenize(cleanLocal);
    if (kraTokens.isEmpty || localTokens.isEmpty) {
      return KraNameMatchResult(
        isStrongMatch: false,
        score: 0,
        summary: 'Registered on KRA as "$cleanKra" — verify this is the legal entity for "$cleanLocal".',
      );
    }

    var hits = 0;
    for (final lt in localTokens) {
      final matched = kraTokens.any(
        (kt) => kt == lt || (kt.length >= 4 && lt.length >= 4 && (kt.startsWith(lt) || lt.startsWith(kt))),
      );
      if (matched) hits++;
    }
    final overlap = hits / localTokens.length;
    if (overlap >= 0.5) {
      return KraNameMatchResult(
        isStrongMatch: true,
        score: overlap,
        summary: 'Verified match on KRA ("$cleanKra").',
      );
    }
    return KraNameMatchResult(
      isStrongMatch: false,
      score: overlap,
      summary: 'KRA name is "$cleanKra" — confirm this is the registered legal/parent company for "$cleanLocal".',
    );
  }

  /// Builds an official KRA eTIMS OSCU `/saveTrnsSalesOsdc` JSON payload for an invoice or Credit Note.
  static Map<String, dynamic> buildOscuSalesPayload({
    required Invoice invoice,
    required KraCompanyProfile profile,
    Restaurant? buyer,
    DateTime? timestamp,
    int sequentialInvcNo = 0,
    bool isCreditNote = false,
    int originalInvcNo = 0,
    String refundReasonCode = '01',
  }) {
    final eatNow = (timestamp ?? DateTime.now()).toUtc().add(const Duration(hours: 3));
    String fmtDate(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    String fmtDateTime(DateTime d) =>
        '${fmtDate(d)}${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}${d.second.toString().padLeft(2, '0')}';

    final vatMode = KraVatMode.fromCode(
      invoice.vatMode ?? profile.defaultVatMode.code,
    );
    final fallbackRate =
        profile.vatRegistered ? profile.defaultTaxRate : KraTaxRate.exempt;
    final todayStr = fmtDate(eatNow);
    final cleanDate = invoice.date.replaceAll('-', '');
    var salesDt = cleanDate.length == 8 ? cleanDate : todayStr;
    // Live KRA eTIMS does not allow post-dated future invoices.
    if (!profile.oscuSandbox && salesDt.compareTo(todayStr) > 0) {
      salesDt = todayStr;
    }
    final buyerPin = Restaurant.normalizeKraPin(buyer?.kraPin);
    final isNonVat = !profile.vatRegistered;
    final cleanRefundReason = creditNoteReasonCodes.containsKey(refundReasonCode.trim())
        ? refundReasonCode.trim()
        : '01';

    final itemList = <Map<String, dynamic>>[];
    for (var i = 0; i < invoice.items.length; i++) {
      final item = invoice.items[i];
      if (item.total <= 0) continue;
      final safeQty = item.qty > 0 ? item.qty : 1.0;
      final unitCode = mapUnitCode(item.unit);

      if (isNonVat) {
        final lineTotal = _round2(item.total);
        final unitPrc = item.sellPrice > 0
            ? _round2(item.sellPrice)
            : _round2(lineTotal / safeQty);
        final cat = mapProduceCategory(item.desc, KraTaxRate.exempt);
        itemList.add({
          'itemSeq': itemList.length + 1,
          'itemCd': cat.itemCd,
          'itemClsCd': cat.itemClsCd,
          'itemNm': item.desc.trim().isEmpty ? 'Fresh Produce' : item.desc.trim(),
          'bcd': null,
          'pkgUnitCd': 'NT',
          'pkg': safeQty,
          'qtyUnitCd': unitCode,
          'qty': safeQty,
          'prc': unitPrc,
          'splyAmt': lineTotal,
          'dcRt': 0,
          'dcAmt': 0,
          'taxTyCd': 'D',
          'taxblAmt': lineTotal,
          'taxAmt': 0.0,
          'totAmt': lineTotal,
        });
        continue;
      }

      final lineTax = computeLineBreakdown(
        item,
        vatMode: vatMode,
        defaultRate: fallbackRate,
      );
      final code = oscuTaxCode(lineTax.rate, vatRegistered: true);
      final cat = mapProduceCategory(item.desc, lineTax.rate);
      itemList.add({
        'itemSeq': itemList.length + 1,
        'itemCd': cat.itemCd,
        'itemClsCd': cat.itemClsCd,
        'itemNm': item.desc.trim().isEmpty ? 'Fresh Produce' : item.desc.trim(),
        'bcd': null,
        'pkgUnitCd': 'NT',
        'pkg': safeQty,
        'qtyUnitCd': unitCode,
        'qty': safeQty,
        'prc': item.sellPrice > 0
            ? _round2(item.sellPrice)
            : _round2(lineTax.grossAmount / safeQty),
        'splyAmt': lineTax.netAmount,
        'dcRt': 0,
        'dcAmt': 0,
        'taxTyCd': code,
        'taxblAmt': lineTax.netAmount,
        'taxAmt': lineTax.vatAmount,
        'totAmt': lineTax.grossAmount,
      });
    }

    void addFeeLine(String label, double feeAmount) {
      if (feeAmount <= 0) return;
      final cleanFee = _round2(feeAmount);
      final feeCat = coreOscuCategories[5]; // TTG-FEE-01
      itemList.add({
        'itemSeq': itemList.length + 1,
        'itemCd': feeCat.itemCd,
        'itemClsCd': feeCat.itemClsCd,
        'itemNm': label,
        'bcd': null,
        'pkgUnitCd': 'NT',
        'pkg': 1,
        'qtyUnitCd': 'U',
        'qty': 1,
        'prc': cleanFee,
        'splyAmt': cleanFee,
        'dcRt': 0,
        'dcAmt': 0,
        'taxTyCd': isNonVat ? 'D' : 'A',
        'taxblAmt': cleanFee,
        'taxAmt': 0.0,
        'totAmt': cleanFee,
      });
    }

    addFeeLine('Delivery Charge', invoice.deliveryCost);
    addFeeLine('Other Charge', invoice.otherCost);

    // Fallback produce line for OCR / summary-only invoices that carry a total
    // but no itemized lines, so KRA never receives an invalid empty itemList.
    if (itemList.isEmpty && invoice.totalSell > 0) {
      final cleanTotal = _round2(invoice.totalSell);
      final defaultCat = coreOscuCategories[0]; // TTG-VEG-01
      itemList.add({
        'itemSeq': 1,
        'itemCd': defaultCat.itemCd,
        'itemClsCd': defaultCat.itemClsCd,
        'itemNm': 'Fresh Produce Delivery (${invoice.number})',
        'bcd': null,
        'pkgUnitCd': 'NT',
        'pkg': 1,
        'qtyUnitCd': 'U',
        'qty': 1,
        'prc': cleanTotal,
        'splyAmt': cleanTotal,
        'dcRt': 0,
        'dcAmt': 0,
        'taxTyCd': isNonVat ? 'D' : 'A',
        'taxblAmt': cleanTotal,
        'taxAmt': 0.0,
        'totAmt': cleanTotal,
      });
    }

    // Reconcile header totals directly from itemList so KRA header totals and
    // line sums ALWAYS agree to the exact cent.
    var sumA = 0.0;
    var sumB = 0.0;
    var sumC = 0.0;
    var sumD = 0.0;
    var vatB = 0.0;
    var grandTotal = 0.0;
    for (final it in itemList) {
      final code = it['taxTyCd'] as String;
      final taxbl = (it['taxblAmt'] as num).toDouble();
      final tax = (it['taxAmt'] as num).toDouble();
      final tot = (it['totAmt'] as num).toDouble();
      grandTotal += tot;
      switch (code) {
        case 'A':
          sumA += taxbl;
        case 'B':
          sumB += taxbl;
          vatB += tax;
        case 'C':
          sumC += taxbl;
        case 'D':
          sumD += taxbl;
      }
    }

    final cleanA = _round2(sumA);
    final cleanB = _round2(sumB);
    final cleanC = _round2(sumC);
    final cleanD = _round2(sumD);
    final cleanVatB = _round2(vatB);
    final cleanTotTaxbl = _round2(cleanA + cleanB + cleanC + cleanD);
    final cleanTotAmt = _round2(grandTotal);

    return {
      'tin': profile.normalizedSellerPin,
      'bhfId': profile.etimsBranchId.trim().isEmpty
          ? '00'
          : profile.etimsBranchId.trim(),
      'invcNo': sequentialInvcNo,
      'orgInvcNo': isCreditNote ? originalInvcNo : 0,
      'trdInvcNo': invoice.number,
      if (buyerPin.isNotEmpty) 'custTin': buyerPin,
      'custNm': buyer?.name ?? invoice.restaurantName,
      'salesTyCd': 'N',
      'rcptTyCd': isCreditNote ? 'R' : 'S',
      'pmtTyCd': invoice.isPaid ? '01' : '02',
      'salesSttsCd': '02',
      'cfmDt': fmtDateTime(eatNow),
      'salesDt': salesDt,
      if (isCreditNote) 'rfdRsnCd': cleanRefundReason,
      if (isCreditNote) 'rfdDt': fmtDateTime(eatNow),
      'totItemCnt': itemList.length,
      'taxblAmtA': isNonVat ? 0 : cleanA,
      'taxblAmtB': isNonVat ? 0 : cleanB,
      'taxblAmtC': isNonVat ? 0 : cleanC,
      'taxblAmtD': isNonVat ? cleanD : 0,
      'taxblAmtE': 0,
      'taxRtA': 0,
      'taxRtB': 16,
      'taxRtC': 0,
      'taxRtD': 0,
      'taxRtE': 0,
      'taxAmtA': 0,
      'taxAmtB': isNonVat ? 0 : cleanVatB,
      'taxAmtC': 0,
      'taxAmtD': 0,
      'taxAmtE': 0,
      'totDcAmt': 0,
      'totTaxblAmt': cleanTotTaxbl,
      'totTaxAmt': isNonVat ? 0 : cleanVatB,
      'totAmt': cleanTotAmt,
      'prchrAcptcYn': 'N',
      'regrId': 'TownTreasureApp',
      'regrNm': 'Town Treasure',
      'modrId': 'TownTreasureApp',
      'modrNm': 'Town Treasure',
      'itemList': itemList,
    };
  }
}

class KraNameMatchResult {
  const KraNameMatchResult({
    required this.isStrongMatch,
    required this.score,
    required this.summary,
  });

  final bool isStrongMatch;
  final double score;
  final String summary;
}

/// Consolidated monthly or weekly eTIMS invoice / QR / credit-note record for
/// a hotel or corporate client billed on a consolidated cadence rather than daily.
class MonthlyClientEtims {
  const MonthlyClientEtims({
    required this.id,
    required this.month,
    required this.restaurantId,
    required this.restaurantName,
    this.periodType = 'monthly',
    this.periodLabel = '',
    this.cuInvoiceNumber = '',
    this.rcptSign = '',
    this.qrCodeUrl = '',
    this.vatMode = 'inclusive',
    this.totalAmount = 0,
    this.exemptAmount = 0,
    this.taxableNetAmount = 0,
    this.outputVatAmount = 0,
    this.invoiceIds = const [],
    this.invcNo,
    this.sdcDateTime = '',
    this.intrData = '',
    this.lineTaxRates = const {},
    this.creditNoteCuNo = '',
    this.creditNoteQrUrl = '',
    this.creditNoteAt,
    this.updatedAt,
  });

  final String id;
  final String month;
  final String restaurantId;
  final String restaurantName;
  final String periodType;
  final String periodLabel;
  final String cuInvoiceNumber;
  final String rcptSign;
  final String qrCodeUrl;
  final String vatMode;
  final double totalAmount;
  final double exemptAmount;
  final double taxableNetAmount;
  final double outputVatAmount;
  final List<String> invoiceIds;
  final int? invcNo;
  final String sdcDateTime;
  final String intrData;
  final Map<String, String> lineTaxRates;
  final String creditNoteCuNo;
  final String creditNoteQrUrl;
  final String? creditNoteAt;
  final String? updatedAt;

  bool get hasQr => qrCodeUrl.trim().isNotEmpty;
  bool get isFiscalized =>
      qrCodeUrl.trim().isNotEmpty || cuInvoiceNumber.trim().isNotEmpty;
  bool get hasCreditNote => creditNoteCuNo.trim().isNotEmpty;
  bool get isWeekly => periodType.trim().toLowerCase() == 'weekly';

  /// Maps a `YYYY-MM-DD` date into a clean 7-day weekly bucket (`W1`..`W5`)
  /// within its calendar month for weekly consolidated eTIMS clients.
  static ({String code, String label}) weekBucketForDate(String rawDate) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(rawDate.trim());
    final day = m != null ? (int.tryParse(m.group(3)!) ?? 1) : 1;
    final weekNum = ((day - 1) ~/ 7) + 1;
    final startDay = ((weekNum - 1) * 7) + 1;
    final endDay = weekNum == 5 ? 31 : (weekNum * 7);
    final padStart = startDay.toString().padLeft(2, '0');
    final padEnd = endDay.toString().padLeft(2, '0');
    return (
      code: 'W$weekNum',
      label: 'Week $weekNum ($padStart–$padEnd)',
    );
  }

  static String buildId(
    String monthYm,
    Restaurant? restaurant, [
    String? fallbackName,
    String? weekCode,
  ]) {
    final restKey = (restaurant != null && restaurant.id.trim().isNotEmpty)
        ? restaurant.id.trim()
        : (fallbackName ?? restaurant?.name ?? 'client')
            .trim()
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    final periodPrefix = (weekCode != null && weekCode.trim().isNotEmpty)
        ? '${monthYm.trim()}-${weekCode.trim().toUpperCase()}'
        : monthYm.trim();
    return '${periodPrefix}_$restKey';
  }

  factory MonthlyClientEtims.fromJson(Map<String, dynamic> json) {
    final rawRates = json['lineTaxRates'];
    final parsedRates = <String, String>{};
    if (rawRates is Map) {
      rawRates.forEach((k, v) {
        if (k != null && v != null) {
          parsedRates[k.toString()] = v.toString();
        }
      });
    }
    return MonthlyClientEtims(
      id: (json['id'] ?? '').toString(),
      month: (json['month'] ?? '').toString(),
      restaurantId: (json['restaurantId'] ?? '').toString(),
      restaurantName: (json['restaurantName'] ?? '').toString(),
      periodType: (json['periodType'] ?? 'monthly').toString(),
      periodLabel: (json['periodLabel'] ?? '').toString(),
      cuInvoiceNumber: (json['cuInvoiceNumber'] ?? '').toString(),
      rcptSign: (json['rcptSign'] ?? '').toString(),
      qrCodeUrl: (json['qrCodeUrl'] ?? '').toString(),
      vatMode: (json['vatMode'] ?? 'inclusive').toString(),
      totalAmount: (json['totalAmount'] as num?)?.toDouble() ?? 0,
      exemptAmount: (json['exemptAmount'] as num?)?.toDouble() ?? 0,
      taxableNetAmount: (json['taxableNetAmount'] as num?)?.toDouble() ?? 0,
      outputVatAmount: (json['outputVatAmount'] as num?)?.toDouble() ?? 0,
      invoiceIds: (json['invoiceIds'] as List?)
              ?.map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
      invcNo: (json['invcNo'] as num?)?.toInt(),
      sdcDateTime: (json['sdcDateTime'] ?? '').toString(),
      intrData: (json['intrData'] ?? '').toString(),
      lineTaxRates: parsedRates,
      creditNoteCuNo: (json['creditNoteCuNo'] ?? '').toString(),
      creditNoteQrUrl: (json['creditNoteQrUrl'] ?? '').toString(),
      creditNoteAt: json['creditNoteAt']?.toString(),
      updatedAt: json['updatedAt']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'month': month,
      'restaurantId': restaurantId,
      'restaurantName': restaurantName,
      if (isWeekly) 'periodType': 'weekly',
      if (periodLabel.isNotEmpty) 'periodLabel': periodLabel,
      'cuInvoiceNumber': cuInvoiceNumber,
      'rcptSign': rcptSign,
      'qrCodeUrl': qrCodeUrl,
      'vatMode': vatMode,
      'totalAmount': totalAmount,
      'exemptAmount': exemptAmount,
      'taxableNetAmount': taxableNetAmount,
      'outputVatAmount': outputVatAmount,
      'invoiceIds': invoiceIds,
      if (invcNo != null) 'invcNo': invcNo,
      if (sdcDateTime.isNotEmpty) 'sdcDateTime': sdcDateTime,
      if (intrData.isNotEmpty) 'intrData': intrData,
      if (lineTaxRates.isNotEmpty) 'lineTaxRates': lineTaxRates,
      if (creditNoteCuNo.isNotEmpty) 'creditNoteCuNo': creditNoteCuNo,
      if (creditNoteQrUrl.isNotEmpty) 'creditNoteQrUrl': creditNoteQrUrl,
      if (creditNoteAt != null && creditNoteAt!.isNotEmpty)
        'creditNoteAt': creditNoteAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
    };
  }

  MonthlyClientEtims copyWith({
    String? id,
    String? month,
    String? restaurantId,
    String? restaurantName,
    String? periodType,
    String? periodLabel,
    String? cuInvoiceNumber,
    String? rcptSign,
    String? qrCodeUrl,
    String? vatMode,
    double? totalAmount,
    double? exemptAmount,
    double? taxableNetAmount,
    double? outputVatAmount,
    List<String>? invoiceIds,
    int? invcNo,
    String? sdcDateTime,
    String? intrData,
    Map<String, String>? lineTaxRates,
    String? creditNoteCuNo,
    String? creditNoteQrUrl,
    String? creditNoteAt,
    String? updatedAt,
  }) {
    return MonthlyClientEtims(
      id: id ?? this.id,
      month: month ?? this.month,
      restaurantId: restaurantId ?? this.restaurantId,
      restaurantName: restaurantName ?? this.restaurantName,
      periodType: periodType ?? this.periodType,
      periodLabel: periodLabel ?? this.periodLabel,
      cuInvoiceNumber: cuInvoiceNumber ?? this.cuInvoiceNumber,
      rcptSign: rcptSign ?? this.rcptSign,
      qrCodeUrl: qrCodeUrl ?? this.qrCodeUrl,
      vatMode: vatMode ?? this.vatMode,
      totalAmount: totalAmount ?? this.totalAmount,
      exemptAmount: exemptAmount ?? this.exemptAmount,
      taxableNetAmount: taxableNetAmount ?? this.taxableNetAmount,
      outputVatAmount: outputVatAmount ?? this.outputVatAmount,
      invoiceIds: invoiceIds ?? this.invoiceIds,
      invcNo: invcNo ?? this.invcNo,
      sdcDateTime: sdcDateTime ?? this.sdcDateTime,
      intrData: intrData ?? this.intrData,
      lineTaxRates: lineTaxRates ?? this.lineTaxRates,
      creditNoteCuNo: creditNoteCuNo ?? this.creditNoteCuNo,
      creditNoteQrUrl: creditNoteQrUrl ?? this.creditNoteQrUrl,
      creditNoteAt: creditNoteAt ?? this.creditNoteAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
