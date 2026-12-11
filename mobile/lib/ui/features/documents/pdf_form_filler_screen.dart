import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../data/repositories/vault_repository.dart';
import '../../../data/services/personal_vault_service.dart';
import '../../../domain/models/models.dart';
import '../../core/app_lock_guard.dart';
import '../../core/pdf_realistic_stamp.dart';
import '../../core/stamp_signature_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../core/user_friendly_error.dart';
import '../../core/widgets/app_glyph.dart';
import '../../core/widgets/app_print_helper.dart';
import '../../core/widgets/print_options_sheet.dart';
import '../../core/widgets/scoped_text_controllers.dart';
import '../dashboard/signature_scanner_sheet.dart';

/// Type of interactive annotation placed onto a PDF form page.
enum PdfOverlayKind {
  text,
  checkmark,
  stamp,
  signature,
  dateStamp,
}

/// Single rasterized page ready for interactive form filling and flattened PDF export.
class PdfFormPageImage {
  const PdfFormPageImage({
    required this.pngBytes,
    required this.width,
    required this.height,
  });

  final Uint8List pngBytes;
  final int width;
  final int height;

  double get aspectRatio => height <= 0 ? (210.0 / 297.0) : (width / height);
}

/// Draggable, resizable overlay placed onto a PDF page using normalized `0..1`
/// top-left coordinates so screen layout maps 1:1 to exported PDF points.
class PdfFormOverlay {
  const PdfFormOverlay({
    required this.id,
    required this.pageIndex,
    required this.kind,
    required this.x,
    required this.y,
    this.widthFraction = 0.28,
    this.text = '',
    this.stampDate = '',
    this.fontSizePt = 10.5,
    this.bold = true,
    this.colorHex = 0xFF0F265C,
    this.rotationDeg = 0.0,
  });

  final String id;
  final int pageIndex;
  final PdfOverlayKind kind;
  final double x;
  final double y;
  final double widthFraction;
  final String text;
  final String stampDate;
  final double fontSizePt;
  final bool bold;
  final int colorHex;
  final double rotationDeg;

  PdfFormOverlay copyWith({
    String? id,
    int? pageIndex,
    PdfOverlayKind? kind,
    double? x,
    double? y,
    double? widthFraction,
    String? text,
    String? stampDate,
    double? fontSizePt,
    bool? bold,
    int? colorHex,
    double? rotationDeg,
  }) {
    return PdfFormOverlay(
      id: id ?? this.id,
      pageIndex: pageIndex ?? this.pageIndex,
      kind: kind ?? this.kind,
      x: x ?? this.x,
      y: y ?? this.y,
      widthFraction: widthFraction ?? this.widthFraction,
      text: text ?? this.text,
      stampDate: stampDate ?? this.stampDate,
      fontSizePt: fontSizePt ?? this.fontSizePt,
      bold: bold ?? this.bold,
      colorHex: colorHex ?? this.colorHex,
      rotationDeg: rotationDeg ?? this.rotationDeg,
    );
  }
}

/// Pure-Dart flattened PDF composer that merges original rasterized PDF/image
/// pages with crisp vector text, vector checkmarks, transparent company stamp,
/// and handwritten authorization signature.
class PdfFormExporter {
  PdfFormExporter._();

  /// Replaces smart quotes/dashes and strips characters outside WinAnsi Latin-1
  /// so standard PDF Helvetica never throws or renders missing-glyph boxes.
  static String sanitizePdfText(String input) {
    final cleaned = input
        .replaceAll('\u2018', "'")
        .replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"')
        .replaceAll('\u201D', '"')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2014', '-')
        .replaceAll('\u2022', '*')
        .replaceAll('\u00A0', ' ');
    final buf = StringBuffer();
    for (final rune in cleaned.runes) {
      if (rune == 10 || rune == 13 || (rune >= 32 && rune <= 255)) {
        buf.writeCharCode(rune);
      }
    }
    return buf.toString();
  }

  static PdfColor _toPdfColor(int argbHex) {
    final r = ((argbHex >> 16) & 0xFF) / 255.0;
    final g = ((argbHex >> 8) & 0xFF) / 255.0;
    final b = (argbHex & 0xFF) / 255.0;
    return PdfColor(r, g, b);
  }

  /// Flattens [pages] and all [overlays] into a publication-ready multi-page PDF.
  static Future<Uint8List> buildFlattenedPdf({
    required List<PdfFormPageImage> pages,
    required List<PdfFormOverlay> overlays,
    Uint8List? stampPngBytes,
    Uint8List? signaturePngBytes,
    String title = 'Filled Document',
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError('At least one page is required to export a PDF.');
    }

    final doc = pw.Document(
      title: sanitizePdfText(title.trim().isEmpty ? 'Filled Document' : title),
      author: 'Town Treasure Limited',
    );

    final stampImage = stampPngBytes != null && stampPngBytes.isNotEmpty
        ? pw.MemoryImage(stampPngBytes)
        : null;
    final signatureImage =
        signaturePngBytes != null && signaturePngBytes.isNotEmpty
            ? pw.MemoryImage(signaturePngBytes)
            : null;

    for (var pageIdx = 0; pageIdx < pages.length; pageIdx++) {
      final page = pages[pageIdx];
      final bgImage = pw.MemoryImage(page.pngBytes);
      final aspect = page.aspectRatio.clamp(0.4, 2.5);
      final pageW = PdfPageFormat.a4.width;
      final pageH = pageW / aspect;
      final pageFormat = PdfPageFormat(pageW, pageH, marginAll: 0);

      final pageOverlays =
          overlays.where((ov) => ov.pageIndex == pageIdx).toList();

      doc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: pw.EdgeInsets.zero,
          build: (_) {
            return pw.Stack(
              children: [
                pw.Positioned.fill(
                  child: pw.Image(bgImage, fit: pw.BoxFit.fill),
                ),
                ...pageOverlays.map((ov) {
                  final left = (ov.x.clamp(0.0, 0.98)) * pageW;
                  final top = (ov.y.clamp(0.0, 0.98)) * pageH;
                  final color = _toPdfColor(ov.colorHex);

                  switch (ov.kind) {
                    case PdfOverlayKind.text:
                    case PdfOverlayKind.dateStamp:
                      final safeText = sanitizePdfText(ov.text);
                      if (safeText.trim().isEmpty) {
                        return pw.SizedBox.shrink();
                      }
                      final maxWidth = math.max(
                        48.0,
                        (1.0 - ov.x.clamp(0.0, 0.92)) * pageW - 8.0,
                      );
                      return pw.Positioned(
                        left: left,
                        top: top,
                        child: pw.ConstrainedBox(
                          constraints: pw.BoxConstraints(maxWidth: maxWidth),
                          child: pw.Text(
                            safeText,
                            style: pw.TextStyle(
                              font: ov.bold
                                  ? pw.Font.helveticaBold()
                                  : pw.Font.helvetica(),
                              fontSize: ov.fontSizePt.clamp(6.0, 36.0),
                              color: color,
                              lineSpacing: 1.8,
                            ),
                          ),
                        ),
                      );

                    case PdfOverlayKind.checkmark:
                      final boxSize = (ov.fontSizePt * 1.45).clamp(10.0, 44.0);
                      return pw.Positioned(
                        left: left,
                        top: top,
                        child: pw.CustomPaint(
                          size: PdfPoint(boxSize, boxSize),
                          painter: (canvas, size) {
                            canvas
                              ..setStrokeColor(color)
                              ..setLineWidth(math.max(1.6, boxSize * 0.14))
                              ..setLineCap(PdfLineCap.round)
                              ..setLineJoin(PdfLineJoin.round)
                              ..moveTo(size.x * 0.14, size.y * 0.48)
                              ..lineTo(size.x * 0.40, size.y * 0.20)
                              ..lineTo(size.x * 0.88, size.y * 0.80)
                              ..strokePath();
                          },
                        ),
                      );

                    case PdfOverlayKind.stamp:
                      final widthPt =
                          (ov.widthFraction.clamp(0.14, 0.65)) * pageW;
                      return pw.Positioned(
                        left: left,
                        top: top,
                        child: PdfRealisticStamp.buildStandaloneOvalStamp(
                          stampImage: stampImage,
                          statusLabel: ov.text.trim().isNotEmpty
                              ? sanitizePdfText(ov.text)
                              : 'OFFICIAL',
                          dateText: sanitizePdfText(ov.stampDate),
                          width: widthPt,
                          rotationDeg: ov.rotationDeg,
                          grainSeed: ov.id.hashCode.abs() + 7,
                        ),
                      );

                    case PdfOverlayKind.signature:
                      if (signatureImage == null) return pw.SizedBox.shrink();
                      final widthPt =
                          (ov.widthFraction.clamp(0.08, 0.70)) * pageW;
                      return pw.Positioned(
                        left: left,
                        top: top,
                        child: pw.Image(
                          signatureImage,
                          width: widthPt,
                          fit: pw.BoxFit.contain,
                        ),
                      );
                  }
                }),
              ],
            );
          },
        ),
      );
    }

    return doc.save();
  }
}

