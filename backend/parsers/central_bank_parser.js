// FeroCalc Verified FD Rate Engine — Central Bank of India retail FD parser
// Parses only the published domestic callable retail table (< Rs. 3 crore) and callable special schemes (333, 444, 555 days).
// Non-callable tables (above 1 Cr to < 3 Cr), bulk tables (>= 3 Cr), green deposits, and floating deposits are strictly excluded.
// Annualized yield is strictly ignored and never emitted as the interest rate.
// Source is intentionally disabled in source_registry until live HTML parity and human review are complete.

'use strict';

const { BaseRateParser, CandidateRate, ExtractionResult } = require('./base_parser');
const { parseHtmlTables, cleanCellText } = require('./html_table_parser');
const { parseTenureRange } = require('./tenure_parser');

const SOURCE_URL = 'https://www.centralbank.bank.in/en/interest-rates-on-deposit';
const EXPECTED_STANDARD_ROWS = 12;
const EXPECTED_SPECIAL_SCHEMES = 3;

function isValidIsoDate(iso) {
  if (!iso || !/^\d{4}-\d{2}-\d{2}$/.test(iso)) return false;
  const [y, m, d] = iso.split('-').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d));
  return dt.getUTCFullYear() === y && (dt.getUTCMonth() + 1) === m && dt.getUTCDate() === d;
}

function isPlausibleRate(value) {
  return typeof value === 'number' && Number.isFinite(value) && value > 0 && value <= 20;
}

function parseTablesWithPrecedingContext(html) {
  const entries = [];
  const tableRegex = /<table[^>]*>([\s\S]*?)<\/table>/gi;
  let prevEnd = 0;
  let match;

  while ((match = tableRegex.exec(html)) !== null) {
    const parsed = parseHtmlTables(match[0]);
    if (parsed.length > 0) {
      const ctxStart = Math.max(prevEnd, match.index - 500);
      const contextText = cleanCellText(html.slice(ctxStart, match.index)).toLowerCase();
      entries.push({ rows: parsed[0], contextText });
    }
    prevEnd = match.index + match[0].length;
  }

  return entries;
}

function isBulkTable(flat, ctx = '') {
  return flat.includes('rs. 3 cr to rs. 10 cr') ||
    flat.includes('above 10 crores') ||
    ctx.includes('3 crore to rs. 10 crore') ||
    ctx.includes('above ₹10 crore') ||
    ctx.includes('above rs. 10 crore') ||
    ctx.includes('bulk deposit');
}

function isNonCallableTable(flat, ctx = '') {
  return /non[\s-]*callable/i.test(flat) || /non[\s-]*callable/i.test(ctx);
}

