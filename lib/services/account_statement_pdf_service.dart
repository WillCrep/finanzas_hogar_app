import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class AccountStatementPdfService {
  static String _money(num amount, String currency) {
    final symbol = currency == 'PEN'
        ? 'S/'
        : currency == 'EUR'
        ? '€'
        : '\$';
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(amount)}';
  }

  static Future<void> shareAccountStatement({
    required Map<String, dynamic> account,
    required List<Map<String, dynamic>> transactions,
    DateTime? from,
    DateTime? to,
  }) async {
    final currency = account['currency'] as String? ?? 'PEN';
    final income = transactions
        .where((tx) => tx['type'] == 'INCOME' && tx['transferId'] == null)
        .fold<double>(
          0,
          (sum, tx) =>
              sum +
              ((tx['accountAmount'] as num?) ?? (tx['amount'] as num))
                  .toDouble(),
        );
    final expenses = transactions
        .where((tx) => tx['type'] == 'EXPENSE' && tx['transferId'] == null)
        .fold<double>(
          0,
          (sum, tx) =>
              sum +
              ((tx['accountAmount'] as num?) ?? (tx['amount'] as num))
                  .toDouble(),
        );
    final reimbursements = transactions
        .where((tx) => tx['type'] == 'REIMBURSEMENT')
        .fold<double>(
          0,
          (sum, tx) =>
              sum +
              ((tx['accountAmount'] as num?) ?? (tx['amount'] as num))
                  .toDouble(),
        );
    final period = from == null && to == null
        ? 'Todos los movimientos'
        : '${from == null ? 'Inicio' : DateFormat('dd/MM/yyyy').format(from)} - ${to == null ? 'Actualidad' : DateFormat('dd/MM/yyyy').format(to)}';

    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        header: (_) => pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Finanzas Hogar',
              style: pw.TextStyle(
                fontSize: 16,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.teal700,
              ),
            ),
            pw.Text(
              DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now()),
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ],
        ),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Página ${context.pageNumber} de ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
        ),
        build: (_) => [
          pw.SizedBox(height: 18),
          pw.Text(
            'Estado de cuenta',
            style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            account['name'] as String? ?? 'Cuenta',
            style: const pw.TextStyle(fontSize: 14),
          ),
          pw.Text(
            'Periodo: $period',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 18),
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: PdfColors.teal50,
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                _summary(
                  'Saldo actual',
                  _money(account['balance'] as num? ?? 0, currency),
                  PdfColors.teal700,
                ),
                _summary(
                  'Ingresos',
                  _money(income, currency),
                  PdfColors.green700,
                ),
                _summary(
                  'Consumos',
                  _money(expenses, currency),
                  PdfColors.red700,
                ),
                _summary(
                  'Reembolsos',
                  _money(reimbursements, currency),
                  PdfColors.teal700,
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 22),
          pw.Text(
            'Movimientos',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          if (transactions.isEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 18),
              child: pw.Text(
                'No hay movimientos para los filtros seleccionados.',
              ),
            )
          else
            pw.TableHelper.fromTextArray(
              headers: const [
                'Fecha',
                'Tipo',
                'Detalle',
                'Categoría',
                'Medio',
                'Monto',
              ],
              data: transactions.map((tx) {
                final isIncome = tx['type'] == 'INCOME';
                final isReimbursement = tx['type'] == 'REIMBURSEMENT';
                final isTransfer =
                    tx['transferId'] != null || tx['type'] == 'TRANSFER';
                final detail =
                    (tx['description']?.toString().trim().isNotEmpty == true)
                    ? tx['description'].toString()
                    : (tx['storeName']?.toString() ?? 'Movimiento');
                final originalCurrency = tx['currency'] as String? ?? 'PEN';
                final amountInAccount =
                    (tx['accountAmount'] as num?) ?? (tx['amount'] as num);
                final amountLabel = originalCurrency == currency
                    ? _money(amountInAccount, currency)
                    : '${_money(amountInAccount, currency)} (original ${_money(tx['amount'] as num, originalCurrency)})';
                return [
                  tx['date']?.toString() ?? '',
                  isTransfer
                      ? 'Transferencia'
                      : isReimbursement
                      ? 'Reembolso'
                      : isIncome
                      ? 'Ingreso'
                      : 'Gasto',
                  detail,
                  tx['category']?.toString() ?? 'Sin categoría',
                  tx['transactionMethod']?.toString() ?? 'No indicado',
                  '${isIncome || isReimbursement ? '+' : '-'}$amountLabel',
                ];
              }).toList(),
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
                fontSize: 8,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColors.teal700,
              ),
              cellStyle: const pw.TextStyle(fontSize: 7),
              cellPadding: const pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: 5,
              ),
              rowDecoration: const pw.BoxDecoration(color: PdfColors.white),
              oddRowDecoration: const pw.BoxDecoration(
                color: PdfColors.grey100,
              ),
              border: pw.TableBorder.all(color: PdfColors.grey300, width: .5),
              columnWidths: const {
                0: pw.FlexColumnWidth(1.15),
                1: pw.FlexColumnWidth(.9),
                2: pw.FlexColumnWidth(2.2),
                3: pw.FlexColumnWidth(1.4),
                4: pw.FlexColumnWidth(1.5),
                5: pw.FlexColumnWidth(1.3),
              },
            ),
          pw.SizedBox(height: 18),
          pw.Text(
            'Las transferencias entre cuentas propias se muestran como movimientos y conservan el medio de transacción registrado.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
        ],
      ),
    );

    final bytes = await document.save();
    final safeName = (account['name'] as String? ?? 'cuenta').replaceAll(
      RegExp(r'[^a-zA-Z0-9_-]+'),
      '_',
    );
    await Printing.sharePdf(
      bytes: Uint8List.fromList(bytes),
      filename:
          'estado_cuenta_${safeName}_${DateFormat('yyyyMMdd').format(DateTime.now())}.pdf',
    );
  }

  static pw.Widget _summary(String label, String value, PdfColor color) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 3),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: 11,
            fontWeight: pw.FontWeight.bold,
            color: color,
          ),
        ),
      ],
    );
  }
}