typedef FormDocumentPicker = Future<StagedVaultFile?> Function();
typedef PdfPagesRasterizer = Future<List<PdfFormPageImage>> Function(
  Uint8List pdfBytes,
  double dpi,
);

/// In-app PDF Form Filler, Signer & Stamper.
///
/// Opens any PDF or scanned paper form, lets the user tap/drag typed text
/// (with 1-tap Town Treasure quick-fill chips), checkmarks, the official
/// company rubber stamp, and the director signature onto any page, and exports
/// a crisp flattened PDF ready to share, upload, print, or lock in the Vault.
class PdfFormFillerScreen extends StatefulWidget {
  const PdfFormFillerScreen({
    super.key,
    this.vault,
    this.personalVaultService,
    this.initialPdfBytes,
    this.initialTitle,
    this.initialMimeType = 'application/pdf',
    this.documentPicker,
    this.rasterizer,
    this.stampBytesOverride,
    this.signatureBytesOverride,
  });

  final VaultRepository? vault;
  final PersonalVaultService? personalVaultService;
  final Uint8List? initialPdfBytes;
  final String? initialTitle;
  final String initialMimeType;
  final FormDocumentPicker? documentPicker;
  final PdfPagesRasterizer? rasterizer;
  final Uint8List? stampBytesOverride;
  final Uint8List? signatureBytesOverride;

  @override
  State<PdfFormFillerScreen> createState() => _PdfFormFillerScreenState();
}

class _PdfFormFillerScreenState extends State<PdfFormFillerScreen> {
  static const MethodChannel _pickerChannel =
      MethodChannel('com.towntreasuregroceries/pdf_picker');

  static const List<({String name, int hex})> _inkPalette = [
    (name: 'Ballpoint Blue', hex: 0xFF0F265C),
    (name: 'Black Ink', hex: 0xFF111827),
    (name: 'Royal Blue', hex: 0xFF1D3C8A),
  ];

  final List<PdfFormPageImage> _pages = [];
  final List<PdfFormOverlay> _overlays = [];
  final List<List<PdfFormOverlay>> _undoStack = [];
  final TransformationController _zoomController = TransformationController();

  Uint8List? _stampPng;
  Uint8List? _signaturePng;
  String _documentTitle = 'Document Form';
  int _currentPage = 0;
  double _currentZoom = 1.0;
  String? _selectedId;
  String? _draggingId;
  bool _loading = false;
  bool _exporting = false;
  String? _error;

