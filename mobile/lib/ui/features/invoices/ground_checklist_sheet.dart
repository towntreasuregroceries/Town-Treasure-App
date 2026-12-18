import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../data/repositories/vault_repository.dart';
import '../../../data/services/ground_checklist_service.dart';
import '../../../domain/models/models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/user_friendly_error.dart';
import 'invoices_view_model.dart';

Widget _inlineBtnIcon(bool busy, Widget normalIcon) {
  if (!busy) return normalIcon;
  return const SizedBox(
    width: 14,
    height: 14,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}

String _fmtQty(double v) =>
    v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

/// Owner-side sheet for managing a single invoice's procurement & loading
/// checklist with partial quantities, two-way notes, and per-button spinners.
class GroundChecklistSheet extends StatefulWidget {
  const GroundChecklistSheet({
    super.key,
    required this.invoice,
    required this.viewModel,
    required this.service,
  });

  final Invoice invoice;
  final InvoicesViewModel viewModel;
  final GroundChecklistService service;

  static Future<void> show(
    BuildContext context, {
    required Invoice invoice,
    required InvoicesViewModel viewModel,
    GroundChecklistService? service,
  }) {
    final resolved = service ?? viewModel.checklistService;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceSage,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.9,
        child: GroundChecklistSheet(
          invoice: invoice,
          viewModel: viewModel,
          service: resolved,
        ),
      ),
    );
  }

  @override
  State<GroundChecklistSheet> createState() => _GroundChecklistSheetState();
}

