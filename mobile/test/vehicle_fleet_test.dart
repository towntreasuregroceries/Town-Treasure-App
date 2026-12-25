import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:town_treasure_groceries/data/repositories/auth_repository.dart';
import 'package:town_treasure_groceries/data/repositories/staging_repository.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/features/dashboard/dashboard_view_model.dart';
import 'package:town_treasure_groceries/ui/features/vehicle/vehicle_fleet_screen.dart';
import 'package:town_treasure_groceries/ui/features/vehicle/vehicle_view_model.dart';

import 'test_fakes.dart';

void main() {
  Future<({
    VaultRepository vault,
    AuthRepository auth,
    StagingRepository staging,
  })> buildDeps() async {
    final storage = await createTestLocalStorage();
    final supabase = FakeSupabaseGateway();
    final crypto = CryptoService();
    final vault = VaultRepository(
      supabase: supabase,
      localStorage: storage,
      cryptoService: crypto,
      syncDebounceDuration: const Duration(milliseconds: 20),
    );
    final auth = AuthRepository(
      supabase: supabase,
      localStorage: storage,
      cryptoService: crypto,
      vaultRepository: vault,
    );
    final staging = StagingRepository(
      supabase: supabase,
      localStorage: storage,
      vaultRepository: vault,
    );
    return (vault: vault, auth: auth, staging: staging);
  }

  group('Vehicle domain models', () {
    test('DeliveryVehicle, VehicleLog, and GarageCheckSchedule round-trip JSON',
        () {
      const vehicle = DeliveryVehicle(
        id: 'veh-1',
        name: 'Delivery Car',
        plateNumber: 'KDA 123A',
        makeModel: 'Toyota Probox',
        year: 2019,
        fuelType: VehicleFuelType.petrol,
        currentOdometerKm: 85200,
        serviceIntervalKm: 5000,
        lastServiceDate: '2026-10-01',
        lastServiceOdometerKm: 81000,
        insuranceExpiryDate: '2027-01-10',
        inspectionExpiryDate: '2027-02-01',
        notes: 'Primary delivery vehicle',
      );
      final vRoundTrip = DeliveryVehicle.fromJson(vehicle.toJson());
      expect(vRoundTrip.id, 'veh-1');
      expect(vRoundTrip.displayTitle, 'Delivery Car (KDA 123A)');
      expect(vRoundTrip.nextServiceOdometerKm, 86000);
      expect(vRoundTrip.kmUntilNextService, 800);

      const log = VehicleLog(
        id: 'log-1',
        vehicleId: 'veh-1',
        date: '2026-12-25',
        category: VehicleLogCategory.fuel,
        amount: 3500,
        liters: 20,
        odometerKm: 85200,
        vendorOrGarage: 'Total Energies',
        expenseId: 'exp-1',
      );
      final lRoundTrip = VehicleLog.fromJson(log.toJson());
      expect(lRoundTrip.pricePerLiter, closeTo(175.0, 0.01));
      expect(lRoundTrip.expenseId, 'exp-1');
      expect(lRoundTrip.isFuel, isTrue);

      const sched = GarageCheckSchedule(
        id: 'sch-1',
        vehicleId: 'veh-1',
        title: '5,000 km Service',
        checkType: VehicleLogCategory.oilChange,
        scheduledDate: '2026-12-20',
        estimatedCost: 6500,
        garageName: 'AutoXpress',
      );
      final sRoundTrip = GarageCheckSchedule.fromJson(sched.toJson());
      expect(sRoundTrip.isScheduled, isTrue);
      expect(sRoundTrip.isOverdue(DateTime(2026, 12, 25)), isTrue);
      expect(sRoundTrip.daysUntilDue(DateTime(2026, 12, 25)), -5);
    });
  });

  group('VehicleViewModel & Dashboard expense integration', () {
    test('Daily fuel log syncs to vault expenses and Dashboard metrics',
        () async {
      final deps = await buildDeps();
      final fixedNow = DateTime(2026, 12, 25, 9, 0);
      final vehicleVm = VehicleViewModel(
        vault: deps.vault,
        clock: () => fixedNow,
      );
      final dashboardVm = DashboardViewModel(
        vaultRepository: deps.vault,
        authRepository: deps.auth,
        stagingRepository: deps.staging,
        clock: () => fixedNow,
      );

      // Seed one invoice in Dec 2026 so we can verify net profit drops by fuel spend.
      await deps.vault.setInvoices([
        const Invoice(
          id: 'inv-1',
          number: 'INV-001',
          date: '2026-12-24',
          restaurantId: 'r-1',
          restaurantName: 'Savanna Bistro',
          totalSell: 20000,
          totalBuy: 10000,
          profit: 10000,
          status: 'paid',
        ),
      ], sync: false);

      final vehicle = await vehicleVm.saveVehicle(
        name: 'Delivery Van',
        plateNumber: 'KDA 456B',
        makeModel: 'Toyota Probox',
        currentOdometerKm: 10000,
        insuranceExpiryDate: '2027-01-01', // 7 days away -> urgent alert
      );

      // Log baseline fill-up
      final log1 = await vehicleVm.addOrUpdateVehicleLog(
        vehicleId: vehicle.id,
        date: '2026-12-20',
        category: VehicleLogCategory.fuel,
        amount: 3600,
        liters: 20,
        odometerKm: 10000,
        vendorOrGarage: 'Shell',
      );

      // Log today's fuel fill-up (200 km driven on 16 L => 12.5 km/L)
      final log2 = await vehicleVm.addOrUpdateVehicleLog(
        vehicleId: vehicle.id,
        date: '2026-12-25',
        category: VehicleLogCategory.fuel,
        amount: 2880,
        liters: 16,
        odometerKm: 10200,
        vendorOrGarage: 'Total',
      );

      expect(deps.vault.expenses.length, 2);
      expect(
        deps.vault.expenses.every(
          (e) => e.type == 'expense' && e.refType == VehicleLog.expenseRefType,
        ),
        isTrue,
      );
      expect(vehicleVm.activeVehicle?.currentOdometerKm, 10200);
      expect(vehicleVm.monthSummary.todayFuelTotal, 2880);
      expect(vehicleVm.monthSummary.monthFuelTotal, 6480);
      expect(vehicleVm.monthSummary.monthFuelLiters, 36);
      expect(vehicleVm.monthSummary.estimatedKmPerLiter, closeTo(12.5, 0.01));
      expect(vehicleVm.dailyFuelSummaries.length, 2);
      expect(vehicleVm.activeAlerts.any((a) => a.title.contains('Insurance')),
          isTrue);

      // Verify Dashboard includes both vehicle expenses inside overall expenses!
      final m = dashboardVm.metrics;
      expect(m.thisMonthExpenses, 6480);
      expect(m.thisMonthVehicleExpenses, 6480);
      expect(m.thisMonthGrossProfit, 10000);
      expect(m.thisMonthProfit, 10000 - 6480);

      // Edit log2 in place -> should update existing expense, NOT duplicate.
      await vehicleVm.addOrUpdateVehicleLog(
        id: log2.id,
        vehicleId: vehicle.id,
        date: '2026-12-25',
        category: VehicleLogCategory.fuel,
        amount: 3000,
        liters: 16.5,
        odometerKm: 10200,
        vendorOrGarage: 'Total',
      );
      expect(deps.vault.expenses.length, 2);
      expect(dashboardVm.metrics.thisMonthExpenses, 6600);
      expect(dashboardVm.metrics.thisMonthVehicleExpenses, 6600);

      // Delete log1 -> should remove linked expense and update Dashboard.
      await vehicleVm.deleteVehicleLog(log1.id);
      expect(deps.vault.expenses.length, 1);
      expect(dashboardVm.metrics.thisMonthExpenses, 3000);
      expect(dashboardVm.metrics.thisMonthVehicleExpenses, 3000);

      vehicleVm.dispose();
      dashboardVm.dispose();
    });

    test(
        'Completing a scheduled garage check records actual cost in Dashboard expenses',
        () async {
      final deps = await buildDeps();
      final fixedNow = DateTime(2026, 12, 25, 10, 0);
      final vehicleVm = VehicleViewModel(
        vault: deps.vault,
        clock: () => fixedNow,
      );
      final dashboardVm = DashboardViewModel(
        vaultRepository: deps.vault,
        authRepository: deps.auth,
        stagingRepository: deps.staging,
        clock: () => fixedNow,
      );

      final vehicle = await vehicleVm.saveVehicle(
        name: 'Delivery Car',
        plateNumber: 'KDB 789C',
        currentOdometerKm: 15000,
      );

      final sched = await vehicleVm.saveGarageSchedule(
        vehicleId: vehicle.id,
        title: 'Oil & Brake Check',
        checkType: VehicleLogCategory.garageCheck,
        scheduledDate: '2026-12-22', // overdue by 3 days
        estimatedCost: 5000,
        garageName: 'AutoXpress',
      );

      expect(vehicleVm.upcomingSchedules.length, 1);
      expect(vehicleVm.monthSummary.overdueChecksCount, 1);
      expect(
        vehicleVm.activeAlerts.any((a) => a.title.contains('Overdue')),
        isTrue,
      );

      await vehicleVm.completeGarageSchedule(
        scheduleId: sched.id,
        actualCost: 5800,
        completedDate: '2026-12-25',
        odometerKm: 15250,
        notes: 'Replaced oil filter and front pads',
      );

      expect(vehicleVm.upcomingSchedules, isEmpty);
      expect(vehicleVm.completedSchedules.length, 1);
      expect(vehicleVm.completedSchedules.first.actualCost, 5800);
      expect(vehicleVm.activeVehicle?.lastServiceDate, '2026-12-25');
      expect(vehicleVm.activeVehicle?.lastServiceOdometerKm, 15250);
      expect(vehicleVm.activeVehicle?.currentOdometerKm, 15250);
      expect(vehicleVm.monthSummary.monthGarageTotal, 5800);
      expect(dashboardVm.metrics.thisMonthExpenses, 5800);
      expect(dashboardVm.metrics.thisMonthVehicleExpenses, 5800);

      vehicleVm.dispose();
      dashboardVm.dispose();
    });
  });

  group('VehicleFleetScreen widget', () {
    testWidgets('renders empty state and populated vehicle overview',
        (tester) async {
      final deps = await tester.runAsync(buildDeps);
      final fixedNow = DateTime(2026, 12, 25, 10, 0);
      final vehicleVm = VehicleViewModel(
        vault: deps!.vault,
        clock: () => fixedNow,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: VehicleFleetScreen(viewModel: vehicleVm),
        ),
      );
      await tester.pump();

      expect(find.text('Track Your Delivery Vehicle'), findsOneWidget);
      expect(find.text('Add Delivery Vehicle'), findsOneWidget);

      await tester.runAsync(() async {
        final v = await vehicleVm.saveVehicle(
          name: 'Delivery Van',
          plateNumber: 'KDC 111D',
          makeModel: 'Toyota Probox',
          currentOdometerKm: 42000,
        );
        await vehicleVm.addOrUpdateVehicleLog(
          vehicleId: v.id,
          date: '2026-12-25',
          category: VehicleLogCategory.fuel,
          amount: 2500,
          liters: 14,
        );
      });
      await tester.pumpAndSettle();

      expect(find.text('Delivery Van (KDC 111D)'), findsOneWidget);
      expect(find.text("Today's Fuel"), findsOneWidget);
      expect(find.text('KES 2,500.00'), findsWidgets);

      vehicleVm.dispose();
    });
  });
}
