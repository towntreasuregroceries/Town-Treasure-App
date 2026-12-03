import 'dart:math' as math;

import 'package:flutter/widgets.dart' show Matrix4;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:town_treasure_groceries/ui/core/stamp_signature_helper.dart';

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

/// Computed human-imperfection placement for both the rubber stamp and the
/// handwritten signature (coordinated wrist tilt, natural side-shoulder
/// offset, pen baseline drift, ink-pad saturation, and organic border grain).
class StampPlacementVariation {
  const StampPlacementVariation({
    required this.angleRad,
    required this.offsetX,
    required this.offsetY,
    required this.inkOpacity,
    required this.grainSeed,
    this.sigAngleRad = 0.0,
    this.sigOffsetX = 0.0,
    this.sigOffsetY = 0.0,
    this.sigScale = 1.0,
    this.sigOpacity = 0.93,
  });

  final double angleRad;
  final double offsetX;
  final double offsetY;
  final double inkOpacity;
  final int grainSeed;

  /// Subtle independent human pen variations on the signatory line below.
  final double sigAngleRad;
  final double sigOffsetX;
  final double sigOffsetY;
  final double sigScale;
  final double sigOpacity;

  /// Generates a realistic, coordinated human hand-signed and hand-stamped
  /// placement deterministically from [seedKey] (e.g. invoice ID / document
  /// reference) so every document looks genuinely signed & stamped by hand,
  /// yet re-exporting the exact same document is 100% consistent.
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

    // Choose one of 3 natural human sign-then-stamp postures so the oval seal
    // gently kisses the edge of the signature without ever obscuring it:
    //  - 45% Left-shoulder stamp + right-leaning signature
    //  - 35% Right-shoulder stamp + left-leaning signature
    //  - 20% Centered executive stamp kissing the upper signature stroke
    final postureRoll = rng.nextDouble();
    final double stampDeg;
    final double stampDx;
    final double stampDy;
    final double sigDx;

    if (postureRoll < 0.45) {
      // Left-shoulder press (natural right-handed counter-clockwise stamp)
      stampDeg = -7.0 + rng.nextDouble() * 4.5; // -7.0° to -2.5°
      stampDx = -10.0 + rng.nextDouble() * 5.5; // -10.0 to -4.5 pt
      stampDy = rng.nextDouble() * 3.5;
      sigDx = 4.0 + rng.nextDouble() * 7.5; // +4.0 to +11.5 pt
    } else if (postureRoll < 0.80) {
      // Right-shoulder press (signature slightly left, stamp slightly right)
      stampDeg = rng.nextDouble() < 0.65
          ? (-5.2 + rng.nextDouble() * 3.2) // -5.2° to -2.0°
          : (1.4 + rng.nextDouble() * 2.4); // +1.4° to +3.8°
      stampDx = 4.5 + rng.nextDouble() * 6.0; // +4.5 to +10.5 pt
      stampDy = rng.nextDouble() * 3.5;
      sigDx = -10.0 + rng.nextDouble() * 6.0; // -10.0 to -4.0 pt
    } else {
      // Centered executive press
      stampDeg = rng.nextDouble() < 0.78
          ? (-6.6 + rng.nextDouble() * 4.2)
          : (1.6 + rng.nextDouble() * 2.2);
      stampDx = -4.0 + rng.nextDouble() * 8.0;
      stampDy = rng.nextDouble() * 3.0;
      sigDx = -4.5 + rng.nextDouble() * 9.0;
    }

    final opacity = 0.84 + rng.nextDouble() * 0.07;
    final sigDeg = -2.6 + rng.nextDouble() * 5.0; // -2.6° to +2.4° pen slant
    final sigDy = -1.0 + rng.nextDouble() * 3.0; // subtle baseline dip
    final sigScale = 0.95 + rng.nextDouble() * 0.09;
    final sigOpacity = 0.91 + rng.nextDouble() * 0.06;

