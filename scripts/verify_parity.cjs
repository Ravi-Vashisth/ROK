const fs = require('fs');
const path = require('path');

const rootDir = path.join(__dirname, '..');
const libDir = path.join(rootDir, 'lib');
const featuresDir = path.join(libDir, 'features');
const testDir = path.join(rootDir, 'test');
const srcDir = path.join(rootDir, 'src');
const appFile = path.join(srcDir, 'App.tsx');

function walkFiles(dir, extFilter, excludeNames = new Set()) {
  const results = [];
  if (!fs.existsSync(dir)) return results;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const fullPath = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      results.push(...walkFiles(fullPath, extFilter, excludeNames));
    } else if (
      entry.name.endsWith(extFilter) &&
      !excludeNames.has(entry.name)
    ) {
      results.push(fullPath);
    }
  }
  return results;
}

function verifyTabsAndFeatures() {
  console.log('Verifying Feature & Tab Parity...');
  const flutterFeatures = [
    'dashboard',
    'invoices',
    'estimates',
    'expenses',
    'clients',
    'settings',
    'business_profile',
    'items',
    'payments',
  ];
  const reactTabs = ['Dashboard', 'Sales', 'Expenses', 'Settings'];

  for (const feature of flutterFeatures) {
    if (!fs.existsSync(path.join(featuresDir, feature))) {
      throw new Error(`Missing Flutter feature directory: lib/features/${feature}`);
    }
  }

  if (!fs.existsSync(appFile)) {
    throw new Error('Missing React entry file: src/App.tsx');
  }
  const appContent = fs.readFileSync(appFile, 'utf8');
  for (const tab of reactTabs) {
    if (!appContent.includes(tab)) {
      throw new Error(`Missing React primary tab reference in src/App.tsx: ${tab}`);
    }
  }
  console.log('Features and tabs verified successfully.');
}

function verifyModels() {
  console.log('Verifying Model Parity...');
  const reactFiles = [
    ...walkFiles(srcDir, '.tsx', new Set(['modularFiles.ts'])),
    ...walkFiles(srcDir, '.ts', new Set(['modularFiles.ts'])),
  ];
  const reactCombined = reactFiles
    .map((filePath) => fs.readFileSync(filePath, 'utf8'))
    .join('\n');

  const models = {
    Invoice: ['invoices/models/invoice_record.dart', 'interface InvoiceRecord'],
    Estimate: ['estimates/models/estimate_record.dart', 'interface StoredEstimateRecord'],
    Expense: ['expenses/models/expense_record.dart', 'interface ExpenseRecord'],
    Client: ['clients/models/client.dart', 'interface Client'],
    SavedItem: ['items/models/saved_item.dart', 'interface StoredItem'],
  };

  for (const [name, [flutterRelPath, reactSignature]] of Object.entries(models)) {
    const flutterPath = path.join(featuresDir, flutterRelPath);
    if (!fs.existsSync(flutterPath)) {
      throw new Error(`Missing Flutter model (${name}): lib/features/${flutterRelPath}`);
    }
    if (!reactCombined.includes(reactSignature)) {
      throw new Error(
        `Missing React model definition for ${name} (expected "${reactSignature}" across src/ excluding modularFiles.ts)`
      );
    }
  }
  console.log('Models verified successfully.');
}

