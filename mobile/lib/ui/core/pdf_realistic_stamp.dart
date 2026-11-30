import 'dart:math' as math;

import 'package:flutter/widgets.dart' show Matrix4;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// PDF widget that paints its child using true PDF `Multiply` blend mode and
/// realistic wet-ink translucency (`PdfGraphicState`), mimicking physical
/// rubber-stamp dye soaking into paper over underlying lines and signatures.
class PdfWetInkBlend extends pw.SingleChildWidget {
  PdfWetInkBlend({
    required this.opacity,
    this.blendMode = PdfBlendMode.multiply,
    super.child,
  });

  final double opacity;
  final PdfBlendMode blendMode;

  @override
  void paint(pw.Context context) {
    super.paint(context);
    if (child != null && box != null) {
      final mat = Matrix4.identity();
      mat.translateByDouble(box!.left, box!.bottom, 0, 1);
      context.canvas
        ..saveContext()
        ..setTransform(mat)
        ..setGraphicState(
          PdfGraphicState(
            opacity: opacity,
            blendMode: blendMode,
          ),
        );
      child!.paint(context);
      context.canvas.restoreContext();
    }
  }
}

/// Computed human-imperfection stamp placement (angle, X/Y offset, ink pad
/// saturation, and deterministic seed for organic oval border ink-skip gaps).
class StampPlacementVariation {
  const StampPlacementVariation({
    required this.angleRad,
    required this.offsetX,
    required this.offsetY,
    required this.inkOpacity,
    required this.grainSeed,
  });

  final double angleRad;
  final double offsetX;
  final double offsetY;
  final double inkOpacity;
  final int grainSeed;

  /// Generates a realistic human hand-stamped placement deterministically from
  /// [seedKey] (e.g. invoice ID / document reference) so every invoice looks
  /// uniquely hand-stamped, yet re-exporting the same invoice is 100% consistent.
  factory StampPlacementVariation.fromSeed(
    String seedKey, {
    bool isClientPod = false,
  }) {
    final hash = _stableHash(seedKey.trim().isEmpty ? 'ttg_default' : seedKey);
    final rng = math.Random(hash);

    if (isClientPod) {
      final deg = -5.5 + rng.nextDouble() * 8.3;
      final dx = -7.0 + rng.nextDouble() * 14.0;
      final dy = -4.0 + rng.nextDouble() * 9.0;
      final opacity = 0.86 + rng.nextDouble() * 0.08;
      return StampPlacementVariation(
        angleRad: deg * math.pi / 180.0,
        offsetX: dx,
        offsetY: dy,
        inkOpacity: opacity,
        grainSeed: hash ^ 0x5A3C,
      );
    }

    // Official Town Treasure oval stamp: 80% natural right-hand counter-clockwise
    // tilt (-9.2° to -2.6°), 20% subtle clockwise press (+1.8° to +4.8°).
    final deg = rng.nextDouble() < 0.80
        ? (-9.2 + rng.nextDouble() * 6.6)
        : (1.8 + rng.nextDouble() * 3.0);
    final dx = -12.0 + rng.nextDouble() * 20.0;
    final dy = rng.nextDouble() * 10.0;
    final opacity = 0.82 + rng.nextDouble() * 0.08;

    return StampPlacementVariation(
      angleRad: deg * math.pi / 180.0,
      offsetX: dx,
      offsetY: dy,
      inkOpacity: opacity,
      grainSeed: hash,
    );
  }

  static int _stableHash(String input) {
    var h = 0x811c9dc5;
    for (var i = 0; i < input.length; i++) {
      h ^= input.codeUnitAt(i);
      h = (h * 0x01000193) & 0x7fffffff;
    }
    return h;
  }
}

/// Realistic wet-ink oval rubber-stamp renderer for all Town Treasure PDFs
/// (Invoices, Statements, Branded Documents, and Price Lists).
///
/// Renders a classic royal-blue rubber-pad oval seal (`#1D3C8A`) with double
/// concentric distressed oval outlines, crimson adjustable date-stamper
/// (`#B91C1C`), handwritten signature blending naturally inside/across the
/// oval, real PDF `Multiply` translucency, and deterministic per-document
/// randomized wrist tilt and press offset.
class PdfRealisticStamp {
  PdfRealisticStamp._();