function normalizeTenureLabel(raw) {
  return String(raw || '')
    .replace(/[–—−]/g, '-')
    .replace(/(\d+)\s*-\s*(\d+)/g, '$1 to $2')
    .replace(/^(\d+)\s*$/, '$1 days')
    .replace(/\byrs?\b/gi, 'years')
    .replace(/& above upto/gi, 'to')
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * Extracts structured calendar tenure bounds from Central Bank tenure labels.
 */
function extractCalendarTenure(label) {
  const norm = normalizeTenureLabel(label);

  // Pattern: "1 years to less than 2 years"
  if (/^1\s*years?\s*to\s*less\s+than\s*2\s*years?$/i.test(norm)) {
    return {
      tenureDomain: 'CALENDAR',
      minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
      maxYears: 2, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
    };
  }

  // Pattern: "2 years to less than 3 years"
  if (/^2\s*years?\s*to\s*less\s+than\s*3\s*years?$/i.test(norm)) {
    return {
      tenureDomain: 'CALENDAR',
      minYears: 2, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
      maxYears: 3, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
    };
  }

  // Pattern: "3 years to less than 5 years"
  if (/^3\s*years?\s*to\s*less\s+than\s*5\s*years?$/i.test(norm)) {
    return {
      tenureDomain: 'CALENDAR',
      minYears: 3, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
      maxYears: 5, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
    };
  }

  // Pattern: "5 years to 10 years"
  if (/^5\s*years?\s*to\s*10\s*years?$/i.test(norm)) {
    return {
      tenureDomain: 'CALENDAR',
      minYears: 5, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
      maxYears: 10, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LTE',
    };
  }

  return {
    tenureDomain: 'DAYS',
    minYears: null, minMonths: null, minDaysCal: null, minOperator: null,
    maxYears: null, maxMonths: null, maxDaysCal: null, maxOperator: null,
  };
}

class CentralBankRateParser extends BaseRateParser {
  constructor() {
    super({
      id: 'central_bank_retail_html',
      version: '1.0.0',
      bankCode: 'CENTRAL_BANK',
    });
  }

  parse(sourceDocument, context = {}) {
    const html = typeof sourceDocument === 'string'
      ? sourceDocument
      : (sourceDocument ? sourceDocument.toString('utf-8') : '');
    const sourceUrl = context.sourceUrl || SOURCE_URL;
    const sourceId = context.sourceId || 'central-bank-retail-domestic';
    const sourceContentHash = context.sourceContentHash || '';

    const fail = (message, rawTableCount = 0) => new ExtractionResult({
      sourceId,
      bankCode: this.bankCode,
      parserId: this.id,
      parserVersion: this.version,
      sourceUrl,
      sourceContentHash,
      success: false,
      rawTableCount,
      candidates: [],
      errors: [message],
    });

    if (!html.trim()) return fail('Source document is empty');

    const tableEntries = parseTablesWithPrecedingContext(html);
    if (!tableEntries.length) return fail('No HTML tables found on Central Bank of India rate page');

    const errors = [];

    // 1. Identify Standard Callable Retail Table (< Rs. 3 Crore)
    // Anchors: 'less than Rs. 3 Crore' (in table or immediate heading) + '7 -14 days' + '5 years & above upto 10 years'
    // Exclude: bulk tables ('3 Cr to Rs. 10 Cr', 'above 10 crores') and 'Non-Callable'
    const standardEntry = tableEntries.find((entry) => {
      const flat = entry.rows.flat().join(' ').toLowerCase();
      const ctx = entry.contextText;
      const hasRetailScope = flat.includes('deposits less than rs. 3 crore') ||
        flat.includes('less than rs. 3 crore as of') ||
        (ctx.includes('less than rs. 3 crore') && /w\.?e\.?f/i.test(flat));
      const hasTenureRange = flat.includes('7 -14 days') && flat.includes('5 years & above upto 10 years');

      return hasRetailScope &&
        hasTenureRange &&
        !isBulkTable(flat, ctx) &&
        !isNonCallableTable(flat, ctx);
    });

    const standardTable = standardEntry ? standardEntry.rows : null;
    if (!standardTable) {
      return fail('Could not identify the standard callable retail table (< Rs. 3 Crore)', tableEntries.length);
    }

    // Dynamically locate the end of the multi-row header in Table 4
    let stdHeaderEnd = standardTable.findIndex(r =>
      r.some(c => /annualised\s+yield|rate\s+of\s+interest/i.test(String(c)))
    );
    if (stdHeaderEnd === -1) stdHeaderEnd = 2;

    // Scoped Effective Date for Standard Retail Table
    const standardHeaderFlat = standardTable.slice(0, stdHeaderEnd + 1).flat().join(' ');
    const stdDateMatch = standardHeaderFlat.match(/w\.?e\.?f\.?\s*(\d{1,2}[./-]\d{1,2}[./-]\d{4})/i);
    const parsedStdDate = stdDateMatch ? this.parseEffectiveDate(stdDateMatch[1]) : null;
    const standardEffectiveFrom = isValidIsoDate(parsedStdDate) ? parsedStdDate : null;

    if (!standardEffectiveFrom) {
      errors.push('Missing explicit standard callable retail effective date in table header');
    }

    // 2. Identify Callable Special Schemes (333, 444, 555 days)
    // Supports both:
    // - Consolidated Callable special scheme table (Nov 2026 live page: single 6-row Callable table with 333, 444, 555)
    // - Legacy per-scheme 3-row Callable tables (Tables 5, 7, 9)
    // Strictly excludes Non-Callable (> 1 Cr) and Bulk (3-10 Cr) special scheme tables.
    function findCallableSpecialTable(days) {
      const entry = tableEntries.find((candidateEntry) => {
        const rows = candidateEntry.rows;
        const flat = rows.flat().join(' ').toLowerCase();
        const ctx = candidateEntry.contextText;
        if (isBulkTable(flat, ctx) || isNonCallableTable(flat, ctx)) return false;
        if (flat.includes('above rs 1cr') || flat.includes('above rs. 1 cr')) return false;

        const isCallable = /\bcallable\b/i.test(flat);
        const hasWef = /w\.?e\.?f/i.test(flat);
        const hasDataRow = rows.some(
          r => r.length >= 4 && String(r[0] || '').trim() === String(days)
        );
        const isReasonableSize = rows.length <= 10;
        return isCallable && hasWef && hasDataRow && isReasonableSize;
      });
      return entry ? entry.rows : null;
    }

    const table333 = findCallableSpecialTable('333');
    const table444 = findCallableSpecialTable('444');
    const table555 = findCallableSpecialTable('555');

    if (!table333) errors.push('Missing callable 333-day special scheme table');
    if (!table444) errors.push('Missing callable 444-day special scheme table');
    if (!table555) errors.push('Missing callable 555-day special scheme table');

    // Scoped dates for special schemes
    function extractSchemeDate(table) {
      if (!table) return null;
      const flat = table.flat().join(' ');
      const m = flat.match(/w\.?e\.?f\.?\s*(\d{1,2}[./-]\d{1,2}[./-]\d{4})/i);
      return m ? m[1] : null;
    }

    const date333Str = extractSchemeDate(table333);
    const parsed333 = date333Str ? this.parseEffectiveDate(date333Str) : null;
    const effective333 = isValidIsoDate(parsed333) ? parsed333 : null;
    if (!effective333) errors.push('Missing explicit effective date for callable 333-day scheme');

    const date444Str = extractSchemeDate(table444);
    const parsed444 = date444Str ? this.parseEffectiveDate(date444Str) : null;
    const effective444 = isValidIsoDate(parsed444) ? parsed444 : null;
    if (!effective444) errors.push('Missing explicit effective date for callable 444-day scheme');

    const date555Str = extractSchemeDate(table555);
    const parsed555 = date555Str ? this.parseEffectiveDate(date555Str) : null;
    const effective555 = isValidIsoDate(parsed555) ? parsed555 : null;
    if (!effective555) errors.push('Missing explicit effective date for callable 555-day scheme');

    // Excluded tables auditing
    let excludedTableCount = 0;
    const excludedTables = [];
    for (const entry of tableEntries) {
      const t = entry.rows;
      if (t === standardTable || t === table333 || t === table444 || t === table555) continue;
      excludedTableCount++;
      const flat = t.flat().join(' ').toLowerCase();
      const ctx = entry.contextText;
      let reason = 'Unrelated table';
      if (isNonCallableTable(flat, ctx)) {
        reason = 'Non-callable deposits (> 1 Cr to < 3 Cr)';
      } else if (isBulkTable(flat, ctx)) {
        reason = 'Bulk deposits table (>= 3 Crore)';
      } else if (flat.includes('green deposit')) {
        reason = 'Cent Green Deposit scheme';
      } else if (flat.includes('floating deposit')) {
        reason = 'Cent Floating Deposit scheme';
      } else if (flat.includes('savings deposits')) {
        reason = 'Savings account deposit rates';
      } else if (flat.includes('callable – period (days)') && flat.includes('333') && flat.includes('444')) {
        reason = 'Summary special scheme table without individual effective dates';
      }
      excludedTables.push({ rowCount: t.length, reason });
    }

    const candidates = [];
    let extractedRows = 0;
    let validStandardRows = 0;

    // Process Standard Table (Table 4)
    const stdDataRows = standardTable.slice(stdHeaderEnd + 1);
    if (stdDataRows.length !== EXPECTED_STANDARD_ROWS) {
      errors.push(`Published standard row count mismatch: expected ${EXPECTED_STANDARD_ROWS}, found ${stdDataRows.length}`);
    }

    for (const row of stdDataRows) {
      const rawLabel = String(row[0] || '').trim();
      if (!rawLabel) continue;
      extractedRows++;

      const normalized = normalizeTenureLabel(rawLabel);
      const tenure = parseTenureRange(normalized);
      if (!tenure.isValid || tenure.minTenureDays <= 0 || tenure.maxTenureDays < tenure.minTenureDays) {
        errors.push(`Invalid callable tenure label: "${rawLabel}" (normalized: "${normalized}")`);
        continue;
      }

      // Col 1: General Card Rate; Col 2: General Yield (excluded)
      // Col 3: Senior Card Rate;  Col 4: Senior Yield (excluded)
      const regularRate = this.parseRateWithMarker(row[1]);
      const seniorRate = this.parseRateWithMarker(row[3]);

      if (!isPlausibleRate(regularRate.value)) {
        errors.push(`Missing or invalid regular card interest rate for row "${rawLabel}": "${row[1]}"`);
        continue;
      }
      if (!isPlausibleRate(seniorRate.value)) {
        errors.push(`Missing or invalid senior citizen card interest rate for row "${rawLabel}": "${row[3]}"`);
        continue;
      }

      validStandardRows++;

      const calFields = extractCalendarTenure(rawLabel);
      const isSubOneYear = tenure.maxTenureDays < 365;

      const common = {
        bankCode: this.bankCode,
        bankId: this.bankCode,
        sourceId,
        productType: 'RETAIL_DOMESTIC_TERM_DEPOSIT',
        tenureUnit: tenure.tenureUnit,
        minTenure: tenure.minTenure,
        maxTenure: tenure.maxTenure,
        minTenureDays: calFields.tenureDomain === 'CALENDAR' ? null : tenure.minTenureDays,
        maxTenureDays: calFields.tenureDomain === 'CALENDAR' ? null : tenure.maxTenureDays,
        tenureLabel: rawLabel,
        sourceTenureText: rawLabel,
        minDeposit: null,
        maxDeposit: '29999999.00',
        isCallable: true,
        compoundingFrequency: 'QUARTERLY',
        effectiveFrom: standardEffectiveFrom,
        sourceUrl,
        sourceContentHash,
        parserId: this.id,
        parserVersion: this.version,
        isBespokeTenure: tenure.isBespoke,
        rateCategory: 'STANDARD',
        schemeName: null,
        validationStatus: 'PENDING',
        ...calFields,
      };

      // 1. Regular Customer
      candidates.push(new CandidateRate({
        ...common,
        customerType: 'REGULAR',
        interestRate: regularRate.value,
        seniorCitizenRate: seniorRate.value,
        rawRateText: regularRate.rawText,
        footnoteMarker: regularRate.marker,
        notes: isSubOneYear
          ? 'Central Bank of India callable retail domestic term deposit below Rs. 3 Crore. Sub-one-year tenures are not eligible for NRE deposits.'
          : 'Central Bank of India callable retail domestic term deposit below Rs. 3 Crore.',
      }));

      // 2. Senior Citizen (+0.50% across all callable slabs)
      candidates.push(new CandidateRate({
        ...common,
        customerType: 'SENIOR_CITIZEN',
        interestRate: seniorRate.value,
        seniorCitizenRate: seniorRate.value,
        rawRateText: seniorRate.rawText,
        footnoteMarker: seniorRate.marker,
        notes: 'Senior Citizen rates (+0.50%) apply strictly to Resident Indian Senior Citizens (aged 60 years and above). Super Senior Citizens (80 years and above) receive additional 0.75%. Strictly not applicable to NRE/NRO.',
      }));
    }

    // Process Special Schemes (333, 444, 555 days)
    const specialConfigs = [
      { table: table333, days: 333, scheme: 'CENT_333', effective: effective333, label: '333' },
      { table: table444, days: 444, scheme: 'CENT_444', effective: effective444, label: '444' },
      { table: table555, days: 555, scheme: 'CENT_555', effective: effective555, label: '555' },
    ];

    let validSpecialSchemes = 0;

    for (const sc of specialConfigs) {
      if (!sc.table) continue;
      const dataRow = sc.table.find(r => r.length >= 4 && String(r[0] || '').trim() === String(sc.days));
      if (!dataRow) {
        errors.push(`Could not find data row for ${sc.days}-day scheme in its dedicated table`);
        continue;
      }

      extractedRows++;

      const regularRate = this.parseRateWithMarker(dataRow[1]);
      const seniorRate = this.parseRateWithMarker(dataRow[3]);

      if (!isPlausibleRate(regularRate.value)) {
        errors.push(`Missing or invalid regular rate for special scheme ${sc.scheme}: "${dataRow[1]}"`);
        continue;
      }
      if (!isPlausibleRate(seniorRate.value)) {
        errors.push(`Missing or invalid senior rate for special scheme ${sc.scheme}: "${dataRow[3]}"`);
        continue;
      }

      validSpecialSchemes++;

      const common = {
        bankCode: this.bankCode,
        bankId: this.bankCode,
        sourceId,
        productType: 'RETAIL_DOMESTIC_TERM_DEPOSIT',
        tenureUnit: 'DAYS',
        minTenure: sc.days,
        maxTenure: sc.days,
        minTenureDays: sc.days,
        maxTenureDays: sc.days,
        tenureLabel: sc.label,
        sourceTenureText: `${sc.days} Days (${sc.scheme})`,
        minDeposit: null,
        maxDeposit: '29999999.00',
        isCallable: true,
        compoundingFrequency: 'QUARTERLY',
        effectiveFrom: sc.effective,
        sourceUrl,
        sourceContentHash,
        parserId: this.id,
        parserVersion: this.version,
        isBespokeTenure: true,
        rateCategory: 'SPECIAL_SCHEME',
        schemeName: sc.scheme,
        validationStatus: 'PENDING',
        tenureDomain: 'DAYS',
        minYears: null, minMonths: null, minDaysCal: null, minOperator: null,
        maxYears: null, maxMonths: null, maxDaysCal: null, maxOperator: null,
      };

      // 1. Regular Special Scheme
      candidates.push(new CandidateRate({
        ...common,
        customerType: 'REGULAR',
        interestRate: regularRate.value,
        seniorCitizenRate: seniorRate.value,
        rawRateText: regularRate.rawText,
        footnoteMarker: regularRate.marker,
        notes: `Central Bank of India special scheme ${sc.scheme} (${sc.days} Days) callable retail deposit below Rs. 3 Crore.`,
      }));

      // 2. Senior Citizen Special Scheme
      candidates.push(new CandidateRate({
        ...common,
        customerType: 'SENIOR_CITIZEN',
        interestRate: seniorRate.value,
        seniorCitizenRate: seniorRate.value,
        rawRateText: seniorRate.rawText,
        footnoteMarker: seniorRate.marker,
        notes: `Central Bank of India special scheme ${sc.scheme} (${sc.days} Days) for Resident Indian Senior Citizens. Strictly not applicable to NRE/NRO.`,
      }));
    }

    const success = errors.length === 0 &&
      validStandardRows === EXPECTED_STANDARD_ROWS &&
      validSpecialSchemes === EXPECTED_SPECIAL_SCHEMES;

    return new ExtractionResult({
      sourceId,
      bankCode: this.bankCode,
      parserId: this.id,
      parserVersion: this.version,
      sourceContentHash,
      sourceUrl,
      extractedAt: context.extractedAt || new Date().toISOString(),
      effectiveFrom: standardEffectiveFrom,
      rawTableCount: tableEntries.length,
      candidates,
      success,
      errors,
      metadata: {
        productScope: 'CALLABLE_RETAIL_DOMESTIC_BELOW_3_CRORE',
        extractedRows,
        validStandardRows,
        validSpecialSchemes,
        expectedStandardRows: EXPECTED_STANDARD_ROWS,
        expectedSpecialSchemes: EXPECTED_SPECIAL_SCHEMES,
        customerTypes: ['REGULAR', 'SENIOR_CITIZEN'],
        seniorRatesInferred: false,
        nonCallableRatesIncluded: false,
        yieldIncludedAsRate: false,
        bulkTablesExcluded: true,
        greenDepositsExcluded: true,
        floatingDepositsExcluded: true,
        specialSchemesExtracted: ['CENT_333', 'CENT_444', 'CENT_555'],
        effectiveDatesByTable: {
          standardCallableRetail: standardEffectiveFrom,
          cent333Callable: effective333,
          cent444Callable: effective444,
          cent555Callable: effective555,
        },
        excludedTableCount,
        excludedTables,
      },
    });
  }
}

module.exports = {
  CentralBankRateParser,
  normalizeTenureLabel,
  extractCalendarTenure,
  EXPECTED_STANDARD_ROWS,
  EXPECTED_SPECIAL_SCHEMES,
};
