import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/core/latest_update_notes.dart';
import 'package:town_treasure_groceries/ui/features/documents/pdf_form_filler_screen.dart';

Uint8List _makeTinyPng({int width = 32, int height = 44, int r = 255, int g = 255, int b = 255}) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgba(x, y, r, g, b, 255);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('PdfFormExporter', () {
    test('builds valid flattened multi-page PDF with text, checkmarks, stamp & signature', () async {
      final pagePng = _makeTinyPng(width: 200, height: 280);
      final stampPng = _makeTinyPng(width: 40, height: 24, r: 29, g: 60, b: 138);
      final sigPng = _makeTinyPng(width: 48, height: 18, r: 10, g: 20, b: 120);

      final pdfBytes = await PdfFormExporter.buildFlattenedPdf(
        title: 'KRA eTIMS Bio Data Form',
        pages: [
          PdfFormPageImage(pngBytes: pagePng, width: 200, height: 280),
          PdfFormPageImage(pngBytes: pagePng, width: 200, height: 280),
        ],
        overlays: const [
          PdfFormOverlay(
            id: 't1',
            pageIndex: 0,
            kind: PdfOverlayKind.text,
            x: 0.2,
            y: 0.25,
            text: 'Town Treasure Limited — “P052406510R”',
            fontSizePt: 11.0,
          ),
          PdfFormOverlay(
            id: 'c1',
            pageIndex: 0,
            kind: PdfOverlayKind.checkmark,
            x: 0.15,
            y: 0.45,
            fontSizePt: 13.0,
          ),
          PdfFormOverlay(
            id: 's1',
            pageIndex: 1,
            kind: PdfOverlayKind.stamp,
            x: 0.55,
            y: 0.70,
            widthFraction: 0.28,
            text: 'OFFICIAL',
            stampDate: '03 DEC 2026',
            rotationDeg: -4.0,
          ),
          PdfFormOverlay(
            id: 'sig1',
            pageIndex: 1,
            kind: PdfOverlayKind.signature,
            x: 0.18,
            y: 0.72,
            widthFraction: 0.24,
          ),
          PdfFormOverlay(
            id: 'd1',
            pageIndex: 1,
            kind: PdfOverlayKind.dateStamp,
            x: 0.18,
            y: 0.80,
            text: '03/12/2026',
          ),
        ],
        stampPngBytes: stampPng,
        signaturePngBytes: sigPng,
      );

      expect(pdfBytes.length, greaterThan(500));
      expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
    });

    test('sanitizePdfText replaces curly quotes and strips non-Latin1 safely', () {
      final sanitized = PdfFormExporter.sanitizePdfText(
        '“Town Treasure” — Non‑VAT ✓ 🚀',
      );
      expect(sanitized, contains('"Town Treasure" - Non'));
      expect(sanitized.contains('🚀'), isFalse);
    });
  });

  group('PdfFormFillerScreen widget', () {
    testWidgets('loads PDF pages, places check/stamp/signature/date, and supports undo', (tester) async {
      final pagePng = _makeTinyPng(width: 210, height: 297);
      final stampPng = _makeTinyPng(width: 48, height: 28, r: 29, g: 60, b: 138);
      final sigPng = _makeTinyPng(width: 48, height: 20, r: 10, g: 20, b: 120);
      final fakePdfBytes = Uint8List.fromList('%PDF-1.4\n%%EOF'.codeUnits);

      await tester.pumpWidget(
        MaterialApp(
          home: PdfFormFillerScreen(
            initialPdfBytes: fakePdfBytes,
            initialTitle: 'KRA_Bio_Data_Form.pdf',
            stampBytesOverride: stampPng,
            signatureBytesOverride: sigPng,
            rasterizer: (_, _) async => [
              PdfFormPageImage(pngBytes: pagePng, width: 210, height: 297),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('KRA_Bio_Data_Form'), findsOneWidget);
      expect(find.byKey(const Key('tool_pdf_add_stamp')), findsOneWidget);

      await tester.tap(find.byKey(const Key('tool_pdf_add_check')));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 item placed'), findsOneWidget);

      await tester.tap(find.byKey(const Key('tool_pdf_add_stamp')));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 items placed'), findsOneWidget);

      await tester.tap(find.byKey(const Key('tool_pdf_add_sign')));
      await tester.pumpAndSettle();
      expect(find.textContaining('3 items placed'), findsOneWidget);

      await tester.tap(find.byKey(const Key('tool_pdf_add_date')));
      await tester.pumpAndSettle();
      expect(find.textContaining('4 items placed'), findsOneWidget);

      // Undo removes the last item
      await tester.tap(find.byKey(const Key('btn_pdf_filler_undo')));
      await tester.pumpAndSettle();
      expect(find.textContaining('3 items placed'), findsOneWidget);
    });
  });

  group('LatestUpdateNotes & KRA compliance helpers', () {
    test('LatestUpdateNotes keeps brand-native copy with zero vendor names', () {
      final combined = [
        LatestUpdateNotes.versionLabel,
        LatestUpdateNotes.headline,
        ...LatestUpdateNotes.highlights,
      ].join(' ').toLowerCase();

      expect(LatestUpdateNotes.highlights, isNotEmpty);
      expect(combined, isNot(contains('shorebird')));
      expect(combined, isNot(contains('cloudflare')));
      expect(combined, isNot(contains('supabase')));
      expect(combined, isNot(contains('gemini')));
    });

    test('KraCompanyProfile salted setup password lock verifies correctly', () {
      const base = KraCompanyProfile(sellerKraPin: 'P052406510R');
      expect(base.isSetupPasswordProtected, isFalse);

      final salt = KraCompanyProfile.generateSetupSalt();
      final hash = KraCompanyProfile.hashSetupPassword('TownSecret2026', salt);
      final locked = base.copyWith(setupLockSalt: salt, setupLockHash: hash);
      expect(locked.isSetupPasswordProtected, isTrue);
      expect(locked.verifySetupPassword('TownSecret2026'), isTrue);
      expect(locked.verifySetupPassword('wrong-pass'), isFalse);

      final unlocked = locked.copyWith(setupLockSalt: '', setupLockHash: '');
      expect(unlocked.isSetupPasswordProtected, isFalse);
    });

    test('KraTaxCalculator maps Non-VAT seller to Tax Code D and matches legal names', () {
      expect(
        KraTaxCalculator.oscuTaxCode(KraTaxRate.standard16, vatRegistered: false),
        'D',
      );
      expect(
        KraTaxCalculator.oscuTaxCode(KraTaxRate.exempt, vatRegistered: false),
        'D',
      );
      expect(
        KraTaxCalculator.matchLegalName(
          'VILLA ROSA KEMPINSKI NAIROBI LIMITED',
          'Villa Rosa Kempinski',
        ).isStrongMatch,
        isTrue,
      );
      expect(
        KraTaxCalculator.matchLegalName(
          'SAFARI PARK HOTEL & CASINO LTD',
          'Ibis Styles',
        ).isStrongMatch,
        isFalse,
      );
    });
  });
}
