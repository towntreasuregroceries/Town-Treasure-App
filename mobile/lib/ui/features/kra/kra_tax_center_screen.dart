import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/repositories/vault_repository.dart';
import '../../../data/services/kra_oscu_service.dart';
import '../../../data/services/ocr_consensus_service.dart';
import '../../../data/services/print_service.dart';
import '../../../data/services/supabase_service.dart';
import '../../../domain/models/models.dart';
import '../../core/app_lock_guard.dart';
import '../../core/theme/app_theme.dart';
import '../../core/user_friendly_error.dart';
import '../../core/widgets/app_print_helper.dart';
import '../../core/widgets/lazy_paged_list.dart';
import '../../core/widgets/print_options_sheet.dart';
import '../../core/widgets/scoped_text_controllers.dart';
import '../invoices/invoice_formatters.dart';
import '../invoices/invoice_pdf_builder.dart';
import '../reports/reports_view_model.dart';
import '../reports/statement_pdf_builder.dart';

/// KRA & eTIMS Tax Center for Town Treasure Limited.
/// Designed in plain business English with an in-app Help guide, uncluttered Tax
/// & OSCU setup sheet, mixed Exempt Produce vs 16% VAT tagging, live or manual
/// eTIMS QR generation on TAX INVOICE PDFs, and iTax CSV/PDF monthly packs.
class KraTaxCenterScreen extends StatefulWidget {
  const KraTaxCenterScreen({
    super.key,
    required this.vault,
    this.oscuService,
    this.ocrService,
  });

  final VaultRepository vault;
  final KraOscuService? oscuService;
  final OcrConsensusService? ocrService;

  /// Shared entry point so verified finalized invoices on `InvoiceDetailScreen`
  /// open the exact same eTIMS & VAT sheet as KRA Tax Center.
  static Future<void> showInvoiceEtimsSheet(
    BuildContext context, {
    required VaultRepository vault,
    required Invoice invoice,
    KraOscuService? oscuService,
    OcrConsensusService? ocrService,
    void Function(String msg, {bool isError})? onFeedback,
  }) {
    final oscu = oscuService ?? KraOscuService(supabase: SupabaseService());
    OcrConsensusService? resolvedOcr = ocrService;
    if (resolvedOcr == null) {
      try {
        resolvedOcr = context.read<OcrConsensusService>();
      } catch (_) {}
    }
    final rest = Restaurant.resolveInvoiceRestaurant(
      invoice,
      vault.restaurants,
    ).restaurant;
    return _showEtimsEditorSheet(
      context,
      vault: vault,
      oscu: oscu,
      ocrService: resolvedOcr,
      sheetTitle: 'eTIMS & VAT — ${invoice.number}',
      sheetSubtitle:
          '${invoice.restaurantName} · ${InvoiceFormatters.formatDisplayDate(invoice.date)}',
      initialInvoice: invoice,
      resolvedBuyer: rest,
      previewLabel: 'Preview PDF',
      canIssueCreditNote: invoice.isFiscalized &&
          (invoice.etimsInvcNo ?? 0) > 0 &&
          !invoice.hasCreditNote,
      onPreviewPdf: (draft, _) {
        final buyer = Restaurant.resolveInvoiceRestaurant(
          draft,
          vault.restaurants,
        ).restaurant;
        AppPrintHelper.openPreview(
          context,
          document: PrintableDocument(
            title: 'Tax Invoice ${draft.number}',
            filename: InvoicePdfBuilder.pdfFilename(draft, buyer),
            supportsThermalRoll: true,
            buildPdf: (format) => InvoicePdfBuilder.buildPdfBytes(
              invoice: draft,
              restaurant: buyer,
              settings: vault.settings,
              pageFormat: format,
            ),
            buildEscPos: (cols) => EscPosReceiptBuilder.buildInvoicesReceipt(
              invoices: [draft],
              restaurants: vault.restaurants,
              settings: vault.settings,
              lineWidth: cols,
            ),
          ),
        );
      },
      onSave: (draft, summary) async {
        final vatMode = KraVatMode.fromCode(
          draft.vatMode ?? vault.kraProfile.defaultVatMode.code,
        );
        // Keep dashboard/ledger totals consistent when 16% VAT is added on top.
        final syncedInvoice =
            (vatMode == KraVatMode.exclusive && summary.outputVatTotal > 0)
                ? draft.copyWith(
                    totalSell: summary.grandTotalWithVat,
                    profit: summary.grandTotalWithVat -
                        draft.totalBuy -
                        draft.deliveryCost -
                        draft.otherCost,
                  )
                : draft;

        final taxableNames = syncedInvoice.items
            .where((it) => KraTaxRate.fromCode(it.taxRate) == KraTaxRate.standard16)
            .map((it) => it.desc);
        await vault.learnTaxableKeywords(taxableNames);

        final list = List<Invoice>.from(vault.invoices);
        final idx = list.indexWhere((i) => i.id == syncedInvoice.id);
        if (idx >= 0) {
          list[idx] = syncedInvoice;
          await vault.setInvoices(list);
        }
        onFeedback?.call('Saved eTIMS QR & VAT settings for ${invoice.number}.');
      },
      onCreditNoteIssued: (origInv, cnResult) async {
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final list = List<Invoice>.from(vault.invoices);
        final idx = list.indexWhere((i) => i.id == origInv.id);
        if (idx >= 0) {
          list[idx] = origInv.copyWith(
            etimsCreditNoteCuNo: cnResult.cuInvoiceNumber,
            etimsCreditNoteQrData: cnResult.qrCodeUrl,
            etimsCreditNoteAt: nowIso,
            updatedAt: nowIso,
          );
          await vault.setInvoices(list);
        }
        onFeedback?.call(
          'Credit Note ${cnResult.cuInvoiceNumber} issued for ${origInv.number}.',
        );
      },
    );
  }

