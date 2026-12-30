import 'branded_document.dart';
import 'company_loan.dart';
import 'kra_tax.dart';
import 'personal_document.dart';
import 'restaurant.dart';
import 'vehicle.dart';

/// Encrypted vault settings matching `settings` in `data.js` and `signature.js`.
class VaultSettings {
  const VaultSettings({
    this.signature,
    this.updatedAt,
    this.extra = const {},
  });

  static const String keyKraProfile = 'kraProfile';
  static const String keyMonthlyEtims = 'kraMonthlyEtims';
  static const String keyTaxableKeywords = 'kraTaxableKeywords';
  static const String keyPersonalDocs = 'personalDocs';
  static const String keyPersonalDocsWorkerUrl = 'personalDocsWorkerUrl';
  static const String keyBrandedDocs = 'brandedDocs';
  static const String keyCompanyLoans = 'companyLoans';
  static const String keyDeliveryVehicles = 'deliveryVehicles';
  static const String keyVehicleLogs = 'vehicleLogs';
  static const String keyGarageSchedules = 'garageSchedules';
  static const String keyVehicleSavings = 'vehicleSavings';

  final String? signature;
  final String? updatedAt;
  final Map<String, dynamic> extra;

  KraCompanyProfile get kraProfile {
    final raw = extra[keyKraProfile];
    if (raw is Map) {
      return KraCompanyProfile.fromJson(Map<String, dynamic>.from(raw));
    }
    return const KraCompanyProfile();
  }

  String get personalDocsWorkerUrl =>
      (extra[keyPersonalDocsWorkerUrl] ?? '').toString().trim();

  /// Self-learned keywords for items that carry 16% VAT.
  List<String> get kraTaxableKeywords {
    final raw = extra[keyTaxableKeywords];
    if (raw is! List) return const [];
    return raw
        .map((e) => (e ?? '').toString().trim().toLowerCase())
        .where((e) => e.length >= 3)
        .toSet()
        .toList();
  }

