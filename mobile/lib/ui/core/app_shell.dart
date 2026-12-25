import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/staging_repository.dart';
import '../../data/repositories/vault_repository.dart';
import '../../data/services/crypto_service.dart';
import '../../data/services/duplicate_detector_service.dart';
import '../../data/services/instant_patch_service.dart';
import '../../data/services/local_storage_service.dart';
import '../../data/services/ocr_consensus_service.dart';
import '../../data/services/personal_vault_service.dart';
import '../../data/services/remote_update_service.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/models.dart';
import '../features/clerk/clerk_submissions_screen.dart';
import '../features/clerk/clerk_view_model.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/dashboard/dashboard_view_model.dart';
import '../features/dashboard/overdue_notification_service.dart';
import '../features/dashboard/signature_scanner_sheet.dart';
import '../features/dashboard/update_checker_sheet.dart';
import '../features/documents/document_ocr_converter.dart';
import '../features/documents/document_ocr_import_sheet.dart';
import '../features/documents/document_studio_screen.dart';
import '../features/documents/pdf_form_filler_screen.dart';
import '../features/expenses/expenses_hub_screen.dart';
import '../features/expenses/expenses_view_model.dart';
import '../features/invoices/invoice_detail_screen.dart';
import '../features/invoices/invoice_editor_screen.dart';
import '../features/invoices/invoices_list_screen.dart';
import '../features/invoices/invoices_view_model.dart';
import '../features/invoices/recycle_bin_screen.dart';
import '../features/kra/kra_tax_center_screen.dart';
import '../features/pricelists/pricelist_editor_screen.dart';
import '../features/pricelists/pricelists_screen.dart';
import '../features/pricelists/pricelists_view_model.dart';
import '../features/reports/reports_screen.dart';
import '../features/reports/reports_view_model.dart';
import '../features/reports/statements_screen.dart';
import '../features/restaurants/restaurants_screen.dart';
import '../features/restaurants/restaurants_view_model.dart';
import '../features/scanner/docket_scanner_sheet.dart';
import '../features/vault/personal_vault_screen.dart';
import '../features/vehicle/vehicle_fleet_screen.dart';
import 'developer_preview.dart';
import 'latest_update_notes.dart';
import 'theme/app_theme.dart';