  static const PdfColor stampBlueInk = PdfColor.fromInt(0xFF1D3C8A);
  static const PdfColor stampDateRedInk = PdfColor.fromInt(0xFFB91C1C);
  static const PdfColor sigLineSlate = PdfColor.fromInt(0xFF475569);
  static const PdfColor sigCaptionMuted = PdfColor.fromInt(0xFF64748B);

  static const List<String> _months = [
    'JAN',
    'FEB',
    'MAR',
    'APR',
    'MAY',
    'JUN',
    'JUL',
    'AUG',
    'SEP',
    'OCT',
    'NOV',
    'DEC',
  ];

  /// Formats `YYYY-MM-DD`, `DD/MM/YYYY`, or ISO strings into uppercase
  /// rubber date-stamper format (e.g. `30 NOV 2026`).
  static String formatRubberStampDate(String rawDate) {
    final trimmed = rawDate.trim();
    if (trimmed.isEmpty) return '';

    final isoMatch = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(trimmed);
    if (isoMatch != null) {
      final y = int.tryParse(isoMatch.group(1)!);
      final m = int.tryParse(isoMatch.group(2)!);
      final d = int.tryParse(isoMatch.group(3)!);
      if (y != null && m != null && d != null && m >= 1 && m <= 12) {
        return '${d.toString().padLeft(2, '0')} ${_months[m - 1]} $y';
      }
    }

    final dmyMatch =
        RegExp(r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})$').firstMatch(trimmed);
    if (dmyMatch != null) {
      final d = int.tryParse(dmyMatch.group(1)!);
      final m = int.tryParse(dmyMatch.group(2)!);
      final y = int.tryParse(dmyMatch.group(3)!);
      if (y != null && m != null && d != null && m >= 1 && m <= 12) {
        return '${d.toString().padLeft(2, '0')} ${_months[m - 1]} $y';
      }
    }

