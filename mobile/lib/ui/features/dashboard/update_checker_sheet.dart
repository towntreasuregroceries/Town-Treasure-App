import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../data/services/instant_patch_service.dart';
import '../../../data/services/remote_update_service.dart';
import '../../core/app_lock_guard.dart';
import '../../core/latest_update_notes.dart';
import '../../core/theme/app_theme.dart';
import '../../core/user_friendly_error.dart';

/// Modal bottom sheet using `RemoteUpdateService` (for major APK upgrades) and
/// `InstantPatchService` (for silent in-app updates without Android Installer).
class UpdateCheckerSheet extends StatefulWidget {
  const UpdateCheckerSheet({
    super.key,
    required this.updateService,
    required this.manifestUrl,
    this.instantPatchService,
  });

  final RemoteUpdateService updateService;
  final String manifestUrl;
  final InstantPatchService? instantPatchService;

  /// Opens the OTA updater bottom sheet with a standard modal presentation.
  static Future<void> show(
    BuildContext context, {
    required RemoteUpdateService updateService,
    required String manifestUrl,
    InstantPatchService? instantPatchService,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => UpdateCheckerSheet(
        updateService: updateService,
        manifestUrl: manifestUrl,
        instantPatchService: instantPatchService,
      ),
    );
  }

  @override
  State<UpdateCheckerSheet> createState() => _UpdateCheckerSheetState();
}

/// Shared in-app banner notifying Owner or Clerk users of a newer APK release.
class UpdateAvailableBanner extends StatelessWidget {
  const UpdateAvailableBanner({
    super.key,
    required this.version,
    required this.releaseNotes,
    required this.onOpenUpdater,
  });

  final String version;
  final String releaseNotes;
  final VoidCallback onOpenUpdater;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('banner_update_available'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.infoSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppTheme.info.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppTheme.info.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.system_update_outlined,
              color: AppTheme.info,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Update Available (v$version)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.slateInk,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  releaseNotes.isNotEmpty
                      ? releaseNotes
                      : 'A newer signed release is ready to install.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.slateMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonal(
            key: const Key('btn_open_update_banner'),
            onPressed: onOpenUpdater,
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.info,
              foregroundColor: Colors.white,
            ),
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }
}

class _UpdateCheckerSheetState extends State<UpdateCheckerSheet> {
  late final InstantPatchService _instantPatchService;

  bool _isChecking = false;
  bool _isDownloading = false;
  double? _downloadProgress;
  String? _errorMessage;
  String? _statusMessage;
  UpdateCheckResult? _checkResult;
  InstantPatchReport? _instantPatchReport;

