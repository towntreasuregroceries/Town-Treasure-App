import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/auth_repository.dart';
import '../../../data/services/local_storage_service.dart';
import '../../core/app_lock_guard.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_glyph.dart';

/// Manages device phone screen lock (Fingerprint / Face / PIN / Pattern) for
/// the standalone Town Treasure Clerk APK, mirroring the Owner app's screen lock.
class ClerkPhoneLockController extends ChangeNotifier {
  ClerkPhoneLockController({
    required LocalStorageService localStorage,
    BiometricGateway? biometrics,
  })  : _storage = localStorage,
        _biometrics = biometrics ?? DeviceBiometricGateway();

  static const String keyClerkLockPromptStatus = 'ttg_clerk_lock_prompt_status';

  final LocalStorageService _storage;
  final BiometricGateway _biometrics;

  bool _isInitialized = false;
  bool _isEnabled = false;
  bool _canUseDeviceLock = false;
  bool _isBusy = false;
  String _promptStatus = '';
  String? _errorMessage;

  bool get isInitialized => _isInitialized;
  bool get isEnabled => _isEnabled;
  bool get canUseDeviceLock => _canUseDeviceLock;
  bool get isBusy => _isBusy;
  String get promptStatus => _promptStatus;
  String? get errorMessage => _errorMessage;

  /// True when the Clerk hasn't enabled Phone Lock or explicitly skipped it.
  bool get shouldPromptSetup =>
      _isInitialized && !_isEnabled && _promptStatus != 'skipped';

  Future<bool> _refreshDeviceLockSupport() async {
    try {
      final supported = await _biometrics.isDeviceSupported();
      final canCheck = await _biometrics.canCheckBiometrics();
      _canUseDeviceLock = supported || canCheck;
    } catch (_) {
      _canUseDeviceLock = false;
    }
    return _canUseDeviceLock;
  }

  Future<void> initialize() async {
    try {
      _isEnabled = await _storage.isBiometricEnabled();
    } catch (_) {
      _isEnabled = false;
    }
    try {
      _promptStatus = (await _storage.getRaw(keyClerkLockPromptStatus)) ?? '';
    } catch (_) {
      _promptStatus = '';
    }
    await _refreshDeviceLockSupport();
    _isInitialized = true;
    notifyListeners();
  }