    return StampPlacementVariation(
      angleRad: stampDeg * math.pi / 180.0,
      offsetX: stampDx,
      offsetY: stampDy,
      inkOpacity: opacity,
      grainSeed: hash,
      sigAngleRad: sigDeg * math.pi / 180.0,
      sigOffsetX: sigDx,
      sigOffsetY: sigDy,
      sigScale: sigScale,
      sigOpacity: sigOpacity,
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

/// Realistic compact wet-ink oval rubber-stamp renderer for all Town Treasure
/// PDFs (Invoices, Statements, Branded Documents, and Price Lists).
///
/// Styled after classic Kenyan corporate/bank oval seals:
/// - Compact physical rubber-stamp proportions (`158 × 86 pt`, ~55 × 30 mm)
/// - Concentric double outer rim + inner oval frame in royal-blue ink (`#1D3C8A`)
/// - Curved elliptical top arc (`TOWN TREASURE LIMITED`), side 5-pointed stars,
///   and upright curved bottom arc (`Email: thetowntreasure25@gmail.com`)
/// - Inner oval featuring the Town Treasure `assets/stamp.png` logo, crimson
///   adjustable date-stamper (`#B91C1C`), and integrated handwritten signature
/// - True PDF `Multiply` translucency + per-document randomized hand-stamp tilt
class PdfRealisticStamp {
  PdfRealisticStamp._();

  static const PdfColor stampBlueInk = PdfColor.fromInt(0xFF1D3C8A);
  static const PdfColor stampDateRedInk = PdfColor.fromInt(0xFFB91C1C);
  static const PdfColor sigLineSlate = PdfColor.fromInt(0xFF475569);
  static const PdfColor sigCaptionMuted = PdfColor.fromInt(0xFF64748B);

  static const String defaultTopArcText = 'TOWN TREASURE LIMITED';
  static const String defaultBottomArcText =
      'Email: thetowntreasure25@gmail.com';

  static const double defaultSealWidth = 154.0;
  static const double defaultSealHeight = 84.0;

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

  /// Renders Town Treasure's standalone custom oval bank-grade rubber stamp
  /// (double outer oval, curved top/bottom lettering, side stars, inner logo,
  /// crimson adjustable date, and status caption) in true PDF `Multiply` wet-ink
  /// blend mode for placement anywhere on an arbitrary PDF form.
  static pw.Widget buildStandaloneOvalStamp({
    required pw.MemoryImage? stampImage,
    String statusLabel = 'OFFICIAL',
    String dateText = '',
    String topArcText = defaultTopArcText,
    String bottomArcText = defaultBottomArcText,
    double width = defaultSealWidth,
    double rotationDeg = -4.0,
    double inkOpacity = 0.88,
    int grainSeed = 7,
  }) {
    final sealWidth = width.clamp(64.0, 320.0);
    final sealHeight = sealWidth * (defaultSealHeight / defaultSealWidth);
    final formattedDate = formatRubberStampDate(dateText);
    final angleRad = -rotationDeg * math.pi / 180.0;

    return PdfWetInkBlend(
      opacity: inkOpacity.clamp(0.45, 1.0),
      child: pw.Transform.rotate(
        angle: angleRad,
        child: _buildCompactOvalBankSeal(
          stampImage: stampImage,
          statusLabel: statusLabel.trim().isNotEmpty
              ? statusLabel.trim().toUpperCase()
              : 'OFFICIAL',
          dateLabel: formattedDate,
          topArcText: topArcText,
          bottomArcText: bottomArcText,
          width: sealWidth,
          height: sealHeight,
          grainSeed: grainSeed,
        ),
      ),
    );
  }

  /// Renders Town Treasure's compact official blue-ink oval rubber stamp with
  /// curved outer-ring lettering, `assets/stamp.png` logo, red date, and
  /// integrated signature in true PDF `Multiply` blend mode.
  static pw.Widget buildOfficialAuthorizationBlock({
    required pw.MemoryImage? stampImage,
    required pw.MemoryImage? sigImage,
    required String statusLabel,
    required String dateText,
    String placementSeed = '',
    String footerLocationLine = defaultBottomArcText,
    String topArcText = defaultTopArcText,
    String bottomArcText = defaultBottomArcText,
    bool showStamp = true,
    bool showSignature = true,
    double width = 186,
  }) {
    final formattedDate = formatRubberStampDate(dateText);
    final seed = placementSeed.trim().isNotEmpty
        ? placementSeed.trim()
        : '$statusLabel|$formattedDate|$footerLocationLine';
    final variation = StampPlacementVariation.fromSeed(seed);

    // Synthesize a subtle, deterministic, biomechanically unique variation of
    // the saved handwritten signature for this specific document seed.
    final effectiveSigImage = sigImage != null
        ? pw.MemoryImage(
            StampSignatureHelper.humaniseSignatureForDocument(
              sigImage.bytes,
              seed: seed,
            ),
          )
        : null;

    if (!showStamp) {
      return _buildSignatureOnlyBase(
        sigImage: effectiveSigImage,
        width: width,
        variation: variation,
      );
    }

    final sealWidth = math.min(defaultSealWidth, width - 22);
    final sealHeight = sealWidth * (defaultSealHeight / defaultSealWidth);

    final ovalStamp = PdfWetInkBlend(
      opacity: variation.inkOpacity,
      child: pw.Transform.rotate(
        angle: variation.angleRad,
        child: _buildCompactOvalBankSeal(
          stampImage: stampImage,
          statusLabel: statusLabel.trim().isNotEmpty
              ? statusLabel.trim().toUpperCase()
              : 'AUTHORIZED',
          dateLabel: formattedDate,
          topArcText: topArcText,
          bottomArcText: bottomArcText,
          width: sealWidth,
          height: sealHeight,
          grainSeed: variation.grainSeed,
        ),
      ),
    );

    if (!showSignature) {
      return pw.SizedBox(
        width: width,
        child: pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 6),
          child: pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [ovalStamp],
          ),
        ),
      );
    }