  @override
  void initState() {
    super.initState();
    _instantPatchService = widget.instantPatchService ?? InstantPatchService();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.manifestUrl.trim().isNotEmpty) {
        _checkForUpdates();
      }
    });
  }

  Future<void> _checkForUpdates() async {
    final url = widget.manifestUrl.trim();
    if (url.isEmpty) {
      setState(() => _errorMessage = 'Update service is not configured.');
      return;
    }

    setState(() {
      _isChecking = true;
      _errorMessage = null;
      _statusMessage = null;
      _instantPatchReport = null;
    });

    try {
      final results = await Future.wait<Object?>([
        widget.updateService.checkForUpdate(url),
        _instantPatchService.checkAndApplySilentUpdate(),
      ]);
      final result = results[0]! as UpdateCheckResult;
      final patchReport = results[1]! as InstantPatchReport;
      if (!mounted) return;
      final patchSuffix = patchReport.currentPatchNumber != null
          ? ' • Quick Update #${patchReport.currentPatchNumber}'
          : '';
      setState(() {
        _checkResult = result;
        _instantPatchReport = patchReport;
        _isChecking = false;
        _statusMessage = result.updateAvailable
            ? 'Update v${result.manifest!.version} (build ${result.manifest!.buildNumber}) is available.'
            : 'You are on the latest version (v${result.currentVersion}, build ${result.currentBuildNumber}$patchSuffix).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isChecking = false;
        _errorMessage = UserFriendlyError.format(
          e,
          fallback: 'Could not check for updates right now. Please try again later.',
        );
      });
    }
  }

  Future<void> _downloadAndInstall() async {
    final manifest = _checkResult?.manifest;
    if (manifest == null) return;

    setState(() {
      _isDownloading = true;
      _downloadProgress = 0;
      _errorMessage = null;
      _statusMessage = 'Downloading & verifying Town Treasure update...';
    });

    try {
      final opened = await AppLockGuard.runWithoutRelock(
        () => widget.updateService.downloadVerifyAndInstall(
          manifest,
          onProgress: (received, total) {
            if (!mounted) return;
            setState(() {
              _downloadProgress = total > 0 ? received / total : null;
            });
          },
        ),
      );
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloadProgress = 1;
        _statusMessage = opened
            ? 'Installer opened after safety verification.'
            : 'Update verified, but the Android installer could not be launched.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _downloadProgress = null;
        _errorMessage = UserFriendlyError.format(
          e,
          fallback: 'Could not download or install the update. Please try again.',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final manifest = _checkResult?.manifest;
    final updateAvailable = _checkResult?.updateAvailable ?? false;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 16,
          bottom: 20 +
              math.max(
                MediaQuery.viewInsetsOf(context).bottom,
                math.max(
                  MediaQuery.viewPaddingOf(context).bottom,
                  MediaQuery.paddingOf(context).bottom,
                ),
              ),
        ),
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.system_update_outlined,
                  color: AppTheme.forestGreen,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'App Updates',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.slateDark,
                        ),
                  ),
                ),
                IconButton(
                  onPressed:
                      _isDownloading ? null : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_isChecking)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                    SizedBox(width: 12),
                    Text('Checking release manifest...'),
                  ],
                ),
              ),
            if (_statusMessage != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: updateAvailable
                      ? AppTheme.infoSurface
                      : AppTheme.successSurface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      updateAvailable
                          ? Icons.new_releases_outlined
                          : Icons.check_circle_outline,
                      color: updateAvailable
                          ? AppTheme.info
                          : AppTheme.forestGreen,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _statusMessage!,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: updateAvailable
                              ? AppTheme.info
                              : AppTheme.forestGreenDeep,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_instantPatchReport?.needsRestart == true) ...[
              const SizedBox(height: 10),
              Container(
                key: const Key('card_instant_update_ready'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.successSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppTheme.forestGreen.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.auto_awesome_outlined,
                      color: AppTheme.forestGreen,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Instant Update Ready',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              color: AppTheme.forestGreenDeep,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _instantPatchReport!.downloadedNow
                                ? 'New Town Treasure improvements were downloaded automatically. Close and reopen the app to apply them — no installer needed.'
                                : 'An update is ready to apply. Close and reopen Town Treasure to activate it.',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.slateMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (manifest != null && manifest.releaseNotes.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceSage,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Release Notes',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                        color: AppTheme.slateInk,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      manifest.releaseNotes,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.slateMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Container(
              key: const Key('card_installed_whats_new'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceSage,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppTheme.forestGreen.withValues(alpha: 0.28),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.verified_outlined,
                        size: 16,
                        color: AppTheme.forestGreen,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _instantPatchReport?.currentPatchNumber != null
                              ? 'Installed · v1.2.19 · Update #${_instantPatchReport!.currentPatchNumber}'
                              : 'Installed · ${LatestUpdateNotes.versionLabel}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                            color: AppTheme.forestGreenDeep,
                          ),
                        ),
                      ),
                      const Text(
                        LatestUpdateNotes.releaseDate,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.slateMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'What\'s New in This Update:',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      color: AppTheme.slateInk,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ...LatestUpdateNotes.highlights.map(
                    (line) => Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '• ',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.forestGreen,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              line,
                              style: const TextStyle(
                                fontSize: 11.8,
                                height: 1.3,
                                color: AppTheme.slateMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_isDownloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _downloadProgress),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.dangerSurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _errorMessage!,
                  style: const TextStyle(
                    color: AppTheme.danger,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('btn_check_update_now'),
                    onPressed:
                        _isChecking || _isDownloading ? null : _checkForUpdates,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Check Now'),
                  ),
                ),
                if (updateAvailable && manifest != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('btn_install_update'),
                      onPressed: _isDownloading ? null : _downloadAndInstall,
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('Install Update'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }
}
