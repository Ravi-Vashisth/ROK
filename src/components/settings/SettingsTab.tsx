import React, { useState, useRef, useEffect } from 'react';
import {
  Settings,
  Building,
  Package,
  CreditCard,
  Database,
  Save,
  Image,
  PenTool,
  CheckCircle2,
  Trash2,
  Download,
  Upload,
} from 'lucide-react';
import {
  MAX_ATTACHMENT_SIZE_BYTES,
  SUPPORTED_CURRENCIES,
  TAX_MODE_LABELS,
  TaxMode,
  currencySymbolForCode,
  findCurrencyPreset,
  getCurrencyDecimals,
  getRegionalTaxIdLabel,
  normalizeTaxMode,
  validateUploadedFileBytes,
} from '../../billingRules';
import { extractMediaKey, getMedia, isMediaPointer } from '../../mediaStore';
import { ItemsCatalogTab } from '../items/ItemsCatalogTab';

interface SettingsTabProps {
  isDarkMode: boolean;
  businessProfile: any;
  savedItems: any[];
  currencyCode?: string;
  currencySymbol: string;
  formatMoney: (cents: number) => string;
  parsePriceToCents: (val: string) => number;
  initialSubTab?: number;
  onSaveProfile: (profileData: any) => void;
  onAddItem: (itemData: any) => void;
  onUpdateItem?: (id: string, itemData: any) => void;
  onDeleteItem: (item: any) => void;
  onExportDatabase?: () => void;
  onRestoreDatabase: (file: File) => void;
  onNotify?: (message: string, isError?: boolean) => void;
}

