import 'app_helpers.dart';

class GroundChecklistItem {
  const GroundChecklistItem({
    required this.id,
    required this.checklistId,
    this.sortOrder = 0,
    required this.itemName,
    this.qty = 1,
    this.unit = 'kgs',
    this.boughtByOwner = false,
    this.boughtQty = 0,
    this.boughtLocation = '',
    this.boughtAt = '',
    this.delegatedToWorker = false,
    this.delegatedBudget = 0,
    this.delegatedAmountSpent = 0,
    this.delegatedQtyBought = 0,
    this.delegatedBoughtBy = '',
    this.delegatedBoughtAt = '',
    this.appliedToInvoiceCost = false,
    this.loadedByWorker = false,
    this.loadedQty = 0,
    this.loadedByName = '',
    this.loadedAt = '',
    this.ownerNote = '',
    this.workerNote = '',
    this.workerNoteBy = '',
    this.unifiedRetired = false,
    this.repacked = false,
    this.repackedBy = '',
    this.repackedAt = '',
    this.shortageQty = 0,
    this.shortageNote = '',
    this.updatedAt = '',
  });

  final String id;
  final String checklistId;
  final int sortOrder;
  final String itemName;
  final double qty;
  final String unit;
  final bool boughtByOwner;
  final double boughtQty;
  final String boughtLocation;
  final String boughtAt;
  final bool delegatedToWorker;
  final double delegatedBudget;
  final double delegatedAmountSpent;
  final double delegatedQtyBought;
  final String delegatedBoughtBy;
  final String delegatedBoughtAt;
  final bool appliedToInvoiceCost;
  final bool loadedByWorker;
  final double loadedQty;
  final String loadedByName;
  final String loadedAt;
  final String ownerNote;
  final String workerNote;
  final String workerNoteBy;
  final bool unifiedRetired;
  final bool repacked;
  final String repackedBy;
  final String repackedAt;
  final double shortageQty;
  final String shortageNote;
  final String updatedAt;

  bool get hasDelegatedPurchase =>
      delegatedToWorker && delegatedAmountSpent > 0;

  double get effectiveLoadedQty =>
      (loadedQty > 0 ? loadedQty : (loadedByWorker ? qty : 0.0)).clamp(0.0, qty);

  double get effectiveBoughtQty {
    final ownerPart = boughtQty > 0 ? boughtQty : (boughtByOwner ? qty : 0.0);
    final workerPart = hasDelegatedPurchase
        ? (delegatedQtyBought > 0 ? delegatedQtyBought : qty)
        : 0.0;
    final sum = (ownerPart + workerPart).clamp(0.0, qty);
    final loadedPart = effectiveLoadedQty;
    return sum >= loadedPart ? sum : loadedPart;
  }

  int get loadedPercent =>
      qty > 0 ? ((effectiveLoadedQty / qty) * 100).round().clamp(0, 100) : 0;

  double get remainingToBuy => (qty - effectiveBoughtQty).clamp(0.0, qty);
  double get remainingToLoad => (qty - effectiveLoadedQty).clamp(0.0, qty);

  bool get isReadyForLoading => effectiveBoughtQty > 0 || boughtByOwner || hasDelegatedPurchase;