  /// Returns all saved consolidated monthly client eTIMS records.
  List<MonthlyClientEtims> get monthlyEtimsRecords {
    final raw = extra[keyMonthlyEtims];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => MonthlyClientEtims.fromJson(Map<String, dynamic>.from(e)))
        .where((r) => r.id.isNotEmpty)
        .toList();
  }

  /// Looks up a consolidated monthly eTIMS record by `monthYm` and client.
  MonthlyClientEtims? findMonthlyEtims(
    String monthYm,
    Restaurant? restaurant, {
    String? fallbackName,
    String? weekCode,
  }) {
    final targetId =
        MonthlyClientEtims.buildId(monthYm, restaurant, fallbackName, weekCode);
    for (final rec in monthlyEtimsRecords) {
      if (rec.id == targetId) return rec;
      if (weekCode != null && weekCode.trim().isNotEmpty) continue;
      if (rec.isWeekly) continue;
      if (rec.month == monthYm &&
          restaurant != null &&
          restaurant.id.isNotEmpty &&
          rec.restaurantId == restaurant.id) {
        return rec;
      }
      final nameToMatch = (restaurant?.name ?? fallbackName ?? '').trim().toLowerCase();
      if (rec.month == monthYm &&
          nameToMatch.isNotEmpty &&
          rec.restaurantName.trim().toLowerCase() == nameToMatch) {
        return rec;
      }
    }
    return null;
  }

  /// Returns all consolidated (monthly or weekly) eTIMS records for a client in [monthYm].
  List<MonthlyClientEtims> findConsolidatedEtimsForMonth(
    String monthYm,
    Restaurant? restaurant, {
    String? fallbackName,
  }) {
    final nameToMatch =
        (restaurant?.name ?? fallbackName ?? '').trim().toLowerCase();
    return monthlyEtimsRecords.where((rec) {
      if (rec.month != monthYm) return false;
      if (restaurant != null &&
          restaurant.id.isNotEmpty &&
          rec.restaurantId == restaurant.id) {
        return true;
      }
      if (nameToMatch.isNotEmpty &&
          rec.restaurantName.trim().toLowerCase() == nameToMatch) {
        return true;
      }
      return false;
    }).toList();
  }

  /// Returns all stored personal document metadata (including soft-deleted tombstones for sync).
  List<PersonalDocument> get allPersonalDocumentsRaw {
    final raw = extra[keyPersonalDocs];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => PersonalDocument.fromJson(Map<String, dynamic>.from(e)))
        .where((d) => d.id.isNotEmpty)
        .toList();
  }

  /// Returns active (non-deleted) personal document metadata sorted newest first.
  /// Excludes internal invoice POD stamp evidence (`pod_*`), which stays
  /// attached privately to its invoice rather than cluttering Personal Documents.
  List<PersonalDocument> get personalDocuments {
    final list = allPersonalDocumentsRaw
        .where((d) => !d.isDeleted && !d.isInvoicePodEvidence)
        .toList();
    list.sort((a, b) {
      final expA = a.parsedExpiryDate;
      final expB = b.parsedExpiryDate;
      if (expA != null && expB != null) return expA.compareTo(expB);
      if (expA != null) return -1;
      if (expB != null) return 1;
      return (b.updatedAt ?? b.createdAt ?? '').compareTo(
        a.updatedAt ?? a.createdAt ?? '',
      );
    });
    return list;
  }

  /// Returns all stored branded documents (including soft-deleted tombstones for sync).
  List<BrandedDocument> get allBrandedDocumentsRaw {
    final raw = extra[keyBrandedDocs];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => BrandedDocument.fromJson(Map<String, dynamic>.from(e)))
        .where((d) => d.id.isNotEmpty)
        .toList();
  }

  /// Returns active (non-deleted) branded documents sorted newest first.
  List<BrandedDocument> get brandedDocuments {
    final list = allBrandedDocumentsRaw.where((d) => !d.isDeleted).toList();
    list.sort(
      (a, b) => (b.updatedAt ?? b.createdAt ?? '').compareTo(
        a.updatedAt ?? a.createdAt ?? '',
      ),
    );
    return list;
  }

  /// Returns all stored company bank/credit facilities (including soft-deleted tombstones for sync).
  List<CompanyLoan> get allCompanyLoansRaw {
    final raw = extra[keyCompanyLoans];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => CompanyLoan.fromJson(Map<String, dynamic>.from(e)))
        .where((l) => l.id.isNotEmpty)
        .toList();
  }

  /// Returns active (non-deleted) company bank/credit facilities sorted newest first.
  List<CompanyLoan> get companyLoans {
    final list = allCompanyLoansRaw.where((l) => !l.isDeleted).toList();
    list.sort(
      (a, b) => b.disbursementDate.compareTo(a.disbursementDate),
    );
    return list;
  }

  /// Returns all stored delivery vehicles (including soft-deleted tombstones for sync).
  List<DeliveryVehicle> get allDeliveryVehiclesRaw {
    final raw = extra[keyDeliveryVehicles];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => DeliveryVehicle.fromJson(Map<String, dynamic>.from(e)))
        .where((v) => v.id.isNotEmpty)
        .toList();
  }

  /// Returns active (non-deleted) delivery vehicles sorted by name.
  List<DeliveryVehicle> get deliveryVehicles {
    final list = allDeliveryVehiclesRaw.where((v) => !v.isDeleted).toList();
    list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  /// Returns all stored vehicle logs (including soft-deleted tombstones for sync).
  List<VehicleLog> get allVehicleLogsRaw {
    final raw = extra[keyVehicleLogs];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => VehicleLog.fromJson(Map<String, dynamic>.from(e)))
        .where((l) => l.id.isNotEmpty)
        .toList();
  }

  /// Returns active (non-deleted) vehicle logs sorted newest first.
  List<VehicleLog> get vehicleLogs {
    final list = allVehicleLogsRaw.where((l) => !l.isDeleted).toList();
    list.sort((a, b) {
      final dc = b.date.compareTo(a.date);
      if (dc != 0) return dc;
      return (b.createdAt ?? '').compareTo(a.createdAt ?? '');
    });
    return list;
  }

  /// Returns all stored garage check schedules (including soft-deleted tombstones for sync).
  List<GarageCheckSchedule> get allGarageSchedulesRaw {
    final raw = extra[keyGarageSchedules];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => GarageCheckSchedule.fromJson(Map<String, dynamic>.from(e)))
        .where((s) => s.id.isNotEmpty)
        .toList();
  }

  /// Returns active (non-deleted) garage check schedules sorted by scheduled date ascending.
  List<GarageCheckSchedule> get garageSchedules {
    final list = allGarageSchedulesRaw.where((s) => !s.isDeleted).toList();
    list.sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));
    return list;
  }

  /// Returns all stored vehicle savings entries (including soft-deleted tombstones for sync).
  List<VehicleSavingsEntry> get allVehicleSavingsRaw {
    final raw = extra[keyVehicleSavings];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => VehicleSavingsEntry.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
  }

  /// Returns active (non-deleted) vehicle savings entries sorted newest first.
  List<VehicleSavingsEntry> get vehicleSavings {
    final list = allVehicleSavingsRaw.where((e) => !e.isDeleted).toList();
    list.sort((a, b) {
      final dc = b.date.compareTo(a.date);
      if (dc != 0) return dc;
      return (b.createdAt ?? '').compareTo(a.createdAt ?? '');
    });
    return list;
  }

  factory VaultSettings.fromJson(Map<String, dynamic> json) {
    final extra = Map<String, dynamic>.from(json)
      ..remove('signature')
      ..remove('updatedAt');
    return VaultSettings(
      signature: json['signature']?.toString(),
      updatedAt: json['updatedAt']?.toString(),
      extra: extra,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      ...extra,
      if (signature != null) 'signature': signature,
      if (updatedAt != null) 'updatedAt': updatedAt,
    };
  }

  VaultSettings copyWith({
    String? signature,
    bool clearSignature = false,
    String? updatedAt,
    Map<String, dynamic>? extra,
  }) {
    return VaultSettings(
      signature: clearSignature ? null : (signature ?? this.signature),
      updatedAt: updatedAt ?? this.updatedAt,
      extra: extra ?? this.extra,
    );
  }

  VaultSettings withKraProfile(KraCompanyProfile profile) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyKraProfile] = profile.copyWith(updatedAt: nowIso).toJson();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withMonthlyEtims(List<MonthlyClientEtims> records) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyMonthlyEtims] = records.map((r) => r.toJson()).toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withKraTaxableKeywords(List<String> keywords) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyTaxableKeywords] = keywords
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.length >= 3)
        .toSet()
        .take(200)
        .toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withPersonalDocuments(List<PersonalDocument> docs) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyPersonalDocs] = docs.map((d) => d.toJson()).toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withPersonalDocsWorkerUrl(String url) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    final trimmed = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) {
      nextExtra.remove(keyPersonalDocsWorkerUrl);
    } else {
      nextExtra[keyPersonalDocsWorkerUrl] = trimmed;
    }
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withBrandedDocuments(List<BrandedDocument> docs) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyBrandedDocs] = docs.map((d) => d.toJson()).toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withCompanyLoans(List<CompanyLoan> loans) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyCompanyLoans] = loans.map((l) => l.toJson()).toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withDeliveryVehicles(List<DeliveryVehicle> vehicles) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyDeliveryVehicles] = vehicles.map((v) => v.toJson()).toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withVehicleLogs(List<VehicleLog> logs) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyVehicleLogs] = logs.map((l) => l.toJson()).toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withGarageSchedules(List<GarageCheckSchedule> schedules) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyGarageSchedules] = schedules.map((s) => s.toJson()).toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }

  VaultSettings withVehicleSavings(List<VehicleSavingsEntry> entries) {
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final nextExtra = Map<String, dynamic>.from(extra);
    nextExtra[keyVehicleSavings] = entries.map((e) => e.toJson()).toList();
    return copyWith(updatedAt: nowIso, extra: nextExtra);
  }
}