function verifyDartImports() {
  console.log('Verifying Dart Package Import Hygiene...');
  const dartFiles = [...walkFiles(libDir, '.dart'), ...walkFiles(testDir, '.dart')];
  const violations = [];

  for (const filePath of dartFiles) {
    const relFile = path.relative(rootDir, filePath).replace(/\\/g, '/');
    const lines = fs.readFileSync(filePath, 'utf8').split(/\r?\n/);
    lines.forEach((line, idx) => {
      const match = line.match(/^\s*(?:import|export|part)\s+['"]([^'"]+)['"]/);
      if (!match) return;
      const target = match[1];
      if (!target.startsWith('dart:') && !target.startsWith('package:')) {
        violations.push(`${relFile}:${idx + 1} uses relative import "${target}"`);
        return;
      }
      if (target.startsWith('package:billing_app/')) {
        const targetRelPath = target.slice('package:billing_app/'.length);
        const resolved = path.join(libDir, targetRelPath);
        if (!fs.existsSync(resolved)) {
          violations.push(`${relFile}:${idx + 1} references missing package file "${target}"`);
        }
      }
    });
  }

  if (violations.length > 0) {
    throw new Error(
      `Dart import hygiene violations (${violations.length}):\n  - ${violations.join('\n  - ')}`
    );
  }
  console.log(`Verified ${dartFiles.length} Dart files with 0 relative or broken imports.`);
}

function verifyOfflineAssets() {
  console.log('Verifying Offline PDF Font Assets...');
  const requiredFonts = [
    'assets/fonts/DejaVuSans.ttf',
    'assets/fonts/DejaVuSans-Bold.ttf',
    'assets/fonts/NotoSansArabic-Regular.ttf',
    'assets/fonts/NotoSansDevanagari-Regular.ttf',
    'assets/fonts/NotoSansHebrew-Regular.ttf',
    'assets/fonts/NotoSansThai-Regular.ttf',
  ];
  for (const fontRelPath of requiredFonts) {
    if (!fs.existsSync(path.join(rootDir, fontRelPath))) {
      throw new Error(`Missing required offline font asset: ${fontRelPath}`);
    }
  }
  console.log('Offline assets verified successfully.');
}

function verifyOrphanFilesAndSecurityGuards() {
  console.log('Verifying Orphan Cleanup & Upload Validation Guards...');
  const libDartFiles = walkFiles(libDir, '.dart');
  for (const filePath of libDartFiles) {
    if (path.basename(filePath) === 'expense_drawer.dart') {
      const rel = path.relative(rootDir, filePath).replace(/\\/g, '/');
      throw new Error(`Unused orphan file detected (must remain deleted): ${rel}`);
    }
  }

  const settingsTabPath = path.join(srcDir, 'components', 'settings', 'SettingsTab.tsx');
  if (!fs.existsSync(settingsTabPath)) {
    throw new Error('Missing React settings component: src/components/settings/SettingsTab.tsx');
  }
  const settingsContent = fs.readFileSync(settingsTabPath, 'utf8');
  if (!settingsContent.includes('validateUploadedFileBytes')) {
    throw new Error(
      'Missing upload security guard: src/components/settings/SettingsTab.tsx must call validateUploadedFileBytes'
    );
  }
  console.log('Orphan cleanup and upload security guards verified successfully.');
}

function verifyP0HardeningInvariants() {
  console.log('Verifying P0 Data Safety & Parity Invariants...');
  const localDbContent = fs.readFileSync(path.join(libDir, 'core', 'database', 'local_db.dart'), 'utf8');
  if (!localDbContent.includes('getApplicationSupportDirectory') || !localDbContent.includes('migrateLegacyDatabaseFile')) {
    throw new Error('P0 invariant violation: local_db.dart must store DB in ApplicationSupportDirectory with migrateLegacyDatabaseFile.');
  }

  const expensesProviderContent = fs.readFileSync(
    path.join(featuresDir, 'expenses', 'providers', 'expenses_provider.dart'),
    'utf8'
  );
  if (
    !expensesProviderContent.includes('fromSummaryRow') ||
    !expensesProviderContent.includes('getExpenseReceiptBase64')
  ) {
    throw new Error('P0 invariant violation: expenses_provider.dart must use metadata-only projection + lazy getExpenseReceiptBase64.');
  }

  const dartMoney = fs.readFileSync(path.join(libDir, 'core', 'utils', 'money_utils.dart'), 'utf8');
  const tsBilling = fs.readFileSync(path.join(srcDir, 'billingRules.ts'), 'utf8');
  if (!dartMoney.includes('checkCatalogPresetCurrency') || !tsBilling.includes('checkCatalogPresetCurrency')) {
    throw new Error('P0 invariant violation: both money_utils.dart and billingRules.ts must define checkCatalogPresetCurrency.');
  }

  const breakdownContent = fs.readFileSync(
    path.join(featuresDir, 'billing', 'presentation', 'widgets', 'offline_invoices_list.dart'),
    'utf8'
  );
  if (!breakdownContent.includes('resolveRegionalTaxBreakdown')) {
    throw new Error('P0 invariant violation: offline_invoices_list.dart must render regional tax splits via resolveRegionalTaxBreakdown.');
  }
  console.log('P0 invariants verified successfully.');
}

