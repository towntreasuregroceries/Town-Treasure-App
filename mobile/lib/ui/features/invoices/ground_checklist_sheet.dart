import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../data/repositories/vault_repository.dart';
import '../../../data/services/ground_checklist_service.dart';
import '../../../domain/models/models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/user_friendly_error.dart';
import 'invoices_view_model.dart';

/// Owner-side sheet for managing the on-ground procurement & loading checklist
/// derived from [invoice] and synced live with the Casual Workers app.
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
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadOrSync();
  }

  Future<void> _loadOrSync() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.service.syncInvoiceChecklist(widget.invoice);
      if (!mounted) return;
      setState(() {
        _checklist = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = UserFriendlyError.format(
          e,
          fallback: 'Could not load ground checklist right now.',
        );
      });
    }
  }

  Future<void> _toggleBought(GroundChecklistItem item, bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.service.updateOwnerItemState(
        checklistId: item.checklistId,
        itemId: item.id,
        boughtByOwner: value,
      );
      await _loadOrSync();
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Update failed.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleDelegated(GroundChecklistItem item, bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.service.updateOwnerItemState(
        checklistId: item.checklistId,
        itemId: item.id,
        delegatedToWorker: value,
      );
      await _loadOrSync();
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Update failed.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applyDelegatedCost(GroundChecklistItem item) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final outcome = await widget.viewModel.applyDelegatedPurchaseToInvoice(
        invoiceId: widget.invoice.id,
        item: item,
      );
      _showSnack(outcome.message);
      await _loadOrSync();
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Could not apply cost.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareWorkerInvite() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final invite = await widget.service.createWorkerInvite();
      if (!mounted) return;
      final link = 'ttgworker://join?token=${Uri.encodeComponent(invite.token)}';
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Casual Worker Access Token'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Share this token with your casual workers so they can sign in to the Town Treasure Ground app (valid 30 days, hides all sell prices):',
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
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Could not create worker invite.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmComplete() async {
    final checklist = _checklist;
    if (checklist == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Checklist Done?'),
        content: Text(
          'This will clear ${checklist.invoiceNumber} (${checklist.restaurantName}) from all casual workers\' phones. Only confirm once all items are bought, loaded, and verified.',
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
    setState(() => _busy = true);
    try {
      await widget.service.confirmChecklistDone(checklist.id);
      if (!mounted) return;
      Navigator.pop(context);
      _showSnack('Checklist ${checklist.invoiceNumber} confirmed & cleared.');
    } catch (e) {
      _showSnack(UserFriendlyError.format(e, fallback: 'Could not complete checklist.'));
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
                  onPressed: _busy ? null : _shareWorkerInvite,
                  icon: const Icon(Icons.group_add_outlined, color: AppTheme.forestGreen),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _loading || _busy ? null : _loadOrSync,
                  icon: const Icon(Icons.refresh),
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
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 10),
                              OutlinedButton(
                                onPressed: _loadOrSync,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          itemCount: checklist?.items.length ?? 0,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final item = checklist!.items[idx];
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
                                          '${item.itemName} (${item.qty % 1 == 0 ? item.qty.toInt() : item.qty} ${item.unit})',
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
                                          color: item.loadedByWorker
                                              ? AppTheme.successSurface
                                              : AppTheme.slateInk.withValues(alpha: 0.06),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          item.loadedByWorker
                                              ? 'Loaded (${item.loadedByName})'
                                              : 'Not Loaded',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: item.loadedByWorker
                                                ? AppTheme.forestGreen
                                                : AppTheme.slateMuted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    children: [
                                      FilterChip(
                                        label: const Text('Bought by Vero'),
                                        selected: item.boughtByOwner,
                                        onSelected: _busy
                                            ? null
                                            : (v) => _toggleBought(item, v),
                                      ),
                                      FilterChip(
                                        label: const Text('Delegate to Casual'),
                                        selected: item.delegatedToWorker,
                                        onSelected: _busy
                                            ? null
                                            : (v) => _toggleDelegated(item, v),
                                      ),
                                    ],
                                  ),
                                  if (item.hasDelegatedPurchase) ...[
                                    const SizedBox(height: 6),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            'Bought by ${item.delegatedBoughtBy}: KSh ${item.delegatedAmountSpent.toStringAsFixed(0)} (${item.delegatedQtyBought} ${item.unit})',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: AppTheme.forestGreenDeep,
                                            ),
                                          ),
                                        ),
                                        if (!item.appliedToInvoiceCost)
                                          TextButton(
                                            onPressed: _busy
                                                ? null
                                                : () => _applyDelegatedCost(item),
                                            child: const Text('Apply to Cost'),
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
                  onPressed: _busy ? null : _confirmComplete,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.forestGreen,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.verified_outlined),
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

/// Owner monitor sheet showing all active Ground Checklists, live progress,
/// and 1-tap Casual Worker invite token generation from the Invoices screen.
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
        heightFactor: 0.88,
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
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await widget.service.listOwnerChecklists();
      if (!mounted) return;
      setState(() {
        _lists = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = UserFriendlyError.format(
          e,
          fallback: 'Could not load active ground checklists.',
        );
      });
    }
  }

  Future<void> _createWorkerInvite() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final invite = await widget.service.createWorkerInvite();
      if (!mounted) return;
      final link = 'ttgworker://join?token=${Uri.encodeComponent(invite.token)}';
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              UserFriendlyError.format(e, fallback: 'Could not create token.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
                  onPressed: _busy ? null : _createWorkerInvite,
                  style: FilledButton.styleFrom(backgroundColor: AppTheme.forestGreen),
                  icon: const Icon(Icons.group_add_outlined, size: 18),
                  label: const Text('Worker Token'),
                ),
                IconButton(
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(child: Text(_error!, textAlign: TextAlign.center))
                      : _lists.isEmpty
                          ? const Center(
                              child: Text(
                                'No active ground checklists yet.\nSave a new invoice or open an invoice and tap "Checklist".',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: AppTheme.slateMuted),
                              ),
                            )
                          : ListView.separated(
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
                                    trailing: const Icon(Icons.chevron_right),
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
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
