import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart' as ed;
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Parsed remote release manifest for self-hosted APK updates.
class AppUpdateManifest {
  const AppUpdateManifest({
    required this.version,
    required this.buildNumber,
    required this.apkUrl,
    required this.sha256,
    this.releaseNotes = '',
    this.mandatory = false,
    this.manifestSignature = '',
  });

  final String version;
  final int buildNumber;
  final String apkUrl;
  final String sha256;
  final String releaseNotes;
  final bool mandatory;
  final String manifestSignature;

  /// Canonical message string signed with Ed25519 during release publishing.
  String get canonicalSigningPayload =>
      'v1|$version|$buildNumber|$apkUrl|${sha256.trim().toLowerCase()}|$mandatory';

  factory AppUpdateManifest.fromJson(Map<String, dynamic> json) {
    final version = (json['version'] ?? '').toString().trim();
    final buildRaw = json['buildNumber'] ?? json['versionCode'] ?? 0;
    final buildNumber = buildRaw is num
        ? buildRaw.toInt()
        : int.tryParse(buildRaw.toString()) ?? 0;
    final apkUrl = (json['apkUrl'] ?? '').toString().trim();
    final sha256 = (json['sha256'] ?? '').toString().trim().toLowerCase();

    if (version.isEmpty || buildNumber <= 0 || apkUrl.isEmpty || sha256.length != 64) {
      throw const ApkVerificationException(
        'Invalid update manifest: missing version, buildNumber, apkUrl, or valid SHA-256.',
      );
    }

    return AppUpdateManifest(
      version: version,
      buildNumber: buildNumber,
      apkUrl: apkUrl,
      sha256: sha256,
      releaseNotes: (json['releaseNotes'] ?? '').toString(),
      mandatory: json['mandatory'] == true,
      manifestSignature: (json['manifestSignature'] ?? '').toString().trim(),
    );
  }
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.updateAvailable,
    required this.currentVersion,
    required this.currentBuildNumber,
    this.manifest,
  });

  final bool updateAvailable;
  final String currentVersion;
  final int currentBuildNumber;
  final AppUpdateManifest? manifest;
}

class ApkVerificationException implements Exception {
  const ApkVerificationException(this.message);
  final String message;

  @override
  String toString() => 'ApkVerificationException: $message';
}

typedef PackageVersionProvider = Future<({String version, int buildNumber})> Function();
typedef TempDirProvider = Future<Directory> Function();
typedef ApkFileOpener = Future<bool> Function(String filePath);

/// Checks a remote JSON manifest, validates HTTPS + trusted GitHub release host,
/// downloads the APK, verifies its SHA-256 digest, and hands off installation
/// to Android via `open_filex` + FileProvider.
class RemoteUpdateService {
  static const String defaultOwnerManifestUrl =
      'https://towntreasuregroceries.github.io/Town-Treasure-App/app-update.json';
  static const String defaultClerkManifestUrl =
      'https://towntreasuregroceries.github.io/Town-Treasure-App/clerk-update.json';