  static Future<void> _showEtimsEditorSheet(
    BuildContext context, {
    required VaultRepository vault,
    required KraOscuService oscu,
    OcrConsensusService? ocrService,
    required String sheetTitle,
    required String sheetSubtitle,
    required Invoice initialInvoice,
    required Restaurant? resolvedBuyer,
    required String previewLabel,
    required void Function(Invoice draft, KraInvoiceTaxSummary summary) onPreviewPdf,
    required Future<void> Function(Invoice draft, KraInvoiceTaxSummary summary) onSave,
    Future<void> Function(Invoice origInv, OscuFiscalResult cnResult)? onCreditNoteIssued,
    String? warningBanner,
    bool canIssueCreditNote = false,
  }) async {
    final profile = vault.kraProfile;
    final resolvedOcr = ocrService ?? OcrConsensusService();
    final moneyFmt = NumberFormat('#,##0.00');
    var items = List<InvoiceLineItem>.from(initialInvoice.items);
    var vatMode = KraVatMode.fromCode(
      initialInvoice.vatMode ?? profile.defaultVatMode.code,
    );
    var isIssuingOscu = false;
    var autoSavedOscu = false;
    var isReadingOcr = false;
    var isVerifyingQr = false;
    var sdcDateTime = initialInvoice.etimsSdcDateTime ?? '';
    var intrData = initialInvoice.etimsIntrData ?? '';
    int? issuedInvcNo = initialInvoice.etimsInvcNo;
    String? sheetError;
    String? ocrBanner;
    bool ocrHasMismatch = false;
    String? importedSellerPin;
    String? suggestedBuyerPin;
    EtimsQrVerifyResult? qrVerifyResult;
    var activeBuyer = resolvedBuyer;

    final existingQr = (initialInvoice.etimsQrData ?? '').trim();
    var manualPortalMode =
        KraTaxCalculator.isPortalScuNumber(initialInvoice.cuInvoiceNumber) ||
            existingQr.contains('indexEtimsReceiptData') ||
            !initialInvoice.isFiscalized;
    var manualSandbox = existingQr.contains('etims-sbx.kra.go.ke');

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          initialInvoice.cuInvoiceNumber ?? '',
          initialInvoice.etimsRcptSign ?? '',
          initialInvoice.etimsQrData ?? '',
        ],
        builder: (ctx, ctrls) {
          final cuNoCtrl = ctrls[0];
          final signCtrl = ctrls[1];
          final qrCtrl = ctrls[2];
          return StatefulBuilder(
            builder: (ctx, setSheetState) {
              String effectiveSellerPin() {
                if (profile.normalizedSellerPin.isNotEmpty) {
                  return profile.normalizedSellerPin;
                }
                return Restaurant.normalizeKraPin(importedSellerPin);
              }

              Invoice buildDraft() {
                final nowIso = DateTime.now().toUtc().toIso8601String();
                final finalQr = qrCtrl.text.trim().isNotEmpty
                    ? qrCtrl.text.trim()
                    : KraTaxCalculator.buildEtimsQrUrl(
                        sellerKraPin: effectiveSellerPin(),
                        branchId: profile.etimsBranchId,
                        receiptSignature: signCtrl.text.trim(),
                        sandbox: manualSandbox,
                        portalReceipt: manualPortalMode,
                      );
                return initialInvoice.copyWith(
                  items: items,
                  vatMode: vatMode.code,
                  cuInvoiceNumber: cuNoCtrl.text.trim(),
                  etimsRcptSign: signCtrl.text.trim(),
                  etimsQrData: finalQr,
                  etimsSdcDateTime: sdcDateTime.trim(),
                  etimsIntrData: intrData.trim(),
                  etimsInvcNo: issuedInvcNo,
                  etimsSubmittedAt: cuNoCtrl.text.trim().isNotEmpty
                      ? (initialInvoice.etimsSubmittedAt ?? nowIso)
                      : null,
                  updatedAt: nowIso,
                );
              }

              final previewInv = buildDraft();
              final taxSummary = KraTaxCalculator.computeInvoiceTaxSummary(
                previewInv,
                profile: profile,
              );
              final alreadyFiscalized = previewInv.isFiscalized;
              final isLiveOscuSigned = alreadyFiscalized &&
                  ((issuedInvcNo ?? 0) > 0) &&
                  cuNoCtrl.text.trim().isNotEmpty &&
                  qrCtrl.text.trim().isNotEmpty;

              void applyRateToAll(KraTaxRate rate) {
                setSheetState(() {
                  items = items
                      .map((it) => it.copyWith(taxRate: rate.code))
                      .toList();
                });
              }

              void autoTagExceptions() {
                final learned = vault.settings.kraTaxableKeywords;
                setSheetState(() {
                  items = items
                      .map(
                        (it) => it.copyWith(
                          taxRate: KraTaxCalculator.suggestTaxRate(
                            it.desc,
                            profile: profile,
                            learnedKeywords: learned,
                          ).code,
                        ),
                      )
                      .toList();
                });
              }

              void syncQrFromSignature(String sig) {
                final rawSig = sig.trim();
                if (rawSig.isEmpty) {
                  setSheetState(() {
                    qrVerifyResult = null;
                  });
                  return;
                }
                final built = KraTaxCalculator.buildEtimsQrUrl(
                  sellerKraPin: effectiveSellerPin(),
                  branchId: profile.etimsBranchId,
                  receiptSignature: rawSig,
                  sandbox: manualSandbox,
                  portalReceipt: manualPortalMode,
                );
                if (built.isNotEmpty) {
                  setSheetState(() {
                    qrCtrl.text = built;
                    qrVerifyResult = null;
                  });
                }
              }

              Future<void> importFromPortalOcr({required bool fromPdf}) async {
                setSheetState(() {
                  isReadingOcr = true;
                  sheetError = null;
                  ocrBanner = null;
                  ocrHasMismatch = false;
                  suggestedBuyerPin = null;
                });
                try {
                  final pages = await AppLockGuard.runWithoutRelock(
                    () => fromPdf
                        ? resolvedOcr.pickPdfPages()
                        : resolvedOcr.pickGalleryPages(),
                  );
                  if (pages.isEmpty) {
                    if (ctx.mounted) {
                      setSheetState(() => isReadingOcr = false);
                    }
                    return;
                  }
                  final result = await resolvedOcr.extractKraeTimsReceipt(
                    pages,
                    knownSellerPin: effectiveSellerPin(),
                  );
                  if (!ctx.mounted) return;

                  if (result.cuInvoiceNumber.isNotEmpty) {
                    cuNoCtrl.text = result.cuInvoiceNumber;
                  }
                  if (result.receiptSignature.isNotEmpty) {
                    signCtrl.text = result.receiptSignature;
                  }
                  if (result.sdcDateTime.isNotEmpty) {
                    sdcDateTime = result.sdcDateTime;
                  }
                  if (result.internalData.isNotEmpty) {
                    intrData = result.internalData;
                  }
                  if (result.sellerPin.isNotEmpty) {
                    importedSellerPin = result.sellerPin;
                  }

                  manualPortalMode = KraTaxCalculator.isPortalScuNumber(
                        result.cuInvoiceNumber,
                      ) ||
                      result.cuInvoiceNumber.isEmpty ||
                      manualPortalMode;
                  manualSandbox = false;

                  final builtQr = KraTaxCalculator.buildEtimsQrUrl(
                    sellerKraPin: effectiveSellerPin(),
                    branchId: profile.etimsBranchId,
                    receiptSignature: signCtrl.text.trim(),
                    sandbox: false,
                    portalReceipt: manualPortalMode,
                  );
                  if (builtQr.isNotEmpty) {
                    qrCtrl.text = builtQr;
                  }

                  final notes = <String>[];
                  var hasMismatch = false;
                  final expectedTotal = initialInvoice.totalSell;
                  if (result.totalAmount != null &&
                      expectedTotal > 0 &&
                      (result.totalAmount! - expectedTotal).abs() > 1.0) {
                    hasMismatch = true;
                    notes.add(
                      'Amount mismatch: Portal shows KES ${moneyFmt.format(result.totalAmount!)} vs invoice KES ${moneyFmt.format(expectedTotal)}.',
                    );
                  }
                  final savedBuyerPin =
                      Restaurant.normalizeKraPin(activeBuyer?.kraPin);
                  if (result.buyerPin.isNotEmpty) {
                    if (savedBuyerPin.isEmpty) {
                      suggestedBuyerPin = result.buyerPin;
                      notes.add(
                        'Found Client KRA PIN ${result.buyerPin} (not yet saved on client).',
                      );
                    } else if (savedBuyerPin != result.buyerPin) {
                      hasMismatch = true;
                      notes.add(
                        'Client PIN mismatch: Portal has ${result.buyerPin} vs client record $savedBuyerPin.',
                      );
                    }
                  }
                  if (effectiveSellerPin().isEmpty) {
                    hasMismatch = true;
                    notes.add(
                      'Seller KRA PIN missing: set your Company PIN in KRA Setup to generate the QR link.',
                    );
                  }
                  if (notes.isEmpty) {
                    notes.add(
                      'Extracted ${result.cuInvoiceNumber.isNotEmpty ? result.cuInvoiceNumber : 'signature'} and built the Live KRA QR link.',
                    );
                  }

                  EtimsQrVerifyResult? autoVerify;
                  if (builtQr.isNotEmpty) {
                    final verifyRes = await oscu.verifyEtimsQrUrl(builtQr);
                    if (!ctx.mounted) return;
                    if (verifyRes.verified) {
                      autoVerify = verifyRes;
                    } else if (verifyRes.suggestedFixedUrl != null) {
                      final fixedUrl = verifyRes.suggestedFixedUrl!;
                      final fixedSig = verifyRes.suggestedFixedSignature;
                      if (fixedSig != null && fixedSig.isNotEmpty) {
                        signCtrl.text = fixedSig;
                      }
                      qrCtrl.text = fixedUrl;
                      manualPortalMode =
                          fixedUrl.contains('indexEtimsReceiptData');
                      manualSandbox =
                          fixedUrl.contains('etims-sbx.kra.go.ke');
                      autoVerify = EtimsQrVerifyResult(
                        verified: true,
                        checkedUrl: fixedUrl,
                        message: fixedSig != null
                            ? 'Verified live on KRA (auto-corrected OCR look-alike to $fixedSig)!'
                            : 'Verified live on KRA eTIMS portal!',
                        receiptSnippet: verifyRes.receiptSnippet,
                      );
                    } else {
                      autoVerify = verifyRes;
                    }
                  }

                  setSheetState(() {
                    isReadingOcr = false;
                    ocrHasMismatch = hasMismatch;
                    ocrBanner = notes.join('\n');
                    qrVerifyResult = autoVerify;
                  });
                } catch (e) {
                  if (ctx.mounted) {
                    setSheetState(() {
                      isReadingOcr = false;
                      sheetError = UserFriendlyError.format(e);
                    });
                  }
                }
              }

              Future<void> applySuggestedBuyerPin() async {
                final pin = suggestedBuyerPin;
                final buyer = activeBuyer;
                if (pin == null || pin.isEmpty || buyer == null) return;
                final updated = buyer.copyWith(
                  kraPin: pin,
                  updatedAt: DateTime.now().toUtc().toIso8601String(),
                );
                final nextList = vault.restaurants
                    .map((r) => r.id == updated.id ? updated : r)
                    .toList();
                await vault.setRestaurants(nextList);
                if (!ctx.mounted) return;
                setSheetState(() {
                  activeBuyer = updated;
                  suggestedBuyerPin = null;
                  ocrBanner = 'Saved Client KRA PIN $pin for ${updated.name}.';
                  ocrHasMismatch = false;
                });
              }

              Future<void> verifyCurrentQr() async {
                final targetUrl = buildDraft().etimsQrData?.trim() ?? '';
                if (targetUrl.isEmpty) {
                  setSheetState(() {
                    qrVerifyResult = const EtimsQrVerifyResult(
                      verified: false,
                      checkedUrl: '',
                      message:
                          'Enter Receipt Signature (and ensure Seller PIN is set) first.',
                    );
                  });
                  return;
                }
                qrCtrl.text = targetUrl;
                setSheetState(() {
                  isVerifyingQr = true;
                  qrVerifyResult = null;
                });
                final res = await oscu.verifyEtimsQrUrl(targetUrl);
                if (!ctx.mounted) return;
                if (!res.verified && res.suggestedFixedUrl != null) {
                  final fixedUrl = res.suggestedFixedUrl!;
                  final fixedSig = res.suggestedFixedSignature;
                  if (fixedSig != null && fixedSig.isNotEmpty) {
                    signCtrl.text = fixedSig;
                  }
                  qrCtrl.text = fixedUrl;
                  setSheetState(() {
                    isVerifyingQr = false;
                    manualPortalMode =
                        fixedUrl.contains('indexEtimsReceiptData');
                    manualSandbox =
                        fixedUrl.contains('etims-sbx.kra.go.ke');
                    qrVerifyResult = EtimsQrVerifyResult(
                      verified: true,
                      checkedUrl: fixedUrl,
                      message: fixedSig != null
                          ? 'Auto-corrected look-alike character to $fixedSig & verified live on KRA!'
                          : 'Auto-updated to Live KRA Portal link & verified!',
                      receiptSnippet: res.receiptSnippet,
                    );
                  });
                  return;
                }
                setSheetState(() {
                  isVerifyingQr = false;
                  qrVerifyResult = res;
                });
              }

              Future<void> issueViaOscu() async {
                var effectiveBuyer = resolvedBuyer;
                var buyerPin = Restaurant.normalizeKraPin(effectiveBuyer?.kraPin);

                if (buyerPin.isNotEmpty && !buyerPin.startsWith('P')) {
                  await showDialog<void>(
                    context: ctx,
                    builder: (dCtx) => AlertDialog(
                      icon: const Icon(Icons.cancel_outlined, color: AppTheme.danger, size: 30),
                      title: const Text('Company KRA PIN Required'),
                      content: Text(
                        '${previewInv.restaurantName} has an Individual KRA PIN ("$buyerPin"). '
                        'Kenyan corporate/business PINs always start with "P" (e.g. P051234567X). '
                        'Update this client\'s Company KRA PIN in Clients before issuing an eTIMS invoice.',
                      ),
                      actions: [
                        FilledButton(
                          onPressed: () => Navigator.of(dCtx).pop(),
                          child: const Text('OK'),
                        ),
                      ],
                    ),
                  );
                  return;
                }

                if (buyerPin.isEmpty) {
                  final pinCtrl = TextEditingController();
                  String? pinErr;
                  bool verifying = false;
                  OscuTaxpayerLookupResult? lookup;
                  KraNameMatchResult? nameMatch;

                  final action = await showDialog<String>(
                    context: ctx,
                    builder: (dCtx) => StatefulBuilder(
                      builder: (dCtx, setDlgState) => AlertDialog(
                        title: const Text('Missing Client Company KRA PIN'),
                        content: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${previewInv.restaurantName} has no Company KRA PIN (P...) saved. '
                                'Without the client\'s Company PIN, they will NOT be able to claim this invoice as a business expense on KRA iTax.',
                                style: const TextStyle(fontSize: 13),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: pinCtrl,
                                      textCapitalization: TextCapitalization.characters,
                                      decoration: const InputDecoration(
                                        labelText: 'Client Company PIN (P...)',
                                        hintText: 'e.g. P051234567X',
                                      ),
                                      onChanged: (_) {
                                        if (pinErr != null || lookup != null) {
                                          setDlgState(() {
                                            pinErr = null;
                                            lookup = null;
                                            nameMatch = null;
                                          });
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: OutlinedButton(
                                      onPressed: verifying
                                          ? null
                                          : () async {
                                              final p = Restaurant.normalizeKraPin(pinCtrl.text);
                                              if (!Restaurant.isValidKraPin(p)) {
                                                setDlgState(() => pinErr = 'Invalid 11-char KRA PIN.');
                                                return;
                                              }
                                              if (!p.startsWith('P')) {
                                                setDlgState(
                                                  () => pinErr = 'Blocked: Individual PIN (A...) is not a Company PIN (P...).',
                                                );
                                                return;
                                              }
                                              setDlgState(() {
                                                verifying = true;
                                                pinErr = null;
                                                lookup = null;
                                                nameMatch = null;
                                              });
                                              try {
                                                final r = await oscu.verifyCustomerKraPin(
                                                  customerPin: p,
                                                  profile: profile,
                                                );
                                                final m = r.found && r.taxpayerName.isNotEmpty
                                                    ? KraTaxCalculator.matchLegalName(
                                                        r.taxpayerName,
                                                        previewInv.restaurantName,
                                                      )
                                                    : null;
                                                setDlgState(() {
                                                  verifying = false;
                                                  lookup = r;
                                                  nameMatch = m;
                                                });
                                              } catch (e) {
                                                setDlgState(() {
                                                  verifying = false;
                                                  pinErr = UserFriendlyError.format(e);
                                                });
                                              }
                                            },
                                      child: verifying
                                          ? const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(strokeWidth: 2),
                                            )
                                          : const Text('Verify'),
                                    ),
                                  ),
                                ],
                              ),
                              if (pinErr != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  pinErr!,
                                  style: const TextStyle(
                                    color: AppTheme.danger,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                              if (lookup != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  lookup!.found
                                      ? 'KRA Name: ${lookup!.taxpayerName} — ${nameMatch?.summary ?? ''}'
                                      : lookup!.message,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: lookup!.found && nameMatch?.isStrongMatch == true
                                        ? AppTheme.forestGreenDeep
                                        : AppTheme.warning,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(dCtx).pop('cancel'),
                            child: const Text('Cancel'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(dCtx).pop('walkin'),
                            child: const Text('Walk-in (No PIN)'),
                          ),
                          FilledButton(
                            onPressed: () {
                              final p = Restaurant.normalizeKraPin(pinCtrl.text);
                              if (!Restaurant.isValidKraPin(p)) {
                                setDlgState(() => pinErr = 'Enter a valid 11-char Company PIN (P...).');
                                return;
                              }
                              if (!p.startsWith('P')) {
                                setDlgState(
                                  () => pinErr = 'Blocked: Individual PIN (A...) cannot be used for a company client. Use a Company PIN starting with P.',
                                );
                                return;
                              }
                              Navigator.of(dCtx).pop('save:$p');
                            },
                            child: const Text('Save PIN & Issue'),
                          ),
                        ],
                      ),
                    ),
                  );
                  pinCtrl.dispose();
                  if (action == null || action == 'cancel') return;
                  if (action.startsWith('save:')) {
                    final newPin = action.substring(5);
                    if (effectiveBuyer != null) {
                      final updatedBuyer = effectiveBuyer.copyWith(
                        kraPin: newPin,
                        updatedAt: DateTime.now().toUtc().toIso8601String(),
                      );
                      final nextList = vault.restaurants
                          .map((r) => r.id == updatedBuyer.id ? updatedBuyer : r)
                          .toList();
                      await vault.setRestaurants(nextList);
                      effectiveBuyer = updatedBuyer;
                    } else {
                      effectiveBuyer = Restaurant(
                        id: previewInv.restaurantId,
                        name: previewInv.restaurantName,
                        kraPin: newPin,
                      );
                    }
                    buyerPin = newPin;
                  }
                }

                setSheetState(() {
                  isIssuingOscu = true;
                  sheetError = null;
                });
                try {
                  final result = await oscu.submitSalesInvoice(
                    invoice: previewInv,
                    profile: profile,
                    buyer: effectiveBuyer,
                  );
                  cuNoCtrl.text = result.cuInvoiceNumber;
                  signCtrl.text = result.receiptSignature;
                  qrCtrl.text = result.qrCodeUrl;
                  sdcDateTime = result.sdcDateTime;
                  intrData = result.internalData;
                  issuedInvcNo = result.invcNo ?? issuedInvcNo;

                  // Immediately persist the KRA-signed receipt to the Vault so closing
                  // the sheet or losing power can NEVER lose an already-signed CU/QR.
                  final signedDraft = buildDraft();
                  final signedSum = KraTaxCalculator.computeInvoiceTaxSummary(
                    signedDraft,
                    profile: profile,
                  );
                  await onSave(signedDraft, signedSum);
                  if (ctx.mounted) {
                    setSheetState(() {
                      isIssuingOscu = false;
                      autoSavedOscu = true;
                    });
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    setSheetState(() {
                      isIssuingOscu = false;
                      sheetError = UserFriendlyError.format(e);
                    });
                  }
                }
              }

              Future<void> issueCreditNoteViaOscu() async {
                var selectedReason = '01';
                final chosenReason = await showDialog<String>(
                  context: ctx,
                  builder: (dCtx) => StatefulBuilder(
                    builder: (dCtx, setDlgState) => AlertDialog(
                      title: const Text('Issue KRA Credit Note?'),
                      content: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'This sends an official reversal Credit Note (rcptTyCd = R) for CU Invoice ${previewInv.cuInvoiceNumber} to KRA eTIMS.',
                              style: const TextStyle(fontSize: 13),
                            ),
                            const SizedBox(height: 14),
                            DropdownButtonFormField<String>(
                              key: const Key('dropdown_credit_note_reason'),
                              initialValue: selectedReason,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'KRA Credit Note Reason',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: KraTaxCalculator.creditNoteReasonCodes.entries
                                  .map(
                                    (e) => DropdownMenuItem<String>(
                                      value: e.key,
                                      child: Text(
                                        e.value,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setDlgState(() => selectedReason = val);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dCtx).pop(),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
                          onPressed: () => Navigator.of(dCtx).pop(selectedReason),
                          child: const Text('Confirm Credit Note'),
                        ),
                      ],
                    ),
                  ),
                );
                if (chosenReason == null || chosenReason.isEmpty) return;
                setSheetState(() {
                  isIssuingOscu = true;
                  sheetError = null;
                });
                try {
                  final cn = await oscu.submitCreditNote(
                    originalInvoice: previewInv,
                    profile: profile,
                    buyer: resolvedBuyer,
                    refundReasonCode: chosenReason,
                  );
                  await onCreditNoteIssued?.call(previewInv, cn);
                  setSheetState(() => isIssuingOscu = false);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                } catch (e) {
                  setSheetState(() {
                    isIssuingOscu = false;
                    sheetError = UserFriendlyError.format(e);
                  });
                }
              }

              return Padding(
                padding: EdgeInsets.fromLTRB(
                  18,
                  16,
                  18,
                  math.max(
                        MediaQuery.viewInsetsOf(ctx).bottom,
                        math.max(
                          MediaQuery.viewPaddingOf(ctx).bottom,
                          MediaQuery.paddingOf(ctx).bottom,
                        ),
                      ) +
                      24,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        sheetTitle,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.slateInk,
                        ),
                      ),
                      Text(
                        sheetSubtitle,
                        style: const TextStyle(fontSize: 12.5, color: AppTheme.slateMuted),
                      ),
                      if (warningBanner != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.warningSurface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppTheme.warning.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            warningBanner,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.warning,
                            ),
                          ),
                        ),
                      ],
                      if (profile.vatRegistered) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              label: const Text('Auto-Tag 16% Items'),
                              onPressed: alreadyFiscalized ? null : autoTagExceptions,
                            ),
                            ActionChip(
                              label: const Text('All Fresh Produce (No VAT)'),
                              onPressed: alreadyFiscalized
                                  ? null
                                  : () => applyRateToAll(KraTaxRate.exempt),
                            ),
                            ActionChip(
                              key: const Key('chip_mark_all_vat16'),
                              label: const Text('Mark All 16% VAT'),
                              onPressed: alreadyFiscalized
                                  ? null
                                  : () => applyRateToAll(KraTaxRate.standard16),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            ChoiceChip(
                              label: const Text('VAT Included'),
                              selected: vatMode == KraVatMode.inclusive,
                              onSelected: alreadyFiscalized
                                  ? null
                                  : (_) => setSheetState(
                                        () => vatMode = KraVatMode.inclusive,
                                      ),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: const Text('Add 16% on Top'),
                              selected: vatMode == KraVatMode.exclusive,
                              onSelected: alreadyFiscalized
                                  ? null
                                  : (_) => setSheetState(
                                        () => vatMode = KraVatMode.exclusive,
                                      ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ...List.generate(items.length, (i) {
                          final it = items[i];
                          final rate = KraTaxRate.fromCode(
                            it.taxRate,
                            fallback: profile.defaultTaxRate,
                          );
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.surfaceSage,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppTheme.borderSubtle),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        it.desc,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        'KES ${moneyFmt.format(it.total)}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AppTheme.slateMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                DropdownButton<KraTaxRate>(
                                  value: rate,
                                  underline: const SizedBox.shrink(),
                                  items: const [
                                    DropdownMenuItem(
                                      value: KraTaxRate.exempt,
                                      child: Text('No VAT', style: TextStyle(fontSize: 12.5)),
                                    ),
                                    DropdownMenuItem(
                                      value: KraTaxRate.standard16,
                                      child: Text('16% VAT', style: TextStyle(fontSize: 12.5)),
                                    ),
                                    DropdownMenuItem(
                                      value: KraTaxRate.zeroRated,
                                      child: Text('0% Rated', style: TextStyle(fontSize: 12.5)),
                                    ),
                                  ],
                                  onChanged: alreadyFiscalized
                                      ? null
                                      : (nextRate) {
                                          if (nextRate == null) return;
                                          setSheetState(() {
                                            items[i] = it.copyWith(taxRate: nextRate.code);
                                          });
                                        },
                                ),
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.infoSurface,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            'No VAT: KES ${moneyFmt.format(taxSummary.exemptTotal)} · '
                            '16% Net: KES ${moneyFmt.format(taxSummary.taxableNetTotal)} · '
                            'VAT: KES ${moneyFmt.format(taxSummary.outputVatTotal)}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.slateInk,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (!alreadyFiscalized)
                        OutlinedButton.icon(
                          key: const Key('btn_issue_oscu'),
                          onPressed: isIssuingOscu ? null : issueViaOscu,
                          icon: isIssuingOscu
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.qr_code_2),
                          label: Text(
                            isIssuingOscu
                                ? 'Contacting KRA OSCU...'
                                : 'Issue Official eTIMS QR (OSCU)',
                          ),
                        )
                      else ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.sageTint,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            [
                              'eTIMS Fiscalized · CU: ${cuNoCtrl.text.trim()}',
                              if (autoSavedOscu)
                                'Auto-saved to your records immediately.',
                              if (sdcDateTime.isNotEmpty) 'SDC Time: $sdcDateTime',
                              if (initialInvoice.hasCreditNote)
                                'Credit Note: ${initialInvoice.etimsCreditNoteCuNo}',
                            ].join('\n'),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.forestGreenDeep,
                            ),
                          ),
                        ),
                        if (canIssueCreditNote && onCreditNoteIssued != null) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            key: const Key('btn_issue_credit_note'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.danger,
                            ),
                            onPressed: isIssuingOscu ? null : issueCreditNoteViaOscu,
                            icon: const Icon(Icons.assignment_return_outlined),
                            label: const Text('Issue KRA Credit Note (Reverse)'),
                          ),
                        ],
                        if (initialInvoice.hasCreditNote) ...[
                          const SizedBox(height: 8),
                          FilledButton.tonalIcon(
                            key: const Key('btn_preview_credit_note_pdf'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.dangerSurface,
                              foregroundColor: AppTheme.danger,
                            ),
                            onPressed: () {
                              final cnInv = buildDraft();
                              AppPrintHelper.openPreview(
                                context,
                                document: PrintableDocument(
                                  title: 'Credit Note — ${cnInv.number}',
                                  filename: 'CreditNote_${cnInv.number}.pdf',
                                  supportsThermalRoll: false,
                                  buildPdf: (format) =>
                                      InvoicePdfBuilder.buildPdfBytes(
                                    invoice: cnInv,
                                    restaurant: resolvedBuyer,
                                    settings: vault.settings,
                                    pageFormat: format,
                                    creditNoteMode: true,
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('View Official Credit Note PDF'),
                          ),
                        ],
                      ],
                      const SizedBox(height: 10),
                      if (!isLiveOscuSigned) ...[
                        Container(
                          key: const Key('card_kra_portal_import'),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.sageTint,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppTheme.forestGreen.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.qr_code_scanner,
                                    size: 18,
                                    color: AppTheme.forestGreenDeep,
                                  ),
                                  const SizedBox(width: 8),
                                  const Expanded(
                                    child: Text(
                                      'Fill from KRA Portal Screenshot or PDF',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                        color: AppTheme.slateInk,
                                      ),
                                    ),
                                  ),
                                  if (isReadingOcr)
                                    const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'No copy-paste needed: import the eTIMS portal screenshot or downloaded PDF to auto-fill CU No, Signature, Internal Data & verified Live QR.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.slateMuted,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      key: const Key('btn_import_kra_screenshot'),
                                      onPressed: isReadingOcr
                                          ? null
                                          : () => importFromPortalOcr(
                                                fromPdf: false,
                                              ),
                                      icon: const Icon(
                                        Icons.photo_library_outlined,
                                        size: 17,
                                      ),
                                      label: const Text('Screenshot'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      key: const Key('btn_import_kra_pdf'),
                                      onPressed: isReadingOcr
                                          ? null
                                          : () => importFromPortalOcr(
                                                fromPdf: true,
                                              ),
                                      icon: const Icon(
                                        Icons.picture_as_pdf_outlined,
                                        size: 17,
                                      ),
                                      label: const Text('KRA PDF'),
                                    ),
                                  ),
                                ],
                              ),
                              if (ocrBanner != null) ...[
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.all(9),
                                  decoration: BoxDecoration(
                                    color: ocrHasMismatch
                                        ? AppTheme.warningSurface
                                        : AppTheme.successSurface,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: ocrHasMismatch
                                          ? AppTheme.warning
                                          : AppTheme.forestGreen
                                              .withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        ocrBanner!,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: ocrHasMismatch
                                              ? AppTheme.slateInk
                                              : AppTheme.forestGreenDeep,
                                        ),
                                      ),
                                      if (suggestedBuyerPin != null &&
                                          activeBuyer != null) ...[
                                        const SizedBox(height: 6),
                                        TextButton.icon(
                                          key: const Key(
                                            'btn_apply_extracted_buyer_pin',
                                          ),
                                          style: TextButton.styleFrom(
                                            visualDensity: VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                            ),
                                          ),
                                          onPressed: applySuggestedBuyerPin,
                                          icon: const Icon(
                                            Icons.check_circle_outline,
                                            size: 16,
                                          ),
                                          label: Text(
                                            'Save Client PIN $suggestedBuyerPin',
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            ChoiceChip(
                              key: const Key('chip_qr_mode_live_portal'),
                              label: const Text('Live Portal (etims.kra.go.ke)'),
                              selected: manualPortalMode && !manualSandbox,
                              onSelected: (_) {
                                setSheetState(() {
                                  manualPortalMode = true;
                                  manualSandbox = false;
                                  qrVerifyResult = null;
                                  if (signCtrl.text.trim().isNotEmpty) {
                                    final built = KraTaxCalculator.buildEtimsQrUrl(
                                      sellerKraPin: effectiveSellerPin(),
                                      branchId: profile.etimsBranchId,
                                      receiptSignature: signCtrl.text.trim(),
                                      sandbox: false,
                                      portalReceipt: true,
                                    );
                                    if (built.isNotEmpty) qrCtrl.text = built;
                                  }
                                });
                              },
                            ),
                            ChoiceChip(
                              key: const Key('chip_qr_mode_sandbox'),
                              label: const Text('Sandbox (etims-sbx)'),
                              selected: manualSandbox,
                              onSelected: (_) {
                                setSheetState(() {
                                  manualSandbox = true;
                                  qrVerifyResult = null;
                                  if (signCtrl.text.trim().isNotEmpty) {
                                    final built = KraTaxCalculator.buildEtimsQrUrl(
                                      sellerKraPin: effectiveSellerPin(),
                                      branchId: profile.etimsBranchId,
                                      receiptSignature: signCtrl.text.trim(),
                                      sandbox: true,
                                      portalReceipt: manualPortalMode,
                                    );
                                    if (built.isNotEmpty) qrCtrl.text = built;
                                  }
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        key: const Key('field_etims_cu_number'),
                        controller: cuNoCtrl,
                        readOnly: isLiveOscuSigned,
                        onChanged: isLiveOscuSigned
                            ? null
                            : (val) {
                                if (KraTaxCalculator.isPortalScuNumber(val) &&
                                    !manualPortalMode) {
                                  manualPortalMode = true;
                                  manualSandbox = false;
                                  syncQrFromSignature(signCtrl.text);
                                }
                              },
                        decoration: InputDecoration(
                          labelText: 'eTIMS CU / Receipt Number',
                          hintText: 'e.g. KRACU0200140788/570',
                          helperText: isLiveOscuSigned
                              ? 'Signed by KRA · Locked to protect QR integrity'
                              : null,
                          suffixIcon: isLiveOscuSigned
                              ? const Icon(Icons.lock_outline, size: 18)
                              : null,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('field_etims_rcpt_sign'),
                        controller: signCtrl,
                        readOnly: isLiveOscuSigned,
                        onChanged: isLiveOscuSigned ? null : syncQrFromSignature,
                        decoration: InputDecoration(
                          labelText: 'KRA Receipt Signature (Auto-Builds QR)',
                          hintText: 'e.g. IUAO-376W-IOYS-Z7CB',
                          helperText: isLiveOscuSigned
                              ? 'Verified KRA Signature · Read-only'
                              : 'Hyphens are kept for display & stripped safely in the QR link',
                          suffixIcon: isLiveOscuSigned
                              ? const Icon(Icons.lock_outline, size: 18)
                              : null,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('field_etims_qr_url'),
                        controller: qrCtrl,
                        readOnly: isLiveOscuSigned,
                        onChanged: isLiveOscuSigned
                            ? null
                            : (_) => setSheetState(() => qrVerifyResult = null),
                        decoration: InputDecoration(
                          labelText: 'eTIMS QR Verification Link',
                          hintText: 'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=...',
                          helperText: isLiveOscuSigned
                              ? 'Verified KRA QR Link · Read-only'
                              : null,
                          suffixIcon: isLiveOscuSigned
                              ? const Icon(Icons.lock_outline, size: 18)
                              : null,
                        ),
                      ),
                      if (sdcDateTime.isNotEmpty || intrData.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceSage,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            [
                              if (sdcDateTime.isNotEmpty) 'SCU Date: $sdcDateTime',
                              if (intrData.isNotEmpty) 'Internal Data: $intrData',
                            ].join('\n'),
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.slateInk,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const Key('btn_verify_etims_qr'),
                              onPressed: isVerifyingQr ? null : verifyCurrentQr,
                              icon: isVerifyingQr
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.verified_outlined, size: 17),
                              label: Text(
                                isVerifyingQr ? 'Checking KRA...' : 'Verify on KRA',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            key: const Key('btn_open_etims_qr'),
                            onPressed: () async {
                              final url = buildDraft().etimsQrData?.trim() ?? '';
                              final uri = Uri.tryParse(url);
                              if (uri != null &&
                                  (uri.scheme == 'https' ||
                                      uri.scheme == 'http')) {
                                await AppLockGuard.runWithoutRelock(
                                  () => launchUrl(
                                    uri,
                                    mode: LaunchMode.externalApplication,
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.link, size: 17),
                            label: const Text('Open'),
                          ),
                        ],
                      ),
                      if (qrVerifyResult != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          key: const Key('banner_etims_qr_verify_result'),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: qrVerifyResult!.verified
                                ? AppTheme.successSurface
                                : AppTheme.warningSurface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: qrVerifyResult!.verified
                                  ? AppTheme.forestGreen
                                  : AppTheme.warning,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                qrVerifyResult!.message,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: qrVerifyResult!.verified
                                      ? AppTheme.forestGreenDeep
                                      : AppTheme.danger,
                                ),
                              ),
                              if (qrVerifyResult!.receiptSnippet.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  qrVerifyResult!.receiptSnippet,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppTheme.slateMuted,
                                  ),
                                ),
                              ],
                              if (qrVerifyResult!.suggestedFixedUrl != null) ...[
                                const SizedBox(height: 6),
                                FilledButton.tonalIcon(
                                  key: const Key('btn_apply_fixed_qr_url'),
                                  onPressed: () {
                                    final fixed =
                                        qrVerifyResult!.suggestedFixedUrl!;
                                    final fixedSig =
                                        qrVerifyResult!.suggestedFixedSignature;
                                    setSheetState(() {
                                      if (fixedSig != null &&
                                          fixedSig.isNotEmpty) {
                                        signCtrl.text = fixedSig;
                                      }
                                      qrCtrl.text = fixed;
                                      manualPortalMode =
                                          fixed.contains('indexEtimsReceiptData');
                                      manualSandbox =
                                          fixed.contains('etims-sbx.kra.go.ke');
                                      qrVerifyResult = EtimsQrVerifyResult(
                                        verified: true,
                                        checkedUrl: fixed,
                                        message:
                                            'Updated to verified Live KRA Portal link!',
                                        receiptSnippet:
                                            qrVerifyResult!.receiptSnippet,
                                      );
                                    });
                                  },
                                  icon: const Icon(
                                    Icons.check_circle_outline,
                                    size: 16,
                                  ),
                                  label: const Text('Fix & Apply Working Link'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (sheetError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          sheetError!,
                          style: const TextStyle(color: AppTheme.danger, fontSize: 12),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const Key('btn_preview_etims_pdf'),
                              onPressed: () {
                                final draft = buildDraft();
                                final sum = KraTaxCalculator.computeInvoiceTaxSummary(
                                  draft,
                                  profile: profile,
                                );
                                onPreviewPdf(draft, sum);
                              },
                              icon: const Icon(Icons.picture_as_pdf_outlined),
                              label: Text(previewLabel),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              key: const Key('btn_save_invoice_tax'),
                              onPressed: () async {
                                final draft = buildDraft();
                                final sum = KraTaxCalculator.computeInvoiceTaxSummary(
                                  draft,
                                  profile: profile,
                                );
                                await onSave(draft, sum);
                                if (ctx.mounted) Navigator.of(ctx).pop();
                              },
                              icon: const Icon(Icons.save_outlined),
                              label: const Text('Save'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  @override
  State<KraTaxCenterScreen> createState() => _KraTaxCenterScreenState();
}

class _KraTaxCenterScreenState extends State<KraTaxCenterScreen> {
  static const int _pageSize = 20;
  final NumberFormat _moneyFmt = NumberFormat('#,##0.00');
  late String _selectedMonth;
  bool _monthlyEtimsMode = false;
  bool _showAllClients = false;
  int _dailyVisibleLimit = _pageSize;
  int _monthlyVisibleLimit = _pageSize;
  int _expenseVisibleLimit = _pageSize;

  @override
  void initState() {
    super.initState();
    _selectedMonth = DateFormat('yyyy-MM').format(DateTime.now());
    widget.vault.addListener(_onVaultChanged);
  }

  @override
  void dispose() {
    widget.vault.removeListener(_onVaultChanged);
    super.dispose();
  }

  void _onVaultChanged() {
    if (mounted) setState(() {});
  }

  KraOscuService get _oscu =>
      widget.oscuService ?? KraOscuService(supabase: SupabaseService());

  OcrConsensusService? _resolvedOcrService() {
    if (widget.ocrService != null) return widget.ocrService;
    try {
      return context.read<OcrConsensusService>();
    } catch (_) {
      return null;
    }
  }

  void _showSnack(String msg, {Color color = AppTheme.forestGreen}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: color),
    );
  }

  List<String> _monthOptions() {
    final months = <String>{_selectedMonth};
    for (final inv in widget.vault.invoices) {
      if (!inv.isDraft && inv.date.length >= 7) {
        months.add(inv.date.substring(0, 7));
      }
    }
    for (final exp in widget.vault.expenses) {
      if (!exp.isCapital && exp.date.length >= 7) {
        months.add(exp.date.substring(0, 7));
      }
    }
    final sorted = months.toList()..sort((a, b) => b.compareTo(a));
    return sorted;
  }

  Future<void> _openHelpGuide() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.82,
        minChildSize: 0.5,
        maxChildSize: 0.94,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppTheme.sageTint,
                    foregroundColor: AppTheme.forestGreen,
                    child: const Icon(Icons.help_outline),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'How KRA & eTIMS Tax Center Works',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.slateInk,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                children: [
                  const Text(
                    'Use this screen to give hotels and corporate clients KRA-compliant Tax Invoices with an eTIMS QR code, track monthly VAT, and export figures ready for iTax.',
                    style: TextStyle(fontSize: 13.5, color: AppTheme.slateInk),
                  ),
                  const SizedBox(height: 14),
                  _helpStepCard(
                    step: '1',
                    title: 'Set Up Town Treasure PIN & OSCU Once',
                    body:
                        'Tap Setup on the top card to save Town Treasure Limited’s 11-character KRA PIN, Branch ID (00), and OSCU settings. Once saved, your KRA PIN prints automatically on every invoice & statement PDF.',
                  ),
                  const SizedBox(height: 10),
                  _helpStepCard(
                    step: '2',
                    title: 'Daily OR Monthly Consolidated eTIMS QR',
                    body:
                        'Choose how each hotel bills under eTIMS Invoices:\n'
                        '• Daily (Per Invoice): Tap any single delivery invoice to mark Fresh Produce (No VAT) or 16% VAT and print an eTIMS QR on that invoice PDF.\n'
                        '• Monthly (By Hotel): Switch to Monthly (By Hotel) to combine a client’s full month deliveries into ONE consolidated eTIMS QR that prints directly onto their Monthly Statement PDF.',
                  ),
                  const SizedBox(height: 10),
                  _helpStepCard(
                    step: '3',
                    title: 'Check Missing Hotel KRA PINs',
                    body:
                        'If any corporate customer is missing a KRA PIN for the selected month, tap the yellow alert banner to save their PIN right from here so your iTax sheet is clean.',
                  ),
                  const SizedBox(height: 10),
                  _helpStepCard(
                    step: '4',
                    title: 'File Monthly Return Before the 20th',
                    body:
                        'Before the 20th of next month, review "Net VAT to Pay KRA", tap Expenses to record VAT you paid on supplies (this reduces VAT owed), then download the Tax Summary (PDF) or iTax Sheet (CSV).',
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const Key('btn_kra_help_got_it'),
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Got It'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _helpStepCard({
    required String step,
    required String title,
    required String body,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceSage,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: AppTheme.forestGreen,
            foregroundColor: Colors.white,
            child: Text(
              step,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: AppTheme.slateInk,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: const TextStyle(
                    fontSize: 12.8,
                    height: 1.4,
                    color: AppTheme.slateMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editCompanyTaxProfile() async {
    final profile = widget.vault.kraProfile;
    if (profile.isSetupPasswordProtected) {
      final pwCtrl = TextEditingController();
      String? lockErr;
      final unlocked = await showDialog<bool>(
        context: context,
        builder: (dCtx) => StatefulBuilder(
          builder: (dCtx, setDlgState) => AlertDialog(
            icon: const Icon(Icons.lock_outline, color: AppTheme.forestGreenDeep, size: 30),
            title: const Text('KRA Setup Protected'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Enter the Admin Setup Password to modify KRA PIN, VAT status, or eTIMS settings.',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pwCtrl,
                  obscureText: true,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: 'Admin Setup Password',
                    errorText: lockErr,
                  ),
                  onSubmitted: (_) {
                    if (profile.verifySetupPassword(pwCtrl.text)) {
                      Navigator.of(dCtx).pop(true);
                    } else {
                      setDlgState(() => lockErr = 'Incorrect password.');
                    }
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dCtx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (profile.verifySetupPassword(pwCtrl.text)) {
                    Navigator.of(dCtx).pop(true);
                  } else {
                    setDlgState(() => lockErr = 'Incorrect password.');
                  }
                },
                child: const Text('Unlock'),
              ),
            ],
          ),
        ),
      );
      pwCtrl.dispose();
      if (unlocked != true || !mounted) return;
    }

    var vatReg = profile.vatRegistered;
    var defaultRate = profile.defaultTaxRate;
    var defaultMode = profile.defaultVatMode;
    var oscuSandbox = profile.oscuSandbox;
    var lockSalt = profile.setupLockSalt;
    var lockHash = profile.setupLockHash;
    String? errorMsg;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          profile.sellerKraPin,
          profile.vatNumber,
          profile.cuSerialNumber,
          profile.etimsBranchId,
          profile.oscuRelayUrl.isNotEmpty
              ? profile.oscuRelayUrl
              : KraOscuService.defaultOscuRelayUrl,
        ],
        builder: (ctx, ctrls) {
          final pinCtrl = ctrls[0];
          final vatNoCtrl = ctrls[1];
          final cuSerialCtrl = ctrls[2];
          final branchCtrl = ctrls[3];
          final oscuUrlCtrl = ctrls[4];
          return StatefulBuilder(
            builder: (ctx, setSheetState) => Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                16,
                18,
                modalSheetBottomPadding(ctx, extra: 24),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Town Treasure KRA & OSCU Setup',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.slateInk,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Section 1: Business KRA Details
                    const Text(
                      '1. Business KRA Details',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: AppTheme.forestGreen,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('field_kra_seller_pin'),
                      controller: pinCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Company KRA PIN *',
                        hintText: 'e.g. P051234567X',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: vatNoCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'VAT Certificate No. (Optional)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Registered for VAT'),
                      subtitle: const Text('Supports both Fresh Produce (No VAT) & 16% VAT'),
                      value: vatReg,
                      onChanged: (v) => setSheetState(() => vatReg = v),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Default Tax for New Items',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Fresh Produce (No VAT)'),
                          selected: defaultRate == KraTaxRate.exempt,
                          onSelected: (_) => setSheetState(
                            () => defaultRate = KraTaxRate.exempt,
                          ),
                        ),
                        ChoiceChip(
                          label: const Text('16% VAT'),
                          selected: defaultRate == KraTaxRate.standard16,
                          onSelected: (_) => setSheetState(
                            () => defaultRate = KraTaxRate.standard16,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'How Item Prices Are Entered',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('VAT Already Included in Price'),
                          selected: defaultMode == KraVatMode.inclusive,
                          onSelected: (_) => setSheetState(
                            () => defaultMode = KraVatMode.inclusive,
                          ),
                        ),
                        ChoiceChip(
                          label: const Text('Add 16% VAT on Top'),
                          selected: defaultMode == KraVatMode.exclusive,
                          onSelected: (_) => setSheetState(
                            () => defaultMode = KraVatMode.exclusive,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),
                    const Divider(),
                    const SizedBox(height: 12),

                    // Section 2: eTIMS OSCU Online Setup
                    const Text(
                      '2. KRA eTIMS Online Connection (OSCU)',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: AppTheme.forestGreen,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Used to generate official eTIMS Tax Invoices and QR codes for company buyers.',
                      style: TextStyle(fontSize: 12, color: AppTheme.slateMuted),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: cuSerialCtrl,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              labelText: 'OSCU Device Serial',
                              hintText: 'Optional',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: branchCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Branch ID',
                              hintText: '00',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        oscuSandbox ? 'OSCU Mode: KRA Test (Sandbox)' : 'OSCU Mode: KRA Live',
                      ),
                      subtitle: const Text('Switch off when KRA approves live OSCU billing'),
                      value: oscuSandbox,
                      onChanged: (v) => setSheetState(() => oscuSandbox = v),
                    ),
                    TextField(
                      controller: oscuUrlCtrl,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'eTIMS OSCU Server Address',
                        hintText: KraOscuService.defaultOscuRelayUrl,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            final draftProf = profile.copyWith(
                              sellerKraPin: Restaurant.normalizeKraPin(pinCtrl.text),
                              cuSerialNumber: cuSerialCtrl.text.trim().toUpperCase(),
                              etimsBranchId: branchCtrl.text.trim().isEmpty
                                  ? '00'
                                  : branchCtrl.text.trim(),
                              oscuSandbox: oscuSandbox,
                              oscuRelayUrl: oscuUrlCtrl.text.trim(),
                            );
                            try {
                              await _oscu.initializeDevice(profile: draftProf);
                              _showSnack('OSCU device initialized with KRA.');
                            } catch (e) {
                              setSheetState(
                                () => errorMsg = UserFriendlyError.format(e),
                              );
                            }
                          },
                          icon: const Icon(Icons.link_outlined, size: 17),
                          label: const Text('Initialize OSCU Device'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final draftProf = profile.copyWith(
                              sellerKraPin: Restaurant.normalizeKraPin(pinCtrl.text),
                              cuSerialNumber: cuSerialCtrl.text.trim().toUpperCase(),
                              etimsBranchId: branchCtrl.text.trim().isEmpty
                                  ? '00'
                                  : branchCtrl.text.trim(),
                              oscuSandbox: oscuSandbox,
                              oscuRelayUrl: oscuUrlCtrl.text.trim(),
                            );
                            try {
                              await _oscu.syncProduceCategories(profile: draftProf);
                              _showSnack('Synced 6 KRA produce & tax categories.');
                            } catch (e) {
                              setSheetState(
                                () => errorMsg = UserFriendlyError.format(e),
                              );
                            }
                          },
                          icon: const Icon(Icons.category_outlined, size: 17),
                          label: const Text('Sync Produce Categories'),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: lockHash.isNotEmpty
                            ? AppTheme.sageTint
                            : const Color(0xFFFFF8E1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: lockHash.isNotEmpty
                              ? AppTheme.forestGreen
                              : AppTheme.warning,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            lockHash.isNotEmpty
                                ? Icons.lock_outline
                                : Icons.lock_open_outlined,
                            size: 18,
                            color: lockHash.isNotEmpty
                                ? AppTheme.forestGreenDeep
                                : AppTheme.warning,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  lockHash.isNotEmpty
                                      ? 'Setup Password Lock: ON'
                                      : 'Setup Password Lock: OFF',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  lockHash.isNotEmpty
                                      ? 'Admin password required before editing KRA settings.'
                                      : 'Set a password so settings cannot be changed by mistake.',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppTheme.slateMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              final p1 = TextEditingController();
                              final p2 = TextEditingController();
                              String? dlgErr;
                              final res = await showDialog<String>(
                                context: ctx,
                                builder: (dCtx) => StatefulBuilder(
                                  builder: (dCtx, setDlg) => AlertDialog(
                                    title: Text(
                                      lockHash.isNotEmpty
                                          ? 'Manage Setup Lock Password'
                                          : 'Set Admin Setup Password',
                                    ),
                                    content: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        TextField(
                                          controller: p1,
                                          obscureText: true,
                                          decoration: const InputDecoration(
                                            labelText: 'New Password (min 4 chars)',
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        TextField(
                                          controller: p2,
                                          obscureText: true,
                                          decoration: InputDecoration(
                                            labelText: 'Confirm Password',
                                            errorText: dlgErr,
                                          ),
                                        ),
                                      ],
                                    ),
                                    actions: [
                                      if (lockHash.isNotEmpty)
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            foregroundColor: AppTheme.danger,
                                          ),
                                          onPressed: () =>
                                              Navigator.of(dCtx).pop('remove'),
                                          child: const Text('Remove Lock'),
                                        ),
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.of(dCtx).pop(),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        onPressed: () {
                                          final v1 = p1.text.trim();
                                          final v2 = p2.text.trim();
                                          if (v1.length < 4) {
                                            setDlg(() => dlgErr =
                                                'Use at least 4 characters.');
                                            return;
                                          }
                                          if (v1 != v2) {
                                            setDlg(() => dlgErr =
                                                'Passwords do not match.');
                                            return;
                                          }
                                          Navigator.of(dCtx).pop('set:$v1');
                                        },
                                        child: const Text('Apply'),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                              p1.dispose();
                              p2.dispose();
                              if (res == 'remove') {
                                setSheetState(() {
                                  lockSalt = '';
                                  lockHash = '';
                                });
                              } else if (res != null && res.startsWith('set:')) {
                                final newSalt = KraCompanyProfile.generateSetupSalt();
                                final newHash = KraCompanyProfile.hashSetupPassword(
                                  res.substring(4),
                                  newSalt,
                                );
                                setSheetState(() {
                                  lockSalt = newSalt;
                                  lockHash = newHash;
                                });
                              }
                            },
                            child: Text(lockHash.isNotEmpty ? 'Change' : 'Set Lock'),
                          ),
                        ],
                      ),
                    ),

                    if (errorMsg != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        errorMsg!,
                        style: const TextStyle(color: AppTheme.danger, fontSize: 12.5),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('btn_save_kra_profile'),
                      onPressed: () async {
                        final pinNorm = Restaurant.normalizeKraPin(pinCtrl.text);
                        if (pinNorm.isNotEmpty && !Restaurant.isValidKraPin(pinNorm)) {
                          setSheetState(
                            () => errorMsg =
                                'Enter a valid 11-character KRA PIN (e.g. P051234567X).',
                          );
                          return;
                        }
                        final next = KraCompanyProfile(
                          sellerKraPin: pinNorm,
                          vatNumber: vatNoCtrl.text.trim().toUpperCase(),
                          vatRegistered: vatReg,
                          defaultTaxRate: defaultRate,
                          defaultVatMode: defaultMode,
                          cuSerialNumber: cuSerialCtrl.text.trim().toUpperCase(),
                          etimsBranchId: branchCtrl.text.trim().isEmpty
                              ? '00'
                              : branchCtrl.text.trim(),
                          oscuSandbox: oscuSandbox,
                          oscuRelayUrl: oscuUrlCtrl.text.trim(),
                          setupLockSalt: lockSalt,
                          setupLockHash: lockHash,
                        );
                        await widget.vault.saveKraProfile(next);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showSnack('Town Treasure KRA & OSCU settings saved.');
                      },
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Save Settings'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openInvoiceTaxSheet(Invoice invoice) {
    return KraTaxCenterScreen.showInvoiceEtimsSheet(
      context,
      vault: widget.vault,
      invoice: invoice,
      oscuService: _oscu,
      ocrService: _resolvedOcrService(),
      onFeedback: (msg, {isError = false}) => _showSnack(
        msg,
        color: isError ? AppTheme.danger : AppTheme.forestGreen,
      ),
    );
  }

  List<_MonthlyClientGroup> _buildMonthlyClientGroups(List<Invoice> monthInvoices) {
    final grouped = <String, List<Invoice>>{};
    final resolvedRestaurants = <String, Restaurant?>{};
    final displayNames = <String, String>{};
    final weekCodes = <String, String?>{};
    final periodLabels = <String, String>{};
    final monthLabel = DateFormat('MMM yyyy').format(
      DateTime.tryParse('$_selectedMonth-01') ?? DateTime.now(),
    );

    for (final inv in monthInvoices) {
      final res = Restaurant.resolveInvoiceRestaurant(
        inv,
        widget.vault.restaurants,
      );
      final rest = res.restaurant;
      if (!_showAllClients && rest?.etimsCadence == EtimsCadence.daily) {
        continue;
      }
      final isWeeklyClient = rest?.etimsCadence == EtimsCadence.weekly;
      final weekInfo = isWeeklyClient
          ? MonthlyClientEtims.weekBucketForDate(inv.date)
          : null;
      final keyId = MonthlyClientEtims.buildId(
        _selectedMonth,
        rest,
        inv.restaurantName,
        weekInfo?.code,
      );
      grouped.putIfAbsent(keyId, () => []).add(inv);
      resolvedRestaurants[keyId] ??= rest;
      displayNames[keyId] ??= rest?.name ?? inv.restaurantName;
      weekCodes[keyId] = weekInfo?.code;
      periodLabels[keyId] = weekInfo != null
          ? '${weekInfo.label} $monthLabel'
          : monthLabel;
    }

    final result = <_MonthlyClientGroup>[];
    for (final entry in grouped.entries) {
      final invs = entry.value..sort((a, b) => a.date.compareTo(b.date));
      final rest = resolvedRestaurants[entry.key];
      final name = displayNames[entry.key] ?? 'Client';
      final wCode = weekCodes[entry.key];
      final pLabel = periodLabels[entry.key] ?? monthLabel;
      final totalSell = invs.fold<double>(0, (s, i) => s + i.totalSell);
      final existing = widget.vault.settings.findMonthlyEtims(
        _selectedMonth,
        rest,
        fallbackName: name,
        weekCode: wCode,
      );
      result.add(
        _MonthlyClientGroup(
          keyId: entry.key,
          clientName: name,
          restaurant: rest,
          invoices: invs,
          totalSell: totalSell,
          existingEtims: existing,
          weekCode: wCode,
          periodLabel: pLabel,
        ),
      );
    }
    result.sort((a, b) {
      final byTotal = b.totalSell.compareTo(a.totalSell);
      if (a.clientName == b.clientName) {
        return (a.weekCode ?? '').compareTo(b.weekCode ?? '');
      }
      return byTotal;
    });
    return result;
  }

  Future<void> _openMonthlyClientEtimsSheet(_MonthlyClientGroup group) async {
    final profile = widget.vault.kraProfile;
    final existing = group.existingEtims;
    final isWeekly = group.isWeekly;
    final consolidatedItems = <InvoiceLineItem>[];
    var dailyFiscalizedCount = 0;

    for (final inv in group.invoices) {
      if (inv.isFiscalized) dailyFiscalizedCount++;
      if (inv.items.isEmpty) {
        final desc = 'Delivery ${inv.number} (${inv.date})';
        final key = '${consolidatedItems.length}:$desc';
        consolidatedItems.add(
          InvoiceLineItem(
            desc: desc,
            qty: 1,
            buyPrice: 0,
            sellPrice: inv.totalSell,
            total: inv.totalSell,
            taxRate: existing?.lineTaxRates[key] ?? KraTaxRate.exempt.code,
          ),
        );
      } else {
        for (final item in inv.items) {
          final desc = '${inv.number} · ${item.desc}';
          final key = '${consolidatedItems.length}:$desc';
          consolidatedItems.add(
            item.copyWith(
              desc: desc,
              taxRate: existing?.lineTaxRates[key] ?? item.taxRate,
            ),
          );
        }
      }
    }

    final yrMonthCompact = _selectedMonth.replaceAll('-', '');
    final docPrefix = isWeekly ? 'WK-${group.weekCode ?? 'W1'}' : 'STMT';
    final periodLastDate = group.invoices.isNotEmpty
        ? group.invoices.last.date
        : '$_selectedMonth-28';
    final consolidatedTemplate = Invoice(
      id: group.keyId,
      number: '$docPrefix-$yrMonthCompact-${group.keyId.hashCode.abs() % 10000}',
      restaurantId: group.restaurant?.id ?? '',
      restaurantName: group.clientName,
      date: periodLastDate,
      items: consolidatedItems,
      totalSell: group.totalSell,
      vatMode: existing?.vatMode ?? profile.defaultVatMode.code,
      cuInvoiceNumber: existing?.cuInvoiceNumber ?? '',
      etimsRcptSign: existing?.rcptSign ?? '',
      etimsQrData: existing?.qrCodeUrl ?? '',
      etimsSdcDateTime: existing?.sdcDateTime ?? '',
      etimsIntrData: existing?.intrData ?? '',
      etimsInvcNo: existing?.invcNo,
      etimsCreditNoteCuNo: existing?.creditNoteCuNo,
      etimsCreditNoteQrData: existing?.creditNoteQrUrl,
      etimsCreditNoteAt: existing?.creditNoteAt,
    );

    MonthlyClientEtims toMonthlyRecord(
      Invoice draft,
      KraInvoiceTaxSummary taxSummary,
    ) {
      final lineRates = <String, String>{};
      for (var i = 0; i < draft.items.length; i++) {
        final it = draft.items[i];
        if (it.taxRate != null && it.taxRate!.isNotEmpty) {
          lineRates['$i:${it.desc}'] = it.taxRate!;
        }
      }
      return MonthlyClientEtims(
        id: group.keyId,
        month: _selectedMonth,
        restaurantId: group.restaurant?.id ?? '',
        restaurantName: group.clientName,
        periodType: isWeekly ? 'weekly' : 'monthly',
        periodLabel: group.periodLabel,
        cuInvoiceNumber: (draft.cuInvoiceNumber ?? '').trim(),
        rcptSign: (draft.etimsRcptSign ?? '').trim(),
        qrCodeUrl: (draft.etimsQrData ?? '').trim(),
        vatMode: draft.vatMode ?? KraVatMode.inclusive.code,
        totalAmount: taxSummary.grandTotalWithVat,
        exemptAmount: taxSummary.exemptTotal,
        taxableNetAmount: taxSummary.taxableNetTotal,
        outputVatAmount: taxSummary.outputVatTotal,
        invoiceIds: group.invoices.map((i) => i.id).toList(),
        invcNo: draft.etimsInvcNo,
        sdcDateTime: draft.etimsSdcDateTime ?? '',
        intrData: draft.etimsIntrData ?? '',
        lineTaxRates: lineRates,
        creditNoteCuNo: (draft.etimsCreditNoteCuNo ?? existing?.creditNoteCuNo ?? '').trim(),
        creditNoteQrUrl: (draft.etimsCreditNoteQrData ?? existing?.creditNoteQrUrl ?? '').trim(),
        creditNoteAt: draft.etimsCreditNoteAt ?? existing?.creditNoteAt,
        updatedAt: DateTime.now().toUtc().toIso8601String(),
      );
    }

    final cadenceLabel = isWeekly ? 'Weekly eTIMS' : 'Monthly eTIMS';
    final canCreditNote = existing != null &&
        existing.isFiscalized &&
        (existing.invcNo ?? 0) > 0 &&
        !existing.hasCreditNote;

    await KraTaxCenterScreen._showEtimsEditorSheet(
      context,
      vault: widget.vault,
      oscu: _oscu,
      ocrService: _resolvedOcrService(),
      sheetTitle: '$cadenceLabel — ${group.clientName}',
      sheetSubtitle: '${group.invoices.length} deliveries · ${group.periodLabel}',
      initialInvoice: consolidatedTemplate,
      resolvedBuyer: group.restaurant,
      previewLabel: isWeekly ? 'Preview Weekly PDF' : 'Preview Statement',
      canIssueCreditNote: canCreditNote,
      warningBanner: dailyFiscalizedCount > 0
          ? 'Heads up: $dailyFiscalizedCount invoice(s) for ${group.clientName} already have Daily eTIMS issued. Issuing $cadenceLabel for the same sales may double-report revenue to KRA.'
          : null,
      onCreditNoteIssued: (origDraft, cnResult) async {
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final taxSummary = KraTaxCalculator.computeInvoiceTaxSummary(
          origDraft,
          profile: profile,
        );
        final updatedRec = toMonthlyRecord(origDraft, taxSummary).copyWith(
          creditNoteCuNo: cnResult.cuInvoiceNumber,
          creditNoteQrUrl: cnResult.qrCodeUrl,
          creditNoteAt: nowIso,
          updatedAt: nowIso,
        );
        await widget.vault.saveMonthlyEtimsRecord(updatedRec);
        _showSnack(
          'Credit Note ${cnResult.cuInvoiceNumber} issued for ${group.clientName} (${group.periodLabel}).',
        );
      },
      onPreviewPdf: (draft, taxSummary) {
        if (isWeekly) {
          AppPrintHelper.openPreview(
            context,
            document: PrintableDocument(
              title: 'Weekly eTIMS — ${group.clientName} (${group.periodLabel})',
              filename:
                  'Weekly_eTIMS_${group.clientName}_${_selectedMonth}_${group.weekCode ?? 'W1'}.pdf',
              supportsThermalRoll: false,
              buildPdf: (format) => InvoicePdfBuilder.buildPdfBytes(
                invoice: draft,
                restaurant: group.restaurant,
                settings: widget.vault.settings,
                pageFormat: format,
              ),
            ),
          );
          return;
        }
        final rest = group.restaurant ??
            Restaurant(id: group.keyId, name: group.clientName);
        final stmt = ReportsViewModel(vault: widget.vault).buildStatement(
          rest,
          _selectedMonth,
        );
        final previewRecord = toMonthlyRecord(draft, taxSummary);
        final currentRecords = List<MonthlyClientEtims>.from(
          widget.vault.monthlyEtimsRecords,
        )..removeWhere((r) => r.id == previewRecord.id);
        currentRecords.insert(0, previewRecord);
        final previewSettings =
            widget.vault.settings.withMonthlyEtims(currentRecords);

        AppPrintHelper.openPreview(
          context,
          document: PrintableDocument(
            title: 'Statement — ${group.clientName}',
            filename: 'Statement_${group.clientName}_$_selectedMonth.pdf',
            supportsThermalRoll: false,
            buildPdf: (_) => StatementPdfBuilder.buildPdfBytes(
              stmt,
              settings: previewSettings,
            ),
          ),
        );
      },
      onSave: (draft, taxSummary) async {
        final taxableNames = draft.items
            .where((it) => KraTaxRate.fromCode(it.taxRate) == KraTaxRate.standard16)
            .map((it) => it.desc);
        await widget.vault.learnTaxableKeywords(taxableNames);
        await widget.vault.saveMonthlyEtimsRecord(
          toMonthlyRecord(draft, taxSummary),
        );
        _showSnack(
          'Saved $cadenceLabel QR for ${group.clientName} (${group.periodLabel}).',
        );
      },
    );
  }

  Future<void> _assignClientKraPin(Invoice invoice) async {
    final rest = Restaurant.resolveInvoiceRestaurant(
      invoice,
      widget.vault.restaurants,
    ).restaurant;
    if (rest == null) {
      _showSnack(
        'Link this invoice to a saved restaurant client first.',
        color: AppTheme.warning,
      );
      return;
    }

    String? errorMsg;

    await showDialog<void>(
      context: context,
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [rest.kraPin],
        builder: (ctx, ctrls) {
          final ctrl = ctrls[0];
          return StatefulBuilder(
            builder: (ctx, setDialogState) => AlertDialog(
              title: Text('KRA PIN — ${rest.name}'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: ctrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Customer KRA PIN',
                      hintText: 'e.g. P051234567X',
                    ),
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorMsg!,
                      style: const TextStyle(color: AppTheme.danger, fontSize: 12),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    final pin = Restaurant.normalizeKraPin(ctrl.text);
                    if (pin.isEmpty || !Restaurant.isValidKraPin(pin)) {
                      setDialogState(
                        () => errorMsg = 'Enter a valid 11-character KRA PIN (e.g. P051234567X).',
                      );
                      return;
                    }
                    final list = List<Restaurant>.from(widget.vault.restaurants);
                    final idx = list.indexWhere((r) => r.id == rest.id);
                    if (idx >= 0) {
                      list[idx] = rest.copyWith(
                        kraPin: pin,
                        updatedAt: DateTime.now().toUtc().toIso8601String(),
                      );
                      await widget.vault.setRestaurants(list);
                    }
                    if (ctx.mounted) Navigator.of(ctx).pop();
                    _showSnack('Saved KRA PIN for ${rest.name}.');
                  },
                  child: const Text('Save PIN'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _editExpenseInputVat(Expense exp) async {
    String? errorMsg;

    await showDialog<void>(
      context: context,
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          exp.supplierName ?? '',
          exp.supplierKraPin ?? '',
          exp.supplierCuInvoiceNumber ?? '',
          (exp.inputVatAmount ?? 0) > 0
              ? exp.inputVatAmount!.toStringAsFixed(2)
              : '',
        ],
        builder: (ctx, ctrls) {
          final supplierNameCtrl = ctrls[0];
          final pinCtrl = ctrls[1];
          final cuCtrl = ctrls[2];
          final vatCtrl = ctrls[3];
          return StatefulBuilder(
            builder: (ctx, setDialogState) => AlertDialog(
              title: Text('VAT Paid — ${exp.desc}'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Expense Total: KES ${_moneyFmt.format(exp.amount)}',
                      style: const TextStyle(fontSize: 12.5, color: AppTheme.slateMuted),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: supplierNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Supplier Name (for iTax)',
                        hintText: 'e.g. Wakulima Traders Ltd',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: pinCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Supplier KRA PIN',
                        hintText: 'e.g. P051234567X',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: cuCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Supplier eTIMS CU Invoice No.',
                        hintText: 'Required for iTax Input VAT claim',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: vatCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'VAT Paid (KES)',
                        suffixIcon: TextButton(
                          onPressed: () {
                            final est = (exp.amount * 16 / 116);
                            setDialogState(() => vatCtrl.text = est.toStringAsFixed(2));
                          },
                          child: const Text('16%'),
                        ),
                      ),
                    ),
                    if (errorMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorMsg!,
                        style: const TextStyle(color: AppTheme.danger, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    final pin = Restaurant.normalizeKraPin(pinCtrl.text);
                    if (pin.isNotEmpty && !Restaurant.isValidKraPin(pin)) {
                      setDialogState(
                        () => errorMsg = 'Enter a valid 11-character Supplier KRA PIN.',
                      );
                      return;
                    }
                    final vatVal = double.tryParse(vatCtrl.text.trim()) ?? 0;
                    final list = List<Expense>.from(widget.vault.expenses);
                    final idx = list.indexWhere((e) => e.id == exp.id);
                    if (idx >= 0) {
                      list[idx] = exp.copyWith(
                        supplierName: supplierNameCtrl.text.trim(),
                        supplierKraPin: pin,
                        supplierCuInvoiceNumber: cuCtrl.text.trim().toUpperCase(),
                        inputVatAmount: vatVal,
                        updatedAt: DateTime.now().toUtc().toIso8601String(),
                      );
                      await widget.vault.setExpenses(list);
                    }
                    if (ctx.mounted) Navigator.of(ctx).pop();
                    _showSnack('Updated expense VAT record.');
                  },
                  child: const Text('Save'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<Uint8List> _buildVat3ReturnPdf(KraMonthlyVat3Summary summary) async {
    final profile = widget.vault.kraProfile;
    final monthInvoices = widget.vault.invoices
        .where((inv) => !inv.isDraft && inv.date.startsWith(_selectedMonth))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final monthExpenses = widget.vault.expenses
        .where((e) => !e.isCapital && e.date.startsWith(_selectedMonth) && (e.inputVatAmount ?? 0) > 0)
        .toList();

    final doc = pw.Document(
      title: 'KRA Monthly Tax Report $_selectedMonth',
      author: 'Town Treasure Limited',
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'TOWN TREASURE LIMITED',
                    style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColor.fromInt(0xFF166534),
                    ),
                  ),
                  pw.Text(
                    'Monthly KRA Tax Summary ($_selectedMonth)',
                    style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
                  ),
                  if (profile.normalizedSellerPin.isNotEmpty)
                    pw.Text(
                      'Company PIN: ${profile.normalizedSellerPin}',
                      style: const pw.TextStyle(fontSize: 9.5),
                    ),
                ],
              ),
              pw.Text(
                'File before: ${DateFormat('dd MMM yyyy').format(summary.filingDeadline)}',
                style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
              ),
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColor.fromInt(0xFFDFE7DF)),
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                _pdfStatRow('Fresh Produce Sales (No VAT)', 'KES ${_moneyFmt.format(summary.exemptSalesTotal)}'),
                _pdfStatRow('Taxable Goods Sales (Net 16%)', 'KES ${_moneyFmt.format(summary.taxableNetSalesTotal)}'),
                _pdfStatRow('VAT Collected on Sales', 'KES ${_moneyFmt.format(summary.outputVatTotal)}'),
                _pdfStatRow('VAT Paid on Purchases', 'KES ${_moneyFmt.format(summary.inputVatTotal)}'),
                if (summary.creditNoteCount > 0)
                  _pdfStatRow(
                    'Credit Notes Reversed (${summary.creditNoteCount})',
                    'KES -${_moneyFmt.format(summary.creditNoteTotal)}',
                  ),
                pw.Divider(),
                _pdfStatRow(
                  summary.netVatPayable >= 0 ? 'Net VAT to Pay KRA' : 'VAT Credit Carried Forward',
                  'KES ${_moneyFmt.format(summary.netVatPayable.abs())}',
                  bold: true,
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Invoices (${monthInvoices.length})',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF313A43)),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headers: ['Date', 'Inv No.', 'Client', 'Client PIN', 'No VAT', 'Net 16%', 'VAT 16%', 'CU Inv'],
            data: monthInvoices.map((inv) {
              final rest = Restaurant.resolveInvoiceRestaurant(inv, widget.vault.restaurants).restaurant;
              final tax = KraTaxCalculator.computeInvoiceTaxSummary(inv, profile: profile);
              return [
                inv.date,
                inv.number,
                rest?.name ?? inv.restaurantName,
                Restaurant.normalizeKraPin(rest?.kraPin),
                _moneyFmt.format(tax.exemptTotal),
                _moneyFmt.format(tax.taxableNetTotal),
                _moneyFmt.format(tax.outputVatTotal),
                inv.cuInvoiceNumber ?? '',
              ];
            }).toList(),
          ),
          if (monthExpenses.isNotEmpty) ...[
            pw.SizedBox(height: 14),
            pw.Text(
              'Purchases with VAT Paid (${monthExpenses.length})',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF166534)),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headers: ['Date', 'Supplier PIN', 'Description', 'Amount', 'VAT Paid'],
              data: monthExpenses.map((e) => [
                e.date,
                e.supplierKraPin ?? '',
                e.desc,
                _moneyFmt.format(e.amount),
                _moneyFmt.format(e.inputVatAmount ?? 0),
              ]).toList(),
            ),
          ],
        ],
      ),
    );
    return doc.save();
  }

  pw.Widget _pdfStatRow(String label, String value, {bool bold = false}) {
    final style = pw.TextStyle(
      fontSize: bold ? 10.5 : 9.5,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [pw.Text(label, style: style), pw.Text(value, style: style)],
      ),
    );
  }

  String _csvEsc(String v) => '"${v.replaceAll('"', '""')}"';

  Future<void> _exportItaxCsv() async {
    final profile = widget.vault.kraProfile;
    final monthInvoices = widget.vault.invoices
        .where((inv) => !inv.isDraft && inv.date.startsWith(_selectedMonth))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final monthlyRecs = widget.vault.monthlyEtimsRecords
        .where((r) => r.month == _selectedMonth && r.isFiscalized)
        .toList();
    final monthlyByInvId = <String, MonthlyClientEtims>{};
    for (final rec in monthlyRecs) {
      for (final id in rec.invoiceIds) {
        monthlyByInvId[id] = rec;
      }
    }

    final vatSalesBuf = StringBuffer(
      'PIN of Purchaser,Name of Purchaser,ETR/CU Invoice Date,CU Invoice Number,Description of Goods/Services,Taxable Value (KES),VAT Amount (KES)\n',
    );
    final exemptSalesBuf = StringBuffer(
      'PIN of Purchaser,Name of Purchaser,Invoice Date,Document / CU No,Description,Exempt Value (KES)\n',
    );
    final purchasesBuf = StringBuffer(
      'PIN of Supplier,Name of Supplier,Invoice Date,Supplier eTIMS CU No,Description,Taxable Value (KES),Input VAT Claimed (KES)\n',
    );

    final handledMonthlyIds = <String>{};
    var hasVatSales = false;
    var hasExemptSales = false;

    for (final inv in monthInvoices) {
      final rest = Restaurant.resolveInvoiceRestaurant(inv, widget.vault.restaurants).restaurant;
      final pin = Restaurant.normalizeKraPin(rest?.kraPin);
      final name = rest?.name ?? inv.restaurantName;

      final hasDailyExplicit = inv.isFiscalized ||
          inv.items.any((it) => KraTaxRate.fromCode(it.taxRate) == KraTaxRate.standard16);
      final monthlyRec = monthlyByInvId[inv.id];

      if (!hasDailyExplicit && monthlyRec != null) {
        if (handledMonthlyIds.add(monthlyRec.id)) {
          if (monthlyRec.taxableNetAmount > 0 || monthlyRec.outputVatAmount > 0) {
            hasVatSales = true;
            vatSalesBuf.writeln([
              _csvEsc(pin),
              _csvEsc(monthlyRec.restaurantName),
              _csvEsc('$_selectedMonth-28'),
              _csvEsc(monthlyRec.cuInvoiceNumber),
              _csvEsc('Consolidated Monthly Taxable Supplies'),
              monthlyRec.taxableNetAmount.toStringAsFixed(2),
              monthlyRec.outputVatAmount.toStringAsFixed(2),
            ].join(','));
          }
          if (monthlyRec.exemptAmount > 0) {
            hasExemptSales = true;
            exemptSalesBuf.writeln([
              _csvEsc(pin),
              _csvEsc(monthlyRec.restaurantName),
              _csvEsc('$_selectedMonth-28'),
              _csvEsc(monthlyRec.cuInvoiceNumber),
              _csvEsc('Consolidated Monthly Fresh Produce'),
              monthlyRec.exemptAmount.toStringAsFixed(2),
            ].join(','));
          }
        }
        continue;
      }

      final tax = KraTaxCalculator.computeInvoiceTaxSummary(inv, profile: profile);
      if (tax.taxableNetTotal > 0 || tax.outputVatTotal > 0) {
        hasVatSales = true;
        vatSalesBuf.writeln([
          _csvEsc(pin),
          _csvEsc(name),
          _csvEsc(inv.date),
          _csvEsc(inv.cuInvoiceNumber ?? inv.number),
          _csvEsc('Invoice ${inv.number} Taxable Goods'),
          tax.taxableNetTotal.toStringAsFixed(2),
          tax.outputVatTotal.toStringAsFixed(2),
        ].join(','));
      }
      if (tax.exemptTotal > 0 || tax.zeroRatedTotal > 0) {
        hasExemptSales = true;
        exemptSalesBuf.writeln([
          _csvEsc(pin),
          _csvEsc(name),
          _csvEsc(inv.date),
          _csvEsc(inv.cuInvoiceNumber ?? inv.number),
          _csvEsc('Invoice ${inv.number} Fresh Produce'),
          (tax.exemptTotal + tax.zeroRatedTotal).toStringAsFixed(2),
        ].join(','));
      }
    }

    var hasPurchases = false;
    for (final exp in widget.vault.expenses.where(
      (e) => !e.isCapital && e.date.startsWith(_selectedMonth) && (e.inputVatAmount ?? 0) > 0,
    )) {
      hasPurchases = true;
      final vat = exp.inputVatAmount ?? 0;
      purchasesBuf.writeln([
        _csvEsc(exp.supplierKraPin ?? ''),
        _csvEsc(exp.supplierName?.isNotEmpty == true ? exp.supplierName! : exp.desc),
        _csvEsc(exp.date),
        _csvEsc(exp.supplierCuInvoiceNumber ?? ''),
        _csvEsc(exp.desc),
        (exp.amount - vat).clamp(0, exp.amount).toStringAsFixed(2),
        vat.toStringAsFixed(2),
      ].join(','));
    }

    final dir = await getTemporaryDirectory();
    final files = <XFile>[];
    if (hasVatSales) {
      final f = File('${dir.path}/TownTreasure_iTax_Sales_16VAT_$_selectedMonth.csv');
      await f.writeAsString(vatSalesBuf.toString(), flush: true);
      files.add(XFile(f.path));
    }
    if (hasExemptSales || files.isEmpty) {
      final f = File('${dir.path}/TownTreasure_iTax_Sales_Exempt_$_selectedMonth.csv');
      await f.writeAsString(exemptSalesBuf.toString(), flush: true);
      files.add(XFile(f.path));
    }
    if (hasPurchases) {
      final f = File('${dir.path}/TownTreasure_iTax_Purchases_$_selectedMonth.csv');
      await f.writeAsString(purchasesBuf.toString(), flush: true);
      files.add(XFile(f.path));
    }

    await AppLockGuard.runWithoutRelock(
      () => Share.shareXFiles(
        files,
        subject: 'KRA iTax VAT3 Pack ($_selectedMonth)',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.vault.kraProfile;
    final months = _monthOptions();
    final summary = KraTaxCalculator.computeMonthlySummary(
      monthYm: _selectedMonth,
      invoices: widget.vault.invoices,
      expenses: widget.vault.expenses,
      restaurants: widget.vault.restaurants,
      profile: profile,
      monthlyEtimsRecords: widget.vault.monthlyEtimsRecords,
    );
    final monthInvoices = widget.vault.invoices
        .where((inv) => !inv.isDraft && inv.date.startsWith(_selectedMonth))
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final dailyVisibleInvoices = _showAllClients
        ? monthInvoices
        : monthInvoices.where((inv) {
            final rest = Restaurant.resolveInvoiceRestaurant(
              inv,
              widget.vault.restaurants,
            ).restaurant;
            return rest?.etimsCadence != EtimsCadence.monthly &&
                rest?.etimsCadence != EtimsCadence.weekly;
          }).toList();
    final monthlyGroups = _buildMonthlyClientGroups(monthInvoices);
    final monthExpenses = widget.vault.expenses
        .where((e) => !e.isCapital && e.date.startsWith(_selectedMonth))
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    return Scaffold(
      backgroundColor: AppTheme.surfaceSage,
      appBar: AppBar(
        title: const Text('KRA & eTIMS Tax'),
        actions: [
          IconButton(
            key: const Key('btn_kra_help'),
            tooltip: 'How KRA & eTIMS Works',
            onPressed: _openHelpGuide,
            icon: const Icon(Icons.help_outline),
          ),
          IconButton(
            key: const Key('btn_edit_kra_profile'),
            tooltip: profile.isSetupPasswordProtected
                ? 'Tax & OSCU Setup (Locked)'
                : 'Tax & OSCU Setup',
            onPressed: _editCompanyTaxProfile,
            icon: Icon(
              profile.isSetupPasswordProtected
                  ? Icons.lock_outline
                  : Icons.tune,
            ),
          ),
        ],
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollUpdateNotification ||
              notification is OverscrollNotification) {
            final m = notification.metrics;
            if (m.axis == Axis.vertical && m.pixels >= m.maxScrollExtent - 320) {
              var changed = false;
              if (!_monthlyEtimsMode &&
                  _dailyVisibleLimit < dailyVisibleInvoices.length) {
                _dailyVisibleLimit = math.min(
                  dailyVisibleInvoices.length,
                  _dailyVisibleLimit + _pageSize,
                );
                changed = true;
              } else if (_monthlyEtimsMode &&
                  _monthlyVisibleLimit < monthlyGroups.length) {
                _monthlyVisibleLimit = math.min(
                  monthlyGroups.length,
                  _monthlyVisibleLimit + _pageSize,
                );
                changed = true;
              } else if (profile.vatRegistered &&
                  _expenseVisibleLimit < monthExpenses.length) {
                _expenseVisibleLimit = math.min(
                  monthExpenses.length,
                  _expenseVisibleLimit + _pageSize,
                );
                changed = true;
              }
              if (changed) setState(() {});
            }
          }
          return false;
        },
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            14,
            14,
            14,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
        children: [
          // 1. Clean Business Tax & OSCU Banner
          Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: AppTheme.sageTint,
                foregroundColor: AppTheme.forestGreenDeep,
                child: const Icon(Icons.verified_outlined),
              ),
              title: Text(
                profile.hasValidSellerPin
                    ? 'Company PIN: ${profile.normalizedSellerPin}'
                    : 'Set Town Treasure KRA PIN',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '${profile.vatRegistered ? 'VAT Registered' : 'Non-VAT'} · OSCU ${profile.oscuSandbox ? 'Test' : 'Live'}${profile.cuSerialNumber.isNotEmpty ? ' · ${profile.cuSerialNumber}' : ''}',
                style: const TextStyle(fontSize: 12, color: AppTheme.slateMuted),
              ),
              trailing: TextButton.icon(
                onPressed: _editCompanyTaxProfile,
                icon: Icon(
                  profile.isSetupPasswordProtected
                      ? Icons.lock_outline
                      : Icons.tune,
                  size: 16,
                ),
                label: const Text('Setup'),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // 2. Month Picker + Deadline
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedMonth,
                  decoration: const InputDecoration(
                    labelText: 'Month',
                    prefixIcon: Icon(Icons.calendar_month_outlined),
                    isDense: true,
                  ),
                  items: months
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _selectedMonth = v;
                        _dailyVisibleLimit = _pageSize;
                        _monthlyVisibleLimit = _pageSize;
                        _expenseVisibleLimit = _pageSize;
                      });
                    }
                  },
                ),
              ),
              if (profile.vatRegistered) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.warningSurface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text(
                        'FILE BEFORE',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.warning,
                        ),
                      ),
                      Text(
                        DateFormat('dd MMM yyyy').format(summary.filingDeadline),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                          color: AppTheme.slateInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),

          // 3. Monthly Tax Summary Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    profile.vatRegistered
                        ? 'Monthly Tax Summary'
                        : 'Monthly eTIMS Sales Summary',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.slateInk,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (profile.vatRegistered) ...[
                    _statLine('Fresh Produce (No VAT)', summary.exemptSalesTotal),
                    _statLine('16% VAT Goods (Net)', summary.taxableNetSalesTotal),
                    _statLine('VAT Collected on Sales', summary.outputVatTotal,
                        color: AppTheme.info),
                    _statLine('VAT Paid on Purchases', summary.inputVatTotal,
                        color: AppTheme.forestGreen),
                    const Divider(),
                    _statLine(
                      summary.netVatPayable >= 0
                          ? 'Net VAT to Pay KRA'
                          : 'VAT Credit Balance',
                      summary.netVatPayable.abs(),
                      bold: true,
                      color: summary.netVatPayable > 0
                          ? AppTheme.danger
                          : AppTheme.forestGreenDeep,
                    ),
                  ] else ...[
                    _statLine(
                      'Total Sales (${summary.invoiceCount} active invoices)',
                      summary.exemptSalesTotal + summary.zeroRatedSalesTotal,
                      bold: true,
                    ),
                  ],
                  if (summary.creditNoteCount > 0) ...[
                    const SizedBox(height: 2),
                    _statLine(
                      'Credit Notes Reversed (${summary.creditNoteCount})',
                      -summary.creditNoteTotal,
                      color: AppTheme.danger,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('btn_export_vat3_pdf'),
                          onPressed: () {
                            AppPrintHelper.openPreview(
                              context,
                              document: PrintableDocument(
                                title: 'Tax Summary ($_selectedMonth)',
                                filename: 'KRA_Summary_$_selectedMonth.pdf',
                                supportsThermalRoll: false,
                                buildPdf: (_) => _buildVat3ReturnPdf(summary),
                              ),
                            );
                          },
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                          label: const Text('Tax Summary PDF'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('btn_export_itax_csv'),
                          onPressed: _exportItaxCsv,
                          icon: const Icon(Icons.table_chart_outlined),
                          label: const Text('iTax CSV'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // 4. Missing Hotel/Company KRA PINs
          if (summary.invoicesMissingClientPin.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              color: AppTheme.warningSurface,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${summary.invoicesMissingClientPin.length} Client(s) Missing KRA PIN',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.warning,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Tap an invoice below to add the hotel or company KRA PIN:',
                      style: TextStyle(fontSize: 12, color: AppTheme.slateInk),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: summary.invoicesMissingClientPin
                          .take(6)
                          .map(
                            (inv) => ActionChip(
                              label: Text('${inv.number} · ${inv.restaurantName}'),
                              onPressed: () => _assignClientKraPin(inv),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // 5. eTIMS Invoices List — Daily (Per Invoice) or Monthly (Consolidated by Hotel)
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'eTIMS QR & VAT Billing',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.slateInk,
                  ),
                ),
              ),
              FilterChip(
                label: const Text('Show All', style: TextStyle(fontSize: 11.5)),
                selected: _showAllClients,
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() => _showAllClients = v),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            key: const Key('segmented_etims_cadence'),
            segments: [
              ButtonSegment<bool>(
                value: false,
                icon: const Icon(Icons.receipt_long_outlined, size: 17),
                label: Text('Daily (${dailyVisibleInvoices.length})'),
              ),
              ButtonSegment<bool>(
                value: true,
                icon: const Icon(Icons.apartment_outlined, size: 17),
                label: Text('Weekly / Monthly (${monthlyGroups.length})'),
              ),
            ],
            selected: {_monthlyEtimsMode},
            onSelectionChanged: (sel) {
              setState(() {
                _monthlyEtimsMode = sel.first;
                _dailyVisibleLimit = _pageSize;
                _monthlyVisibleLimit = _pageSize;
              });
            },
          ),
          const SizedBox(height: 10),
          if (!_monthlyEtimsMode) ...[
            if (dailyVisibleInvoices.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No daily-billed invoices for this month.'),
                ),
              )
            else ...[
              ...dailyVisibleInvoices.take(_dailyVisibleLimit).map((inv) {
                final tax = KraTaxCalculator.computeInvoiceTaxSummary(
                  inv,
                  profile: profile,
                );
                final hasQr = (inv.etimsQrData ?? '').trim().isNotEmpty;
                return RepaintBoundary(
                  key: ValueKey('kra_inv_wrap_${inv.id}'),
                  child: Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      key: Key('kra_inv_${inv.id}'),
                      onTap: () => _openInvoiceTaxSheet(inv),
                      title: Text(
                        '${inv.number} · ${inv.restaurantName}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        [
                          if (hasQr) 'eTIMS QR Ready',
                          if (inv.hasCreditNote) 'Reversed (CN: ${inv.etimsCreditNoteCuNo})',
                          if (!hasQr && inv.cuInvoiceNumber?.isNotEmpty == true)
                            'CU: ${inv.cuInvoiceNumber}',
                          if (profile.vatRegistered && tax.outputVatTotal > 0)
                            'VAT: KES ${_moneyFmt.format(tax.outputVatTotal)}'
                          else
                            'Produce (No VAT): KES ${_moneyFmt.format(tax.exemptTotal)}',
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          color: hasQr ? AppTheme.forestGreen : AppTheme.slateMuted,
                          fontWeight: hasQr ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                      trailing: Icon(
                        hasQr ? Icons.qr_code_2 : Icons.edit_note_outlined,
                        color: hasQr ? AppTheme.forestGreen : AppTheme.slateMuted,
                      ),
                    ),
                  ),
                );
              }),
              if (_dailyVisibleLimit < dailyVisibleInvoices.length)
                LazyLoadMoreFooter(
                  visibleCount: _dailyVisibleLimit,
                  totalCount: dailyVisibleInvoices.length,
                  itemLabel: 'invoices',
                  onLoadMore: () => setState(() {
                    _dailyVisibleLimit = math.min(
                      dailyVisibleInvoices.length,
                      _dailyVisibleLimit + _pageSize,
                    );
                  }),
                ),
            ],
          ] else ...[
            if (monthlyGroups.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No weekly or monthly-billed hotels found for this month.'),
                ),
              )
            else ...[
              Builder(
                builder: (_) {
                  final issuedCount = monthlyGroups
                      .where((g) => g.existingEtims?.isFiscalized == true)
                      .length;
                  final cnCount = monthlyGroups
                      .where((g) => g.existingEtims?.hasCreditNote == true)
                      .length;
                  final pendingCount = monthlyGroups.length - issuedCount;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.successSurface,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '$issuedCount eTIMS Issued',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.forestGreen,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.warningSurface,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '$pendingCount Pending',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.warning,
                            ),
                          ),
                        ),
                        if (cnCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.dangerSurface,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '$cnCount Credit Note${cnCount == 1 ? '' : 's'}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.danger,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              ...monthlyGroups.take(_monthlyVisibleLimit).map((group) {
                final rec = group.existingEtims;
                final isIssued = rec?.isFiscalized == true;
                final hasCn = rec?.hasCreditNote == true;
                final currentIds = group.invoices.map((i) => i.id).toList();
                final isStale = rec != null &&
                    isIssued &&
                    !hasCn &&
                    (!listEquals(rec.invoiceIds, currentIds) ||
                        (rec.totalAmount - group.totalSell).abs() > 1.0);

                final statusBg = hasCn
                    ? AppTheme.dangerSurface
                    : (isStale
                        ? AppTheme.warningSurface
                        : (isIssued
                            ? AppTheme.successSurface
                            : AppTheme.warningSurface));
                final statusFg = hasCn
                    ? AppTheme.danger
                    : (isStale
                        ? AppTheme.warning
                        : (isIssued
                            ? AppTheme.forestGreen
                            : AppTheme.warning));
                final statusText = hasCn
                    ? 'CREDIT NOTE'
                    : (isStale
                        ? 'UPDATED'
                        : (isIssued ? 'eTIMS ISSUED' : 'NOT ISSUED'));

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    key: Key('kra_monthly_${group.keyId}'),
                    onTap: () => _openMonthlyClientEtimsSheet(group),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            group.clientName,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: group.isWeekly
                                ? AppTheme.infoSurface
                                : AppTheme.surfaceSage,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            group.isWeekly ? 'WEEKLY' : 'MONTHLY',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: group.isWeekly
                                  ? AppTheme.info
                                  : AppTheme.slateDark,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            statusText,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: statusFg,
                            ),
                          ),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      [
                        '${group.periodLabel} · ${group.invoices.length} deliveries · KES ${_moneyFmt.format(group.totalSell)}',
                        if (hasCn)
                          'Reversed · CN: ${rec!.creditNoteCuNo}'
                        else if (isIssued && isStale)
                          'Deliveries changed — tap to review or issue Credit Note'
                        else if (isIssued)
                          'Issued${rec!.cuInvoiceNumber.isNotEmpty ? ' · CU: ${rec.cuInvoiceNumber}' : ''} · Tap for QR or Credit Note'
                        else
                          'Tap to issue ${group.isWeekly ? 'weekly' : 'monthly'} eTIMS QR',
                      ].join('\n'),
                      style: TextStyle(
                        fontSize: 12,
                        color: hasCn
                            ? AppTheme.danger
                            : (isStale
                                ? AppTheme.warning
                                : (isIssued
                                    ? AppTheme.forestGreen
                                    : AppTheme.slateMuted)),
                        fontWeight: (isIssued || isStale || hasCn)
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                    trailing: Icon(
                      hasCn
                          ? Icons.assignment_return_outlined
                          : (isStale
                              ? Icons.sync_problem_outlined
                              : (isIssued
                                  ? Icons.verified_outlined
                                  : Icons.summarize_outlined)),
                      color: statusFg,
                    ),
                  ),
                );
              }),
              if (_monthlyVisibleLimit < monthlyGroups.length)
                LazyLoadMoreFooter(
                  visibleCount: _monthlyVisibleLimit,
                  totalCount: monthlyGroups.length,
                  itemLabel: 'hotel periods',
                  onLoadMore: () => setState(() {
                    _monthlyVisibleLimit = math.min(
                      monthlyGroups.length,
                      _monthlyVisibleLimit + _pageSize,
                    );
                  }),
                ),
            ],
          ],

          // 6. Monthly Purchases VAT (VAT-registered businesses only)
          if (profile.vatRegistered) ...[
            const SizedBox(height: 16),
            Text(
              'Monthly Expenses — Record VAT Paid (${monthExpenses.length})',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppTheme.slateInk,
              ),
            ),
            const SizedBox(height: 8),
            if (monthExpenses.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No expenses recorded for this month.'),
                ),
              )
            else ...[
              ...monthExpenses.take(_expenseVisibleLimit).map(
                (exp) => RepaintBoundary(
                  key: ValueKey('kra_exp_${exp.id}'),
                  child: Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      onTap: () => _editExpenseInputVat(exp),
                      title: Text(
                        exp.desc,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${exp.date} · KES ${_moneyFmt.format(exp.amount)}${(exp.inputVatAmount ?? 0) > 0 ? ' · VAT Paid: KES ${_moneyFmt.format(exp.inputVatAmount!)}' : ' · Tap if purchase included 16% VAT'}',
                        style: const TextStyle(fontSize: 12, color: AppTheme.slateMuted),
                      ),
                      trailing: const Icon(Icons.receipt_outlined),
                    ),
                  ),
                ),
              ),
              if (_expenseVisibleLimit < monthExpenses.length)
                LazyLoadMoreFooter(
                  visibleCount: _expenseVisibleLimit,
                  totalCount: monthExpenses.length,
                  itemLabel: 'expenses',
                  onLoadMore: () => setState(() {
                    _expenseVisibleLimit = math.min(
                      monthExpenses.length,
                      _expenseVisibleLimit + _pageSize,
                    );
                  }),
                ),
            ],
          ],
        ],
      ),
      ),
    );
  }

  Widget _statLine(
    String label,
    double amount, {
    bool bold = false,
    Color color = AppTheme.slateInk,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: bold ? 14 : 13,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                color: AppTheme.slateInk,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'KES ${_moneyFmt.format(amount)}',
            style: TextStyle(
              fontSize: bold ? 15 : 13,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthlyClientGroup {
  const _MonthlyClientGroup({
    required this.keyId,
    required this.clientName,
    required this.restaurant,
    required this.invoices,
    required this.totalSell,
    required this.existingEtims,
    this.weekCode,
    this.periodLabel = '',
  });

  final String keyId;
  final String clientName;
  final Restaurant? restaurant;
  final List<Invoice> invoices;
  final double totalSell;
  final MonthlyClientEtims? existingEtims;
  final String? weekCode;
  final String periodLabel;

  bool get isWeekly => weekCode != null && weekCode!.isNotEmpty;
}
