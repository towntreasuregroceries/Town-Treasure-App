import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'data/repositories/auth_repository.dart';
import 'data/repositories/staging_repository.dart';
import 'data/repositories/vault_repository.dart';
import 'data/services/crypto_service.dart';
import 'data/services/duplicate_detector_service.dart';
import 'data/services/local_storage_service.dart';
import 'data/services/ocr_consensus_service.dart';
import 'data/services/remote_update_service.dart';
import 'data/services/cloudflare_backend_service.dart';
import 'data/services/supabase_service.dart';
import 'ui/core/app_lock_guard.dart';
import 'ui/core/theme/app_theme.dart';
import 'ui/features/clerk/clerk_phone_lock.dart';
import 'ui/features/clerk/clerk_portal_screen.dart';
import 'ui/features/clerk/clerk_view_model.dart';

/// Standalone Town Treasure Clerk Intake APK entrypoint (`--flavor clerk -t lib/main_clerk.dart`).
/// Boots directly into the token-gated Clerk Intake Portal with Camera/Gallery/PDF OCR,
/// compact produce row verification, duplicate checking, and 30-day / 7-day idle token enforcement.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 100
    ..maximumSizeBytes = 42 << 20;
  try {
    await SupabaseService.initialize().timeout(const Duration(seconds: 6));
  } catch (_) {}

  final cryptoService = CryptoService();
  final localStorageService = LocalStorageService();
  try {
    await localStorageService.init().timeout(const Duration(seconds: 5));
  } catch (_) {}

  final supabaseService = CloudflareBackendService(
    authGateway: SupabaseService(),
  );
  final vaultRepository = VaultRepository(
    cryptoService: cryptoService,
    localStorage: localStorageService,
    supabase: supabaseService,
  );
  try {
    await vaultRepository
        .loadFromLocalCache()
        .timeout(const Duration(seconds: 4));
  } catch (_) {}
  final stagingRepository = StagingRepository(
    supabase: supabaseService,
    localStorage: localStorageService,
    vaultRepository: vaultRepository,
  );
  Future<String?> readClerkInviteToken() =>
      localStorageService.getRaw(ClerkViewModel.keyClerkInviteToken);
  final ocrService = OcrConsensusService(
    authGateway: supabaseService,
    clerkInviteTokenProvider: readClerkInviteToken,
  );
  final duplicateDetectorService = DuplicateDetectorService(
    authGateway: supabaseService,
    clerkInviteTokenProvider: readClerkInviteToken,
  );
  final remoteUpdateService = RemoteUpdateService();

  final clerkViewModel = ClerkViewModel(
    stagingRepository: stagingRepository,
    vaultRepository: vaultRepository,
    supabase: supabaseService,
    localStorage: localStorageService,
    ocrService: ocrService,
    duplicateDetector: duplicateDetectorService,
    updateService: remoteUpdateService,
    updateManifestUrl: RemoteUpdateService.defaultClerkManifestUrl,
  );

  var initialLockEnabled = false;
  try {
    initialLockEnabled = await localStorageService
        .isBiometricEnabled()
        .timeout(const Duration(seconds: 2));
  } catch (_) {}

  runApp(
    TownTreasureClerkApp(
      localStorageService: localStorageService,
      supabaseService: supabaseService,
      vaultRepository: vaultRepository,
      stagingRepository: stagingRepository,
      ocrService: ocrService,
      duplicateDetectorService: duplicateDetectorService,
      remoteUpdateService: remoteUpdateService,
      clerkViewModel: clerkViewModel,
      initialLocked: initialLockEnabled,
    ),
  );
}

class TownTreasureClerkApp extends StatelessWidget {
  const TownTreasureClerkApp({
    super.key,
    required this.localStorageService,
    required this.supabaseService,
    required this.vaultRepository,
    required this.stagingRepository,
    required this.ocrService,
    required this.duplicateDetectorService,
    required this.remoteUpdateService,
    required this.clerkViewModel,
    this.biometricGateway,
    this.phoneLockController,
    this.appLockController,
    this.initialLocked = false,
    this.autoCheckStartupLock = true,
  });

  final LocalStorageService localStorageService;
  final SupabaseGateway supabaseService;
  final VaultRepository vaultRepository;
  final StagingRepository stagingRepository;
  final OcrConsensusService ocrService;
  final DuplicateDetectorService duplicateDetectorService;
  final RemoteUpdateService remoteUpdateService;
  final ClerkViewModel clerkViewModel;
  final BiometricGateway? biometricGateway;
  final ClerkPhoneLockController? phoneLockController;
  final AppLockController? appLockController;
  final bool initialLocked;
  final bool autoCheckStartupLock;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<LocalStorageService>.value(value: localStorageService),
        Provider<SupabaseGateway>.value(value: supabaseService),
        Provider<OcrConsensusService>.value(value: ocrService),
        Provider<DuplicateDetectorService>.value(value: duplicateDetectorService),
        Provider<RemoteUpdateService>.value(value: remoteUpdateService),
        ChangeNotifierProvider<VaultRepository>.value(value: vaultRepository),
        ChangeNotifierProvider<StagingRepository>.value(
          value: stagingRepository,
        ),
        ChangeNotifierProvider<ClerkViewModel>.value(value: clerkViewModel),
        if (appLockController != null)
          ChangeNotifierProvider<AppLockController>.value(
            value: appLockController!,
          )
        else
          ChangeNotifierProvider<AppLockController>(
            create: (_) => AppLockController(initialLocked: initialLocked),
          ),
        if (phoneLockController != null)
          ChangeNotifierProvider<ClerkPhoneLockController>.value(
            value: phoneLockController!,
          )
        else
          ChangeNotifierProvider<ClerkPhoneLockController>(
            create: (_) => ClerkPhoneLockController(
              localStorage: localStorageService,
              biometrics: biometricGateway,
            ),
          ),
      ],
      child: Consumer2<AppLockController, ClerkPhoneLockController>(
        builder: (_, lockCtrl, phoneLockCtrl, _) => MaterialApp(
          title: 'Town Treasure Clerk',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          builder: (ctx, child) {
            final appChild = child ?? const SizedBox.shrink();
            return Stack(
              children: [
                Offstage(
                  offstage: lockCtrl.isLocked,
                  child: appChild,
                ),
                if (lockCtrl.isLocked)
                  Positioned.fill(
                    child: HeroControllerScope.none(
                      child: Navigator(
                        key: ValueKey('clerk_lock_curtain_nav_${lockCtrl.lockEpoch}'),
                        onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) => ClerkLockScreen(
                            key: ValueKey('clerk_lock_screen_${lockCtrl.lockEpoch}'),
                            controller: phoneLockCtrl,
                            onUnlocked: () => lockCtrl.unlock(),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
          home: ClerkPhoneLockGate(
            autoCheckStartupLock: autoCheckStartupLock,
            child: ClerkPortalScreen(
              viewModel: clerkViewModel,
              allowOwnerQuickPair: false,
              standaloneClerkApp: true,
              updateService: remoteUpdateService,
              updateManifestUrl: RemoteUpdateService.defaultClerkManifestUrl,
            ),
          ),
        ),
      ),
    );
  }
}