function verifyP1HardeningInvariants() {
  console.log('Verifying P1 PDF, 320px Layout, SQLite & Packaging Invariants...');
  const pubspecContent = fs.readFileSync(path.join(rootDir, 'pubspec.yaml'), 'utf8');
  if (!pubspecContent.includes('sqlite3_flutter_libs: ^0.5.25')) {
    throw new Error('P1 invariant violation: pubspec.yaml must use sqlite3_flutter_libs: ^0.5.25 for 16KB ELF alignment.');
  }

  const localDbContent = fs.readFileSync(path.join(libDir, 'core', 'database', 'local_db.dart'), 'utf8');
  if (!localDbContent.includes('PRAGMA busy_timeout = 5000')) {
    throw new Error('P1 invariant violation: local_db.dart must configure PRAGMA busy_timeout = 5000.');
  }

  const pdfServiceContent = fs.readFileSync(
    path.join(featuresDir, 'billing', 'services', 'invoice_pdf_service.dart'),
    'utf8'
  );
  if (
    !pdfServiceContent.includes('fontFallback:') ||
    !pdfServiceContent.includes('buildPrintableDocumentHtml') ||
    !pdfServiceContent.includes('businessProfile.phone')
  ) {
    throw new Error('P1 invariant violation: invoice_pdf_service.dart must load fontFallback, buildPrintableDocumentHtml, and include estimate phone/address/SAC.');
  }

  const printModalContent = fs.readFileSync(
    path.join(srcDir, 'components', 'common', 'PrintPreviewModal.tsx'),
    'utf8'
  );
  if (printModalContent.includes('!isQuote && <th className="py-2 px-2">SAC / HSN</th>')) {
    throw new Error('P1 invariant violation: PrintPreviewModal.tsx must display SAC / HSN column on estimates for parity with Flutter PDF.');
  }

  const itemsTabContent = fs.readFileSync(
    path.join(featuresDir, 'items', 'presentation', 'items_catalog_tab.dart'),
    'utf8'
  );
  const dashboardTabContent = fs.readFileSync(
    path.join(featuresDir, 'dashboard', 'presentation', 'dashboard_tab.dart'),
    'utf8'
  );
  if (itemsTabContent.includes('ListTile(') || dashboardTabContent.includes('ListTile(')) {
    throw new Error('P1 invariant violation: items_catalog_tab.dart and dashboard_tab.dart must use wrapping Column/Wrap cards instead of rigid ListTile(trailing:).');
  }

  const editorContent = fs.readFileSync(
    path.join(featuresDir, 'invoices', 'presentation', 'invoice_editor_screen.dart'),
    'utf8'
  );
  if (!editorContent.includes('parsed < 1')) {
    throw new Error('P1 invariant violation: invoice_editor_screen.dart must clamp line item quantity >= 1.');
  }
  console.log('P1 invariants verified successfully.');
}

