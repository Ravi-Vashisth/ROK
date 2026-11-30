import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' hide Row;

import 'package:billing_app/app.dart';
import 'package:billing_app/core/database/database_provider.dart';
import 'package:billing_app/core/database/local_db.dart';
import 'package:billing_app/core/theme/app_theme.dart';
import 'package:billing_app/features/billing/presentation/widgets/offline_invoices_list.dart';
import 'package:billing_app/features/business_profile/presentation/business_profile_dialog.dart';
import 'package:billing_app/features/clients/models/client.dart';
import 'package:billing_app/features/clients/presentation/client_statement_dialog.dart';
import 'package:billing_app/features/clients/presentation/clients_tab.dart';
import 'package:billing_app/features/estimates/presentation/offline_estimates_list.dart';
import 'package:billing_app/features/expenses/presentation/expenses_tab.dart';
import 'package:billing_app/features/invoices/models/invoice_record.dart';
import 'package:billing_app/features/invoices/presentation/invoice_editor_screen.dart';
import 'package:billing_app/features/items/presentation/items_catalog_tab.dart';
import 'package:billing_app/features/payments/presentation/record_payment_dialog.dart';

Database _createSeededInMemoryDb({String themeMode = 'light'}) {
  final db = sqlite3.openInMemory();
  initializeLocalSchema(db);

  const nowIso = '2026-04-10T10:00:00Z';
  db.execute(
    "UPDATE business_profile SET theme_mode = ?, updated_at = ? WHERE id = 'default';",
    [themeMode, nowIso],
  );

  db.execute(
    '''
    INSERT INTO clients (id, name, email, phone, address, tax_id, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      'client-seed-1',
      'Acme Global Corp',
      'billing@acme.test',
      '+1 555 010 9988',
      '42 Market Street, San Francisco, CA',
      'US-EIN-123456',
      nowIso,
      nowIso,
    ],
  );

  db.execute(
    '''
    INSERT INTO invoices (
      id, client_id, invoice_number, subtotal_cents, tax_cents, total_cents,
      status, issue_date, due_date, payment_terms, currency_code, currency_symbol,
      currency_decimals, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      'inv-seed-1',
      'client-seed-1',
      'INV-0001',
      10000,
      1000,
      11000,
      'PENDING',
      '2026-04-01',
      '2026-04-15',
      'Net 15 Days',
      'USD',
      '\$',
      2,
      nowIso,
      nowIso,
    ],
  );

  db.execute(
    '''
    INSERT INTO invoice_items (
      id, invoice_id, description, sac_hsn, quantity, unit_price_cents,
      tax_rate_percentage, tax_cents, total_cents, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      'item-seed-1',
      'inv-seed-1',
      'Platform Architecture Advisory',
      '998314',
      1,
      10000,
      10,
      1000,
      10000,
      nowIso,
      nowIso,
    ],
  );

  db.execute(
    '''
    INSERT INTO estimates (
      id, client_id, estimate_number, subtotal_cents, tax_cents, total_cents,
      status, issue_date, expiry_date, currency_code, currency_symbol,
      currency_decimals, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      'est-seed-1',
      'client-seed-1',
      'EST-0001',
      25000,
      2500,
      27500,
      'PENDING',
      '2026-04-05',
      '2026-05-05',
      'USD',
      '\$',
      2,
      nowIso,
      nowIso,
    ],
  );

  db.execute(
    '''
    INSERT INTO expenses (
      id, category, vendor, amount_cents, tax_cents, expense_date, notes,
      currency_code, currency_decimals, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      'exp-seed-1',
      'Software',
      'Cloud Hosting Co',
      4500,
      0,
      '2026-04-03',
      'Monthly production server',
      'USD',
      2,
      nowIso,
      nowIso,
    ],
  );

  db.execute(
    '''
    INSERT INTO saved_items (
      id, title, sac_hsn, default_price_cents, description,
      currency_code, currency_decimals, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      'saved-seed-1',
      'Advisory Retainer',
      '998314',
      15000,
      'Monthly technical consultation',
      'USD',
      2,
      nowIso,
      nowIso,
    ],
  );

  db.execute(
    '''
    INSERT INTO saved_items (
      id, title, sac_hsn, default_price_cents, description,
      currency_code, currency_decimals, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
    [
      'saved-seed-jpy',
      'Tokyo Full-Stack Architecture Review',
      '998319',
      120000,
      'Cross-currency long catalog preset title validation',
      'JPY',
      0,
      nowIso,
      nowIso,
    ],
  );

  return db;
}

void main() {
  testWidgets(
    'DatabaseBootstrapApp renders explicit disk-error retry UI without silent in-memory fallback',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        DatabaseBootstrapApp(
          initialError: StateError('Simulated SQLite open failure'),
        ),
      );

      expect(find.text('Local Storage Unavailable'), findsOneWidget);
      expect(find.text('Retry Database Connection'), findsOneWidget);
      expect(find.textContaining('Simulated SQLite open failure'), findsOneWidget);
      expect(find.byIcon(Icons.storage_rounded), findsOneWidget);
    },
  );

  group('Responsive & 2.0x TextScaler Zero-Overflow Matrix', () {
    const viewports = <String, Size>{
      'compact_320x568': Size(320, 568),
      'desktop_1280x800': Size(1280, 800),
    };
    const themes = <String, String>{
      'light': 'light',
      'dark': 'dark',
    };

    for (final viewportEntry in viewports.entries) {
      for (final themeEntry in themes.entries) {
        testWidgets(
          'BillingDesktopApp (${viewportEntry.key}, ${themeEntry.key}, 2.0x textScale) renders Dashboard, Sales, Expenses, Settings with zero layout errors',
          (WidgetTester tester) async {
            final db = _createSeededInMemoryDb(themeMode: themeEntry.value);
            addTearDown(db.dispose);

            tester.view.physicalSize = viewportEntry.value;
            tester.view.devicePixelRatio = 1.0;
            tester.platformDispatcher.textScaleFactorTestValue = 2.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

            final capturedErrors = <FlutterErrorDetails>[];
            final previousOnError = FlutterError.onError;
            FlutterError.onError = (details) {
              capturedErrors.add(details);
            };
            addTearDown(() => FlutterError.onError = previousOnError);

            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  databaseProvider.overrideWithValue(db),
                ],
                child: const BillingDesktopApp(),
              ),
            );
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(
              capturedErrors,
              isEmpty,
              reason: 'Dashboard overflow/error on ${viewportEntry.key} (${themeEntry.key}): '
                  '${capturedErrors.map((e) => e.exceptionAsString()).join('; ')}',
            );

            final navType = viewportEntry.value.width >= 900 ? NavigationRail : NavigationBar;
            for (final tabLabel in const ['Sales', 'Expenses', 'Settings', 'Dashboard']) {
              final navTabFinder = find.descendant(
                of: find.byType(navType),
                matching: find.text(tabLabel),
              );
              expect(navTabFinder, findsOneWidget);
              await tester.tap(navTabFinder);
              await tester.pumpAndSettle();

              expect(tester.takeException(), isNull);
              expect(
                capturedErrors,
                isEmpty,
                reason: '$tabLabel overflow/error on ${viewportEntry.key} (${themeEntry.key}): '
                    '${capturedErrors.map((e) => e.exceptionAsString()).join('; ')}',
              );
            }
          },
        );
      }
    }

    const statementViewports = <String, Size>{
      'compact_320x568': Size(320, 568),
      'landscape_568x320': Size(568, 320),
      'desktop_1280x800': Size(1280, 800),
    };

    for (final viewportEntry in statementViewports.entries) {
      for (final themeEntry in themes.entries) {

        testWidgets(
          'ClientStatementDialog (${viewportEntry.key}, ${themeEntry.key}, 2.0x textScale) renders with zero overflow errors',
          (WidgetTester tester) async {
            final db = _createSeededInMemoryDb(themeMode: themeEntry.value);
            addTearDown(db.dispose);

            tester.view.physicalSize = viewportEntry.value;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            final capturedErrors = <FlutterErrorDetails>[];
            final previousOnError = FlutterError.onError;
            FlutterError.onError = (details) {
              capturedErrors.add(details);
            };
            addTearDown(() => FlutterError.onError = previousOnError);

            const seededClient = Client(
              id: 'client-seed-1',
              name: 'Acme Global Corp',
              email: 'billing@acme.test',
              phone: '+1 555 010 9988',
              address: '42 Market Street, San Francisco, CA',
              taxId: 'US-EIN-123456',
              createdAt: '2026-04-10T10:00:00Z',
            );

            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  databaseProvider.overrideWithValue(db),
                ],
                child: MaterialApp(
                  theme: AppTheme.lightTheme(),
                  darkTheme: AppTheme.darkTheme(),
                  themeMode: themeEntry.value == 'dark' ? ThemeMode.dark : ThemeMode.light,
                  home: MediaQuery(
                    data: MediaQueryData(
                      size: viewportEntry.value,
                      textScaler: const TextScaler.linear(2.0),
                    ),
                    child: const Scaffold(
                      body: Center(
                        child: ClientStatementDialog(client: seededClient),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.textContaining('Acme Global Corp'), findsWidgets);
            expect(tester.takeException(), isNull);
            expect(
              capturedErrors,
              isEmpty,
              reason: 'ClientStatementDialog error on ${viewportEntry.key} (${themeEntry.key}): '
                  '${capturedErrors.map((e) => e.exceptionAsString()).join('; ')}',
            );
          },
        );

      }
    }

    for (final viewportEntry in viewports.entries) {
      for (final themeEntry in themes.entries) {
        testWidgets(
          'ExpensesTab, ClientsTab, ItemsCatalogTab, OfflineEstimatesList, RecordPaymentDialog, BusinessProfileDialog (${viewportEntry.key}, ${themeEntry.key}, 2.0x textScale) render with zero overflow errors',
          (WidgetTester tester) async {
            final db = _createSeededInMemoryDb(themeMode: themeEntry.value);
            addTearDown(db.dispose);

            tester.view.physicalSize = viewportEntry.value;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            final capturedErrors = <FlutterErrorDetails>[];
            final previousOnError = FlutterError.onError;
            FlutterError.onError = (details) {
              capturedErrors.add(details);
            };
            addTearDown(() => FlutterError.onError = previousOnError);

            const seededInvoice = InvoiceRecord(
              id: 'inv-seed-1',
              clientId: 'client-seed-1',
              clientName: 'Acme Global Corp',
              invoiceNumber: 'INV-0001',
              subtotalCents: 10000,
              taxCents: 1000,
              totalCents: 11000,
              paidCents: 0,
              balanceDueCents: 11000,
              status: 'PENDING',
              issueDate: '2026-04-01',
              dueDate: '2026-04-15',
              paymentTerms: 'Net 15 Days',
              currencyCode: 'USD',
              currencySymbol: '\$',
              currencyDecimals: 2,
              createdAt: '2026-04-10T10:00:00Z',
            );

            final targets = <String, Widget>{
              'ExpensesTab': const Scaffold(body: ExpensesTab()),
              'ClientsTab': const Scaffold(body: ClientsTab()),
              'ItemsCatalogTab': const Scaffold(body: ItemsCatalogTab()),
              'OfflineEstimatesList': const Scaffold(body: OfflineEstimatesList()),
              'RecordPaymentDialog': const Scaffold(
                body: Center(child: RecordPaymentDialog(invoice: seededInvoice)),
              ),
              'BusinessProfileDialog': const Scaffold(
                body: Center(child: BusinessProfileDialog()),
              ),
            };

            for (final entry in targets.entries) {
              await tester.pumpWidget(
                ProviderScope(
                  overrides: [
                    databaseProvider.overrideWithValue(db),
                  ],
                  child: MaterialApp(
                    theme: AppTheme.lightTheme(),
                    darkTheme: AppTheme.darkTheme(),
                    themeMode: themeEntry.value == 'dark' ? ThemeMode.dark : ThemeMode.light,
                    home: MediaQuery(
                      data: MediaQueryData(
                        size: viewportEntry.value,
                        textScaler: const TextScaler.linear(2.0),
                      ),
                      child: entry.value,
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              expect(tester.takeException(), isNull, reason: '${entry.key} threw exception');
              expect(
                capturedErrors,
                isEmpty,
                reason: '${entry.key} overflow/error on ${viewportEntry.key} (${themeEntry.key}): '
                    '${capturedErrors.map((e) => e.exceptionAsString()).join('; ')}',
              );
            }
          },
        );
      }
    }
  });

  testWidgets(
    'InvoiceEditorScreen deleting middle line item preserves exact remaining row descriptions and prices',
    (WidgetTester tester) async {
      final db = _createSeededInMemoryDb();
      addTearDown(db.dispose);

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: InvoiceEditorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final addItemBtn = find.text('Add Line Item');
      await tester.ensureVisible(addItemBtn);
      await tester.tap(addItemBtn);
      await tester.pumpAndSettle();
      await tester.ensureVisible(addItemBtn);
      await tester.tap(addItemBtn);
      await tester.pumpAndSettle();

      final descFields = find.widgetWithText(TextFormField, 'Description *');
      final priceFields = find.widgetWithText(TextFormField, 'Price (\$)');
      expect(descFields, findsNWidgets(3));
      expect(priceFields, findsNWidgets(3));

      await tester.ensureVisible(descFields.at(0));
      await tester.enterText(descFields.at(0), 'Alpha Design');
      await tester.enterText(priceFields.at(0), '111.00');

      await tester.ensureVisible(descFields.at(1));
      await tester.enterText(descFields.at(1), 'Beta Middle Row');
      await tester.enterText(priceFields.at(1), '222.00');

      await tester.ensureVisible(descFields.at(2));
      await tester.enterText(descFields.at(2), 'Gamma Delivery');
      await tester.enterText(priceFields.at(2), '333.00');
      await tester.pumpAndSettle();

      // Delete the middle row (index 1)
      final deleteButtons = find.byIcon(Icons.delete_outline);
      expect(deleteButtons, findsNWidgets(3));
      await tester.ensureVisible(deleteButtons.at(1));
      await tester.tap(deleteButtons.at(1));
      await tester.pumpAndSettle();

      final remainingDescFields = find.widgetWithText(TextFormField, 'Description *');
      final remainingPriceFields = find.widgetWithText(TextFormField, 'Price (\$)');
      expect(remainingDescFields, findsNWidgets(2));
      expect(remainingPriceFields, findsNWidgets(2));

      expect(find.text('Beta Middle Row'), findsNothing);
      expect(find.text('222.00'), findsNothing);

      expect(
        tester.widget<TextFormField>(remainingDescFields.at(0)).initialValue,
        'Alpha Design',
      );
      expect(find.text('Alpha Design'), findsWidgets);
      expect(find.text('111.00'), findsOneWidget);
      expect(find.text('Gamma Delivery'), findsWidgets);
      expect(find.text('333.00'), findsOneWidget);
    },
  );

  testWidgets(
    'OfflineInvoicesList expanded breakdown displays discount and regional CGST/SGST tax split lines cleanly',
    (WidgetTester tester) async {
      final db = _createSeededInMemoryDb();
      addTearDown(db.dispose);

      // Update seeded invoice to a discounted India Intra-State GST invoice:
      // Subtotal $100.00 (10000), 10% Discount -$10.00 (1000), Net $90.00 (9000),
      // 18% GST $16.20 (1620 -> CGST $8.10 + SGST $8.10), Total $106.20 (10620).
      db.execute(
        '''
        UPDATE invoices
        SET discount_type = 'percent',
            discount_value = 10,
            discount_cents = 1000,
            tax_mode = 'in_intra',
            tax_cents = 1620,
            total_cents = 10620
        WHERE id = 'inv-seed-1'
        ''',
      );

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: OfflineInvoicesList(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Expand invoice breakdown row
      await tester.tap(find.text('INV-0001'));
      await tester.pumpAndSettle();

      expect(find.text('Discount (10%):'), findsOneWidget);
      expect(find.text('-\$10.00'), findsOneWidget);
      expect(find.text('CGST (50% Split):'), findsOneWidget);
      expect(find.text('SGST (50% Split):'), findsOneWidget);
      expect(find.text('\$8.10'), findsNWidgets(2));
      expect(find.text('\$106.20'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'InvoiceEditorScreen blocks silent minor-unit copy for cross-currency JPY preset into USD document and requires conversion',
    (WidgetTester tester) async {
      final db = _createSeededInMemoryDb();
      addTearDown(db.dispose);

      const nowIso = '2026-04-10T10:00:00Z';
      db.execute(
        '''
        INSERT INTO saved_items (
          id, title, sac_hsn, default_price_cents, currency_code, currency_decimals, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        ['si-jpy-1', 'Tokyo Onsite Workshop', '998314', 50000, 'JPY', 0, nowIso, nowIso],
      );

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: InvoiceEditorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final presetDropdown = find.text('Select preset item...');
      await tester.ensureVisible(presetDropdown);
      await tester.tap(presetDropdown);
      await tester.pumpAndSettle();

      final jpyOption = find.textContaining('Tokyo Onsite Workshop').last;
      await tester.tap(jpyOption);
      await tester.pumpAndSettle();

      // Conversion guard dialog must appear instead of copying 50000 -> $500.00
      expect(find.textContaining('Currency Mismatch (JPY'), findsOneWidget);
      expect(find.text('500.00'), findsNothing);

      final convertedField = find.widgetWithText(TextFormField, 'Converted Unit Price (USD \$) *');
      expect(convertedField, findsOneWidget);
      await tester.enterText(convertedField, '350.00');
      await tester.tap(find.text('Convert & Add Item'));
      await tester.pumpAndSettle();

      expect(find.text('Tokyo Onsite Workshop'), findsWidgets);
      expect(find.text('350.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'InvoiceEditorScreen renders VND, CLP, and unknown legacy currency codes without DropdownButtonFormField crash',
    (WidgetTester tester) async {
      for (final cur in const [
        {'code': 'VND', 'sym': '₫', 'dec': 0},
        {'code': 'CLP', 'sym': 'CLP', 'dec': 0},
        {'code': 'XYZ', 'sym': 'XYZ', 'dec': 2},
      ]) {
        final db = _createSeededInMemoryDb();
        addTearDown(db.dispose);
        db.execute(
          "UPDATE business_profile SET currency_code = ?, currency_symbol = ?, currency_decimals = ? WHERE id = 'default';",
          [cur['code'], cur['sym'], cur['dec']],
        );

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: InvoiceEditorScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.textContaining(cur['code'] as String), findsWidgets);
      }
    },
  );

  testWidgets(
    'InvoiceEditorScreen blocks saving when a priced row has a blank description',
    (WidgetTester tester) async {
      final db = _createSeededInMemoryDb();
      addTearDown(db.dispose);

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: InvoiceEditorScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final clientSearch = find.widgetWithText(TextField, 'Search Client by Name, Email or Tax ID...');
      await tester.ensureVisible(clientSearch);
      await tester.tap(clientSearch);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Acme Global Corp').last);
      await tester.pumpAndSettle();

      final priceField = find.widgetWithText(TextFormField, 'Price (\$)').first;
      await tester.ensureVisible(priceField);
      await tester.enterText(priceField, '250.00');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save & Issue Invoice'));
      await tester.pumpAndSettle();

      expect(
        find.text('Every priced line item must have a description (or remove the row).'),
        findsOneWidget,
      );
      final count = db.select('SELECT COUNT(*) AS cnt FROM invoices;').first['cnt'] as int;
      expect(count, equals(1));
    },
  );

  testWidgets(
    'Narrow desktop (960x720) BillingDesktopApp Sales ledger falls back to compact menu with zero overflow',
    (WidgetTester tester) async {
      final db = _createSeededInMemoryDb();
      addTearDown(db.dispose);

      tester.view.physicalSize = const Size(960, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final capturedErrors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) => capturedErrors.add(details);
      addTearDown(() => FlutterError.onError = previousOnError);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const BillingDesktopApp(),
        ),
      );
      await tester.pumpAndSettle();

      final salesTab = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Sales'),
      );
      await tester.tap(salesTab);
      await tester.pumpAndSettle();

      expect(find.text('INV-0001'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(capturedErrors, isEmpty);
    },
  );

  testWidgets(
    'ExpensesTab edit dialog exposes Remove button for existing receipt and clears receipt on update',
    (WidgetTester tester) async {
      final db = _createSeededInMemoryDb();
      addTearDown(db.dispose);

      db.execute(
        "UPDATE expenses SET receipt_base64 = ?, receipt_name = ? WHERE id = 'exp-seed-1';",
        ['data:image/png;base64,iVBORw0KGgo=', 'receipt.png'],
      );

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: Scaffold(body: ExpensesTab())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Edit Expense').first);
      await tester.pumpAndSettle();

      final removeBtn = find.text('Remove');
      expect(removeBtn, findsOneWidget);
      await tester.tap(removeBtn);
      await tester.pumpAndSettle();

      expect(find.text('Remove'), findsNothing);
      await tester.tap(find.text('Update Expense'));
      await tester.pumpAndSettle();

      final row = db
          .select("SELECT receipt_base64, receipt_name FROM expenses WHERE id = 'exp-seed-1';")
          .first;
      expect(row['receipt_base64'], equals(''));
      expect(row['receipt_name'], equals(''));
    },
  );
}
