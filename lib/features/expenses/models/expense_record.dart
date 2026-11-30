import 'package:sqlite3/sqlite3.dart' as sql show Row;

class ExpenseRecord {
  final String id;
  final String category;
  final String vendor;
  final int amountCents;
  final int taxCents;
  final String expenseDate;
  final String notes;
  final String receiptBase64;
  final String receiptName;
  final String currencyCode;
  final int currencyDecimals;
  final String createdAt;
  final bool hasReceipt;

  const ExpenseRecord({
    required this.id,
    required this.category,
    required this.vendor,
    required this.amountCents,
    this.taxCents = 0,
    required this.expenseDate,
    this.notes = '',
    this.receiptBase64 = '',
    this.receiptName = '',
    this.currencyCode = '',
    this.currencyDecimals = 2,
    required this.createdAt,
    bool? hasReceipt,
  }) : hasReceipt = hasReceipt ?? (receiptBase64 != '');

  factory ExpenseRecord.fromRow(sql.Row row) {
    final code = (row['currency_code'] as String?) ?? '';
    final receipt = (row['receipt_base64'] as String?) ?? '';
    return ExpenseRecord(
      id: row['id'] as String,
      category: (row['category'] as String?) ?? 'Other',
      vendor: (row['vendor'] as String?) ?? '',
      amountCents: (row['amount_cents'] as int?) ?? 0,
      taxCents: (row['tax_cents'] as int?) ?? 0,
      expenseDate: (row['expense_date'] as String?) ?? '',
      notes: (row['notes'] as String?) ?? '',
      receiptBase64: receipt,
      receiptName: (row['receipt_name'] as String?) ?? '',
      currencyCode: code,
      currencyDecimals: (row['currency_decimals'] as int?) ?? 2,
      createdAt: (row['created_at'] as String?) ?? '',
      hasReceipt: receipt.isNotEmpty,
    );
  }

  /// Lightweight summary factory used by list queries that avoid loading large base64 receipt blobs into RAM.
  factory ExpenseRecord.fromSummaryRow(sql.Row row) {
    final code = (row['currency_code'] as String?) ?? '';
    final hasReceiptFlag = ((row['has_receipt_flag'] as int?) ?? 0) == 1;
    return ExpenseRecord(
      id: row['id'] as String,
      category: (row['category'] as String?) ?? 'Other',
      vendor: (row['vendor'] as String?) ?? '',
      amountCents: (row['amount_cents'] as int?) ?? 0,
      taxCents: (row['tax_cents'] as int?) ?? 0,
      expenseDate: (row['expense_date'] as String?) ?? '',
      notes: (row['notes'] as String?) ?? '',
      receiptBase64: '',
      receiptName: (row['receipt_name'] as String?) ?? '',
      currencyCode: code,
      currencyDecimals: (row['currency_decimals'] as int?) ?? 2,
      createdAt: (row['created_at'] as String?) ?? '',
      hasReceipt: hasReceiptFlag,
    );
  }

  int get totalCents => amountCents + taxCents;
}