function verifyP2CurrencyAndCleanupInvariants() {
  console.log('Verifying P2 Currency Centralization, Estimates Pagination, QR Guards & Cleanup...');
  const dartMoney = fs.readFileSync(path.join(libDir, 'core', 'utils', 'money_utils.dart'), 'utf8');
  const tsBilling = fs.readFileSync(path.join(srcDir, 'billingRules.ts'), 'utf8');
  if (
    !dartMoney.includes('supportedCurrencies') ||
    !dartMoney.includes("code: 'VND'") ||
    !dartMoney.includes("code: 'CLP'") ||
    !tsBilling.includes('SUPPORTED_CURRENCIES') ||
    !tsBilling.includes("code: 'VND'") ||
    !tsBilling.includes("code: 'CLP'")
  ) {
    throw new Error('P2 invariant violation: both money_utils.dart and billingRules.ts must define supported currencies including VND and CLP.');
  }

  for (const dartFile of [
    'features/invoices/presentation/invoice_editor_screen.dart',
    'features/business_profile/presentation/business_profile_dialog.dart',
  ]) {
    const content = fs.readFileSync(path.join(libDir, dartFile), 'utf8');
    if (!content.includes('supportedCurrencies')) {
      throw new Error(`P2 invariant violation: lib/${dartFile} must consume centralized supportedCurrencies.`);
    }
  }

  for (const tsxFile of [
    'components/invoices/InvoiceEditorScreen.tsx',
    'components/business_profile/BusinessProfileDialog.tsx',
    'components/settings/SettingsTab.tsx',
  ]) {
    const content = fs.readFileSync(path.join(srcDir, tsxFile), 'utf8');
    if (!content.includes('SUPPORTED_CURRENCIES')) {
      throw new Error(`P2 invariant violation: src/${tsxFile} must consume centralized SUPPORTED_CURRENCIES.`);
    }
  }

  const estimatesListContent = fs.readFileSync(
    path.join(srcDir, 'components', 'estimates', 'OfflineEstimatesList.tsx'),
    'utf8'
  );
  if (!estimatesListContent.includes('LEDGER_THRESHOLD')) {
    throw new Error('P2 invariant violation: OfflineEstimatesList.tsx must paginate lists exceeding 60 records.');
  }

  const settingsTabContent = fs.readFileSync(
    path.join(srcDir, 'components', 'settings', 'SettingsTab.tsx'),
    'utf8'
  );
  if (!settingsTabContent.includes('isMediaPointer') || !settingsTabContent.includes('getMedia')) {
    throw new Error('P2 invariant violation: SettingsTab.tsx must resolve idb:// media pointers for previews.');
  }

  const printModalContent = fs.readFileSync(
    path.join(srcDir, 'components', 'common', 'PrintPreviewModal.tsx'),
    'utf8'
  );
  const pdfServiceContent = fs.readFileSync(
    path.join(featuresDir, 'billing', 'services', 'invoice_pdf_service.dart'),
    'utf8'
  );
  if (!printModalContent.includes('!isDraft') || !pdfServiceContent.includes('else if (invoice.isDraft)')) {
    throw new Error('P2 invariant violation: both PrintPreviewModal.tsx and invoice_pdf_service.dart must suppress live QR on DRAFT/VOID.');
  }

  for (const obsoletePath of [
    'src/modularFiles.ts',
    'scripts/apply_sprint3_app.js',
    'scripts/apply_sprint4_app.js',
    'scripts/generate_modular_files.js',
  ]) {
    if (fs.existsSync(path.join(rootDir, obsoletePath))) {
      throw new Error(`P2 cleanup violation: dead scaffolding file ${obsoletePath} must remain deleted.`);
    }
  }
  console.log('P2 currency, pagination, QR guard & cleanup invariants verified successfully.');
}

try {
  verifyTabsAndFeatures();
  verifyModels();
  verifyDartImports();
  verifyOfflineAssets();
  verifyOrphanFilesAndSecurityGuards();
  verifyP0HardeningInvariants();
  verifyP1HardeningInvariants();
  verifyP2CurrencyAndCleanupInvariants();
  console.log('Parity check passed.');
} catch (err) {
  console.error('Parity check failed:', err.message);
  process.exit(1);
}
