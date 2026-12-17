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
    this.boughtAt = '',
    this.delegatedToWorker = false,
    this.delegatedBudget = 0,
    this.delegatedAmountSpent = 0,
    this.delegatedQtyBought = 0,
    this.delegatedBoughtBy = '',
    this.delegatedBoughtAt = '',
    this.appliedToInvoiceCost = false,
    this.loadedByWorker = false,
    this.loadedByName = '',
    this.loadedAt = '',
    this.updatedAt = '',
  });

  final String id;
  final String checklistId;
  final int sortOrder;
  final String itemName;
  final double qty;
  final String unit;
  final bool boughtByOwner;
  final String boughtAt;
  final bool delegatedToWorker;
  final double delegatedBudget;
  final double delegatedAmountSpent;
  final double delegatedQtyBought;
  final String delegatedBoughtBy;
  final String delegatedBoughtAt;
  final bool appliedToInvoiceCost;
  final bool loadedByWorker;
  final String loadedByName;
  final String loadedAt;
  final String updatedAt;

  bool get hasDelegatedPurchase =>
      delegatedToWorker && delegatedAmountSpent > 0;

  bool get isReadyForLoading => boughtByOwner || hasDelegatedPurchase;

  factory GroundChecklistItem.fromJson(Map<String, dynamic> json) {
    return GroundChecklistItem(
      id: (json['id'] ?? '').toString(),
      checklistId: (json['checklist_id'] ?? '').toString(),
      sortOrder: AppHelpers.parseInt(json['sort_order']),
      itemName: (json['item_name'] ?? '').toString(),
      qty: AppHelpers.parseDouble(json['qty'], 1),
      unit: (json['unit'] ?? 'kgs').toString(),
      boughtByOwner: json['bought_by_owner'] == true ||
          json['bought_by_owner'] == 1,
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
      loadedByWorker: json['loaded_by_worker'] == true ||
          json['loaded_by_worker'] == 1,
      loadedByName: (json['loaded_by_name'] ?? '').toString(),
      loadedAt: (json['loaded_at'] ?? '').toString(),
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
