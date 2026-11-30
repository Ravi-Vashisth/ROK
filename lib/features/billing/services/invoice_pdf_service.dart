import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:billing_app/core/utils/file_validation_utils.dart';
import 'package:billing_app/core/utils/money_utils.dart';
import 'package:billing_app/core/utils/tax_compliance_utils.dart';
import 'package:billing_app/features/business_profile/models/business_profile.dart';
import 'package:billing_app/features/clients/models/client.dart';
import 'package:billing_app/features/estimates/models/estimate_item.dart';
import 'package:billing_app/features/estimates/models/estimate_record.dart';
import 'package:billing_app/features/invoices/models/invoice_item.dart';
import 'package:billing_app/features/invoices/models/invoice_record.dart';
import 'package:billing_app/features/payments/models/payment_record.dart';

class InvoicePdfService {
  static pw.ThemeData? _cachedFontTheme;

  static Future<pw.Font?> _tryLoadAssetFont(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      return pw.Font.ttf(data);
    } catch (_) {
      return null;
    }
  }

  /// Loads offline bundled DejaVuSans primary fonts plus compact Noto fallback fonts
  /// (Devanagari, Arabic, Thai, Hebrew) without making any runtime HTTPS requests.
  /// Falls back to built-in Helvetica in assetless test environments.
  static Future<pw.ThemeData> _loadOfflineFontTheme() async {
    if (_cachedFontTheme != null) return _cachedFontTheme!;
    try {
      final regularData = await rootBundle.load('assets/fonts/DejaVuSans.ttf');
      final boldData = await rootBundle.load('assets/fonts/DejaVuSans-Bold.ttf');
      final fontRegular = pw.Font.ttf(regularData);
      final fontBold = pw.Font.ttf(boldData);

      final fallbackCandidates = await Future.wait<pw.Font?>([
        _tryLoadAssetFont('assets/fonts/NotoSansDevanagari-Regular.ttf'),
        _tryLoadAssetFont('assets/fonts/NotoSansArabic-Regular.ttf'),
        _tryLoadAssetFont('assets/fonts/NotoSansThai-Regular.ttf'),
        _tryLoadAssetFont('assets/fonts/NotoSansHebrew-Regular.ttf'),
      ]);
      final fallbackFonts = fallbackCandidates.whereType<pw.Font>().toList();

      _cachedFontTheme = pw.ThemeData.withFont(
        base: fontRegular,
        bold: fontBold,
        fontFallback: fallbackFonts,
      );
    } catch (_) {
      _cachedFontTheme = pw.ThemeData.withFont(
        base: pw.Font.helvetica(),
        bold: pw.Font.helveticaBold(),
      );
    }
    return _cachedFontTheme!;
  }

  /// Safely decode base64 image bytes or return null on invalid input.
  static Uint8List? _safeDecodeBase64(String input) {
    if (input.trim().isEmpty) return null;
    try {
      final clean = input.contains(',') ? input.split(',').last : input;
      return base64Decode(clean.trim());
    } catch (_) {
      return null;
    }
  }

  /// Wraps [pw.MemoryImage] in header and decoder guards so unsupported (e.g. raw WEBP)
  /// or corrupted image bytes never crash PDF generation.
  static pw.MemoryImage? _safeMemoryImage(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return null;
    final mime = detectMimeFromHeaderBytes(bytes);
    if (mime != 'image/png' && mime != 'image/jpeg') {
      return null;
    }
    try {
      return pw.MemoryImage(bytes);
    } catch (_) {
      return null;
    }
  }

  /// Exposes safe MemoryImage construction for unit tests.
  static pw.MemoryImage? tryBuildMemoryImage(Uint8List? bytes) =>
      _safeMemoryImage(bytes);

  /// Downsamples oversized PNG/JPEG images and unconditionally transcodes WEBP
  /// payloads to PNG via Flutter's native image codec so [pw.MemoryImage] always
  /// receives a supported raster format. Returns empty bytes if WEBP decoding fails.
  static Future<Uint8List> downsampleImageBytes(
    Uint8List rawBytes, {
    int maxDimensionPx = 480,
    int downsampleThresholdBytes = 96 * 1024,
  }) async {
    final mime = detectMimeFromHeaderBytes(rawBytes);
    final bool isWebp = mime == 'image/webp';
    final bool isRasterPngOrJpg = mime == 'image/png' || mime == 'image/jpeg';

    if (!isWebp && !isRasterPngOrJpg) {
      return rawBytes;
    }

    if (!isWebp && rawBytes.length <= downsampleThresholdBytes) {
      return rawBytes;
    }

    ui.Codec? probeCodec;
    ui.Codec? scaledCodec;
    ui.Image? probeImage;
    ui.Image? scaledImage;
    try {
      const codecTimeout = Duration(seconds: 3);
      probeCodec = await ui.instantiateImageCodec(rawBytes).timeout(codecTimeout);
      final probeFrame = await probeCodec.getNextFrame().timeout(codecTimeout);
      probeImage = probeFrame.image;
      final srcW = probeImage.width;
      final srcH = probeImage.height;

      if (srcW <= maxDimensionPx && srcH <= maxDimensionPx) {
        if (!isWebp && isRasterPngOrJpg) {
          return rawBytes;
        }
        final directPng = await probeImage
            .toByteData(format: ui.ImageByteFormat.png)
            .timeout(codecTimeout);
        if (directPng == null) {
          return isWebp ? Uint8List(0) : rawBytes;
        }
        return directPng.buffer.asUint8List();
      }

      final int? targetWidth = srcW >= srcH ? maxDimensionPx : null;
      final int? targetHeight = srcH > srcW ? maxDimensionPx : null;

      scaledCodec = await ui.instantiateImageCodec(
        rawBytes,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      ).timeout(codecTimeout);
      final scaledFrame = await scaledCodec.getNextFrame().timeout(codecTimeout);
      scaledImage = scaledFrame.image;
      final byteData = await scaledImage
          .toByteData(format: ui.ImageByteFormat.png)
          .timeout(codecTimeout);
      if (byteData == null) {
        return isWebp ? Uint8List(0) : rawBytes;
      }
      final resized = byteData.buffer.asUint8List();
      if (isWebp || !isRasterPngOrJpg) {
        return resized;
      }
      return resized.length < rawBytes.length ? resized : rawBytes;
    } catch (_) {
      return isWebp ? Uint8List(0) : rawBytes;
    } finally {
      probeImage?.dispose();
      scaledImage?.dispose();
      probeCodec?.dispose();
      scaledCodec?.dispose();
    }
  }

  /// Safely decodes and downsamples base64 image payloads for PDF embedding.
  static Future<Uint8List?> _decodeAndDownsampleImageBytes(
    String input, {
    int maxDimensionPx = 480,
    int downsampleThresholdBytes = 96 * 1024,
  }) async {
    final decoded = _safeDecodeBase64(input);
    if (decoded == null || decoded.isEmpty) return null;
    final processed = await downsampleImageBytes(
      decoded,
      maxDimensionPx: maxDimensionPx,
      downsampleThresholdBytes: downsampleThresholdBytes,
    );
    if (processed.isEmpty) return null;
    return processed;
  }

  /// Safely unescape literal \n into real newlines.
  static String _cleanText(String input) {
    return input.replaceAll(r'\n', '\n').trim();
  }

  /// Renders PDF text wrapped in RTL [pw.Directionality] when Arabic/Hebrew characters are detected.
  static pw.Widget _pdfText(
    String text, {
    pw.TextStyle? style,
    pw.TextAlign? textAlign,
    bool forceRtl = false,
  }) {
    final isRtl = forceRtl || containsRtlCharacters(text);
    final effectiveAlign = textAlign ?? (isRtl ? pw.TextAlign.right : null);
    final widget = pw.Text(
      text,
      style: style,
      textAlign: effectiveAlign,
    );
    if (!isRtl) return widget;
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: widget,
    );
  }

  /// Inspects dynamic document text for scripts outside the bundled offline DejaVuSans coverage
  /// (CJK, Indic, Southeast Asian, or Arabic shaping/extended blocks) so preview UI can warn honestly.
  static String? diagnoseUnsupportedPdfScripts(Iterable<String> texts) {
    bool hasCjk = false;
    bool hasIndic = false;
    bool hasSea = false;
    bool hasArabic = false;

    for (final raw in texts) {
      if (raw.isEmpty) continue;
      for (final cp in raw.runes) {
        if ((cp >= 0x3040 && cp <= 0x30FF) ||
            (cp >= 0x3400 && cp <= 0x4DBF) ||
            (cp >= 0x4E00 && cp <= 0x9FFF) ||
            (cp >= 0xAC00 && cp <= 0xD7AF) ||
            (cp >= 0xF900 && cp <= 0xFAFF)) {
          hasCjk = true;
        } else if (cp >= 0x0900 && cp <= 0x0DFF) {
          hasIndic = true;
        } else if (cp >= 0x0E00 && cp <= 0x109F) {
          hasSea = true;
        } else if ((cp >= 0x0600 && cp <= 0x06FF) ||
            (cp >= 0x0750 && cp <= 0x077F) ||
            (cp >= 0x08A0 && cp <= 0x08FF) ||
            (cp >= 0xFB50 && cp <= 0xFDFF) ||
            (cp >= 0xFE70 && cp <= 0xFEFF)) {
          hasArabic = true;
        }
      }
    }

    final detected = <String>[
      if (hasCjk) 'CJK (Chinese / Japanese / Korean)',
      if (hasIndic) 'Indic',
      if (hasSea) 'Thai / Lao / Myanmar',
      if (hasArabic) 'Arabic',
    ];
    if (detected.isEmpty) return null;

    return 'Detected ${detected.join(', ')} script characters. Bundled Noto fallback fonts render basic Devanagari/Arabic/Thai/Hebrew glyphs, while CJK or complex ligature shaping works best via System HTML Print.';
  }

  static String _escapeHtml(String value) {
    return const HtmlEscape(HtmlEscapeMode.element).convert(value).replaceAll('\n', '<br/>');
  }

  /// Builds an HTML document for OS WebView printing (supports native CJK & complex ligature shaping).
  static String buildPrintableDocumentHtml({
    required String documentLabel,
    required String documentNumber,
    required String statusLabel,
    required String issueDate,
    required String dueDateLabel,
    required String dueDateValue,
    String poNumber = '',
    required BusinessProfile businessProfile,
    required Client client,
    required String supplierTaxLabel,
    required String clientTaxLabel,
    required List<({String description, String sacHsn, int quantity, int unitPriceCents, int totalCents})> lines,
    required int subtotalCents,
    int discountCents = 0,
    String discountLabel = '',
    required List<({String label, int cents})> taxLines,
    required String totalLabel,
    required int totalCents,
    required String currencySymbol,
    required int currencyDecimals,
    String noticeText = '',
    String terms = '',
    String notes = '',
  }) {
    final rowsHtml = lines
        .where((l) => !(l.description.trim().isEmpty && l.unitPriceCents == 0))
        .map((l) {
      return '''
<tr>
  <td>${_escapeHtml(_cleanText(l.description))}</td>
  <td class="mono">${_escapeHtml(l.sacHsn.isNotEmpty ? l.sacHsn : '-')}</td>
  <td class="num">${l.quantity}</td>
  <td class="num">${_escapeHtml(formatCents(l.unitPriceCents, symbol: currencySymbol, decimals: currencyDecimals))}</td>
  <td class="num strong">${_escapeHtml(formatCents(l.totalCents, symbol: currencySymbol, decimals: currencyDecimals))}</td>
</tr>''';
    }).join('\n');

    final taxHtml = taxLines
        .map((t) =>
            '<div class="sum-row"><span>${_escapeHtml(t.label)}</span><span class="mono">${_escapeHtml(formatCents(t.cents, symbol: currencySymbol, decimals: currencyDecimals))}</span></div>')
        .join('\n');

    return '''<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8" />
<style>
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "Noto Sans", sans-serif; color: #0f172a; margin: 28px; font-size: 12px; }
  .header { display: flex; justify-content: space-between; align-items: flex-start; border-bottom: 1px solid #e2e8f0; padding-bottom: 14px; margin-bottom: 16px; }
  .title { font-size: 20px; font-weight: 700; margin: 0; }
  .docnum { font-size: 13px; font-weight: 700; color: #4f46e5; margin-top: 4px; }
  .meta { text-align: right; font-size: 11px; color: #475569; }
  .badge { display: inline-block; padding: 3px 8px; border-radius: 4px; background: #eef2ff; color: #3730a3; font-weight: 700; font-size: 10px; margin-bottom: 6px; }
  .parties { display: flex; justify-content: space-between; gap: 24px; margin-bottom: 16px; }
  .party { flex: 1; }
  .label { font-size: 10px; text-transform: uppercase; letter-spacing: .05em; color: #64748b; font-weight: 700; margin-bottom: 4px; }
  .notice { background: #eef2ff; border: 1px solid #c7d2fe; border-radius: 6px; padding: 8px 10px; margin-bottom: 14px; font-size: 11px; font-weight: 600; text-align: center; }
  table { width: 100%; border-collapse: collapse; margin-bottom: 16px; }
  th { background: #f8fafc; border-top: 1px solid #cbd5e1; border-bottom: 1px solid #cbd5e1; padding: 7px 8px; font-size: 10px; text-transform: uppercase; color: #475569; text-align: left; }
  td { border-bottom: 1px solid #f1f5f9; padding: 7px 8px; vertical-align: top; }
  .num { text-align: right; font-variant-numeric: tabular-nums; }
  .mono { font-variant-numeric: tabular-nums; }
  .strong { font-weight: 700; }
  .summary { width: 260px; margin-left: auto; }
  .sum-row { display: flex; justify-content: space-between; padding: 3px 0; color: #475569; }
  .sum-total { border-top: 1px solid #cbd5e1; margin-top: 6px; padding-top: 6px; font-weight: 700; font-size: 13px; color: #0f172a; }
  .footer-box { background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 6px; padding: 10px; margin-top: 16px; font-size: 11px; color: #334155; }
</style>
</head>
<body>
  <div class="header">
    <div>
      <div class="title">${_escapeHtml(documentLabel)}</div>
      <div class="docnum">${_escapeHtml(documentNumber)}</div>
    </div>
    <div class="meta">
      <div class="badge">${_escapeHtml(statusLabel)}</div>
      <div>Issue Date: ${_escapeHtml(issueDate)}</div>
      <div>${_escapeHtml(dueDateLabel)}: ${_escapeHtml(dueDateValue)}</div>
      ${poNumber.trim().isNotEmpty ? '<div>PO / Ref: ${_escapeHtml(poNumber.trim())}</div>' : ''}
    </div>
  </div>
  <div class="parties">
    <div class="party">
      <div class="label">From</div>
      <div class="strong">${_escapeHtml(businessProfile.businessName)}</div>
      ${businessProfile.email.isNotEmpty ? '<div>${_escapeHtml(businessProfile.email)}</div>' : ''}
      ${businessProfile.phone.isNotEmpty ? '<div>${_escapeHtml(businessProfile.phone)}</div>' : ''}
      ${businessProfile.address.trim().isNotEmpty ? '<div>${_escapeHtml(_cleanText(businessProfile.address))}</div>' : ''}
      ${businessProfile.taxId.isNotEmpty ? '<div>${_escapeHtml(supplierTaxLabel)}: ${_escapeHtml(businessProfile.taxId)}</div>' : ''}
    </div>
    <div class="party">
      <div class="label">To</div>
      <div class="strong">${_escapeHtml(client.name)}</div>
      ${client.email.isNotEmpty ? '<div>${_escapeHtml(client.email)}</div>' : ''}
      ${client.phone.isNotEmpty ? '<div>${_escapeHtml(client.phone)}</div>' : ''}
      ${client.address.trim().isNotEmpty ? '<div>${_escapeHtml(_cleanText(client.address))}</div>' : ''}
      ${client.taxId.isNotEmpty ? '<div>${_escapeHtml(clientTaxLabel)}: ${_escapeHtml(client.taxId)}</div>' : ''}
    </div>
  </div>
  ${noticeText.trim().isNotEmpty ? '<div class="notice">${_escapeHtml(noticeText)}</div>' : ''}
  <table>
    <thead>
      <tr>
        <th>Description</th>
        <th>SAC / HSN</th>
        <th class="num">Qty</th>
        <th class="num">Unit Price</th>
        <th class="num">Total</th>
      </tr>
    </thead>
    <tbody>
      $rowsHtml
    </tbody>
  </table>
  <div class="summary">
    <div class="sum-row"><span>Subtotal</span><span class="mono">${_escapeHtml(formatCents(subtotalCents, symbol: currencySymbol, decimals: currencyDecimals))}</span></div>
    ${discountCents > 0 ? '<div class="sum-row"><span>${_escapeHtml(discountLabel)}</span><span class="mono">-${_escapeHtml(formatCents(discountCents, symbol: currencySymbol, decimals: currencyDecimals))}</span></div>' : ''}
    $taxHtml
    <div class="sum-row sum-total"><span>${_escapeHtml(totalLabel)}</span><span class="mono">${_escapeHtml(formatCents(totalCents, symbol: currencySymbol, decimals: currencyDecimals))}</span></div>
  </div>
  ${(terms.trim().isNotEmpty || notes.trim().isNotEmpty) ? '<div class="footer-box">${terms.trim().isNotEmpty ? '<div><strong>Terms:</strong><br/>${_escapeHtml(_cleanText(terms))}</div>' : ''}${notes.trim().isNotEmpty ? '<div style="margin-top:6px;"><strong>Notes:</strong><br/>${_escapeHtml(_cleanText(notes))}</div>' : ''}</div>' : ''}
</body>
</html>''';
  }

  static String? diagnoseInvoiceScripts({
    required InvoiceRecord invoice,
    required List<InvoiceItem> items,
    required Client client,
    required BusinessProfile businessProfile,
    List<PaymentRecord> payments = const [],
  }) {
    return diagnoseUnsupportedPdfScripts([
      businessProfile.businessName,
      businessProfile.address,
      businessProfile.paymentDetails,
      businessProfile.signatureLabel,
      client.name,
      client.address,
      invoice.clientName,
      invoice.terms,
      invoice.notes,
      ...items.map((i) => i.description),
      ...payments.map((p) => p.notes),
    ]);
  }

  static String? diagnoseEstimateScripts({
    required EstimateRecord estimate,
    required List<EstimateItem> items,
    required Client client,
    required BusinessProfile businessProfile,
  }) {
    return diagnoseUnsupportedPdfScripts([
      businessProfile.businessName,
      businessProfile.address,
      businessProfile.signatureLabel,
      client.name,
      client.address,
      estimate.clientName,
      estimate.terms,
      estimate.notes,
      ...items.map((i) => i.description),
    ]);
  }

  static String? diagnoseStatementScripts({
    required Client client,
    required List<InvoiceRecord> invoices,
    required BusinessProfile businessProfile,
  }) {
    return diagnoseUnsupportedPdfScripts([
      businessProfile.businessName,
      businessProfile.address,
      client.name,
      client.address,
      ...invoices.map((i) => i.clientName),
    ]);
  }

  /// Generates a print-ready A4 MultiPage PDF invoice document using bundled offline DejaVuSans fonts.
  static Future<Uint8List> generateInvoicePdf({
    required InvoiceRecord invoice,
    required List<InvoiceItem> items,
    required Client client,
    required BusinessProfile businessProfile,
    List<PaymentRecord> payments = const [],
  }) async {
    final fontTheme = await _loadOfflineFontTheme();

    final pdf = pw.Document(
      title: 'Invoice ${invoice.invoiceNumber}',
      author: businessProfile.businessName,
      theme: fontTheme,
    );

    final sym = invoice.currencySymbol.isNotEmpty ? invoice.currencySymbol : businessProfile.currencySymbol;
    final dec = invoice.currencyCode.isNotEmpty ? invoice.currencyDecimals : businessProfile.currencyDecimals;

    String formattedIssueDate = invoice.issueDate;
    if (formattedIssueDate.isEmpty) {
      formattedIssueDate = invoice.createdAt.split('T').first;
    }

    String formattedDueDate = invoice.dueDate;
    if (formattedDueDate.isEmpty) {
      formattedDueDate = formattedIssueDate;
    }

    final isPaid = invoice.isFullyPaid;
    final isPartial = invoice.isPartiallyPaid;
    final isOverdue = invoice.isOverdue;

    PdfColor statusBgColor = PdfColor.fromHex('#ECFDF5');
    PdfColor statusBorderColor = PdfColor.fromHex('#10B981');
    PdfColor statusTextColor = PdfColor.fromHex('#047857');
    String statusDisplay = 'PAID IN FULL';

    if (invoice.isVoid) {
      statusBgColor = PdfColor.fromHex('#F1F5F9');
      statusBorderColor = PdfColor.fromHex('#64748B');
      statusTextColor = PdfColor.fromHex('#475569');
      statusDisplay = 'VOID';
    } else if (invoice.isDraft) {
      statusBgColor = PdfColor.fromHex('#F1F5F9');
      statusBorderColor = PdfColor.fromHex('#94A3B8');
      statusTextColor = PdfColor.fromHex('#475569');
      statusDisplay = 'DRAFT';
    } else if (isOverdue) {
      statusBgColor = PdfColor.fromHex('#FFF1F2');
      statusBorderColor = PdfColor.fromHex('#F43F5E');
      statusTextColor = PdfColor.fromHex('#BE123C');
      statusDisplay = 'OVERDUE (${invoice.daysOverdue}D)';
    } else if (isPartial) {
      statusBgColor = PdfColor.fromHex('#FFFBEB');
      statusBorderColor = PdfColor.fromHex('#F59E0B');
      statusTextColor = PdfColor.fromHex('#B45309');
      statusDisplay = 'PARTIALLY PAID';
    } else if (!isPaid) {
      statusBgColor = PdfColor.fromHex('#EFF6FF');
      statusBorderColor = PdfColor.fromHex('#3B82F6');
      statusTextColor = PdfColor.fromHex('#1D4ED8');
      statusDisplay = 'PENDING';
    }

    final effectiveTerms = _cleanText(
      invoice.terms.trim().isNotEmpty ? invoice.terms : businessProfile.defaultTerms,
    );
    final effectiveNotes = _cleanText(
      invoice.notes.trim().isNotEmpty ? invoice.notes : businessProfile.defaultNotes,
    );
    final paymentInstructions = _cleanText(businessProfile.paymentDetails);

    final logoImage = _safeMemoryImage(
      await _decodeAndDownsampleImageBytes(businessProfile.logoBase64),
    );
    final signatureImage = _safeMemoryImage(
      await _decodeAndDownsampleImageBytes(businessProfile.signatureBase64),
    );
    final taxBreakdown = resolveRegionalTaxBreakdown(
      taxMode: invoice.taxMode,
      netSubtotalCents: invoice.netSubtotalCents,
      taxCents: invoice.taxCents,
      pstRatePercentage: invoice.pstRatePercentage,
      taxExemptionId: invoice.taxExemptionId,
      businessTaxId: businessProfile.taxId,
      clientTaxId: client.taxId,
      fallbackAutoDetect: true,
      clientAddress: client.address,
      notes: invoice.notes,
      terms: invoice.terms,
    );
    final supplierTaxLabel = getRegionalTaxIdLabel(taxBreakdown.effectiveMode);
    final clientTaxLabel = getRegionalTaxIdLabel(taxBreakdown.effectiveMode, isClient: true);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        theme: fontTheme,
        footer: (pw.Context context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: pw.TextStyle(fontSize: 8, color: PdfColor.fromHex('#94A3B8')),
          ),
        ),
        build: (pw.Context context) {
          return [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      if (logoImage != null) ...[
                        pw.Container(
                          width: 48,
                          height: 48,
                          margin: const pw.EdgeInsets.only(right: 12),
                          child: pw.Image(logoImage, fit: pw.BoxFit.contain),
                        ),
                      ],
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'TAX INVOICE',
                            style: pw.TextStyle(
                              fontSize: 26,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColor.fromHex('#1E293B'),
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            invoice.invoiceNumber,
                            style: pw.TextStyle(
                              fontSize: 14,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColor.fromHex('#4F46E5'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: pw.BoxDecoration(
                          color: statusBgColor,
                          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                          border: pw.Border.all(color: statusBorderColor, width: 1),
                        ),
                        child: pw.Text(
                          statusDisplay,
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: statusTextColor,
                          ),
                        ),
                      ),
                      pw.SizedBox(height: 6),
                      pw.Text(
                        'Issue Date: $formattedIssueDate',
                        style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#64748B')),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        'Due Date: $formattedDueDate (${invoice.paymentTerms})',
                        style: pw.TextStyle(
                          fontSize: 9.5,
                          fontWeight: pw.FontWeight.bold,
                          color: isOverdue ? PdfColor.fromHex('#BE123C') : PdfColor.fromHex('#1E293B'),
                        ),
                      ),
                      if (invoice.poNumber.trim().isNotEmpty) ...[
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'PO Number: ${invoice.poNumber.trim()}',
                          style: pw.TextStyle(
                            fontSize: 9.5,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColor.fromHex('#475569'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),

              pw.SizedBox(height: 16),
              pw.Divider(color: PdfColor.fromHex('#E2E8F0'), thickness: 1),
              pw.SizedBox(height: 12),

              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'BILLED FROM',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColor.fromHex('#94A3B8'),
                            letterSpacing: 0.5,
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        _pdfText(
                          businessProfile.businessName,
                          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F172A')),
                        ),
                        if (businessProfile.email.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(businessProfile.email, style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#475569'))),
                        ],
                        if (businessProfile.phone.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(businessProfile.phone, style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#475569'))),
                        ],
                        if (businessProfile.address.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          _pdfText(businessProfile.address, style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#64748B'))),
                        ],
                        if (businessProfile.taxId.isNotEmpty) ...[
                          pw.SizedBox(height: 3),
                          pw.Text(
                            '$supplierTaxLabel: ${businessProfile.taxId}',
                            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#475569')),
                          ),
                        ],
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 24),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'BILLED TO',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColor.fromHex('#94A3B8'),
                            letterSpacing: 0.5,
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        _pdfText(
                          client.name,
                          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F172A')),
                        ),
                        if (client.email.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(client.email, style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#475569'))),
                        ],
                        if (client.phone.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(client.phone, style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#475569'))),
                        ],
                        if (client.address.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          _pdfText(client.address, style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#64748B'))),
                        ],
                        if (client.taxId.isNotEmpty) ...[
                          pw.SizedBox(height: 3),
                          pw.Text(
                            '$clientTaxLabel: ${client.taxId}',
                            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#475569')),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),

              pw.SizedBox(height: 16),

              // Statutory Compliance Banner (LUT / EU Reverse Charge / US Exempt / Gulf TRN)
              if (taxBreakdown.noticeText.isNotEmpty)
                pw.Container(
                  width: double.infinity,
                  margin: const pw.EdgeInsets.only(bottom: 12),
                  padding: const pw.EdgeInsets.all(8),
                  decoration: pw.BoxDecoration(
                    color: taxBreakdown.effectiveMode == TaxMode.euReverseCharge
                        ? PdfColor.fromHex('#F0FDF4')
                        : (taxBreakdown.effectiveMode == TaxMode.gulfVat
                            ? PdfColor.fromHex('#FFFBEB')
                            : PdfColor.fromHex('#EEF2FF')),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                    border: pw.Border.all(
                      color: taxBreakdown.effectiveMode == TaxMode.euReverseCharge
                          ? PdfColor.fromHex('#10B981')
                          : (taxBreakdown.effectiveMode == TaxMode.gulfVat
                              ? PdfColor.fromHex('#F59E0B')
                              : PdfColor.fromHex('#6366F1')),
                      width: 1,
                    ),
                  ),
                  child: pw.Column(
                    children: [
                      if (taxBreakdown.noticeTitle.isNotEmpty)
                        pw.Text(
                          taxBreakdown.noticeTitle,
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: taxBreakdown.effectiveMode == TaxMode.euReverseCharge
                                ? PdfColor.fromHex('#065F46')
                                : (taxBreakdown.effectiveMode == TaxMode.gulfVat
                                    ? PdfColor.fromHex('#92400E')
                                    : PdfColor.fromHex('#312E81')),
                          ),
                          textAlign: pw.TextAlign.center,
                        ),
                      pw.Text(
                        taxBreakdown.noticeText,
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                          color: taxBreakdown.effectiveMode == TaxMode.euReverseCharge
                              ? PdfColor.fromHex('#065F46')
                              : (taxBreakdown.effectiveMode == TaxMode.gulfVat
                                  ? PdfColor.fromHex('#78350F')
                                  : PdfColor.fromHex('#312E81')),
                        ),
                        textAlign: pw.TextAlign.center,
                      ),
                    ],
                  ),
                ),

              pw.Text(
                'LINE ITEMS',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColor.fromHex('#94A3B8'),
                  letterSpacing: 0.5,
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Table(
                columnWidths: {
                  0: const pw.FlexColumnWidth(3.8),
                  1: const pw.FlexColumnWidth(1.2),
                  2: const pw.FlexColumnWidth(0.8),
                  3: const pw.FlexColumnWidth(2.0),
                  4: const pw.FlexColumnWidth(2.2),
                },
                children: [
                  pw.TableRow(
                    repeat: true,
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromHex('#F8FAFC'),
                      border: pw.Border(
                        bottom: pw.BorderSide(color: PdfColor.fromHex('#CBD5E1'), width: 1),
                        top: pw.BorderSide(color: PdfColor.fromHex('#E2E8F0'), width: 1),
                      ),
                    ),
                    children: [
                      _buildHeaderCell('Description', align: pw.TextAlign.left),
                      _buildHeaderCell('SAC / HSN', align: pw.TextAlign.left),
                      _buildHeaderCell('Qty', align: pw.TextAlign.center),
                      _buildHeaderCell('Unit Price', align: pw.TextAlign.right),
                      _buildHeaderCell('Total', align: pw.TextAlign.right),
                    ],
                  ),
                  ...items
                      .where((item) => !(item.description.trim().isEmpty && item.unitPriceCents == 0))
                      .toList()
                      .asMap()
                      .entries
                      .map((entry) {
                    final index = entry.key;
                    final item = entry.value;
                    final isEven = index % 2 == 0;
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: isEven ? PdfColors.white : PdfColor.fromHex('#F8FAFC'),
                        border: pw.Border(
                          bottom: pw.BorderSide(color: PdfColor.fromHex('#F1F5F9'), width: 0.8),
                        ),
                      ),
                      children: [
                        _buildCell(_cleanText(item.description)),
                        _buildCell(item.sacHsn.isNotEmpty ? item.sacHsn : '-', align: pw.TextAlign.left),
                        _buildCell('${item.quantity}', align: pw.TextAlign.center),
                        _buildCell(formatCents(item.unitPriceCents, symbol: sym, decimals: dec), align: pw.TextAlign.right),
                        _buildCell(formatCents(item.totalCents, symbol: sym, decimals: dec), align: pw.TextAlign.right, isBold: true),
                      ],
                    );
                  }),
                ],
              ),

              if (payments.isNotEmpty) ...[
                pw.SizedBox(height: 14),
                pw.Text(
                  'PAYMENTS & CREDIT RECEIVED',
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromHex('#94A3B8'),
                    letterSpacing: 0.5,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Table(
                  columnWidths: {
                    0: const pw.FlexColumnWidth(2.0),
                    1: const pw.FlexColumnWidth(2.2),
                    2: const pw.FlexColumnWidth(3.5),
                    3: const pw.FlexColumnWidth(2.3),
                  },
                  children: [
                    pw.TableRow(
                      repeat: true,
                      decoration: pw.BoxDecoration(
                        color: PdfColor.fromHex('#F0FDF4'),
                        border: pw.Border(
                          bottom: pw.BorderSide(color: PdfColor.fromHex('#86EFAC'), width: 0.8),
                          top: pw.BorderSide(color: PdfColor.fromHex('#BBF7D0'), width: 0.8),
                        ),
                      ),
                      children: [
                        _buildHeaderCell('Date', align: pw.TextAlign.left),
                        _buildHeaderCell('Method', align: pw.TextAlign.left),
                        _buildHeaderCell('Remarks / Ref / TDS', align: pw.TextAlign.left),
                        _buildHeaderCell('Total Credited', align: pw.TextAlign.right),
                      ],
                    ),
                    ...payments.map((p) {
                      final details = [
                        if (p.notes.isNotEmpty) _cleanText(p.notes),
                        if (p.referenceNumber.isNotEmpty) 'Ref: ${p.referenceNumber}',
                        if (p.tdsCents > 0) 'TDS: ${formatCents(p.tdsCents, symbol: sym, decimals: dec)}',
                      ].join(' • ');

                      return pw.TableRow(
                        decoration: pw.BoxDecoration(
                          border: pw.Border(
                            bottom: pw.BorderSide(color: PdfColor.fromHex('#DCFCE7'), width: 0.5),
                          ),
                        ),
                        children: [
                          _buildCell(p.paymentDate, align: pw.TextAlign.left),
                          _buildCell(p.paymentMethod, align: pw.TextAlign.left),
                          _buildCell(details.isNotEmpty ? details : '-'),
                          _buildCell(formatCents(p.totalCreditCents, symbol: sym, decimals: dec), align: pw.TextAlign.right, isBold: true),
                        ],
                      );
                    }),
                  ],
                ),
              ],

              pw.SizedBox(height: 14),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.end,
                children: [
                  pw.Container(
                    width: 250,
                    child: pw.Column(
                      children: [
                        _buildSummaryLine('Subtotal', formatCents(invoice.subtotalCents, symbol: sym, decimals: dec)),
                        if (invoice.discountCents > 0) ...[
                          pw.SizedBox(height: 3),
                          _buildSummaryLine(
                            'Discount (${invoice.discountType == 'percent' ? '${invoice.discountValue}%' : 'Flat'})',
                            '-${formatCents(invoice.discountCents, symbol: sym, decimals: dec)}',
                            color: PdfColor.fromHex('#D97706'),
                            isBold: true,
                          ),
                        ],
                        for (final line in taxBreakdown.lines) ...[
                          pw.SizedBox(height: 3),
                          _buildSummaryLine(line.label, formatCents(line.cents, symbol: sym, decimals: dec)),
                        ],
                        pw.SizedBox(height: 3),
                        pw.Divider(color: PdfColor.fromHex('#E2E8F0'), thickness: 0.8),
                        pw.SizedBox(height: 3),
                        _buildSummaryLine(
                          'Total Invoice Amount',
                          formatCents(invoice.totalCents, symbol: sym, decimals: dec),
                          isBold: true,
                          fontSize: 11,
                        ),
                        if (invoice.paidCents > 0) ...[
                          pw.SizedBox(height: 3),
                          _buildSummaryLine(
                            'Less Payments Received',
                            '-${formatCents(invoice.paidCents, symbol: sym, decimals: dec)}',
                            color: PdfColor.fromHex('#059669'),
                            isBold: true,
                          ),
                        ],
                        pw.SizedBox(height: 5),
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          decoration: pw.BoxDecoration(
                            color: isPaid
                                ? PdfColor.fromHex('#ECFDF5')
                                : (isOverdue ? PdfColor.fromHex('#FFF1F2') : PdfColor.fromHex('#EEF2FF')),
                            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                            border: pw.Border.all(
                              color: isPaid
                                  ? PdfColor.fromHex('#10B981')
                                  : (isOverdue ? PdfColor.fromHex('#F43F5E') : PdfColor.fromHex('#6366F1')),
                              width: 1,
                            ),
                          ),
                          child: _buildSummaryLine(
                            'Balance Due',
                            formatCents(invoice.balanceDueCents, symbol: sym, decimals: dec),
                            isBold: true,
                            fontSize: 12,
                            color: isPaid
                                ? PdfColor.fromHex('#047857')
                                : (isOverdue ? PdfColor.fromHex('#BE123C') : PdfColor.fromHex('#4338CA')),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              pw.SizedBox(height: 16),

              if (effectiveTerms.isNotEmpty || effectiveNotes.isNotEmpty) ...[
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(8),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#F8FAFC'),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                    border: pw.Border.all(color: PdfColor.fromHex('#E2E8F0'), width: 0.8),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      if (effectiveTerms.isNotEmpty)
                        _pdfText(
                          'Terms & Conditions:\n$effectiveTerms',
                          style: pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#475569')),
                        ),
                      if (effectiveNotes.isNotEmpty) ...[
                        pw.SizedBox(height: 3),
                        _pdfText(
                          'Notes:\n$effectiveNotes',
                          style: pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#334155')),
                        ),
                      ],
                    ],
                  ),
                ),
                pw.SizedBox(height: 6),
              ],

              if (signatureImage != null || businessProfile.signatureLabel.isNotEmpty) ...[
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.end,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                      children: [
                        if (signatureImage != null)
                          pw.Container(
                            height: 36,
                            child: pw.Image(signatureImage, fit: pw.BoxFit.contain),
                          )
                        else
                          pw.SizedBox(height: 24),
                        pw.Container(width: 140, height: 1, color: PdfColor.fromHex('#94A3B8')),
                        pw.SizedBox(height: 3),
                        _pdfText(
                          businessProfile.signatureLabel.isNotEmpty
                              ? businessProfile.signatureLabel
                              : 'Authorized Signatory',
                          style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#64748B')),
                        ),
                      ],
                    ),
                  ],
                ),
                pw.SizedBox(height: 6),
              ],

              if (invoice.isVoid) ...[
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#F1F5F9'),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
                    border: pw.Border.all(color: PdfColor.fromHex('#94A3B8'), width: 1.5),
                  ),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Text(
                        'THIS INVOICE HAS BEEN VOIDED - NO PAYMENT DUE',
                        style: pw.TextStyle(
                          fontSize: 10.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromHex('#334155'),
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (isPaid) ...[
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#ECFDF5'),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
                    border: pw.Border.all(color: PdfColor.fromHex('#10B981'), width: 1.5),
                  ),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Text(
                        'PAID IN FULL - THANK YOU FOR YOUR BUSINESS!',
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromHex('#047857'),
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (invoice.isDraft) ...[
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#F8FAFC'),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
                    border: pw.Border.all(color: PdfColor.fromHex('#CBD5E1'), width: 1),
                  ),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Text(
                        'DRAFT DOCUMENT - FINALIZE INVOICE TO ENABLE PAYMENT INSTRUCTIONS & QR',
                        style: pw.TextStyle(
                          fontSize: 9.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromHex('#475569'),
                          letterSpacing: 0.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (paymentInstructions.isNotEmpty || businessProfile.paymentQrPayload.trim().isNotEmpty) ...[
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#F8FAFC'),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
                    border: pw.Border.all(color: PdfColor.fromHex('#E2E8F0'), width: 1),
                  ),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              'PAYMENT INSTRUCTIONS',
                              style: pw.TextStyle(
                                fontSize: 8.5,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColor.fromHex('#64748B'),
                                letterSpacing: 0.5,
                              ),
                            ),
                            pw.SizedBox(height: 4),
                            if (paymentInstructions.isNotEmpty)
                              _pdfText(
                                paymentInstructions,
                                style: pw.TextStyle(
                                  fontSize: 9,
                                  color: PdfColor.fromHex('#334155'),
                                ),
                              ),
                            pw.SizedBox(height: 4),
                            pw.Text(
                              'Please remit payment within ${invoice.paymentTerms} (Due: $formattedDueDate).',
                              style: pw.TextStyle(
                                fontSize: 8.5,
                                fontWeight: pw.FontWeight.bold,
                                color: isOverdue ? PdfColor.fromHex('#BE123C') : PdfColor.fromHex('#475569'),
                              ),
                            ),
                          ],
                        ),
                      ),
                      () {
                        final dynamicQr = generateDynamicQrPayload(
                          rawPayload: businessProfile.paymentQrPayload,
                          businessName: businessProfile.businessName,
                          balanceDueUnits: invoice.balanceDueCents,
                          currencyDecimals: dec,
                          invoiceNumber: invoice.invoiceNumber,
                          currencyCode: invoice.currencyCode.isNotEmpty ? invoice.currencyCode : businessProfile.currencyCode,
                        );
                        if (dynamicQr.isEmpty) return pw.SizedBox.shrink();
                        return pw.Row(
                          mainAxisSize: pw.MainAxisSize.min,
                          children: [
                            pw.SizedBox(width: 12),
                            pw.Column(
                              children: [
                                pw.BarcodeWidget(
                                  barcode: pw.Barcode.qrCode(),
                                  data: dynamicQr,
                                  width: 58,
                                  height: 58,
                                ),
                                pw.SizedBox(height: 2),
                                pw.Text(
                                  'Scan to Pay',
                                  style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#64748B')),
                                ),
                              ],
                            ),
                          ],
                        );
                      }(),
                    ],
                  ),
                ),
              ],
            ];
        },
      ),
    );

    return pdf.save();
  }

  /// Generates a proposal / estimate MultiPage PDF document titled "ESTIMATE / QUOTE".
  static Future<Uint8List> generateEstimatePdf({
    required EstimateRecord estimate,
    required List<EstimateItem> items,
    required Client client,
    required BusinessProfile businessProfile,
  }) async {
    final fontTheme = await _loadOfflineFontTheme();

    final pdf = pw.Document(
      title: 'Estimate ${estimate.estimateNumber}',
      author: businessProfile.businessName,
      theme: fontTheme,
    );

    final sym = estimate.currencySymbol.isNotEmpty ? estimate.currencySymbol : businessProfile.currencySymbol;
    final dec = estimate.currencyCode.isNotEmpty ? estimate.currencyDecimals : businessProfile.currencyDecimals;
    final effectiveTerms = _cleanText(
      estimate.terms.trim().isNotEmpty ? estimate.terms : businessProfile.defaultTerms,
    );
    final effectiveNotes = _cleanText(
      estimate.notes.trim().isNotEmpty ? estimate.notes : businessProfile.defaultNotes,
    );

    final logoImage = _safeMemoryImage(
      await _decodeAndDownsampleImageBytes(businessProfile.logoBase64),
    );
    final signatureImage = _safeMemoryImage(
      await _decodeAndDownsampleImageBytes(businessProfile.signatureBase64),
    );
    final estBreakdown = resolveRegionalTaxBreakdown(
      taxMode: estimate.taxMode,
      netSubtotalCents: estimate.netSubtotalCents,
      taxCents: estimate.taxCents,
      pstRatePercentage: estimate.pstRatePercentage,
      taxExemptionId: estimate.taxExemptionId,
      businessTaxId: businessProfile.taxId,
      clientTaxId: client.taxId,
      fallbackAutoDetect: true,
      clientAddress: client.address,
      notes: estimate.notes,
      terms: estimate.terms,
    );
    final estSupplierTaxLabel = getRegionalTaxIdLabel(estBreakdown.effectiveMode);
    final estClientTaxLabel = getRegionalTaxIdLabel(estBreakdown.effectiveMode, isClient: true);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        theme: fontTheme,
        footer: (pw.Context context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: pw.TextStyle(fontSize: 8, color: PdfColor.fromHex('#94A3B8')),
          ),
        ),
        build: (pw.Context context) {
          return [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      if (logoImage != null) ...[
                        pw.Container(
                          width: 48,
                          height: 48,
                          margin: const pw.EdgeInsets.only(right: 12),
                          child: pw.Image(logoImage, fit: pw.BoxFit.contain),
                        ),
                      ],
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'ESTIMATE / QUOTE',
                            style: pw.TextStyle(
                              fontSize: 24,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColor.fromHex('#1E293B'),
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            estimate.estimateNumber,
                            style: pw.TextStyle(
                              fontSize: 14,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColor.fromHex('#4F46E5'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: pw.BoxDecoration(
                          color: estimate.isConverted
                              ? PdfColor.fromHex('#ECFDF5')
                              : PdfColor.fromHex('#EFF6FF'),
                          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                          border: pw.Border.all(
                            color: estimate.isConverted
                                ? PdfColor.fromHex('#10B981')
                                : PdfColor.fromHex('#3B82F6'),
                            width: 1,
                          ),
                        ),
                        child: pw.Text(
                          estimate.status,
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: estimate.isConverted
                                ? PdfColor.fromHex('#047857')
                                : PdfColor.fromHex('#1D4ED8'),
                          ),
                        ),
                      ),
                      pw.SizedBox(height: 6),
                      pw.Text(
                        'Issue Date: ${estimate.issueDate}',
                        style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#64748B')),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        'Valid Until: ${estimate.expiryDate}',
                        style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#1E293B')),
                      ),
                      if (estimate.poNumber.trim().isNotEmpty) ...[
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'PO / Ref: ${estimate.poNumber.trim()}',
                          style: pw.TextStyle(
                            fontSize: 9.5,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColor.fromHex('#475569'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),

              pw.SizedBox(height: 16),
              pw.Divider(color: PdfColor.fromHex('#E2E8F0'), thickness: 1),
              pw.SizedBox(height: 12),

              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'PREPARED BY',
                          style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#94A3B8')),
                        ),
                        pw.SizedBox(height: 4),
                        _pdfText(
                          businessProfile.businessName,
                          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F172A')),
                        ),
                        if (businessProfile.email.isNotEmpty)
                          pw.Text(businessProfile.email, style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#475569'))),
                        if (businessProfile.phone.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(businessProfile.phone, style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#475569'))),
                        ],
                        if (businessProfile.address.trim().isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          _pdfText(
                            _cleanText(businessProfile.address),
                            style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#64748B')),
                          ),
                        ],
                        if (businessProfile.taxId.isNotEmpty)
                          pw.Text('$estSupplierTaxLabel: ${businessProfile.taxId}', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#475569'))),
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 24),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'PREPARED FOR',
                          style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#94A3B8')),
                        ),
                        pw.SizedBox(height: 4),
                        _pdfText(
                          client.name,
                          style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F172A')),
                        ),
                        if (client.email.isNotEmpty)
                          pw.Text(client.email, style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#475569'))),
                        if (client.phone.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Text(client.phone, style: pw.TextStyle(fontSize: 9.5, color: PdfColor.fromHex('#475569'))),
                        ],
                        if (client.address.trim().isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          _pdfText(
                            _cleanText(client.address),
                            style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#64748B')),
                          ),
                        ],
                        if (client.taxId.isNotEmpty)
                          pw.Text('$estClientTaxLabel: ${client.taxId}', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#475569'))),
                      ],
                    ),
                  ),
                ],
              ),

              pw.SizedBox(height: 16),

              if (estBreakdown.noticeText.isNotEmpty) ...[
                pw.Container(
                  width: double.infinity,
                  margin: const pw.EdgeInsets.only(bottom: 12),
                  padding: const pw.EdgeInsets.all(8),
                  decoration: pw.BoxDecoration(
                    color: estBreakdown.effectiveMode == TaxMode.euReverseCharge
                        ? PdfColor.fromHex('#F0FDF4')
                        : PdfColor.fromHex('#EEF2FF'),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                    border: pw.Border.all(
                      color: estBreakdown.effectiveMode == TaxMode.euReverseCharge
                          ? PdfColor.fromHex('#10B981')
                          : PdfColor.fromHex('#6366F1'),
                      width: 1,
                    ),
                  ),
                  child: pw.Column(
                    children: [
                      if (estBreakdown.noticeTitle.isNotEmpty)
                        pw.Text(
                          estBreakdown.noticeTitle,
                          style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#1E293B')),
                          textAlign: pw.TextAlign.center,
                        ),
                      pw.Text(
                        estBreakdown.noticeText,
                        style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#334155')),
                        textAlign: pw.TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ],

              pw.Text(
                'PROPOSED ITEMS & SERVICES',
                style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#94A3B8')),
              ),
              pw.SizedBox(height: 6),
              pw.Table(
                columnWidths: {
                  0: const pw.FlexColumnWidth(3.8),
                  1: const pw.FlexColumnWidth(1.2),
                  2: const pw.FlexColumnWidth(0.8),
                  3: const pw.FlexColumnWidth(2.0),
                  4: const pw.FlexColumnWidth(2.2),
                },
                children: [
                  pw.TableRow(
                    repeat: true,
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromHex('#F8FAFC'),
                      border: pw.Border(
                        bottom: pw.BorderSide(color: PdfColor.fromHex('#CBD5E1'), width: 1),
                        top: pw.BorderSide(color: PdfColor.fromHex('#E2E8F0'), width: 1),
                      ),
                    ),
                    children: [
                      _buildHeaderCell('Description', align: pw.TextAlign.left),
                      _buildHeaderCell('SAC / HSN', align: pw.TextAlign.left),
                      _buildHeaderCell('Qty', align: pw.TextAlign.center),
                      _buildHeaderCell('Unit Price', align: pw.TextAlign.right),
                      _buildHeaderCell('Total', align: pw.TextAlign.right),
                    ],
                  ),
                  ...items
                      .where((item) => !(item.description.trim().isEmpty && item.unitPriceCents == 0))
                      .toList()
                      .asMap()
                      .entries
                      .map((entry) {
                    final item = entry.value;
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        border: pw.Border(bottom: pw.BorderSide(color: PdfColor.fromHex('#F1F5F9'), width: 0.8)),
                      ),
                      children: [
                        _buildCell(_cleanText(item.description)),
                        _buildCell(item.sacHsn.isNotEmpty ? item.sacHsn : '-', align: pw.TextAlign.left),
                        _buildCell('${item.quantity}', align: pw.TextAlign.center),
                        _buildCell(formatCents(item.unitPriceCents, symbol: sym, decimals: dec), align: pw.TextAlign.right),
                        _buildCell(formatCents(item.totalCents, symbol: sym, decimals: dec), align: pw.TextAlign.right, isBold: true),
                      ],
                    );
                  }),
                ],
              ),

              pw.SizedBox(height: 12),

              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.end,
                children: [
                  pw.Container(
                    width: 250,
                    child: pw.Column(
                      children: [
                        _buildSummaryLine('Subtotal', formatCents(estimate.subtotalCents, symbol: sym, decimals: dec)),
                        if (estimate.discountCents > 0) ...[
                          pw.SizedBox(height: 3),
                          _buildSummaryLine(
                            'Discount (${estimate.discountType == 'percent' ? '${estimate.discountValue}%' : 'Flat'})',
                            '-${formatCents(estimate.discountCents, symbol: sym, decimals: dec)}',
                            color: PdfColor.fromHex('#D97706'),
                            isBold: true,
                          ),
                        ],
                        for (final line in estBreakdown.lines) ...[
                          pw.SizedBox(height: 3),
                          _buildSummaryLine(line.label, formatCents(line.cents, symbol: sym, decimals: dec)),
                        ],
                        pw.SizedBox(height: 3),
                        pw.Divider(color: PdfColor.fromHex('#E2E8F0'), thickness: 0.8),
                        pw.SizedBox(height: 3),
                        _buildSummaryLine(
                          'Estimated Total',
                          formatCents(estimate.totalCents, symbol: sym, decimals: dec),
                          isBold: true,
                          fontSize: 12,
                          color: PdfColor.fromHex('#4F46E5'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              pw.SizedBox(height: 16),

              if (effectiveTerms.isNotEmpty || effectiveNotes.isNotEmpty) ...[
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(8),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#F8FAFC'),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                    border: pw.Border.all(color: PdfColor.fromHex('#E2E8F0'), width: 0.8),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      if (effectiveTerms.isNotEmpty)
                        _pdfText('Proposal Terms:\n$effectiveTerms',
                            style: pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#475569'))),
                      if (effectiveNotes.isNotEmpty) ...[
                        pw.SizedBox(height: 3),
                        _pdfText('Proposal Notes:\n$effectiveNotes',
                            style: pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#334155'))),
                      ],
                    ],
                  ),
                ),
                pw.SizedBox(height: 6),
              ],

              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'This estimate is valid until ${estimate.expiryDate}.',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromHex('#475569'),
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        'Upon acceptance, this estimate can be converted directly into a formal invoice.',
                        style: pw.TextStyle(fontSize: 8, color: PdfColor.fromHex('#64748B')),
                      ),
                      pw.SizedBox(height: 14),
                      pw.Container(width: 160, height: 1, color: PdfColor.fromHex('#94A3B8')),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'Client Acceptance Signature',
                        style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#64748B')),
                      ),
                      pw.SizedBox(height: 1),
                      pw.Text('Date: ____________________', style: pw.TextStyle(fontSize: 7.5, color: PdfColor.fromHex('#94A3B8'))),
                    ],
                  ),
                  if (signatureImage != null || businessProfile.signatureLabel.isNotEmpty) ...[
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                      children: [
                        if (signatureImage != null)
                          pw.Container(
                            height: 32,
                            child: pw.Image(signatureImage, fit: pw.BoxFit.contain),
                          )
                        else
                          pw.SizedBox(height: 20),
                        pw.Container(width: 140, height: 1, color: PdfColor.fromHex('#94A3B8')),
                        pw.SizedBox(height: 3),
                        _pdfText(
                          businessProfile.signatureLabel.isNotEmpty
                              ? businessProfile.signatureLabel
                              : 'Authorized Signatory',
                          style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#64748B')),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ];
        },
      ),
    );

    return pdf.save();
  }

  /// Generates a print-ready A4 Statement of Account PDF for a client.
  static Future<Uint8List> generateStatementPdf({
    required Client client,
    required List<InvoiceRecord> invoices,
    required BusinessProfile businessProfile,
    List<PaymentRecord> payments = const [],
  }) async {
    final fontTheme = await _loadOfflineFontTheme();

    final pdf = pw.Document(
      title: 'Statement of Account - ${client.name}',
      author: businessProfile.businessName,
      theme: fontTheme,
    );

    final sym = businessProfile.currencySymbol;
    final dec = businessProfile.currencyDecimals;

    final activeInvoices = invoices
        .where((inv) => !inv.isVoid && !inv.isDraft)
        .toList()
      ..sort((a, b) => a.issueDate.compareTo(b.issueDate));
    final rollup = computeClientRollup(
      activeInvoices.map((inv) => CurrencyLedgerEntry(
            currencyCode: inv.currencyCode,
            currencySymbol: inv.currencySymbol,
            currencyDecimals: inv.currencyDecimals,
            totalUnits: inv.totalCents,
            paidUnits: inv.paidCents,
            balanceDueUnits: inv.balanceDueCents,
          )),
      defaultCode: businessProfile.currencyCode,
      defaultSymbol: sym,
      defaultDecimals: dec,
    );
    final hasDue = rollup.hasOutstandingBalance;

    final logoImage = _safeMemoryImage(
      await _decodeAndDownsampleImageBytes(businessProfile.logoBase64),
    );
    final now = DateTime.now();
    final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        theme: fontTheme,
        footer: (pw.Context context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: pw.TextStyle(fontSize: 8, color: PdfColor.fromHex('#94A3B8')),
          ),
        ),
        build: (pw.Context context) {
          return [
            // Business Header
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    if (logoImage != null) ...[
                      pw.Container(
                        width: 44,
                        height: 44,
                        margin: const pw.EdgeInsets.only(right: 12),
                        child: pw.Image(logoImage, fit: pw.BoxFit.contain),
                      ),
                    ],
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        _pdfText(
                          businessProfile.businessName.isNotEmpty ? businessProfile.businessName : 'My Studio',
                          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F172A')),
                        ),
                        if (businessProfile.email.isNotEmpty)
                          pw.Text(businessProfile.email, style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#64748B'))),
                        if (businessProfile.taxId.isNotEmpty)
                          pw.Text('Tax ID: ${businessProfile.taxId}', style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#64748B'))),
                      ],
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('STATEMENT OF ACCOUNT', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#4F46E5'))),
                    pw.SizedBox(height: 4),
                    pw.Text('Date Generated: $todayStr', style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#64748B'))),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 16),
            pw.Divider(color: PdfColor.fromHex('#E2E8F0'), thickness: 1),
            pw.SizedBox(height: 12),

            // Client & Financial Summary
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('ACCOUNT FOR:', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#64748B'))),
                    pw.SizedBox(height: 2),
                    _pdfText(client.name, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#0F172A'))),
                    if (client.email.isNotEmpty) pw.Text(client.email, style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#475569'))),
                    if (client.phone.isNotEmpty) pw.Text(client.phone, style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#475569'))),
                    if (client.taxId.isNotEmpty) pw.Text('Tax ID: ${client.taxId}', style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#475569'))),
                  ],
                ),
                pw.ConstrainedBox(
                  constraints: const pw.BoxConstraints(maxWidth: 260),
                  child: pw.Container(
                    padding: const pw.EdgeInsets.all(12),
                    decoration: pw.BoxDecoration(
                      color: PdfColor.fromHex('#F8FAFC'),
                      borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
                      border: pw.Border.all(color: PdfColor.fromHex('#E2E8F0')),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text('Total Invoiced: ${rollup.formattedTotalBilled}', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#1E293B'))),
                        pw.SizedBox(height: 3),
                        pw.Text('Total Paid: ${rollup.formattedTotalPaid}', style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#047857'))),
                        pw.SizedBox(height: 4),
                        pw.Container(width: 140, height: 1, color: PdfColor.fromHex('#CBD5E1')),
                        pw.SizedBox(height: 4),
                        pw.Text('Balance Due: ${rollup.formattedOutstandingBalance}', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: hasDue ? PdfColor.fromHex('#BE123C') : PdfColor.fromHex('#047857'))),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 20),

            // Invoices Ledger Table
            pw.Text('CHRONOLOGICAL INVOICES & BILLING HISTORY', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#475569'))),
            pw.SizedBox(height: 8),

            pw.Table(
              columnWidths: {
                0: const pw.FlexColumnWidth(1.8),
                1: const pw.FlexColumnWidth(1.25),
                2: const pw.FlexColumnWidth(1.25),
                3: const pw.FlexColumnWidth(1.2),
                4: const pw.FlexColumnWidth(1.5),
                5: const pw.FlexColumnWidth(1.4),
                6: const pw.FlexColumnWidth(1.6),
              },
              border: pw.TableBorder.all(color: PdfColor.fromHex('#E2E8F0'), width: 0.5),
              children: [
                pw.TableRow(
                  repeat: true,
                  decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F1F5F9')),
                  children: [
                    _buildHeaderCell('Invoice #', align: pw.TextAlign.left),
                    _buildHeaderCell('Issue Date', align: pw.TextAlign.center),
                    _buildHeaderCell('Due Date', align: pw.TextAlign.center),
                    _buildHeaderCell('Status', align: pw.TextAlign.center),
                    _buildHeaderCell('Billed', align: pw.TextAlign.right),
                    _buildHeaderCell('Paid', align: pw.TextAlign.right),
                    _buildHeaderCell('Balance Due', align: pw.TextAlign.right),
                  ],
                ),
                ...activeInvoices.map((inv) {
                  final resolved = resolveEffectiveCurrency(
                    recordCode: inv.currencyCode,
                    recordSymbol: inv.currencySymbol,
                    recordDecimals: inv.currencyCode.trim().isNotEmpty ? inv.currencyDecimals : null,
                    defaultCode: businessProfile.currencyCode,
                    defaultSymbol: sym,
                    defaultDecimals: dec,
                  );
                  return pw.TableRow(
                    children: [
                      _buildCell(inv.invoiceNumber, align: pw.TextAlign.left, isBold: true),
                      _buildCell(inv.issueDate, align: pw.TextAlign.center),
                      _buildCell(inv.dueDate, align: pw.TextAlign.center),
                      _buildCell(inv.computedStatus, align: pw.TextAlign.center),
                      _buildCell(formatMoney(inv.totalCents, symbol: resolved.symbol, decimals: resolved.decimals), align: pw.TextAlign.right),
                      _buildCell(formatMoney(inv.paidCents, symbol: resolved.symbol, decimals: resolved.decimals), align: pw.TextAlign.right),
                      _buildCell(formatMoney(inv.balanceDueCents, symbol: resolved.symbol, decimals: resolved.decimals), align: pw.TextAlign.right, isBold: true),
                    ],
                  );
                }),
              ],
            ),
          ];
        },
      ),
    );

    return pdf.save();
  }

  static pw.Widget _buildHeaderCell(String text, {pw.TextAlign align = pw.TextAlign.left}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
          color: PdfColor.fromHex('#475569'),
        ),
      ),
    );
  }

  static pw.Widget _buildCell(
    String text, {
    pw.TextAlign? align,
    bool isBold = false,
  }) {
    final effectiveAlign = align ??
        (containsRtlCharacters(text) ? pw.TextAlign.right : pw.TextAlign.left);
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: _pdfText(
        text,
        textAlign: effectiveAlign,
        style: pw.TextStyle(
          fontSize: 9.5,
          fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: isBold ? PdfColor.fromHex('#0F172A') : PdfColor.fromHex('#334155'),
        ),
      ),
    );
  }

  static pw.Widget _buildSummaryLine(
    String label,
    String value, {
    bool isBold = false,
    double fontSize = 9.5,
    PdfColor? color,
  }) {
    final effectiveColor = color ?? (isBold ? PdfColor.fromHex('#0F172A') : PdfColor.fromHex('#64748B'));
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            fontSize: fontSize,
            fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: effectiveColor,
          ),
        ),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: fontSize,
            fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: effectiveColor,
          ),
        ),
      ],
    );
  }

  /// Convenience builder for OS WebView HTML print parity on invoices (CJK & complex ligature shaping).
  static String buildInvoicePrintableHtml({
    required InvoiceRecord invoice,
    required List<InvoiceItem> items,
    required Client client,
    required BusinessProfile businessProfile,
  }) {
    final sym = invoice.currencySymbol.isNotEmpty ? invoice.currencySymbol : businessProfile.currencySymbol;
    final dec = invoice.currencyCode.isNotEmpty ? invoice.currencyDecimals : businessProfile.currencyDecimals;
    final breakdown = resolveRegionalTaxBreakdown(
      taxMode: invoice.taxMode,
      netSubtotalCents: invoice.netSubtotalCents,
      taxCents: invoice.taxCents,
      pstRatePercentage: invoice.pstRatePercentage,
      taxExemptionId: invoice.taxExemptionId,
      businessTaxId: businessProfile.taxId,
      clientTaxId: client.taxId,
      fallbackAutoDetect: true,
      clientAddress: client.address,
      notes: invoice.notes,
      terms: invoice.terms,
    );
    return buildPrintableDocumentHtml(
      documentLabel: 'INVOICE',
      documentNumber: invoice.invoiceNumber,
      statusLabel: invoice.computedStatus,
      issueDate: invoice.issueDate.isNotEmpty ? invoice.issueDate : invoice.createdAt.split('T').first,
      dueDateLabel: 'Due Date',
      dueDateValue: invoice.dueDate.isNotEmpty ? invoice.dueDate : invoice.issueDate,
      poNumber: invoice.poNumber,
      businessProfile: businessProfile,
      client: client,
      supplierTaxLabel: getRegionalTaxIdLabel(breakdown.effectiveMode),
      clientTaxLabel: getRegionalTaxIdLabel(breakdown.effectiveMode, isClient: true),
      lines: items
          .map((i) => (
                description: i.description,
                sacHsn: i.sacHsn,
                quantity: i.quantity,
                unitPriceCents: i.unitPriceCents,
                totalCents: i.totalCents,
              ))
          .toList(),
      subtotalCents: invoice.subtotalCents,
      discountCents: invoice.discountCents,
      discountLabel: 'Discount (${invoice.discountType == 'percent' ? '${invoice.discountValue}%' : 'Flat'})',
      taxLines: breakdown.lines.map((l) => (label: l.label, cents: l.cents)).toList(),
      totalLabel: 'Total Invoice Amount',
      totalCents: invoice.totalCents,
      currencySymbol: sym,
      currencyDecimals: dec,
      noticeText: breakdown.noticeText,
      terms: invoice.terms.trim().isNotEmpty ? invoice.terms : businessProfile.defaultTerms,
      notes: invoice.notes.trim().isNotEmpty ? invoice.notes : businessProfile.defaultNotes,
    );
  }

  /// Convenience builder for OS WebView HTML print parity on estimates/quotes.
  static String buildEstimatePrintableHtml({
    required EstimateRecord estimate,
    required List<EstimateItem> items,
    required Client client,
    required BusinessProfile businessProfile,
  }) {
    final sym = estimate.currencySymbol.isNotEmpty ? estimate.currencySymbol : businessProfile.currencySymbol;
    final dec = estimate.currencyCode.isNotEmpty ? estimate.currencyDecimals : businessProfile.currencyDecimals;
    final breakdown = resolveRegionalTaxBreakdown(
      taxMode: estimate.taxMode,
      netSubtotalCents: estimate.netSubtotalCents,
      taxCents: estimate.taxCents,
      pstRatePercentage: estimate.pstRatePercentage,
      taxExemptionId: estimate.taxExemptionId,
      businessTaxId: businessProfile.taxId,
      clientTaxId: client.taxId,
      fallbackAutoDetect: true,
      clientAddress: client.address,
      notes: estimate.notes,
      terms: estimate.terms,
    );
    return buildPrintableDocumentHtml(
      documentLabel: 'ESTIMATE / QUOTE',
      documentNumber: estimate.estimateNumber,
      statusLabel: estimate.status,
      issueDate: estimate.issueDate,
      dueDateLabel: 'Valid Until',
      dueDateValue: estimate.expiryDate,
      poNumber: estimate.poNumber,
      businessProfile: businessProfile,
      client: client,
      supplierTaxLabel: getRegionalTaxIdLabel(breakdown.effectiveMode),
      clientTaxLabel: getRegionalTaxIdLabel(breakdown.effectiveMode, isClient: true),
      lines: items
          .map((i) => (
                description: i.description,
                sacHsn: i.sacHsn,
                quantity: i.quantity,
                unitPriceCents: i.unitPriceCents,
                totalCents: i.totalCents,
              ))
          .toList(),
      subtotalCents: estimate.subtotalCents,
      discountCents: estimate.discountCents,
      discountLabel: 'Discount (${estimate.discountType == 'percent' ? '${estimate.discountValue}%' : 'Flat'})',
      taxLines: breakdown.lines.map((l) => (label: l.label, cents: l.cents)).toList(),
      totalLabel: 'Estimated Total',
      totalCents: estimate.totalCents,
      currencySymbol: sym,
      currencyDecimals: dec,
      noticeText: breakdown.noticeText,
      terms: estimate.terms.trim().isNotEmpty ? estimate.terms : businessProfile.defaultTerms,
      notes: estimate.notes.trim().isNotEmpty ? estimate.notes : businessProfile.defaultNotes,
    );
  }
}