  static const Set<String> defaultAllowedApkHosts = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'towntreasuregroceries.github.io',
  };

  static const String _expectedGitHubRepoPrefix =
      '/towntreasuregroceries/town-treasure-app/';

  /// Pinned Town Treasure Ed25519 OTA manifest verification public key (32 bytes, base64).
  static const String defaultManifestPublicKeyBase64 =
      'alBfXjrsAw2iggYSaqYIH1ew2pbnScWzCMtp4DZASKE=';

  static const int maxRedirects = 5;

  RemoteUpdateService({
    http.Client? httpClient,
    PackageVersionProvider? versionProvider,
    TempDirProvider? tempDirProvider,
    ApkFileOpener? apkOpener,
    Set<String>? allowedApkHosts,
    String? manifestPublicKeyBase64,
    bool? requireManifestSignature,
  })  : _httpClient = httpClient ?? http.Client(),
        _versionProvider = versionProvider ?? _defaultVersionProvider,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
        _apkOpener = apkOpener ?? _defaultApkOpener,
        _allowedApkHosts = (allowedApkHosts ?? defaultAllowedApkHosts)
            .map((h) => h.trim().toLowerCase())
            .where((h) => h.isNotEmpty)
            .toSet(),
        _manifestPublicKeyBase64 =
            manifestPublicKeyBase64 ?? defaultManifestPublicKeyBase64,
        _requireManifestSignature = requireManifestSignature ??
            !Platform.environment.containsKey('FLUTTER_TEST');

  final http.Client _httpClient;
  final PackageVersionProvider _versionProvider;
  final TempDirProvider _tempDirProvider;
  final ApkFileOpener _apkOpener;
  final Set<String> _allowedApkHosts;
  final String _manifestPublicKeyBase64;
  final bool _requireManifestSignature;

  /// Verifies the detached Ed25519 signature over `manifest.canonicalSigningPayload`.
  static Future<bool> verifyManifestSignature(
    AppUpdateManifest manifest, {
    String publicKeyBase64 = defaultManifestPublicKeyBase64,
  }) async {
    final sigB64 = manifest.manifestSignature.trim();
    if (sigB64.isEmpty) return false;
    try {
      final pubBytes = base64Decode(publicKeyBase64.trim());
      final sigBytes = base64Decode(sigB64);
      if (pubBytes.length != 32 || sigBytes.length != 64) return false;
      final algorithm = ed.Ed25519();
      final publicKey = ed.SimplePublicKey(
        pubBytes,
        type: ed.KeyPairType.ed25519,
      );
      return await algorithm.verify(
        utf8.encode(manifest.canonicalSigningPayload),
        signature: ed.Signature(sigBytes, publicKey: publicKey),
      );
    } catch (_) {
      return false;
    }
  }

  static Future<({String version, int buildNumber})> _defaultVersionProvider() async {
    final info = await PackageInfo.fromPlatform();
    return (
      version: info.version,
      buildNumber: int.tryParse(info.buildNumber) ?? 0,
    );
  }

  static Future<bool> _defaultApkOpener(String filePath) async {
    final result = await OpenFilex.open(
      filePath,
      type: 'application/vnd.android.package-archive',
    );
    return result.type == ResultType.done;
  }

  /// Validates that an OTA URL uses `https://` and points strictly to an
  /// allowlisted Town Treasure GitHub release host.
  static Uri validateTrustedHttpsUrl(
    String rawUrl, {
    Set<String> allowedHosts = defaultAllowedApkHosts,
    bool enforceRepoPathOnGitHub = true,
  }) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
      throw const ApkVerificationException(
        'Untrusted update URL: HTTPS is required.',
      );
    }
    final host = uri.host.toLowerCase();
    if (!allowedHosts.contains(host)) {
      throw ApkVerificationException(
        'Untrusted update host "$host": updates are restricted to official Town Treasure GitHub releases.',
      );
    }
    if (enforceRepoPathOnGitHub &&
        host == 'github.com' &&
        !uri.path.toLowerCase().startsWith(_expectedGitHubRepoPrefix)) {
      throw const ApkVerificationException(
        'Untrusted GitHub repository path in update URL.',
      );
    }
    return uri;
  }

  /// Purges stale temporary exported PDFs, rendered page JPEGs, and downloaded
  /// update APKs so sensitive exports do not linger indefinitely in cache.
  ///
  /// By default (`purgeAll == false`), only files older than [maxAge] (24 hours)
  /// are removed so active WhatsApp/print share intents are never interrupted.
  static Future<int> purgeStaleTempExports({
    Directory? directory,
    Duration maxAge = const Duration(hours: 24),
    bool purgeAll = false,
    DateTime? now,
  }) async {
    try {
      final dir = directory ?? await getTemporaryDirectory();
      if (!await dir.exists()) return 0;
      final refNow = now ?? DateTime.now();
      var deletedCount = 0;

      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final lower = name.toLowerCase();
        final isSensitiveTemp = lower.endsWith('.pdf') ||
            (lower.startsWith('ttg_update_') && lower.endsWith('.apk')) ||
            (lower.startsWith('ttg_pdf_') && lower.endsWith('.jpg'));
        if (!isSensitiveTemp) continue;

        if (!purgeAll) {
          final stat = await entity.stat();
          if (refNow.difference(stat.modified) < maxAge) {
            continue;
          }
        }
        try {
          await entity.delete();
          deletedCount++;
        } catch (_) {}
      }
      return deletedCount;
    } catch (_) {
      return 0;
    }
  }

  /// Checks `manifestUrl` and compares `buildNumber` and semantic `version`.
  Future<UpdateCheckResult> checkForUpdate(String manifestUrl) async {
    final current = await _versionProvider();
    final uri = validateTrustedHttpsUrl(
      manifestUrl,
      allowedHosts: _allowedApkHosts,
      enforceRepoPathOnGitHub: false,
    );
    final response = await _httpClient.get(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApkVerificationException(
        'Manifest request failed with status ${response.statusCode}.',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw const ApkVerificationException('Manifest JSON must be an object.');
    }
    final manifest = AppUpdateManifest.fromJson(
      Map<String, dynamic>.from(decoded),
    );
    validateTrustedHttpsUrl(
      manifest.apkUrl,
      allowedHosts: _allowedApkHosts,
    );
    if (_requireManifestSignature || manifest.manifestSignature.isNotEmpty) {
      final validSig = await verifyManifestSignature(
        manifest,
        publicKeyBase64: _manifestPublicKeyBase64,
      );
      if (!validSig) {
        throw const ApkVerificationException(
          'Update manifest failed digital signature verification.',
        );
      }
    }

    final isNewer = manifest.buildNumber > current.buildNumber ||
        _compareSemver(manifest.version, current.version) > 0;

    return UpdateCheckResult(
      updateAvailable: isNewer,
      currentVersion: current.version,
      currentBuildNumber: current.buildNumber,
      manifest: manifest,
    );
  }

  /// Computes lowercase hex SHA-256 for any byte buffer.
  static String computeSha256Hex(List<int> bytes) {
    return crypto.sha256.convert(bytes).toString().toLowerCase();
  }

  /// Downloads the APK from `manifest.apkUrl`, validating every HTTPS redirect
  /// hop against the allowlisted GitHub release hosts, verifies SHA-256 against
  /// `manifest.sha256`, deletes corrupt files, and returns the verified `File`.
  Future<File> downloadAndVerifyApk(
    AppUpdateManifest manifest, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    var currentUri = validateTrustedHttpsUrl(
      manifest.apkUrl,
      allowedHosts: _allowedApkHosts,
    );
    http.StreamedResponse? streamed;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      final request = http.Request('GET', currentUri)..followRedirects = false;
      final resp = await _httpClient.send(request);
      final isRedirect = resp.statusCode == 301 ||
          resp.statusCode == 302 ||
          resp.statusCode == 303 ||
          resp.statusCode == 307 ||
          resp.statusCode == 308;
      if (isRedirect) {
        final location = (resp.headers['location'] ?? '').trim();
        await resp.stream.drain<void>().catchError((_) {});
        if (location.isEmpty) {
          throw const ApkVerificationException(
            'APK download redirect missing Location header.',
          );
        }
        if (hop == maxRedirects) {
          throw const ApkVerificationException(
            'APK download exceeded maximum allowed redirects.',
          );
        }
        final resolved = currentUri.resolve(location);
        currentUri = validateTrustedHttpsUrl(
          resolved.toString(),
          allowedHosts: _allowedApkHosts,
        );
        continue;
      }
      streamed = resp;
      break;
    }

    if (streamed == null ||
        streamed.statusCode < 200 ||
        streamed.statusCode >= 300) {
      throw ApkVerificationException(
        'APK download failed with status ${streamed?.statusCode ?? 0}.',
      );
    }

    final dir = await _tempDirProvider();
    final safeVersion = manifest.version.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final targetFile = File(
      p.join(dir.path, 'ttg_update_${safeVersion}_${manifest.buildNumber}.apk'),
    );
    if (await targetFile.exists()) {
      await targetFile.delete();
    }

    final bytesBuilder = <int>[];
    final total = streamed.contentLength ?? -1;
    var received = 0;

    await for (final chunk in streamed.stream) {
      bytesBuilder.addAll(chunk);
      received += chunk.length;
      onProgress?.call(received, total);
    }

    final actualSha256 = computeSha256Hex(bytesBuilder);
    final expectedSha256 = manifest.sha256.trim().toLowerCase();
    if (actualSha256 != expectedSha256) {
      throw ApkVerificationException(
        'APK SHA-256 mismatch: expected $expectedSha256, got $actualSha256.',
      );
    }

    await targetFile.writeAsBytes(bytesBuilder, flush: true);
    return targetFile;
  }

  /// Opens a verified APK file to trigger Android's package installer.
  Future<bool> installVerifiedApk(
    File apkFile, {
    required String expectedSha256,
  }) async {
    if (!await apkFile.exists()) {
      throw const ApkVerificationException('Verified APK file not found.');
    }
    final bytes = await apkFile.readAsBytes();
    final actual = computeSha256Hex(bytes);
    if (actual != expectedSha256.trim().toLowerCase()) {
      await apkFile.delete();
      throw const ApkVerificationException(
        'APK failed pre-install integrity check and was removed.',
      );
    }
    return _apkOpener(apkFile.path);
  }

  /// Convenience wrapper: downloads, verifies SHA-256, and triggers install.
  Future<bool> downloadVerifyAndInstall(
    AppUpdateManifest manifest, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final file = await downloadAndVerifyApk(manifest, onProgress: onProgress);
    return installVerifiedApk(file, expectedSha256: manifest.sha256);
  }

  static int _compareSemver(String a, String b) {
    final pa = a.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final pb = b.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }
}
