import 'app_helpers.dart';
import 'invoice_line_item.dart';

/// Single instalment/partial payment received against an [Invoice].
class InvoicePayment {
  const InvoicePayment({
    required this.id,
    required this.amount,
    required this.date,
    this.method = '',
    this.reference = '',
    this.notes = '',
    this.createdAt,
  });

  final String id;
  final double amount;
  final String date;
  final String method;
  final String reference;
  final String notes;
  final String? createdAt;

  factory InvoicePayment.fromJson(Map<String, dynamic> json) {
    return InvoicePayment(
      id: (json['id'] ?? '').toString(),
      amount: AppHelpers.parseDouble(json['amount']),
      date: (json['date'] ?? '').toString(),
      method: (json['method'] ?? '').toString(),
      reference: (json['reference'] ?? '').toString(),
      notes: (json['notes'] ?? '').toString(),
      createdAt: json['createdAt']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'amount': amount,
      'date': date,
      if (method.trim().isNotEmpty) 'method': method.trim(),
      if (reference.trim().isNotEmpty) 'reference': reference.trim(),
      if (notes.trim().isNotEmpty) 'notes': notes.trim(),
      if (createdAt != null) 'createdAt': createdAt,
    };
  }
}

/// Invoice entity matching `invoices` and `deletedInvoices` in `data.js` & `invoices.js`.
class Invoice {
  const Invoice({
    required this.id,
    this.sourceSubmissionId,
    required this.number,
    required this.restaurantId,
    required this.restaurantName,
    required this.date,
    this.dueDate = '',
    this.items = const [],
    this.totalSell = 0,
    this.totalBuy = 0,
    this.deliveryCost = 0,
    this.otherCost = 0,
    this.profit = 0,
    this.notes = '',
    this.status = 'pending',
    this.paidDate,
    this.paidAmount = 0,
    this.payments = const [],
    this.deletedAt,
    this.originalStatus,
    this.createdAt,
    this.updatedAt,
    this.vatMode,
    this.cuInvoiceNumber,
    this.cuSerial,
    this.etimsQrData,
    this.etimsRcptSign,
    this.etimsIntrData,
    this.etimsSubmittedAt,
    this.etimsSdcDateTime,
    this.etimsInvcNo,
    this.etimsCreditNoteCuNo,
    this.etimsCreditNoteQrData,
    this.etimsCreditNoteAt,
    this.clientPodStamp,
    this.clientPodReceiver,
    this.clientPodAt,
    this.clientPodSha256,
    this.clientPodDocId,
  });

  final String id;
  final String? sourceSubmissionId;
  final String number;
  final String restaurantId;
  final String restaurantName;
  final String date;
  final String dueDate;
  final List<InvoiceLineItem> items;
  final double totalSell;
  final double totalBuy;
  final double deliveryCost;
  final double otherCost;
  final double profit;
  final String notes;
  final String status;
  final String? paidDate;
  final double paidAmount;
  final List<InvoicePayment> payments;
  final String? deletedAt;
  final String? originalStatus;
  final String? createdAt;
  final String? updatedAt;
  final String? vatMode;
  final String? cuInvoiceNumber;
  final String? cuSerial;
  final String? etimsQrData;
  final String? etimsRcptSign;
  final String? etimsIntrData;
  final String? etimsSubmittedAt;
  final String? etimsSdcDateTime;
  final int? etimsInvcNo;
  final String? etimsCreditNoteCuNo;
  final String? etimsCreditNoteQrData;
  final String? etimsCreditNoteAt;
  final String? clientPodStamp;
  final String? clientPodReceiver;
  final String? clientPodAt;
  final String? clientPodSha256;
  final String? clientPodDocId;

  bool get isDraft => status == 'draft';
  bool get isPaid => status == 'paid';

  /// Effective cumulative amount paid against this invoice (in KES).
  double get effectivePaidAmount {
    if (isPaid) return totalSell;
    if (payments.isNotEmpty) {
      final sum = payments.fold<double>(0.0, (s, p) => s + p.amount);
      return sum.clamp(0.0, totalSell > 0 ? totalSell : sum);
    }
    return paidAmount.clamp(0.0, totalSell > 0 ? totalSell : paidAmount);
  }