export const SettingsTab: React.FC<SettingsTabProps> = ({
  isDarkMode,
  businessProfile,
  savedItems,
  currencyCode: propCurrencyCode,
  currencySymbol,
  formatMoney,
  parsePriceToCents,
  initialSubTab = 0,
  onSaveProfile,
  onAddItem,
  onUpdateItem,
  onDeleteItem,
  onExportDatabase,
  onRestoreDatabase,
  onNotify,
}) => {
  const [activeSubTab, setActiveSubTab] = useState<number>(initialSubTab);

  // Business Profile Form State
  const [businessName, setBusinessName] = useState<string>(businessProfile.business_name || '');
  const [email, setEmail] = useState<string>(businessProfile.email || '');
  const [phone, setPhone] = useState<string>(businessProfile.phone || '');
  const [address, setAddress] = useState<string>(businessProfile.address || '');
  const [taxId, setTaxId] = useState<string>(businessProfile.tax_id || '');
  const [currencyCode, setCurrencyCode] = useState<string>(businessProfile.currency_code || 'USD');
  const [defaultTaxMode, setDefaultTaxMode] = useState<TaxMode>(
    normalizeTaxMode(businessProfile.default_tax_mode)
  );
  const [defaultPstRatePercentage, setDefaultPstRatePercentage] = useState<string>(
    String(businessProfile.default_pst_rate_percentage ?? 7)
  );
  const [paymentDetails, setPaymentDetails] = useState<string>(businessProfile.payment_details || '');
  const [paymentQrPayload, setPaymentQrPayload] = useState<string>(businessProfile.payment_qr_payload || '');
  const [invoicePrefix, setInvoicePrefix] = useState<string>(businessProfile.invoice_prefix || 'INV-');
  const [estimatePrefix, setEstimatePrefix] = useState<string>(businessProfile.estimate_prefix || 'EST-');
  const [nextInvoiceNumber, setNextInvoiceNumber] = useState<string>(
    String(Math.max(1, Number(businessProfile.next_invoice_number) || 1))
  );
  const [defaultTerms, setDefaultTerms] = useState<string>(businessProfile.default_terms || '');
  const [defaultNotes, setDefaultNotes] = useState<string>(businessProfile.default_notes || '');
  const [logoBase64, setLogoBase64] = useState<string>(businessProfile.logo_base64 || '');
  const [signatureBase64, setSignatureBase64] = useState<string>(businessProfile.signature_base64 || '');
  const [resolvedLogoUrl, setResolvedLogoUrl] = useState<string>('');
  const [resolvedSignatureUrl, setResolvedSignatureUrl] = useState<string>('');

  const [uploadError, setUploadError] = useState<string>('');
  const [profileError, setProfileError] = useState<string>('');

  useEffect(() => {
    setBusinessName(businessProfile.business_name || '');
    setEmail(businessProfile.email || '');
    setPhone(businessProfile.phone || '');
    setAddress(businessProfile.address || '');
    setTaxId(businessProfile.tax_id || '');
    setCurrencyCode(businessProfile.currency_code || 'USD');
    setDefaultTaxMode(normalizeTaxMode(businessProfile.default_tax_mode));
    setDefaultPstRatePercentage(String(businessProfile.default_pst_rate_percentage ?? 7));
    setPaymentDetails(businessProfile.payment_details || '');
    setPaymentQrPayload(businessProfile.payment_qr_payload || '');
    setInvoicePrefix(businessProfile.invoice_prefix || 'INV-');
    setEstimatePrefix(businessProfile.estimate_prefix || 'EST-');
    setNextInvoiceNumber(String(Math.max(1, Number(businessProfile.next_invoice_number) || 1)));
    setDefaultTerms(businessProfile.default_terms || '');
    setDefaultNotes(businessProfile.default_notes || '');
    setLogoBase64(businessProfile.logo_base64 || '');
    setSignatureBase64(businessProfile.signature_base64 || '');
  }, [businessProfile]);

  useEffect(() => {
    let cancelled = false;
    if (!logoBase64) {
      setResolvedLogoUrl('');
      return () => {
        cancelled = true;
      };
    }
    if (!isMediaPointer(logoBase64)) {
      setResolvedLogoUrl(logoBase64);
      return () => {
        cancelled = true;
      };
    }
    setResolvedLogoUrl('');
    getMedia(extractMediaKey(logoBase64))
      .then((loaded) => {
        if (!cancelled) setResolvedLogoUrl(loaded || '');
      })
      .catch(() => {
        if (!cancelled) setResolvedLogoUrl('');
      });
    return () => {
      cancelled = true;
    };
  }, [logoBase64]);

  useEffect(() => {
    let cancelled = false;
    if (!signatureBase64) {
      setResolvedSignatureUrl('');
      return () => {
        cancelled = true;
      };
    }
    if (!isMediaPointer(signatureBase64)) {
      setResolvedSignatureUrl(signatureBase64);
      return () => {
        cancelled = true;
      };
    }
    setResolvedSignatureUrl('');
    getMedia(extractMediaKey(signatureBase64))
      .then((loaded) => {
        if (!cancelled) setResolvedSignatureUrl(loaded || '');
      })
      .catch(() => {
        if (!cancelled) setResolvedSignatureUrl('');
      });
    return () => {
      cancelled = true;
    };
  }, [signatureBase64]);

  const logoInputRef = useRef<HTMLInputElement>(null);
  const signatureInputRef = useRef<HTMLInputElement>(null);
  const backupInputRef = useRef<HTMLInputElement>(null);

  const handleFileUpload = async (e: React.ChangeEvent<HTMLInputElement>, type: 'logo' | 'signature') => {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;

    if (file.size === 0) {
      const msg = 'Selected file is empty (0 bytes).';
      setUploadError(msg);
      onNotify?.(msg, true);
      return;
    }
    if (file.size > MAX_ATTACHMENT_SIZE_BYTES) {
      const limitMb = Math.floor(MAX_ATTACHMENT_SIZE_BYTES / (1024 * 1024));
      const msg = `File exceeds maximum allowed size of ${limitMb} MB.`;
      setUploadError(msg);
      onNotify?.(msg, true);
      return;
    }

    try {
      const buffer = await file.arrayBuffer();
      const validation = validateUploadedFileBytes({
        bytes: new Uint8Array(buffer),
        filename: file.name,
        allowPdf: false,
      });
      if (!validation.isValid || !validation.mimeType) {
        const msg = validation.errorMessage || 'Invalid image selected.';
        setUploadError(msg);
        onNotify?.(msg, true);
        return;
      }

      const reader = new FileReader();
      reader.onload = (uploadEvent) => {
        const result = uploadEvent.target?.result;
        if (typeof result === 'string') {
          const commaIdx = result.indexOf(',');
          const payload = commaIdx >= 0 ? result.slice(commaIdx + 1) : result;
          const normalizedDataUri = `data:${validation.mimeType};base64,${payload}`;
          if (type === 'logo') setLogoBase64(normalizedDataUri);
          else setSignatureBase64(normalizedDataUri);
          setUploadError('');
        }
      };
      reader.readAsDataURL(file);
    } catch {
      const msg = 'Unable to read selected image file.';
      setUploadError(msg);
      onNotify?.(msg, true);
    }
  };

  const handleSaveProfileSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const trimmedInvPrefix = invoicePrefix.trim();
    const trimmedEstPrefix = estimatePrefix.trim();
    const nextNumRaw = nextInvoiceNumber.trim();
    const parsedNextNum = /^\d+$/.test(nextNumRaw) ? Number.parseInt(nextNumRaw, 10) : NaN;

    if (!businessName.trim()) {
      setProfileError('Legal Business Name is required.');
      return;
    }
    if (!trimmedInvPrefix) {
      setProfileError('Invoice Prefix cannot be empty.');
      return;
    }
    if (!trimmedEstPrefix) {
      setProfileError('Estimate Prefix cannot be empty.');
      return;
    }
    if (!Number.isInteger(parsedNextNum) || parsedNextNum < 1) {
      setProfileError('Next Invoice Number must be a whole number >= 1.');
      return;
    }
    setProfileError('');

    const sym = currencySymbolForCode(currencyCode);
    const parsedPst = Math.min(100, Math.max(0, Math.round(Number(defaultPstRatePercentage) || 0)));

    onSaveProfile({
      ...businessProfile,
      business_name: businessName.trim(),
      email,
      phone,
      address,
      tax_id: taxId,
      currency_code: currencyCode,
      currency_symbol: sym,
      currency_decimals: getCurrencyDecimals(currencyCode),
      default_tax_mode: defaultTaxMode,
      default_pst_rate_percentage: defaultTaxMode === 'ca_dual' ? parsedPst : 0,
      invoice_prefix: trimmedInvPrefix,
      estimate_prefix: trimmedEstPrefix,
      next_invoice_number: parsedNextNum,
      payment_details: paymentDetails,
      payment_qr_payload: paymentQrPayload.trim(),
      default_terms: defaultTerms,
      default_notes: defaultNotes,
      logo_base64: logoBase64,
      signature_base64: signatureBase64,
    });
    onNotify?.('Business settings and branding updated successfully!');
  };

  const handleRestoreFileChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (file) {
      onRestoreDatabase(file);
      e.target.value = '';
    }
  };

  return (
    <div className="space-y-6">
      {/* Header & 4-SubTab Segmented Control */}
      <div className={`p-6 rounded-xl border flex flex-col min-[900px]:flex-row min-[900px]:items-center justify-between gap-4 ${isDarkMode ? 'bg-[#0F172A] border-slate-800' : 'bg-white border-slate-200'}`}>
        <div>
          <h2 className="text-xl font-bold tracking-tight">Application Settings & System Preferences</h2>
          <p className="text-xs text-slate-500 mt-0.5">Manage business profile, item catalog, payment methods, and local database backups</p>
        </div>

        <div className={`inline-flex p-1 rounded-xl border self-start min-[900px]:self-auto max-w-full overflow-x-auto ${isDarkMode ? 'bg-slate-900 border-slate-800' : 'bg-slate-100 border-slate-200'}`}>
          <button
            onClick={() => setActiveSubTab(0)}
            className={`px-3 py-1.5 rounded-lg text-xs font-bold transition flex items-center gap-1.5 cursor-pointer whitespace-nowrap ${
              activeSubTab === 0
                ? 'accent-tab-active shadow-xs'
                : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-100'
            }`}
          >
            <Building className="w-3.5 h-3.5" />
            <span>Profile & Branding</span>
          </button>
          <button
            onClick={() => setActiveSubTab(1)}
            className={`px-3 py-1.5 rounded-lg text-xs font-bold transition flex items-center gap-1.5 cursor-pointer whitespace-nowrap ${
              activeSubTab === 1
                ? 'accent-tab-active shadow-xs'
                : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-100'
            }`}
          >
            <Package className="w-3.5 h-3.5" />
            <span>Catalog & Services</span>
          </button>
          <button
            onClick={() => setActiveSubTab(2)}
            className={`px-3 py-1.5 rounded-lg text-xs font-bold transition flex items-center gap-1.5 cursor-pointer whitespace-nowrap ${
              activeSubTab === 2
                ? 'accent-tab-active shadow-xs'
                : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-100'
            }`}
          >
            <CreditCard className="w-3.5 h-3.5" />
            <span>Payment & Banking</span>
          </button>
          <button
            onClick={() => setActiveSubTab(3)}
            className={`px-3 py-1.5 rounded-lg text-xs font-bold transition flex items-center gap-1.5 cursor-pointer whitespace-nowrap ${
              activeSubTab === 3
                ? 'accent-tab-active shadow-xs'
                : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-100'
            }`}
          >
            <Database className="w-3.5 h-3.5" />
            <span>Data Management</span>
          </button>
        </div>
      </div>

      {/* Sub-Tab 0: Business Profile & Branding */}
      {activeSubTab === 0 && (
        <form onSubmit={handleSaveProfileSubmit} className={`p-6 rounded-xl border space-y-4 ${isDarkMode ? 'bg-[#0F172A] border-slate-800' : 'bg-white border-slate-200'}`}>
          <h3 className="font-bold text-sm text-slate-800 dark:text-slate-100 uppercase tracking-wider">Business Identity & Legal Branding</h3>

          <div className="grid grid-cols-1 min-[900px]:grid-cols-2 gap-4 text-xs">
            <div>
              <label className="block font-bold text-slate-500 mb-1">Legal Business Name *</label>
              <input
                type="text"
                value={businessName}
                onChange={(e) => setBusinessName(e.target.value)}
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
                required
              />
            </div>
            <div>
              <label className="block font-bold text-slate-500 mb-1">Billing Email</label>
              <input
                type="email"
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              />
            </div>
            <div>
              <label className="block font-bold text-slate-500 mb-1">Phone Number</label>
              <input
                type="text"
                value={phone}
                onChange={(e) => setPhone(e.target.value)}
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              />
            </div>
            <div>
              <label className="block font-bold text-slate-500 mb-1">
                {getRegionalTaxIdLabel(defaultTaxMode, false)}
              </label>
              <input
                type="text"
                value={taxId}
                onChange={(e) => setTaxId(e.target.value)}
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              />
            </div>
          </div>

          <div className="grid grid-cols-1 min-[900px]:grid-cols-2 gap-4 text-xs">
            <div>
              <label className="block font-bold text-slate-500 mb-1">Default Currency Code</label>
              <select
                value={currencyCode}
                onChange={(e) => setCurrencyCode(e.target.value)}
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              >
                {SUPPORTED_CURRENCIES.map((preset) => (
                  <option key={preset.code} value={preset.code}>
                    {preset.label}
                  </option>
                ))}
                {!findCurrencyPreset(currencyCode) && currencyCode && (
                  <option value={currencyCode}>
                    {currencyCode} ({currencySymbolForCode(currencyCode)})
                  </option>
                )}
              </select>
            </div>
            <div>
              <label className="block font-bold text-slate-500 mb-1">Business Address</label>
              <input
                type="text"
                value={address}
                onChange={(e) => setAddress(e.target.value)}
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              />
            </div>
          </div>

          <div className="grid grid-cols-1 min-[900px]:grid-cols-2 gap-4 text-xs">
            <div>
              <label className="block font-bold text-slate-500 mb-1">Default Regional Tax Compliance Mode</label>
              <select
                value={defaultTaxMode}
                onChange={(e) => setDefaultTaxMode(normalizeTaxMode(e.target.value))}
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              >
                {(Object.keys(TAX_MODE_LABELS) as TaxMode[]).map((mode) => (
                  <option key={mode} value={mode}>
                    {TAX_MODE_LABELS[mode]}
                  </option>
                ))}
              </select>
            </div>
            {defaultTaxMode === 'ca_dual' && (
              <div>
                <label className="block font-bold text-slate-500 mb-1">Default Canada PST Rate %</label>
                <input
                  type="number"
                  min={0}
                  max={100}
                  value={defaultPstRatePercentage}
                  onChange={(e) => setDefaultPstRatePercentage(e.target.value)}
                  className={`w-full p-2.5 rounded-xl border font-mono tabular-nums ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
                />
              </div>
            )}
          </div>

          <div className="grid grid-cols-1 min-[900px]:grid-cols-3 gap-4 text-xs">
            <div>
              <label className="block font-bold text-slate-500 mb-1">Invoice Prefix *</label>
              <input
                type="text"
                value={invoicePrefix}
                onChange={(e) => setInvoicePrefix(e.target.value)}
                placeholder="INV-"
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
                required
              />
            </div>
            <div>
              <label className="block font-bold text-slate-500 mb-1">Estimate Prefix *</label>
              <input
                type="text"
                value={estimatePrefix}
                onChange={(e) => setEstimatePrefix(e.target.value)}
                placeholder="EST-"
                className={`w-full p-2.5 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
                required
              />
            </div>
            <div>
              <label className="block font-bold text-slate-500 mb-1">Next Invoice # *</label>
              <input
                type="number"
                min={1}
                step={1}
                value={nextInvoiceNumber}
                onChange={(e) => setNextInvoiceNumber(e.target.value)}
                className={`w-full p-2.5 rounded-xl border font-mono tabular-nums ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
                required
              />
            </div>
          </div>

          {(profileError || uploadError) && (
            <div className="p-2.5 rounded-xl bg-rose-500/10 border border-rose-500/30 text-xs text-rose-500 font-medium">
              {profileError || uploadError}
            </div>
          )}

          {/* Logo & Signature Branding Controls */}
          <div className="grid grid-cols-1 min-[900px]:grid-cols-2 gap-4 text-xs pt-2">
            <div className={`p-4 rounded-xl border ${isDarkMode ? 'bg-slate-900/60 border-slate-800' : 'bg-slate-50 border-slate-200'}`}>
              <label className="block font-bold text-slate-500 mb-2 flex items-center gap-1.5">
                <Image className="w-3.5 h-3.5" />
                <span>Company Logo</span>
              </label>
              <input
                type="file"
                ref={logoInputRef}
                onChange={(e) => handleFileUpload(e, 'logo')}
                accept=".png,.jpg,.jpeg,.webp,image/png,image/jpeg,image/webp"
                className="hidden"
              />
              {logoBase64 ? (
                <div className="flex items-center justify-between gap-2">
                  <div className="flex items-center gap-2">
                    {resolvedLogoUrl && (
                      <img src={resolvedLogoUrl} alt="Logo Preview" className="w-10 h-10 object-contain rounded-lg border border-slate-200 dark:border-slate-700 bg-white" />
                    )}
                    <span className="text-[11px] font-bold text-emerald-600 flex items-center gap-1">
                      <CheckCircle2 className="w-3.5 h-3.5" /> Logo Configured
                    </span>
                  </div>
                  <button type="button" onClick={() => { setLogoBase64(''); setUploadError(''); }} className="p-1.5 text-rose-500 hover:bg-rose-50 rounded-lg cursor-pointer">
                    <Trash2 className="w-3.5 h-3.5" />
                  </button>
                </div>
              ) : (
                <button type="button" onClick={() => logoInputRef.current?.click()} className="w-full py-2 px-3 border border-dashed rounded-lg text-slate-500 accent-dashed-hover transition text-center cursor-pointer">
                  + Upload Logo Image
                </button>
              )}
            </div>

            <div className={`p-4 rounded-xl border ${isDarkMode ? 'bg-slate-900/60 border-slate-800' : 'bg-slate-50 border-slate-200'}`}>
              <label className="block font-bold text-slate-500 mb-2 flex items-center gap-1.5">
                <PenTool className="w-3.5 h-3.5" />
                <span>Digital Signature</span>
              </label>
              <input
                type="file"
                ref={signatureInputRef}
                onChange={(e) => handleFileUpload(e, 'signature')}
                accept=".png,.jpg,.jpeg,.webp,image/png,image/jpeg,image/webp"
                className="hidden"
              />
              {signatureBase64 ? (
                <div className="flex items-center justify-between gap-2">
                  <div className="flex items-center gap-2">
                    {resolvedSignatureUrl && (
                      <img src={resolvedSignatureUrl} alt="Signature Preview" className="w-10 h-10 object-contain rounded-lg border border-slate-200 dark:border-slate-700 bg-white" />
                    )}
                    <span className="text-[11px] font-bold text-emerald-600 flex items-center gap-1">
                      <CheckCircle2 className="w-3.5 h-3.5" /> ✔ Digital Signature Configured
                    </span>
                  </div>
                  <button type="button" onClick={() => { setSignatureBase64(''); setUploadError(''); }} className="p-1.5 text-rose-500 hover:bg-rose-50 rounded-lg cursor-pointer">
                    <Trash2 className="w-3.5 h-3.5" />
                  </button>
                </div>
              ) : (
                <button type="button" onClick={() => signatureInputRef.current?.click()} className="w-full py-2 px-3 border border-dashed rounded-lg text-slate-500 accent-dashed-hover transition text-center cursor-pointer">
                  + Upload Signature Image
                </button>
              )}
            </div>
          </div>

          <div className="flex justify-end pt-3 border-t dark:border-slate-800">
            <button
              type="submit"
              className="px-5 py-2 accent-btn font-bold text-xs rounded-xl flex items-center gap-1.5 cursor-pointer transition shadow-xs"
            >
              <Save className="w-4 h-4" />
              <span>Save Business Settings</span>
            </button>
          </div>
        </form>
      )}

      {/* Sub-Tab 1: Catalog & Services */}
      {activeSubTab === 1 && (
        <ItemsCatalogTab
          savedItems={savedItems}
          isDarkMode={isDarkMode}
          currencyCode={propCurrencyCode || businessProfile.currency_code || 'USD'}
          currencySymbol={currencySymbol}
          currencyDecimals={
            businessProfile.currency_decimals ??
            getCurrencyDecimals(propCurrencyCode || businessProfile.currency_code || currencySymbol)
          }
          formatMoney={formatMoney}
          parsePriceToCents={parsePriceToCents}
          onBack={() => setActiveSubTab(0)}
          onAddItem={onAddItem}
          onUpdateItem={onUpdateItem}
          onDeleteItem={onDeleteItem}
        />
      )}

      {/* Sub-Tab 2: Payment & Banking */}
      {activeSubTab === 2 && (
        <div className={`p-6 rounded-xl border space-y-4 ${isDarkMode ? 'bg-[#0F172A] border-slate-800' : 'bg-white border-slate-200'}`}>
          <h3 className="font-bold text-sm text-slate-800 dark:text-slate-100 uppercase tracking-wider">Payment Methods & Remittance Instructions</h3>
          <p className="text-xs text-slate-500">Configure default remittance notes, bank routing numbers, UPI VPAs, and invoice payment terms.</p>

          <div className="space-y-4 text-xs">
            <div>
              <label className="block font-bold text-slate-500 mb-1">Bank Wire / UPI / Online Payment Instructions</label>
              <textarea
                value={paymentDetails}
                onChange={(e) => setPaymentDetails(e.target.value)}
                rows={3}
                placeholder="e.g. Bank: Chase, Account: 12345678, Routing: 987654321, UPI: business@upi"
                className={`w-full p-3 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              />
            </div>

            <div>
              <label className="block font-bold text-slate-500 mb-1">Scan-to-Pay QR Payload (UPI VPA or Payment URL)</label>
              <input
                type="text"
                value={paymentQrPayload}
                onChange={(e) => setPaymentQrPayload(e.target.value)}
                placeholder="e.g. studio@upi or https://pay.example.com/studio (dynamic invoice QR)"
                className={`w-full p-3 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              />
              <p className="text-[11px] text-slate-400 mt-1">
                Generates a dynamic Scan-to-Pay QR code with balance due &amp; invoice reference on unpaid invoice PDFs/print sheets.
              </p>
            </div>

            <div>
              <label className="block font-bold text-slate-500 mb-1">Default Invoice Terms & Legal Notice</label>
              <textarea
                value={defaultTerms}
                onChange={(e) => setDefaultTerms(e.target.value)}
                rows={2}
                className={`w-full p-3 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              />
            </div>

            <div>
              <label className="block font-bold text-slate-500 mb-1">Default Invoice Notes / Warranty</label>
              <textarea
                value={defaultNotes}
                onChange={(e) => setDefaultNotes(e.target.value)}
                rows={2}
                className={`w-full p-3 rounded-xl border ${isDarkMode ? 'bg-slate-900 border-slate-800 text-slate-100' : 'bg-slate-50 border-slate-200 text-slate-900'}`}
              />
            </div>

            <div className="flex justify-end pt-2 border-t dark:border-slate-800">
              <button
                onClick={() => {
                  onSaveProfile({
                    ...businessProfile,
                    payment_details: paymentDetails,
                    payment_qr_payload: paymentQrPayload.trim(),
                    default_terms: defaultTerms,
                    default_notes: defaultNotes,
                  });
                  onNotify?.('Payment and banking instructions saved!');
                }}
                className="px-5 py-2 accent-btn font-bold text-xs rounded-xl flex items-center gap-1.5 cursor-pointer transition shadow-xs"
              >
                <Save className="w-4 h-4" />
                <span>Save Payment Settings</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Sub-Tab 3: Data Management & Backup */}
      {activeSubTab === 3 && (
        <div className={`p-6 rounded-xl border space-y-6 ${isDarkMode ? 'bg-[#0F172A] border-slate-800' : 'bg-white border-slate-200'}`}>
          <div>
            <h3 className="font-bold text-sm text-slate-800 dark:text-slate-100 uppercase tracking-wider">Disaster Recovery & Data Management</h3>
            <p className="text-xs text-slate-500 mt-1">Export or restore your complete local SQLite database snapshot atomically.</p>
          </div>

          <div className="grid grid-cols-1 min-[900px]:grid-cols-2 gap-6 text-xs">
            {/* Export */}
            <div className={`p-5 rounded-xl border space-y-3 ${isDarkMode ? 'bg-slate-900/40 border-slate-800' : 'bg-slate-50 border-slate-200'}`}>
              <div className="flex items-center gap-2 font-bold text-sm accent-text">
                <Download className="w-4 h-4" />
                <span>Backup Database JSON</span>
              </div>
              <p className="text-slate-500 text-[11px]">
                Download a single JSON file containing all clients, invoices, estimates, expenses, catalog items, and branding profile.
              </p>
              {onExportDatabase && (
                <button
                  onClick={onExportDatabase}
                  className="w-full py-2.5 accent-btn font-bold text-xs rounded-xl flex items-center justify-center gap-2 cursor-pointer transition shadow-xs"
                >
                  <Download className="w-4 h-4" />
                  <span>Download Backup JSON</span>
                </button>
              )}
            </div>

            {/* Restore */}
            <div className={`p-5 rounded-xl border space-y-3 ${isDarkMode ? 'bg-slate-900/40 border-slate-800' : 'bg-slate-50 border-slate-200'}`}>
              <div className="flex items-center gap-2 font-bold text-sm text-emerald-600">
                <Upload className="w-4 h-4" />
                <span>Restore Database from Backup</span>
              </div>
              <p className="text-slate-500 text-[11px]">
                Import a previously saved JSON snapshot to restore your data. Warning: This overwrites local records.
              </p>
              <input
                type="file"
                ref={backupInputRef}
                onChange={handleRestoreFileChange}
                accept=".json"
                className="hidden"
              />
              <button
                onClick={() => backupInputRef.current?.click()}
                className="w-full py-2.5 border border-slate-300 dark:border-slate-700 hover:bg-slate-100 dark:hover:bg-slate-800 text-slate-700 dark:text-slate-300 font-bold text-xs rounded-xl flex items-center justify-center gap-2 cursor-pointer transition"
              >
                <Upload className="w-4 h-4" />
                <span>Select JSON File to Restore</span>
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};

export default SettingsTab;
