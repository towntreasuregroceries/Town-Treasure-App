import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/services/ground_checklist_service.dart';
import '../../../data/services/local_storage_service.dart';
import '../../../domain/models/models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/user_friendly_error.dart';

Widget _workerInlineSpinner(bool busy, Widget normalIcon) {
  if (!busy) return normalIcon;
  return const SizedBox(
    width: 14,
    height: 14,
    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
  );
}

Widget _workerInlineDarkSpinner(bool busy, Widget normalIcon) {
  if (!busy) return normalIcon;
  return const SizedBox(
    width: 14,
    height: 14,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}

String _fmtWQty(double v) =>
    v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

/// Standalone Casual Worker Ground Checklist screen.
///
/// Features:
/// - **Unified Products** view (default): consolidates identical products across
///   multiple invoices, explains the exact restaurant split, shows % at loading
///   dock vs remaining to buy/transport, and allows partial loading updates.
/// - **By Order** view: lets workers separate/dispense items per restaurant order.
/// - **Two-Way Notes** & **Per-Button Inline Spinners** (zero full-screen flicker).
class WorkerPortalScreen extends StatefulWidget {
  const WorkerPortalScreen({
    super.key,
    required this.localStorage,
    required this.checklistService,
  });

  final LocalStorageService localStorage;
  final GroundChecklistService checklistService;

  static const String keyWorkerInviteToken = 'ttg_worker_invite_token';
  static const String keyWorkerName = 'ttg_worker_display_name';

  @override
  State<WorkerPortalScreen> createState() => _WorkerPortalScreenState();
}

class _WorkerPortalScreenState extends State<WorkerPortalScreen> {
  final _tokenCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();

  String _inviteToken = '';
  String _workerName = '';
  String _ownerName = 'Vero';
  List<GroundChecklist> _checklists = const [];
  List<UnifiedProductChecklist> _unified = const [];
  bool _initialLoading = true;
  bool _showUnified = true;
  int _loadSeq = 0;
  final Set<String> _pendingKeys = <String>{};
  String? _error;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _tokenCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final savedToken =
        (await widget.localStorage.getRaw(WorkerPortalScreen.keyWorkerInviteToken))
                ?.trim() ??
            '';
    final savedName =
        (await widget.localStorage.getRaw(WorkerPortalScreen.keyWorkerName))
                ?.trim() ??
            '';
    if (!mounted) return;
    setState(() {
      _inviteToken = savedToken;
      _workerName = savedName;
      _tokenCtrl.text = savedToken;
      _nameCtrl.text = savedName;
    });
    if (savedToken.isNotEmpty) {
      await _refreshChecklists();
      _startPolling();
    } else {
      setState(() => _initialLoading = false);
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) {
        if (mounted && _inviteToken.isNotEmpty && _pendingKeys.isEmpty) {
          unawaited(_refreshChecklists(silent: true));
        }
      },
    );
  }

  String _extractToken(String raw) {
    final trimmed = raw.trim();
    if (trimmed.contains('token=')) {
      final uri = Uri.tryParse(trimmed);
      final q = uri?.queryParameters['token']?.trim();
      if (q != null && q.isNotEmpty) return q;
    }
    return trimmed;
  }

  Future<void> _connectWithToken() async {
    final token = _extractToken(_tokenCtrl.text);
    final name = _nameCtrl.text.trim();
    if (token.isEmpty) {
      _showSnack('Paste the worker invite token from Vero.');
      return;
    }
    if (name.isEmpty) {
      _showSnack('Enter your name so Vero knows who loaded each item.');
      return;
    }
    await widget.localStorage.setRaw(WorkerPortalScreen.keyWorkerInviteToken, token);
    await widget.localStorage.setRaw(WorkerPortalScreen.keyWorkerName, name);
    setState(() {
      _inviteToken = token;
      _workerName = name;
      _initialLoading = true;
    });
    await _refreshChecklists();
    _startPolling();
  }

  Future<void> _resetToken({String? notice}) async {
    _pollTimer?.cancel();
    await widget.localStorage.deleteKey(WorkerPortalScreen.keyWorkerInviteToken);
    if (!mounted) return;
    setState(() {
      _inviteToken = '';
      _initialLoading = false;
      _error = null;
    });
    if (notice != null && notice.isNotEmpty) {
      _showSnack(notice);
    }
  }

  Future<void> _changeWorkerName() async {
    final ctrl = TextEditingController(text: _workerName);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Worker Name'),
        content: TextField(
          controller: ctrl,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Your Name',
            hintText: 'e.g. Brian / Kevin',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next != null && next.isNotEmpty) {
      await widget.localStorage.setRaw(WorkerPortalScreen.keyWorkerName, next);
      if (mounted) setState(() => _workerName = next);
    }
  }

  Future<void> _refreshChecklists({bool silent = false, String? actionKey}) async {
    if (_inviteToken.isEmpty) return;
    final seq = ++_loadSeq;
    if (actionKey != null) {
      setState(() => _pendingKeys.add(actionKey));
    } else if (!silent && _checklists.isEmpty && _unified.isEmpty) {
      setState(() {
        _initialLoading = true;
        _error = null;
      });
    }
    try {
      final res =
          await widget.checklistService.workerListChecklists(_inviteToken);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _ownerName = res.ownerName;
        _checklists = res.checklists;
        _unified = res.unified;
        _initialLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      if (!silent) {
        setState(() {
          _initialLoading = false;
          if (_checklists.isEmpty && _unified.isEmpty) {
            _error = UserFriendlyError.format(
              e,
              fallback: 'Could not sync checklists right now.',
            );
          }
        });
      }
    } finally {
      if (mounted && actionKey != null) {
        setState(() => _pendingKeys.remove(actionKey));
      }
    }
  }

  Future<void> _runAction(String key, Future<void> Function() task) async {
    if (_pendingKeys.contains(key)) return;
    _loadSeq++; // Discard any older poll response still in flight.
    setState(() => _pendingKeys.add(key));
    try {
      await task();
      await _refreshChecklists(silent: true);
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Update failed.'));
    } finally {
      if (mounted) setState(() => _pendingKeys.remove(key));
    }
  }

  Future<void> _recordDelegated({
    required String actionKey,
    required String title,
    required double targetQty,
    required String unit,
    required double initialSpent,
    required double initialQty,
    required Future<void> Function(double amountSpent, double qtyBought) onSubmit,
  }) async {
    final amountCtrl = TextEditingController(
      text: initialSpent > 0 ? initialSpent.toStringAsFixed(0) : '',
    );
    final qtyCtrl = TextEditingController(
      text: _fmtWQty(initialQty > 0 ? initialQty : targetQty),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Record Purchase · $title'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Total Needed: ${_fmtWQty(targetQty)} $unit',
              style: const TextStyle(fontSize: 12.5, color: AppTheme.slateMuted),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Total Amount Spent (KSh)',
                prefixText: 'KSh ',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: qtyCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Quantity Bought ($unit)',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save Amount'),
          ),
        ],
      ),
    );
    final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
    final qty = double.tryParse(qtyCtrl.text.trim()) ?? targetQty;
    amountCtrl.dispose();
    qtyCtrl.dispose();
    if (ok != true) return;
    if (amount <= 0) {
      _showSnack('Enter an amount greater than 0.');
      return;
    }
    await _runAction(actionKey, () => onSubmit(amount, qty));
  }

  Future<void> _setPartialLoadedDialog({
    required String actionKey,
    required String title,
    required double totalQty,
    required double currentLoaded,
    required double maxBought,
    required String unit,
    required Future<void> Function(double loadedQty) onSubmit,
  }) async {
    final ctrl = TextEditingController(
      text: _fmtWQty(currentLoaded > 0 ? currentLoaded : maxBought),
    );
    final val = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('At Loading Dock · $title'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Needed: ${_fmtWQty(totalQty)} $unit · Bought so far: ${_fmtWQty(maxBought)} $unit',
              style: const TextStyle(fontSize: 12.5, color: AppTheme.slateMuted),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Qty currently at Loading Dock ($unit)',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, double.tryParse(ctrl.text.trim())),
            child: const Text('Save Qty'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (val == null || val < 0) return;
    await _runAction(actionKey, () => onSubmit(val));
  }

  Future<void> _editWorkerNote({
    required String actionKey,
    required String title,
    required String currentNote,
    required Future<void> Function(String note) onSubmit,
  }) async {
    final ctrl = TextEditingController(text: currentNote);
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Worker Note · $title'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'e.g. 40 kgs moved to loading bay, 60 kgs still at stall',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save Note'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (note == null) return;
    await _runAction(actionKey, () => onSubmit(note));
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    if (_inviteToken.isEmpty) {
      return Scaffold(
        backgroundColor: AppTheme.surfaceSage,
        appBar: AppBar(title: const Text('Town Treasure Ground')),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Connect to Vero\'s Checklists',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              const Text(
                'Enter your name and paste the Casual Worker token shared by Vero.',
                style: TextStyle(fontSize: 13, color: AppTheme.slateMuted),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Your Name',
                  hintText: 'e.g. Brian',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _tokenCtrl,
                decoration: const InputDecoration(
                  labelText: 'Worker Invite Token or Link',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _connectWithToken,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.forestGreen,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.login),
                label: const Text('Connect & Load Checklists'),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppTheme.surfaceSage,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Ground Checklists', style: TextStyle(fontSize: 17)),
            Text(
              '$_workerName · Connected to $_ownerName',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Change Token',
            onPressed: () => _resetToken(),
            icon: const Icon(Icons.vpn_key_outlined),
          ),
          IconButton(
            tooltip: 'Switch Worker Name',
            onPressed: _changeWorkerName,
            icon: const Icon(Icons.person_outline),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _pendingKeys.contains('refresh')
                ? null
                : () => _refreshChecklists(actionKey: 'refresh'),
            icon: _workerInlineDarkSpinner(
              _pendingKeys.contains('refresh'),
              const Icon(Icons.refresh),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: true,
                  icon: const Icon(Icons.layers_outlined, size: 16),
                  label: Text('Unified Products (${_unified.length})'),
                ),
                ButtonSegment(
                  value: false,
                  icon: const Icon(Icons.storefront_outlined, size: 16),
                  label: Text('By Restaurant (${_checklists.map((c) => c.restaurantName).toSet().length})'),
                ),
              ],
              selected: {_showUnified},
              onSelectionChanged: (s) => setState(() => _showUnified = s.first),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _refreshChecklists(silent: true),
              child: _initialLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? ListView(
                          padding: const EdgeInsets.all(24),
                          children: [
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: () => _refreshChecklists(actionKey: 'refresh'),
                              child: const Text('Retry'),
                            ),
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              onPressed: () => _resetToken(),
                              icon: const Icon(Icons.vpn_key_outlined),
                              label: const Text('Change / Enter New Token'),
                            ),
                          ],
                        )
                      : _showUnified
                          ? _buildUnifiedList()
                          : _buildRestaurantCatalog(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUnifiedList() {
    if (_unified.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(28),
        children: [
          const Icon(Icons.check_circle_outline, size: 56, color: AppTheme.forestGreen),
          const SizedBox(height: 12),
          Text(
            _checklists.isNotEmpty
                ? 'All unified products are at the loading dock!\nTap "By Restaurant" above to repack orders one by one.'
                : 'No active products to procure right now.\nNew invoices from Vero will appear here automatically.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppTheme.slateMuted),
          ),
          if (_checklists.isNotEmpty) ...[
            const SizedBox(height: 14),
            Center(
              child: FilledButton.icon(
                onPressed: () => setState(() => _showUnified = false),
                style: FilledButton.styleFrom(backgroundColor: AppTheme.forestGreen),
                icon: const Icon(Icons.storefront_outlined, size: 18),
                label: const Text('Open By Restaurant Catalog'),
              ),
            ),
          ],
        ],
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: _unified.length,
      itemBuilder: (_, idx) {
        final p = _unified[idx];
        final loadKey = 'uload:${p.key}';
        final pLoadKey = 'upload:${p.key}';
        final delegKey = 'udeleg:${p.key}';
        final noteKey = 'unote:${p.key}';
        final allLoaded = p.loadedPercent == 100;

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${p.itemName} — ${_fmtWQty(p.totalQty)} ${p.unit}',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: allLoaded ? AppTheme.successSurface : AppTheme.infoSurface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${p.loadedPercent}% at Dock (${_fmtWQty(p.loadedQty)}/${_fmtWQty(p.totalQty)})',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: allLoaded ? AppTheme.forestGreen : AppTheme.info,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Split at Loading Area: ${p.breakdownExplanation}',
                  style: const TextStyle(fontSize: 12, color: AppTheme.slateMuted),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: p.totalQty > 0 ? p.loadedQty / p.totalQty : 0,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                  color: AppTheme.forestGreen,
                  backgroundColor: AppTheme.borderSubtle,
                ),
                const SizedBox(height: 4),
                Text(
                  'Bought so far: ${_fmtWQty(p.availableBoughtQty)}/${_fmtWQty(p.totalQty)} ${p.unit}'
                  ' · Remaining to dock: ${_fmtWQty(p.remainingToLoad)} ${p.unit}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.slateInk,
                  ),
                ),
                if (p.boughtLocation.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        const Icon(Icons.location_on, size: 14, color: AppTheme.forestGreen),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            'Pickup from: ${p.boughtLocation}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.forestGreenDeep,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (p.ownerNote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Vero note: ${p.ownerNote}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.forestGreenDeep,
                      ),
                    ),
                  ),
                if (p.workerNote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${p.workerNoteBy.isNotEmpty ? p.workerNoteBy : 'Worker'} note: ${p.workerNote}',
                      style: const TextStyle(fontSize: 12, color: AppTheme.info),
                    ),
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (p.delegatedToWorker)
                      OutlinedButton.icon(
                        onPressed: _pendingKeys.contains(delegKey)
                            ? null
                            : () => _recordDelegated(
                                  actionKey: delegKey,
                                  title: p.itemName,
                                  targetQty: p.totalQty,
                                  unit: p.unit,
                                  initialSpent: p.delegatedAmountSpent,
                                  initialQty: p.delegatedQtyBought,
                                  onSubmit: (amt, qty) =>
                                      widget.checklistService.workerRecordUnifiedDelegated(
                                    inviteToken: _inviteToken,
                                    itemIds: p.itemIds,
                                    workerName: _workerName.isNotEmpty
                                        ? _workerName
                                        : 'Casual Worker',
                                    amountSpent: amt,
                                    qtyBought: qty,
                                  ),
                                ),
                        icon: _workerInlineDarkSpinner(
                          _pendingKeys.contains(delegKey),
                          const Icon(Icons.payments_outlined, size: 16),
                        ),
                        label: Text(
                          p.delegatedAmountSpent > 0
                              ? 'Spent: KSh ${p.delegatedAmountSpent.toStringAsFixed(0)}'
                              : 'Record Purchase (KSh)',
                        ),
                      ),
                    FilledButton.icon(
                      onPressed: _pendingKeys.contains(loadKey)
                          ? null
                          : () {
                              if (!allLoaded && p.availableBoughtQty <= 0) {
                                _showSnack(
                                  p.delegatedToWorker
                                      ? 'Record the delegated purchase amount first.'
                                      : 'Wait until Vero marks some quantity as Bought.',
                                );
                                return;
                              }
                              final nextQty =
                                  allLoaded ? 0.0 : p.availableBoughtQty;
                              _runAction(
                                loadKey,
                                () => widget.checklistService.workerSetUnifiedLoaded(
                                  inviteToken: _inviteToken,
                                  itemIds: p.itemIds,
                                  workerName: _workerName.isNotEmpty
                                      ? _workerName
                                      : 'Casual Worker',
                                  loadedQty: nextQty,
                                ),
                              );
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: allLoaded
                            ? AppTheme.forestGreen
                            : (p.availableBoughtQty > 0
                                ? AppTheme.slateInk
                                : AppTheme.slateMuted),
                      ),
                      icon: _workerInlineSpinner(
                        _pendingKeys.contains(loadKey),
                        Icon(
                          allLoaded
                              ? Icons.check_circle
                              : Icons.local_shipping_outlined,
                          size: 16,
                        ),
                      ),
                      label: Text(
                        allLoaded
                            ? '100% at Loading Area'
                            : (p.availableBoughtQty > 0
                                ? 'Mark ${_fmtWQty(p.availableBoughtQty)} ${p.unit} Loaded'
                                : 'Waiting Vero'),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _pendingKeys.contains(pLoadKey)
                          ? null
                          : () => _setPartialLoadedDialog(
                                actionKey: pLoadKey,
                                title: p.itemName,
                                totalQty: p.totalQty,
                                currentLoaded: p.loadedQty,
                                maxBought: p.availableBoughtQty,
                                unit: p.unit,
                                onSubmit: (q) =>
                                    widget.checklistService.workerSetUnifiedLoaded(
                                  inviteToken: _inviteToken,
                                  itemIds: p.itemIds,
                                  workerName: _workerName.isNotEmpty
                                      ? _workerName
                                      : 'Casual Worker',
                                  loadedQty: q,
                                ),
                              ),
                      icon: _workerInlineDarkSpinner(
                        _pendingKeys.contains(pLoadKey),
                        const Icon(Icons.percent, size: 15),
                      ),
                      label: const Text('Partial Qty'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _pendingKeys.contains(noteKey)
                          ? null
                          : () => _editWorkerNote(
                                actionKey: noteKey,
                                title: p.itemName,
                                currentNote: p.workerNote,
                                onSubmit: (note) =>
                                    widget.checklistService.workerUpdateUnifiedNote(
                                  inviteToken: _inviteToken,
                                  itemIds: p.itemIds,
                                  workerName: _workerName.isNotEmpty
                                      ? _workerName
                                      : 'Casual Worker',
                                  note: note,
                                ),
                              ),
                      icon: _workerInlineDarkSpinner(
                        _pendingKeys.contains(noteKey),
                        const Icon(Icons.comment_outlined, size: 15),
                      ),
                      label: Text(p.workerNote.isNotEmpty ? 'Edit Note' : 'Note'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildRestaurantCatalog() {
    if (_checklists.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(28),
        children: const [
          Icon(Icons.check_circle_outline, size: 56, color: AppTheme.forestGreen),
          SizedBox(height: 12),
          Text(
            'No active restaurant orders right now.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.slateMuted),
          ),
        ],
      );
    }

    final byRestaurant = <String, List<GroundChecklist>>{};
    for (final c in _checklists) {
      byRestaurant.putIfAbsent(c.restaurantName, () => []).add(c);
    }
    final restaurantNames = byRestaurant.keys.toList()..sort();

    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: restaurantNames.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final name = restaurantNames[idx];
        final orders = byRestaurant[name]!;
        final totalItems = orders.fold<int>(0, (s, c) => s + c.items.length);
        final repackedItems = orders.fold<int>(
          0,
          (s, c) => s + c.items.where((i) => i.repacked).length,
        );
        final loadedItems = orders.fold<int>(
          0,
          (s, c) => s + c.items.where((i) => i.loadedByWorker).length,
        );
        final shortages = orders.fold<int>(
          0,
          (s, c) => s + c.items.where((i) => i.shortageQty > 0).length,
        );

        return Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            leading: CircleAvatar(
              backgroundColor: repackedItems == totalItems && totalItems > 0
                  ? AppTheme.successSurface
                  : AppTheme.infoSurface,
              child: Icon(
                Icons.storefront,
                color: repackedItems == totalItems && totalItems > 0
                    ? AppTheme.forestGreen
                    : AppTheme.info,
              ),
            ),
            title: Text(
              name,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            subtitle: Text(
              '${orders.length} order${orders.length == 1 ? '' : 's'} · $repackedItems/$totalItems repacked · $loadedItems/$totalItems at dock'
              '${shortages > 0 ? ' · $shortages shortage' : ''}',
              style: TextStyle(
                fontSize: 12.5,
                color: shortages > 0 ? AppTheme.danger : AppTheme.slateMuted,
                fontWeight: shortages > 0 ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _WorkerRestaurantChecklistPage(
                    restaurantName: name,
                    inviteToken: _inviteToken,
                    workerName: _workerName.isNotEmpty ? _workerName : 'Casual Worker',
                    checklistService: widget.checklistService,
                    initialOrders: orders,
                  ),
                ),
              );
              await _refreshChecklists(silent: true);
            },
          ),
        );
      },
    );
  }
}

class _WorkerRestaurantChecklistPage extends StatefulWidget {
  const _WorkerRestaurantChecklistPage({
    required this.restaurantName,
    required this.inviteToken,
    required this.workerName,
    required this.checklistService,
    required this.initialOrders,
  });

  final String restaurantName;
  final String inviteToken;
  final String workerName;
  final GroundChecklistService checklistService;
  final List<GroundChecklist> initialOrders;

  @override
  State<_WorkerRestaurantChecklistPage> createState() =>
      _WorkerRestaurantChecklistPageState();
}

class _WorkerRestaurantChecklistPageState
    extends State<_WorkerRestaurantChecklistPage> {
  late List<GroundChecklist> _orders = widget.initialOrders;
  final Set<String> _pendingKeys = <String>{};

  Future<void> _refresh({String? actionKey}) async {
    if (actionKey != null) setState(() => _pendingKeys.add(actionKey));
    try {
      final res =
          await widget.checklistService.workerListChecklists(widget.inviteToken);
      if (!mounted) return;
      setState(() {
        _orders = res.checklists
            .where((c) => c.restaurantName == widget.restaurantName)
            .toList();
      });
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Refresh failed.'));
    } finally {
      if (mounted && actionKey != null) {
        setState(() => _pendingKeys.remove(actionKey));
      }
    }
  }

  Future<void> _run(String key, Future<void> Function() task) async {
    if (_pendingKeys.contains(key)) return;
    setState(() => _pendingKeys.add(key));
    try {
      await task();
      await _refresh();
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Update failed.'));
    } finally {
      if (mounted) setState(() => _pendingKeys.remove(key));
    }
  }

  Future<void> _reportShortage(GroundChecklistItem item) async {
    final qtyCtrl = TextEditingController(
      text: item.shortageQty > 0 ? _fmtWQty(item.shortageQty) : '',
    );
    final noteCtrl = TextEditingController(text: item.shortageNote);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Shortage · ${item.itemName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: qtyCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Shortage Qty (${item.unit}, 0 to clear)',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: noteCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Reason / Note',
                hintText: 'e.g. Short 2 kgs during repacking',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save Shortage'),
          ),
        ],
      ),
    );
    final sq = double.tryParse(qtyCtrl.text.trim()) ?? 0;
    final sn = noteCtrl.text.trim();
    qtyCtrl.dispose();
    noteCtrl.dispose();
    if (ok != true) return;
    await _run(
      'short:${item.id}',
      () => widget.checklistService.workerReportShortage(
        inviteToken: widget.inviteToken,
        itemId: item.id,
        workerName: widget.workerName,
        shortageQty: sq,
        shortageNote: sn,
      ),
    );
  }

  Future<void> _editNote(GroundChecklistItem item) async {
    final ctrl = TextEditingController(text: item.workerNote);
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Note · ${item.itemName}'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'e.g. Packed in 2 crates for morning van',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save Note'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (note == null) return;
    await _run(
      'note:${item.id}',
      () => widget.checklistService.workerUpdateItemNote(
        inviteToken: widget.inviteToken,
        itemId: item.id,
        workerName: widget.workerName,
        note: note,
      ),
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.surfaceSage,
      appBar: AppBar(
        title: Text(widget.restaurantName),
        actions: [
          IconButton(
            onPressed: _pendingKeys.contains('refresh')
                ? null
                : () => _refresh(actionKey: 'refresh'),
            icon: _workerInlineDarkSpinner(
              _pendingKeys.contains('refresh'),
              const Icon(Icons.refresh),
            ),
          ),
        ],
      ),
      body: _orders.isEmpty
          ? const Center(
              child: Text(
                'All orders for this restaurant have been completed by Vero.',
                style: TextStyle(color: AppTheme.slateMuted),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: _orders.length,
              itemBuilder: (_, idx) {
                final list = _orders[idx];
                return Card(
                  margin: const EdgeInsets.only(bottom: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${list.invoiceNumber} · ${list.invoiceDate}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            Text(
                              '${list.items.where((i) => i.repacked).length}/${list.items.length} Repacked',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                                color: AppTheme.forestGreen,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ...list.items.map((item) => _buildRow(item)),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildRow(GroundChecklistItem item) {
    final repackKey = 'repack:${item.id}';
    final shortKey = 'short:${item.id}';
    final noteKey = 'note:${item.id}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: item.repacked
            ? AppTheme.successSurface
            : AppTheme.slateInk.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: item.repacked
              ? AppTheme.forestGreen.withValues(alpha: 0.45)
              : AppTheme.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${item.itemName} — ${_fmtWQty(item.qty)} ${item.unit}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
              Text(
                '${item.loadedPercent}% at Dock',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: item.loadedPercent == 100
                      ? AppTheme.forestGreen
                      : AppTheme.slateMuted,
                ),
              ),
            ],
          ),
          if (item.shortageQty > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'SHORTAGE: ${_fmtWQty(item.shortageQty)} ${item.unit}${item.shortageNote.isNotEmpty ? ' — ${item.shortageNote}' : ''}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.danger,
                ),
              ),
            ),
          if (item.ownerNote.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Vero note: ${item.ownerNote}',
                style: const TextStyle(fontSize: 12, color: AppTheme.forestGreenDeep),
              ),
            ),
          if (item.workerNote.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '${item.workerNoteBy.isNotEmpty ? item.workerNoteBy : 'Worker'}: ${item.workerNote}',
                style: const TextStyle(fontSize: 12, color: AppTheme.info),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.icon(
                onPressed: _pendingKeys.contains(repackKey)
                    ? null
                    : () => _run(
                          repackKey,
                          () => widget.checklistService.workerMarkRepacked(
                            inviteToken: widget.inviteToken,
                            itemId: item.id,
                            workerName: widget.workerName,
                            repacked: !item.repacked,
                          ),
                        ),
                style: FilledButton.styleFrom(
                  backgroundColor: item.repacked
                      ? AppTheme.forestGreen
                      : AppTheme.slateInk,
                ),
                icon: _workerInlineSpinner(
                  _pendingKeys.contains(repackKey),
                  Icon(
                    item.repacked ? Icons.check_circle : Icons.inventory_2_outlined,
                    size: 16,
                  ),
                ),
                label: Text(
                  item.repacked
                      ? 'Repacked (${item.repackedBy})'
                      : 'Mark Repacked',
                ),
              ),
              OutlinedButton.icon(
                onPressed: _pendingKeys.contains(shortKey)
                    ? null
                    : () => _reportShortage(item),
                icon: _workerInlineDarkSpinner(
                  _pendingKeys.contains(shortKey),
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: item.shortageQty > 0 ? AppTheme.danger : null,
                  ),
                ),
                label: Text(
                  item.shortageQty > 0
                      ? 'Short ${_fmtWQty(item.shortageQty)} ${item.unit}'
                      : 'Shortage',
                ),
              ),
              OutlinedButton.icon(
                onPressed: _pendingKeys.contains(noteKey)
                    ? null
                    : () => _editNote(item),
                icon: _workerInlineDarkSpinner(
                  _pendingKeys.contains(noteKey),
                  const Icon(Icons.comment_outlined, size: 15),
                ),
                label: const Text('Note'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