/// Authenticated workspace shell with Material 3 `NavigationBar`,
/// live clerk staging badge, cross-feature navigation & scanner wiring,
/// `AppMotion` transitions, and `PopScope` back handling.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.initialTabIndex = 0,
    this.onSignedOut,
    this.autoInitializeDashboard = true,
    this.updateManifestUrl = defaultUpdateManifestUrl,
    this.dashboardViewModel,
    this.clerkViewModel,
    this.invoicesViewModel,
    this.restaurantsViewModel,
    this.priceListsViewModel,
    this.expensesViewModel,
    this.reportsViewModel,
    this.signatureImagePicker,
  });

  static const String defaultUpdateManifestUrl =
      'https://towntreasuregroceries.github.io/Town-Treasure-App/app-update.json';

  final int initialTabIndex;
  final VoidCallback? onSignedOut;
  final bool autoInitializeDashboard;
  final String updateManifestUrl;
  final DashboardViewModel? dashboardViewModel;
  final ClerkViewModel? clerkViewModel;
  final InvoicesViewModel? invoicesViewModel;
  final RestaurantsViewModel? restaurantsViewModel;
  final PriceListsViewModel? priceListsViewModel;
  final ExpensesViewModel? expensesViewModel;
  final ReportsViewModel? reportsViewModel;
  final ImageBytesPicker? signatureImagePicker;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  // Stack indices: 0 = Dashboard, 1 = Invoices, 2 = Clerks, 3 = More.
  late int _tabIndex;
  late final Set<int> _mountedTabs;
  bool _vmsInitialized = false;
  StreamSubscription<String?>? _notifTapSub;

  DashboardViewModel? _ownedDashboardVm;
  ClerkViewModel? _ownedClerkVm;
  InvoicesViewModel? _ownedInvoicesVm;
  RestaurantsViewModel? _ownedRestaurantsVm;
  PriceListsViewModel? _ownedPriceListsVm;
  ExpensesViewModel? _ownedExpensesVm;
  ReportsViewModel? _ownedReportsVm;

  DashboardViewModel get _dashboardVm =>
      widget.dashboardViewModel ?? _ownedDashboardVm!;
  ClerkViewModel get _clerkVm => widget.clerkViewModel ?? _ownedClerkVm!;
  InvoicesViewModel get _invoicesVm =>
      widget.invoicesViewModel ?? _ownedInvoicesVm!;
  RestaurantsViewModel get _restaurantsVm =>
      widget.restaurantsViewModel ?? _ownedRestaurantsVm!;
  PriceListsViewModel get _priceListsVm =>
      widget.priceListsViewModel ?? _ownedPriceListsVm!;
  ExpensesViewModel get _expensesVm =>
      widget.expensesViewModel ?? _ownedExpensesVm!;
  ReportsViewModel get _reportsVm =>
      widget.reportsViewModel ?? _ownedReportsVm!;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTabIndex.clamp(0, 3);
    _mountedTabs = <int>{_tabIndex};
    _notifTapSub = FlutterLocalOverdueNotificationGateway.onNotificationTap
        .listen(_handleNotificationTapPayload);
  }

  void _handleNotificationTapPayload(String? payload) {
    if (!mounted || payload == null || payload.isEmpty) return;
    if (payload == NotificationCategory.appUpdates.name) {
      _openUpdateChecker();
    } else if (payload == NotificationCategory.clerkSubmissions.name) {
      _selectTab(2);
    } else if (payload == NotificationCategory.overdueInvoices.name) {
      _selectTab(1);
    } else if (payload == NotificationCategory.payrollDue.name) {
      _openExpensesHub(initialTabIndex: 1);
    } else if (payload == NotificationCategory.recurringBills.name) {
      _openExpensesHub(initialTabIndex: 2);
    } else if (payload == NotificationCategory.monthlyStatements.name) {
      _openStatements();
    } else if (payload == NotificationCategory.documentExpiry.name) {
      _openPersonalVault();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_vmsInitialized) return;
    _vmsInitialized = true;

    final vault = context.read<VaultRepository>();
    final auth = context.read<AuthRepository>();
    final staging = context.read<StagingRepository>();
    final supabase = context.read<SupabaseGateway>();
    final storage = context.read<LocalStorageService>();
    final ocr = context.read<OcrConsensusService>();
    final duplicateDetector = context.read<DuplicateDetectorService>();

    if (widget.dashboardViewModel == null) {
      RemoteUpdateService? updateService;
      try {
        updateService = context.read<RemoteUpdateService>();
      } catch (_) {
        updateService = null;
      }
      _ownedDashboardVm = DashboardViewModel(
        vaultRepository: vault,
        authRepository: auth,
        stagingRepository: staging,
        localStorage: storage,
        updateService: updateService,
        updateManifestUrl: widget.updateManifestUrl,
      );
    }
    if (widget.clerkViewModel == null) {
      _ownedClerkVm = ClerkViewModel(
        stagingRepository: staging,
        vaultRepository: vault,
        supabase: supabase,
        localStorage: storage,
        ocrService: ocr,
        duplicateDetector: duplicateDetector,
      );
    }
    if (widget.invoicesViewModel == null) {
      _ownedInvoicesVm = InvoicesViewModel(vault: vault);
    }
    if (widget.restaurantsViewModel == null) {
      _ownedRestaurantsVm = RestaurantsViewModel(vault: vault);
    }
    if (widget.priceListsViewModel == null) {
      _ownedPriceListsVm = PriceListsViewModel(vault: vault);
    }
    if (widget.expensesViewModel == null) {
      _ownedExpensesVm = ExpensesViewModel(vault: vault);
    }
    if (widget.reportsViewModel == null) {
      _ownedReportsVm = ReportsViewModel(vault: vault);
    }
    // Hydrate pending clerk badge & banner count immediately even while the
    // Clerks tab widget remains lazily unmounted until opened.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_clerkVm.loadSubmissions());
        unawaited(_maybeShowUpdatedNotice(storage));
      }
    });
  }

  Future<void> _maybeShowUpdatedNotice(LocalStorageService storage) async {
    final shouldShow = await LatestUpdateNotes.hasUnseenUpdate(storage);
    if (!shouldShow || !mounted) return;
    final patchNo = await InstantPatchService().readCurrentPatchNumber();
    if (!mounted) return;
    await LatestUpdateNotes.markSeen(storage);
    if (!mounted) return;
    await LatestUpdateNotes.showUpdatedDialog(context, patchNumber: patchNo);
  }

  @override
  void dispose() {
    _notifTapSub?.cancel();
    _ownedDashboardVm?.dispose();
    _ownedClerkVm?.dispose();
    _ownedInvoicesVm?.dispose();
    _ownedRestaurantsVm?.dispose();
    _ownedPriceListsVm?.dispose();
    _ownedExpensesVm?.dispose();
    _ownedReportsVm?.dispose();
    super.dispose();
  }

  int get _navSelectedIndex {
    return switch (_tabIndex) {
      0 => 0,
      1 => 1,
      2 => 3,
      3 => 4,
      _ => 0,
    };
  }

  void _selectTab(int nextTabIndex) {
    final clamped = nextTabIndex.clamp(0, 3);
    if (_tabIndex == clamped) {
      if (clamped == 2) {
        _clerkVm.loadSubmissions();
      }
      return;
    }
    setState(() {
      _mountedTabs.add(clamped);
      _tabIndex = clamped;
    });
    if (clamped == 2) {
      _clerkVm.loadSubmissions();
    }
  }

  void _onNavDestinationSelected(int navIndex) {
    switch (navIndex) {
      case 0:
        _selectTab(0);
      case 1:
        _selectTab(1);
      case 2:
        _openNewOrScanSheet();
      case 3:
        _selectTab(2);
      case 4:
        _selectTab(3);
    }
  }

  Future<List<InvoiceLineItem>?> _openDocketScannerForInvoice(
    BuildContext ctx,
  ) async {
    final ocr = ctx.read<OcrConsensusService>();
    final output = await DocketScannerSheet.show(
      ctx,
      ocrService: ocr,
      mode: ScannerTargetMode.docket,
    );
    if (output == null) return null;
    if (output.docketResult != null) {
      return output.docketResult!.items;
    }
    if (output.csvItems.isNotEmpty) {
      return output.csvItems;
    }
    return null;
  }

  Future<List<PriceListItem>?> _openPriceListScanner(BuildContext ctx) async {
    final ocr = ctx.read<OcrConsensusService>();
    final output = await DocketScannerSheet.show(
      ctx,
      ocrService: ocr,
      mode: ScannerTargetMode.priceList,
    );
    return output?.priceListResult?.items;
  }

  Future<void> _openInvoiceEditor({
    Invoice? initialInvoice,
    List<InvoiceLineItem>? prefillItems,
    String? prefillRestaurantId,
    String? prefillDate,
  }) async {
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (routeContext) => InvoiceEditorScreen(
          initialInvoice: initialInvoice,
          prefillItems: prefillItems,
          prefillRestaurantId: prefillRestaurantId,
          prefillDate: prefillDate,
          onOpenScanner: _openDocketScannerForInvoice,
          onSaved: (saved) {
            Navigator.of(routeContext).pushReplacement(
              MaterialPageRoute<void>(
                builder: (_) => InvoiceDetailScreen(
                  invoiceId: saved.id,
                  onOpenScanner: _openDocketScannerForInvoice,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openInvoiceDetailById(String invoiceId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => InvoiceDetailScreen(
          invoiceId: invoiceId,
          onOpenScanner: _openDocketScannerForInvoice,
        ),
      ),
    );
  }

  Future<void> _openStatements({String? initialRestaurantId}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StatementsScreen(
          viewModel: _reportsVm,
          initialRestaurantId: initialRestaurantId,
        ),
      ),
    );
  }

  Future<void> _openRestaurants() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (routeContext) => RestaurantsScreen(
          viewModel: _restaurantsVm,
          onQuickStatement: (restaurant) {
            Navigator.of(routeContext).push(
              MaterialPageRoute<void>(
                builder: (_) => StatementsScreen(
                  viewModel: _reportsVm,
                  initialRestaurantId: restaurant.id,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openPriceLists() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PriceListsScreen(
          viewModel: _priceListsVm,
          onOpenScanner: _openPriceListScanner,
        ),
      ),
    );
  }

  Future<void> _openExpensesHub({int initialTabIndex = 0}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ExpensesHubScreen(
          viewModel: _expensesVm,
          initialTabIndex: initialTabIndex,
        ),
      ),
    );
  }

  Future<void> _openDeliveryVehicle({int initialTabIndex = 0}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => VehicleFleetScreen(
          initialTabIndex: initialTabIndex,
        ),
      ),
    );
  }

  Future<void> _openReports() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (routeContext) => ReportsScreen(
          viewModel: _reportsVm,
          onOpenStatements: () {
            Navigator.of(routeContext).push(
              MaterialPageRoute<void>(
                builder: (_) => StatementsScreen(viewModel: _reportsVm),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openRecycleBin() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RecycleBinScreen(viewModel: _invoicesVm),
      ),
    );
  }

  Future<void> _openPersonalVault() async {
    final vault = context.read<VaultRepository>();
    PersonalVaultService? vaultService;
    try {
      vaultService = context.read<PersonalVaultService>();
    } catch (_) {
      vaultService = PersonalVaultService(
        cryptoService: context.read<CryptoService>(),
        localStorage: context.read<LocalStorageService>(),
        supabase: context.read<SupabaseGateway>(),
      );
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PersonalVaultScreen(
          vault: vault,
          vaultService: vaultService!,
          authRepository: context.read<AuthRepository>(),
        ),
      ),
    );
  }

  Future<void> _openKraTaxCenter() async {
    final vault = context.read<VaultRepository>();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => KraTaxCenterScreen(vault: vault),
      ),
    );
  }

  Future<void> _openPdfFormFiller() async {
    final vault = context.read<VaultRepository>();
    PersonalVaultService? vaultService;
    try {
      vaultService = context.read<PersonalVaultService>();
    } catch (_) {
      vaultService = PersonalVaultService(
        cryptoService: context.read<CryptoService>(),
        localStorage: context.read<LocalStorageService>(),
        supabase: context.read<SupabaseGateway>(),
      );
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PdfFormFillerScreen(
          vault: vault,
          personalVaultService: vaultService,
        ),
      ),
    );
  }

  Future<void> _openDocumentStudio() async {
    final vault = context.read<VaultRepository>();
    final ocr = context.read<OcrConsensusService>();
    PersonalVaultService? vaultService;
    try {
      vaultService = context.read<PersonalVaultService>();
    } catch (_) {
      vaultService = PersonalVaultService(
        cryptoService: context.read<CryptoService>(),
        localStorage: context.read<LocalStorageService>(),
        supabase: context.read<SupabaseGateway>(),
      );
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => DocumentStudioScreen(
          vault: vault,
          personalVaultService: vaultService,
          ocrService: ocr,
        ),
      ),
    );
  }

  Future<void> _openScanToDeliveryNote() async {
    final vault = context.read<VaultRepository>();
    final ocr = context.read<OcrConsensusService>();
    final output = await DocumentOcrImportSheet.show(
      context,
      vault: vault,
      ocrService: ocr,
      initialMode: DocSmartConversionMode.deliveryNote,
    );
    if (output == null || !mounted) return;
    await vault.saveBrandedDocument(output.document);
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => BrandedDocumentEditorScreen(
          initialDocument: output.document,
          vault: vault,
          ocrService: ocr,
        ),
      ),
    );
  }

  Future<void> _openSignatureScanner() async {
    final vault = context.read<VaultRepository>();
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SignatureScannerSheet(
        initialSignatureUri: vault.settings.signature,
        onSaveSignature: _dashboardVm.saveSignature,
        imagePicker: widget.signatureImagePicker,
      ),
    );
  }

  Future<void> _openLegacyWebMergeDialog() async {
    final vault = context.read<VaultRepository>();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Expanded(child: Text('Checking old Web App backup...')),
          ],
        ),
      ),
    );

    LegacyWebSyncReport report;
    try {
      report = await vault.inspectAndMergeLegacyWebVault(applyMerge: false);
    } catch (e) {
      report = LegacyWebSyncReport(
        legacyFound: false,
        message: 'Could not reach old Web App backup right now: $e',
      );
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    final byMonth = report.missingInvoicesByMonth;
    final monthLines = byMonth.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Old Web App Sync Check'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                report.message,
                style: const TextStyle(fontSize: 13.5, height: 1.4),
              ),
              if (report.totalMissingRecords > 0) ...[
                const SizedBox(height: 12),
                if (report.missingInvoices.isNotEmpty) ...[
                  Text(
                    'Missing Invoices (${report.missingInvoices.length}):',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final entry in monthLines)
                    Text(
                      '• ${entry.key}: ${entry.value} invoice${entry.value == 1 ? '' : 's'}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                ],
                if (report.missingRestaurantsCount > 0)
                  Text('• Restaurants: ${report.missingRestaurantsCount}'),
                if (report.missingExpensesCount > 0)
                  Text('• Expenses: ${report.missingExpensesCount}'),
                if (report.missingStaffCount > 0)
                  Text('• Staff: ${report.missingStaffCount}'),
                if (report.missingPriceListsCount > 0)
                  Text('• Price Lists: ${report.missingPriceListsCount}'),
                const SizedBox(height: 10),
                const Text(
                  'Existing Android records and recently scanned duplicates will NOT be overwritten or duplicated.',
                  style: TextStyle(fontSize: 12, color: AppTheme.slateMuted),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(report.totalMissingRecords > 0 ? 'Cancel' : 'Close'),
          ),
          if (report.totalMissingRecords > 0)
            FilledButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                final merged = await vault.inspectAndMergeLegacyWebVault(
                  applyMerge: true,
                );
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(merged.message),
                    backgroundColor: AppTheme.forestGreen,
                  ),
                );
              },
              icon: const Icon(Icons.playlist_add_check_outlined),
              label: const Text('Merge Missing Data'),
            ),
        ],
      ),
    );
  }

  Future<void> _openUpdateChecker() async {
    final updateService = context.read<RemoteUpdateService>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => UpdateCheckerSheet(
        updateService: updateService,
        manifestUrl: _dashboardVm.effectiveUpdateManifestUrl,
      ),
    );
  }

  Future<void> _confirmAndSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign Out'),
        content: const Text(
          'Your latest encrypted data will be synced before signing out. Continue?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await _dashboardVm.signOut();
    if (ok && mounted) {
      widget.onSignedOut?.call();
    }
  }

  Future<void> _startScanToInvoice(ScannerTargetMode mode) async {
    final ocr = context.read<OcrConsensusService>();
    final vault = context.read<VaultRepository>();
    final output = await DocketScannerSheet.show(
      context,
      ocrService: ocr,
      mode: mode,
    );
    if (!mounted || output == null) return;

    if (output.docketResult != null) {
      final docket = output.docketResult!;
      final resolution = Restaurant.resolveName(
        docket.restaurantName,
        vault.restaurants,
      );
      final matchedRestId =
          resolution.status == RestaurantResolutionStatus.matched
              ? resolution.restaurant?.id
              : null;
      await _openInvoiceEditor(
        prefillItems: docket.items,
        prefillRestaurantId: matchedRestId,
        prefillDate: docket.date,
      );
      return;
    }

    if (output.csvItems.isNotEmpty) {
      await _openInvoiceEditor(prefillItems: output.csvItems);
    }
  }

  Future<void> _startScanToPriceList() async {
    final ocr = context.read<OcrConsensusService>();
    final output = await DocketScannerSheet.show(
      context,
      ocrService: ocr,
      mode: ScannerTargetMode.priceList,
    );
    if (!mounted) return;
    final items = output?.priceListResult?.items;
    if (items == null || items.isEmpty) return;

    final result = await _priceListsVm.createFromScannedItems(items);
    if (!mounted) return;
    if (result.saved != null) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PriceListEditorScreen(
            priceListId: result.saved!.id,
            viewModel: _priceListsVm,
            onOpenScanner: _openPriceListScanner,
          ),
        ),
      );
      return;
    }
    await _openPriceLists();
  }

  Future<void> _openNewOrScanSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            key: const Key('new_scan_action_sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: AppTheme.borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                'Quick Create & Scan',
                style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.slateInk,
                    ),
              ),
              const SizedBox(height: 10),
              ListTile(
                key: const Key('action_new_invoice'),
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.sageTint,
                  foregroundColor: AppTheme.forestGreen,
                  child: Icon(Icons.receipt_long_outlined),
                ),
                title: const Text('New Invoice'),
                subtitle: const Text('Create an invoice or draft manually'),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _openInvoiceEditor();
                },
              ),
              ListTile(
                key: const Key('action_scan_docket'),
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.sageTint,
                  foregroundColor: AppTheme.forestGreen,
                  child: Icon(Icons.document_scanner_outlined),
                ),
                title: const Text('Scan Delivery Docket (OCR)'),
                subtitle: const Text('Capture docket photos and auto-fill invoice'),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _startScanToInvoice(ScannerTargetMode.docket);
                },
              ),
              ListTile(
                key: const Key('action_import_csv_invoice'),
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.sageTint,
                  foregroundColor: AppTheme.forestGreen,
                  child: Icon(Icons.upload_file_outlined),
                ),
                title: const Text('Import CSV to Invoice'),
                subtitle: const Text('Paste produce line items from CSV'),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _startScanToInvoice(ScannerTargetMode.csvImport);
                },
              ),
              ListTile(
                key: const Key('action_scan_pricelist'),
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.sageTint,
                  foregroundColor: AppTheme.forestGreen,
                  child: Icon(Icons.price_change_outlined),
                ),
                title: const Text('Scan Price List (OCR)'),
                subtitle: const Text('Extract a produce price sheet from photos'),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _startScanToPriceList();
                },
              ),
              ListTile(
                key: const Key('action_scan_delivery_note'),
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.sageTint,
                  foregroundColor: AppTheme.forestGreen,
                  child: Icon(Icons.local_shipping_outlined),
                ),
                title: const Text('Scan Invoice -> Delivery Note'),
                subtitle: const Text(
                  'Extract deliverable items & quantities only (no prices)',
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _openScanToDeliveryNote();
                },
              ),
              ListTile(
                key: const Key('action_new_branded_doc'),
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.sageTint,
                  foregroundColor: AppTheme.forestGreen,
                  child: Icon(Icons.article_outlined),
                ),
                title: const Text('Branded Document Studio'),
                subtitle: const Text(
                  'Create Word-style letters, quotes & notices on official PDF',
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _openDocumentStudio();
                },
              ),
              ListTile(
                key: const Key('action_fill_stamp_pdf'),
                leading: const CircleAvatar(
                  backgroundColor: AppTheme.successSurface,
                  foregroundColor: AppTheme.forestGreenDeep,
                  child: Icon(Icons.edit_note),
                ),
                title: const Text('Fill, Sign & Stamp PDF'),
                subtitle: const Text(
                  'Fill any KRA or business form, add company stamp & signature',
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _openPdfFormFiller();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount = context.watch<StagingRepository>().pendingCount;
    final updateService = context.read<RemoteUpdateService>();

    return PopScope(
      canPop: _tabIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tabIndex != 0) {
          _selectTab(0);
        }
      },
      child: Scaffold(
        // Direct IndexedStack with lazy per-tab mounting avoids wrapping the
        // full widget tree in an Opacity saveLayer() on every tab switch.
        body: IndexedStack(
          index: _tabIndex,
          children: [
            _mountedTabs.contains(0)
                ? HeroMode(
                    enabled: _tabIndex == 0,
                    child: DashboardScreen(
                      viewModel: _dashboardVm,
                      updateService: updateService,
                      updateManifestUrl: widget.updateManifestUrl,
                      autoInitialize: widget.autoInitializeDashboard,
                      signatureImagePicker: widget.signatureImagePicker,
                      onOpenClerkInbox: () => _selectTab(2),
                      onOpenInvoicesTab: () => _selectTab(1),
                      onOpenExpensesHub: (tabIndex) =>
                          _openExpensesHub(initialTabIndex: tabIndex),
                      onOpenStatements: _openStatements,
                      onOpenKraTaxCenter: _openKraTaxCenter,
                      onOpenReports: _openReports,
                      onOpenDocumentStudio: _openDocumentStudio,
                      onOpenInvoice: (inv) => _openInvoiceDetailById(inv.id),
                      onCreateInvoice: () => _openInvoiceEditor(),
                      onSignedOut: widget.onSignedOut,
                    ),
                  )
                : const SizedBox.shrink(),
            _mountedTabs.contains(1)
                ? HeroMode(
                    enabled: _tabIndex == 1,
                    child: InvoicesListScreen(
                      viewModel: _invoicesVm,
                      onOpenScanner: _openDocketScannerForInvoice,
                      onOpenRecycleBin: _openRecycleBin,
                      onCreateInvoice: () => _openInvoiceEditor(),
                      onViewInvoice: (inv) => _openInvoiceDetailById(inv.id),
                    ),
                  )
                : const SizedBox.shrink(),
            _mountedTabs.contains(2)
                ? HeroMode(
                    enabled: _tabIndex == 2,
                    child: ClerkSubmissionsScreen(
                      viewModel: _clerkVm,
                      onInspectInvoice: _openInvoiceDetailById,
                      onInvoiceApproved: (invoice) {
                        _openInvoiceDetailById(invoice.id);
                      },
                    ),
                  )
                : const SizedBox.shrink(),
            _mountedTabs.contains(3)
                ? HeroMode(
                    enabled: _tabIndex == 3,
                    child: _MoreHubScreen(
                      dashboardViewModel: _dashboardVm,
                      onOpenRestaurants: _openRestaurants,
                      onOpenPriceLists: _openPriceLists,
                      onOpenDeliveryVehicle: _openDeliveryVehicle,
                      onOpenExpenses: _openExpensesHub,
                      onOpenReports: _openReports,
                      onOpenStatements: () => _openStatements(),
                      onOpenDocumentStudio: _openDocumentStudio,
                      onOpenPdfFormFiller: _openPdfFormFiller,
                      onOpenPersonalVault: _openPersonalVault,
                      onOpenKraTaxCenter: _openKraTaxCenter,
                      onOpenRecycleBin: _openRecycleBin,
                      onCheckUpdates: _openUpdateChecker,
                      onCheckLegacyWebSync: _openLegacyWebMergeDialog,
                      onOpenSignature: _openSignatureScanner,
                      onExportExcel: _dashboardVm.exportFullExcel,
                      onSignOut: _confirmAndSignOut,
                    ),
                  )
                : const SizedBox.shrink(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          key: const Key('app_navigation_bar'),
          selectedIndex: _navSelectedIndex,
          onDestinationSelected: _onNavDestinationSelected,
          destinations: [
            const NavigationDestination(
              key: Key('nav_dashboard'),
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard),
              label: 'Dashboard',
            ),
            const NavigationDestination(
              key: Key('nav_invoices'),
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'Invoices',
            ),
            const NavigationDestination(
              key: Key('nav_new_scan'),
              icon: Icon(Icons.add_circle_outline),
              selectedIcon: Icon(Icons.add_circle),
              label: 'New / Scan',
            ),
            NavigationDestination(
              key: const Key('nav_clerks'),
              icon: Badge.count(
                count: pendingCount,
                isLabelVisible: pendingCount > 0,
                child: const Icon(Icons.assignment_ind_outlined),
              ),
              selectedIcon: Badge.count(
                count: pendingCount,
                isLabelVisible: pendingCount > 0,
                child: const Icon(Icons.assignment_ind),
              ),
              label: 'Clerks',
            ),
            const NavigationDestination(
              key: Key('nav_more'),
              icon: Icon(Icons.grid_view_outlined),
              selectedIcon: Icon(Icons.grid_view),
              label: 'More',
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreHubScreen extends StatelessWidget {
  const _MoreHubScreen({
    required this.dashboardViewModel,
    required this.onOpenRestaurants,
    required this.onOpenPriceLists,
    required this.onOpenDeliveryVehicle,
    required this.onOpenExpenses,
    required this.onOpenReports,
    required this.onOpenStatements,
    required this.onOpenDocumentStudio,
    required this.onOpenPdfFormFiller,
    required this.onOpenPersonalVault,
    required this.onOpenKraTaxCenter,
    required this.onOpenRecycleBin,
    required this.onCheckUpdates,
    required this.onCheckLegacyWebSync,
    required this.onOpenSignature,
    required this.onExportExcel,
    required this.onSignOut,
  });

  final DashboardViewModel dashboardViewModel;
  final VoidCallback onOpenRestaurants;
  final VoidCallback onOpenPriceLists;
  final VoidCallback onOpenDeliveryVehicle;
  final VoidCallback onOpenExpenses;
  final VoidCallback onOpenReports;
  final VoidCallback onOpenStatements;
  final VoidCallback onOpenDocumentStudio;
  final VoidCallback onOpenPdfFormFiller;
  final VoidCallback onOpenPersonalVault;
  final VoidCallback onOpenKraTaxCenter;
  final VoidCallback onOpenRecycleBin;
  final VoidCallback onCheckUpdates;
  final VoidCallback onCheckLegacyWebSync;
  final VoidCallback onOpenSignature;
  final Future<void> Function() onExportExcel;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultRepository>();
    DeveloperPreviewController? devPreview;
    try {
      devPreview = context.watch<DeveloperPreviewController>();
    } catch (_) {
      devPreview = null;
    }
    final showDevSection = DeveloperPreviewConfig.showDeveloperToggle &&
        DeveloperPreviewConfig.isDeveloperEmail(
          dashboardViewModel.userEmail,
        );
    final redesignedUi =
        devPreview?.isRedesignedUiActiveFor(dashboardViewModel.userEmail) ??
            true;
    final binCount = vault.deletedInvoices.length +
        vault.deletedStaff.length +
        vault.deletedPriceLists.length;

    return ListenableBuilder(
      listenable: dashboardViewModel,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          appBar: AppBar(
            title: const Text('More & Tools'),
            actions: [
              IconButton(
                tooltip: 'Sync encrypted vault',
                onPressed: dashboardViewModel.isSyncing
                    ? null
                    : dashboardViewModel.refresh,
                icon: dashboardViewModel.isSyncing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.sync),
              ),
            ],
          ),
          body: ListView(
            key: const Key('more_hub_list'),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: AppTheme.forestGreen,
                        foregroundColor: Colors.white,
                        child: Text(
                          dashboardViewModel.userInitials,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Town Treasure Groceries',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                color: AppTheme.slateInk,
                              ),
                            ),
                            Text(
                              dashboardViewModel.userEmail ??
                                  'Encrypted vault connected',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.slateMuted,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (showDevSection) ...[
                const SizedBox(height: 16),
                const _SectionLabel(title: 'Developer Preview'),
                const SizedBox(height: 8),
                Card(
                  key: const Key('dev_preview_controls_card'),
                  child: Column(
                    children: [
                      SwitchListTile.adaptive(
                        key: const Key('switch_dev_redesigned_ui'),
                        secondary: const Icon(
                          Icons.palette_outlined,
                          color: AppTheme.forestGreen,
                        ),
                        title: const Text(
                          'Executive Dashboard (UI v2)',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: const Text(
                          'Official default for all owners · Toggle off to compare Classic UI',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: redesignedUi,
                        onChanged: devPreview == null
                            ? null
                            : (val) => devPreview!.setRedesignedUiEnabled(val),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.cloud_done_outlined,
                          color: AppTheme.info,
                        ),
                        title: const Text(
                          'Backend: Cloudflare D1 + R2',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Supabase used for Auth only · Dev update channel active',
                          style: TextStyle(fontSize: 12),
                        ),
                        trailing: TextButton(
                          onPressed: onCheckUpdates,
                          child: const Text('Check Dev OTA'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const _SectionLabel(title: 'Operations & Catalog'),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: [
                    _MoreTile(
                      key: const Key('more_restaurants'),
                      icon: Icons.storefront_outlined,
                      title: 'Restaurants',
                      subtitle: 'Clients, KRA PINs, aliases & quick statements',
                      onTap: onOpenRestaurants,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_pricelists'),
                      icon: Icons.price_change_outlined,
                      title: 'Price Lists',
                      subtitle: 'Catalogs, OCR price scans & WhatsApp PDFs',
                      onTap: onOpenPriceLists,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_delivery_vehicle'),
                      icon: Icons.local_shipping_outlined,
                      title: 'Delivery Vehicle',
                      subtitle: 'Daily fuel, garage checks & delivery car expenses',
                      onTap: onOpenDeliveryVehicle,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_recycle_bin'),
                      icon: Icons.delete_sweep_outlined,
                      title: 'Recycle Bin',
                      subtitle: 'Recover deleted invoices, staff & price lists',
                      trailing: binCount > 0
                          ? Badge.count(count: binCount)
                          : const Icon(
                              Icons.chevron_right,
                              color: AppTheme.slateMuted,
                            ),
                      onTap: onOpenRecycleBin,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const _SectionLabel(title: 'Finance & Reporting'),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: [
                    _MoreTile(
                      key: const Key('more_capital_finance'),
                      icon: Icons.account_balance_wallet_outlined,
                      title: 'Capital & Finance',
                      subtitle: 'Expenses, capital, payroll, recurring & loans',
                      onTap: onOpenExpenses,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_reports_insights'),
                      icon: Icons.analytics_outlined,
                      title: 'Reports & Insights',
                      subtitle: 'Charts, P&L, smart insights & report builder',
                      onTap: onOpenReports,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_monthly_statements'),
                      icon: Icons.description_outlined,
                      title: 'Monthly Statements',
                      subtitle: 'Client billing statements, PDF & WhatsApp',
                      onTap: onOpenStatements,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_kra_tax_center'),
                      icon: Icons.assured_workload_outlined,
                      title: 'KRA & eTIMS Tax',
                      subtitle: 'Company KRA PIN, eTIMS QR invoices & monthly iTax report',
                      onTap: onOpenKraTaxCenter,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_document_studio'),
                      icon: Icons.article_outlined,
                      title: 'Branded Document Studio',
                      subtitle:
                          'MS Word-style letters, quotes & notices on official PDF',
                      onTap: onOpenDocumentStudio,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_fill_stamp_pdf'),
                      icon: Icons.edit_note,
                      title: 'Fill, Sign & Stamp PDF',
                      subtitle:
                          'Fill any PDF form, tick boxes, add company stamp & sign',
                      onTap: onOpenPdfFormFiller,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_personal_vault'),
                      icon: Icons.lock_outline,
                      title: 'Personal Documents',
                      subtitle: 'Fingerprint-locked folder for IDs, permits & certificates',
                      onTap: onOpenPersonalVault,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const _SectionLabel(title: 'Tools & Account'),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: [
                    _MoreTile(
                      key: const Key('more_signature'),
                      icon: Icons.draw_outlined,
                      title: 'Signature',
                      subtitle: 'Scan or update invoice authorization signature',
                      onTap: onOpenSignature,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_excel_export'),
                      icon: Icons.table_view_outlined,
                      title: 'Excel Export',
                      subtitle: 'Export full multi-sheet .xlsx workbook',
                      trailing: dashboardViewModel.isExporting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.chevron_right,
                              color: AppTheme.slateMuted,
                            ),
                      onTap: dashboardViewModel.isExporting
                          ? null
                          : () => onExportExcel(),
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_check_updates'),
                      icon: Icons.system_update_outlined,
                      title: 'Check for Updates',
                      subtitle: 'Check for the latest Town Treasure update',
                      onTap: onCheckUpdates,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_legacy_web_sync'),
                      icon: Icons.sync,
                      title: 'Check & Merge Old Web App Data',
                      subtitle:
                          'Recover any missing invoices from the old web app safely',
                      onTap: onCheckLegacyWebSync,
                    ),
                    const Divider(height: 1),
                    _MoreTile(
                      key: const Key('more_sign_out'),
                      icon: Icons.logout,
                      iconColor: AppTheme.danger,
                      titleColor: AppTheme.danger,
                      title: 'Sign Out',
                      subtitle: 'Sync encrypted vault and sign out',
                      onTap: onSignOut,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: AppTheme.slateMuted,
        ),
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.iconColor = AppTheme.forestGreen,
    this.titleColor = AppTheme.slateInk,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Color iconColor;
  final Color titleColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: iconColor == AppTheme.danger
              ? AppTheme.dangerSurface
              : AppTheme.sageTint,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: iconColor, size: 20),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 14.5,
          color: titleColor,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(fontSize: 12, color: AppTheme.slateMuted),
      ),
      trailing: trailing ??
          const Icon(Icons.chevron_right, color: AppTheme.slateMuted),
      onTap: onTap,
    );
  }
}
