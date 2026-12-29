import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../design_system/rently_brand_mark.dart';
import '../../design_system/rently_currency.dart';
import '../../design_system/rently_theme.dart';
import '../../services/tenant_billing_repository.dart';
import '../../services/tenant_payment_history_repository.dart';

typedef ReceiptPdfAction = Future<void> Function(
  Uint8List bytes,
  String fileName,
);

class TenantBillReceiptScreen extends StatefulWidget {
  const TenantBillReceiptScreen({
    required this.payment,
    required this.propertyName,
    required this.unitLabel,
    required this.tenantName,
    required this.landlordName,
    this.address = '',
    this.bill,
    this.onSharePdf,
    this.onSavePdf,
    super.key,
  });

  final TenantPaymentHistoryEntry payment;
  final TenantRentBill? bill;
  final String propertyName;
  final String unitLabel;
  final String tenantName;
  final String landlordName;
  final String address;
  final ReceiptPdfAction? onSharePdf;
  final ReceiptPdfAction? onSavePdf;

  @override
  State<TenantBillReceiptScreen> createState() =>
      _TenantBillReceiptScreenState();
}

class _TenantBillReceiptScreenState extends State<TenantBillReceiptScreen> {
  bool _isSharing = false;
  bool _isSaving = false;

  TenantPaymentHistoryEntry get payment => widget.payment;

  String get _fileName {
    final identifier = payment.paymentId
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-')
        .replaceAll(RegExp(r'-+'), '-');
    return 'rently-receipt-${payment.billingMonth}-$identifier';
  }

  String get _paymentMethodLabel {
    final method = payment.method;
    if (method == null) return '';
    return switch (method) {
      'upi_qr' => 'UPI transfer',
      'bank_transfer' => 'Bank transfer',
      'cash' => 'Cash',
      'card' => 'Card',
      _ => method.replaceAll('_', ' '),
    };
  }

  String get _receiptDate =>
      _formatDateTime(payment.reviewedAt ?? payment.submittedAt);

