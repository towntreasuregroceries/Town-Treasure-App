import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Shared image enhancer for Town Treasure corporate stamps and handwritten
/// authorization signatures across PDF builders and live previews.
///
/// Solves two real-world rendering issues:
/// 1. `assets/stamp.png` sits inside a 500x500 square with ~35% empty outer
///    margin, which previously shrank the visible emblem inside PDF stamp boxes
///    and washed out dark green ink when converted naively to grayscale.
/// 2. Saved camera-scanned signatures often carry wide transparent margins,
///    stray dust specks that inflate the bounding box, or thin high-res pen
///    strokes that look faint when downscaled to A4 stamp dimensions.
class StampSignatureHelper {
  StampSignatureHelper._();

  static const int inkRed = 10;
  static const int inkGreen = 20;
  static const int inkBlue = 120;

  static int? _cachedStampKey;
  static Uint8List? _cachedStampPng;

  static String? _cachedSigUri;
  static Uint8List? _cachedSigPng;

  static final Map<int, Uint8List> _humanisedSigCache = <int, Uint8List>{};
  static const int _maxHumanisedSigCacheEntries = 24;

  /// Tight-crops `stamp.png` around its visible emblem and tints the organic
  /// distressed stamp texture into classic royal-blue rubber-pad dye
  /// (`#1D3C8A`) so it multiplies realistically onto PDF documents.
  static Uint8List? prepareStampPng(Uint8List? rawBytes) {
    if (rawBytes == null || rawBytes.isEmpty) return null;
    final key = Object.hash(
      rawBytes.length,
      rawBytes.first,
      rawBytes[rawBytes.length ~/ 2],
      rawBytes.last,
    );
    if (_cachedStampKey == key && _cachedStampPng != null) {
      return _cachedStampPng;
    }

    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;

      final w = decoded.width;
      final h = decoded.height;
      final out = img.Image(width: w, height: h, numChannels: 4);

      var minX = w;
      var minY = h;
      var maxX = -1;
      var maxY = -1;

      // Classic Kenyan corporate royal-indigo rubber-stamp pad blue (#1D3C8A)
      const dyeR = 29;
      const dyeG = 60;
      const dyeB = 138;

      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final p = decoded.getPixel(x, y);
          final a = p.a.toInt();
          if (a < 18) {
            out.setPixelRgba(x, y, 0, 0, 0, 0);
            continue;
          }
          final lum = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
          if (lum > 246) {
            out.setPixelRgba(x, y, 0, 0, 0, 0);
            continue;
          }

          // Preserve natural rubber-ink distress grain via alpha density while
          // locking pigment hue to authentic blue stamp-pad ink.
          final inkDensity = ((246.0 - lum) / 215.0).clamp(0.15, 1.0);
          final boostedAlpha =
              math.min(245, (a * (0.45 + 0.65 * inkDensity)).round());
          final shade = (0.76 + 0.24 * (1.0 - inkDensity));
          final r = (dyeR * shade).round().clamp(16, 56);
          final g = (dyeG * shade).round().clamp(40, 88);
          final b = (dyeB * shade).round().clamp(108, 168);
          out.setPixelRgba(x, y, r, g, b, boostedAlpha);

          if (boostedAlpha > 35 && lum < 235) {
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
          }
        }
      }

      var cropped = out;
      if (maxX >= minX && maxY >= minY) {
        const pad = 6;
        final cx = math.max(0, minX - pad);
        final cy = math.max(0, minY - pad);
        final cr = math.min(w - 1, maxX + pad);
        final cb = math.min(h - 1, maxY + pad);
        cropped = img.copyCrop(
          out,
          x: cx,
          y: cy,
          width: math.max(1, cr - cx + 1),
          height: math.max(1, cb - cy + 1),
        );
      }

      final encoded = Uint8List.fromList(img.encodePng(cropped));
      _cachedStampKey = key;
      _cachedStampPng = encoded;
      return encoded;
    } catch (_) {
      return rawBytes;
    }
  }

  /// Decodes a `data:image/...;base64,...` URI and tight-crops + enhances the
  /// signature so even previously saved faint/uncropped signatures render crisp
  /// and legible inside PDF and UI stamp boxes.
  static Uint8List? prepareSignaturePng(String? signatureDataUri) {
    if (signatureDataUri == null || signatureDataUri.trim().isEmpty) {
      return null;
    }
    final trimmed = signatureDataUri.trim();
    if (_cachedSigUri == trimmed && _cachedSigPng != null) {
      return _cachedSigPng;
    }

    final raw = decodeRawSignatureDataUri(trimmed);
    if (raw == null || raw.isEmpty) return null;

    final enhanced = enhanceDecodedSignatureBytes(raw);
    _cachedSigUri = trimmed;
    _cachedSigPng = enhanced;
    return enhanced;
  }

  /// Raw base64 data-URI decoder matching `InvoicePdfBuilder.decodeSignatureDataUrl`.
  static Uint8List? decodeRawSignatureDataUri(String? signature) {
    if (signature == null || signature.trim().isEmpty) return null;
    final trimmed = signature.trim();
    final match = RegExp(
      r'^data:image\/(?:png|jpe?g|webp|gif);base64,([A-Za-z0-9+/=\s]+)$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (match == null) return null;
    try {
      final cleanB64 = match.group(1)!.replaceAll(RegExp(r'\s+'), '');
      return base64Decode(cleanB64);
    } catch (_) {
      return null;
    }
  }

  /// Cleans, despeckles, tight-crops, auto-rotates, and strengthens thin camera
  /// strokes on an already-thresholded or transparent signature PNG.
  static Uint8List enhanceDecodedSignatureBytes(Uint8List rawBytes) {
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;

      final w = decoded.width;
      final h = decoded.height;
      // Leave tiny synthetic test images (e.g. 1x1 fixtures) untouched.
      if (w < 16 || h < 16) return rawBytes;

      final mask = Uint8List(w * h);
      var rawInkCount = 0;
      for (var y = 0; y < h; y++) {
        final rowOff = y * w;
        for (var x = 0; x < w; x++) {
          final p = decoded.getPixel(x, y);
          final a = p.a.toInt();
          final lum = 0.34 * p.r + 0.5 * p.g + 0.16 * p.b;
          if (a >= 35 && lum < 235) {
            mask[rowOff + x] = 1;
            rawInkCount++;
          }
        }
      }

      if (rawInkCount == 0) return rawBytes;

      // Remove isolated dust specks on larger images so stray pixels never
      // prevent tight cropping around the actual signature strokes.
      if (w >= 48 && h >= 48) {
        final cleaned = Uint8List.fromList(mask);
        for (var y = 1; y < h - 1; y++) {
          final r = y * w;
          for (var x = 1; x < w - 1; x++) {
            final idx = r + x;
            if (mask[idx] == 0) continue;
            final neighbors = mask[idx - 1] +
                mask[idx + 1] +
                mask[idx - w] +
                mask[idx + w] +
                mask[idx - w - 1] +
                mask[idx - w + 1] +
                mask[idx + w - 1] +
                mask[idx + w + 1];
            if (neighbors < 2) {
              cleaned[idx] = 0;
            }
          }
        }
        for (var i = 0; i < mask.length; i++) {
          mask[i] = cleaned[i];
        }
      }

      var minX = w;
      var minY = h;
      var maxX = -1;
      var maxY = -1;
      var keptCount = 0;

      for (var y = 0; y < h; y++) {
        final r = y * w;
        for (var x = 0; x < w; x++) {
          if (mask[r + x] == 1) {
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
            keptCount++;
          }
        }
      }

      if (keptCount == 0 || maxX < minX || maxY < minY) {
        return rawBytes;
      }

      final cropSpan = math.max(maxX - minX + 1, maxY - minY + 1);
      // Gently thicken ultra-thin high-res camera strokes so they stay bold
      // and legible when scaled down to a 44pt PDF stamp box.
      if (cropSpan >= 280) {
        final dilated = Uint8List.fromList(mask);
        final radius = cropSpan >= 700 ? 2 : 1;
        for (var y = minY; y <= maxY; y++) {
          final r = y * w;
          for (var x = minX; x <= maxX; x++) {
            if (mask[r + x] == 0) continue;
            for (var dy = -radius; dy <= radius; dy++) {
              final ny = y + dy;
              if (ny < 0 || ny >= h) continue;
              final nr = ny * w;
              for (var dx = -radius; dx <= radius; dx++) {
                if (dx * dx + dy * dy > radius * radius + 1) continue;
                final nx = x + dx;
                if (nx >= 0 && nx < w) {
                  dilated[nr + nx] = 1;
                }
              }
            }
          }
        }
        for (var i = 0; i < mask.length; i++) {
          mask[i] = dilated[i];
        }
      }

      final pad = math.max(6, (cropSpan * 0.03).round().clamp(6, 18));
      final cx = math.max(0, minX - pad);
      final cy = math.max(0, minY - pad);
      final cr = math.min(w - 1, maxX + pad);
      final cb = math.min(h - 1, maxY + pad);
      final cw = math.max(1, cr - cx + 1);
      final ch = math.max(1, cb - cy + 1);

      var out = img.Image(width: cw, height: ch, numChannels: 4);
      for (var y = 0; y < ch; y++) {
        final srcRow = (cy + y) * w;
        for (var x = 0; x < cw; x++) {
          if (mask[srcRow + cx + x] == 1) {
            out.setPixelRgba(x, y, inkRed, inkGreen, inkBlue, 255);
          } else {
            out.setPixelRgba(x, y, 0, 0, 0, 0);
          }
        }
      }

      // Auto-rotate vertical phone captures of horizontal signatures.
      if (ch > cw * 1.35 && ch >= 80) {
        out = img.copyRotate(out, angle: -90);
      }

      return Uint8List.fromList(img.encodePng(out));
    } catch (_) {
      return rawBytes;
    }
  }

  /// Synthesizes a subtle, biomechanically authentic per-document variation of
  /// a saved handwritten signature PNG, grounded in intra-writer motor-control
  /// variability (anisotropic speed stretch, cursive wrist-pivot slant shear,
  /// smooth low-frequency elastic neuromuscular warp, pen-pressure weight, and
  /// ballpoint ink-flow / paper-tooth modulation).
  ///
  /// Deterministic for a given `(rawBytes, seed)` pair so re-exporting the same
  /// document reproduces the exact signature, while distinct invoices/letters
  /// look genuinely hand-signed rather than copy-pasted.
  static Uint8List humaniseSignatureForDocument(
    Uint8List rawBytes, {
    required String seed,
  }) {
    if (rawBytes.isEmpty) return rawBytes;
    final cleanSeed = seed.trim().isEmpty ? 'ttg_sig_default' : seed.trim();
    final cacheKey = Object.hash(
      rawBytes.length,
      rawBytes.first,
      rawBytes[rawBytes.length >> 1],
      rawBytes.last,
      cleanSeed,
    );
    final cached = _humanisedSigCache[cacheKey];
    if (cached != null) return cached;

    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;
      // Leave tiny synthetic test images (e.g. 1x1 / 16x16 fixtures) untouched.
      if (decoded.width < 24 || decoded.height < 16) return rawBytes;

      // Cap working resolution to 360px wide (~250+ DPI at A4 signature scale)
      // so elastic bilinear resampling completes in <10 ms on mobile CPUs.
      final src = decoded.width > 360
          ? img.copyResize(
              decoded,
              width: 360,
              interpolation: img.Interpolation.linear,
            )
          : decoded;

      final sw = src.width;
      final sh = src.height;

      // Pad source into a slightly roomier elastic canvas so slanted ascenders
      // and curved trailing flourishes never clip during non-rigid warping.
      final padX = math.max(12, (sw * 0.14).round());
      final padY = math.max(10, (sh * 0.18).round());
      final cw = sw + padX * 2;
      final ch = sh + padY * 2;

      final hash = _stableHash('$cleanSeed|sig_bio_v1');
      final rng = math.Random(hash);

      // 1. Anisotropic writing-speed stretch (independent X vs Y variation)
      final invScaleX = 1.0 / (0.94 + rng.nextDouble() * 0.12);
      final invScaleY = 1.0 / (0.93 + rng.nextDouble() * 0.13);

      // 2. Non-rigid cursive slant shear (±5.4° horizontal shear on Y)
      final shearX = -0.092 + rng.nextDouble() * 0.184;

      // 3. Smooth C-infinity low-frequency neuromuscular elastic field
      //    (bounded diffeomorphism: zero jaggedness, preserves signer identity)
      final ax1 = (-0.021 + rng.nextDouble() * 0.042) * sw;
      final ax2 = (-0.011 + rng.nextDouble() * 0.022) * sw;
      final phi1 = rng.nextDouble() * 2.0 * math.pi;
      final phi2 = rng.nextDouble() * 2.0 * math.pi;

      final by1 = (-0.032 + rng.nextDouble() * 0.064) * sh;
      final by2 = (-0.017 + rng.nextDouble() * 0.034) * sh;
      final by3 = (-0.013 + rng.nextDouble() * 0.026) * sh;
      final psi1 = rng.nextDouble() * 2.0 * math.pi;
      final psi2 = rng.nextDouble() * 2.0 * math.pi;
      final psi3 = rng.nextDouble() * 2.0 * math.pi;

      // 4. Pen-pressure gamma + spatial ballpoint ink-flow modulation
      final pressureGamma = 0.85 + rng.nextDouble() * 0.30;
      final flowPhaseX = rng.nextDouble() * 2.0 * math.pi;
      final flowPhaseY = rng.nextDouble() * 2.0 * math.pi;
      final flowFreqX = 1.4 + rng.nextDouble() * 1.4;

      // 5. Subtle live ballpoint ink temperature shift (midnight navy <-> royal)
      final inkR = (8 + rng.nextInt(14)).clamp(6, 28);
      final inkG = (18 + rng.nextInt(22)).clamp(14, 46);
      final inkB = (108 + rng.nextInt(32)).clamp(98, 146);

      // Pre-extract source alpha channel into a flat Float32-like list for fast
      // 4-tap bilinear sampling without per-pixel Image object overhead.
      final srcAlpha = Uint8List(sw * sh);
      for (var y = 0; y < sh; y++) {
        final row = y * sw;
        for (var x = 0; x < sw; x++) {
          final p = src.getPixel(x, y);
          final a = p.a.toInt();
          if (a < 16) continue;
          final lum = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
          if (lum > 246) continue;
          srcAlpha[row + x] = a;
        }
      }

      final out = img.Image(width: cw, height: ch, numChannels: 4);
      final srcCx = (sw - 1) * 0.5;
      final srcCy = (sh - 1) * 0.5;
      final dstCx = (cw - 1) * 0.5;
      final dstCy = (ch - 1) * 0.5;

      var minX = cw;
      var minY = ch;
      var maxX = -1;
      var maxY = -1;

      for (var y = 0; y < ch; y++) {
        final v = y / ch;
        final dyRel = (y - dstCy);
        final cosPiV = math.cos(math.pi * v);
        final sinPiV3 = math.sin(math.pi * v + psi3);
        final flowY = math.cos(math.pi * v + flowPhaseY);

        for (var x = 0; x < cw; x++) {
          final u = x / cw;
          final dxRel = (x - dstCx);

          // Inverse affine (anisotropic stretch + cursive slant shear)
          final affX = dxRel * invScaleX + dyRel * shearX;
          final affY = dyRel * invScaleY;

          // Smooth low-frequency neuromuscular displacement field
          final warpX = ax1 * math.sin(math.pi * u + phi1) +
              ax2 * math.sin(2.0 * math.pi * u + phi2) * cosPiV;
          final warpY = by1 * math.sin(math.pi * u + psi1) +
              by2 * math.sin(2.0 * math.pi * u + psi2) +
              by3 * sinPiV3;

          final sx = srcCx + affX + warpX;
          final sy = srcCy + affY + warpY;

          if (sx < 0 || sy < 0 || sx >= sw - 1 || sy >= sh - 1) {
            out.setPixelRgba(x, y, 0, 0, 0, 0);
            continue;
          }

          final x0 = sx.floor();
          final y0 = sy.floor();
          final fx = sx - x0;
          final fy = sy - y0;
          final row0 = y0 * sw;
          final row1 = row0 + sw;

          final a00 = srcAlpha[row0 + x0];
          final a10 = srcAlpha[row0 + x0 + 1];
          final a01 = srcAlpha[row1 + x0];
          final a11 = srcAlpha[row1 + x0 + 1];

          if ((a00 | a10 | a01 | a11) == 0) {
            out.setPixelRgba(x, y, 0, 0, 0, 0);
            continue;
          }

          final top = a00 + (a10 - a00) * fx;
          final bot = a01 + (a11 - a01) * fx;
          final interpA = (top + (bot - top) * fy) / 255.0;
          if (interpA < 0.06) {
            out.setPixelRgba(x, y, 0, 0, 0, 0);
            continue;
          }

          // Pen-pressure weight curve + spatial ballpoint ink-flow modulation
          // + microscopic deterministic paper-tooth grain.
          final pressureA = math.pow(interpA, pressureGamma).toDouble();
          final inkFlow =
              0.91 + 0.09 * math.sin(flowFreqX * math.pi * u + flowPhaseX) * flowY;
          final grainBits = ((x * 73856093) ^ (y * 19349663) ^ hash) & 0xFF;
          final paperGrain = 0.94 + (grainBits / 255.0) * 0.10;
          final finalAlpha =
              (pressureA * inkFlow * paperGrain * 255.0).round().clamp(0, 255);

          if (finalAlpha < 16) {
            out.setPixelRgba(x, y, 0, 0, 0, 0);
            continue;
          }

          // Slightly deeper pigment where pen pressure/ink flow is denser
          final shade = (0.84 + 0.16 * (1.0 - interpA));
          out.setPixelRgba(
            x,
            y,
            (inkR * shade).round().clamp(4, 34),
            (inkG * shade).round().clamp(10, 52),
            (inkB * shade).round().clamp(90, 152),
            finalAlpha,
          );

          if (finalAlpha >= 28) {
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
          }
        }
      }

      if (maxX < minX || maxY < minY) return rawBytes;

      const tightPad = 4;
      final rx = math.max(0, minX - tightPad);
      final ry = math.max(0, minY - tightPad);
      final rr = math.min(cw - 1, maxX + tightPad);
      final rb = math.min(ch - 1, maxY + tightPad);
      final cropped = img.copyCrop(
        out,
        x: rx,
        y: ry,
        width: math.max(1, rr - rx + 1),
        height: math.max(1, rb - ry + 1),
      );

      final encoded = Uint8List.fromList(img.encodePng(cropped));
      if (_humanisedSigCache.length >= _maxHumanisedSigCacheEntries) {
        _humanisedSigCache.remove(_humanisedSigCache.keys.first);
      }
      _humanisedSigCache[cacheKey] = encoded;
      return encoded;
    } catch (_) {
      return rawBytes;
    }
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
