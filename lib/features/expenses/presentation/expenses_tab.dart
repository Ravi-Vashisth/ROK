import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:billing_app/core/theme/app_theme.dart';
import 'package:billing_app/core/utils/file_validation_utils.dart';
import 'package:billing_app/core/utils/money_utils.dart';
import 'package:billing_app/features/business_profile/providers/business_profile_provider.dart';
import 'package:billing_app/features/expenses/models/expense_record.dart';
import 'package:billing_app/features/expenses/providers/expenses_provider.dart';

Future<MapEntry<String, String>?> _pickValidatedReceipt(BuildContext context) async {
  try {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'pdf'],
      withData: false,
    );
    if (!context.mounted) return null;
    if (result == null || result.files.isEmpty) return null;

    final picked = result.files.single;
    const maxMb = maxAttachmentSizeBytes ~/ (1024 * 1024);
    if (picked.size > maxAttachmentSizeBytes) {
      final dangerTone =
          AppSemanticColors.resolve(Theme.of(context).brightness, SemanticStatus.danger);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'File exceeds maximum allowed size of $maxMb MB.',
            style: TextStyle(color: dangerTone.text),
          ),
          backgroundColor: dangerTone.background,
        ),
      );
      return null;
    }

    List<int>? bytes;
    if (picked.path != null) {
      final file = File(picked.path!);
      final fileLength = await file.length();
      if (!context.mounted) return null;
      if (fileLength > maxAttachmentSizeBytes) {
        final dangerTone =
            AppSemanticColors.resolve(Theme.of(context).brightness, SemanticStatus.danger);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'File exceeds maximum allowed size of $maxMb MB.',
              style: TextStyle(color: dangerTone.text),
            ),
            backgroundColor: dangerTone.background,
          ),
        );
        return null;
      }
      bytes = await file.readAsBytes();
      if (!context.mounted) return null;
    } else {
      bytes = picked.bytes;
    }
    if (bytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not read the selected receipt file.')),
      );
      return null;
    }

    final validation = validateUploadedFileBytes(
      bytes: bytes,
      filename: picked.name,
      allowPdf: true,
    );
    if (!validation.isValid || validation.mimeType == null) {
      final dangerTone =
          AppSemanticColors.resolve(Theme.of(context).brightness, SemanticStatus.danger);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            validation.errorMessage ?? 'Invalid receipt file selected.',
            style: TextStyle(color: dangerTone.text),
          ),
          backgroundColor: dangerTone.background,
        ),
      );
      return null;
    }

    final dataUri = 'data:${validation.mimeType};base64,${base64Encode(bytes)}';
    return MapEntry(picked.name, dataUri);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('File selection error: $e')),
      );
    }
    return null;
  }
}

class ExpensesTab extends ConsumerStatefulWidget {
  const ExpensesTab({super.key});

  @override
  ConsumerState<ExpensesTab> createState() => _ExpensesTabState();
}

class _ExpensesTabState extends ConsumerState<ExpensesTab> {
  final _vendorController = TextEditingController();
  final _amountController = TextEditingController();
  final _taxController = TextEditingController(text: '0');
  final _notesController = TextEditingController();
  final _searchController = TextEditingController();

  String _selectedCategory = 'Software';
  late TextEditingController _dateController;
  String _receiptBase64 = '';
  String _receiptName = '';

  static const List<String> _categories = [
    'Software',
    'Hardware',
    'Office',
    'Travel',
    'Subcontracting',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _dateController = TextEditingController(
      text:
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
    );
  }

  @override
  void dispose() {
    _vendorController.dispose();
    _amountController.dispose();
    _taxController.dispose();
    _notesController.dispose();
    _dateController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _pickReceiptFile() async {
    final picked = await _pickValidatedReceipt(context);
    if (!mounted || picked == null) return;
    setState(() {
      _receiptName = picked.key;
      _receiptBase64 = picked.value;
    });
  }

  Future<void> _pickDate(TextEditingController controller) async {
    final initial = parseLocalCalendarDate(controller.text.trim()) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    controller.text =
        '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
  }

  void _handleAddExpense() {
    final vendor = _vendorController.text.trim();
    if (vendor.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a vendor name.')),
      );
      return;
    }

    final profile = ref.read(businessProfileProvider);
    final decimals = profile.currencyDecimals;
    final amountCents = parsePriceToUnits(_amountController.text.trim(), decimals);
    if (amountCents <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid expense amount.')),
      );
      return;
    }