  Future<Uint8List> _buildPdf() async {
    final regularData = await rootBundle.load('assets/fonts/Inter-Regular.ttf');
    final boldData = await rootBundle.load('assets/fonts/Inter-Bold.ttf');
    final logoData = await rootBundle.load(
      'assets/branding/rently_app_icon.png',
    );
    final regularFont = pw.Font.ttf(regularData);
    final boldFont = pw.Font.ttf(boldData);
    final logo = pw.MemoryImage(logoData.buffer.asUint8List());
    const primary = PdfColor.fromInt(0xFF0C4A42);
    const muted = PdfColor.fromInt(0xFF5C615E);
    const border = PdfColor.fromInt(0xFFE5E4E0);
    const lightGreen = PdfColor.fromInt(0xFFE6F2EF);
    const white = PdfColor.fromInt(0xFFFFFFFF);
    final document = pw.Document(
      theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
    );

    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(18),
            decoration: pw.BoxDecoration(
              color: white,
              border: pw.Border.all(color: border),
              borderRadius: pw.BorderRadius.circular(14),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Row(
                  children: [
                    pw.Image(logo, width: 40, height: 40),
                    pw.SizedBox(width: 10),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'Rently',
                          style: pw.TextStyle(
                            font: boldFont,
                            fontSize: 17,
                            color: primary,
                          ),
                        ),
                        pw.Text(
                          'OFFICIAL RENT RECEIPT',
                          style: pw.TextStyle(
                            fontSize: 8,
                            color: muted,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ],
                    ),
                    pw.Spacer(),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: pw.BoxDecoration(
                        color: lightGreen,
                        borderRadius: pw.BorderRadius.circular(14),
                      ),
                      child: pw.Text(
                        payment.status == 'verified' ? 'SETTLED' : 'PENDING',
                        style: pw.TextStyle(
                          font: boldFont,
                          fontSize: 8,
                          color: primary,
                        ),
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 18),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    _pdfLabelValue('RECEIPT NO.', payment.paymentId, muted),
                    _pdfLabelValue('ISSUED', _receiptDate, muted),
                  ],
                ),
                pw.SizedBox(height: 18),
                pw.Container(
                  padding: const pw.EdgeInsets.all(16),
                  decoration: pw.BoxDecoration(
                    color: lightGreen,
                    borderRadius: pw.BorderRadius.circular(12),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        _monthLabel(payment.billingMonth).toUpperCase(),
                        style: pw.TextStyle(
                          font: boldFont,
                          fontSize: 9,
                          color: primary,
                          letterSpacing: 1,
                        ),
                      ),
                      pw.SizedBox(height: 5),
                      pw.Text(
                        formatIndianRupeesFromPaise(payment.amountPaise),
                        style: pw.TextStyle(
                          font: boldFont,
                          fontSize: 26,
                          color: primary,
                        ),
                      ),
                      pw.Text(
                        'Rent payment received',
                        style: const pw.TextStyle(fontSize: 9, color: muted),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 20),
                _pdfSectionTitle('PROPERTY AND PARTIES', primary, boldFont),
                _pdfRow('Property', widget.propertyName, muted),
                _pdfRow('Unit', widget.unitLabel, muted),
                _pdfRow(
                  'Tenant',
                  widget.tenantName.isEmpty ? 'Tenant' : widget.tenantName,
                  muted,
                ),
                _pdfRow('Landlord', widget.landlordName, muted),
                pw.SizedBox(height: 16),
                _pdfSectionTitle('PAYMENT BREAKDOWN', primary, boldFont),
                ..._pdfBreakdownRows(muted),
                pw.Container(
                  margin: const pw.EdgeInsets.only(top: 5),
                  padding: const pw.EdgeInsets.only(top: 9),
                  decoration: pw.BoxDecoration(
                    border: pw.Border(top: pw.BorderSide(color: border)),
                  ),
                  child: _pdfRow(
                    'Payment received',
                    formatIndianRupeesFromPaise(payment.amountPaise),
                    primary,
                    boldFont: boldFont,
                  ),
                ),
                pw.SizedBox(height: 16),
                _pdfSectionTitle('TRANSACTION VERIFICATION', primary, boldFont),
                if (_paymentMethodLabel.isNotEmpty)
                  _pdfRow('Payment method', _paymentMethodLabel, muted),
                _pdfRow(
                  'Payment date',
                  _formatDate(payment.paymentDate),
                  muted,
                ),
                if (payment.transactionRef.isNotEmpty)
                  _pdfRow(
                    'Transaction reference',
                    payment.transactionRef,
                    muted,
                  ),
                if (payment.reviewedAt != null)
                  _pdfRow(
                    'Confirmed on',
                    _formatDateTime(payment.reviewedAt!),
                    muted,
                  ),
                _pdfRow('Verified by', widget.landlordName, muted),
                pw.SizedBox(height: 18),
                pw.Container(
                  padding: const pw.EdgeInsets.only(top: 10),
                  decoration: pw.BoxDecoration(
                    border: pw.Border(top: pw.BorderSide(color: border)),
                  ),
                  child: pw.Text(
                    'This is a system-generated receipt for the payment recorded in Rently.',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(fontSize: 8, color: muted),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Uint8List.fromList(await document.save());
  }

  List<pw.Widget> _pdfBreakdownRows(PdfColor muted) {
    final bill = widget.bill;
    if (bill == null) {
      return [
        _pdfRow(
          'Rent payment',
          formatIndianRupeesFromPaise(payment.amountPaise),
          muted,
        ),
      ];
    }

    return [
      for (final item in bill.lineItems)
        _pdfRow(item.label, formatIndianRupeesFromPaise(item.amount), muted),
      if (bill.lateFineTotal != 0)
        _pdfRow(
          'Late fee',
          formatIndianRupeesFromPaise(bill.lateFineTotal),
          muted,
        ),
      if (bill.adjustmentTotal != 0)
        _pdfRow(
          'Adjustment',
          formatIndianRupeesFromPaise(bill.adjustmentTotal),
          muted,
        ),
    ];
  }

  pw.Widget _pdfLabelValue(String label, String value, PdfColor muted) =>
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: 7,
              fontWeight: pw.FontWeight.bold,
              color: muted,
              letterSpacing: 0.6,
            ),
          ),
          pw.SizedBox(height: 3),
          pw.Text(value, style: const pw.TextStyle(fontSize: 9)),
        ],
      );

  pw.Widget _pdfSectionTitle(
    String title,
    PdfColor primary,
    pw.Font boldFont,
  ) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 6),
    child: pw.Text(
      title,
      style: pw.TextStyle(
        font: boldFont,
        fontSize: 9,
        color: primary,
        letterSpacing: 0.8,
      ),
    ),
  );

  pw.Widget _pdfRow(
    String label,
    String value,
    PdfColor muted, {
    pw.Font? boldFont,
  }) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 3),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Text(label, style: pw.TextStyle(fontSize: 9, color: muted)),
        ),
        pw.SizedBox(width: 12),
        pw.Expanded(
          child: pw.Text(
            value,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              font: boldFont,
              fontSize: 9,
              color: boldFont == null
                  ? muted
                  : const PdfColor.fromInt(0xFF0C4A42),
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _showSubmittedProof() async {
    final proofUrl = payment.proofUrl;
    if (proofUrl == null) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        key: const Key('tenant-bill-receipt-proof-dialog'),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Submitted payment proof',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close proof',
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: InteractiveViewer(
                  child: Image.network(
                    proofUrl,
                    key: const Key('tenant-bill-receipt-proof-full-image'),
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Submitted proof could not be loaded.'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sharePdf() async {
    if (_isSharing || _isSaving) return;
    setState(() => _isSharing = true);
    try {
      final bytes = await _buildPdf();
      final action = widget.onSharePdf;
      if (action != null) {
        await action(bytes, _fileName);
      } else {
        final shared = await Printing.sharePdf(
          bytes: bytes,
          filename: '$_fileName.pdf',
          subject: 'Rently rent receipt',
          body:
              'Receipt for ${_monthLabel(payment.billingMonth)} at ${widget.propertyName}.',
        );
        if (!shared) return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Receipt ready to share.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not share receipt: $error')),
      );
    } finally {
      if (mounted) setState(() => _isSharing = false);
    }
  }

  Future<void> _savePdf() async {
    if (_isSaving || _isSharing) return;
    setState(() => _isSaving = true);
    try {
      final bytes = await _buildPdf();
      final action = widget.onSavePdf;
      if (action != null) {
        await action(bytes, _fileName);
      } else {
        final result = await FileSaver.instance.saveAs(
          name: _fileName,
          bytes: bytes,
          fileExtension: 'pdf',
          mimeType: MimeType.pdf,
          dialogTitle: 'Save rent receipt',
        );
        if (result == null || result.isEmpty) return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Receipt saved successfully.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not save receipt: $error')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSettled = payment.status == 'verified';
    return Scaffold(
      backgroundColor: RentlyPalette.warmNeutral,
      appBar: AppBar(
        centerTitle: true,
        title: const Text('Bill Receipt'),
        actions: [
          IconButton(
            key: const Key('tenant-bill-receipt-share-top'),
            onPressed: _isSharing || _isSaving ? null : _sharePdf,
            tooltip: 'Share receipt',
            icon: const Icon(Icons.share_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth < 480
                ? constraints.maxWidth
                : 480.0;
            return Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: width,
                height: constraints.maxHeight,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: RentlyPalette.warmSurface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: RentlyPalette.border),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x0B00322C),
                            blurRadius: 18,
                            offset: Offset(0, 7),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                            child: Row(
                              children: [
                                const RentlyBrandMark(
                                  size: 28,
                                  borderRadius: 8,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Rently',
                                        style: theme.textTheme.titleLarge
                                            ?.copyWith(
                                              color: RentlyPalette.evergreen,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Text(
                                        'OFFICIAL RECEIPT',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: RentlyPalette.muted,
                                              letterSpacing: 1.1,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                _ReceiptStatus(isSettled: isSettled),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _ReceiptMeta(
                                    label: 'RECEIPT NO',
                                    value: payment.paymentId,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _ReceiptMeta(
                                    label: 'ISSUED DATE',
                                    value: _receiptDate,
                                    alignEnd: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 16,
                              ),
                              color: const Color(0xFFF4F3F1),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Text(
                                    _receiptAmount(payment.amountPaise),
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.headlineMedium
                                        ?.copyWith(
                                          color: RentlyPalette.evergreenDeep,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.8,
                                        ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Rent for ${_monthLabel(payment.billingMonth)} · '
                                    '${isSettled ? 'Paid in full' : 'Awaiting verification'}',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: RentlyPalette.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 20),
                            child: _ReceiptDashedDivider(),
                          ),
                          _ReceiptSection(
                            title: 'PROPERTY & PARTIES',
                            children: [
                              _ReceiptRow(
                                'Property',
                                '${widget.propertyName} · ${widget.unitLabel}',
                                emphasized: true,
                              ),
                              if (widget.address.trim().isNotEmpty)
                                _ReceiptRow('Location', widget.address.trim()),
                              _ReceiptRow(
                                'Tenant',
                                widget.tenantName.isEmpty
                                    ? 'Tenant'
                                    : widget.tenantName,
                              ),
                              _ReceiptRow('Landlord', widget.landlordName),
                            ],
                          ),
                          const _ReceiptSectionDivider(),
                          _ReceiptSection(
                            title: 'PAYMENT BREAKDOWN',
                            children: [
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Column(
                                  children: [
                                    ..._breakdownRows(),
                                    const Divider(height: 16),
                                    _ReceiptRow(
                                      'Total Amount Paid',
                                      _receiptAmount(payment.amountPaise),
                                      emphasized: true,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const _ReceiptSectionDivider(),
                          _ReceiptSection(
                            title: 'TRANSACTION VERIFICATION',
                            trailing: const Icon(
                              Icons.verified_user_outlined,
                              color: RentlyPalette.evergreen,
                              size: 18,
                            ),
                            children: [
                              if (_paymentMethodLabel.isNotEmpty)
                                _ReceiptRow(
                                  'Payment method',
                                  _paymentMethodLabel,
                                ),
                              _ReceiptRow(
                                'Payment date',
                                _formatDate(payment.paymentDate),
                              ),
                              if (payment.transactionRef.isNotEmpty)
                                _ReceiptRow(
                                  'Transaction reference',
                                  payment.transactionRef,
                                ),
                              if (isSettled && widget.landlordName.isNotEmpty)
                                _ReceiptRow('Verified by', widget.landlordName),
                              if (payment.proofUrl != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'Payment Proof',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: RentlyPalette.muted,
                                              ),
                                        ),
                                      ),
                                      OutlinedButton.icon(
                                        key: const Key(
                                          'tenant-bill-receipt-view-proof',
                                        ),
                                        onPressed: _showSubmittedProof,
                                        icon: const Icon(
                                          Icons.image_outlined,
                                          size: 16,
                                        ),
                                        label: const Text('View Screenshot'),
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(0, 36),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          shape: const StadiumBorder(),
                                          foregroundColor:
                                              RentlyPalette.evergreen,
                                          side: BorderSide(
                                            color: RentlyPalette.evergreen
                                                .withValues(alpha: 0.4),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                            child: ColoredBox(
                              color: RentlyPalette.warmNeutral,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 12,
                                ),
                                child: Text(
                                  'This is a system-generated receipt from Rently and '
                                  'does not require a physical signature.',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: RentlyPalette.muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: SizedBox(
          height: 76,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: const BoxDecoration(
              color: RentlyPalette.warmSurface,
              border: Border(top: BorderSide(color: RentlyPalette.border)),
            ),
            child: Center(
              child: SizedBox(
                height: 52,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('tenant-bill-receipt-share'),
                          onPressed: _isSharing || _isSaving ? null : _sharePdf,
                          icon: const Icon(Icons.share_outlined),
                          label: Text(_isSharing ? 'Preparing…' : 'Share'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            shape: const StadiumBorder(),
                            side: const BorderSide(
                              color: RentlyPalette.evergreen,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('tenant-bill-receipt-download'),
                          onPressed: _isSaving || _isSharing ? null : _savePdf,
                          icon: const Icon(Icons.download_outlined),
                          label: Text(
                            _isSaving ? 'Preparing…' : 'Download PDF',
                          ),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _breakdownRows() {
    final bill = widget.bill;
    if (bill == null) {
      return [
        _ReceiptRow(
          'Monthly Rent (${_shortBillingMonth(payment.billingMonth)})',
          _receiptAmount(payment.amountPaise),
        ),
      ];
    }
    return [
      for (final item in bill.lineItems)
        _ReceiptRow(
          item.type == 'rent'
              ? 'Monthly Rent (${_shortBillingMonth(payment.billingMonth)})'
              : item.label,
          _receiptAmount(item.amount),
        ),
      _ReceiptRow(
        'Late Fee / Adjustments',
        _receiptAmount(bill.lateFineTotal + bill.adjustmentTotal),
      ),
    ];
  }
}

class _ReceiptStatus extends StatelessWidget {
  const _ReceiptStatus({required this.isSettled});

  final bool isSettled;

  @override
  Widget build(BuildContext context) {
    final color = isSettled ? RentlyPalette.evergreen : RentlyPalette.gold;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isSettled
            ? RentlyPalette.evergreenLight
            : RentlyPalette.goldLight,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            isSettled ? 'Settled' : 'Pending',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReceiptMeta extends StatelessWidget {
  const _ReceiptMeta({
    required this.label,
    required this.value,
    this.alignEnd = false,
  });

  final String label;
  final String value;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final alignment = alignEnd
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start;
    return Column(
      crossAxisAlignment: alignment,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: RentlyPalette.muted,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          textAlign: alignEnd ? TextAlign.right : TextAlign.left,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: RentlyPalette.text,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _ReceiptSection extends StatelessWidget {
  const _ReceiptSection({
    required this.title,
    required this.children,
    this.trailing,
  });

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: RentlyPalette.muted,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

class _ReceiptSectionDivider extends StatelessWidget {
  const _ReceiptSectionDivider();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(horizontal: 20),
    child: Divider(height: 1, color: RentlyPalette.border),
  );
}

class _ReceiptDashedDivider extends StatelessWidget {
  const _ReceiptDashedDivider();

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 1,
    width: double.infinity,
    child: CustomPaint(
      painter: _DashedDividerPainter(color: RentlyPalette.border),
    ),
  );
}

class _DashedDividerPainter extends CustomPainter {
  const _DashedDividerPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var start = 0.0; start < size.width; start += 8) {
      final end = start + 4 < size.width ? start + 4 : size.width;
      canvas.drawLine(Offset(start, 0), Offset(end, 0), paint);
    }
  }

  @override
  bool shouldRepaint(_DashedDividerPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _ReceiptRow extends StatelessWidget {
  const _ReceiptRow(this.label, this.value, {this.emphasized = false});

  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: emphasized ? RentlyPalette.evergreenDeep : RentlyPalette.text,
      fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: RentlyPalette.muted),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(value, textAlign: TextAlign.right, style: textStyle),
          ),
        ],
      ),
    );
  }
}

String _monthLabel(String value) {
  final parts = value.split('-');
  if (parts.length != 2) return value;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  if (year == null || month == null || month < 1 || month > months.length) {
    return value;
  }
  return '${months[month - 1]} $year';
}

String _shortBillingMonth(String value) {
  final monthLabel = _monthLabel(value);
  final parts = monthLabel.split(' ');
  if (parts.length != 2 || parts.first.length < 3) return monthLabel;
  return '${parts.first.substring(0, 3)} ${parts.last}';
}

String _receiptAmount(int amountPaise) {
  final formatted = formatIndianRupeesFromPaise(amountPaise);
  return formatted.contains('.') ? formatted : '$formatted.00';
}

String _formatDate(String value) {
  final date = DateTime.tryParse(value);
  if (date == null) return value.isEmpty ? '—' : value;
  return '${date.day.toString().padLeft(2, '0')} '
      '${_shortMonth(date.month)} ${date.year}';
}

String _formatDateTime(DateTime value) =>
    '${value.day.toString().padLeft(2, '0')} '
    '${_shortMonth(value.month)} ${value.year}';

String _shortMonth(int month) => const [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
][month - 1];
