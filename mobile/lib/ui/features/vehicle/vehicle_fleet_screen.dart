import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/vault_repository.dart';
import '../../../domain/models/models.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/scoped_text_controllers.dart';
import 'vehicle_view_model.dart';

/// Delivery Vehicle & Fleet Management panel.
/// Tracks daily fuel spend, scheduled garage checks & actual service costs,
/// repairs, insurance, inspection, parking/tolls, and all other delivery car expenses.
/// Every paid log automatically syncs to overall Dashboard & P&L expenses.
class VehicleFleetScreen extends StatefulWidget {
  const VehicleFleetScreen({
    super.key,
    this.viewModel,
    this.initialTabIndex = 0,
  });

  final VehicleViewModel? viewModel;
  final int initialTabIndex;

  @override
  State<VehicleFleetScreen> createState() => _VehicleFleetScreenState();
}

class _VehicleFleetScreenState extends State<VehicleFleetScreen>
    with SingleTickerProviderStateMixin {
  VehicleViewModel? _ownedVm;
  late TabController _tabController;

  VehicleViewModel get _vm => widget.viewModel ?? _ownedVm!;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 3),
    );
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging && mounted) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.viewModel == null && _ownedVm == null) {
      _ownedVm = VehicleViewModel(vault: context.read<VaultRepository>());
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _ownedVm?.dispose();
    super.dispose();
  }

  double _sheetBottomPadding(BuildContext ctx) {
    return math.max(
          MediaQuery.viewInsetsOf(ctx).bottom,
          math.max(
            MediaQuery.viewPaddingOf(ctx).bottom,
            MediaQuery.paddingOf(ctx).bottom,
          ),
        ) +
        24;
  }

  Future<void> _pickMonth() async {
    final parts = _vm.selectedMonth.split('-');
    final initial = DateTime(
      int.tryParse(parts.firstOrNull ?? '') ?? DateTime.now().year,
      int.tryParse(parts.elementAtOrNull(1) ?? '') ?? DateTime.now().month,
      1,
    );
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      helpText: 'Select Month',
    );
    if (picked != null) {
      _vm.setSelectedMonth(DateFormat('yyyy-MM').format(picked));
    }
  }

  Future<String?> _pickIsoDate(String currentIso, {String helpText = 'Pick Date'}) async {
    final initial = AppHelpers.parseAppDate(currentIso) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2040),
      helpText: helpText,
    );
    if (picked == null) return null;
    return DateFormat('yyyy-MM-dd').format(picked);
  }

  Future<bool> _confirmDelete(String title, String message) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return res ?? false;
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _onFabPressed() {
    final vehicle = _vm.activeVehicle;
    if (vehicle == null) {
      _openVehicleModal();
      return;
    }
    switch (_tabController.index) {
      case 0:
        _openLogModal(defaultCategory: VehicleLogCategory.fuel);
      case 1:
        _openScheduleModal();
      case 2:
        _openLogModal(defaultCategory: VehicleLogCategory.other);
      case 3:
        _openSavingsModal(defaultType: VehicleSavingsType.deposit);
    }
  }

  String _fabLabel() {
    if (_vm.activeVehicle == null) return 'Add Vehicle';
    switch (_tabController.index) {
      case 0:
        return 'Log Fuel';
      case 1:
        return 'Schedule Check';
      case 2:
        return 'Add Expense';
      case 3:
        return 'Save Cash';
      default:
        return 'Add Entry';
    }
  }

  Future<void> _openVehicleModal({DeliveryVehicle? existing}) async {
    var fuelType = existing?.fuelType ?? VehicleFuelType.petrol;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          existing?.name ?? 'Delivery Car',
          existing?.plateNumber ?? '',
          existing?.makeModel ?? '',
          existing?.year?.toString() ?? '',
          existing?.currentOdometerKm?.toStringAsFixed(0) ?? '',
          existing?.serviceIntervalKm.toStringAsFixed(0) ?? '5000',
          existing?.insuranceExpiryDate ?? '',
          existing?.inspectionExpiryDate ?? '',
          existing?.notes ?? '',
        ],
        builder: (ctx, ctrls) {
          final nameCtrl = ctrls[0];
          final plateCtrl = ctrls[1];
          final modelCtrl = ctrls[2];
          final yearCtrl = ctrls[3];
          final odoCtrl = ctrls[4];
          final intervalCtrl = ctrls[5];
          final insCtrl = ctrls[6];
          final inspCtrl = ctrls[7];
          final notesCtrl = ctrls[8];

          return StatefulBuilder(
            builder: (ctx, setModalState) => Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, _sheetBottomPadding(ctx)),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      existing == null
                          ? 'Add Delivery Vehicle'
                          : 'Edit Delivery Vehicle',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: nameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Vehicle Name',
                              hintText: 'e.g. Delivery Van',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: plateCtrl,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              labelText: 'Number Plate *',
                              hintText: 'e.g. KDA 123A',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: modelCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Make & Model',
                              hintText: 'e.g. Toyota Probox',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: yearCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Year',
                              hintText: '2018',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: fuelType,
                            decoration:
                                const InputDecoration(labelText: 'Fuel Type'),
                            items: VehicleFuelType.all
                                .map(
                                  (f) => DropdownMenuItem(
                                    value: f,
                                    child: Text(VehicleFuelType.label(f)),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setModalState(() => fuelType = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: odoCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Current Odometer (km)',
                              hintText: 'e.g. 84500',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: intervalCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Service Interval (km)',
                        hintText: '5000',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: insCtrl,
                            readOnly: true,
                            decoration: const InputDecoration(
                              labelText: 'Insurance Expiry',
                              suffixIcon: Icon(Icons.calendar_today, size: 18),
                            ),
                            onTap: () async {
                              final picked = await _pickIsoDate(
                                insCtrl.text,
                                helpText: 'Insurance Expiry Date',
                              );
                              if (picked != null) insCtrl.text = picked;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: inspCtrl,
                            readOnly: true,
                            decoration: const InputDecoration(
                              labelText: 'Inspection / NTSA Expiry',
                              suffixIcon: Icon(Icons.calendar_today, size: 18),
                            ),
                            onTap: () async {
                              final picked = await _pickIsoDate(
                                inspCtrl.text,
                                helpText: 'Inspection Expiry Date',
                              );
                              if (picked != null) inspCtrl.text = picked;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Notes',
                        hintText: 'Driver name, preferred garage, policy no.',
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: () async {
                        final plate = plateCtrl.text.trim();
                        if (plate.isEmpty) {
                          _showSnack('Please enter the vehicle number plate.');
                          return;
                        }
                        await _vm.saveVehicle(
                          id: existing?.id,
                          name: nameCtrl.text,
                          plateNumber: plate,
                          makeModel: modelCtrl.text,
                          year: int.tryParse(yearCtrl.text.trim()),
                          fuelType: fuelType,
                          currentOdometerKm:
                              double.tryParse(odoCtrl.text.trim()),
                          serviceIntervalKm:
                              double.tryParse(intervalCtrl.text.trim()) ?? 5000,
                          lastServiceDate: existing?.lastServiceDate,
                          lastServiceOdometerKm:
                              existing?.lastServiceOdometerKm,
                          insuranceExpiryDate: insCtrl.text,
                          inspectionExpiryDate: inspCtrl.text,
                          notes: notesCtrl.text,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showSnack(
                          existing == null
                              ? 'Delivery vehicle added.'
                              : 'Vehicle details updated.',
                        );
                      },
                      icon: const Icon(Icons.save_outlined),
                      label: Text(
                        existing == null ? 'Save Vehicle' : 'Update Vehicle',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openLogModal({
    String defaultCategory = VehicleLogCategory.fuel,
    VehicleLog? existing,
  }) async {
    final vehicle = _vm.activeVehicle;
    if (vehicle == null) {
      await _openVehicleModal();
      return;
    }
    var category = existing?.category ?? defaultCategory;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          existing?.date ?? _vm.todayIso,
          existing != null && existing.amount > 0
              ? existing.amount.toStringAsFixed(0)
              : '',
          existing?.liters != null ? existing!.liters.toString() : '',
          existing?.odometerKm != null
              ? existing!.odometerKm!.toStringAsFixed(0)
              : '',
          existing?.vendorOrGarage ?? '',
          existing?.notes ?? '',
        ],
        builder: (ctx, ctrls) {
          final dateCtrl = ctrls[0];
          final amountCtrl = ctrls[1];
          final litersCtrl = ctrls[2];
          final odoCtrl = ctrls[3];
          final vendorCtrl = ctrls[4];
          final notesCtrl = ctrls[5];

          return StatefulBuilder(
            builder: (ctx, setModalState) {
              final isFuel = category == VehicleLogCategory.fuel;
              return Padding(
                padding: EdgeInsets.fromLTRB(20, 20, 20, _sheetBottomPadding(ctx)),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        existing == null
                            ? (isFuel ? 'Log Daily Fuel' : 'Record Vehicle Expense')
                            : 'Edit Vehicle Log',
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Automatically included in overall Dashboard expenses.',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                              color: AppTheme.forestGreen,
                            ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: category,
                              decoration:
                                  const InputDecoration(labelText: 'Category'),
                              items: VehicleLogCategory.all
                                  .map(
                                    (c) => DropdownMenuItem(
                                      value: c,
                                      child: Text(VehicleLogCategory.label(c)),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setModalState(() => category = v);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: dateCtrl,
                              readOnly: true,
                              decoration: const InputDecoration(
                                labelText: 'Date',
                                suffixIcon:
                                    Icon(Icons.calendar_today, size: 18),
                              ),
                              onTap: () async {
                                final picked = await _pickIsoDate(
                                  dateCtrl.text,
                                  helpText: 'Expense Date',
                                );
                                if (picked != null) dateCtrl.text = picked;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: amountCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Amount Spent (KES) *',
                                hintText: 'e.g. 2500',
                              ),
                            ),
                          ),
                          if (isFuel) ...[
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: litersCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  labelText: 'Liters (optional)',
                                  hintText: 'e.g. 14.5',
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: odoCtrl,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: 'Odometer (km)',
                                hintText: vehicle.currentOdometerKm != null
                                    ? 'Last: ${vehicle.currentOdometerKm!.toStringAsFixed(0)}'
                                    : 'Optional',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: vendorCtrl,
                              decoration: InputDecoration(
                                labelText:
                                    isFuel ? 'Petrol Station' : 'Garage / Vendor',
                                hintText: isFuel ? 'e.g. Total / Shell' : 'Optional',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: notesCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Notes',
                          hintText: 'Receipt ref, route, or details',
                        ),
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: () async {
                          final amount =
                              double.tryParse(amountCtrl.text.trim()) ?? 0;
                          if (amount <= 0) {
                            _showSnack('Please enter an amount greater than 0.');
                            return;
                          }
                          await _vm.addOrUpdateVehicleLog(
                            id: existing?.id,
                            vehicleId: vehicle.id,
                            date: dateCtrl.text,
                            category: category,
                            amount: amount,
                            liters: isFuel
                                ? double.tryParse(litersCtrl.text.trim())
                                : null,
                            odometerKm: double.tryParse(odoCtrl.text.trim()),
                            vendorOrGarage: vendorCtrl.text,
                            notes: notesCtrl.text,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          _showSnack(
                            existing == null
                                ? 'Saved & synced to Dashboard expenses.'
                                : 'Updated & synced to Dashboard expenses.',
                          );
                        },
                        icon: const Icon(Icons.check_circle_outline),
                        label: Text(
                          existing == null
                              ? 'Save & Sync Expense'
                              : 'Update Expense',
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _openScheduleModal({GarageCheckSchedule? existing}) async {
    final vehicle = _vm.activeVehicle;
    if (vehicle == null) {
      await _openVehicleModal();
      return;
    }
    var checkType = existing?.checkType ?? VehicleLogCategory.garageCheck;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          existing?.title ?? 'Routine Garage Check',
          existing?.scheduledDate ??
              DateFormat('yyyy-MM-dd')
                  .format(_vm.now.add(const Duration(days: 7))),
          existing != null && existing.estimatedCost > 0
              ? existing.estimatedCost.toStringAsFixed(0)
              : '',
          existing?.dueOdometerKm != null
              ? existing!.dueOdometerKm!.toStringAsFixed(0)
              : '',
          existing?.garageName ?? '',
          existing?.notes ?? '',
        ],
        builder: (ctx, ctrls) {
          final titleCtrl = ctrls[0];
          final dateCtrl = ctrls[1];
          final estCtrl = ctrls[2];
          final dueOdoCtrl = ctrls[3];
          final garageCtrl = ctrls[4];
          final notesCtrl = ctrls[5];

          return StatefulBuilder(
            builder: (ctx, setModalState) => Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, _sheetBottomPadding(ctx)),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      existing == null
                          ? 'Schedule Garage Check'
                          : 'Edit Scheduled Check',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Check / Service Title *',
                        hintText: 'e.g. 5,000 km Oil & Brake Check',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: checkType,
                            decoration:
                                const InputDecoration(labelText: 'Check Type'),
                            items: VehicleLogCategory.garageCheckTypes
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(VehicleLogCategory.label(c)),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setModalState(() => checkType = v);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: dateCtrl,
                            readOnly: true,
                            decoration: const InputDecoration(
                              labelText: 'Scheduled Date',
                              suffixIcon:
                                  Icon(Icons.calendar_today, size: 18),
                            ),
                            onTap: () async {
                              final picked = await _pickIsoDate(
                                dateCtrl.text,
                                helpText: 'Scheduled Garage Check Date',
                              );
                              if (picked != null) dateCtrl.text = picked;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: estCtrl,
                            keyboardType:
                                const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Estimated Cost (KES)',
                              hintText: 'e.g. 6000',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: dueOdoCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Due Odometer (km)',
                              hintText: 'Optional',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: garageCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Garage / Mechanic',
                        hintText: 'e.g. AutoXpress / Local Mechanic',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Notes / Checklist',
                        hintText: 'Brake pads, oil filter, wheel balancing...',
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: () async {
                        final title = titleCtrl.text.trim();
                        if (title.isEmpty) {
                          _showSnack('Please enter a title for the check.');
                          return;
                        }
                        await _vm.saveGarageSchedule(
                          id: existing?.id,
                          vehicleId: vehicle.id,
                          title: title,
                          checkType: checkType,
                          scheduledDate: dateCtrl.text,
                          dueOdometerKm:
                              double.tryParse(dueOdoCtrl.text.trim()),
                          estimatedCost:
                              double.tryParse(estCtrl.text.trim()) ?? 0,
                          garageName: garageCtrl.text,
                          notes: notesCtrl.text,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showSnack(
                          existing == null
                              ? 'Garage check scheduled.'
                              : 'Schedule updated.',
                        );
                      },
                      icon: const Icon(Icons.event_available_outlined),
                      label: Text(
                        existing == null
                            ? 'Save Schedule'
                            : 'Update Schedule',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openCompleteScheduleModal(GarageCheckSchedule sched) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          sched.estimatedCost > 0 ? sched.estimatedCost.toStringAsFixed(0) : '',
          _vm.todayIso,
          _vm.activeVehicle?.currentOdometerKm?.toStringAsFixed(0) ?? '',
          sched.garageName,
          sched.notes,
        ],
        builder: (ctx, ctrls) {
          final costCtrl = ctrls[0];
          final dateCtrl = ctrls[1];
          final odoCtrl = ctrls[2];
          final garageCtrl = ctrls[3];
          final notesCtrl = ctrls[4];

          return Padding(
            padding: EdgeInsets.fromLTRB(20, 20, 20, _sheetBottomPadding(ctx)),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Complete Check & Record Cost',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${sched.title} — Cost will be synced to Dashboard expenses.',
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: AppTheme.forestGreen,
                        ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: costCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Actual Cost Paid (KES)',
                            hintText: 'e.g. 5500',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: dateCtrl,
                          readOnly: true,
                          decoration: const InputDecoration(
                            labelText: 'Completed Date',
                            suffixIcon: Icon(Icons.calendar_today, size: 18),
                          ),
                          onTap: () async {
                            final picked = await _pickIsoDate(
                              dateCtrl.text,
                              helpText: 'Completion Date',
                            );
                            if (picked != null) dateCtrl.text = picked;
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: odoCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Odometer (km)',
                            hintText: 'Optional',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: garageCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Garage Name',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Work Done / Notes',
                      hintText: 'Replaced oil filter, inspected brakes...',
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: () async {
                      final cost =
                          double.tryParse(costCtrl.text.trim()) ?? 0;
                      await _vm.completeGarageSchedule(
                        scheduleId: sched.id,
                        actualCost: cost,
                        completedDate: dateCtrl.text,
                        odometerKm: double.tryParse(odoCtrl.text.trim()),
                        garageName: garageCtrl.text,
                        notes: notesCtrl.text,
                      );
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _showSnack(
                        cost > 0
                            ? 'Check completed & KES ${VehicleViewModel.formatMoney(cost)} synced to Dashboard.'
                            : 'Garage check marked as completed.',
                      );
                    },
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Mark Done & Sync Expense'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openSavingsModal({
    String defaultType = VehicleSavingsType.deposit,
    VehicleSavingsEntry? existing,
  }) async {
    final vehicle = _vm.activeVehicle;
    if (vehicle == null) {
      await _openVehicleModal();
      return;
    }

    var entryType = existing?.type ?? defaultType;
    var category = existing?.category ??
        (entryType == VehicleSavingsType.deposit
            ? VehicleSavingsCategory.cashSaved
            : VehicleSavingsCategory.garage);

    final baseBalance = _vm.savingsSummary.currentBalance;
    final currentImpact = existing == null
        ? 0.0
        : (existing.isDeposit ? existing.amount : -existing.amount);
    final balanceExcludingExisting = baseBalance - currentImpact;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          existing?.date ?? _vm.todayIso,
          existing != null && existing.amount > 0
              ? existing.amount.toStringAsFixed(0)
              : '',
          existing?.vendorOrSource ?? '',
          existing?.notes ?? '',
        ],
        builder: (ctx, ctrls) {
          final dateCtrl = ctrls[0];
          final amountCtrl = ctrls[1];
          final vendorCtrl = ctrls[2];
          final notesCtrl = ctrls[3];

          return StatefulBuilder(
            builder: (ctx, setModalState) {
              final isDeposit = entryType == VehicleSavingsType.deposit;
              final categories = isDeposit
                  ? VehicleSavingsCategory.depositCategories
                  : VehicleSavingsCategory.expenseCategories;
              if (!categories.contains(category)) {
                category = categories.first;
              }
              final typedAmount = double.tryParse(amountCtrl.text.trim()) ?? 0;
              final projectedBalance = balanceExcludingExisting +
                  (isDeposit ? typedAmount : -typedAmount);
              final wouldOverdraw = !isDeposit &&
                  typedAmount > 0 &&
                  projectedBalance < 0;

              return Padding(
                padding: EdgeInsets.fromLTRB(20, 20, 20, _sheetBottomPadding(ctx)),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        existing == null
                            ? (isDeposit
                                ? 'Save Cash for Vehicle'
                                : 'Record Expense from Savings')
                            : 'Edit Savings Entry',
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.sageTint,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppTheme.forestGreen.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.lock_outline,
                              size: 16,
                              color: AppTheme.forestGreenDeep,
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Separate cash pot — NOT linked to main app accounts, Dashboard, or P&L expenses.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.forestGreenDeep,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const SizedBox(
                                width: double.infinity,
                                child: Text(
                                  'Money In (Save)',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              selected: isDeposit,
                              onSelected: (_) {
                                setModalState(() {
                                  entryType = VehicleSavingsType.deposit;
                                  category = VehicleSavingsCategory.cashSaved;
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ChoiceChip(
                              label: const SizedBox(
                                width: double.infinity,
                                child: Text(
                                  'Money Out (Expense)',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              selected: !isDeposit,
                              onSelected: (_) {
                                setModalState(() {
                                  entryType = VehicleSavingsType.expense;
                                  category = VehicleSavingsCategory.garage;
                                });
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: ValueKey('savings_cat_$entryType'),
                              initialValue: category,
                              decoration: InputDecoration(
                                labelText: isDeposit
                                    ? 'Deposit Type'
                                    : 'Expense Category',
                              ),
                              items: categories
                                  .map(
                                    (c) => DropdownMenuItem(
                                      value: c,
                                      child:
                                          Text(VehicleSavingsCategory.label(c)),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setModalState(() => category = v);
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: dateCtrl,
                              readOnly: true,
                              decoration: const InputDecoration(
                                labelText: 'Date',
                                suffixIcon:
                                    Icon(Icons.calendar_today, size: 18),
                              ),
                              onTap: () async {
                                final picked = await _pickIsoDate(
                                  dateCtrl.text,
                                  helpText: isDeposit
                                      ? 'Date Saved'
                                      : 'Expense Date',
                                );
                                if (picked != null) dateCtrl.text = picked;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: amountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setModalState(() {}),
                        decoration: InputDecoration(
                          labelText: isDeposit
                              ? 'Amount Saved (KES) *'
                              : 'Amount Used (KES) *',
                          hintText: isDeposit ? 'e.g. 2000' : 'e.g. 1500',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: wouldOverdraw
                              ? AppTheme.warningSurface
                              : AppTheme.surfaceSage,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: wouldOverdraw
                                ? AppTheme.warning.withValues(alpha: 0.5)
                                : AppTheme.borderSubtle,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              wouldOverdraw
                                  ? Icons.warning_amber_rounded
                                  : Icons.savings_outlined,
                              size: 16,
                              color: wouldOverdraw
                                  ? AppTheme.warning
                                  : AppTheme.forestGreenDeep,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                typedAmount > 0
                                    ? (wouldOverdraw
                                        ? 'Exceeds savings balance (KES ${VehicleViewModel.formatMoney(balanceExcludingExisting)}). Balance after: KES ${VehicleViewModel.formatMoney(projectedBalance)}.'
                                        : 'Available: KES ${VehicleViewModel.formatMoney(balanceExcludingExisting)}  →  After: KES ${VehicleViewModel.formatMoney(projectedBalance)}')
                                    : 'Current savings balance: KES ${VehicleViewModel.formatMoney(balanceExcludingExisting)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: wouldOverdraw
                                      ? AppTheme.warning
                                      : AppTheme.slateInk,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: vendorCtrl,
                        decoration: InputDecoration(
                          labelText: isDeposit
                              ? 'Source / Kept By (optional)'
                              : 'Garage / Paid To (optional)',
                          hintText: isDeposit
                              ? 'e.g. Cash box, M-Pesa, delivery leftover'
                              : 'e.g. Mechanic, AutoXpress, Logistics',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: notesCtrl,
                        maxLines: 2,
                        decoration: InputDecoration(
                          labelText: 'Notes (optional)',
                          hintText: isDeposit
                              ? 'e.g. Saved from Tuesday trips'
                              : 'e.g. Parts replaced, receipt ref, route',
                        ),
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        style: isDeposit
                            ? null
                            : FilledButton.styleFrom(
                                backgroundColor: AppTheme.warning,
                                foregroundColor: Colors.white,
                              ),
                        onPressed: () async {
                          final amount =
                              double.tryParse(amountCtrl.text.trim()) ?? 0;
                          if (amount <= 0) {
                            _showSnack('Please enter an amount greater than 0.');
                            return;
                          }
                          await _vm.addOrUpdateSavingsEntry(
                            id: existing?.id,
                            vehicleId: vehicle.id,
                            date: dateCtrl.text,
                            type: entryType,
                            category: category,
                            amount: amount,
                            vendorOrSource: vendorCtrl.text,
                            notes: notesCtrl.text,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          _showSnack(
                            existing == null
                                ? (isDeposit
                                    ? 'Saved KES ${VehicleViewModel.formatMoney(amount)} to vehicle savings pot.'
                                    : 'Recorded KES ${VehicleViewModel.formatMoney(amount)} from savings (separate from main accounts).')
                                : 'Savings entry updated.',
                          );
                        },
                        icon: Icon(
                          isDeposit
                              ? Icons.arrow_downward
                              : Icons.arrow_upward,
                        ),
                        label: Text(
                          existing == null
                              ? (isDeposit
                                  ? 'Save Cash to Pot'
                                  : 'Record Money Out')
                              : 'Update Entry',
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        final vehicle = _vm.activeVehicle;
        final summary = _vm.monthSummary;
        final alerts = _vm.activeAlerts;

        return Scaffold(
          backgroundColor: AppTheme.surfaceSage,
          appBar: AppBar(
            title: const Text('Delivery Vehicle'),
            actions: [
              InkWell(
                onTap: _pickMonth,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.sageTint,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.calendar_month,
                        size: 16,
                        color: AppTheme.forestGreenDeep,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _vm.selectedMonth,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.forestGreenDeep,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Add Vehicle',
                onPressed: () => _openVehicleModal(),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
            bottom: vehicle == null
                ? null
                : TabBar(
                    controller: _tabController,
                    labelColor: AppTheme.forestGreenDeep,
                    indicatorColor: AppTheme.forestGreen,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                    tabs: [
                      const Tab(text: 'Overview'),
                      Tab(
                        text: alerts.isNotEmpty
                            ? 'Garage (${summary.upcomingChecksCount}!)'
                            : 'Garage (${summary.upcomingChecksCount})',
                      ),
                      const Tab(text: 'Expenses'),
                      const Tab(text: 'Savings'),
                    ],
                  ),
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _onFabPressed,
            backgroundColor: AppTheme.forestGreen,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.add),
            label: Text(_fabLabel()),
          ),
          body: vehicle == null
              ? _EmptyVehicleView(onAddVehicle: () => _openVehicleModal())
              : Column(
                  children: [
                    _VehicleHeaderCard(
                      vehicles: _vm.vehicles,
                      activeVehicle: vehicle,
                      onSelectVehicle: _vm.setSelectedVehicle,
                      onEditVehicle: () => _openVehicleModal(existing: vehicle),
                    ),
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          _FuelOverviewTab(
                            vm: _vm,
                            summary: summary,
                            alerts: alerts,
                            onLogFuel: () => _openLogModal(
                              defaultCategory: VehicleLogCategory.fuel,
                            ),
                            onScheduleCheck: () => _openScheduleModal(),
                            onTapAlerts: () => _tabController.animateTo(1),
                          ),
                          _GarageChecksTab(
                            vm: _vm,
                            alerts: alerts,
                            onSchedule: () => _openScheduleModal(),
                            onEdit: (s) => _openScheduleModal(existing: s),
                            onComplete: _openCompleteScheduleModal,
                            onCancel: (s) async {
                              await _vm.cancelGarageSchedule(s.id);
                              _showSnack('Garage check cancelled.');
                            },
                            onDelete: (s) async {
                              final ok = await _confirmDelete(
                                'Delete Scheduled Check',
                                'Remove "${s.title}" from the garage schedule?',
                              );
                              if (ok) {
                                await _vm.deleteGarageSchedule(s.id);
                              }
                            },
                          ),
                          _AllVehicleExpensesTab(
                            vm: _vm,
                            onEdit: (log) => _openLogModal(existing: log),
                            onDelete: (log) async {
                              final ok = await _confirmDelete(
                                'Delete Vehicle Expense',
                                'Delete this ${VehicleLogCategory.label(log.category)} entry (KES ${VehicleViewModel.formatMoney(log.amount)})? It will also be removed from overall Dashboard expenses.',
                              );
                              if (ok) {
                                await _vm.deleteVehicleLog(log.id);
                                _showSnack(
                                  'Deleted and removed from Dashboard expenses.',
                                );
                              }
                            },
                          ),
                          _VehicleSavingsTab(
                            vm: _vm,
                            onDeposit: () => _openSavingsModal(
                              defaultType: VehicleSavingsType.deposit,
                            ),
                            onRecordExpense: () => _openSavingsModal(
                              defaultType: VehicleSavingsType.expense,
                            ),
                            onEdit: (entry) =>
                                _openSavingsModal(existing: entry),
                            onDelete: (entry) async {
                              final ok = await _confirmDelete(
                                entry.isDeposit
                                    ? 'Delete Savings Deposit'
                                    : 'Delete Savings Expense',
                                'Remove this ${VehicleSavingsCategory.label(entry.category)} entry (KES ${VehicleViewModel.formatMoney(entry.amount)}) from the vehicle savings pot?',
                              );
                              if (ok) {
                                await _vm.deleteSavingsEntry(entry.id);
                                _showSnack(
                                  'Removed from vehicle savings pot.',
                                );
                              }
                            },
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

class _EmptyVehicleView extends StatelessWidget {
  const _EmptyVehicleView({required this.onAddVehicle});

  final VoidCallback onAddVehicle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: AppTheme.sageTint,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Icon(
                    Icons.local_shipping_outlined,
                    size: 34,
                    color: AppTheme.forestGreenDeep,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Track Your Delivery Vehicle',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Add your newly acquired car to log daily fuel, schedule garage checks, and track every repair, tire, insurance & parking cost.\n\nEvery paid entry automatically syncs into your overall Dashboard expenses.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppTheme.slateMuted,
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onAddVehicle,
                  icon: const Icon(Icons.add),
                  label: const Text('Add Delivery Vehicle'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _VehicleHeaderCard extends StatelessWidget {
  const _VehicleHeaderCard({
    required this.vehicles,
    required this.activeVehicle,
    required this.onSelectVehicle,
    required this.onEditVehicle,
  });

  final List<DeliveryVehicle> vehicles;
  final DeliveryVehicle activeVehicle;
  final ValueChanged<String?> onSelectVehicle;
  final VoidCallback onEditVehicle;

  @override
  Widget build(BuildContext context) {
    final insDays = activeVehicle.daysUntilInsuranceExpiry();
    final inspDays = activeVehicle.daysUntilInspectionExpiry();

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppTheme.sageTint,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.local_shipping_outlined,
              color: AppTheme.forestGreenDeep,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (vehicles.length > 1)
                  DropdownButton<String>(
                    value: activeVehicle.id,
                    isDense: true,
                    underline: const SizedBox.shrink(),
                    items: vehicles
                        .map(
                          (v) => DropdownMenuItem(
                            value: v.id,
                            child: Text(
                              v.displayTitle,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: onSelectVehicle,
                  )
                else
                  Text(
                    activeVehicle.displayTitle,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    if (activeVehicle.makeModel.isNotEmpty)
                      Text(
                        activeVehicle.year != null
                            ? '${activeVehicle.makeModel} (${activeVehicle.year})'
                            : activeVehicle.makeModel,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.slateMuted,
                        ),
                      ),
                    if (activeVehicle.currentOdometerKm != null)
                      Text(
                        '${VehicleViewModel.formatKm(activeVehicle.currentOdometerKm!)} km',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.forestGreenDeep,
                        ),
                      ),
                    if (insDays != null && insDays <= 30)
                      Text(
                        insDays < 0
                            ? 'Ins. expired'
                            : 'Ins. ${insDays}d left',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: insDays <= 7
                              ? AppTheme.danger
                              : AppTheme.warning,
                        ),
                      ),
                    if (inspDays != null && inspDays <= 30)
                      Text(
                        inspDays < 0
                            ? 'NTSA expired'
                            : 'NTSA ${inspDays}d left',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: inspDays <= 7
                              ? AppTheme.danger
                              : AppTheme.warning,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit Vehicle',
            onPressed: onEditVehicle,
            icon: const Icon(Icons.edit_outlined, size: 20),
          ),
        ],
      ),
    );
  }
}

class _FuelOverviewTab extends StatelessWidget {
  const _FuelOverviewTab({
    required this.vm,
    required this.summary,
    required this.alerts,
    required this.onLogFuel,
    required this.onScheduleCheck,
    required this.onTapAlerts,
  });

  final VehicleViewModel vm;
  final VehicleMonthSummary summary;
  final List<VehicleAlert> alerts;
  final VoidCallback onLogFuel;
  final VoidCallback onScheduleCheck;
  final VoidCallback onTapAlerts;

  @override
  Widget build(BuildContext context) {
    final dailyFuel = vm.dailyFuelSummaries;
    final pct = summary.percentOfOverallExpenses;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        if (alerts.isNotEmpty) ...[
          InkWell(
            onTap: onTapAlerts,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: alerts.any((a) => a.isUrgent)
                    ? AppTheme.danger.withValues(alpha: 0.1)
                    : AppTheme.warningSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: alerts.any((a) => a.isUrgent)
                      ? AppTheme.danger.withValues(alpha: 0.4)
                      : AppTheme.warning.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: alerts.any((a) => a.isUrgent)
                        ? AppTheme.danger
                        : AppTheme.warning,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          alerts.first.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          alerts.length > 1
                              ? '${alerts.first.subtitle} (+${alerts.length - 1} more)'
                              : alerts.first.subtitle,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(
              child: _KpiCard(
                label: "Today's Fuel",
                value: 'KES ${VehicleViewModel.formatMoney(summary.todayFuelTotal)}',
                icon: Icons.bolt_outlined,
                color: AppTheme.forestGreen,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiCard(
                label: 'Month Fuel',
                value: 'KES ${VehicleViewModel.formatMoney(summary.monthFuelTotal)}',
                subtitle: summary.monthFuelLiters > 0
                    ? '${summary.monthFuelLiters.toStringAsFixed(1)} L total'
                    : null,
                icon: Icons.analytics_outlined,
                color: AppTheme.forestGreenDeep,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _KpiCard(
                label: 'Garage & Checks',
                value: 'KES ${VehicleViewModel.formatMoney(summary.monthGarageTotal)}',
                subtitle: summary.upcomingChecksCount > 0
                    ? '${summary.upcomingChecksCount} scheduled'
                    : 'None scheduled',
                icon: Icons.tune_outlined,
                color: AppTheme.warning,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiCard(
                label: 'Total Car Cost',
                value:
                    'KES ${VehicleViewModel.formatMoney(summary.monthTotalExpenses)}',
                subtitle: pct != null
                    ? '${pct.toStringAsFixed(1)}% of all expenses'
                    : 'Synced to Dashboard',
                icon: Icons.account_balance_wallet_outlined,
                color: AppTheme.slateInk,
              ),
            ),
          ],
        ),
        if (summary.avgPricePerLiter != null ||
            summary.estimatedKmPerLiter != null) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  const Icon(Icons.trending_up_rounded, color: AppTheme.forestGreenDeep),
                  const SizedBox(width: 12),
                  if (summary.avgPricePerLiter != null)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Avg Fuel Price',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.slateMuted,
                            ),
                          ),
                          Text(
                            'KES ${VehicleViewModel.formatMoney(summary.avgPricePerLiter!)} / L',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  if (summary.estimatedKmPerLiter != null)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Est. Efficiency',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.slateMuted,
                            ),
                          ),
                          Text(
                            '${summary.estimatedKmPerLiter!.toStringAsFixed(1)} km / L',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onLogFuel,
                icon: const Icon(Icons.bolt_outlined, size: 18),
                label: const Text("Log Today's Fuel"),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onScheduleCheck,
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: const Text('Schedule Check'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'Daily Fuel Spend (${vm.selectedMonth})',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 8),
        if (dailyFuel.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                'No fuel entries logged for ${vm.selectedMonth} yet. Tap "Log Fuel" to record daily spend.',
                style: const TextStyle(color: AppTheme.slateMuted),
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (var i = 0; i < dailyFuel.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  ListTile(
                    dense: true,
                    leading: const CircleAvatar(
                      radius: 16,
                      backgroundColor: AppTheme.sageTint,
                      child: Icon(
                        Icons.bolt_outlined,
                        size: 16,
                        color: AppTheme.forestGreenDeep,
                      ),
                    ),
                    title: Text(
                      VehicleViewModel.formatDayShort(dailyFuel[i].date),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      [
                        '${dailyFuel[i].entryCount} fill-up${dailyFuel[i].entryCount == 1 ? '' : 's'}',
                        if (dailyFuel[i].totalLiters > 0)
                          '${dailyFuel[i].totalLiters.toStringAsFixed(1)} L',
                        if (dailyFuel[i].avgPricePerLiter != null)
                          'KES ${dailyFuel[i].avgPricePerLiter!.toStringAsFixed(1)}/L',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Text(
                      'KES ${VehicleViewModel.formatMoney(dailyFuel[i].totalAmount)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.slateInk,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (summary.categoryTotals.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Monthly Cost Breakdown',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  for (final entry in summary.categoryTotals.entries.toList()
                    ..sort((a, b) => b.value.compareTo(a.value))) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                VehicleLogCategory.label(entry.key),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                'KES ${VehicleViewModel.formatMoney(entry.value)}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: summary.monthTotalExpenses > 0
                                ? (entry.value / summary.monthTotalExpenses)
                                    .clamp(0.0, 1.0)
                                : 0,
                            minHeight: 6,
                            borderRadius: BorderRadius.circular(4),
                            backgroundColor: AppTheme.sageTint,
                            color: entry.key == VehicleLogCategory.fuel
                                ? AppTheme.forestGreen
                                : AppTheme.warning,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _GarageChecksTab extends StatelessWidget {
  const _GarageChecksTab({
    required this.vm,
    required this.alerts,
    required this.onSchedule,
    required this.onEdit,
    required this.onComplete,
    required this.onCancel,
    required this.onDelete,
  });

  final VehicleViewModel vm;
  final List<VehicleAlert> alerts;
  final VoidCallback onSchedule;
  final ValueChanged<GarageCheckSchedule> onEdit;
  final ValueChanged<GarageCheckSchedule> onComplete;
  final ValueChanged<GarageCheckSchedule> onCancel;
  final ValueChanged<GarageCheckSchedule> onDelete;

  @override
  Widget build(BuildContext context) {
    final upcoming = vm.upcomingSchedules;
    final history = vm.completedSchedules;
    final refNow = vm.now;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        if (alerts.isNotEmpty) ...[
          for (final alert in alerts) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: alert.isUrgent
                    ? AppTheme.danger.withValues(alpha: 0.08)
                    : AppTheme.warningSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: alert.isUrgent
                      ? AppTheme.danger.withValues(alpha: 0.35)
                      : AppTheme.warning.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    alert.isUrgent
                        ? Icons.error_outline
                        : Icons.schedule_outlined,
                    color: alert.isUrgent ? AppTheme.danger : AppTheme.warning,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          alert.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          alert.subtitle,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 6),
        ],
        Text(
          'Upcoming Garage Checks',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 8),
        if (upcoming.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  const Text(
                    'No garage checks scheduled yet.',
                    style: TextStyle(color: AppTheme.slateMuted),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: onSchedule,
                    icon: const Icon(Icons.event_available_outlined, size: 18),
                    label: const Text('Schedule First Check'),
                  ),
                ],
              ),
            ),
          )
        else
          for (final sched in upcoming) ...[
            Builder(
              builder: (_) {
                final overdue = sched.isOverdue(refNow);
                final dueSoon = sched.isDueSoon(refNow);
                final statusColor = overdue
                    ? AppTheme.danger
                    : (dueSoon ? AppTheme.warning : AppTheme.forestGreenDeep);

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                sched.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                overdue
                                    ? 'OVERDUE'
                                    : (dueSoon ? 'DUE SOON' : 'SCHEDULED'),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            Text(
                              'Date: ${VehicleViewModel.formatDate(sched.scheduledDate)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.slateMuted,
                              ),
                            ),
                            Text(
                              VehicleLogCategory.label(sched.checkType),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.slateMuted,
                              ),
                            ),
                            if (sched.estimatedCost > 0)
                              Text(
                                'Est. KES ${VehicleViewModel.formatMoney(sched.estimatedCost)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (sched.dueOdometerKm != null)
                              Text(
                                'At ${VehicleViewModel.formatKm(sched.dueOdometerKm!)} km',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.slateMuted,
                                ),
                              ),
                            if (sched.garageName.isNotEmpty)
                              Text(
                                sched.garageName,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.slateMuted,
                                ),
                              ),
                          ],
                        ),
                        if (sched.notes.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            sched.notes,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () => onComplete(sched),
                                icon: const Icon(Icons.check_circle_outline, size: 16),
                                label: const Text('Mark Done & Log Cost'),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Edit',
                              onPressed: () => onEdit(sched),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                            ),
                            PopupMenuButton<String>(
                              onSelected: (value) {
                                if (value == 'cancel') {
                                  onCancel(sched);
                                } else if (value == 'delete') {
                                  onDelete(sched);
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'cancel',
                                  child: Text('Cancel Check'),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text('Delete'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        if (history.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Completed & Cancelled History',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                for (var i = 0; i < history.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      history[i].isCompleted
                          ? Icons.check_circle_outline
                          : Icons.cancel_outlined,
                      color: history[i].isCompleted
                          ? AppTheme.forestGreen
                          : AppTheme.slateMuted,
                    ),
                    title: Text(
                      history[i].title,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      [
                        history[i].isCompleted ? 'Completed' : 'Cancelled',
                        VehicleViewModel.formatDate(
                          history[i].completedDate ?? history[i].scheduledDate,
                        ),
                        if (history[i].garageName.isNotEmpty)
                          history[i].garageName,
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: history[i].actualCost != null
                        ? Text(
                            'KES ${VehicleViewModel.formatMoney(history[i].actualCost!)}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          )
                        : null,
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _AllVehicleExpensesTab extends StatelessWidget {
  const _AllVehicleExpensesTab({
    required this.vm,
    required this.onEdit,
    required this.onDelete,
  });

  final VehicleViewModel vm;
  final ValueChanged<VehicleLog> onEdit;
  final ValueChanged<VehicleLog> onDelete;

  @override
  Widget build(BuildContext context) {
    final filter = vm.selectedCategoryFilter;
    final logs = vm.filteredMonthLogs;

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: const Text('All'),
                  selected: filter == 'all',
                  onSelected: (_) => vm.setSelectedCategoryFilter('all'),
                ),
              ),
              for (final cat in VehicleLogCategory.all)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(VehicleLogCategory.label(cat)),
                    selected: filter == cat,
                    onSelected: (_) => vm.setSelectedCategoryFilter(cat),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: logs.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No vehicle expenses logged for ${vm.selectedMonth}.',
                      style: const TextStyle(color: AppTheme.slateMuted),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 96),
                  itemCount: logs.length,
                  itemBuilder: (_, idx) {
                    final log = logs[idx];
                    final details = <String>[
                      VehicleViewModel.formatDate(log.date),
                      if (log.liters != null && log.liters! > 0)
                        '${log.liters!.toStringAsFixed(1)} L',
                      if (log.pricePerLiter != null)
                        'KES ${log.pricePerLiter!.toStringAsFixed(1)}/L',
                      if (log.odometerKm != null)
                        '${VehicleViewModel.formatKm(log.odometerKm!)} km',
                      if (log.vendorOrGarage.isNotEmpty) log.vendorOrGarage,
                    ];

                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: log.isFuel
                              ? AppTheme.sageTint
                              : AppTheme.warningSurface,
                          child: Icon(
                            log.isFuel
                                ? Icons.bolt_outlined
                                : (log.isMaintenance
                                    ? Icons.tune_outlined
                                    : Icons.receipt_long_outlined),
                            color: log.isFuel
                                ? AppTheme.forestGreenDeep
                                : AppTheme.warning,
                            size: 18,
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                VehicleLogCategory.label(log.category),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Text(
                              'KES ${VehicleViewModel.formatMoney(log.amount)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              details.join(' · '),
                              style: const TextStyle(fontSize: 12),
                            ),
                            if (log.notes.isNotEmpty)
                              Text(
                                log.notes,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.slateMuted,
                                ),
                              ),
                            const SizedBox(height: 2),
                            Row(
                              children: const [
                                Icon(
                                  Icons.sync,
                                  size: 12,
                                  color: AppTheme.forestGreen,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'Synced to Dashboard expenses',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.forestGreen,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) {
                            if (v == 'edit') {
                              onEdit(log);
                            } else if (v == 'delete') {
                              onDelete(log);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('Delete'),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _VehicleSavingsTab extends StatelessWidget {
  const _VehicleSavingsTab({
    required this.vm,
    required this.onDeposit,
    required this.onRecordExpense,
    required this.onEdit,
    required this.onDelete,
  });

  final VehicleViewModel vm;
  final VoidCallback onDeposit;
  final VoidCallback onRecordExpense;
  final ValueChanged<VehicleSavingsEntry> onEdit;
  final ValueChanged<VehicleSavingsEntry> onDelete;

  @override
  Widget build(BuildContext context) {
    final summary = vm.savingsSummary;
    final filter = vm.selectedSavingsFilter;
    final ledger = vm.savingsLedger;
    final balanceColor = summary.isNegative
        ? AppTheme.danger
        : AppTheme.forestGreenDeep;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.sageTint,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: AppTheme.forestGreen.withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            children: const [
              Icon(
                Icons.lock_outline,
                size: 18,
                color: AppTheme.forestGreenDeep,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Separate vehicle cash pot — money saved and spent here is tracked only in this tab and is NOT linked to main app accounts or Dashboard expenses.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.forestGreenDeep,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: summary.isNegative
                            ? AppTheme.danger.withValues(alpha: 0.12)
                            : AppTheme.sageTint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.savings_outlined,
                        color: balanceColor,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Available Savings Balance',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.slateMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'KES ${VehicleViewModel.formatMoney(summary.currentBalance)}',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: balanceColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (summary.isNegative)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.danger.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'OVERDRAWN',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.danger,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceSage,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Total Saved (In)',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.slateMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '+ KES ${VehicleViewModel.formatMoney(summary.totalSaved)}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.forestGreenDeep,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.warningSurface,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Used on Car (Out)',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.slateMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '- KES ${VehicleViewModel.formatMoney(summary.totalSpent)}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.warning,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '${vm.selectedMonth}: +KES ${VehicleViewModel.formatMoney(summary.monthSaved)} saved  ·  -KES ${VehicleViewModel.formatMoney(summary.monthSpent)} used  (All-time balance carries over)',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.slateMuted,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: onDeposit,
                        icon: const Icon(Icons.arrow_downward, size: 16),
                        label: const Text('Save Cash'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onRecordExpense,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.warning,
                          side: const BorderSide(color: AppTheme.warning),
                        ),
                        icon: const Icon(Icons.arrow_upward, size: 16),
                        label: const Text('Use / Expense'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (summary.expenseCategoryTotals.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            'Savings Spending Breakdown',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  for (final entry
                      in summary.expenseCategoryTotals.entries.toList()
                        ..sort((a, b) => b.value.compareTo(a.value))) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                VehicleSavingsCategory.label(entry.key),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                'KES ${VehicleViewModel.formatMoney(entry.value)}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: summary.totalSpent > 0
                                ? (entry.value / summary.totalSpent)
                                    .clamp(0.0, 1.0)
                                : 0,
                            minHeight: 6,
                            borderRadius: BorderRadius.circular(4),
                            backgroundColor: AppTheme.warningSurface,
                            color: AppTheme.warning,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            ChoiceChip(
              label: Text(
                'All (${summary.depositCount + summary.expenseCount})',
              ),
              selected: filter == 'all',
              onSelected: (_) => vm.setSelectedSavingsFilter('all'),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: Text('In (${summary.depositCount})'),
              selected: filter == VehicleSavingsType.deposit,
              onSelected: (_) =>
                  vm.setSelectedSavingsFilter(VehicleSavingsType.deposit),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: Text('Out (${summary.expenseCount})'),
              selected: filter == VehicleSavingsType.expense,
              onSelected: (_) =>
                  vm.setSelectedSavingsFilter(VehicleSavingsType.expense),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (ledger.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const Icon(
                    Icons.savings_outlined,
                    size: 36,
                    color: AppTheme.slateMuted,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    filter == 'all'
                        ? 'No vehicle savings recorded yet.'
                        : (filter == VehicleSavingsType.deposit
                            ? 'No cash saved yet.'
                            : 'No expenses paid from savings yet.'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppTheme.slateInk,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Add cash anytime (no schedule needed) and log garage or logistics expenses paid from this pot.',
                    style: TextStyle(fontSize: 12, color: AppTheme.slateMuted),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          )
        else
          for (final item in ledger) ...[
            Builder(
              builder: (_) {
                final entry = item.entry;
                final isDeposit = entry.isDeposit;
                final accent = isDeposit
                    ? AppTheme.forestGreenDeep
                    : AppTheme.warning;
                final bg = isDeposit
                    ? AppTheme.sageTint
                    : AppTheme.warningSurface;
                final details = <String>[
                  VehicleViewModel.formatDate(entry.date),
                  if (entry.vendorOrSource.isNotEmpty) entry.vendorOrSource,
                ];

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: bg,
                      child: Icon(
                        isDeposit
                            ? Icons.arrow_downward
                            : Icons.arrow_upward,
                        color: accent,
                        size: 18,
                      ),
                    ),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            VehicleSavingsCategory.label(entry.category),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        Text(
                          '${isDeposit ? '+' : '-'} KES ${VehicleViewModel.formatMoney(entry.amount)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          details.join(' · '),
                          style: const TextStyle(fontSize: 12),
                        ),
                        if (entry.notes.isNotEmpty)
                          Text(
                            entry.notes,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.slateMuted,
                            ),
                          ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 10,
                          runSpacing: 2,
                          children: [
                            Text(
                              'Bal: KES ${VehicleViewModel.formatMoney(item.runningBalance)}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: item.runningBalance < 0
                                    ? AppTheme.danger
                                    : AppTheme.slateInk,
                              ),
                            ),
                            const Text(
                              'Savings only · Not in main accounts',
                              style: TextStyle(
                                fontSize: 10,
                                color: AppTheme.slateMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) {
                        if (v == 'edit') {
                          onEdit(entry);
                        } else if (v == 'delete') {
                          onDelete(entry);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
      ],
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.label,
    required this.value,
    this.subtitle,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final String? subtitle;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.slateMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: color,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: const TextStyle(fontSize: 11, color: AppTheme.slateMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}