    final dateStr = _dateController.text.trim();
    if (!isValidIsoCalendarDate(dateStr)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid expense date (YYYY-MM-DD).')),
      );
      return;
    }

    final taxCents = parsePriceToUnits(_taxController.text.trim(), decimals);

    ref.read(expensesProvider.notifier).addExpense(
          category: _selectedCategory,
          vendor: vendor,
          amountCents: amountCents,
          taxCents: taxCents,
          expenseDate: dateStr,
          notes: _notesController.text.trim(),
          receiptBase64: _receiptBase64,
          receiptName: _receiptName,
          currencyCode: profile.currencyCode,
          currencyDecimals: profile.currencyDecimals,
        );

    _vendorController.clear();
    _amountController.clear();
    _taxController.text = formatDecimalUnits(0, decimals);
    _notesController.clear();
    setState(() {
      _receiptBase64 = '';
      _receiptName = '';
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Expense booked locally successfully!')),
    );
  }

  void _confirmDeleteExpense(BuildContext context, ExpenseRecord item) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Delete Expense'),
        content: Text('Delete expense record from "${item.vendor}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogCtx).colorScheme.error,
              foregroundColor: Theme.of(dialogCtx).colorScheme.onError,
            ),
            onPressed: () {
              ref.read(expensesProvider.notifier).deleteExpense(item.id);
              Navigator.of(dialogCtx).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Deleted expense for ${item.vendor}.')),
              );
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _showEditExpenseDialog(BuildContext context, ExpenseRecord item) {
    showDialog(
      context: context,
      builder: (_) => _ExpenseEditDialog(expense: item),
    );
  }

  void _showReceiptDialog(BuildContext context, ExpenseRecord item) {
    final colorScheme = Theme.of(context).colorScheme;
    final receiptData = item.receiptBase64.isNotEmpty
        ? item.receiptBase64
        : ref.read(expensesProvider.notifier).getExpenseReceiptBase64(item.id);
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Row(
          children: [
            Icon(Icons.receipt_long, color: colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Receipt: ${item.vendor}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 480,
            maxHeight: MediaQuery.sizeOf(context).height * 0.78,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.receiptName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12.0),
                    child: Text(
                      'File: ${item.receiptName}',
                      style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                if (receiptData.startsWith('data:image')) ...[
                  (() {
                    try {
                      final decoded = base64Decode(receiptData.split(',').last);
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 280),
                          child: Image.memory(decoded, fit: BoxFit.contain),
                        ),
                      );
                    } catch (_) {
                      return const Text('Unable to decode stored receipt image.');
                    }
                  })(),
                ] else if (receiptData.startsWith('data:application/pdf')) ...[
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        Icon(Icons.picture_as_pdf, size: 48, color: colorScheme.error),
                        const SizedBox(height: 8),
                        const Text(
                          'PDF Receipt Document Attached',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  const Text('No receipt image preview available.'),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final expenses = ref.watch(expensesProvider);
    final profile = ref.watch(businessProfileProvider);
    final decimals = profile.currencyDecimals;
    final query = _searchController.text.toLowerCase();

    final filtered = expenses.where((e) {
      return e.vendor.toLowerCase().contains(query) ||
          e.category.toLowerCase().contains(query) ||
          e.notes.toLowerCase().contains(query);
    }).toList();

    final filteredSummary = computeDashboardCashFlow(
      const [],
      expenseEntries: filtered.map(
        (exp) => CurrencyExpenseEntry(
          currencyCode: exp.currencyCode,
          currencyDecimals: exp.currencyDecimals,
          totalUnits: exp.totalCents,
          taxUnits: exp.taxCents,
        ),
      ),
      defaultCode: profile.currencyCode,
      defaultSymbol: profile.currencySymbol,
      defaultDecimals: profile.currencyDecimals,
    );
    final filteredTotalsLabel = formatMultiCurrencyAmounts(
      filteredSummary.byCurrency
          .map(
            (b) => CurrencyAmount(
              code: b.code,
              symbol: b.symbol,
              decimals: b.decimals,
              amountUnits: b.expenseGrossUnits,
            ),
          )
          .toList(),
      emptyFallback: formatMoney(
        0,
        symbol: profile.currencySymbol,
        decimals: decimals,
        currencyCode: profile.currencyCode,
      ),
    );

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final warningTone = AppSemanticColors.resolve(theme.brightness, SemanticStatus.warning);
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 900;
    final zeroHint = formatDecimalUnits(0, decimals);

    final categoryField = DropdownButtonFormField<String>(
      value: _selectedCategory,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Category'),
      items: _categories
          .map(
            (c) => DropdownMenuItem(
              value: c,
              child: Text(c, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: (v) => setState(() => _selectedCategory = v ?? 'Software'),
    );
    final vendorField = TextField(
      controller: _vendorController,
      decoration: const InputDecoration(
        labelText: 'Vendor / Payee',
        hintText: 'e.g. AWS, Adobe, Staples',
      ),
    );
    final dateField = TextField(
      controller: _dateController,
      decoration: InputDecoration(
        labelText: 'Expense Date (YYYY-MM-DD)',
        suffixIcon: IconButton(
          tooltip: 'Pick date',
          icon: const Icon(Icons.calendar_today_outlined, size: 18),
          onPressed: () => _pickDate(_dateController),
        ),
      ),
    );
    final amountField = TextField(
      controller: _amountController,
      keyboardType: decimals == 0
          ? TextInputType.number
          : const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: 'Amount (excl. tax, ${profile.currencySymbol})',
        hintText: zeroHint,
      ),
    );
    final taxField = TextField(
      controller: _taxController,
      keyboardType: decimals == 0
          ? TextInputType.number
          : const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: 'Tax Amount (${profile.currencySymbol})',
        hintText: zeroHint,
      ),
    );
    final notesField = TextField(
      controller: _notesController,
      decoration: const InputDecoration(
        labelText: 'Notes / Purpose',
        hintText: 'Project hosting...',
      ),
    );

    final pagePadding = isWide ? 24.0 : 16.0;

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pagePadding, pagePadding, pagePadding, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: Theme.of(context).dividerColor),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(20.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Book New Business Expense',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 14),
                        if (isWide) ...[
                          Row(
                            children: [
                              Expanded(flex: 3, child: categoryField),
                              const SizedBox(width: 12),
                              Expanded(flex: 4, child: vendorField),
                              const SizedBox(width: 12),
                              Expanded(flex: 3, child: dateField),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(flex: 3, child: amountField),
                              const SizedBox(width: 12),
                              Expanded(flex: 3, child: taxField),
                              const SizedBox(width: 12),
                              Expanded(flex: 4, child: notesField),
                            ],
                          ),
                        ] else ...[
                          categoryField,
                          const SizedBox(height: 12),
                          vendorField,
                          const SizedBox(height: 12),
                          dateField,
                          const SizedBox(height: 12),
                          amountField,
                          const SizedBox(height: 12),
                          taxField,
                          const SizedBox(height: 12),
                          notesField,
                        ],
                        const SizedBox(height: 14),
                        LayoutBuilder(
                          builder: (context, actionConstraints) {
                            return SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  ConstrainedBox(
                                    constraints: BoxConstraints(maxWidth: actionConstraints.maxWidth),
                                    child: OutlinedButton.icon(
                                      onPressed: _pickReceiptFile,
                                      icon: const Icon(Icons.attach_file, size: 16),
                                      label: Text(
                                        _receiptName.isNotEmpty
                                            ? 'Receipt: $_receiptName'
                                            : 'Attach Receipt (Image/PDF)',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  if (_receiptName.isNotEmpty)
                                    IconButton(
                                      tooltip: 'Remove Attachment',
                                      icon: Icon(Icons.close, color: Theme.of(context).colorScheme.error, size: 18),
                                      onPressed: () => setState(() {
                                        _receiptBase64 = '';
                                        _receiptName = '';
                                      }),
                                    ),
                                  FilledButton.icon(
                                    onPressed: _handleAddExpense,
                                    icon: const Icon(Icons.add),
                                    label: const Text('Book Expense'),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Expense Ledger (${filtered.length})',
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: warningTone.background,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: warningTone.border),
                            ),
                            child: Text(
                              'Total: $filteredTotalsLabel',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: warningTone.text,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: width < 600 ? double.infinity : 280),
                        child: TextField(
                          controller: _searchController,
                          decoration: const InputDecoration(
                            hintText: 'Search vendor or category...',
                            prefixIcon: Icon(Icons.search, size: 18),
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        if (filtered.isEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pagePadding, 0, pagePadding, pagePadding),
            sliver: SliverToBoxAdapter(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(32),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.dividerColor),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: Text('No expenses recorded matching criteria.', style: TextStyle(color: colorScheme.onSurfaceVariant)),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pagePadding, 0, pagePadding, pagePadding),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final item = filtered[index];
                  final isLast = index == filtered.length - 1;
                  final resolved = resolveEffectiveCurrency(
                    recordCode: item.currencyCode,
                    recordDecimals: item.currencyCode.trim().isNotEmpty ? item.currencyDecimals : null,
                    defaultCode: profile.currencyCode,
                    defaultSymbol: profile.currencySymbol,
                    defaultDecimals: profile.currencyDecimals,
                  );
                  final formattedTotal = formatMoney(
                    item.totalCents,
                    symbol: resolved.symbol,
                    decimals: resolved.decimals,
                    currencyCode: resolved.code,
                  );
                  final formattedTax = formatMoney(
                    item.taxCents,
                    symbol: resolved.symbol,
                    decimals: resolved.decimals,
                    currencyCode: resolved.code,
                  );
                  final isForeign = resolved.code != profile.currencyCode.trim().toUpperCase();
                  return Card(
                    elevation: 0,
                    margin: EdgeInsets.only(bottom: isLast ? 0 : 8),
                    shape: RoundedRectangleBorder(
                      side: BorderSide(color: theme.dividerColor),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: LayoutBuilder(
                        builder: (context, rowConstraints) {
                          final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                          final stackTrailing = rowConstraints.maxWidth < 460 || textScale > 1.3;
                          final leadingAvatar = CircleAvatar(
                            backgroundColor: warningTone.background,
                            child: Icon(Icons.receipt, color: warningTone.icon, size: 18),
                          );
                          final titleWrap = Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('${item.vendor} (${item.category})', style: const TextStyle(fontWeight: FontWeight.bold)),
                              if (isForeign)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    resolved.code,
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: colorScheme.onSurfaceVariant),
                                  ),
                                ),
                              if (item.hasReceipt)
                                InkWell(
                                  onTap: () => _showReceiptDialog(context, item),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: colorScheme.primaryContainer,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: colorScheme.primary.withValues(alpha: 0.3)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.attach_file, size: 12, color: colorScheme.onPrimaryContainer),
                                        const SizedBox(width: 2),
                                        Text(
                                          'Receipt',
                                          style: TextStyle(fontSize: 10, color: colorScheme.onPrimaryContainer, fontWeight: FontWeight.bold),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          );
                          final subtitleWidget = Text(
                            'Date: ${item.expenseDate}${item.notes.isNotEmpty ? " • ${item.notes}" : ""}',
                            style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
                          );
                          final amountBlock = Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: stackTrailing ? CrossAxisAlignment.start : CrossAxisAlignment.end,
                            children: [
                              Text(
                                formattedTotal,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              if (item.taxCents > 0)
                                Text(
                                  'Tax: $formattedTax',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: colorScheme.onSurfaceVariant,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                            ],
                          );
                          final actionsRow = Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () => _showEditExpenseDialog(context, item),
                                tooltip: 'Edit Expense',
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: Icon(Icons.delete_outline, color: colorScheme.error, size: 18),
                                onPressed: () => _confirmDeleteExpense(context, item),
                                tooltip: 'Delete Expense',
                              ),
                            ],
                          );

                          if (stackTrailing) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    leadingAvatar,
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          titleWrap,
                                          const SizedBox(height: 4),
                                          subtitleWidget,
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Flexible(child: amountBlock),
                                    actionsRow,
                                  ],
                                ),
                              ],
                            );
                          }

                          return Row(
                            children: [
                              leadingAvatar,
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    titleWrap,
                                    const SizedBox(height: 4),
                                    subtitleWidget,
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 140),
                                child: amountBlock,
                              ),
                              const SizedBox(width: 4),
                              actionsRow,
                            ],
                          );
                        },
                      ),
                    ),
                  );
                },
                childCount: filtered.length,
              ),
            ),
          ),
      ],
    );
  }
}

