import 'package:flutter/material.dart';

/// Font-independent vector icon identifiers so shared/Clerk features never rely
/// on tree-shaken `MaterialIcons-Regular.otf` glyphs missing from base APKs.
enum AppGlyphKind {
  bold,
  italic,
  underline,
  alignLeft,
  alignCenter,
  alignRight,
  alignJustify,
  numberedList,
  horizontalRule,
  textIncrease,
  textDecrease,
  textFields,
  textFormat,
  title,
  zoomIn,
  zoomOut,
  print,
  search,
  visibility,
  draw,
  copy,
  palette,
  uploadFile,
  folderOpen,
  image,
  document,
  arrowUp,
  arrowDown,
  minus,
  tune,
  wifi,
  radar,
  truck,
  eco,
  layout,
  campaign,
  markEmailRead,
  fingerprint,
  undo,
  redo,
  rotateRight,
  indentIncrease,
  indentDecrease,
  bulletedList,
  bluetooth,
  shield,
}

/// Crisp Material-style stroke vector icon painted with pure Flutter `Canvas`
/// paths (and standard text glyphs for B/I/U), immune to font tree-shaking.
class AppGlyph extends StatelessWidget {
  const AppGlyph(
    this.kind, {
    super.key,
    this.size,
    this.color,
  });

  final AppGlyphKind kind;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final resolvedSize = size ?? iconTheme.size ?? 20.0;
    final resolvedColor =
        color ?? iconTheme.color ?? Theme.of(context).colorScheme.onSurface;