  /// Remaining unpaid balance (in KES). Always `0` when [isPaid].
  double get balanceDue {
    if (isPaid) return 0.0;
    final rem = totalSell - effectivePaidAmount;
    return rem <= 0.01 ? 0.0 : rem;
  }

  /// `true` when at least one partial payment has been recorded but a balance remains.
  bool get isPartiallyPaid =>
      !isPaid && !isDraft && effectivePaidAmount > 0.01 && balanceDue > 0.01;

  bool get isFiscalized =>
      (cuInvoiceNumber ?? '').trim().isNotEmpty ||
      (etimsQrData ?? '').trim().isNotEmpty;
  bool get hasCreditNote => (etimsCreditNoteCuNo ?? '').trim().isNotEmpty;
  bool get hasClientPodStamp => (clientPodStamp ?? '').trim().isNotEmpty;

  /// Strips internal bracketed workflow tags (`[Submitted by Clerk: ...]`,
  /// `[Target: ...]`, `[Supplementary Dispatch ...]`, Studio provenance) if
  /// notes are ever formatted for external display.
  static String sanitizeExternalNotes(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    return raw
        .replaceAll(RegExp(r'\[Submitted by Clerk:[^\]]*\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Target:[^\]]*\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Supplementary Dispatch[^\]]*\]', caseSensitive: false), '')
        .replaceAll(
          RegExp(r'Generated in Branded Document Studio\s*\([^\)]*\)', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  factory Invoice.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((e) => InvoiceLineItem.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <InvoiceLineItem>[];

    final totalSell = AppHelpers.parseDouble(json['totalSell']);
    final totalBuy = AppHelpers.parseDouble(json['totalBuy']);
    final deliveryCost = AppHelpers.parseDouble(json['deliveryCost']);
    final otherCost = AppHelpers.parseDouble(json['otherCost']);
    final profit = json['profit'] != null
        ? AppHelpers.parseDouble(json['profit'])
        : (totalSell - totalBuy - deliveryCost - otherCost);

    final rawPayments = json['payments'];
    final payments = rawPayments is List
        ? rawPayments
            .whereType<Map>()
            .map((e) => InvoicePayment.fromJson(Map<String, dynamic>.from(e)))
            .where((p) => p.amount > 0)
            .toList()
        : <InvoicePayment>[];
    final parsedPaidAmount = AppHelpers.parseDouble(json['paidAmount']);
    final effectivePaidInit = parsedPaidAmount > 0
        ? parsedPaidAmount
        : payments.fold<double>(0.0, (s, p) => s + p.amount);

    return Invoice(
      id: (json['id'] ?? '').toString(),
      sourceSubmissionId: json['sourceSubmissionId']?.toString(),
      number: (json['number'] ?? '').toString(),
      restaurantId: (json['restaurantId'] ?? '').toString(),
      restaurantName: (json['restaurantName'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      dueDate: (json['dueDate'] ?? '').toString(),
      items: items,
      totalSell: totalSell,
      totalBuy: totalBuy,
      deliveryCost: deliveryCost,
      otherCost: otherCost,
      profit: profit,
      notes: (json['notes'] ?? '').toString(),
      status: (json['status'] ?? 'pending').toString(),
      paidDate: json['paidDate']?.toString(),
      paidAmount: effectivePaidInit,
      payments: payments,
      deletedAt: json['deletedAt']?.toString(),
      originalStatus: json['originalStatus']?.toString(),
      createdAt: json['createdAt']?.toString(),
      updatedAt: json['updatedAt']?.toString(),
      vatMode: json['vatMode']?.toString(),
      cuInvoiceNumber: json['cuInvoiceNumber']?.toString(),
      cuSerial: json['cuSerial']?.toString(),
      etimsQrData: json['etimsQrData']?.toString(),
      etimsRcptSign: json['etimsRcptSign']?.toString(),
      etimsIntrData: json['etimsIntrData']?.toString(),
      etimsSubmittedAt: json['etimsSubmittedAt']?.toString(),
      etimsSdcDateTime: json['etimsSdcDateTime']?.toString(),
      etimsInvcNo: (json['etimsInvcNo'] as num?)?.toInt(),
      etimsCreditNoteCuNo: json['etimsCreditNoteCuNo']?.toString(),
      etimsCreditNoteQrData: json['etimsCreditNoteQrData']?.toString(),
      etimsCreditNoteAt: json['etimsCreditNoteAt']?.toString(),
      clientPodStamp: json['clientPodStamp']?.toString(),
      clientPodReceiver: json['clientPodReceiver']?.toString(),
      clientPodAt: json['clientPodAt']?.toString(),
      clientPodSha256: json['clientPodSha256']?.toString(),
      clientPodDocId: json['clientPodDocId']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      if (sourceSubmissionId != null) 'sourceSubmissionId': sourceSubmissionId,
      'number': number,
      'restaurantId': restaurantId,
      'restaurantName': restaurantName,
      'date': date,
      'dueDate': dueDate,
      'items': items.map((e) => e.toJson()).toList(),
      'totalSell': totalSell,
      'totalBuy': totalBuy,
      'deliveryCost': deliveryCost,
      'otherCost': otherCost,
      'profit': profit,
      'notes': notes,
      'status': status,
      if (paidDate != null) 'paidDate': paidDate,
      if (paidAmount > 0) 'paidAmount': paidAmount,
      if (payments.isNotEmpty)
        'payments': payments.map((p) => p.toJson()).toList(),
      if (deletedAt != null) 'deletedAt': deletedAt,
      if (originalStatus != null) 'originalStatus': originalStatus,
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (vatMode != null && vatMode!.isNotEmpty) 'vatMode': vatMode,
      if (cuInvoiceNumber != null && cuInvoiceNumber!.isNotEmpty)
        'cuInvoiceNumber': cuInvoiceNumber,
      if (cuSerial != null && cuSerial!.isNotEmpty) 'cuSerial': cuSerial,
      if (etimsQrData != null && etimsQrData!.isNotEmpty)
        'etimsQrData': etimsQrData,
      if (etimsRcptSign != null && etimsRcptSign!.isNotEmpty)
        'etimsRcptSign': etimsRcptSign,
      if (etimsIntrData != null && etimsIntrData!.isNotEmpty)
        'etimsIntrData': etimsIntrData,
      if (etimsSubmittedAt != null && etimsSubmittedAt!.isNotEmpty)
        'etimsSubmittedAt': etimsSubmittedAt,
      if (etimsSdcDateTime != null && etimsSdcDateTime!.isNotEmpty)
        'etimsSdcDateTime': etimsSdcDateTime,
      if (etimsInvcNo != null) 'etimsInvcNo': etimsInvcNo,
      if (etimsCreditNoteCuNo != null && etimsCreditNoteCuNo!.isNotEmpty)
        'etimsCreditNoteCuNo': etimsCreditNoteCuNo,
      if (etimsCreditNoteQrData != null && etimsCreditNoteQrData!.isNotEmpty)
        'etimsCreditNoteQrData': etimsCreditNoteQrData,
      if (etimsCreditNoteAt != null && etimsCreditNoteAt!.isNotEmpty)
        'etimsCreditNoteAt': etimsCreditNoteAt,
      if (clientPodStamp != null && clientPodStamp!.isNotEmpty)
        'clientPodStamp': clientPodStamp,
      if (clientPodReceiver != null && clientPodReceiver!.isNotEmpty)
        'clientPodReceiver': clientPodReceiver,
      if (clientPodAt != null && clientPodAt!.isNotEmpty)
        'clientPodAt': clientPodAt,
      if (clientPodSha256 != null && clientPodSha256!.isNotEmpty)
        'clientPodSha256': clientPodSha256,
      if (clientPodDocId != null && clientPodDocId!.isNotEmpty)
        'clientPodDocId': clientPodDocId,
    };
  }

  Invoice copyWith({
    String? id,
    String? sourceSubmissionId,
    String? number,
    String? restaurantId,
    String? restaurantName,
    String? date,
    String? dueDate,
    List<InvoiceLineItem>? items,
    double? totalSell,
    double? totalBuy,
    double? deliveryCost,
    double? otherCost,
    double? profit,
    String? notes,
    String? status,
    String? paidDate,
    bool clearPaidDate = false,
    double? paidAmount,
    List<InvoicePayment>? payments,
    String? deletedAt,
    bool clearDeletedAt = false,
    String? originalStatus,
    bool clearOriginalStatus = false,
    String? createdAt,
    String? updatedAt,
    String? vatMode,
    String? cuInvoiceNumber,
    String? cuSerial,
    String? etimsQrData,
    String? etimsRcptSign,
    String? etimsIntrData,
    String? etimsSubmittedAt,
    String? etimsSdcDateTime,
    int? etimsInvcNo,
    String? etimsCreditNoteCuNo,
    String? etimsCreditNoteQrData,
    String? etimsCreditNoteAt,
    bool clearEtims = false,
    String? clientPodStamp,
    String? clientPodReceiver,
    String? clientPodAt,
    String? clientPodSha256,
    String? clientPodDocId,
    bool clearClientPod = false,
  }) {
    return Invoice(
      id: id ?? this.id,
      sourceSubmissionId: sourceSubmissionId ?? this.sourceSubmissionId,
      number: number ?? this.number,
      restaurantId: restaurantId ?? this.restaurantId,
      restaurantName: restaurantName ?? this.restaurantName,
      date: date ?? this.date,
      dueDate: dueDate ?? this.dueDate,
      items: items ?? this.items,
      totalSell: totalSell ?? this.totalSell,
      totalBuy: totalBuy ?? this.totalBuy,
      deliveryCost: deliveryCost ?? this.deliveryCost,
      otherCost: otherCost ?? this.otherCost,
      profit: profit ?? this.profit,
      notes: notes ?? this.notes,
      status: status ?? this.status,
      paidDate: clearPaidDate ? null : (paidDate ?? this.paidDate),
      paidAmount: paidAmount ?? this.paidAmount,
      payments: payments ?? this.payments,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      originalStatus:
          clearOriginalStatus ? null : (originalStatus ?? this.originalStatus),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      vatMode: vatMode ?? this.vatMode,
      cuInvoiceNumber:
          clearEtims ? null : (cuInvoiceNumber ?? this.cuInvoiceNumber),
      cuSerial: clearEtims ? null : (cuSerial ?? this.cuSerial),
      etimsQrData: clearEtims ? null : (etimsQrData ?? this.etimsQrData),
      etimsRcptSign:
          clearEtims ? null : (etimsRcptSign ?? this.etimsRcptSign),
      etimsIntrData:
          clearEtims ? null : (etimsIntrData ?? this.etimsIntrData),
      etimsSubmittedAt:
          clearEtims ? null : (etimsSubmittedAt ?? this.etimsSubmittedAt),
      etimsSdcDateTime:
          clearEtims ? null : (etimsSdcDateTime ?? this.etimsSdcDateTime),
      etimsInvcNo: clearEtims ? null : (etimsInvcNo ?? this.etimsInvcNo),
      etimsCreditNoteCuNo:
          etimsCreditNoteCuNo ?? this.etimsCreditNoteCuNo,
      etimsCreditNoteQrData:
          etimsCreditNoteQrData ?? this.etimsCreditNoteQrData,
      etimsCreditNoteAt: etimsCreditNoteAt ?? this.etimsCreditNoteAt,
      clientPodStamp:
          clearClientPod ? null : (clientPodStamp ?? this.clientPodStamp),
      clientPodReceiver:
          clearClientPod ? null : (clientPodReceiver ?? this.clientPodReceiver),
      clientPodAt: clearClientPod ? null : (clientPodAt ?? this.clientPodAt),
      clientPodSha256:
          clearClientPod ? null : (clientPodSha256 ?? this.clientPodSha256),
      clientPodDocId:
          clearClientPod ? null : (clientPodDocId ?? this.clientPodDocId),
    );
  }
}