  VaultRepository? _tryVault() {
    if (widget.vault != null) return widget.vault;
    try {
      return context.read<VaultRepository>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialTitle != null && widget.initialTitle!.trim().isNotEmpty) {
      _documentTitle = _stripExtension(widget.initialTitle!.trim());
    }
    _zoomController.addListener(_onZoomChanged);
    _loadBrandAssets();
    if (widget.initialPdfBytes != null && widget.initialPdfBytes!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadDocumentBytes(
          widget.initialPdfBytes!,
          title: _documentTitle,
          mimeType: widget.initialMimeType,
        );
      });
    }
  }

  @override
  void dispose() {
    _zoomController.removeListener(_onZoomChanged);
    _zoomController.dispose();
    super.dispose();
  }

  void _onZoomChanged() {
    final next = _zoomController.value.getMaxScaleOnAxis();
    if ((next - _currentZoom).abs() > 0.02 && mounted) {
      setState(() => _currentZoom = next);
    }
  }

  String _stripExtension(String name) {
    return name.replaceAll(RegExp(r'\.(pdf|png|jpe?g|webp)$', caseSensitive: false), '');
  }

  Future<void> _loadBrandAssets() async {
    try {
      if (widget.stampBytesOverride != null) {
        _stampPng = widget.stampBytesOverride;
      } else {
        final raw = await rootBundle.load('assets/stamp.png');
        _stampPng = StampSignatureHelper.prepareStampPng(
          raw.buffer.asUint8List(),
        );
      }
    } catch (_) {
      // Stamp asset optional in isolated tests.
    }

    if (widget.signatureBytesOverride != null) {
      _signaturePng = widget.signatureBytesOverride;
    } else {
      final sigUri = _tryVault()?.settings.signature;
      if (sigUri != null && sigUri.trim().isNotEmpty) {
        _signaturePng = StampSignatureHelper.prepareSignaturePng(sigUri);
      }
    }
    if (mounted) setState(() {});
  }

  void _showSnack(String message, {Color color = AppTheme.forestGreen}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<List<PdfFormPageImage>> _rasterizePdfBytes(
    Uint8List pdfBytes,
    double dpi,
  ) async {
    if (widget.rasterizer != null) {
      return widget.rasterizer!(pdfBytes, dpi);
    }
    final pages = <PdfFormPageImage>[];
    await for (final page in Printing.raster(pdfBytes, dpi: dpi)) {
      final png = await page.toPng();
      pages.add(
        PdfFormPageImage(
          pngBytes: png,
          width: page.width,
          height: page.height,
        ),
      );
    }
    return pages;
  }

  bool _looksLikePdf(Uint8List bytes, String mimeType) {
    if (mimeType.toLowerCase().contains('pdf')) return true;
    return bytes.length >= 4 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46;
  }

  Future<void> _loadDocumentBytes(
    Uint8List bytes, {
    required String title,
    String mimeType = 'application/pdf',
  }) async {
    setState(() {
      _loading = true;
      _error = null;
      _pages.clear();
      _overlays.clear();
      _undoStack.clear();
      _selectedId = null;
      _currentPage = 0;
      _documentTitle = _stripExtension(title).trim().isEmpty
          ? 'Document Form'
          : _stripExtension(title).trim();
    });
    _resetZoom();

    try {
      final loadedPages = <PdfFormPageImage>[];
      if (_looksLikePdf(bytes, mimeType)) {
        final rastered = await _rasterizePdfBytes(bytes, 180.0);
        loadedPages.addAll(rastered);
      } else {
        final normalized = await PersonalVaultService.normalizePhotoPage(bytes);
        final decoded = img.decodeImage(normalized);
        if (decoded == null) {
          throw StateError('Please select a valid PDF, JPG, or PNG document.');
        }
        loadedPages.add(
          PdfFormPageImage(
            pngBytes: normalized,
            width: decoded.width,
            height: decoded.height,
          ),
        );
      }

      if (loadedPages.isEmpty) {
        throw StateError('No pages found in the selected document.');
      }
      if (!mounted) return;
      setState(() {
        _pages
          ..clear()
          ..addAll(loadedPages);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = UserFriendlyError.format(
          e,
          fallback: 'Could not open that document. Please choose a PDF or photo.',
        );
      });
    }
  }

  Future<void> _pickFileFromPhone() async {
    try {
      StagedVaultFile? picked;
      if (widget.documentPicker != null) {
        picked = await widget.documentPicker!();
      } else {
        final res = await AppLockGuard.runWithoutRelock(
          () => _pickerChannel.invokeMethod<dynamic>('pickRawDocument'),
        );
        if (res is Map) {
          final rawBytes = res['bytes'];
          if (rawBytes is Uint8List && rawBytes.isNotEmpty) {
            picked = StagedVaultFile(
              bytes: rawBytes,
              mimeType: (res['mimeType'] ?? 'application/pdf').toString(),
              fileName: (res['fileName'] ?? 'document.pdf').toString(),
            );
          }
        }
      }
      if (picked == null || !mounted) return;
      await _loadDocumentBytes(
        picked.bytes,
        title: picked.fileName,
        mimeType: picked.mimeType,
      );
    } catch (e) {
      _showSnack(UserFriendlyError.format(e), color: AppTheme.danger);
    }
  }

  Future<void> _scanFormFromCamera({required ImageSource source}) async {
    try {
      final picker = ImagePicker();
      if (source == ImageSource.gallery) {
        final photos = await AppLockGuard.runWithoutRelock(
          () => picker.pickMultiImage(
            maxWidth: 1800,
            maxHeight: 1800,
            imageQuality: 88,
          ),
        );
        if (photos.isEmpty || !mounted) return;
        setState(() {
          _loading = true;
          _error = null;
          _pages.clear();
          _overlays.clear();
          _undoStack.clear();
          _selectedId = null;
          _currentPage = 0;
          _documentTitle = 'Scanned Form ${DateFormat('dd MMM').format(DateTime.now())}';
        });
        final pages = <PdfFormPageImage>[];
        for (final p in photos) {
          final raw = await p.readAsBytes();
          final norm = await PersonalVaultService.normalizePhotoPage(raw);
          final decoded = img.decodeImage(norm);
          if (decoded != null) {
            pages.add(
              PdfFormPageImage(
                pngBytes: norm,
                width: decoded.width,
                height: decoded.height,
              ),
            );
          }
        }
        if (!mounted) return;
        setState(() {
          _pages.addAll(pages);
          _loading = false;
        });
      } else {
        final photo = await AppLockGuard.runWithoutRelock(
          () => picker.pickImage(
            source: ImageSource.camera,
            maxWidth: 1800,
            maxHeight: 1800,
            imageQuality: 88,
          ),
        );
        if (photo == null || !mounted) return;
        final raw = await photo.readAsBytes();
        await _loadDocumentBytes(
          raw,
          title: 'Scanned Form ${DateFormat('dd MMM').format(DateTime.now())}',
          mimeType: 'image/jpeg',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
      _showSnack(UserFriendlyError.format(e), color: AppTheme.danger);
    }
  }

  Future<void> _pickFromPersonalVault() async {
    final vault = _tryVault();
    final vaultService = widget.personalVaultService;
    if (vault == null || vaultService == null) {
      _showSnack(
        'Open Personal Documents directly to fill a saved vault file.',
        color: AppTheme.warning,
      );
      return;
    }

    final docs = vault.personalDocuments
        .where((d) => d.isPdf || d.isImage)
        .toList();
    if (docs.isEmpty) {
      _showSnack(
        'No PDFs or photos saved in Personal Documents yet.',
        color: AppTheme.warning,
      );
      return;
    }

    final chosen = await showModalBottomSheet<PersonalDocument>(
      context: context,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Choose from Personal Documents',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.slateInk,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: docs.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final doc = docs[idx];
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.sageTint,
                        foregroundColor: AppTheme.forestGreenDeep,
                        child: doc.isPdf
                            ? const Icon(Icons.picture_as_pdf_outlined)
                            : const AppGlyph(AppGlyphKind.image, size: 20),
                      ),
                      title: Text(
                        doc.title,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(doc.category.label),
                      onTap: () => Navigator.of(ctx).pop(doc),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (chosen == null || !mounted) return;
    setState(() => _loading = true);
    try {
      final plainBytes = await vaultService.loadAndDecryptDocument(
        chosen,
        workerUrl: PersonalVaultService.normalizeWorkerUrl(
          vault.personalDocsWorkerUrl,
        ),
      );
      if (!mounted) return;
      await _loadDocumentBytes(
        plainBytes,
        title: chosen.title,
        mimeType: chosen.mimeType,
      );
    } catch (e) {
      if (mounted) setState(() => _loading = false);
      _showSnack(UserFriendlyError.format(e), color: AppTheme.danger);
    }
  }

  void _pushUndoSnapshot() {
    _undoStack.add(List<PdfFormOverlay>.from(_overlays));
    if (_undoStack.length > 35) {
      _undoStack.removeAt(0);
    }
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    setState(() {
      final prev = _undoStack.removeLast();
      _overlays
        ..clear()
        ..addAll(prev);
      if (_selectedId != null && !_overlays.any((o) => o.id == _selectedId)) {
        _selectedId = null;
      }
    });
  }

  void _resetZoom() {
    _zoomController.value = Matrix4.identity();
    if (_currentZoom != 1.0 && mounted) {
      setState(() => _currentZoom = 1.0);
    }
  }

  void _setZoom(double scale) {
    final clamped = scale.clamp(1.0, 3.0);
    if ((clamped - 1.0).abs() < 0.05) {
      _resetZoom();
      return;
    }
    _zoomController.value = Matrix4.identity()
      ..scaleByDouble(clamped, clamped, 1.0, 1.0);
    setState(() => _currentZoom = clamped);
  }

  PdfFormOverlay? get _selectedOverlay {
    if (_selectedId == null) return null;
    for (final ov in _overlays) {
      if (ov.id == _selectedId && ov.pageIndex == _currentPage) {
        return ov;
      }
    }
    return null;
  }

  /// Smart 1-tap company autofill chips so KRA / corporate forms fill in seconds.
  List<({String label, String value})> _buildQuickFillChips() {
    final vault = _tryVault();
    final pin = (vault?.kraProfile.sellerKraPin.trim().isNotEmpty ?? false)
        ? vault!.kraProfile.sellerKraPin.trim().toUpperCase()
        : 'P052406510R';
    final today = DateFormat('dd/MM/yyyy').format(DateTime.now());
    return [
      (label: 'Company', value: 'TOWN TREASURE LIMITED'),
      (label: 'KRA PIN', value: pin),
      (label: 'Director', value: 'Veronicah Njuguna'),
      (label: 'Title', value: 'Director'),
      (label: 'Phone', value: '0708567696'),
      (label: 'Email', value: 'veronjuguna89@gmail.com'),
      (label: 'Physical', value: 'City Park, City Park Road, Nairobi'),
      (label: 'Postal', value: 'P.O. Box 59806 - 00200, Nairobi'),
      (label: 'Station', value: 'East of Nairobi'),
      (label: 'TIS Name', value: 'Town Treasure'),
      (label: 'Version', value: '1.0.0'),
      (label: 'Today', value: today),
    ];
  }

  Future<void> _openTextSheet({
    PdfFormOverlay? editing,
    Offset? normalizedTap,
  }) async {
    final initialText = editing?.text ?? '';
    var fontSize = editing?.fontSizePt ?? 10.5;
    var bold = editing?.bold ?? true;
    var colorHex = editing?.colorHex ?? _inkPalette.first.hex;
    final chips = _buildQuickFillChips();

    final result = await showModalBottomSheet<
        ({String text, double fontSize, bool bold, int colorHex})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [initialText],
        builder: (ctx, ctrls) {
          final ctrl = ctrls[0];
          return StatefulBuilder(
            builder: (ctx, setSheetState) {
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
                      20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        editing == null ? 'Add Text to Form' : 'Edit Text',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.slateInk,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('field_pdf_filler_text'),
                        controller: ctrl,
                        autofocus: true,
                        maxLines: 3,
                        minLines: 1,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Type text or tap a Quick-Fill chip below',
                          hintText: 'e.g. Town Treasure Limited',
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '1-TAP COMPANY QUICK-FILL',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: AppTheme.slateMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: chips.map((c) {
                          return ActionChip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: AppTheme.sageTint,
                            label: Text(
                              '${c.label}: ${c.value}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.forestGreenDeep,
                              ),
                            ),
                            onPressed: () {
                              ctrl.text = c.value;
                              ctrl.selection = TextSelection.collapsed(
                                offset: c.value.length,
                              );
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Text(
                            'Size:',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 8),
                          for (final pt in const [9.0, 10.5, 12.0, 14.0])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                label: Text('${pt.toStringAsFixed(pt == 10.5 ? 1 : 0)}pt'),
                                selected: (fontSize - pt).abs() < 0.2,
                                onSelected: (_) =>
                                    setSheetState(() => fontSize = pt),
                              ),
                            ),
                          const Spacer(),
                          FilterChip(
                            visualDensity: VisualDensity.compact,
                            label: const Text(
                              'B',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                            selected: bold,
                            onSelected: (v) => setSheetState(() => bold = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Text(
                            'Ink:',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 8),
                          for (final ink in _inkPalette)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                avatar: CircleAvatar(
                                  backgroundColor: Color(ink.hex),
                                  radius: 6,
                                ),
                                label: Text(
                                  ink.name.split(' ').first,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                                selected: colorHex == ink.hex,
                                onSelected: (_) =>
                                    setSheetState(() => colorHex = ink.hex),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        key: const Key('btn_pdf_filler_confirm_text'),
                        onPressed: () {
                          final trimmed = ctrl.text.trim();
                          if (trimmed.isEmpty) {
                            Navigator.of(ctx).pop();
                            return;
                          }
                          Navigator.of(ctx).pop((
                            text: trimmed,
                            fontSize: fontSize,
                            bold: bold,
                            colorHex: colorHex,
                          ));
                        },
                        icon: const Icon(Icons.check),
                        label: Text(
                          editing == null ? 'Place Text on Form' : 'Update Text',
                        ),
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

    if (result == null || !mounted) return;
    _pushUndoSnapshot();
    setState(() {
      if (editing != null) {
        final idx = _overlays.indexWhere((o) => o.id == editing.id);
        if (idx >= 0) {
          _overlays[idx] = editing.copyWith(
            text: result.text,
            fontSizePt: result.fontSize,
            bold: result.bold,
            colorHex: result.colorHex,
          );
        }
      } else {
        final next = PdfFormOverlay(
          id: AppHelpers.genId(),
          pageIndex: _currentPage,
          kind: PdfOverlayKind.text,
          x: (normalizedTap?.dx ?? 0.20).clamp(0.03, 0.85),
          y: (normalizedTap?.dy ?? _nextDefaultY()).clamp(0.03, 0.90),
          text: result.text,
          fontSizePt: result.fontSize,
          bold: result.bold,
          colorHex: result.colorHex,
        );
        _overlays.add(next);
        _selectedId = next.id;
      }
    });
  }

  double _nextDefaultY() {
    final countOnPage =
        _overlays.where((o) => o.pageIndex == _currentPage).length;
    return (0.28 + (countOnPage % 8) * 0.055).clamp(0.10, 0.82);
  }

  void _addCheckmark() {
    _pushUndoSnapshot();
    final next = PdfFormOverlay(
      id: AppHelpers.genId(),
      pageIndex: _currentPage,
      kind: PdfOverlayKind.checkmark,
      x: 0.24,
      y: _nextDefaultY(),
      text: '✓',
      fontSizePt: 13.0,
      colorHex: _inkPalette.first.hex,
    );
    setState(() {
      _overlays.add(next);
      _selectedId = next.id;
    });
  }

  void _addDateStamp() {
    _pushUndoSnapshot();
    final today = DateFormat('dd/MM/yyyy').format(DateTime.now());
    final next = PdfFormOverlay(
      id: AppHelpers.genId(),
      pageIndex: _currentPage,
      kind: PdfOverlayKind.dateStamp,
      x: 0.22,
      y: _nextDefaultY(),
      text: today,
      fontSizePt: 10.5,
      bold: true,
      colorHex: _inkPalette.first.hex,
    );
    setState(() {
      _overlays.add(next);
      _selectedId = next.id;
    });
  }

  Future<void> _addCompanyStamp() async {
    if (_stampPng == null || _stampPng!.isEmpty) {
      await _loadBrandAssets();
    }
    _pushUndoSnapshot();
    final todayStampDate = PdfRealisticStamp.formatRubberStampDate(
      DateFormat('yyyy-MM-dd').format(DateTime.now()),
    );
    final next = PdfFormOverlay(
      id: AppHelpers.genId(),
      pageIndex: _currentPage,
      kind: PdfOverlayKind.stamp,
      x: 0.52,
      y: 0.68,
      widthFraction: 0.28,
      text: 'OFFICIAL',
      stampDate: todayStampDate,
      rotationDeg: -4.0,
    );
    setState(() {
      _overlays.add(next);
      _selectedId = next.id;
    });
  }

  Future<void> _openStampCustomizeSheet(PdfFormOverlay editing) async {
    final presets = const [
      'OFFICIAL',
      'AUTHORIZED',
      'VERIFIED',
      'APPROVED',
      'RECEIVED',
      'PAID',
    ];
    final result = await showModalBottomSheet<({String label, String date})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [
          editing.text.trim().isNotEmpty ? editing.text.trim() : 'OFFICIAL',
          editing.stampDate.trim().isNotEmpty
              ? editing.stampDate.trim()
              : PdfRealisticStamp.formatRubberStampDate(
                  DateFormat('yyyy-MM-dd').format(DateTime.now()),
                ),
        ],
        builder: (ctx, ctrls) {
          final labelCtrl = ctrls[0];
          final dateCtrl = ctrls[1];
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
                      20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Customize Company Oval Stamp',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.slateInk,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('field_stamp_status_label'),
                    controller: labelCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Stamp Status Caption',
                      hintText: 'e.g. OFFICIAL, AUTHORIZED, VERIFIED',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: presets
                        .map(
                          (preset) => ActionChip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: AppTheme.sageTint,
                            label: Text(
                              preset,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.forestGreenDeep,
                              ),
                            ),
                            onPressed: () {
                              labelCtrl.text = preset;
                            },
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('field_stamp_date_text'),
                    controller: dateCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Red Stamp Date (Leave blank to hide date)',
                      hintText: 'e.g. 03 DEC 2026',
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    key: const Key('btn_stamp_customize_save'),
                    onPressed: () {
                      Navigator.of(ctx).pop((
                        label: labelCtrl.text.trim().isEmpty
                            ? 'OFFICIAL'
                            : labelCtrl.text.trim().toUpperCase(),
                        date: PdfRealisticStamp.formatRubberStampDate(
                          dateCtrl.text.trim(),
                        ),
                      ));
                    },
                    icon: const Icon(Icons.check),
                    label: const Text('Update Company Stamp'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    _updateSelected(
      (cur) => cur.copyWith(text: result.label, stampDate: result.date),
    );
  }

  Future<void> _addDirectorSignature() async {
    if (_signaturePng == null || _signaturePng!.isEmpty) {
      await _loadBrandAssets();
    }
    if (_signaturePng == null || _signaturePng!.isEmpty) {
      if (!mounted) return;
      final vault = _tryVault();
      final saved = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppTheme.surfaceCard,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        builder: (_) => SignatureScannerSheet(
          initialSignatureUri: vault?.settings.signature,
          onSaveSignature: (dataUri) async {
            if (vault != null) {
              await vault.setSettings(
                vault.settings.copyWith(
                  signature: dataUri,
                  clearSignature: dataUri == null || dataUri.isEmpty,
                ),
              );
            }
            if (!mounted) return;
            setState(() {
              _signaturePng = (dataUri != null && dataUri.trim().isNotEmpty)
                  ? StampSignatureHelper.prepareSignaturePng(dataUri)
                  : null;
            });
          },
        ),
      );
      if (saved != true ||
          !mounted ||
          _signaturePng == null ||
          _signaturePng!.isEmpty) {
        return;
      }
    }
    _pushUndoSnapshot();
    final next = PdfFormOverlay(
      id: AppHelpers.genId(),
      pageIndex: _currentPage,
      kind: PdfOverlayKind.signature,
      x: 0.20,
      y: 0.72,
      widthFraction: 0.24,
    );
    setState(() {
      _overlays.add(next);
      _selectedId = next.id;
    });
  }

  void _updateSelected(PdfFormOverlay Function(PdfFormOverlay cur) transform) {
    final sel = _selectedOverlay;
    if (sel == null) return;
    _pushUndoSnapshot();
    setState(() {
      final idx = _overlays.indexWhere((o) => o.id == sel.id);
      if (idx >= 0) {
        _overlays[idx] = transform(sel);
      }
    });
  }

  void _duplicateSelected() {
    final sel = _selectedOverlay;
    if (sel == null) return;
    _pushUndoSnapshot();
    final copy = sel.copyWith(
      id: AppHelpers.genId(),
      x: (sel.x + 0.03).clamp(0.02, 0.88),
      y: (sel.y + 0.05).clamp(0.02, 0.90),
    );
    setState(() {
      _overlays.add(copy);
      _selectedId = copy.id;
    });
  }

  void _deleteSelected() {
    final sel = _selectedOverlay;
    if (sel == null) return;
    _pushUndoSnapshot();
    setState(() {
      _overlays.removeWhere((o) => o.id == sel.id);
      _selectedId = null;
    });
  }

  Future<void> _renameDocument() async {
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => ScopedTextControllers(
        initialTexts: [_documentTitle],
        builder: (ctx, ctrls) => AlertDialog(
          title: const Text('Document Filename'),
          content: TextField(
            controller: ctrls[0],
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Output PDF Name',
              hintText: 'e.g. KRA_eTIMS_Bio_Data_Form_Signed',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctrls[0].text.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (updated != null && updated.isNotEmpty && mounted) {
      setState(() => _documentTitle = _stripExtension(updated));
    }
  }

  String _safeOutputFilename() {
    final clean = _documentTitle
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final base = clean.isEmpty ? 'Town_Treasure_Document' : clean;
    return base.toLowerCase().endsWith('_signed')
        ? '$base.pdf'
        : '${base}_filled_stamped.pdf';
  }

  Future<void> _exportAndShowActions() async {
    if (_pages.isEmpty || _exporting) return;
    setState(() {
      _selectedId = null;
      _exporting = true;
    });

    try {
      final pdfBytes = await PdfFormExporter.buildFlattenedPdf(
        pages: _pages,
        overlays: _overlays,
        stampPngBytes: _stampPng,
        signaturePngBytes: _signaturePng,
        title: _documentTitle,
      );
      if (!mounted) return;
      setState(() => _exporting = false);

      final filename = _safeOutputFilename();
      final sizeKb = (pdfBytes.length / 1024).toStringAsFixed(0);
      final canSaveVault =
          widget.personalVaultService != null && _tryVault() != null;

      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppTheme.surfaceCard,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppTheme.successSurface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.verified_outlined,
                        color: AppTheme.forestGreen,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Filled & Stamped PDF Ready',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.slateInk,
                            ),
                          ),
                          Text(
                            '$filename · ${_pages.length} page${_pages.length == 1 ? '' : 's'} · $sizeKb KB',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('btn_pdf_filler_preview'),
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    await AppPrintHelper.openPreview(
                      context,
                      document: PrintableDocument(
                        title: _documentTitle,
                        filename: filename,
                        supportsThermalRoll: false,
                        buildPdf: (_) async => pdfBytes,
                      ),
                    );
                  },
                  icon: const AppGlyph(AppGlyphKind.visibility, size: 18),
                  label: const Text('Preview, Print & Share PDF'),
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  key: const Key('btn_pdf_filler_share'),
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    final dir = await getTemporaryDirectory();
                    final outFile = File('${dir.path}/$filename');
                    await outFile.writeAsBytes(pdfBytes, flush: true);
                    await AppLockGuard.runWithoutRelock(
                      () => Share.shareXFiles(
                        [XFile(outFile.path, mimeType: 'application/pdf')],
                        subject: _documentTitle,
                      ),
                    );
                  },
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Share / Save Copy (WhatsApp, Files, Upload)'),
                ),
                if (canSaveVault) ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const Key('btn_pdf_filler_save_vault'),
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _saveToPersonalVault(pdfBytes, filename);
                    },
                    icon: const Icon(Icons.lock_outline),
                    label: const Text('Lock & Save to Personal Documents'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _exporting = false);
      _showSnack(UserFriendlyError.format(e), color: AppTheme.danger);
    }
  }

  Future<void> _saveToPersonalVault(
    Uint8List pdfBytes,
    String filename,
  ) async {
    final vault = _tryVault();
    final vaultService = widget.personalVaultService;
    if (vault == null || vaultService == null) return;
    setState(() => _exporting = true);
    try {
      final hasKey = await vaultService.hasEncryptionKey();
      if (!hasKey) {
        if (mounted) setState(() => _exporting = false);
        _showSnack(
          'Open Personal Documents once to unlock your encryption key before saving.',
          color: AppTheme.warning,
        );
        return;
      }
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final meta = PersonalDocument(
        id: AppHelpers.genId(),
        title: '$_documentTitle (Filled & Stamped)',
        category: PersonalDocCategory.kraTax,
        mimeType: 'application/pdf',
        originalFileName: filename,
        plainBytes: pdfBytes.length,
        createdAt: nowIso,
        updatedAt: nowIso,
      );
      final stored = await vaultService.encryptStoreAndUpload(
        meta: meta,
        plainBytes: pdfBytes,
        workerUrl: PersonalVaultService.normalizeWorkerUrl(
          vault.personalDocsWorkerUrl,
        ),
      );
      await vault.savePersonalDocumentMeta(stored);
      if (!mounted) return;
      setState(() => _exporting = false);
      _showSnack('Encrypted copy saved to Personal Documents!');
    } catch (e) {
      if (mounted) setState(() => _exporting = false);
      _showSnack(UserFriendlyError.format(e), color: AppTheme.danger);
    }
  }

  Widget _buildEmptyImportState() {
    final hasVaultDocs = widget.personalVaultService != null &&
        (_tryVault()?.personalDocuments.any((d) => d.isPdf || d.isImage) ??
            false);

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 36),
      children: [
        Card(
          color: AppTheme.surfaceCard,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: AppTheme.successSurface,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Icon(
                    Icons.edit_note,
                    size: 34,
                    color: AppTheme.forestGreen,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Fill, Sign & Stamp Any Form',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.slateInk,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Open any KRA form, supplier contract, or scanned document right here — type answers with 1-tap company autofill, tick checkboxes, drop your official Town Treasure stamp & signature, and export a ready-to-upload PDF.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppTheme.slateMuted,
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('btn_pdf_filler_pick_file'),
                    onPressed: _pickFileFromPhone,
                    icon: const AppGlyph(AppGlyphKind.uploadFile, size: 18),
                    label: const Text('Open PDF or Image from Phone'),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        key: const Key('btn_pdf_filler_camera'),
                        onPressed: () =>
                            _scanFormFromCamera(source: ImageSource.camera),
                        icon: const Icon(Icons.camera_alt_outlined, size: 18),
                        label: const Text('Snap Paper'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('btn_pdf_filler_gallery'),
                        onPressed: () =>
                            _scanFormFromCamera(source: ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined, size: 18),
                        label: const Text('From Photos'),
                      ),
                    ),
                  ],
                ),
                if (hasVaultDocs) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('btn_pdf_filler_from_vault'),
                      onPressed: _pickFromPersonalVault,
                      icon: const Icon(Icons.lock_outline, size: 18),
                      label: const Text('Open from Personal Documents'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.dangerSurface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline, color: AppTheme.danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: AppTheme.danger,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Card(
          color: AppTheme.sageTint.withValues(alpha: 0.6),
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'HOW IT WORKS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: AppTheme.forestGreenDeep,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  '1. Pick any PDF (like the KRA Bio Data Form) from Downloads, WhatsApp, or Personal Documents.\n'
                  '2. Double-tap any blank line to type directly there, or tap Text / Check / Stamp / Sign below.\n'
                  '3. Drag any item with your finger to align it neatly, resize or tilt the stamp, then tap Export PDF.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: AppTheme.slateInk,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPageToolbar() {
    return Container(
      color: AppTheme.surfaceCard,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          if (_pages.length > 1) ...[
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Previous Page',
              onPressed: _currentPage > 0
                  ? () => setState(() {
                        _currentPage--;
                        _selectedId = null;
                      })
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text(
              'Page ${_currentPage + 1} / ${_pages.length}',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.slateInk,
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Next Page',
              onPressed: _currentPage < _pages.length - 1
                  ? () => setState(() {
                        _currentPage++;
                        _selectedId = null;
                      })
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ] else
            const Text(
              'Double-tap page to type there',
              style: TextStyle(
                fontSize: 11.5,
                color: AppTheme.slateMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          const Spacer(),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Zoom Out',
            onPressed: _currentZoom > 1.05
                ? () => _setZoom(_currentZoom - 0.4)
                : null,
            icon: const AppGlyph(AppGlyphKind.zoomOut, size: 20),
          ),
          InkWell(
            onTap: _resetZoom,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                '${(_currentZoom * 100).round()}%',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.forestGreenDeep,
                ),
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Zoom In',
            onPressed: _currentZoom < 2.9
                ? () => _setZoom(_currentZoom + 0.4)
                : null,
            icon: const AppGlyph(AppGlyphKind.zoomIn, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildCanvas() {
    final page = _pages[_currentPage];
    final pageOverlays =
        _overlays.where((o) => o.pageIndex == _currentPage).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = math.max(220.0, constraints.maxWidth - 20);
        final maxH = math.max(260.0, constraints.maxHeight - 20);
        final aspect = page.aspectRatio.clamp(0.4, 2.5);

        double renderW = maxW;
        double renderH = renderW / aspect;
        if (renderH > maxH) {
          renderH = maxH;
          renderW = renderH * aspect;
        }
        final scaleToPdfPt = renderW / PdfPageFormat.a4.width;

        return InteractiveViewer(
          transformationController: _zoomController,
          minScale: 1.0,
          maxScale: 3.5,
          panEnabled: _draggingId == null,
          scaleEnabled: _draggingId == null,
          boundaryMargin: const EdgeInsets.all(60),
          child: Center(
            child: Container(
              width: renderW,
              height: renderH,
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.16),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (_selectedId != null) {
                    setState(() => _selectedId = null);
                  }
                },
                onDoubleTapDown: (details) {
                  final nx = (details.localPosition.dx / renderW).clamp(0.02, 0.88);
                  final ny = (details.localPosition.dy / renderH).clamp(0.02, 0.92);
                  _openTextSheet(normalizedTap: Offset(nx, ny));
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: Image.memory(
                        page.pngBytes,
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                      ),
                    ),
                    ...pageOverlays.map((ov) {
                      final selected = ov.id == _selectedId;
                      final left = ov.x.clamp(0.0, 0.96) * renderW;
                      final top = ov.y.clamp(0.0, 0.96) * renderH;
                      return Positioned(
                        left: left,
                        top: top,
                        child: GestureDetector(
                          key: Key('overlay_${ov.id}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _selectedId = ov.id),
                          onDoubleTap: () {
                            if (ov.kind == PdfOverlayKind.text ||
                                ov.kind == PdfOverlayKind.dateStamp) {
                              _openTextSheet(editing: ov);
                            } else if (ov.kind == PdfOverlayKind.stamp) {
                              _openStampCustomizeSheet(ov);
                            }
                          },
                          onPanStart: (_) {
                            _pushUndoSnapshot();
                            setState(() {
                              _selectedId = ov.id;
                              _draggingId = ov.id;
                            });
                          },
                          onPanUpdate: (details) {
                            final dx = details.delta.dx / renderW;
                            final dy = details.delta.dy / renderH;
                            final idx =
                                _overlays.indexWhere((o) => o.id == ov.id);
                            if (idx < 0) return;
                            final cur = _overlays[idx];
                            setState(() {
                              _overlays[idx] = cur.copyWith(
                                x: (cur.x + dx).clamp(0.0, 0.96),
                                y: (cur.y + dy).clamp(0.0, 0.96),
                              );
                            });
                          },
                          onPanEnd: (_) {
                            if (_draggingId != null) {
                              setState(() => _draggingId = null);
                            }
                          },
                          onPanCancel: () {
                            if (_draggingId != null) {
                              setState(() => _draggingId = null);
                            }
                          },
                          child: _buildOverlayWidget(
                            ov,
                            selected: selected,
                            renderW: renderW,
                            scaleToPdfPt: scaleToPdfPt,
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildOverlayWidget(
    PdfFormOverlay ov, {
    required bool selected,
    required double renderW,
    required double scaleToPdfPt,
  }) {
    Widget content;
    switch (ov.kind) {
      case PdfOverlayKind.text:
      case PdfOverlayKind.dateStamp:
        final screenFontSize =
            (ov.fontSizePt * scaleToPdfPt).clamp(6.0, 48.0);
        final maxW = math.max(44.0, (1.0 - ov.x.clamp(0.0, 0.92)) * renderW - 4);
        content = ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW),
          child: Text(
            ov.text,
            style: TextStyle(
              fontSize: screenFontSize,
              fontWeight: ov.bold ? FontWeight.w700 : FontWeight.w500,
              color: Color(ov.colorHex),
              height: 1.15,
            ),
          ),
        );
        break;

      case PdfOverlayKind.checkmark:
        final size = (ov.fontSizePt * 1.45 * scaleToPdfPt).clamp(11.0, 56.0);
        content = SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _CheckmarkPainter(color: Color(ov.colorHex)),
          ),
        );
        break;

      case PdfOverlayKind.stamp:
        final w = (ov.widthFraction.clamp(0.14, 0.65)) * renderW;
        content = Transform.rotate(
          angle: ov.rotationDeg * math.pi / 180.0,
          child: Opacity(
            opacity: 0.88,
            child: _CustomOvalStampPreview(
              width: w,
              logoBytes: _stampPng,
              statusLabel: ov.text.trim().isNotEmpty ? ov.text.trim() : 'OFFICIAL',
              dateLabel: ov.stampDate.trim(),
            ),
          ),
        );
        break;

      case PdfOverlayKind.signature:
        final w = (ov.widthFraction.clamp(0.08, 0.70)) * renderW;
        content = _signaturePng != null
            ? Image.memory(
                _signaturePng!,
                width: w,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              )
            : Container(
                width: w,
                height: w * 0.35,
                alignment: Alignment.center,
                child: const Text(
                  'Signature',
                  style: TextStyle(
                    fontStyle: FontStyle.italic,
                    color: Color(0xFF0F265C),
                  ),
                ),
              );
        break;
    }

    return Container(
      padding: EdgeInsets.all(selected ? 3 : 1),
      decoration: selected
          ? BoxDecoration(
              color: AppTheme.forestGreen.withValues(alpha: 0.08),
              border: Border.all(
                color: AppTheme.forestGreen,
                width: 1.4,
              ),
              borderRadius: BorderRadius.circular(5),
            )
          : null,
      child: content,
    );
  }

  Widget _buildSelectedControlsBar(PdfFormOverlay sel) {
    final isImage = sel.kind == PdfOverlayKind.stamp ||
        sel.kind == PdfOverlayKind.signature;
    final isText =
        sel.kind == PdfOverlayKind.text || sel.kind == PdfOverlayKind.dateStamp;

    final label = switch (sel.kind) {
      PdfOverlayKind.text => 'Text · ${sel.fontSizePt.toStringAsFixed(1)}pt',
      PdfOverlayKind.dateStamp => 'Date · ${sel.fontSizePt.toStringAsFixed(1)}pt',
      PdfOverlayKind.checkmark => 'Check ✓',
      PdfOverlayKind.stamp => 'Stamp · ${(sel.widthFraction * 100).round()}%',
      PdfOverlayKind.signature => 'Sign · ${(sel.widthFraction * 100).round()}%',
    };

    return Container(
      color: AppTheme.forestGreenDeep,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (isText)
              _BarChipButton(
                icon: Icons.edit_outlined,
                label: 'Edit',
                onTap: () => _openTextSheet(editing: sel),
              ),
            if (sel.kind == PdfOverlayKind.stamp)
              _BarChipButton(
                icon: Icons.edit_outlined,
                label: 'Edit Stamp',
                onTap: () => _openStampCustomizeSheet(sel),
              ),
            _BarChipButton(
              glyph: AppGlyphKind.minus,
              label: 'Smaller',
              onTap: () => _updateSelected((cur) {
                if (isImage) {
                  return cur.copyWith(
                    widthFraction: (cur.widthFraction - 0.03).clamp(0.08, 0.70),
                  );
                }
                return cur.copyWith(
                  fontSizePt: (cur.fontSizePt - 1.0).clamp(6.5, 32.0),
                );
              }),
            ),
            _BarChipButton(
              icon: Icons.add,
              label: 'Larger',
              onTap: () => _updateSelected((cur) {
                if (isImage) {
                  return cur.copyWith(
                    widthFraction: (cur.widthFraction + 0.03).clamp(0.08, 0.70),
                  );
                }
                return cur.copyWith(
                  fontSizePt: (cur.fontSizePt + 1.0).clamp(6.5, 32.0),
                );
              }),
            ),
            if (isText)
              _BarChipButton(
                glyph: AppGlyphKind.bold,
                label: sel.bold ? 'Bold' : 'Normal',
                onTap: () => _updateSelected((cur) => cur.copyWith(bold: !cur.bold)),
              ),
            if (!isImage)
              _BarChipButton(
                glyph: AppGlyphKind.palette,
                label: 'Ink',
                onTap: () => _updateSelected((cur) {
                  final curIdx = _inkPalette.indexWhere(
                    (c) => c.hex == cur.colorHex,
                  );
                  final nextIdx = (curIdx + 1) % _inkPalette.length;
                  return cur.copyWith(colorHex: _inkPalette[nextIdx].hex);
                }),
              ),
            if (sel.kind == PdfOverlayKind.stamp)
              _BarChipButton(
                glyph: AppGlyphKind.rotateRight,
                label: 'Tilt',
                onTap: () => _updateSelected((cur) {
                  final nextDeg = cur.rotationDeg >= 12.0
                      ? -12.0
                      : cur.rotationDeg + 4.0;
                  return cur.copyWith(rotationDeg: nextDeg);
                }),
              ),
            _BarChipButton(
              glyph: AppGlyphKind.copy,
              label: 'Copy',
              onTap: _duplicateSelected,
            ),
            _BarChipButton(
              icon: Icons.delete_outline,
              label: 'Delete',
              danger: true,
              onTap: _deleteSelected,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomToolDock() {
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          border: Border(
            top: BorderSide(color: AppTheme.borderSubtle),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _ToolDockButton(
              key: const Key('tool_pdf_add_text'),
              glyph: AppGlyphKind.textFields,
              label: 'Text',
              onTap: () => _openTextSheet(),
            ),
            _ToolDockButton(
              key: const Key('tool_pdf_add_check'),
              icon: Icons.check_circle_outline,
              label: 'Check ✓',
              onTap: _addCheckmark,
            ),
            _ToolDockButton(
              key: const Key('tool_pdf_add_stamp'),
              icon: Icons.verified_outlined,
              label: 'Stamp',
              accent: const Color(0xFF1D3C8A),
              onTap: _addCompanyStamp,
            ),
            _ToolDockButton(
              key: const Key('tool_pdf_add_sign'),
              glyph: AppGlyphKind.draw,
              label: 'Sign',
              onTap: _addDirectorSignature,
            ),
            _ToolDockButton(
              key: const Key('tool_pdf_add_date'),
              icon: Icons.calendar_today_outlined,
              label: 'Date',
              onTap: _addDateStamp,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sel = _selectedOverlay;

    return Scaffold(
      backgroundColor: AppTheme.surfaceSage,
      appBar: AppBar(
        title: GestureDetector(
          onTap: _pages.isNotEmpty ? _renameDocument : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _pages.isEmpty ? 'Fill & Stamp PDF' : _documentTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
              if (_pages.isNotEmpty)
                Text(
                  '${_overlays.length} item${_overlays.length == 1 ? '' : 's'} placed · Tap title to rename',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: Colors.white70,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (_pages.isNotEmpty) ...[
            if (_undoStack.isNotEmpty)
              IconButton(
                key: const Key('btn_pdf_filler_undo'),
                tooltip: 'Undo',
                onPressed: _undo,
                icon: const AppGlyph(AppGlyphKind.undo, size: 20),
              ),
            IconButton(
              tooltip: 'Open Different File',
              onPressed: _pickFileFromPhone,
              icon: const AppGlyph(AppGlyphKind.folderOpen, size: 20),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                key: const Key('btn_pdf_filler_export'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppTheme.forestGreenDeep,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: _exporting ? null : _exportAndShowActions,
                icon: _exporting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_outlined, size: 17),
                label: const Text(
                  'Export',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ],
      ),
      body: _loading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text(
                    'Preparing document pages...',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppTheme.slateInk,
                    ),
                  ),
                ],
              ),
            )
          : _pages.isEmpty
              ? _buildEmptyImportState()
              : Column(
                  children: [
                    _buildPageToolbar(),
                    const Divider(height: 1),
                    Expanded(
                      child: Container(
                        color: const Color(0xFFE2E8F0),
                        child: _buildCanvas(),
                      ),
                    ),
                    if (sel != null) _buildSelectedControlsBar(sel),
                    _buildBottomToolDock(),
                  ],
                ),
    );
  }
}

class _CheckmarkPainter extends CustomPainter {
  const _CheckmarkPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = math.max(2.0, size.width * 0.14)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(size.width * 0.14, size.height * 0.52)
      ..lineTo(size.width * 0.40, size.height * 0.80)
      ..lineTo(size.width * 0.88, size.height * 0.20);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _CheckmarkPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Live interactive Flutter mirror of [PdfRealisticStamp.buildStandaloneOvalStamp]
/// so dragging, resizing, and tilting on the phone canvas matches the exported
/// PDF bank-grade oval rubber stamp 1:1.
class _CustomOvalStampPreview extends StatelessWidget {
  const _CustomOvalStampPreview({
    required this.width,
    required this.logoBytes,
    required this.statusLabel,
    required this.dateLabel,
  });

  final double width;
  final Uint8List? logoBytes;
  final String statusLabel;
  final String dateLabel;

  static const Color _inkBlue = Color(0xFF1D3C8A);
  static const Color _inkRed = Color(0xFFB91C1C);

  @override
  Widget build(BuildContext context) {
    final height = width *
        (PdfRealisticStamp.defaultSealHeight /
            PdfRealisticStamp.defaultSealWidth);
    final scale = width / PdfRealisticStamp.defaultSealWidth;

    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _OvalStampFramePainter(
                topArcText: PdfRealisticStamp.defaultTopArcText,
                bottomArcText: PdfRealisticStamp.defaultBottomArcText,
                inkColor: _inkBlue,
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              24 * scale,
              14 * scale,
              24 * scale,
              16 * scale,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (logoBytes != null && logoBytes!.isNotEmpty)
                  Image.memory(
                    logoBytes!,
                    height: 18.0 * scale,
                    width: 58.0 * scale,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  )
                else
                  Text(
                    'TOWN TREASURE',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: (6.3 * scale).clamp(4.0, 22.0),
                      fontWeight: FontWeight.w800,
                      color: _inkBlue,
                      letterSpacing: 0.6 * scale,
                    ),
                  ),
                if (dateLabel.isNotEmpty) ...[
                  SizedBox(height: 1.4 * scale),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      dateLabel,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: (9.1 * scale).clamp(5.0, 28.0),
                        fontWeight: FontWeight.w800,
                        color: _inkRed,
                        letterSpacing: 0.65 * scale,
                        height: 1.05,
                      ),
                    ),
                  ),
                ],
                SizedBox(height: 1.8 * scale),
                Container(
                  width: 74 * scale,
                  padding: EdgeInsets.symmetric(
                    horizontal: 3 * scale,
                    vertical: 1.0 * scale,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: _inkBlue,
                        width: math.max(0.5, 0.55 * scale),
                      ),
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      statusLabel.toUpperCase(),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: (5.7 * scale).clamp(4.0, 18.0),
                        fontWeight: FontWeight.w800,
                        color: _inkBlue,
                        letterSpacing: 0.65 * scale,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OvalStampFramePainter extends CustomPainter {
  const _OvalStampFramePainter({
    required this.topArcText,
    required this.bottomArcText,
    required this.inkColor,
  });

  final String topArcText;
  final String bottomArcText;
  final Color inkColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final scale = w / PdfRealisticStamp.defaultSealWidth;
    final cx = w / 2.0;
    final cy = h / 2.0;

    final rxOuter = (w / 2.0) - (1.8 * scale);
    final ryOuter = (h / 2.0) - (1.8 * scale);
    final rxRim = rxOuter - (2.4 * scale);
    final ryRim = ryOuter - (2.3 * scale);
    final rxInner = rxRim - (15.8 * scale);
    final ryInner = ryRim - (13.6 * scale);
    final rxText = (rxRim + rxInner) / 2.0;
    final ryText = (ryRim + ryInner) / 2.0;

    void drawOval(double rx, double ry, double strokeW) {
      if (rx <= 1 || ry <= 1) return;
      final paint = Paint()
        ..color = inkColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.5, strokeW);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2),
        paint,
      );
    }

    drawOval(rxOuter, ryOuter, 1.7 * scale);
    drawOval(rxRim, ryRim, 0.55 * scale);
    drawOval(rxInner, ryInner, 0.85 * scale);

    void drawStar(double sx, double sy, double rOuter) {
      final path = Path();
      final rInner = rOuter * 0.42;
      for (var i = 0; i < 10; i++) {
        final r = i.isEven ? rOuter : rInner;
        final a = -math.pi / 2 + i * math.pi / 5;
        final px = sx + r * math.cos(a);
        final py = sy + r * math.sin(a);
        if (i == 0) {
          path.moveTo(px, py);
        } else {
          path.lineTo(px, py);
        }
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = inkColor
          ..style = PaintingStyle.fill,
      );
    }

    final starR = (2.6 * scale).clamp(1.2, 10.0);
    drawStar(cx - rxText, cy, starR);
    drawStar(cx + rxText, cy, starR);

    void drawArcText({
      required String text,
      required double fontSize,
      required bool isTop,
    }) {
      if (text.trim().isEmpty || rxText <= 4 || ryText <= 4) return;
      final chars = text.split('');
      final style = TextStyle(
        color: inkColor,
        fontSize: fontSize.clamp(3.6, 20.0),
        fontWeight: FontWeight.w800,
      );
      final painters = chars
          .map(
            (ch) => TextPainter(
              text: TextSpan(text: ch, style: style),
              textDirection: TextDirection.ltr,
            )..layout(),
          )
          .toList();

      final maxSpanRad = isTop ? 2.15 : 2.38;
      final startAngle = isTop
          ? (-math.pi / 2 - maxSpanRad / 2)
          : (math.pi / 2 + maxSpanRad / 2);
      final step =
          chars.length > 1 ? maxSpanRad / (chars.length - 1) : 0.0;

      for (var i = 0; i < chars.length; i++) {
        final theta = isTop ? (startAngle + i * step) : (startAngle - i * step);
        final px = cx + rxText * math.cos(theta);
        final py = cy + ryText * math.sin(theta);

        // Tangent along the ellipse in screen coords (y-down)
        final tx = -rxText * math.sin(theta);
        final ty = ryText * math.cos(theta);
        var tangentAngle = math.atan2(ty, tx);
        if (!isTop) {
          tangentAngle += math.pi;
        }

        final tp = painters[i];
        canvas.save();
        canvas.translate(px, py);
        canvas.rotate(tangentAngle);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        canvas.restore();
      }
    }

    drawArcText(text: topArcText, fontSize: 6.4 * scale, isTop: true);
    drawArcText(text: bottomArcText, fontSize: 4.9 * scale, isTop: false);
  }

  @override
  bool shouldRepaint(covariant _OvalStampFramePainter oldDelegate) =>
      oldDelegate.topArcText != topArcText ||
      oldDelegate.bottomArcText != bottomArcText ||
      oldDelegate.inkColor != inkColor;
}

class _ToolDockButton extends StatelessWidget {
  const _ToolDockButton({
    super.key,
    this.icon,
    this.glyph,
    required this.label,
    required this.onTap,
    this.accent,
  }) : assert(icon != null || glyph != null);

  final IconData? icon;
  final AppGlyphKind? glyph;
  final String label;
  final VoidCallback onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final color = accent ?? AppTheme.forestGreenDeep;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            glyph != null
                ? AppGlyph(glyph!, color: color, size: 22)
                : Icon(icon, color: color, size: 22),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BarChipButton extends StatelessWidget {
  const _BarChipButton({
    this.icon,
    this.glyph,
    required this.label,
    required this.onTap,
    this.danger = false,
  }) : assert(icon != null || glyph != null);

  final IconData? icon;
  final AppGlyphKind? glyph;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final bg = danger
        ? AppTheme.danger.withValues(alpha: 0.9)
        : Colors.white.withValues(alpha: 0.15);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              glyph != null
                  ? AppGlyph(glyph!, color: Colors.white, size: 15)
                  : Icon(icon, color: Colors.white, size: 15),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
