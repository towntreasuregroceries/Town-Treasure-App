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
/// saturation, and deterministic seed for organic border ink-skip gaps).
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
      // Subtle organic variation for camera-captured client stamps:
      // -5.5 deg to +2.8 deg, gentle X/Y shift inside the acceptance zone.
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

    // Official Town Treasure stamp: 80% natural right-hand counter-clockwise
    // tilt (-9.2° to -2.6°), 20% subtle clockwise press (+1.8° to +4.8°).
    final deg = rng.nextDouble() < 0.80
        ? (-9.2 + rng.nextDouble() * 6.6)
        : (1.8 + rng.nextDouble() * 3.0);
    // Natural hand offset across the signature block (-14pt..+10pt X, 0..+14pt Y)
    final dx = -14.0 + rng.nextDouble() * 24.0;
    final dy = rng.nextDouble() * 14.0;
    // Slight ink-pad wetness variance (81%..90%)
    final opacity = 0.81 + rng.nextDouble() * 0.09;

    return StampPlacementVariation(
      angleRad: deg * math.pi / 180.0,
      offsetX: dx,
      offsetY: dy,
      inkOpacity: opacity,
      grainSeed: hash,
    );
  }

  static int _stableHash(String input) {
    // FNV-1a 32-bit hash (deterministic across Dart VM / AOT / Web runs)
    var h = 0x811c9dc5;
    for (var i = 0; i < input.length; i++) {
      h ^= input.codeUnitAt(i);
      h = (h * 0x01000193) & 0x7fffffff;
    }
    return h;
  }
}

/// Safaricom/enterprise-grade realistic wet-rubber-stamp renderer for all Town
/// Treasure PDFs (Invoices, Statements, Branded Documents, and Price Lists).
///
/// Combines 5 physical realism techniques:
/// 1. True PDF `Multiply` blend mode (`~81-90%` opacity) so underlying lines
///    and handwritten signatures optically bleed through the stamp dye.
/// 2. Double concentric seal frame drawn with organic broken-stroke dry-ink
///    gaps so paper texture shows through the rubber border even in Multiply.
/// 3. Authentic rubber-stamp pad dye pigments (Forest Ink `#1B5E3A` + Crimson
///    Date-Stamper Ink `#B91C1C`).
/// 4. Per-document randomized wrist angle, X/Y press position, and ink wetness
///    seeded deterministically by document ID/reference.
/// 5. Natural overlap across the handwritten signature block.
class PdfRealisticStamp {
  PdfRealisticStamp._();

  static const PdfColor stampForestInk = PdfColor.fromInt(0xFF1B5E3A);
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

  /// Formats `YYYY-MM-DD`, `DD/MM/YYYY`, or ISO strings into uppercase bank /
  /// Safaricom rubber date-stamper format (e.g. `30 NOV 2026`).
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