class _GroundChecklistSheetState extends State<GroundChecklistSheet> {
  GroundChecklist? _checklist;
  bool _initialLoading = true;
  bool _alreadyCompleted = false;
  int _loadSeq = 0;
  final Set<String> _pendingKeys = <String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  Future<void> _loadInitial({bool reopen = false, String? actionKey}) async {
    final seq = ++_loadSeq;
    if (actionKey != null) {
      setState(() => _pendingKeys.add(actionKey));
    } else if (_checklist == null) {
      setState(() {
        _initialLoading = true;
        _error = null;
      });
    }
    try {
      final list = await widget.service.syncInvoiceChecklist(
        widget.invoice,
        reopen: reopen,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _checklist = list;
        _alreadyCompleted = list == null;
        _initialLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _initialLoading = false;
        if (_checklist == null) {
          _error = UserFriendlyError.format(
            e,
            fallback: 'Could not load ground checklist right now.',
          );
        }
      });
      if (_checklist != null) {
        _showSnack(UserFriendlyError.format(e, fallback: 'Refresh failed.'));
      }
    } finally {
      if (mounted && actionKey != null) {
        setState(() => _pendingKeys.remove(actionKey));
      }
    }
  }

  Future<void> _refreshOnly({String? actionKey}) async {
    final current = _checklist;
    if (current == null) {
      await _loadInitial(actionKey: actionKey);
      return;
    }
    final seq = ++_loadSeq;
    if (actionKey != null) {
      setState(() => _pendingKeys.add(actionKey));
    }
    try {
      final list = await widget.service.getOwnerChecklist(current.id);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _checklist = list;
        _alreadyCompleted = list == null;
        _error = null;
      });
    } catch (e) {
      if (mounted && actionKey != null) {
        _showSnack(UserFriendlyError.format(e, fallback: 'Refresh failed.'));
      }
    } finally {
      if (mounted && actionKey != null) {
        setState(() => _pendingKeys.remove(actionKey));
      }
    }
  }

  Future<void> _runItemAction(String key, Future<void> Function() task) async {
    if (_pendingKeys.contains(key)) return;
    _loadSeq++; // Invalidate any older in-flight GET before starting mutation.
    setState(() => _pendingKeys.add(key));
    try {
      await task();
      await _refreshOnly();
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Update failed.'));
    } finally {
      if (mounted) setState(() => _pendingKeys.remove(key));
    }
  }

  Future<void> _editPartialBought(GroundChecklistItem item) async {
    final ctrl = TextEditingController(
      text: _fmtQty(item.boughtQty > 0 ? item.boughtQty : item.qty),
    );
    final val = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Bought Qty · ${item.itemName}'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Bought so far (out of ${_fmtQty(item.qty)} ${item.unit})',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, double.tryParse(ctrl.text.trim())),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (val == null || val < 0) return;
    await _runItemAction(
      'bqty:${item.id}',
      () => widget.service.updateOwnerItemState(
        checklistId: item.checklistId,
        itemId: item.id,
        boughtQty: val,
      ),
    );
  }

  Future<void> _editOwnerLocation(GroundChecklistItem item) async {
    final ctrl = TextEditingController(text: item.boughtLocation);
    const presets = ['Wakulima', 'Marikiti', 'City Park', 'Kangemi', 'Gikomba'];
    final loc = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Where Bought · ${item.itemName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: presets
                  .map(
                    (p) => ActionChip(
                      label: Text(p, style: const TextStyle(fontSize: 12)),
                      onPressed: () => ctrl.text = p,
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Stall / Market / Supplier',
                hintText: 'e.g. Wakulima Stall 14',
                border: OutlineInputBorder(),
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
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save Location'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (loc == null) return;
    await _runItemAction(
      'loc:${item.id}',
      () => widget.service.updateOwnerItemState(
        checklistId: item.checklistId,
        itemId: item.id,
        boughtLocation: loc,
      ),
    );
  }

  Future<void> _editShortage(GroundChecklistItem item) async {
    final qtyCtrl = TextEditingController(
      text: item.shortageQty > 0 ? _fmtQty(item.shortageQty) : '',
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
                hintText: 'e.g. Supplier short 2 kgs',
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
    await _runItemAction(
      'short:${item.id}',
      () => widget.service.updateOwnerItemState(
        checklistId: item.checklistId,
        itemId: item.id,
        shortageQty: sq,
        shortageNote: sn,
      ),
    );
  }

  Future<void> _editOwnerNote(GroundChecklistItem item) async {
    final ctrl = TextEditingController(text: item.ownerNote);
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Vero Note · ${item.itemName}'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'e.g. 30 kgs at loading bay, balance coming at 4pm',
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
    await _runItemAction(
      'note:${item.id}',
      () => widget.service.updateOwnerItemState(
        checklistId: item.checklistId,
        itemId: item.id,
        ownerNote: note,
      ),
    );
  }

  Future<void> _shareWorkerInvite() async {
    await _runItemAction('invite', () async {
      final invite = await widget.service.createWorkerInvite();
      if (!mounted) return;
      final link =
          'ttgworker://join?token=${Uri.encodeComponent(invite.token)}';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Casual Worker Access Token'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Share this token with casual workers so they can sign in to Town Treasure Ground (valid 30 days):',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 10),
              SelectableText(
                invite.token,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: invite.token));
                if (ctx.mounted) Navigator.pop(ctx);
                _showSnack('Worker token copied to clipboard.');
              },
              child: const Text('Copy Token'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                await Share.share(
                  'Town Treasure Ground Worker Access\nToken: ${invite.token}\nLink: $link',
                );
              },
              icon: const Icon(Icons.share, size: 18),
              label: const Text('Share'),
            ),
          ],
        ),
      );
    });
  }

  Future<void> _confirmComplete() async {
    final checklist = _checklist;
    if (checklist == null || _pendingKeys.contains('complete')) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Checklist Done?'),
        content: Text(
          'This will clear ${checklist.invoiceNumber} (${checklist.restaurantName}) from all casual workers\' phones.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Active'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.forestGreen),
            child: const Text('Confirm & Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _pendingKeys.add('complete'));
    try {
      await widget.service.confirmChecklistDone(checklist.id);
      if (!mounted) return;
      Navigator.pop(context);
      _showSnack('Checklist ${checklist.invoiceNumber} confirmed & cleared.');
    } catch (e) {
      _showSnack(
        UserFriendlyError.format(e, fallback: 'Could not complete checklist.'),
      );
    } finally {
      if (mounted) setState(() => _pendingKeys.remove('complete'));
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final checklist = _checklist;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.fact_check_outlined, color: AppTheme.forestGreen),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ground Checklist · ${widget.invoice.number}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.slateInk,
                        ),
                      ),
                      Text(
                        widget.invoice.restaurantName,
                        style: const TextStyle(fontSize: 12.5, color: AppTheme.slateMuted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Invite Casual Workers',
                  onPressed: _pendingKeys.contains('invite') ? null : _shareWorkerInvite,
                  icon: _inlineBtnIcon(
                    _pendingKeys.contains('invite'),
                    const Icon(Icons.group_add_outlined, color: AppTheme.forestGreen),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _pendingKeys.contains('refresh')
                      ? null
                      : () => _refreshOnly(actionKey: 'refresh'),
                  icon: _inlineBtnIcon(
                    _pendingKeys.contains('refresh'),
                    const Icon(Icons.refresh),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (checklist != null) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.successSurface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Bought: ${checklist.boughtCount}/${checklist.items.length}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                    ),
                    Text(
                      'At Loading Area: ${checklist.loadedCount}/${checklist.items.length}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            Expanded(
              child: _initialLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 10),
                              OutlinedButton(
                                onPressed: () => _loadInitial(actionKey: 'refresh'),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        )
                      : _alreadyCompleted || checklist == null
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.verified_outlined,
                                    size: 54,
                                    color: AppTheme.forestGreen,
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Checklist Already Confirmed & Cleared',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Workers no longer see this invoice.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppTheme.slateMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  OutlinedButton.icon(
                                    onPressed: _pendingKeys.contains('reopen')
                                        ? null
                                        : () => _loadInitial(
                                              reopen: true,
                                              actionKey: 'reopen',
                                            ),
                                    icon: _inlineBtnIcon(
                                      _pendingKeys.contains('reopen'),
                                      const Icon(Icons.refresh, size: 16),
                                    ),
                                    label: const Text('Reopen Checklist'),
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                          itemCount: checklist.items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final item = checklist.items[idx];
                            final bKey = 'bought:${item.id}';
                            final dKey = 'deleg:${item.id}';
                            final nKey = 'note:${item.id}';
                            final cKey = 'cost:${item.id}';
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: item.loadedByWorker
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
                                          '${item.itemName} (${_fmtQty(item.qty)} ${item.unit})',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: item.loadedPercent == 100
                                              ? AppTheme.successSurface
                                              : AppTheme.slateInk.withValues(alpha: 0.06),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          item.effectiveLoadedQty > 0
                                              ? '${item.loadedPercent}% Loaded (${_fmtQty(item.effectiveLoadedQty)}/${_fmtQty(item.qty)})'
                                              : '0% Loaded',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: item.loadedPercent == 100
                                                ? AppTheme.forestGreen
                                                : AppTheme.slateMuted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  LinearProgressIndicator(
                                    value: item.qty > 0
                                        ? item.effectiveLoadedQty / item.qty
                                        : 0,
                                    minHeight: 5,
                                    borderRadius: BorderRadius.circular(4),
                                    color: AppTheme.forestGreen,
                                    backgroundColor: AppTheme.borderSubtle,
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    children: [
                                      FilterChip(
                                        avatar: _pendingKeys.contains(bKey)
                                            ? _inlineBtnIcon(true, const SizedBox())
                                            : null,
                                        label: Text(
                                          item.effectiveBoughtQty > 0 &&
                                                  item.effectiveBoughtQty < item.qty
                                              ? 'Bought ${_fmtQty(item.effectiveBoughtQty)}/${_fmtQty(item.qty)}'
                                              : 'Bought by Vero',
                                        ),
                                        selected: item.boughtByOwner,
                                        onSelected: _pendingKeys.contains(bKey)
                                            ? null
                                            : (v) => _runItemAction(
                                                  bKey,
                                                  () => widget.service.updateOwnerItemState(
                                                    checklistId: item.checklistId,
                                                    itemId: item.id,
                                                    boughtByOwner: v,
                                                  ),
                                                ),
                                      ),
                                      ActionChip(
                                        avatar: _inlineBtnIcon(
                                          _pendingKeys.contains('bqty:${item.id}'),
                                          const Icon(Icons.edit_outlined, size: 15),
                                        ),
                                        label: const Text('Partial Qty'),
                                        onPressed: () => _editPartialBought(item),
                                      ),
                                      FilterChip(
                                        avatar: _pendingKeys.contains(dKey)
                                            ? _inlineBtnIcon(true, const SizedBox())
                                            : null,
                                        label: const Text('Delegate to Casual'),
                                        selected: item.delegatedToWorker,
                                        onSelected: _pendingKeys.contains(dKey)
                                            ? null
                                            : (v) => _runItemAction(
                                                  dKey,
                                                  () => widget.service.updateOwnerItemState(
                                                    checklistId: item.checklistId,
                                                    itemId: item.id,
                                                    delegatedToWorker: v,
                                                  ),
                                                ),
                                      ),
                                      ActionChip(
                                        avatar: _inlineBtnIcon(
                                          _pendingKeys.contains('loc:${item.id}'),
                                          const Icon(Icons.location_on_outlined, size: 15),
                                        ),
                                        label: Text(
                                          item.boughtLocation.isNotEmpty
                                              ? item.boughtLocation
                                              : 'Pickup Spot',
                                        ),
                                        onPressed: () => _editOwnerLocation(item),
                                      ),
                                      ActionChip(
                                        avatar: _inlineBtnIcon(
                                          _pendingKeys.contains(nKey),
                                          const Icon(Icons.comment_outlined, size: 15),
                                        ),
                                        label: Text(
                                          item.ownerNote.isNotEmpty
                                              ? 'Edit Note'
                                              : 'Add Note',
                                        ),
                                        onPressed: () => _editOwnerNote(item),
                                      ),
                                      FilterChip(
                                        avatar: _pendingKeys.contains('load:${item.id}')
                                            ? _inlineBtnIcon(true, const SizedBox())
                                            : null,
                                        label: const Text('Loaded by Vero'),
                                        selected: item.loadedByWorker,
                                        onSelected: _pendingKeys.contains('load:${item.id}')
                                            ? null
                                            : (v) => _runItemAction(
                                                  'load:${item.id}',
                                                  () => widget.service.updateOwnerItemState(
                                                    checklistId: item.checklistId,
                                                    itemId: item.id,
                                                    loadedByWorker: v,
                                                  ),
                                                ),
                                      ),
                                      FilterChip(
                                        avatar: _pendingKeys.contains('repack:${item.id}')
                                            ? _inlineBtnIcon(true, const SizedBox())
                                            : null,
                                        label: Text(
                                          item.repacked
                                              ? 'Repacked (${item.repackedBy.isNotEmpty ? item.repackedBy : 'Done'})'
                                              : 'Repacked',
                                        ),
                                        selected: item.repacked,
                                        onSelected: _pendingKeys.contains('repack:${item.id}')
                                            ? null
                                            : (v) => _runItemAction(
                                                  'repack:${item.id}',
                                                  () => widget.service.updateOwnerItemState(
                                                    checklistId: item.checklistId,
                                                    itemId: item.id,
                                                    repacked: v,
                                                  ),
                                                ),
                                      ),
                                      ActionChip(
                                        avatar: _inlineBtnIcon(
                                          _pendingKeys.contains('short:${item.id}'),
                                          Icon(
                                            Icons.warning_amber_rounded,
                                            size: 15,
                                            color: item.shortageQty > 0
                                                ? AppTheme.danger
                                                : null,
                                          ),
                                        ),
                                        label: Text(
                                          item.shortageQty > 0
                                              ? 'Short ${_fmtQty(item.shortageQty)} ${item.unit}'
                                              : 'Shortage',
                                        ),
                                        onPressed: () => _editShortage(item),
                                      ),
                                    ],
                                  ),
                                  if (item.shortageQty > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        'SHORTAGE: ${_fmtQty(item.shortageQty)} ${item.unit}${item.shortageNote.isNotEmpty ? ' — ${item.shortageNote}' : ''}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.danger,
                                        ),
                                      ),
                                    ),
                                  if (item.ownerNote.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        'Vero note: ${item.ownerNote}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.slateInk,
                                        ),
                                      ),
                                    ),
                                  if (item.workerNote.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '${item.workerNoteBy.isNotEmpty ? item.workerNoteBy : 'Worker'} note: ${item.workerNote}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.info,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  if (item.hasDelegatedPurchase) ...[
                                    const SizedBox(height: 6),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            'Bought by ${item.delegatedBoughtBy}: KSh ${item.delegatedAmountSpent.toStringAsFixed(0)} (${_fmtQty(item.delegatedQtyBought)} ${item.unit})',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: AppTheme.forestGreenDeep,
                                            ),
                                          ),
                                        ),
                                        if (!item.appliedToInvoiceCost)
                                          TextButton.icon(
                                            onPressed: _pendingKeys.contains(cKey)
                                                ? null
                                                : () => _runItemAction(cKey, () async {
                                                      final outcome = await widget.viewModel
                                                          .applyDelegatedPurchaseToInvoice(
                                                        invoiceId: widget.invoice.id,
                                                        item: item,
                                                      );
                                                      _showSnack(outcome.message);
                                                    }),
                                            icon: _inlineBtnIcon(
                                              _pendingKeys.contains(cKey),
                                              const Icon(Icons.price_check, size: 16),
                                            ),
                                            label: const Text('Apply to Cost'),
                                          )
                                        else
                                          const Text(
                                            'Cost Applied ✓',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.forestGreen,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
            ),
            if (checklist != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _pendingKeys.contains('complete')
                      ? null
                      : _confirmComplete,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.forestGreen,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: _inlineBtnIcon(
                    _pendingKeys.contains('complete'),
                    const Icon(Icons.verified_outlined),
                  ),
                  label: const Text('Confirm Done & Clear from Worker App'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Owner monitor sheet showing BOTH **Unified Products** (consolidated across
/// all active invoices with split math) and **By Invoice** progress, with
/// per-button spinners so the UI stays seamless.
class GroundChecklistMonitorSheet extends StatefulWidget {
  const GroundChecklistMonitorSheet({
    super.key,
    required this.vault,
    required this.viewModel,
    required this.service,
  });

  final VaultRepository vault;
  final InvoicesViewModel viewModel;
  final GroundChecklistService service;

  static Future<void> show(
    BuildContext context, {
    required VaultRepository vault,
    required InvoicesViewModel viewModel,
    GroundChecklistService? service,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceSage,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.9,
        child: GroundChecklistMonitorSheet(
          vault: vault,
          viewModel: viewModel,
          service: service ?? viewModel.checklistService,
        ),
      ),
    );
  }

  @override
  State<GroundChecklistMonitorSheet> createState() =>
      _GroundChecklistMonitorSheetState();
}

class _GroundChecklistMonitorSheetState
    extends State<GroundChecklistMonitorSheet> {
  List<GroundChecklist> _lists = const [];
  List<UnifiedProductChecklist> _unified = const [];
  bool _initialLoading = true;
  bool _showUnified = true;
  int _loadSeq = 0;
  final Set<String> _pendingKeys = <String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? actionKey}) async {
    final seq = ++_loadSeq;
    if (actionKey != null) {
      setState(() => _pendingKeys.add(actionKey));
    } else if (_lists.isEmpty && _unified.isEmpty) {
      setState(() {
        _initialLoading = true;
        _error = null;
      });
    }
    try {
      final board = await widget.service.listOwnerBoard();
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _lists = board.checklists;
        _unified = board.unified;
        _initialLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _initialLoading = false;
        if (_lists.isEmpty && _unified.isEmpty) {
          _error = UserFriendlyError.format(
            e,
            fallback: 'Could not load active ground checklists.',
          );
        }
      });
    } finally {
      if (mounted && actionKey != null) {
        setState(() => _pendingKeys.remove(actionKey));
      }
    }
  }

  Future<void> _runUnifiedAction(
    String key,
    Future<void> Function() task,
  ) async {
    if (_pendingKeys.contains(key)) return;
    _loadSeq++; // Discard any stale GET still in flight.
    setState(() => _pendingKeys.add(key));
    try {
      await task();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(UserFriendlyError.format(e, fallback: 'Update failed.'))),
        );
      }
    } finally {
      if (mounted) setState(() => _pendingKeys.remove(key));
    }
  }

  Future<void> _editUnifiedBoughtQty(UnifiedProductChecklist p) async {
    final ctrl = TextEditingController(
      text: _fmtQty(p.boughtQty > 0 ? p.boughtQty : p.totalQty),
    );
    final val = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Bought Qty · ${p.itemName}'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Bought so far (out of ${_fmtQty(p.totalQty)} ${p.unit})',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, double.tryParse(ctrl.text.trim())),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (val == null || val < 0) return;
    await _runUnifiedAction(
      'ubqty:${p.key}',
      () => widget.service.updateOwnerUnifiedProduct(
        itemIds: p.itemIds,
        boughtQty: val,
      ),
    );
  }

  Future<void> _editUnifiedLocation(UnifiedProductChecklist p) async {
    final ctrl = TextEditingController(text: p.boughtLocation);
    const presets = ['Wakulima', 'Marikiti', 'City Park', 'Kangemi', 'Gikomba'];
    final loc = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Where Bought · ${p.itemName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: presets
                  .map(
                    (x) => ActionChip(
                      label: Text(x, style: const TextStyle(fontSize: 12)),
                      onPressed: () => ctrl.text = x,
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Stall / Market / Supplier',
                hintText: 'e.g. Wakulima Stall 14',
                border: OutlineInputBorder(),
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
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save Location'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (loc == null) return;
    await _runUnifiedAction(
      'uloc:${p.key}',
      () => widget.service.updateOwnerUnifiedProduct(
        itemIds: p.itemIds,
        boughtLocation: loc,
      ),
    );
  }

  Future<void> _editUnifiedNote(UnifiedProductChecklist p) async {
    final ctrl = TextEditingController(text: p.ownerNote);
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Vero Note · ${p.itemName}'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'e.g. 60 kgs at loading dock, remaining 40 kgs arriving 3pm',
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
    await _runUnifiedAction(
      'unote:${p.key}',
      () => widget.service.updateOwnerUnifiedProduct(
        itemIds: p.itemIds,
        ownerNote: note,
      ),
    );
  }

  Future<void> _createWorkerInvite() async {
    await _runUnifiedAction('invite', () async {
      final invite = await widget.service.createWorkerInvite();
      if (!mounted) return;
      final link =
          'ttgworker://join?token=${Uri.encodeComponent(invite.token)}';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Casual Worker Access Token'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Share this token with casual workers to sign in to Town Treasure Ground (valid 30 days):',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 10),
              SelectableText(
                invite.token,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: invite.token));
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Worker token copied.')),
                  );
                }
              },
              child: const Text('Copy Token'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                await Share.share(
                  'Town Treasure Ground Worker Access\nToken: ${invite.token}\nLink: $link',
                );
              },
              icon: const Icon(Icons.share, size: 18),
              label: const Text('Share'),
            ),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.local_shipping_outlined, color: AppTheme.forestGreen),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Ground Checklists Monitor',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                FilledButton.icon(
                  onPressed: _pendingKeys.contains('invite') ? null : _createWorkerInvite,
                  style: FilledButton.styleFrom(backgroundColor: AppTheme.forestGreen),
                  icon: _inlineBtnIcon(
                    _pendingKeys.contains('invite'),
                    const Icon(Icons.group_add_outlined, size: 18),
                  ),
                  label: const Text('Worker Token'),
                ),
                IconButton(
                  onPressed: _pendingKeys.contains('refresh')
                      ? null
                      : () => _load(actionKey: 'refresh'),
                  icon: _inlineBtnIcon(
                    _pendingKeys.contains('refresh'),
                    const Icon(Icons.refresh),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: true,
                  icon: const Icon(Icons.layers_outlined, size: 16),
                  label: Text('Unified Products (${_unified.length})'),
                ),
                ButtonSegment(
                  value: false,
                  icon: const Icon(Icons.receipt_long_outlined, size: 16),
                  label: Text('By Invoice (${_lists.length})'),
                ),
              ],
              selected: {_showUnified},
              onSelectionChanged: (s) => setState(() => _showUnified = s.first),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _initialLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(child: Text(_error!, textAlign: TextAlign.center))
                      : _showUnified
                          ? _buildUnifiedList()
                          : _buildInvoiceList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnifiedList() {
    if (_unified.isEmpty) {
      return const Center(
        child: Text(
          'No active products to procure yet.\nSave an invoice or tap "Checklist" inside an invoice.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppTheme.slateMuted),
        ),
      );
    }
    return ListView.separated(
      itemCount: _unified.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final p = _unified[idx];
        final bKey = 'ubuy:${p.key}';
        final dKey = 'udeleg:${p.key}';
        return Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${p.itemName} — ${_fmtQty(p.totalQty)} ${p.unit}',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: p.loadedPercent == 100
                            ? AppTheme.successSurface
                            : AppTheme.infoSurface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${p.loadedPercent}% at Dock (${_fmtQty(p.loadedQty)}/${_fmtQty(p.totalQty)})',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: p.loadedPercent == 100
                              ? AppTheme.forestGreen
                              : AppTheme.info,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Split: ${p.breakdownExplanation}',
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
                if (p.remainingToBuy > 0 || p.remainingToLoad > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Remaining to buy: ${_fmtQty(p.remainingToBuy)} ${p.unit} · Remaining to dock: ${_fmtQty(p.remainingToLoad)} ${p.unit}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.warning,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilterChip(
                      avatar: _pendingKeys.contains(bKey)
                          ? _inlineBtnIcon(true, const SizedBox())
                          : null,
                      label: Text(
                        p.availableBoughtQty > 0 && p.availableBoughtQty < p.totalQty
                            ? 'Bought ${_fmtQty(p.availableBoughtQty)}/${_fmtQty(p.totalQty)}'
                            : 'All Bought by Vero',
                      ),
                      selected: p.availableBoughtQty >= p.totalQty - 0.001,
                      onSelected: _pendingKeys.contains(bKey)
                          ? null
                          : (v) => _runUnifiedAction(
                                bKey,
                                () => widget.service.updateOwnerUnifiedProduct(
                                  itemIds: p.itemIds,
                                  boughtByOwner: v,
                                ),
                              ),
                    ),
                    ActionChip(
                      avatar: _inlineBtnIcon(
                        _pendingKeys.contains('ubqty:${p.key}'),
                        const Icon(Icons.edit_outlined, size: 15),
                      ),
                      label: const Text('Partial Bought'),
                      onPressed: () => _editUnifiedBoughtQty(p),
                    ),
                    FilterChip(
                      avatar: _pendingKeys.contains(dKey)
                          ? _inlineBtnIcon(true, const SizedBox())
                          : null,
                      label: const Text('Delegate to Casual'),
                      selected: p.delegatedToWorker,
                      onSelected: _pendingKeys.contains(dKey)
                          ? null
                          : (v) => _runUnifiedAction(
                                dKey,
                                () => widget.service.updateOwnerUnifiedProduct(
                                  itemIds: p.itemIds,
                                  delegatedToWorker: v,
                                ),
                              ),
                    ),
                    ActionChip(
                      avatar: _inlineBtnIcon(
                        _pendingKeys.contains('uloc:${p.key}'),
                        const Icon(Icons.location_on_outlined, size: 15),
                      ),
                      label: Text(
                        p.boughtLocation.isNotEmpty
                            ? p.boughtLocation
                            : 'Pickup Spot',
                      ),
                      onPressed: () => _editUnifiedLocation(p),
                    ),
                    FilterChip(
                      avatar: _pendingKeys.contains('uload:${p.key}')
                          ? _inlineBtnIcon(true, const SizedBox())
                          : null,
                      label: const Text('Loaded by Vero'),
                      selected: p.loadedPercent == 100,
                      onSelected: _pendingKeys.contains('uload:${p.key}')
                          ? null
                          : (v) => _runUnifiedAction(
                                'uload:${p.key}',
                                () => widget.service.updateOwnerUnifiedProduct(
                                  itemIds: p.itemIds,
                                  loadedByWorker: v,
                                ),
                              ),
                    ),
                    ActionChip(
                      avatar: _inlineBtnIcon(
                        _pendingKeys.contains('uretire:${p.key}'),
                        const Icon(Icons.archive_outlined, size: 15),
                      ),
                      label: Text(
                        p.loadedPercent == 100
                            ? 'Retire (At Dock ✓)'
                            : 'Retire to Orders',
                      ),
                      onPressed: _pendingKeys.contains('uretire:${p.key}')
                          ? null
                          : () => _runUnifiedAction(
                                'uretire:${p.key}',
                                () => widget.service.updateOwnerUnifiedProduct(
                                  itemIds: p.itemIds,
                                  unifiedRetired: true,
                                ),
                              ),
                    ),
                    ActionChip(
                      avatar: _inlineBtnIcon(
                        _pendingKeys.contains('unote:${p.key}'),
                        const Icon(Icons.comment_outlined, size: 15),
                      ),
                      label: Text(p.ownerNote.isNotEmpty ? 'Edit Note' : 'Add Note'),
                      onPressed: () => _editUnifiedNote(p),
                    ),
                  ],
                ),
                if (p.ownerNote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Vero note: ${p.ownerNote}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                if (p.workerNote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${p.workerNoteBy.isNotEmpty ? p.workerNoteBy : 'Worker'} note: ${p.workerNote}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.info,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildInvoiceList() {
    if (_lists.isEmpty) {
      return const Center(
        child: Text(
          'No active ground checklists yet.',
          style: TextStyle(color: AppTheme.slateMuted),
        ),
      );
    }
    return ListView.separated(
      itemCount: _lists.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        final c = _lists[idx];
        final inv = widget.vault.invoices
            .where((i) => i.id == c.invoiceId)
            .firstOrNull;
        return Card(
          child: ListTile(
            title: Text(
              '${c.restaurantName} · ${c.invoiceNumber}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'Bought: ${c.boughtCount}/${c.items.length} · At Loading Area: ${c.loadedCount}/${c.items.length}'
              '${c.delegatedSpentTotal > 0 ? ' · Delegated: KSh ${c.delegatedSpentTotal.toStringAsFixed(0)}' : ''}',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: _pendingKeys.contains('clear:${c.id}')
                      ? null
                      : () => _runUnifiedAction(
                            'clear:${c.id}',
                            () => widget.service.confirmChecklistDone(c.id),
                          ),
                  icon: _inlineBtnIcon(
                    _pendingKeys.contains('clear:${c.id}'),
                    const Icon(Icons.check_circle_outline, size: 16),
                  ),
                  label: const Text('Clear'),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: inv == null
                ? null
                : () async {
                    await GroundChecklistSheet.show(
                      context,
                      invoice: inv,
                      viewModel: widget.viewModel,
                      service: widget.service,
                    );
                    _load();
                  },
          ),
        );
      },
    );
  }
}