    return trimmed.toUpperCase();
  }

  /// Renders Town Treasure's official blue-ink oval rubber stamp with red date
  /// and handwritten signature inside/across the seal in true PDF `Multiply`
  /// blend mode with deterministic per-document randomized placement.
  static pw.Widget buildOfficialAuthorizationBlock({
    required pw.MemoryImage? stampImage,
    required pw.MemoryImage? sigImage,
    required String statusLabel,
    required String dateText,
    String placementSeed = '',
    String footerLocationLine = 'NAIROBI, KENYA | TEL: 0708 567 696',
    bool showStamp = true,
    bool showSignature = true,
    double width = 224,
  }) {
    final formattedDate = formatRubberStampDate(dateText);
    final seed = placementSeed.trim().isNotEmpty
        ? placementSeed.trim()
        : '$statusLabel|$formattedDate|$footerLocationLine';
    final variation = StampPlacementVariation.fromSeed(seed);

    if (!showStamp) {
      return _buildSignatureOnlyBase(sigImage: sigImage, width: width);
    }

    final ovalStamp = PdfWetInkBlend(
      opacity: variation.inkOpacity,
      child: pw.Transform.rotate(
        angle: variation.angleRad,
        child: _buildDoubleOvalBlueRubberSeal(
          stampImage: stampImage,
          sigImage: showSignature ? sigImage : null,
          statusLabel: statusLabel.trim().isNotEmpty
              ? statusLabel.trim().toUpperCase()
              : 'AUTHORIZED',
          dateLabel: formattedDate,
          footerLine: footerLocationLine,
          width: width - 10,
          grainSeed: variation.grainSeed,
        ),
      ),
    );

    if (!showSignature) {
      return pw.SizedBox(
        width: width,
        child: pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 8),
          child: pw.Center(child: ovalStamp),
        ),
      );
    }

    // Place the blue oval stamp with signature inside/overlapping the
    // signatory line beneath so the ink multiplies directly across the line.
    return pw.SizedBox(
      width: width,
      child: pw.Stack(
        overflow: pw.Overflow.visible,
        alignment: pw.Alignment.topCenter,
        children: [
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 108),
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                pw.Container(
                  width: width - 40,
                  height: 0.75,
                  color: sigLineSlate,
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  'AUTHORIZED SIGNATORY',
                  style: pw.TextStyle(
                    fontSize: 6.4,
                    fontWeight: pw.FontWeight.bold,
                    color: sigCaptionMuted,
                    letterSpacing: 0.7,
                  ),
                ),
              ],
            ),
          ),
          pw.Positioned(
            top: variation.offsetY,
            left: 5 + variation.offsetX,
            child: ovalStamp,
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildSignatureOnlyBase({
    required pw.MemoryImage? sigImage,
    required double width,
  }) {
    return pw.Container(
      width: width,
      padding: const pw.EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          if (sigImage != null)
            PdfWetInkBlend(
              opacity: 0.94,
              child: pw.Image(
                sigImage,
                height: 44,
                width: 158,
                fit: pw.BoxFit.contain,
              ),
            )
          else
            pw.SizedBox(height: 26),
          pw.SizedBox(height: 2),
          pw.Container(
            width: width - 34,
            height: 0.8,
            color: sigLineSlate,
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            'AUTHORIZED SIGNATORY',
            style: pw.TextStyle(
              fontSize: 6.5,
              fontWeight: pw.FontWeight.bold,
              color: sigCaptionMuted,
              letterSpacing: 0.7,
            ),
          ),
        ],
      ),
    );
  }

  /// Double concentric OVAL rubber stamp in royal-blue stamp-pad ink with
  /// organic broken-arc dry-ink wear, crimson center date-stamper, and
  /// handwritten signature naturally integrated inside the lower oval curve.
  static pw.Widget _buildDoubleOvalBlueRubberSeal({
    required pw.MemoryImage? stampImage,
    required pw.MemoryImage? sigImage,
    required String statusLabel,
    required String dateLabel,
    required String footerLine,
    required double width,
    required int grainSeed,
  }) {
    final sealHeight = sigImage != null ? 118.0 : 96.0;
    return pw.SizedBox(
      width: width,
      height: sealHeight,
      child: pw.Stack(
        alignment: pw.Alignment.center,
        children: [
          pw.Positioned.fill(
            child: pw.CustomPaint(
              painter: (PdfGraphics canvas, PdfPoint size) {
                final rng = math.Random(grainSeed);
                final cx = size.x / 2.0;
                final cy = size.y / 2.0;
                final rxOuter = (size.x / 2.0) - 2.0;
                final ryOuter = (size.y / 2.0) - 2.0;

                // Outer thick blue oval ring with natural ink-pad skip gaps
                _drawOrganicDistressedOval(
                  canvas,
                  cx: cx,
                  cy: cy,
                  rx: rxOuter,
                  ry: ryOuter,
                  strokeWidth: 2.1,
                  color: stampBlueInk,
                  rng: rng,
                );
                // Inner thin hairline oval ring
                _drawOrganicDistressedOval(
                  canvas,
                  cx: cx,
                  cy: cy,
                  rx: rxOuter - 3.6,
                  ry: ryOuter - 3.4,
                  strokeWidth: 0.75,
                  color: stampBlueInk,
                  rng: rng,
                );
              },
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 22, vertical: 9),
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                if (stampImage != null)
                  pw.Image(
                    stampImage,
                    height: 29,
                    width: width - 66,
                    fit: pw.BoxFit.contain,
                  )
                else
                  pw.Text(
                    'TOWN TREASURE LIMITED',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: 7.8,
                      fontWeight: pw.FontWeight.bold,
                      color: stampBlueInk,
                      letterSpacing: 0.8,
                    ),
                  ),
                pw.SizedBox(height: 2.5),
                pw.Container(
                  width: width - 48,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.6,
                  ),
                  decoration: const pw.BoxDecoration(
                    border: pw.Border.symmetric(
                      horizontal: pw.BorderSide(
                        color: stampBlueInk,
                        width: 0.7,
                      ),
                    ),
                  ),
                  child: pw.Text(
                    statusLabel,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: 8.6,
                      fontWeight: pw.FontWeight.bold,
                      color: stampBlueInk,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
                if (dateLabel.isNotEmpty) ...[
                  pw.SizedBox(height: 2.2),
                  pw.Text(
                    dateLabel,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      font: pw.Font.courierBold(),
                      fontSize: 8.8,
                      color: stampDateRedInk,
                      letterSpacing: 1.1,
                    ),
                  ),
                ],
                if (sigImage != null) ...[
                  pw.SizedBox(height: 1.5),
                  pw.Image(
                    sigImage,
                    height: 26,
                    width: width - 78,
                    fit: pw.BoxFit.contain,
                  ),
                ],
                pw.SizedBox(height: 1.5),
                pw.Text(
                  footerLine,
                  textAlign: pw.TextAlign.center,
                  maxLines: 1,
                  style: pw.TextStyle(
                    fontSize: 5.2,
                    fontWeight: pw.FontWeight.bold,
                    color: stampBlueInk,
                    letterSpacing: 0.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Draws an elliptical rubber-stamp ring composed of fine arc strokes with
  /// subtle natural dry-ink gaps so paper texture shines through under Multiply.
  static void _drawOrganicDistressedOval(
    PdfGraphics canvas, {
    required double cx,
    required double cy,
    required double rx,
    required double ry,
    required double strokeWidth,
    required PdfColor color,
    required math.Random rng,
  }) {
    if (rx <= 6 || ry <= 6) return;
    canvas
      ..setStrokeColor(color)
      ..setLineWidth(strokeWidth)
      ..setLineCap(PdfLineCap.round);

    const totalSteps = 120;
    var i = 0;
    while (i < totalSteps) {
      final runSteps = 8 + rng.nextInt(14);
      final endStep = math.min(totalSteps, i + runSteps);
      for (var s = i; s <= endStep; s++) {
        final theta = (s / totalSteps) * 2.0 * math.pi;
        final px = cx + rx * math.cos(theta);
        final py = cy + ry * math.sin(theta);
        if (s == i) {
          canvas.moveTo(px, py);
        } else {
          canvas.lineTo(px, py);
        }
      }
      // 1-step subtle dry-ink gap (~1.4-2.5pt along the ellipse)
      i = endStep + 1;
    }
    canvas.strokePath();
  }

  /// Renders a client's camera-absorbed wet rubber stamp inside the POD
  /// acceptance zone using real PDF `Multiply` blend mode and per-invoice
  /// randomized angle & offset overlapping the acceptance line.
  static pw.Widget buildClientPodStampImpression({
    required pw.MemoryImage clientPodImage,
    String placementSeed = '',
    double width = 198,
  }) {
    final variation = StampPlacementVariation.fromSeed(
      placementSeed.trim().isNotEmpty ? placementSeed : 'pod_default',
      isClientPod: true,
    );

    return pw.Container(
      width: width,
      padding: const pw.EdgeInsets.fromLTRB(10, 8, 10, 6),
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        border: pw.Border.all(
          color: const PdfColor.fromInt(0xFFCBD5E1),
          width: 0.9,
          style: pw.BorderStyle.dashed,
        ),
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Stack(
        overflow: pw.Overflow.visible,
        alignment: pw.Alignment.center,
        children: [
          pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.SizedBox(height: 54),
              pw.Container(
                width: width - 38,
                height: 0.7,
                color: const PdfColor.fromInt(0xFF94A3B8),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                'CLIENT RECEIVING STAMP & SIGN-OFF',
                style: pw.TextStyle(
                  fontSize: 6.2,
                  fontWeight: pw.FontWeight.bold,
                  color: sigCaptionMuted,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
          pw.Positioned(
            top: -2 + variation.offsetY,
            left: 4 + variation.offsetX,
            right: 4 - variation.offsetX,
            child: pw.Center(
              child: PdfWetInkBlend(
                opacity: variation.inkOpacity,
                child: pw.Transform.rotate(
                  angle: variation.angleRad,
                  child: pw.Image(
                    clientPodImage,
                    height: 68,
                    width: width - 16,
                    fit: pw.BoxFit.contain,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