  factory GroundChecklistItem.fromJson(Map<String, dynamic> json) {
    final q = AppHelpers.parseDouble(json['qty'], 1);
    final boughtFlag =
        json['bought_by_owner'] == true || json['bought_by_owner'] == 1;
    final rawBoughtQty = AppHelpers.parseDouble(json['bought_qty']);
    final loadedFlag =
        json['loaded_by_worker'] == true || json['loaded_by_worker'] == 1;
    final rawLoadedQty = AppHelpers.parseDouble(json['loaded_qty']);
    return GroundChecklistItem(
      id: (json['id'] ?? '').toString(),
      checklistId: (json['checklist_id'] ?? '').toString(),
      sortOrder: AppHelpers.parseInt(json['sort_order']),
      itemName: (json['item_name'] ?? '').toString(),
      qty: q,
      unit: (json['unit'] ?? 'kgs').toString(),
      boughtByOwner: boughtFlag,
      boughtQty: rawBoughtQty > 0 ? rawBoughtQty : (boughtFlag ? q : 0),
      boughtLocation: (json['bought_location'] ?? '').toString(),
      boughtAt: (json['bought_at'] ?? '').toString(),
      delegatedToWorker: json['delegated_to_worker'] == true ||
          json['delegated_to_worker'] == 1,
      delegatedBudget: AppHelpers.parseDouble(json['delegated_budget']),
      delegatedAmountSpent:
          AppHelpers.parseDouble(json['delegated_amount_spent']),
      delegatedQtyBought:
          AppHelpers.parseDouble(json['delegated_qty_bought']),
      delegatedBoughtBy: (json['delegated_bought_by'] ?? '').toString(),
      delegatedBoughtAt: (json['delegated_bought_at'] ?? '').toString(),
      appliedToInvoiceCost: json['applied_to_invoice_cost'] == true ||
          json['applied_to_invoice_cost'] == 1,
      loadedByWorker: loadedFlag,
      loadedQty: rawLoadedQty > 0 ? rawLoadedQty : (loadedFlag ? q : 0),
      loadedByName: (json['loaded_by_name'] ?? '').toString(),
      loadedAt: (json['loaded_at'] ?? '').toString(),
      ownerNote: (json['owner_note'] ?? '').toString(),
      workerNote: (json['worker_note'] ?? '').toString(),
      workerNoteBy: (json['worker_note_by'] ?? '').toString(),
      unifiedRetired:
          json['unified_retired'] == true || json['unified_retired'] == 1,
      repacked: json['repacked'] == true || json['repacked'] == 1,
      repackedBy: (json['repacked_by'] ?? '').toString(),
      repackedAt: (json['repacked_at'] ?? '').toString(),
      shortageQty: AppHelpers.parseDouble(json['shortage_qty']),
      shortageNote: (json['shortage_note'] ?? '').toString(),
      updatedAt: (json['updated_at'] ?? '').toString(),
    );
  }
}

class GroundChecklist {
  const GroundChecklist({
    required this.id,
    required this.invoiceId,
    required this.invoiceNumber,
    required this.restaurantName,
    required this.invoiceDate,
    this.status = 'active',
    this.createdAt = '',
    this.updatedAt = '',
    this.items = const [],
  });

  final String id;
  final String invoiceId;
  final String invoiceNumber;
  final String restaurantName;
  final String invoiceDate;
  final String status;
  final String createdAt;
  final String updatedAt;
  final List<GroundChecklistItem> items;

  int get boughtCount => items.where((i) => i.isReadyForLoading).length;
  int get loadedCount => items.where((i) => i.loadedByWorker).length;
  double get delegatedSpentTotal => items.fold<double>(
      0, (sum, i) => sum + (i.hasDelegatedPurchase ? i.delegatedAmountSpent : 0));
  bool get isAllLoaded =>
      items.isNotEmpty && items.every((i) => i.loadedByWorker);

  factory GroundChecklist.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final parsedItems = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map(
              (m) =>
                  GroundChecklistItem.fromJson(Map<String, dynamic>.from(m)),
            )
            .toList()
        : const <GroundChecklistItem>[];
    return GroundChecklist(
      id: (json['id'] ?? '').toString(),
      invoiceId: (json['invoice_id'] ?? '').toString(),
      invoiceNumber: (json['invoice_number'] ?? '').toString(),
      restaurantName: (json['restaurant_name'] ?? '').toString(),
      invoiceDate: (json['invoice_date'] ?? '').toString(),
      status: (json['status'] ?? 'active').toString(),
      createdAt: (json['created_at'] ?? '').toString(),
      updatedAt: (json['updated_at'] ?? '').toString(),
      items: parsedItems,
    );
  }
}

class UnifiedProductAllocation {
  const UnifiedProductAllocation({
    required this.itemId,
    required this.checklistId,
    required this.invoiceId,
    required this.invoiceNumber,
    required this.restaurantName,
    required this.qty,
    this.boughtQty = 0,
    this.loadedQty = 0,
    this.delegatedToWorker = false,
  });

  final String itemId;
  final String checklistId;
  final String invoiceId;
  final String invoiceNumber;
  final String restaurantName;
  final double qty;
  final double boughtQty;
  final double loadedQty;
  final bool delegatedToWorker;

