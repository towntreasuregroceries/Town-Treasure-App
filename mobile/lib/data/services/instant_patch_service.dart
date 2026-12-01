import 'dart:io';

import 'package:shorebird_code_push/shorebird_code_push.dart';

/// High-level state of an in-app silent patch check.
enum InstantPatchState {
  /// This build does not carry the silent-patch engine (e.g., debug or unit test).
  unavailable,

  /// App is already running the latest silent patch for this release.
  upToDate,

  /// A silent patch has been downloaded and will activate on next app restart.
  restartRequired,

  /// Silent check or download failed (e.g., offline); safe to retry later.
  failed,
}

/// Snapshot returned after checking or downloading a silent in-app update.
class InstantPatchReport {
  const InstantPatchReport({
    required this.state,
    this.currentPatchNumber,
    this.downloadedNow = false,
  });

  final InstantPatchState state;
  final int? currentPatchNumber;
  final bool downloadedNow;

  bool get needsRestart => state == InstantPatchState.restartRequired;
}

/// Abstract adapter over the underlying code-push updater so tests can inject
/// deterministic fakes without invoking native FFI bindings.
abstract class InstantPatchDriver {
  bool get isAvailable;
  Future<int?> readCurrentPatchNumber();
  Future<UpdateStatus> checkForUpdate();
  Future<void> downloadUpdate();
}

class _ShorebirdPatchDriver implements InstantPatchDriver {
  _ShorebirdPatchDriver([ShorebirdUpdater? updater]) : _injected = updater;

  final ShorebirdUpdater? _injected;
  ShorebirdUpdater? _lazyUpdater;

  ShorebirdUpdater? get _updater {
    if (_injected != null) return _injected;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    return _lazyUpdater ??= ShorebirdUpdater();
  }

  @override
  bool get isAvailable {
    final updater = _updater;
    if (updater == null) return false;
    try {
      return updater.isAvailable;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<int?> readCurrentPatchNumber() async {
    final updater = _updater;
    if (updater == null || !isAvailable) return null;
    try {
      final patch = await updater.readCurrentPatch();
      return patch?.number;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<UpdateStatus> checkForUpdate() async {
    final updater = _updater;
    if (updater == null) return UpdateStatus.unavailable;
    return updater.checkForUpdate();
  }

  @override
  Future<void> downloadUpdate() async {
    final updater = _updater;
    if (updater == null) return;
    await updater.update();
  }
}

/// Manages silent in-app Dart/UI updates without invoking the Android Package
/// Installer. Complements `RemoteUpdateService`, which handles major native
/// APK releases signed with Ed25519.
class InstantPatchService {
  InstantPatchService({InstantPatchDriver? driver})
      : _driver = driver ?? _ShorebirdPatchDriver();

  final InstantPatchDriver _driver;

  bool get isAvailable => _driver.isAvailable;

  Future<int?> readCurrentPatchNumber() => _driver.readCurrentPatchNumber();

  /// Checks for a silent in-app update. If one is available, downloads it
  /// immediately in the background inside the app so it activates on next
  /// restart with zero Android installer prompts.
  Future<InstantPatchReport> checkAndApplySilentUpdate() async {
    if (!_driver.isAvailable) {
      return const InstantPatchReport(state: InstantPatchState.unavailable);
    }

    final currentPatch = await _driver.readCurrentPatchNumber();

    try {
      final status = await _driver.checkForUpdate();
      switch (status) {
        case UpdateStatus.unavailable:
          return InstantPatchReport(
            state: InstantPatchState.unavailable,
            currentPatchNumber: currentPatch,
          );
        case UpdateStatus.upToDate:
          return InstantPatchReport(
            state: InstantPatchState.upToDate,
            currentPatchNumber: currentPatch,
          );
        case UpdateStatus.restartRequired:
          return InstantPatchReport(
            state: InstantPatchState.restartRequired,
            currentPatchNumber: currentPatch,
          );
        case UpdateStatus.outdated:
          await _driver.downloadUpdate();
          return InstantPatchReport(
            state: InstantPatchState.restartRequired,
            currentPatchNumber: currentPatch,
            downloadedNow: true,
          );
      }
    } catch (_) {
      return InstantPatchReport(
        state: InstantPatchState.failed,
        currentPatchNumber: currentPatch,
      );
    }
  }
}