    return SizedBox(
      width: resolvedSize,
      height: resolvedSize,
      child: Center(
        child: _buildGlyph(resolvedSize, resolvedColor),
      ),
    );
  }

  Widget _buildGlyph(double s, Color c) {
    switch (kind) {
      case AppGlyphKind.bold:
        return Text(
          'B',
          style: TextStyle(
            color: c,
            fontSize: s * 0.78,
            fontWeight: FontWeight.w900,
            height: 1,
          ),
        );
      case AppGlyphKind.italic:
        return Text(
          'I',
          style: TextStyle(
            color: c,
            fontSize: s * 0.78,
            fontWeight: FontWeight.w700,
            fontStyle: FontStyle.italic,
            fontFamily: 'serif',
            height: 1,
          ),
        );
      case AppGlyphKind.underline:
        return Text(
          'U',
          style: TextStyle(
            color: c,
            fontSize: s * 0.74,
            fontWeight: FontWeight.w700,
            decoration: TextDecoration.underline,
            decorationColor: c,
            decorationThickness: 2,
            height: 1,
          ),
        );
      case AppGlyphKind.textFormat:
        return Text(
          'A',
          style: TextStyle(
            color: c,
            fontSize: s * 0.74,
            fontWeight: FontWeight.w800,
            decoration: TextDecoration.underline,
            decorationColor: c,
            decorationThickness: 2,
            height: 1,
          ),
        );
      case AppGlyphKind.title:
      case AppGlyphKind.textFields:
        return Text(
          'T',
          style: TextStyle(
            color: c,
            fontSize: s * 0.80,
            fontWeight: FontWeight.w800,
            height: 1,
          ),
        );
      case AppGlyphKind.textIncrease:
        return Text(
          'A+',
          style: TextStyle(
            color: c,
            fontSize: s * 0.62,
            fontWeight: FontWeight.w800,
            height: 1,
          ),
        );
      case AppGlyphKind.textDecrease:
        return Text(
          'A-',
          style: TextStyle(
            color: c,
            fontSize: s * 0.62,
            fontWeight: FontWeight.w800,
            height: 1,
          ),
        );
      case AppGlyphKind.numberedList:
        return Text(
          '1.',
          style: TextStyle(
            color: c,
            fontSize: s * 0.66,
            fontWeight: FontWeight.w800,
            height: 1,
          ),
        );
      default:
        return CustomPaint(
          size: Size.square(s),
          painter: _GlyphPainter(kind: kind, color: c),
        );
    }
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter({required this.kind, required this.color});

  final AppGlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.085).clamp(1.3, 2.4)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (kind) {
      case AppGlyphKind.alignLeft:
        _lines(canvas, p, s, const [
          (0.16, 0.84, 0.24),
          (0.16, 0.62, 0.42),
          (0.16, 0.84, 0.60),
          (0.16, 0.54, 0.78),
        ]);
      case AppGlyphKind.alignCenter:
        _lines(canvas, p, s, const [
          (0.16, 0.84, 0.24),
          (0.27, 0.73, 0.42),
          (0.16, 0.84, 0.60),
          (0.30, 0.70, 0.78),
        ]);
      case AppGlyphKind.alignRight:
        _lines(canvas, p, s, const [
          (0.16, 0.84, 0.24),
          (0.38, 0.84, 0.42),
          (0.16, 0.84, 0.60),
          (0.46, 0.84, 0.78),
        ]);
      case AppGlyphKind.alignJustify:
        _lines(canvas, p, s, const [
          (0.16, 0.84, 0.24),
          (0.16, 0.84, 0.42),
          (0.16, 0.84, 0.60),
          (0.16, 0.84, 0.78),
        ]);
      case AppGlyphKind.horizontalRule:
        canvas.drawLine(Offset(s * 0.16, s * 0.5), Offset(s * 0.84, s * 0.5), p);
      case AppGlyphKind.minus:
        canvas.drawLine(Offset(s * 0.22, s * 0.5), Offset(s * 0.78, s * 0.5), p);
      case AppGlyphKind.search:
      case AppGlyphKind.zoomIn:
      case AppGlyphKind.zoomOut:
        final c = Offset(s * 0.43, s * 0.43);
        final r = s * 0.25;
        canvas.drawCircle(c, r, p);
        canvas.drawLine(
          Offset(s * 0.61, s * 0.61),
          Offset(s * 0.82, s * 0.82),
          p,
        );
        if (kind == AppGlyphKind.zoomIn || kind == AppGlyphKind.zoomOut) {
          canvas.drawLine(
            Offset(c.dx - r * 0.45, c.dy),
            Offset(c.dx + r * 0.45, c.dy),
            p,
          );
          if (kind == AppGlyphKind.zoomIn) {
            canvas.drawLine(
              Offset(c.dx, c.dy - r * 0.45),
              Offset(c.dx, c.dy + r * 0.45),
              p,
            );
          }
        }
      case AppGlyphKind.arrowUp:
        final path = Path()
          ..moveTo(s * 0.25, s * 0.62)
          ..lineTo(s * 0.50, s * 0.36)
          ..lineTo(s * 0.75, s * 0.62);
        canvas.drawPath(path, p);
      case AppGlyphKind.arrowDown:
        final path = Path()
          ..moveTo(s * 0.25, s * 0.38)
          ..lineTo(s * 0.50, s * 0.64)
          ..lineTo(s * 0.75, s * 0.38);
        canvas.drawPath(path, p);
      case AppGlyphKind.print:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.16, s * 0.36, s * 0.84, s * 0.70),
            Radius.circular(s * 0.08),
          ),
          p,
        );
        canvas.drawRect(Rect.fromLTRB(s * 0.28, s * 0.18, s * 0.72, s * 0.36), p);
        canvas.drawRect(Rect.fromLTRB(s * 0.28, s * 0.58, s * 0.72, s * 0.82), p);
      case AppGlyphKind.visibility:
        final eye = Path()
          ..moveTo(s * 0.12, s * 0.5)
          ..quadraticBezierTo(s * 0.5, s * 0.18, s * 0.88, s * 0.5)
          ..quadraticBezierTo(s * 0.5, s * 0.82, s * 0.12, s * 0.5);
        canvas.drawPath(eye, p);
        canvas.drawCircle(Offset(s * 0.5, s * 0.5), s * 0.12, p);
      case AppGlyphKind.draw:
        final pen = Path()
          ..moveTo(s * 0.20, s * 0.80)
          ..lineTo(s * 0.28, s * 0.58)
          ..lineTo(s * 0.70, s * 0.16)
          ..lineTo(s * 0.84, s * 0.30)
          ..lineTo(s * 0.42, s * 0.72)
          ..close();
        canvas.drawPath(pen, p);
        canvas.drawLine(Offset(s * 0.18, s * 0.86), Offset(s * 0.82, s * 0.86), p);
      case AppGlyphKind.copy:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.32, s * 0.28, s * 0.82, s * 0.84),
            Radius.circular(s * 0.07),
          ),
          p,
        );
        final back = Path()
          ..moveTo(s * 0.64, s * 0.20)
          ..lineTo(s * 0.22, s * 0.20)
          ..lineTo(s * 0.22, s * 0.70);
        canvas.drawPath(back, p);
      case AppGlyphKind.palette:
        canvas.drawCircle(Offset(s * 0.5, s * 0.5), s * 0.34, p);
        canvas.drawCircle(Offset(s * 0.38, s * 0.38), s * 0.04, p);
        canvas.drawCircle(Offset(s * 0.60, s * 0.36), s * 0.04, p);
        canvas.drawCircle(Offset(s * 0.64, s * 0.56), s * 0.04, p);
      case AppGlyphKind.uploadFile:
      case AppGlyphKind.document:
        final doc = Path()
          ..moveTo(s * 0.24, s * 0.16)
          ..lineTo(s * 0.60, s * 0.16)
          ..lineTo(s * 0.76, s * 0.32)
          ..lineTo(s * 0.76, s * 0.84)
          ..lineTo(s * 0.24, s * 0.84)
          ..close();
        canvas.drawPath(doc, p);
        if (kind == AppGlyphKind.uploadFile) {
          canvas.drawLine(Offset(s * 0.50, s * 0.70), Offset(s * 0.50, s * 0.44), p);
          canvas.drawLine(Offset(s * 0.38, s * 0.55), Offset(s * 0.50, s * 0.43), p);
          canvas.drawLine(Offset(s * 0.62, s * 0.55), Offset(s * 0.50, s * 0.43), p);
        } else {
          canvas.drawLine(Offset(s * 0.36, s * 0.52), Offset(s * 0.64, s * 0.52), p);
          canvas.drawLine(Offset(s * 0.36, s * 0.66), Offset(s * 0.64, s * 0.66), p);
        }
      case AppGlyphKind.folderOpen:
        final folder = Path()
          ..moveTo(s * 0.16, s * 0.28)
          ..lineTo(s * 0.42, s * 0.28)
          ..lineTo(s * 0.50, s * 0.38)
          ..lineTo(s * 0.84, s * 0.38)
          ..lineTo(s * 0.84, s * 0.78)
          ..lineTo(s * 0.16, s * 0.78)
          ..close();
        canvas.drawPath(folder, p);
      case AppGlyphKind.image:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.16, s * 0.20, s * 0.84, s * 0.80),
            Radius.circular(s * 0.08),
          ),
          p,
        );
        canvas.drawCircle(Offset(s * 0.34, s * 0.38), s * 0.06, p);
        final mt = Path()
          ..moveTo(s * 0.22, s * 0.72)
          ..lineTo(s * 0.44, s * 0.48)
          ..lineTo(s * 0.58, s * 0.62)
          ..lineTo(s * 0.68, s * 0.52)
          ..lineTo(s * 0.80, s * 0.72);
        canvas.drawPath(mt, p);
      case AppGlyphKind.tune:
        _lines(canvas, p, s, const [
          (0.18, 0.82, 0.32),
          (0.18, 0.82, 0.68),
        ]);
        canvas.drawCircle(Offset(s * 0.38, s * 0.32), s * 0.08, p);
        canvas.drawCircle(Offset(s * 0.64, s * 0.68), s * 0.08, p);
      case AppGlyphKind.wifi:
      case AppGlyphKind.radar:
        canvas.drawCircle(Offset(s * 0.50, s * 0.72), s * 0.05, p);
        canvas.drawArc(
          Rect.fromCircle(center: Offset(s * 0.50, s * 0.72), radius: s * 0.24),
          -2.4,
          1.66,
          false,
          p,
        );
        canvas.drawArc(
          Rect.fromCircle(center: Offset(s * 0.50, s * 0.72), radius: s * 0.44),
          -2.4,
          1.66,
          false,
          p,
        );
      case AppGlyphKind.truck:
        canvas.drawRect(Rect.fromLTRB(s * 0.14, s * 0.28, s * 0.60, s * 0.66), p);
        final cab = Path()
          ..moveTo(s * 0.60, s * 0.40)
          ..lineTo(s * 0.78, s * 0.40)
          ..lineTo(s * 0.86, s * 0.52)
          ..lineTo(s * 0.86, s * 0.66)
          ..lineTo(s * 0.60, s * 0.66);
        canvas.drawPath(cab, p);
        canvas.drawCircle(Offset(s * 0.30, s * 0.74), s * 0.08, p);
        canvas.drawCircle(Offset(s * 0.74, s * 0.74), s * 0.08, p);
      case AppGlyphKind.eco:
        final leaf = Path()
          ..moveTo(s * 0.22, s * 0.78)
          ..quadraticBezierTo(s * 0.20, s * 0.22, s * 0.78, s * 0.20)
          ..quadraticBezierTo(s * 0.78, s * 0.76, s * 0.22, s * 0.78);
        canvas.drawPath(leaf, p);
        canvas.drawLine(Offset(s * 0.22, s * 0.78), Offset(s * 0.58, s * 0.42), p);
      case AppGlyphKind.layout:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.18, s * 0.18, s * 0.82, s * 0.82),
            Radius.circular(s * 0.08),
          ),
          p,
        );
        canvas.drawLine(Offset(s * 0.18, s * 0.42), Offset(s * 0.82, s * 0.42), p);
        canvas.drawLine(Offset(s * 0.48, s * 0.42), Offset(s * 0.48, s * 0.82), p);
      case AppGlyphKind.campaign:
        final horn = Path()
          ..moveTo(s * 0.20, s * 0.42)
          ..lineTo(s * 0.44, s * 0.42)
          ..lineTo(s * 0.76, s * 0.22)
          ..lineTo(s * 0.76, s * 0.76)
          ..lineTo(s * 0.44, s * 0.56)
          ..lineTo(s * 0.20, s * 0.56)
          ..close();
        canvas.drawPath(horn, p);
      case AppGlyphKind.markEmailRead:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(s * 0.16, s * 0.26, s * 0.84, s * 0.74),
            Radius.circular(s * 0.08),
          ),
          p,
        );
        final flap = Path()
          ..moveTo(s * 0.18, s * 0.30)
          ..lineTo(s * 0.50, s * 0.54)
          ..lineTo(s * 0.82, s * 0.30);
        canvas.drawPath(flap, p);
      case AppGlyphKind.fingerprint:
        final center = Offset(s * 0.5, s * 0.54);
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: s * 0.34),
          -2.75,
          2.36,
          false,
          p,
        );
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: s * 0.22),
          -2.9,
          2.9,
          false,
          p,
        );
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: s * 0.10),
          -2.8,
          2.4,
          false,
          p,
        );
        canvas.drawLine(
          Offset(s * 0.5, s * 0.54),
          Offset(s * 0.5, s * 0.80),
          p,
        );
      case AppGlyphKind.undo:
      case AppGlyphKind.redo:
        final isUndo = kind == AppGlyphKind.undo;
        final arc = Rect.fromCircle(
          center: Offset(s * 0.5, s * 0.60),
          radius: s * 0.28,
        );
        canvas.drawArc(arc, isUndo ? -2.35 : -0.79, isUndo ? 2.4 : -2.4, false, p);
        final hx = isUndo ? s * 0.24 : s * 0.76;
        final hy = s * 0.42;
        final head = Path()
          ..moveTo(hx, hy - s * 0.16)
          ..lineTo(hx, hy)
          ..lineTo(hx + (isUndo ? s * 0.16 : -s * 0.16), hy);
        canvas.drawPath(head, p);
      case AppGlyphKind.rotateRight:
        canvas.drawArc(
          Rect.fromCircle(center: Offset(s * 0.5, s * 0.52), radius: s * 0.28),
          -1.8,
          4.4,
          false,
          p,
        );
        final rHead = Path()
          ..moveTo(s * 0.62, s * 0.20)
          ..lineTo(s * 0.78, s * 0.30)
          ..lineTo(s * 0.60, s * 0.38);
        canvas.drawPath(rHead, p);
      case AppGlyphKind.indentIncrease:
      case AppGlyphKind.indentDecrease:
        _lines(canvas, p, s, const [
          (0.16, 0.84, 0.22),
          (0.42, 0.84, 0.41),
          (0.42, 0.84, 0.60),
          (0.16, 0.84, 0.78),
        ]);
        final dir = kind == AppGlyphKind.indentIncrease ? 1.0 : -1.0;
        final ax = kind == AppGlyphKind.indentIncrease ? s * 0.18 : s * 0.32;
        final arrow = Path()
          ..moveTo(ax, s * 0.41)
          ..lineTo(ax + dir * s * 0.14, s * 0.50)
          ..lineTo(ax, s * 0.59);
        canvas.drawPath(arrow, p);
      case AppGlyphKind.bulletedList:
        for (final y in const [0.28, 0.50, 0.72]) {
          canvas.drawCircle(Offset(s * 0.22, s * y), s * 0.04, p);
          canvas.drawLine(Offset(s * 0.36, s * y), Offset(s * 0.84, s * y), p);
        }
      case AppGlyphKind.bluetooth:
        final bt = Path()
          ..moveTo(s * 0.32, s * 0.34)
          ..lineTo(s * 0.68, s * 0.66)
          ..lineTo(s * 0.50, s * 0.84)
          ..lineTo(s * 0.50, s * 0.16)
          ..lineTo(s * 0.68, s * 0.34)
          ..lineTo(s * 0.32, s * 0.66);
        canvas.drawPath(bt, p);
      case AppGlyphKind.shield:
        final sh = Path()
          ..moveTo(s * 0.50, s * 0.14)
          ..lineTo(s * 0.82, s * 0.28)
          ..lineTo(s * 0.82, s * 0.54)
          ..quadraticBezierTo(s * 0.82, s * 0.76, s * 0.50, s * 0.86)
          ..quadraticBezierTo(s * 0.18, s * 0.76, s * 0.18, s * 0.54)
          ..lineTo(s * 0.18, s * 0.28)
          ..close();
        canvas.drawPath(sh, p);
      default:
        break;
    }
  }

  void _lines(
    Canvas canvas,
    Paint p,
    double s,
    List<(double x1, double x2, double y)> rows,
  ) {
    for (final r in rows) {
      canvas.drawLine(
        Offset(s * r.$1, s * r.$3),
        Offset(s * r.$2, s * r.$3),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GlyphPainter old) =>
      old.kind != kind || old.color != color;
}
