import 'package:flutter/material.dart';

import 'data/services/cloudflare_backend_service.dart';
import 'data/services/ground_checklist_service.dart';
import 'data/services/local_storage_service.dart';
import 'data/services/supabase_service.dart';
import 'ui/core/theme/app_theme.dart';
import 'ui/features/clerk/clerk_phone_lock.dart';
import 'ui/features/worker/worker_portal_screen.dart';

/// Standalone Town Treasure Ground (Casual Workers) APK entrypoint
/// (`--flavor worker -t lib/main_worker.dart`).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await SupabaseService.initialize().timeout(const Duration(seconds: 6));
  } catch (_) {}

  final localStorageService = LocalStorageService();
  try {
    await localStorageService.init().timeout(const Duration(seconds: 5));
  } catch (_) {}

  final backend = CloudflareBackendService(authGateway: SupabaseService());
  final checklistService = GroundChecklistService(authGateway: backend);

  var initialLockEnabled = false;
  try {
    initialLockEnabled = await localStorageService
        .isBiometricEnabled()
        .timeout(const Duration(seconds: 2));
  } catch (_) {}

  runApp(
    TownTreasureWorkerApp(
      localStorageService: localStorageService,
      checklistService: checklistService,
      initialLocked: initialLockEnabled,
    ),
  );
}

class TownTreasureWorkerApp extends StatefulWidget {
  const TownTreasureWorkerApp({
    super.key,
    required this.localStorageService,
    required this.checklistService,
    this.initialLocked = false,
  });

  final LocalStorageService localStorageService;
  final GroundChecklistService checklistService;
  final bool initialLocked;

  @override
  State<TownTreasureWorkerApp> createState() => _TownTreasureWorkerAppState();
}

class _TownTreasureWorkerAppState extends State<TownTreasureWorkerApp> {
  late final ClerkPhoneLockController _phoneLock = ClerkPhoneLockController(
    localStorage: widget.localStorageService,
  );
  late bool _locked = widget.initialLocked;
  bool _promptedLock = false;

  @override
  void initState() {
    super.initState();
    _initLock();
  }

  Future<void> _initLock() async {
    await _phoneLock.initialize();
    if (_locked) {
      final ok = await _phoneLock.unlockWithPhoneLock();
      if (mounted && ok) setState(() => _locked = false);
    } else if (_phoneLock.shouldPromptSetup && !_promptedLock) {
      _promptedLock = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final enable = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Protect Ground App'),
            content: const Text(
              'Enable your phone screen lock (Fingerprint / PIN / Pattern) so only authorized workers can mark checklists.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Not Now'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Enable Lock'),
              ),
            ],
          ),
        );
        if (enable == true) {
          await _phoneLock.enableWithPhoneLock();
        } else {
          await _phoneLock.dismissSetupPrompt();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Town Treasure Ground',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      home: _locked
          ? Scaffold(
              body: Center(
                child: FilledButton.icon(
                  onPressed: () async {
                    final ok = await _phoneLock.unlockWithPhoneLock();
                    if (mounted && ok) setState(() => _locked = false);
                  },
                  icon: const Icon(Icons.lock_open),
                  label: const Text('Unlock Ground App'),
                ),
              ),
            )
          : WorkerPortalScreen(
              localStorage: widget.localStorageService,
              checklistService: widget.checklistService,
            ),
    );
  }
}