  Future<bool> enableWithPhoneLock() async {
    if (_isBusy) return false;
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final available = await _refreshDeviceLockSupport();
      if (!available) {
        _errorMessage =
            'No phone screen lock (PIN, pattern, or fingerprint) is configured on this device yet. Enable a lock in Android Settings first.';
        return false;
      }

      final verified = await AppLockGuard.runWithoutRelock(
        () => _biometrics.authenticate(
          localizedReason: 'Enable Town Treasure Clerk security phone lock',
        ),
      );
      if (!verified) {
        _errorMessage = 'Screen lock verification was cancelled.';
        return false;
      }

      await _storage.setBiometricEnabled(true);
      await _storage.setRaw(keyClerkLockPromptStatus, 'enabled');
      _isEnabled = true;
      _promptStatus = 'enabled';
      _errorMessage = null;
      return true;
    } catch (_) {
      _errorMessage = 'Could not verify device screen lock. Please try again.';
      return false;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> disablePhoneLock() async {
    if (_isBusy) return;
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _storage.setBiometricEnabled(false);
      await _storage.setRaw(keyClerkLockPromptStatus, 'skipped');
      _isEnabled = false;
      _promptStatus = 'skipped';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> dismissSetupPrompt() async {
    _promptStatus = 'skipped';
    _errorMessage = null;
    try {
      await _storage.setRaw(keyClerkLockPromptStatus, 'skipped');
    } catch (_) {}
    notifyListeners();
  }

  Future<bool> unlockWithPhoneLock() async {
    if (_isBusy) return false;
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final ok = await AppLockGuard.runWithoutRelock(
        () => _biometrics.authenticate(
          localizedReason: 'Unlock Town Treasure Clerk',
        ),
      );
      if (!ok) {
        _errorMessage = 'Unlock cancelled. Verify your phone lock to continue.';
        return false;
      }
      _errorMessage = null;
      return true;
    } catch (_) {
      _errorMessage = 'Phone lock verification failed. Try again.';
      return false;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }
}

/// Branded lock-curtain screen rendered above Clerk routes when Phone Lock
/// engages on cold start or resume from background. Uses only bundled Clerk
/// icons & pure vector [AppGlyph]s so no icon ever renders as a missing glyph.
class ClerkLockScreen extends StatelessWidget {
  const ClerkLockScreen({
    super.key,
    required this.controller,
    required this.onUnlocked,
  });

  final ClerkPhoneLockController controller;
  final VoidCallback onUnlocked;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.surfaceSage,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                  child: ListenableBuilder(
                    listenable: controller,
                    builder: (_, _) => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Image.asset(
                            'assets/logo.png',
                            height: 60,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.storefront_outlined,
                              size: 48,
                              color: AppTheme.forestGreen,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Center(
                          child: Container(
                            width: 64,
                            height: 64,
                            decoration: const BoxDecoration(
                              color: AppTheme.successSurface,
                              shape: BoxShape.circle,
                            ),
                            child: const Center(
                              child: AppGlyph(
                                AppGlyphKind.fingerprint,
                                size: 34,
                                color: AppTheme.forestGreen,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Town Treasure Clerk Locked',
                          textAlign: TextAlign.center,
                          style:
                              Theme.of(context).textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.slateDark,
                                  ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Use your phone screen lock or biometrics to open the Clerk app.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: AppTheme.slateMuted,
                          ),
                        ),
                        if (controller.errorMessage != null) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.dangerSurface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppTheme.danger.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              controller.errorMessage!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: AppTheme.danger,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          key: const Key('btn_clerk_quick_unlock'),
                          onPressed: controller.isBusy
                              ? null
                              : () async {
                                  final ok =
                                      await controller.unlockWithPhoneLock();
                                  if (ok) {
                                    onUnlocked();
                                  }
                                },
                          icon: controller.isBusy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const AppGlyph(
                                  AppGlyphKind.fingerprint,
                                  size: 18,
                                  color: Colors.white,
                                ),
                          label: const Text('Unlock with Phone Lock'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive setup prompt shown when the Clerk hasn't enabled Security Phone
/// Lock yet, matching the Owner app's screen-lock onboarding prompt.
Future<bool> showClerkPhoneLockSetupDialog(
  BuildContext context, {
  required ClerkPhoneLockController controller,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => AlertDialog(
      key: const Key('dialog_clerk_setup_phone_lock'),
      icon: Center(
        child: Container(
          width: 56,
          height: 56,
          decoration: const BoxDecoration(
            color: AppTheme.successSurface,
            shape: BoxShape.circle,
          ),
          child: const Center(
            child: AppGlyph(
              AppGlyphKind.fingerprint,
              size: 30,
              color: AppTheme.forestGreen,
            ),
          ),
        ),
      ),
      title: const Text(
        'Set Up Security Phone Lock',
        textAlign: TextAlign.center,
      ),
      content: ListenableBuilder(
        listenable: controller,
        builder: (_, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Protect dispatch dockets, customer stamps, and documents with your phone fingerprint, face unlock, PIN, or pattern.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: AppTheme.slateMuted),
            ),
            if (controller.errorMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.warningSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.warning),
                ),
                child: Text(
                  controller.errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.slateInk,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('btn_clerk_skip_phone_lock'),
          onPressed: controller.isBusy
              ? null
              : () async {
                  await controller.dismissSetupPrompt();
                  if (ctx.mounted) Navigator.of(ctx).pop(false);
                },
          child: const Text('Not Now'),
        ),
        ListenableBuilder(
          listenable: controller,
          builder: (_, _) => FilledButton.icon(
            key: const Key('btn_clerk_setup_phone_lock'),
            onPressed: controller.isBusy
                ? null
                : () async {
                    final ok = await controller.enableWithPhoneLock();
                    if (ok && ctx.mounted) {
                      Navigator.of(ctx).pop(true);
                    }
                  },
            icon: controller.isBusy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const AppGlyph(
                    AppGlyphKind.fingerprint,
                    size: 16,
                    color: Colors.white,
                  ),
            label: const Text('Set Up Phone Lock'),
          ),
        ),
      ],
    ),
  );
  return result == true;
}

/// Lifecycle observer for `TownTreasureClerkApp` that locks the Clerk Portal
/// whenever the app goes to background (while ignoring intentional camera/file
/// picker handoffs via [AppLockGuard]).
class ClerkPhoneLockGate extends StatefulWidget {
  const ClerkPhoneLockGate({
    super.key,
    required this.child,
    this.autoCheckStartupLock = true,
  });

  final Widget child;
  final bool autoCheckStartupLock;

  @override
  State<ClerkPhoneLockGate> createState() => _ClerkPhoneLockGateState();
}

class _ClerkPhoneLockGateState extends State<ClerkPhoneLockGate>
    with WidgetsBindingObserver {
  bool _ready = false;
  bool _lockedInBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoCheckStartupLock) {
      unawaited(_initializeLock());
    } else {
      _ready = true;
    }
  }

  Future<void> _initializeLock() async {
    final phoneLockCtrl = context.read<ClerkPhoneLockController>();
    final appLockCtrl = context.read<AppLockController>();
    await phoneLockCtrl.initialize();
    if (!mounted) return;
    if (phoneLockCtrl.isEnabled) {
      appLockCtrl.lock();
    }
    setState(() => _ready = true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _engageLockOnBackground();
    } else if (state == AppLifecycleState.resumed) {
      AppLockGuard.notifyAppResumed();
      if (_lockedInBackground) {
        _lockedInBackground = false;
        context.read<AppLockController>().bumpLockEpoch();
      }
    }
  }

  void _engageLockOnBackground() {
    if (AppLockGuard.isSuppressed) return;
    final phoneLockCtrl = context.read<ClerkPhoneLockController>();
    if (!phoneLockCtrl.isEnabled) return;
    _lockedInBackground = true;
    context.read<AppLockController>().lock();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(
        backgroundColor: AppTheme.surfaceSage,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return widget.child;
  }
}
