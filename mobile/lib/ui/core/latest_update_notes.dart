import 'dart:io';

import 'package:flutter/material.dart';

import '../../data/services/local_storage_service.dart';
import 'theme/app_theme.dart';

/// Brand-native release metadata bundled with each app update so users always
/// see a clear confirmation that their phone is updated and what changed.
class LatestUpdateNotes {
  LatestUpdateNotes._();

  static const String storageKey = 'ttg_last_seen_update_id';

  /// Bump this identifier whenever shipping a new instant update so returning
  /// users automatically see the one-time "App Updated — What's New" dialog.
  static const String updateId = '1.2.19-u8';

  static const String versionLabel = 'v1.2.19 · Update #8';
  static const String releaseDate = '4 Dec 2026';
  static const String headline = 'KRA Audit Hardening & Credit Note Safeguards';

  static const List<String> highlights = [
    'SEALED: Zero double-reporting & instant auto-save — KRA-signed CU numbers and QR links now save immediately upon signing, with server-side duplicate protection on retries.',
    'SEALED: Full KRA Fiscalized Lock — Invoices List now blocks editing or deleting KRA-fiscalized invoices unless reversed with an official Credit Note first.',
    'SEALED: Accurate Monthly Tax Totals — Reversed (Credit-Noted) daily, weekly & monthly eTIMS invoices are automatically excluded from active sales totals and shown separately.',
    'SEALED: Exact Non-VAT Math (Tax Code D) — Non-VAT accounts report 100% of every line item to KRA with exact cent-to-cent header reconciliation and OCR fallback items.',
    'NEW: Official KRA Credit Note Reason Picker (01–06) & tamper-proof read-only CU/Signature/QR fields after KRA signing.',
  ];

  static Future<bool> hasUnseenUpdate(LocalStorageService storage) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }
    try {
      final seen = (await storage.getRaw(storageKey))?.trim() ?? '';
      return seen != updateId;
    } catch (_) {
      return false;
    }
  }

  static Future<void> markSeen(LocalStorageService storage) async {
    try {
      await storage.setRaw(storageKey, updateId);
    } catch (_) {
      // Best-effort persistence.
    }
  }

  /// Displays a clean one-time "App Updated — What's New" modal on launch.
  static Future<void> showUpdatedDialog(
    BuildContext context, {
    int? patchNumber,
  }) {
    final badgeText = patchNumber != null
        ? 'v1.2.19 · Quick Update #$patchNumber'
        : versionLabel;
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppTheme.successSurface,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.verified_outlined,
                color: AppTheme.forestGreen,
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'App Updated',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.slateInk,
                    ),
                  ),
                  Text(
                    '$badgeText · $releaseDate',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.forestGreen,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                headline,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.forestGreenDeep,
                ),
              ),
              const SizedBox(height: 10),
              ...highlights.map(
                (item) => Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.check_circle,
                          size: 15,
                          color: AppTheme.forestGreen,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item,
                          style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.35,
                            color: AppTheme.slateInk,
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
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }
}