  /// Renders Town Treasure's Safaricom-grade official wet rubber stamp
  /// overlapping the Authorized Signatory block in real PDF `Multiply` mode
  /// with natural per-document randomized placement & angle.
  static pw.Widget buildOfficialAuthorizationBlock({
    required pw.MemoryImage? stampImage,
    required pw.MemoryImage? sigImage,
    required String statusLabel,
    required String dateText,
    String placementSeed = '',
    String footerLocationLine = 'NAIROBI, KENYA | TEL: 0708 567 696',
    bool showStamp = true,
    bool showSignature = true,
    double width = 212,
  }) {
    final formattedDate = formatRubberStampDate(dateText);
    final seed = placementSeed.trim().isNotEmpty
        ? placementSeed.trim()
        : '$statusLabel|$formattedDate|$footerLocationLine';
    final variation = StampPlacementVariation.fromSeed(seed);

    final stampWidget = showStamp
        ? PdfWetInkBlend(
            opacity: variation.inkOpacity,
            child: pw.Transform.rotate(
              angle: variation.angleRad,
              child: _buildDoubleBorderRubberSeal(
                stampImage: stampImage,
                statusLabel: statusLabel.trim().isNotEmpty
                    ? statusLabel.trim().toUpperCase()
                    : 'AUTHORIZED',
                dateLabel: formattedDate,
                footerLine: footerLocationLine,
                width: width - 16,
                grainSeed: variation.grainSeed,
              ),
            ),
          )
        : null;

    if (!showSignature && stampWidget != null) {
      return pw.SizedBox(
        width: width,
        child: pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 10),
          child: pw.Center(child: stampWidget),
        ),
      );
    }

    final signatureBase = pw.Container(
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

    if (!showStamp || stampWidget == null) {
      return signatureBase;
    }

    // Stack the tilted Multiply rubber stamp at its unique per-document offset
    // so it organically overlaps the signature strokes & signatory frame.
    return pw.SizedBox(
      width: width,
      child: pw.Stack(
        overflow: pw.Overflow.visible,
        alignment: pw.Alignment.topCenter,
        children: [
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 86),
            child: signatureBase,
          ),
          pw.Positioned(
            top: 2 + variation.offsetY,
            left: 8 + variation.offsetX,
            child: stampWidget,
          ),
        ],
      ),
    );
  }

  /// Double-ring rubber stamp seal drawn with organic micro-broken stroke
  /// segments (real transparent ink-skip gaps that survive PDF Multiply mode!).
  static pw.Widget _buildDoubleBorderRubberSeal({
    required pw.MemoryImage? stampImage,
    required String statusLabel,
    required String dateLabel,
    required String footerLine,
    required double width,
    required int grainSeed,
  }) {
    return pw.SizedBox(
      width: width,
      child: pw.Stack(
        children: [
          pw.Positioned.fill(
            child: pw.CustomPaint(
              painter: (PdfGraphics canvas, PdfPoint size) {
                final rng = math.Random(grainSeed);
                // Outer thick rubber border with tiny dry-ink skip gaps
                _drawOrganicDistressedFrame(
                  canvas,
                  x: 1.0,
                  y: 1.0,
                  w: size.x - 2.0,
                  h: size.y - 2.0,
                  strokeWidth: 2.0,
                  color: stampForestInk,
                  rng: rng,
                );
                // Inner thin hairline border with subtle secondary gaps
                _drawOrganicDistressedFrame(
                  canvas,
                  x: 4.0,
                  y: 4.0,
                  w: size.x - 8.0,
                  h: size.y - 8.0,
                  strokeWidth: 0.75,
                  color: stampForestInk,
                  rng: rng,
                );
              },
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                if (stampImage != null)
                  pw.Image(
                    stampImage,
                    height: 36,
                    width: width - 28,
                    fit: pw.BoxFit.contain,
                  )
                else
                  pw.Text(
                    'TOWN TREASURE LIMITED',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: 8.8,
                      fontWeight: pw.FontWeight.bold,
                      color: stampForestInk,
                      letterSpacing: 0.9,
                    ),
                  ),
                pw.SizedBox(height: 4),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2.2,
                  ),
                  decoration: const pw.BoxDecoration(
                    border: pw.Border.symmetric(
                      horizontal: pw.BorderSide(
                        color: stampForestInk,
                        width: 0.75,
                      ),
                    ),
                  ),
                  child: pw.Text(
                    statusLabel,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: 9.6,
                      fontWeight: pw.FontWeight.bold,
                      color: stampForestInk,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
                if (dateLabel.isNotEmpty) ...[
                  pw.SizedBox(height: 3),
                  pw.Text(
                    dateLabel,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      font: pw.Font.courierBold(),
                      fontSize: 9.0,
                      color: stampDateRedInk,
                      letterSpacing: 1.1,
                    ),
                  ),
                ],
                pw.SizedBox(height: 2.5),
                pw.Text(
                  footerLine,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                    fontSize: 5.8,
                    fontWeight: pw.FontWeight.bold,
                    color: stampForestInk,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Draws a rounded-feel rubber stamp frame whose 4 edges carry tiny natural
  /// dry-ink gaps (1.2-2.8pt) so real paper texture shines through under
  /// `PdfBlendMode.multiply`.
  static void _drawOrganicDistressedFrame(
    PdfGraphics canvas, {
    required double x,
    required double y,
    required double w,
    required double h,
    required double strokeWidth,
    required PdfColor color,
    required math.Random rng,
  }) {
    if (w <= 8 || h <= 8) return;
    canvas
      ..setStrokeColor(color)
      ..setLineWidth(strokeWidth)
      ..setLineCap(PdfLineCap.round);

    void drawSegmentedEdge(double x1, double y1, double x2, double y2) {
      final dx = x2 - x1;
      final dy = y2 - y1;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len <= 1) return;
      var pos = 0.0;
      while (pos < len) {
        final seg = 16.0 + rng.nextDouble() * 28.0;
        final end = math.min(len, pos + seg);
        final t0 = pos / len;
        final t1 = end / len;
        canvas
          ..moveTo(x1 + dx * t0, y1 + dy * t0)
          ..lineTo(x1 + dx * t1, y1 + dy * t1);
        final gap = 1.1 + rng.nextDouble() * 1.9;
        pos = end + gap;
      }
    }

    drawSegmentedEdge(x, y, x + w, y);
    drawSegmentedEdge(x + w, y, x + w, y + h);
    drawSegmentedEdge(x + w, y + h, x, y + h);
    drawSegmentedEdge(x, y + h, x, y);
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
