import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';
import 'package:town_treasure_groceries/data/services/instant_patch_service.dart';
import 'package:town_treasure_groceries/data/services/remote_update_service.dart';
import 'package:town_treasure_groceries/ui/features/dashboard/update_checker_sheet.dart';

class _FakeInstantPatchDriver implements InstantPatchDriver {
  _FakeInstantPatchDriver({
    required this.isAvailable,
    this.currentPatchNumber,
    this.status = UpdateStatus.upToDate,
    this.throwOnDownload = false,
  });

  @override
  final bool isAvailable;
  final int? currentPatchNumber;
  final UpdateStatus status;
  final bool throwOnDownload;

  int downloadCalls = 0;

  @override
  Future<int?> readCurrentPatchNumber() async => currentPatchNumber;

  @override
  Future<UpdateStatus> checkForUpdate() async => status;

  @override
  Future<void> downloadUpdate() async {
    downloadCalls++;
    if (throwOnDownload) {
      throw const UpdateException(
        message: 'offline',
        reason: UpdateFailureReason.downloadFailed,
      );
    }
  }
}

void main() {
  group('InstantPatchService', () {
    test('returns unavailable when driver is unavailable', () async {
      final driver = _FakeInstantPatchDriver(isAvailable: false);
      final service = InstantPatchService(driver: driver);

      final report = await service.checkAndApplySilentUpdate();
      expect(report.state, InstantPatchState.unavailable);
      expect(report.needsRestart, isFalse);
      expect(driver.downloadCalls, 0);
    });

    test('downloads silently when outdated and requests restart', () async {
      final driver = _FakeInstantPatchDriver(
        isAvailable: true,
        currentPatchNumber: 1,
        status: UpdateStatus.outdated,
      );
      final service = InstantPatchService(driver: driver);

      final report = await service.checkAndApplySilentUpdate();
      expect(driver.downloadCalls, 1);
      expect(report.state, InstantPatchState.restartRequired);
      expect(report.needsRestart, isTrue);
      expect(report.downloadedNow, isTrue);
      expect(report.currentPatchNumber, 1);
    });

    test('returns restartRequired without re-downloading when staged', () async {
      final driver = _FakeInstantPatchDriver(
        isAvailable: true,
        currentPatchNumber: 2,
        status: UpdateStatus.restartRequired,
      );
      final service = InstantPatchService(driver: driver);

      final report = await service.checkAndApplySilentUpdate();
      expect(driver.downloadCalls, 0);
      expect(report.state, InstantPatchState.restartRequired);
      expect(report.downloadedNow, isFalse);
      expect(report.currentPatchNumber, 2);
    });

    test('recovers gracefully when silent download fails offline', () async {
      final driver = _FakeInstantPatchDriver(
        isAvailable: true,
        currentPatchNumber: 3,
        status: UpdateStatus.outdated,
        throwOnDownload: true,
      );
      final service = InstantPatchService(driver: driver);

      final report = await service.checkAndApplySilentUpdate();
      expect(driver.downloadCalls, 1);
      expect(report.state, InstantPatchState.failed);
      expect(report.needsRestart, isFalse);
      expect(report.currentPatchNumber, 3);
    });
  });

  group('UpdateCheckerSheet instant patch integration', () {
    testWidgets('shows brand-native restart notice without mentioning Shorebird',
        (tester) async {
      final mockClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'version': '1.2.18',
            'buildNumber': 2032,
            'apkUrl':
                'https://github.com/towntreasuregroceries/Town-Treasure-App/releases/download/v1.2.18/TownTreasureGroceries.apk',
            'sha256': 'a' * 64,
            'releaseNotes': 'Latest Town Treasure release.',
            'mandatory': false,
          }),
          200,
        );
      });

      final remoteUpdate = RemoteUpdateService(
        httpClient: mockClient,
        versionProvider: () async => (version: '1.2.18', buildNumber: 2032),
        requireManifestSignature: false,
      );
      final instantService = InstantPatchService(
        driver: _FakeInstantPatchDriver(
          isAvailable: true,
          currentPatchNumber: 2,
          status: UpdateStatus.outdated,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateCheckerSheet(
              updateService: remoteUpdate,
              manifestUrl: RemoteUpdateService.defaultOwnerManifestUrl,
              instantPatchService: instantService,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('card_instant_update_ready')), findsOneWidget);
      expect(find.text('Instant Update Ready'), findsOneWidget);
      expect(find.textContaining('Quick Update #2'), findsOneWidget);
      expect(find.textContaining('Shorebird'), findsNothing);
      expect(find.byKey(const Key('input_update_manifest_url')), findsNothing);
      expect(find.text('Release Manifest URL'), findsNothing);
    });
  });
}