  factory UnifiedProductAllocation.fromJson(Map<String, dynamic> json) {
    return UnifiedProductAllocation(
      itemId: (json['item_id'] ?? '').toString(),
      checklistId: (json['checklist_id'] ?? '').toString(),
      invoiceId: (json['invoice_id'] ?? '').toString(),
      invoiceNumber: (json['invoice_number'] ?? '').toString(),
      restaurantName: (json['restaurant_name'] ?? '').toString(),
      qty: AppHelpers.parseDouble(json['qty'], 1),
      boughtQty: AppHelpers.parseDouble(json['bought_qty']),
      loadedQty: AppHelpers.parseDouble(json['loaded_qty']),
      delegatedToWorker: json['delegated_to_worker'] == true ||
          json['delegated_to_worker'] == 1,
    );
  }
}

class UnifiedProductChecklist {
  const UnifiedProductChecklist({
    required this.key,
    required this.itemName,
    required this.unit,
    required this.totalQty,
    this.boughtQty = 0,
    this.delegatedQtyBought = 0,
    this.delegatedAmountSpent = 0,
    this.loadedQty = 0,
    this.remainingToBuy = 0,
    this.remainingToLoad = 0,
    this.loadedPercent = 0,
    this.delegatedToWorker = false,
    this.boughtLocation = '',
    this.ownerNote = '',
    this.workerNote = '',
    this.workerNoteBy = '',
    this.itemIds = const [],
    this.breakdown = const [],
  });

  final String key;
  final String itemName;
  final String unit;
  final double totalQty;
  final double boughtQty;
  final double delegatedQtyBought;
  final double delegatedAmountSpent;
  final double loadedQty;
  final double remainingToBuy;
  final double remainingToLoad;
  final int loadedPercent;
  final bool delegatedToWorker;
  final String boughtLocation;
  final String ownerNote;
  final String workerNote;
  final String workerNoteBy;
  final List<String> itemIds;
  final List<UnifiedProductAllocation> breakdown;

  double get availableBoughtQty {
    final sum = (boughtQty + delegatedQtyBought).clamp(0.0, totalQty);
    final loaded = loadedQty.clamp(0.0, totalQty);
    return sum >= loaded ? sum : loaded;
  }

  String formatQty(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

  String get breakdownExplanation {
    if (breakdown.isEmpty) return '';
    final parts = breakdown
        .map((b) => '${b.restaurantName} (${formatQty(b.qty)} $unit · ${b.invoiceNumber})')
        .join(' + ');
    return '${formatQty(totalQty)} $unit = $parts';
  }

  factory UnifiedProductChecklist.fromJson(Map<String, dynamic> json) {
    final rawIds = json['item_ids'];
    final rawBreakdown = json['breakdown'];
    return UnifiedProductChecklist(
      key: (json['key'] ?? '').toString(),
      itemName: (json['item_name'] ?? '').toString(),
      unit: (json['unit'] ?? 'kgs').toString(),
      totalQty: AppHelpers.parseDouble(json['total_qty'], 1),
      boughtQty: AppHelpers.parseDouble(json['bought_qty']),
      delegatedQtyBought: AppHelpers.parseDouble(json['delegated_qty_bought']),
      delegatedAmountSpent:
          AppHelpers.parseDouble(json['delegated_amount_spent']),
      loadedQty: AppHelpers.parseDouble(json['loaded_qty']),
      remainingToBuy: AppHelpers.parseDouble(json['remaining_to_buy']),
      remainingToLoad: AppHelpers.parseDouble(json['remaining_to_load']),
      loadedPercent: AppHelpers.parseInt(json['loaded_percent']),
      delegatedToWorker: json['delegated_to_worker'] == true ||
          json['delegated_to_worker'] == 1,
      boughtLocation: (json['bought_location'] ?? '').toString(),
      ownerNote: (json['owner_note'] ?? '').toString(),
      workerNote: (json['worker_note'] ?? '').toString(),
      workerNoteBy: (json['worker_note_by'] ?? '').toString(),
      itemIds: rawIds is List
          ? rawIds.map((e) => e.toString()).toList()
          : const [],
      breakdown: rawBreakdown is List
          ? rawBreakdown
              .whereType<Map>()
              .map(
                (m) => UnifiedProductAllocation.fromJson(
                  Map<String, dynamic>.from(m),
                ),
              )
              .toList()
          : const [],
    );
  }
}
