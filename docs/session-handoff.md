# Town Treasure App — Session Handoff (for Desktop Antigravity)

Last updated: 2026-12-25 (Africa/Nairobi)

## Current Repository State
- **Branch:** `main`
- **Previous remote commit:** `1a759d6` (`docs: add test file for sync verification`)
- **Active app:** Flutter mobile app in `mobile/` (Owner, Clerk, and Ground Worker flavors) + Cloudflare Workers in `workers/`
- **Legacy web app:** Root HTML/JS files are sunsetted (`web-sunset.js`) — do not add new features there.

## What Was Just Added (Delivery Vehicle / Fleet Panel)
Built a complete **Delivery Vehicle** panel for tracking the newly acquired delivery car, integrated with the encrypted vault sync and overall Dashboard expenses:

1. **Domain Models** — `mobile/lib/domain/models/vehicle.dart` (exported via `mobile/lib/domain/models/models.dart`):
   - `DeliveryVehicle`: name, plate number, make/model, year, fuel type, current odometer (km), service interval (km/days), last service date & odometer, insurance expiry, NTSA/inspection expiry, notes, soft-delete tombstone (`deletedAt`).
   - `VehicleLog`: daily fuel fill-ups, garage checks, repairs & parts, oil & filters, tires & alignment, insurance & cover, inspection/NTSA, car wash & cleaning, parking/tolls/permits, other vehicle costs. Includes optional `liters`, `pricePerLiter` helper, `odometerKm`, `vendorOrGarage`, `notes`, and `expenseId`.
   - `GarageCheckSchedule`: scheduled garage checks with `scheduledDate`, `dueOdometerKm`, `estimatedCost`, `actualCost`, `garageName`, `status` (`scheduled`, `completed`, `cancelled`), `completedDate`, `linkedLogId`, and overdue/due-soon helpers.
   - `VehicleLogCategory` & `VehicleFuelType` constants and display labels.

2. **Encrypted Vault Storage & Multi-Device Sync**:
   - `mobile/lib/domain/models/vault_settings.dart`: Added keys `deliveryVehicles`, `vehicleLogs`, `garageSchedules`, tombstone-aware getters, and `with*` updaters (same pattern as `companyLoans`).
   - `mobile/lib/data/repositories/vault_repository.dart`: Added `saveDeliveryVehicle` / `deleteDeliveryVehicleRecord`, `saveVehicleLog` / `deleteVehicleLogRecord`, `saveGarageSchedule` / `deleteGarageScheduleRecord`, plus timestamp-based merge logic in `mergeSettings` so offline multi-device sync preserves latest edits and tombstones.

3. **ViewModel & Automatic Dashboard Expense Sync** — `mobile/lib/ui/features/vehicle/vehicle_view_model.dart`:
   - Daily fuel spend aggregation (`dailyFuelSummaries`), today's fuel total, month fuel total & liters, average KES/L, and fuel efficiency estimate (`estimatedKmPerLiter` when ≥2 odometer-tagged fuel entries exist).
   - Active alerts for overdue/due-soon (≤7 days) garage checks, service km intervals, and insurance/NTSA expiry (≤30 days).
   - **Zero double-counting expense integration:** Every paid `VehicleLog` (including completing a scheduled garage check with actual cost) creates/updates a linked `Expense(type: 'expense', category: 'transport', refType: 'vehicle_log', refId: log.id)` inside `_vault.expenses`. Deleting a `VehicleLog` deletes its linked `Expense`.

4. **UI Panel** — `mobile/lib/ui/features/vehicle/vehicle_fleet_screen.dart`:
   - Empty onboarding view when no vehicle is added yet.
   - Vehicle header card (plate, make/model, odometer, expiry alerts, multi-vehicle switcher, edit button).
   - 3 tabs:
     - **Fuel & Overview**: KPI cards (Today's Fuel, Month Fuel, Garage & Checks, Total Car Cost with % of overall monthly expenses), avg KES/L & km/L card, quick actions, daily fuel breakdown, and monthly category breakdown bars.
     - **Garage Checks**: Urgent/upcoming alerts, scheduled checks with one-tap **Mark Done & Log Cost**, edit/cancel/delete, and completed/cancelled history.
     - **All Expenses**: Category filter chips and complete ledger with edit/delete and "Synced to Dashboard expenses" indicator.

5. **Navigation & Dashboard Metrics**:
   - `mobile/lib/ui/core/app_shell.dart`: Added **Delivery Vehicle** tile (`key: Key('more_delivery_vehicle')`) under **More → Operations & Catalog**.
   - `mobile/lib/ui/features/dashboard/dashboard_view_model.dart`: Added `thisMonthVehicleExpenses` to `DashboardMetrics` (subset of `thisMonthExpenses` where `refType == 'vehicle_log'`). Overall `thisMonthExpenses` and `netProfit` automatically include all vehicle costs.

6. **Tests**:
   - `mobile/test/vehicle_fleet_test.dart`: Unit & widget tests covering JSON round-trips, daily fuel sync into Dashboard metrics, edit-in-place without duplicates, delete cascade to linked expenses, completing overdue garage checks, and `VehicleFleetScreen` rendering.

## Suggested Next Steps for Next Session
1. Review & test `VehicleFleetScreen` on a real device/emulator.
2. Optionally add a dedicated "Car Cost" quick shortcut or subtitle breakdown directly on `dashboard_screen.dart` if desired (currently included inside the overall `Expenses` total on Dashboard).
3. Run `flutter test` across the full suite if making further changes.
4. When ready to ship to Owner phones, trigger a Shorebird OTA patch or release build via `.github/workflows/ci.yml` (`workflow_dispatch` → `shorebird-owner`) or from Desktop Antigravity.
5. Check whether `docs/test.md` (created earlier for offline sync testing) should be removed once sync testing is finished.
