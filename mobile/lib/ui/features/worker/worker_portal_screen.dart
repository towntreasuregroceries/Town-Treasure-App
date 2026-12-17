import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/services/ground_checklist_service.dart';
import '../../../data/services/local_storage_service.dart';
import '../../../domain/models/models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/user_friendly_error.dart';

/// Standalone Casual Worker Ground Checklist screen.
///
/// Displays active checklists derived from Vero's invoices (hiding all sell
/// prices & profit data), allows delegated purchase amount entry, and tracks
/// movement from buying point to the loading area.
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
  bool _loading = true;
  bool _busy = false;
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
      setState(() => _loading = false);
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) {
        if (mounted && _inviteToken.isNotEmpty && !_busy) {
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
    });
    await _refreshChecklists();
    _startPolling();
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

  Future<void> _resetToken({String? notice}) async {
    _pollTimer?.cancel();
    await widget.localStorage.deleteKey(WorkerPortalScreen.keyWorkerInviteToken);
    if (!mounted) return;
    setState(() {
      _inviteToken = '';
      _loading = false;
      _error = null;
    });
    if (notice != null && notice.isNotEmpty) {
      _showSnack(notice);
    }
  }

  Future<void> _refreshChecklists({bool silent = false}) async {
    if (_inviteToken.isEmpty) return;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res =
          await widget.checklistService.workerListChecklists(_inviteToken);
      if (!mounted) return;
      setState(() {
        _ownerName = res.ownerName;
        _checklists = res.checklists;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (!silent) {
        setState(() {
          _loading = false;
          _error = UserFriendlyError.format(
            e,
            fallback: 'Could not sync checklists right now.',
          );
        });
      }
    }
  }

  Future<void> _recordDelegatedPurchase(GroundChecklistItem item) async {
    final amountCtrl = TextEditingController(
      text: item.delegatedAmountSpent > 0
          ? item.delegatedAmountSpent.toStringAsFixed(0)
          : '',
    );
    final qtyCtrl = TextEditingController(
      text: (item.delegatedQtyBought > 0 ? item.delegatedQtyBought : item.qty)
          .toStringAsFixed(item.qty % 1 == 0 ? 0 : 1),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Record Purchase · ${item.itemName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Target: ${item.qty % 1 == 0 ? item.qty.toInt() : item.qty} ${item.unit}'
              '${item.delegatedBudget > 0 ? ' · Budget: KSh ${item.delegatedBudget.toStringAsFixed(0)}' : ''}',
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
                labelText: 'Quantity Bought (${item.unit})',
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
    final qty = double.tryParse(qtyCtrl.text.trim());
    amountCtrl.dispose();
    qtyCtrl.dispose();
    if (ok != true) return;
    if (amount <= 0) {
      _showSnack('Enter an amount greater than 0.');
      return;
    }

    setState(() => _busy = true);
    try {
      await widget.checklistService.workerRecordDelegatedPurchase(
        inviteToken: _inviteToken,
        itemId: item.id,
        workerName: _workerName.isNotEmpty ? _workerName : 'Casual Worker',
        amountSpent: amount,
        qtyBought: qty,
      );
      await _refreshChecklists(silent: true);
      _showSnack('Recorded KSh ${amount.toStringAsFixed(0)} for ${item.itemName}.');
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Could not save amount.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleLoaded(GroundChecklistItem item) async {
    if (!item.loadedByWorker && !item.isReadyForLoading) {
      _showSnack(
        item.delegatedToWorker
            ? 'Record the delegated purchase amount (KSh) first before marking loaded.'
            : 'Wait until Vero marks this item as Bought first.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.checklistService.workerSetItemLoaded(
        inviteToken: _inviteToken,
        itemId: item.id,
        workerName: _workerName.isNotEmpty ? _workerName : 'Casual Worker',
        loaded: !item.loadedByWorker,
      );
      await _refreshChecklists(silent: true);
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Could not update status.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
            onPressed: _loading ? null : _refreshChecklists,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refreshChecklists,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: _refreshChecklists,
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
                : _checklists.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.all(28),
                        children: const [
                          Icon(
                            Icons.check_circle_outline,
                            size: 56,
                            color: AppTheme.forestGreen,
                          ),
                          SizedBox(height: 12),
                          Text(
                            'No active dispatch checklists right now.\nNew invoices from Vero will appear here automatically.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppTheme.slateMuted),
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: _checklists.length,
                        itemBuilder: (_, idx) {
                          final list = _checklists[idx];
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
                                          '${list.restaurantName} · ${list.invoiceNumber}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        '${list.loadedCount}/${list.items.length} Loaded',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12,
                                          color: AppTheme.forestGreen,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  ...list.items.map((item) => _buildItemRow(item)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
      ),
    );
  }

  Widget _buildItemRow(GroundChecklistItem item) {
    final qtyText = item.qty % 1 == 0
        ? item.qty.toInt().toString()
        : item.qty.toStringAsFixed(1);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: item.loadedByWorker
            ? AppTheme.successSurface
            : AppTheme.slateInk.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: item.loadedByWorker
              ? AppTheme.forestGreen.withValues(alpha: 0.4)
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
                  '${item.itemName} — $qtyText ${item.unit}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
              if (item.boughtByOwner)
                const Chip(
                  label: Text('Bought by Vero', style: TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                )
              else if (item.delegatedToWorker)
                const Chip(
                  label: Text('Delegated', style: TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                )
              else
                const Chip(
                  label: Text('Waiting Vero', style: TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (item.delegatedToWorker)
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _recordDelegatedPurchase(item),
                  icon: const Icon(Icons.payments_outlined, size: 16),
                  label: Text(
                    item.hasDelegatedPurchase
                        ? 'Spent: KSh ${item.delegatedAmountSpent.toStringAsFixed(0)} (Edit)'
                        : 'Record Purchase (KSh)',
                  ),
                ),
              FilledButton.icon(
                onPressed: _busy ? null : () => _toggleLoaded(item),
                style: FilledButton.styleFrom(
                  backgroundColor: item.loadedByWorker
                      ? AppTheme.forestGreen
                      : (item.isReadyForLoading
                          ? AppTheme.slateInk
                          : AppTheme.slateMuted),
                ),
                icon: Icon(
                  item.loadedByWorker
                      ? Icons.check_circle
                      : Icons.local_shipping_outlined,
                  size: 16,
                ),
                label: Text(
                  item.loadedByWorker
                      ? 'At Loading Area (${item.loadedByName})'
                      : 'Mark at Loading Area',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
