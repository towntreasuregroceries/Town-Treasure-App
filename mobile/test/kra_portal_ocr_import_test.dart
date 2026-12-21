import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:town_treasure_groceries/data/repositories/vault_repository.dart';
import 'package:town_treasure_groceries/data/services/crypto_service.dart';
import 'package:town_treasure_groceries/data/services/kra_oscu_service.dart';
import 'package:town_treasure_groceries/data/services/local_storage_service.dart';
import 'package:town_treasure_groceries/data/services/ocr_consensus_service.dart';
import 'package:town_treasure_groceries/domain/models/models.dart';
import 'package:town_treasure_groceries/ui/core/latest_update_notes.dart';
import 'package:town_treasure_groceries/ui/core/theme/app_theme.dart';
import 'package:town_treasure_groceries/ui/features/kra/kra_tax_center_screen.dart';

import 'test_fakes.dart';

class _InMemoryStorage extends LocalStorageService {
  _InMemoryStorage() : super(secureStore: InMemorySecureKeyStore());
  final Map<String, String> _kv = {};
  @override
  Future<void> init() async {}
  @override
  Future<String?> getRaw(String key) async => _kv[key];
  @override
  Future<void> setRaw(String key, String value) async => _kv[key] = value;
  @override
  Future<void> deleteKey(String key) async => _kv.remove(key);
  @override
  Future<void> close() async {}
}

class _FakeTextRecognizer implements OcrTextRecognizerGateway {
  _FakeTextRecognizer(this.text);
  final String text;
  @override
  Future<String> recognizeTextFromFile(String filePath) async => text;
  @override
  Future<void> close() async {}
}

class _FakeImagePicker implements ImagePickerGateway {
  @override
  Future<XFile?> pickCameraImage({int imageQuality = 85}) async => null;
  @override
  Future<List<XFile>> pickGalleryImages({
    int imageQuality = 85,
  }) async =>
      [
        XFile.fromData(
          Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
          path: 'fake_kra_screenshot.jpg',
          name: 'fake_kra_screenshot.jpg',
        ),
      ];
}

class _FakePdfPicker implements PdfPagePickerGateway {
  @override
  Future<List<({String? filePath, Uint8List bytes})>> pickPdfRenderedPages() async => [
        (
          filePath: 'fake_kra_pdf_p1.jpg',
          bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
        ),
      ];
}

