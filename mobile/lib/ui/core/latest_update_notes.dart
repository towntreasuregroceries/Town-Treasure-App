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
  static const String updateId = '1.2.19-u12';

  static const String versionLabel = 'v1.2.19 · Update #12';
  static const String releaseDate = '11 Dec 2026';
  static const String headline =
      'Clear Gross vs Net Profit, Expenses in Report Builder & Clerk Document Tools';

  static const List<String> highlights = [
    'DASHBOARD PROFIT CLARITY: The Executive Hero card now shows Gross Profit minus Expenses equal Net Profit side-by-side at first glance, with invoice Operation Costs clearly separated from business Expenses.',
    'REPORT BUILDER EXPENSES & NET PROFIT: Financial reports (both General and Restaurant) now show Operation Cost, Gross Profit, Business Expenses, Expenses by Category, and Net Profit on screen as well as inside exported PDF & Excel files.',
    'CLERK DOCUMENT & PDF STUDIO: Paired Clerks now have direct access to Branded Document Studio and Fill, Stamp & Sign PDF (including inline signature scan when signing for the first time) right from the Clerk Portal.',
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