class _ExpenseEditDialog extends ConsumerStatefulWidget {
  final ExpenseRecord expense;

  const _ExpenseEditDialog({required this.expense});

  @override
  ConsumerState<_ExpenseEditDialog> createState() => _ExpenseEditDialogState();
}

class _ExpenseEditDialogState extends ConsumerState<_ExpenseEditDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _vendorController;
  late final TextEditingController _amountController;
  late final TextEditingController _taxController;
  late final TextEditingController _dateController;
  late final TextEditingController _notesController;
  late String _category;
  late String _receiptBase64;
  late String _receiptName;
  bool _receiptTouched = false;

  static const List<String> _baseCategories = [
    'Software',
    'Hardware',
    'Office',
    'Travel',
    'Subcontracting',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    final profile = ref.read(businessProfileProvider);
    final resolved = resolveEffectiveCurrency(
      recordCode: widget.expense.currencyCode,
      recordDecimals: widget.expense.currencyCode.trim().isNotEmpty
          ? widget.expense.currencyDecimals
          : null,
      defaultCode: profile.currencyCode,
      defaultSymbol: profile.currencySymbol,
      defaultDecimals: profile.currencyDecimals,
    );
    _vendorController = TextEditingController(text: widget.expense.vendor);
    _amountController = TextEditingController(
      text: formatDecimalUnits(widget.expense.amountCents, resolved.decimals),
    );
    _taxController = TextEditingController(
      text: formatDecimalUnits(widget.expense.taxCents, resolved.decimals),
    );
    _dateController = TextEditingController(text: widget.expense.expenseDate);
    _notesController = TextEditingController(text: widget.expense.notes);
    _category = widget.expense.category.isNotEmpty ? widget.expense.category : 'Software';
    _receiptBase64 = widget.expense.receiptBase64.isNotEmpty
        ? widget.expense.receiptBase64
        : (widget.expense.hasReceipt
            ? ref.read(expensesProvider.notifier).getExpenseReceiptBase64(widget.expense.id)
            : '');
    _receiptName = widget.expense.receiptName;
  }

  @override
  void dispose() {
    _vendorController.dispose();
    _amountController.dispose();
    _taxController.dispose();
    _dateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickReceipt() async {
    final picked = await _pickValidatedReceipt(context);
    if (!mounted || picked == null) return;
    setState(() {
      _receiptName = picked.key;
      _receiptBase64 = picked.value;
      _receiptTouched = true;
    });
  }

  Future<void> _pickDate() async {
    final initial = parseLocalCalendarDate(_dateController.text.trim()) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _dateController.text =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(businessProfileProvider);
    final resolved = resolveEffectiveCurrency(
      recordCode: widget.expense.currencyCode,
      recordDecimals: widget.expense.currencyCode.trim().isNotEmpty
          ? widget.expense.currencyDecimals
          : null,
      defaultCode: profile.currencyCode,
      defaultSymbol: profile.currencySymbol,
      defaultDecimals: profile.currencyDecimals,
    );
    final decimals = resolved.decimals;
    final categoryChoices = _baseCategories.contains(_category)
        ? _baseCategories
        : [..._baseCategories, _category];

    final screenSize = MediaQuery.sizeOf(context);
    final isCompact = screenSize.width < 600;

    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: isCompact ? 12 : 24,
        vertical: 24,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: screenSize.height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(isCompact ? 16 : 24),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Edit Expense Record (${resolved.code})',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _vendorController,
                  decoration: const InputDecoration(labelText: 'Vendor / Payee *'),
                  validator: (val) =>
                      val == null || val.trim().isEmpty ? 'Please enter a vendor name' : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: _category,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: categoryChoices
                      .map(
                        (c) => DropdownMenuItem(
                          value: c,
                          child: Text(c, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _category = v);
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _dateController,
                  decoration: InputDecoration(
                    labelText: 'Expense Date (YYYY-MM-DD) *',
                    suffixIcon: IconButton(
                      tooltip: 'Pick date',
                      icon: const Icon(Icons.calendar_today_outlined, size: 18),
                      onPressed: _pickDate,
                    ),
                  ),
                  validator: (val) => val == null || !isValidIsoCalendarDate(val.trim())
                      ? 'Use YYYY-MM-DD format'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _amountController,
                  keyboardType: decimals == 0
                      ? TextInputType.number
                      : const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: 'Amount (excl. tax, ${resolved.symbol}) *'),
                  validator: (val) {
                    if (val == null || parsePriceToUnits(val.trim(), decimals) <= 0) {
                      return 'Enter a valid amount greater than zero';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _taxController,
                  keyboardType: decimals == 0
                      ? TextInputType.number
                      : const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: 'Tax Amount (${resolved.symbol})'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesController,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Notes / Purpose'),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, receiptConstraints) {
                    final hasReceiptAttachment =
                        _receiptBase64.isNotEmpty || (!_receiptTouched && widget.expense.hasReceipt);
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: receiptConstraints.maxWidth),
                          child: OutlinedButton.icon(
                            onPressed: _pickReceipt,
                            icon: const Icon(Icons.attach_file, size: 16),
                            label: Text(
                              _receiptName.isNotEmpty
                                  ? 'Receipt: $_receiptName'
                                  : (hasReceiptAttachment
                                      ? 'Replace Attached Receipt'
                                      : 'Attach Receipt (Image/PDF)'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        if (hasReceiptAttachment)
                          TextButton.icon(
                            onPressed: () => setState(() {
                              _receiptBase64 = '';
                              _receiptName = '';
                              _receiptTouched = true;
                            }),
                            icon: Icon(Icons.close, size: 16, color: Theme.of(context).colorScheme.error),
                            label: Text('Remove', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () {
                          if (!_formKey.currentState!.validate()) return;
                          final amountCents = parsePriceToUnits(_amountController.text.trim(), decimals);
                          final taxCents = parsePriceToUnits(_taxController.text.trim(), decimals);
                          ref.read(expensesProvider.notifier).updateExpense(
                                id: widget.expense.id,
                                category: _category,
                                vendor: _vendorController.text.trim(),
                                amountCents: amountCents,
                                taxCents: taxCents,
                                expenseDate: _dateController.text.trim(),
                                notes: _notesController.text.trim(),
                                receiptBase64: _receiptBase64,
                                receiptName: _receiptName,
                                preserveExistingReceipt:
                                    !_receiptTouched && _receiptBase64.isEmpty && widget.expense.hasReceipt,
                                currencyCode: resolved.code,
                                currencyDecimals: resolved.decimals,
                              );
                          Navigator.of(context).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Expense updated successfully.')),
                          );
                        },
                        child: const Text(
                          'Update Expense',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
