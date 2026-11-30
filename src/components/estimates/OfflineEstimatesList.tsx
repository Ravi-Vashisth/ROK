import React, { useState, useEffect } from 'react';
import { FileText, ArrowRightLeft, Trash2, Printer } from 'lucide-react';
import { formatMoney as formatMoneyUnits, getCurrencyDecimals, matchesDateFilter } from '../../billingRules';

interface OfflineEstimatesListProps {
  estimates: any[];
  isDarkMode: boolean;
  searchQuery: string;
  statusFilter: string;
  dateFilter: string;
  formatMoney: (cents: number) => string;
  onConvertEstimate: (estimate: any) => void;
  onDeleteEstimate: (estimate: any) => void;
  onEditDraft?: (estimate: any) => void;
  onFinalizeEstimate?: (estimate: any) => void;
  onPrintEstimate?: (estimate: any) => void;
}

export const OfflineEstimatesList: React.FC<OfflineEstimatesListProps> = ({
  estimates,
  isDarkMode,
  searchQuery,
  statusFilter,
  dateFilter,
  formatMoney,
  onConvertEstimate,
  onDeleteEstimate,
  onEditDraft,
  onFinalizeEstimate,
  onPrintEstimate,
}) => {
  const filteredEstimates = estimates.filter((est) => {
    // Status filter
    const status = (est.status || '').toUpperCase();
    if (statusFilter !== 'All') {
      const filterUpper = statusFilter.toUpperCase();
      if (filterUpper === 'DRAFT' && status !== 'DRAFT') return false;
      if (filterUpper === 'PENDING' && status !== 'PENDING') return false;
      if (filterUpper === 'ACCEPTED' && status !== 'ACCEPTED') return false;
      if (filterUpper === 'DECLINED' && status !== 'DECLINED') return false;
      if (filterUpper === 'CONVERTED' && status !== 'CONVERTED') return false;
    }

    // Search query
    if (searchQuery.trim()) {
      const q = searchQuery.toLowerCase().trim();
      const matchNum = est.estimate_number?.toLowerCase().includes(q);
      const matchClient = est.client_name?.toLowerCase().includes(q);
      if (!matchNum && !matchClient) return false;
    }
    // Date filter
    if (!matchesDateFilter(est.issue_date, dateFilter)) return false;

    return true;
  });

  const LEDGER_THRESHOLD = 60;
  const LEDGER_PAGE_SIZE = 50;
  const [visibleCount, setVisibleCount] = useState(LEDGER_PAGE_SIZE);

  useEffect(() => {
    setVisibleCount(LEDGER_PAGE_SIZE);
  }, [searchQuery, statusFilter, dateFilter]);

  const shouldPaginate = filteredEstimates.length > LEDGER_THRESHOLD;
  const displayedEstimates = shouldPaginate
    ? filteredEstimates.slice(0, visibleCount)
    : filteredEstimates;
  const remainingCount = filteredEstimates.length - displayedEstimates.length;

  if (filteredEstimates.length === 0) {
    return (
      <div className={`p-12 text-center rounded-xl border ${isDarkMode ? 'bg-[#0F172A] border-slate-800 text-slate-400' : 'bg-white border-slate-200 text-slate-500'}`}>
        <FileText className="w-10 h-10 mx-auto text-slate-400 mb-3" />
        <h4 className="font-bold text-sm">No Quotes Recorded</h4>
        <p className="text-xs mt-1">Click "+ New Quote" to create your first estimate or proposal.</p>
      </div>
    );
  }

  return (
    <div className={`rounded-xl border overflow-hidden ${isDarkMode ? 'bg-[#0F172A] border-slate-800' : 'bg-white border-slate-200'}`}>
      <div className="overflow-x-auto">
        <table className="w-full text-left text-xs">
          <thead className={`border-b font-bold uppercase tracking-wider text-[11px] ${isDarkMode ? 'border-slate-800 bg-slate-900/50 text-slate-400' : 'border-slate-100 bg-slate-50 text-slate-500'}`}>
            <tr>
              <th className="p-3.5">Quote #</th>
              <th className="p-3.5">Client</th>
              <th className="p-3.5">Issue Date</th>
              <th className="p-3.5">Expiry Date</th>
              <th className="p-3.5 text-right">Total Amount</th>
              <th className="p-3.5 text-center">Status</th>
              <th className="p-3.5 text-right">Actions</th>
            </tr>
          </thead>
          <tbody className={`divide-y ${isDarkMode ? 'divide-slate-800' : 'divide-slate-100'}`}>
            {displayedEstimates.map((est) => {
              const isDraft = est.status === 'DRAFT';
              const isConverted = est.status === 'CONVERTED';

              const estSym = est.currency_symbol;
              const estDec = est.currency_decimals ?? getCurrencyDecimals(est.currency_code || estSym || '');
              const fmtEst = (amt: number) =>
                estSym ? formatMoneyUnits(amt, estSym, estDec, est.currency_code || '') : formatMoney(amt);

              return (
                <tr key={est.id} className="accent-hover-row transition">
                  <td className="p-3.5 font-bold font-mono text-amber-600 whitespace-nowrap">{est.estimate_number}</td>
                  <td className="p-3.5 font-semibold whitespace-nowrap">{est.client_name || 'Client'}</td>
                  <td className="p-3.5 text-slate-500 whitespace-nowrap">{est.issue_date}</td>
                  <td className="p-3.5 text-slate-500 whitespace-nowrap">{est.expiry_date}</td>
                  <td className="p-3.5 text-right font-bold font-mono tabular-nums whitespace-nowrap">{fmtEst(est.total_cents)}</td>
                  <td className="p-3.5 text-center whitespace-nowrap">
                    <span className={`inline-block px-2.5 py-1 rounded-md text-[10px] font-bold uppercase ${
                      isDraft ? 'bg-slate-100 text-slate-800 dark:bg-slate-800 dark:text-slate-200 border border-slate-300 dark:border-slate-700' :
                      isConverted ? 'bg-emerald-100 text-emerald-800 dark:bg-emerald-950 dark:text-emerald-300' :
                      'bg-amber-100 text-amber-800 dark:bg-amber-950 dark:text-amber-300'
                    }`}>
                      {est.status || 'PENDING'}
                    </span>
                  </td>
                  <td className="p-3.5 text-right space-x-1 whitespace-nowrap">
                    {isDraft && onEditDraft && (
                      <button
                        onClick={() => onEditDraft(est)}
                        className="px-2.5 py-1 bg-slate-100 dark:bg-slate-800 hover:bg-slate-200 dark:hover:bg-slate-700 text-slate-700 dark:text-slate-300 border border-slate-300 dark:border-slate-700 text-[11px] font-bold rounded-lg inline-flex items-center gap-1 cursor-pointer transition shadow-xs"
                        title="Edit Draft Quote"
                      >
                        <span>Edit Draft</span>
                      </button>
                    )}
                    {isDraft && onFinalizeEstimate && (
                      <button
                        onClick={() => onFinalizeEstimate(est)}
                        className="px-2.5 py-1 accent-btn text-[11px] font-bold rounded-lg inline-flex items-center gap-1 cursor-pointer transition shadow-xs"
                        title="Finalize & Issue Quote"
                      >
                        <span>Finalize</span>
                      </button>
                    )}
                    {!isConverted && !isDraft && (
                      <button
                        onClick={() => onConvertEstimate(est)}
                        className="px-2 py-1 bg-emerald-50 hover:bg-emerald-100 text-emerald-700 dark:bg-emerald-950 dark:text-emerald-300 text-[11px] font-bold rounded-lg flex items-center gap-1 inline-flex cursor-pointer transition"
                        title="Convert to Live Invoice"
                      >
                        <ArrowRightLeft className="w-3 h-3" />
                        <span>Convert</span>
                      </button>
                    )}
                    {onPrintEstimate && (
                      <button
                        onClick={() => onPrintEstimate(est)}
                        className="p-1.5 rounded-lg border accent-soft-btn transition cursor-pointer inline-flex"
                        title="Print / Save PDF"
                      >
                        <Printer className="w-3.5 h-3.5" />
                      </button>
                    )}
                    <button
                      onClick={() => onDeleteEstimate(est)}
                      className="p-1.5 rounded-lg bg-rose-50 hover:bg-rose-100 text-rose-700 dark:bg-rose-950 dark:text-rose-300 transition cursor-pointer inline-flex"
                      title="Delete Quote"
                    >
                      <Trash2 className="w-3.5 h-3.5" />
                    </button>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      {shouldPaginate && remainingCount > 0 && (
        <div className={`px-4 py-3 border-t flex flex-wrap items-center justify-between gap-2 text-xs ${isDarkMode ? 'border-slate-800 bg-slate-900/40 text-slate-400' : 'border-slate-100 bg-slate-50 text-slate-600'}`}>
          <span>
            Showing {displayedEstimates.length} of {filteredEstimates.length} quotes
          </span>
          <button
            type="button"
            onClick={() => setVisibleCount((prev) => prev + LEDGER_PAGE_SIZE)}
            className={`px-3 py-1.5 rounded-xl border font-bold text-xs transition cursor-pointer ${
              isDarkMode
                ? 'border-slate-700 hover:bg-slate-800 text-slate-200'
                : 'border-slate-300 hover:bg-white text-slate-700'
            }`}
          >
            Show {Math.min(LEDGER_PAGE_SIZE, remainingCount)} more ({remainingCount} remaining)
          </button>
        </div>
      )}
    </div>
  );
};

