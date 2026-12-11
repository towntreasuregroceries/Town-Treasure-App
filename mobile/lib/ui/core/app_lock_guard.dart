import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Holds background screen-lock state above `MaterialApp`'s `Navigator` so
/// locking hides all screens, sheets, and dialogs behind an opaque lock curtain
/// WITHOUT popping routes or destroying half-filled forms (100% continuation).
class AppLockController extends ChangeNotifier {
  AppLockController({bool initialLocked = false}) : _isLocked = initialLocked;

  bool _isLocked;
  int _lockEpoch = 0;

  bool get isLocked => _isLocked;
  int get lockEpoch => _lockEpoch;

  void lock() {
    _isLocked = true;
    _lockEpoch++;
    notifyListeners();
  }

  void unlock() {
    if (!_isLocked) return;
    _isLocked = false;
    notifyListeners();
  }

  void bumpLockEpoch() {
    if (!_isLocked) return;
    _lockEpoch++;
    notifyListeners();
  }
}

/// Coordinates temporary suppression of background screen-lock when the app
/// intentionally hands off control to an Android system activity (camera,
/// gallery picker, document scanner, share sheet, print dialog,
/// WhatsApp/browser intent, or in-app biometric confirmation).
///
/// Also trims dormant decoded bitmaps from Flutter's image cache before opening
/// heavy camera/scanner activities so Android has maximum RAM headroom and
/// avoids low-memory process kills, and includes a brief post-return handoff
/// window cleared automatically once the host Activity finishes resuming.
class AppLockGuard {
  AppLockGuard._();

  static int _suppressDepth = 0;
  static bool _awaitingResumeAfterExternal = false;
  static DateTime? _handoffExpiresAt;

  static bool get isSuppressed {
    if (_suppressDepth > 0) return true;
    if (_awaitingResumeAfterExternal) {
      final exp = _handoffExpiresAt;
      if (exp != null && DateTime.now().isBefore(exp)) {
        return true;
      }
      _awaitingResumeAfterExternal = false;
      _handoffExpiresAt = null;
    }
    return false;
  }

  /// Called by `AuthGate` / `ClerkPhoneLockGate` when `AppLifecycleState.resumed`
  /// arrives so normal background locking re-arms immediately after returning
  /// from an external camera/picker activity.
  static void notifyAppResumed() {
    if (_suppressDepth == 0) {
      _awaitingResumeAfterExternal = false;
      _handoffExpiresAt = null;
    }
  }

  static Future<T> runWithoutRelock<T>(Future<T> Function() action) async {
    _suppressDepth++;
    _awaitingResumeAfterExternal = false;
    _handoffExpiresAt = null;
    try {
      // Free dormant decoded images before handing control to the Android
      // Camera / Scanner HAL to reduce OOM risk on 4-6 GB Android devices.
      PaintingBinding.instance.imageCache.clear();
    } catch (_) {}
    try {
      return await action();
    } finally {
      if (_suppressDepth > 0) {
        _suppressDepth--;
      }
      if (_suppressDepth == 0) {
        _awaitingResumeAfterExternal = true;
        _handoffExpiresAt = DateTime.now().add(const Duration(seconds: 4));
      }
    }
  }
}