    // Coordinated human sign-then-stamp choreography:
    // The handwritten signature rests naturally along the signatory line with
    // its own subtle pen slant, horizontal drift, and baseline dip, while the
    // compact oval rubber seal lands beside/over its upper shoulder in true
    // PDF Multiply wet-ink blend mode — keeping both the signature and the
    // inner verified/approved status crisp and completely legible.
    final sigHeight = 36.0 * variation.sigScale;
    final sigWidth = (width - 52) * variation.sigScale;
    final ruleTop = sealHeight + 22.0;

    return pw.SizedBox(
      width: width,
      child: pw.Stack(
        overflow: pw.Overflow.visible,
        alignment: pw.Alignment.topCenter,
        children: [
          // 1. Fixed printed signatory line + caption
          pw.Padding(
            padding: pw.EdgeInsets.only(top: ruleTop),
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                pw.Container(
                  width: width - 26,
                  height: 0.7,
                  color: sigLineSlate,
                ),
                pw.SizedBox(height: 2.5),
                pw.Text(
                  'AUTHORIZED SIGNATORY',
                  style: pw.TextStyle(
                    fontSize: 5.8,
                    fontWeight: pw.FontWeight.bold,
                    color: sigCaptionMuted,
                    letterSpacing: 0.65,
                  ),
                ),
              ],
            ),
          ),
          // 2. Handwritten ballpoint signature resting organically on the rule
          if (effectiveSigImage != null)
            pw.Positioned(
              top: ruleTop - sigHeight + 2.5 + variation.sigOffsetY,
              left: ((width - sigWidth) / 2.0) + variation.sigOffsetX,
              child: PdfWetInkBlend(
                opacity: variation.sigOpacity,
                child: pw.Transform.rotate(
                  angle: variation.sigAngleRad,
                  child: pw.Image(
                    effectiveSigImage,
                    height: sigHeight,
                    width: sigWidth,
                    fit: pw.BoxFit.contain,
                  ),
                ),
              ),
            ),
          // 3. Hand-pressed oval rubber seal stamped dynamically beside/over
          //    the upper edge of the signature in Multiply wet-ink blend mode
          pw.Positioned(
            top: variation.offsetY,
            left: ((width - sealWidth) / 2.0) + variation.offsetX,
            child: ovalStamp,
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildSignatureOnlyBase({
    required pw.MemoryImage? sigImage,
    required double width,
    required StampPlacementVariation variation,
  }) {
    final sigHeight = 34.0 * variation.sigScale;
    final sigWidth = (width - 42) * variation.sigScale;
    return pw.SizedBox(
      width: width,
      child: pw.Stack(
        overflow: pw.Overflow.visible,
        alignment: pw.Alignment.topCenter,
        children: [
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 34),
            child: pw.Column(
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                pw.Container(
                  width: width - 26,
                  height: 0.75,
                  color: sigLineSlate,
                ),
                pw.SizedBox(height: 2.5),
                pw.Text(
                  'AUTHORIZED SIGNATORY',
                  style: pw.TextStyle(
                    fontSize: 5.8,
                    fontWeight: pw.FontWeight.bold,
                    color: sigCaptionMuted,
                    letterSpacing: 0.65,
                  ),
                ),
              ],
            ),
          ),
          if (sigImage != null)
            pw.Positioned(
              top: 34 - sigHeight + 2.5 + variation.sigOffsetY,
              left: ((width - sigWidth) / 2.0) + (variation.sigOffsetX * 0.45),
              child: PdfWetInkBlend(
                opacity: variation.sigOpacity,
                child: pw.Transform.rotate(
                  angle: variation.sigAngleRad,
                  child: pw.Image(
                    sigImage,
                    height: sigHeight,
                    width: sigWidth,
                    fit: pw.BoxFit.contain,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Compact concentric oval rubber stamp with curved outer-ring text,
  /// side stars, `assets/stamp.png` logo, red center date, and verified/status
  /// caption preserved cleanly inside the inner oval.
  static pw.Widget _buildCompactOvalBankSeal({
    required pw.MemoryImage? stampImage,
    required String statusLabel,
    required String dateLabel,
    required String topArcText,
    required String bottomArcText,
    required double width,
    required double height,
    required int grainSeed,
  }) {
    final scale = width / defaultSealWidth;
    final logoHeight = 18.0 * scale;

    return pw.SizedBox(
      width: width,
      height: height,
      child: pw.Stack(
        alignment: pw.Alignment.center,
        children: [
          pw.Positioned.fill(
            child: _PdfOvalRubberSealFrame(
              width: width,
              height: height,
              topArcText: topArcText,
              bottomArcText: bottomArcText,
              inkColor: stampBlueInk,
              grainSeed: grainSeed,
            ),
          ),
          // Inner oval content: assets/stamp.png Logo -> Red Date -> Verified/Status
          pw.Padding(
            padding: pw.EdgeInsets.fromLTRB(
              24 * scale,
              14 * scale,
              24 * scale,
              16 * scale,
            ),
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                if (stampImage != null)
                  pw.Image(
                    stampImage,
                    height: logoHeight,
                    width: 58 * scale,
                    fit: pw.BoxFit.contain,
                  )
                else
                  pw.Text(
                    'TOWN TREASURE',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: 6.3 * scale,
                      fontWeight: pw.FontWeight.bold,
                      color: stampBlueInk,
                      letterSpacing: 0.6,
                    ),
                  ),
                if (dateLabel.isNotEmpty) ...[
                  pw.SizedBox(height: 1.4 * scale),
                  pw.Text(
                    dateLabel,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      font: pw.Font.courierBold(),
                      fontSize: 9.1 * scale,
                      color: stampDateRedInk,
                      letterSpacing: 0.65 * scale,
                    ),
                  ),
                ],
                pw.SizedBox(height: 1.8 * scale),
                pw.Container(
                  width: 74 * scale,
                  padding: pw.EdgeInsets.symmetric(
                    horizontal: 3 * scale,
                    vertical: 1.0 * scale,
                  ),
                  decoration: pw.BoxDecoration(
                    border: pw.Border(
                      top: pw.BorderSide(
                        color: stampBlueInk,
                        width: 0.45 * scale,
                      ),
                    ),
                  ),
                  child: pw.FittedBox(
                    fit: pw.BoxFit.scaleDown,
                    child: pw.Text(
                      statusLabel,
                      textAlign: pw.TextAlign.center,
                      maxLines: 1,
                      style: pw.TextStyle(
                        fontSize: 5.7 * scale,
                        fontWeight: pw.FontWeight.bold,
                        color: stampBlueInk,
                        letterSpacing: 0.65 * scale,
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

/// Vector PDF painter for the concentric distressed oval rings, left/right
/// 5-pointed stars, and proportional elliptical curved text along the top and
/// bottom ring channels.
class _PdfOvalRubberSealFrame extends pw.Widget {
  _PdfOvalRubberSealFrame({
    required this.width,
    required this.height,
    required this.topArcText,
    required this.bottomArcText,
    required this.inkColor,
    required this.grainSeed,
  });

  final double width;
  final double height;
  final String topArcText;
  final String bottomArcText;
  final PdfColor inkColor;
  final int grainSeed;

  @override
  void layout(
    pw.Context context,
    pw.BoxConstraints constraints, {
    bool parentUsesSize = false,
  }) {
    box = PdfRect(
      0,
      0,
      constraints.constrainWidth(width),
      constraints.constrainHeight(height),
    );
  }

  @override
  void paint(pw.Context context) {
    super.paint(context);
    if (box == null) return;

    final w = box!.width;
    final h = box!.height;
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

    final rng = math.Random(grainSeed);
    final canvas = context.canvas;
    final pdfFont = pw.Font.helveticaBold().getFont(context);

    final originMat = Matrix4.identity()
      ..translateByDouble(box!.left, box!.bottom, 0, 1);

    canvas
      ..saveContext()
      ..setTransform(originMat);

    // 1. Concentric distressed double outer oval + inner oval frame
    _drawOrganicDistressedOval(
      canvas,
      cx: cx,
      cy: cy,
      rx: rxOuter,
      ry: ryOuter,
      strokeWidth: 1.7 * scale,
      color: inkColor,
      rng: rng,
    );
    _drawOrganicDistressedOval(
      canvas,
      cx: cx,
      cy: cy,
      rx: rxRim,
      ry: ryRim,
      strokeWidth: 0.55 * scale,
      color: inkColor,
      rng: rng,
    );
    _drawOrganicDistressedOval(
      canvas,
      cx: cx,
      cy: cy,
      rx: rxInner,
      ry: ryInner,
      strokeWidth: 0.85 * scale,
      color: inkColor,
      rng: rng,
    );

    // 2. Left & right 5-pointed divider stars at 9 o'clock and 3 o'clock
    _drawFivePointStar(
      canvas,
      cx: cx - rxText,
      cy: cy,
      outerRadius: 3.55 * scale,
      innerRadius: 1.5 * scale,
      color: inkColor,
    );
    _drawFivePointStar(
      canvas,
      cx: cx + rxText,
      cy: cy,
      outerRadius: 3.55 * scale,
      innerRadius: 1.5 * scale,
      color: inkColor,
    );

    // 3. Curved top arc text (reading left-to-right over the upper oval)
    _drawEllipticalArcText(
      canvas,
      font: pdfFont,
      text: topArcText,
      cx: cx,
      cy: cy,
      rx: rxText,
      ry: ryText,
      baseFontSize: 8.1 * scale,
      charSpacing: 0.95 * scale,
      isTopArc: true,
      color: inkColor,
    );

    // 4. Curved bottom arc text (reading left-to-right upright along bottom)
    _drawEllipticalArcText(
      canvas,
      font: pdfFont,
      text: bottomArcText,
      cx: cx,
      cy: cy,
      rx: rxText,
      ry: ryText,
      baseFontSize: 6.15 * scale,
      charSpacing: 0.38 * scale,
      isTopArc: false,
      color: inkColor,
    );

    canvas.restoreContext();
  }

  /// Draws a continuous authentic rubber-stamp oval ring with natural subtle
  /// hand-press pressure variation and ultra-fine ink-pad micro-breaks (never
  /// uniform dashes) so paper grain shows softly through Multiply blend mode.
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
      ..setLineCap(PdfLineCap.round)
      ..setLineJoin(PdfLineJoin.round);

    // Continuous pressure-modulated segments around the full 360-degree oval,
    // with just 2-3 tiny organic hairline micro-skips like a real ink pad.
    const totalSteps = 240;
    final skipStarts = <int>{
      18 + rng.nextInt(32),
      105 + rng.nextInt(45),
      188 + rng.nextInt(38),
    };

    var i = 0;
    while (i < totalSteps) {
      final chunkLen = 16 + rng.nextInt(20);
      final endStep = math.min(totalSteps, i + chunkLen);
      final localWidth =
          strokeWidth * (0.86 + rng.nextDouble() * 0.24);
      canvas.setLineWidth(localWidth);

      var started = false;
      for (var s = i; s <= endStep; s++) {
        if (skipStarts.contains(s)) {
          if (started) {
            canvas.strokePath();
            started = false;
          }
          continue;
        }
        final theta = (s / totalSteps) * 2.0 * math.pi;
        final px = cx + rx * math.cos(theta);
        final py = cy + ry * math.sin(theta);
        if (!started) {
          canvas.moveTo(px, py);
          started = true;
        } else {
          canvas.lineTo(px, py);
        }
      }
      if (started) {
        canvas.strokePath();
      }
      i = endStep;
    }
  }

  static void _drawFivePointStar(
    PdfGraphics canvas, {
    required double cx,
    required double cy,
    required double outerRadius,
    required double innerRadius,
    required PdfColor color,
  }) {
    canvas.setFillColor(color);
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? outerRadius : innerRadius;
      // Start at 12 o'clock (+pi/2 in PDF Y-up coordinates)
      final angle = (math.pi / 2.0) + (i * math.pi / 5.0);
      final px = cx + r * math.cos(angle);
      final py = cy + r * math.sin(angle);
      if (i == 0) {
        canvas.moveTo(px, py);
      } else {
        canvas.lineTo(px, py);
      }
    }
    canvas
      ..closePath()
      ..fillPath();
  }

  /// Places each character proportionally along the exact arc length of the
  /// upper or lower half-ellipse, rotated cleanly to match the local tangent.
  static void _drawEllipticalArcText(
    PdfGraphics canvas, {
    required PdfFont font,
    required String text,
    required double cx,
    required double cy,
    required double rx,
    required double ry,
    required double baseFontSize,
    required double charSpacing,
    required bool isTopArc,
    required PdfColor color,
  }) {
    final cleaned = _sanitizeAscii(text.trim());
    if (cleaned.isEmpty || rx <= 8 || ry <= 8) return;

    // Build high-resolution cumulative arc-length lookup table for the half-ellipse:
    // Top arc:    theta from pi (9 o'clock) -> 0 (3 o'clock)
    // Bottom arc: theta from pi (9 o'clock) -> 2*pi (3 o'clock)
    const samples = 512;
    final thetas = List<double>.filled(samples + 1, 0);
    final cumArc = List<double>.filled(samples + 1, 0);

    var prevX = cx - rx;
    var prevY = cy;
    thetas[0] = math.pi;
    cumArc[0] = 0.0;

    for (var i = 1; i <= samples; i++) {
      final t = i / samples;
      final theta = isTopArc ? math.pi * (1.0 - t) : math.pi * (1.0 + t);
      final x = cx + rx * math.cos(theta);
      final y = cy + ry * math.sin(theta);
      final dx = x - prevX;
      final dy = y - prevY;
      thetas[i] = theta;
      cumArc[i] = cumArc[i - 1] + math.sqrt(dx * dx + dy * dy);
      prevX = x;
      prevY = y;
    }

    final halfArcLength = cumArc[samples];
    final maxAllowedSpan = halfArcLength * 0.84;

    // Measure proportional advance widths at baseFontSize
    final rawAdvances = <double>[];
    var totalWidth = 0.0;
    for (var i = 0; i < cleaned.length; i++) {
      final code = cleaned.codeUnitAt(i);
      final adv = font.isRuneSupported(code)
          ? font.glyphMetrics(code).advanceWidth
          : 0.55;
      final w = adv * baseFontSize;
      rawAdvances.add(w);
      totalWidth += w;
      if (i < cleaned.length - 1) {
        totalWidth += charSpacing;
      }
    }

    // Auto-scale cleanly if a long string would otherwise approach the stars
    var fontSize = baseFontSize;
    var spacing = charSpacing;
    var span = totalWidth;
    if (span > maxAllowedSpan && span > 0) {
      final ratio = maxAllowedSpan / span;
      fontSize *= ratio;
      spacing *= ratio;
      for (var i = 0; i < rawAdvances.length; i++) {
        rawAdvances[i] *= ratio;
      }
      span = maxAllowedSpan;
    }

    // Center visual cap height right along the midline of the oval channel
    final capHeight = fontSize * 0.718;
    final baselineShiftY = isTopArc ? (-capHeight * 0.45) : (-capHeight * 0.32);

    var cursorArc = (halfArcLength - span) / 2.0;
    for (var i = 0; i < cleaned.length; i++) {
      final ch = cleaned[i];
      final adv = rawAdvances[i];
      final midArc = cursorArc + (adv / 2.0);
      cursorArc += adv + spacing;

      if (ch == ' ') continue;

      final theta = _thetaAtArcLength(cumArc, thetas, midArc);
      final px = cx + rx * math.cos(theta);
      final py = cy + ry * math.sin(theta);

      // Reading-direction tangent angle (left-to-right upright on both arcs)
      final rot = isTopArc
          ? math.atan2(-ry * math.cos(theta), rx * math.sin(theta))
          : math.atan2(ry * math.cos(theta), -rx * math.sin(theta));

      final mat = Matrix4.identity()
        ..translateByDouble(px, py, 0, 1)
        ..rotateZ(rot);

      canvas
        ..saveContext()
        ..setTransform(mat)
        ..setFillColor(color)
        ..drawString(font, fontSize, ch, -adv / 2.0, baselineShiftY)
        ..restoreContext();
    }
  }

  static double _thetaAtArcLength(
    List<double> cumArc,
    List<double> thetas,
    double targetArc,
  ) {
    final last = cumArc.length - 1;
    if (targetArc <= 0) return thetas[0];
    if (targetArc >= cumArc[last]) return thetas[last];

    var lo = 0;
    var hi = last;
    while (lo + 1 < hi) {
      final mid = (lo + hi) >> 1;
      if (cumArc[mid] <= targetArc) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final segLen = cumArc[hi] - cumArc[lo];
    final frac = segLen > 1e-6 ? (targetArc - cumArc[lo]) / segLen : 0.0;
    return thetas[lo] + frac * (thetas[hi] - thetas[lo]);
  }

  static String _sanitizeAscii(String input) {
    final sb = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final c = input.codeUnitAt(i);
      if (c >= 32 && c <= 126) {
        sb.writeCharCode(c);
      } else {
        sb.write(' ');
      }
    }
    return sb.toString();
  }
}