void main() {
  group('KRA eTIMS Portal QR URL & Hyphen Normalization', () {
    test('buildEtimsQrUrl strips hyphens and uses indexEtimsReceiptData for portal receipts', () {
      final url = KraTaxCalculator.buildEtimsQrUrl(
        sellerKraPin: 'P052406510R',
        branchId: '00',
        receiptSignature: 'IUAO-376W-IOYS-Z7CB',
        sandbox: false,
        portalReceipt: true,
      );
      expect(
        url,
        'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376WIOYSZ7CB',
      );
      expect(KraTaxCalculator.isPortalScuNumber('KRACU0200140788/570'), isTrue);
      expect(
        KraTaxCalculator.formatReceiptSignatureForDisplay('iuao376wioysz7cb'),
        'IUAO-376W-IOYS-Z7CB',
      );
    });

    test('verifyEtimsQrUrl detects wrong endpoint/sandbox/hyphens and suggests working Live URL', () async {
      final client = MockClient((req) async {
        final u = req.url.toString();
        if (u ==
            'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376WIOYSZ7CB') {
          return http.Response(
            '<html><body>eTiMS Town Treasure Limited PIN : P052406510R Invoice Number : KRACU0200140788/570 SCU INFORMATION Receipt Signature : IUAO-376W-IOYS-Z7CB</body></html>',
            200,
          );
        }
        return http.Response(
          '<html><body>The invoice could not be verified at this time. Please try again later, or contact the supplier to confirm whether the invoice has been successfully transmitted to KRA.</body></html>',
          200,
        );
      });

      final oscu = KraOscuService(
        supabase: FakeSupabaseGateway(),
        httpClient: client,
      );

      final broken = await oscu.verifyEtimsQrUrl(
        'https://etims-sbx.kra.go.ke/common/link/etims/receipt/indexEtimsInvoiceData?Data=P052406510R00IUAO-376W-IOYS-Z7CB',
      );
      expect(broken.verified, isFalse);
      expect(
        broken.suggestedFixedUrl,
        'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376WIOYSZ7CB',
      );

      final live = await oscu.verifyEtimsQrUrl(broken.suggestedFixedUrl!);
      expect(live.verified, isTrue);
      expect(live.message, contains('Verified live'));

      // Also verifies OCR look-alike `1` vs `I` auto-correction (`1OYS` -> `IOYS`)
      final typoOcr = await oscu.verifyEtimsQrUrl(
        'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376W1OYSZ7CB',
      );
      expect(typoOcr.verified, isFalse);
      expect(typoOcr.suggestedFixedSignature, 'IUAO-376W-IOYS-Z7CB');
      expect(
        typoOcr.suggestedFixedUrl,
        'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376WIOYSZ7CB',
      );
    });
  });

  group('KRA eTIMS Portal Screenshot & PDF OCR Parser', () {
    test('extracts wrapped SCU fields from real mobile KRA portal screenshot text', () {
      const mobileScreenshotText = '''
TOTAL 4500
TOTAL TAXABLE D-0 4500
TOTAL TAX D 0
TOTAL TAX 0
SCU INFORMATION
Date 16/12/2026
Invoice Number KRACU0200140788/570
Internal Data S5HV-547Z-DFLI-H3ZW-EQGJ-3
VMT-6Q
Receipt Signature IUAO-376W-IOYS-Z7CB
''';

      final parsed = OcrConsensusService.parseRawTextToKraeTimsReceipt(
        mobileScreenshotText,
        knownSellerPin: 'P052406510R',
      );
      expect(parsed.cuInvoiceNumber, 'KRACU0200140788/570');
      expect(parsed.scuId, 'KRACU0200140788');
      expect(parsed.receiptSignature, 'IUAO-376W-IOYS-Z7CB');
      expect(parsed.internalData, 'S5HV-547Z-DFLI-H3ZW-EQGJ-3VMT-6Q');
      expect(parsed.sdcDateTime, '16/12/2026');
      expect(parsed.sellerPin, 'P052406510R');
      expect(parsed.totalAmount, 4500);
    });

    test('extracts complete metadata from downloaded KRA eTIMS PDF text', () {
      const pdfText = '''
INVOICE NO: KRACU0200140788/570
Date : 16/12/2026 12:26:18
NonVAT Invoice
INVOICE TO
PIN: P052362260X
NAME: Thrive crafter
INVOICE FROM
PIN: P052406510R
NAME: Town Treasure Limited
Totals KSh 4,500.00 KSh 0.00 KSh 4,500.00
SCU INFORMATION
Date : 16/12/2026 12:26:18
SCU ID : KRACU0200140788
CU INVOICE NO. :
KRACU0200140788/570
Internal Data : S5HV-547Z-DFLI-H3ZW-EQGJ-3VMT-6Q
Receipt Signature : IUAO-376W-IOYS-Z7CB
''';

      final parsed = OcrConsensusService.parseRawTextToKraeTimsReceipt(pdfText);
      expect(parsed.cuInvoiceNumber, 'KRACU0200140788/570');
      expect(parsed.scuId, 'KRACU0200140788');
      expect(parsed.receiptSignature, 'IUAO-376W-IOYS-Z7CB');
      expect(parsed.internalData, 'S5HV-547Z-DFLI-H3ZW-EQGJ-3VMT-6Q');
      expect(parsed.sdcDateTime, '16/12/2026 12:26:18');
      expect(parsed.sellerPin, 'P052406510R');
      expect(parsed.buyerPin, 'P052362260X');
      expect(parsed.buyerName, 'Thrive crafter');
      expect(parsed.totalAmount, 4500);
    });

    testWidgets(
      'KraTaxCenterScreen imports KRA portal screenshot via OCR, auto-fills live QR, saves buyer PIN, and verifies live on KRA',
      (tester) async {
        final storage = _InMemoryStorage();
        final vault = VaultRepository(
          cryptoService: CryptoService(),
          localStorage: storage,
          supabase: FakeSupabaseGateway(),
          syncDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(vault.dispose);

        await vault.saveKraProfile(
          const KraCompanyProfile(
            sellerKraPin: 'P052406510R',
            etimsBranchId: '00',
            vatRegistered: false,
            oscuSandbox: true,
          ),
        );
        await vault.setRestaurants(
          const [Restaurant(id: 'r1', name: 'Thrive crafter')],
          sync: false,
        );
        final todayStr = DateTime.now().toIso8601String().substring(0, 10);
        await vault.setInvoices([
          Invoice(
            id: 'inv-1',
            number: 'TTG-8F2R',
            restaurantId: 'r1',
            restaurantName: 'Thrive crafter',
            date: todayStr,
            items: const [
              InvoiceLineItem(
                desc: 'strawberry',
                qty: 5,
                unit: 'kgs',
                buyPrice: 150,
                sellPrice: 250,
                total: 1250,
              ),
            ],
            totalSell: 4500,
            totalBuy: 2500,
            profit: 2000,
          ),
        ], sync: false);

        final ocr = OcrConsensusService(
          textRecognizer: _FakeTextRecognizer('''
INVOICE TO
PIN: P052362260X
NAME: Thrive crafter
Totals KSh 4,500.00 KSh 0.00 KSh 4,500.00
SCU INFORMATION
Date : 16/12/2026 12:26:18
Invoice Number KRACU0200140788/570
Internal Data S5HV-547Z-DFLI-H3ZW-EQGJ-3VMT-6Q
Receipt Signature IUAO-376W-IOYS-Z7CB
'''),
          imagePicker: _FakeImagePicker(),
          pdfPicker: _FakePdfPicker(),
        );
        addTearDown(ocr.dispose);

        final httpClient = MockClient((req) async {
          if (req.url.toString().contains('indexEtimsReceiptData') &&
              req.url.queryParameters['Data'] == 'P052406510R00IUAO376WIOYSZ7CB') {
            return http.Response(
              '<html><body>eTiMS Town Treasure Limited Invoice Number : KRACU0200140788/570 SCU INFORMATION</body></html>',
              200,
            );
          }
          return http.Response(
            '<html><body>The invoice could not be verified at this time.</body></html>',
            200,
          );
        });
        final oscu = KraOscuService(
          supabase: FakeSupabaseGateway(),
          httpClient: httpClient,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<VaultRepository>.value(
            value: vault,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: FilledButton(
                      onPressed: () => KraTaxCenterScreen.showInvoiceEtimsSheet(
                        ctx,
                        vault: vault,
                        invoice: vault.invoices.first,
                        oscuService: oscu,
                        ocrService: ocr,
                      ),
                      child: const Text('Open eTIMS'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open eTIMS'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('btn_import_kra_screenshot')),
        );
        await tester.tap(find.byKey(const Key('btn_import_kra_screenshot')));
        await tester.pumpAndSettle();

        final cuField = tester.widget<TextField>(
          find.byKey(const Key('field_etims_cu_number')),
        );
        final sigField = tester.widget<TextField>(
          find.byKey(const Key('field_etims_rcpt_sign')),
        );
        final qrField = tester.widget<TextField>(
          find.byKey(const Key('field_etims_qr_url')),
        );
        expect(cuField.controller!.text, 'KRACU0200140788/570');
        expect(sigField.controller!.text, 'IUAO-376W-IOYS-Z7CB');
        expect(
          qrField.controller!.text,
          'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376WIOYSZ7CB',
        );

        // Apply suggested Client KRA PIN from screenshot
        await tester.ensureVisible(
          find.byKey(const Key('btn_apply_extracted_buyer_pin')),
        );
        await tester.tap(
          find.byKey(const Key('btn_apply_extracted_buyer_pin')),
        );
        await tester.pumpAndSettle();
        expect(vault.restaurants.first.kraPin, 'P052362260X');

        // Verify QR link live on KRA
        await tester.ensureVisible(
          find.byKey(const Key('btn_verify_etims_qr')),
        );
        await tester.tap(find.byKey(const Key('btn_verify_etims_qr')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Verified live on KRA'), findsOneWidget);

        // Save to invoice
        await tester.ensureVisible(
          find.byKey(const Key('btn_save_invoice_tax')),
        );
        await tester.tap(find.byKey(const Key('btn_save_invoice_tax')));
        await tester.pumpAndSettle();

        expect(vault.invoices.first.cuInvoiceNumber, 'KRACU0200140788/570');
        expect(
          vault.invoices.first.etimsQrData,
          'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376WIOYSZ7CB',
        );
        expect(
          vault.invoices.first.etimsIntrData,
          'S5HV-547Z-DFLI-H3ZW-EQGJ-3VMT-6Q',
        );
      },
    );

    testWidgets(
      'Screenshot OCR auto-corrects look-alike signature 1OYS to IOYS via live KRA check',
      (tester) async {
        final storage = _InMemoryStorage();
        final vault = VaultRepository(
          cryptoService: CryptoService(),
          localStorage: storage,
          supabase: FakeSupabaseGateway(),
          syncDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(vault.dispose);

        await vault.saveKraProfile(
          const KraCompanyProfile(
            sellerKraPin: 'P052406510R',
            etimsBranchId: '00',
            vatRegistered: false,
            oscuSandbox: true,
          ),
        );
        await vault.setRestaurants(
          const [Restaurant(id: 'r1', name: 'Thrive crafter')],
          sync: false,
        );
        await vault.setInvoices([
          Invoice(
            id: 'inv-1',
            number: 'TTG-8F2R',
            restaurantId: 'r1',
            restaurantName: 'Thrive crafter',
            date: DateTime.now().toIso8601String().substring(0, 10),
            totalSell: 4500,
          ),
        ], sync: false);

        final ocr = OcrConsensusService(
          textRecognizer: _FakeTextRecognizer('''
SCU INFORMATION
Date 16/12/2026
Invoice Number KRACU0200140788/570
Internal Data S5HV-547Z-DFLI-H3ZW-EQGJ-3VMT-6Q
Receipt Signature IUAO-376W-1OYS-Z7CB
'''),
          imagePicker: _FakeImagePicker(),
          pdfPicker: _FakePdfPicker(),
        );
        addTearDown(ocr.dispose);

        final httpClient = MockClient((req) async {
          if (req.url.toString().contains('indexEtimsReceiptData') &&
              req.url.queryParameters['Data'] == 'P052406510R00IUAO376WIOYSZ7CB') {
            return http.Response(
              '<html><body>eTiMS Town Treasure Limited Invoice Number : KRACU0200140788/570 SCU INFORMATION</body></html>',
              200,
            );
          }
          return http.Response(
            '<html><body>The invoice could not be verified at this time.</body></html>',
            200,
          );
        });
        final oscu = KraOscuService(
          supabase: FakeSupabaseGateway(),
          httpClient: httpClient,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<VaultRepository>.value(
            value: vault,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => FilledButton(
                    onPressed: () => KraTaxCenterScreen.showInvoiceEtimsSheet(
                      ctx,
                      vault: vault,
                      invoice: vault.invoices.first,
                      oscuService: oscu,
                      ocrService: ocr,
                    ),
                    child: const Text('Open eTIMS'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open eTIMS'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('btn_import_kra_screenshot')),
        );
        await tester.tap(find.byKey(const Key('btn_import_kra_screenshot')));
        await tester.pumpAndSettle();

        final sigField = tester.widget<TextField>(
          find.byKey(const Key('field_etims_rcpt_sign')),
        );
        final qrField = tester.widget<TextField>(
          find.byKey(const Key('field_etims_qr_url')),
        );
        expect(sigField.controller!.text, 'IUAO-376W-IOYS-Z7CB');
        expect(
          qrField.controller!.text,
          'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376WIOYSZ7CB',
        );
        expect(
          find.textContaining('auto-corrected OCR look-alike to IUAO-376W-IOYS-Z7CB'),
          findsOneWidget,
        );
      },
    );

    test('Gemini Vision is primary for KRA eTIMS OCR and overrides ML Kit misreads', () async {
      var geminiCalled = false;
      final client = MockClient((req) async {
        if (req.url.host == 'generativelanguage.googleapis.com') {
          geminiCalled = true;
          return http.Response(
            '{"candidates":[{"content":{"parts":[{"text":"{\\"cuInvoiceNumber\\":\\"KRACU0200140788/570\\",\\"scuId\\":\\"KRACU0200140788\\",\\"receiptSignature\\":\\"IUAO-376W-IOYS-Z7CB\\",\\"internalData\\":\\"S5HV-547Z-DFLI-H3ZW-EQGJ-3VMT-6Q\\",\\"sdcDateTime\\":\\"16/12/2026 12:26:18\\",\\"sellerPin\\":\\"P052406510R\\",\\"buyerPin\\":\\"\\",\\"buyerName\\":\\"Thrive crafter\\",\\"totalAmount\\":4500}"}]}}]}',
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final ocr = OcrConsensusService(
        httpClient: client,
        geminiApiKey: 'test-key',
        textRecognizer: _FakeTextRecognizer('''
Invoice Number KRACU0200140788/570
Receipt Signature IUAO-376W-1OYS-Z7CB
'''),
      );
      addTearDown(ocr.dispose);

      final result = await ocr.extractKraeTimsReceipt([
        OcrImagePage(
          dataUrl: 'data:image/jpeg;base64,/9j/4AAQ',
          bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
          filePath: 'fake_kra.jpg',
        ),
      ]);

      expect(geminiCalled, isTrue);
      expect(result.enginesUsed.first, 'Gemini Vision');
      expect(result.receiptSignature, 'IUAO-376W-IOYS-Z7CB');
      expect(result.cuInvoiceNumber, 'KRACU0200140788/570');
    });

    test('verifyEtimsQrUrl auto-corrects 2-char look-alike 10YS to IOYS', () async {
      final client = MockClient((req) async {
        if (req.url.queryParameters['Data'] == 'P052406510R00IUAO376WIOYSZ7CB') {
          return http.Response(
            '<html><body>eTiMS Town Treasure Limited Invoice Number : KRACU0200140788/570 SCU INFORMATION</body></html>',
            200,
          );
        }
        return http.Response(
          '<html><body>The invoice could not be verified at this time.</body></html>',
          200,
        );
      });

      final oscu = KraOscuService(
        supabase: FakeSupabaseGateway(),
        httpClient: client,
      );
      final res = await oscu.verifyEtimsQrUrl(
        'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376W10YSZ7CB',
      );
      expect(res.verified, isFalse);
      expect(res.suggestedFixedSignature, 'IUAO-376W-IOYS-Z7CB');
      expect(
        res.suggestedFixedUrl,
        'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00IUAO376WIOYSZ7CB',
      );
    });

    test('verifyEtimsQrUrl auto-corrects 7/T look-alike STFE to S7FE', () async {
      final client = MockClient((req) async {
        if (req.url.queryParameters['Data'] == 'P052406510R00S7FESBE7RLKTOCOC') {
          return http.Response(
            '<html><body>eTiMS Town Treasure Limited Invoice Number : KRACU0200140788/569 SCU INFORMATION</body></html>',
            200,
          );
        }
        return http.Response(
          '<html><body>The invoice could not be verified at this time.</body></html>',
          200,
        );
      });

      final oscu = KraOscuService(
        supabase: FakeSupabaseGateway(),
        httpClient: client,
      );
      final res = await oscu.verifyEtimsQrUrl(
        'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00STFESBE7RLKTOCOC',
      );
      expect(res.verified, isFalse);
      expect(res.suggestedFixedSignature, 'S7FE-SBE7-RLKT-OCOC');
    });

    test('parseKraeTimsQrUrlPayload extracts exact PIN and Receipt Signature from QR URL', () {
      final parsed = OcrConsensusService.parseKraeTimsQrUrlPayload(
        'https://etims.kra.go.ke/common/link/etims/receipt/indexEtimsReceiptData?Data=P052406510R00S7FESBE7RLKTOCOC',
      );
      expect(parsed, isNotNull);
      expect(parsed!.sellerPin, 'P052406510R');
      expect(parsed.receiptSignature, 'S7FE-SBE7-RLKT-OCOC');
    });

    test('LatestUpdateNotes reflects Update #23 without internal vendor strings', () {
      expect(LatestUpdateNotes.updateId, '1.2.19-u23');
      expect(LatestUpdateNotes.highlights.length, 4);
      final combined = [
        LatestUpdateNotes.versionLabel,
        LatestUpdateNotes.headline,
        ...LatestUpdateNotes.highlights,
      ].join(' ').toLowerCase();
      expect(combined, isNot(contains('shorebird')));
      expect(combined, isNot(contains('cloudflare')));
      expect(combined, isNot(contains('supabase')));
      expect(combined, isNot(contains('gemini')));
    });
  });
}
