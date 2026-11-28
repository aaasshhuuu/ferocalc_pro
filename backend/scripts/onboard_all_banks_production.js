'use strict';

/**
 * FeroCalc Verified FD Rate Engine — Production All-16-Bank Onboarding Script
 *
 * Safely seeds Production auth identities, all 16 banks, and all 16 rate_sources,
 * then executes the official collection -> staging -> baseline attestation ->
 * atomic promotion pipeline for every source.
 *
 * Usage:
 *   node scripts/onboard_all_banks_production.js --dry-run
 *   node scripts/onboard_all_banks_production.js --execute
 *
 * Safety Guarantees:
 * - Fail-closed unless SUPABASE_URL targets Production ref (pmaykclwuyspxhgeomee).
 * - Rejects staging refs (cqrslxngpwbtkjejlwty) and Vercel [SENSITIVE] placeholders.
 * - Never prints or logs secrets, keys, JWTs, or passwords.
 * - Zero database or auth mutations in --dry-run mode.
 * - Per-bank error isolation: one failed fetch or parser does not abort the rest.
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { loadEnv, BACKEND_DIR } = require('../env_loader');

const PROD_PROJECT_REF = 'pmaykclwuyspxhgeomee';
const FORBIDDEN_STAGING_REF = 'cqrslxngpwbtkjejlwty';
const STAGING_HUMAN_ADMIN_UUID = '995b04cd-518b-435d-83a0-d1bdde22cca6';
const PLACEHOLDER_VALUE = '[SENSITIVE]';
const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const ICICI_STALE_SEED_CUTOFF = '2026-11-01';

const PROD_ADMIN_EMAIL = 'prod-admin@ferocalc.internal';
const SYSTEM_BOT_EMAIL = 'ferocalc-system-bot@ferocalc.internal';

/**
 * Canonical RBI bank classification and official root website metadata
 * keyed by bankCode matching SourceRegistry entries.
 */
const BANK_CATALOG_META = Object.freeze({
  SBI: { type: 'PUBLIC', officialWebsite: 'https://sbi.co.in' },
  HDFC: { type: 'PRIVATE', officialWebsite: 'https://hdfcbank.com' },
  ICICI: { type: 'PRIVATE', officialWebsite: 'https://icicibank.com' },
  IDFC_FIRST: { type: 'PRIVATE', officialWebsite: 'https://www.idfcfirst.bank.in' },
  UNION_BANK: { type: 'PUBLIC', officialWebsite: 'https://www.unionbankofindia.bank.in' },
  PNB: { type: 'PUBLIC', officialWebsite: 'https://www.pnb.bank.in' },
  INDUSIND: { type: 'PRIVATE', officialWebsite: 'https://www.indusind.bank.in' },
  UCO: { type: 'PUBLIC', officialWebsite: 'https://uco.bank.in' },
  AU_SMALL_FINANCE: { type: 'SMALL_FINANCE', officialWebsite: 'https://www.au.bank.in' },
  CANARA: { type: 'PUBLIC', officialWebsite: 'https://www.canarabank.bank.in' },
  CENTRAL_BANK: { type: 'PUBLIC', officialWebsite: 'https://www.centralbank.bank.in' },
  AXIS: { type: 'PRIVATE', officialWebsite: 'https://axisbank.com' },
  INDIAN_BANK: { type: 'PUBLIC', officialWebsite: 'https://indianbank.bank.in' },
  BOB: { type: 'PUBLIC', officialWebsite: 'https://bankofbaroda.bank.in' },
  KOTAK: { type: 'PRIVATE', officialWebsite: 'https://www.kotak.com' },
  UNITY_SFB: { type: 'SMALL_FINANCE', officialWebsite: 'https://theunitybank.com' },
});

function parseCliFlags(argv) {
  const allowed = new Set(['--dry-run', '--execute']);
  const unknown = argv.filter((arg) => !allowed.has(arg));
  if (unknown.length > 0) {
    throw new Error(`Unsupported CLI argument(s): ${unknown.join(', ')}. Use --dry-run or --execute.`);
  }

  const isDryRun = argv.includes('--dry-run');
  const isExecute = argv.includes('--execute');

  if (isDryRun && isExecute) {
    throw new Error('Cannot specify both --dry-run and --execute.');
  }
  if (!isDryRun && !isExecute) {
    throw new Error('Missing mode flag. Explicitly pass either --dry-run or --execute.');
  }

  return { isDryRun, isExecute };
}

function isUsableSecret(value) {
  return Boolean(value && typeof value === 'string' && value.trim() && value.trim() !== PLACEHOLDER_VALUE);
}

function loadAndValidateProductionEnv(isExecute) {
  const prodLocalPath = path.join(BACKEND_DIR, '.env.production.local');
  if (fs.existsSync(prodLocalPath)) {
    loadEnv({ envPath: prodLocalPath, silent: true });
    console.log('[Env] Loaded .env.production.local (values redacted).');
  } else {
    const defaultEnvPath = path.join(BACKEND_DIR, '.env');
    if (fs.existsSync(defaultEnvPath)) {
      loadEnv({ envPath: defaultEnvPath, silent: true });
      console.log('[Env] Loaded .env (values redacted).');
    } else {
      console.log('[Env] No .env.production.local or .env found; using process environment.');
    }
  }

  const supabaseUrl = (process.env.SUPABASE_URL || '').trim();
  if (!supabaseUrl || supabaseUrl === PLACEHOLDER_VALUE) {
    throw new Error(
      'SAFETY FAIL-CLOSED: SUPABASE_URL is missing or set to [SENSITIVE]. ' +
      'Provide real Production SUPABASE_URL targeting pmaykclwuyspxhgeomee.'
    );
  }
  if (supabaseUrl.includes(FORBIDDEN_STAGING_REF)) {
    throw new Error(
      `SAFETY FAIL-CLOSED: SUPABASE_URL points to staging (${FORBIDDEN_STAGING_REF}), not Production (${PROD_PROJECT_REF}).`
    );
  }
  if (!supabaseUrl.includes(PROD_PROJECT_REF)) {
    throw new Error(
      `SAFETY FAIL-CLOSED: SUPABASE_URL must contain Production project ref "${PROD_PROJECT_REF}".`
    );
  }

  const hasServiceRole = isUsableSecret(process.env.SUPABASE_SERVICE_ROLE_KEY);
  const hasAnonKey = isUsableSecret(process.env.SUPABASE_ANON_KEY);

  if (isExecute) {
    if (!hasServiceRole) {
      throw new Error(
        'SAFETY FAIL-CLOSED: SUPABASE_SERVICE_ROLE_KEY is missing or [SENSITIVE]. ' +
        'Cannot execute Production onboarding without service-role credentials.'
      );
    }
    if (!hasAnonKey) {
      throw new Error(
        'SAFETY FAIL-CLOSED: SUPABASE_ANON_KEY is missing or [SENSITIVE]. ' +
        'Supabase client availability guard requires SUPABASE_ANON_KEY alongside SUPABASE_SERVICE_ROLE_KEY.'
      );
    }
  }

  return {
    targetRef: PROD_PROJECT_REF,
    hasDbCredentials: hasServiceRole && hasAnonKey,
  };
}

function generateStrongPassword() {
  return `${crypto.randomBytes(24).toString('base64url')}!A1a`;
}

async function listAllAuthUsers(supabaseAdmin) {
  const allUsers = [];
  let page = 1;
  const perPage = 1000;

  while (true) {
    const { data, error } = await supabaseAdmin.auth.admin.listUsers({ page, perPage });
    if (error) {
      throw new Error(`Failed to list auth users: ${error.message}`);
    }
    const users = data?.users || [];
    allUsers.push(...users);
    if (users.length < perPage) break;
    page++;
  }
  return allUsers;
}

async function ensureProductionAuthIdentities(supabaseAdmin, { isDryRun }) {
  console.log('\n--- Step A: Production Auth Identities ---');
  const users = await listAllAuthUsers(supabaseAdmin);

  let adminUser = users.find(
    (u) =>
      u?.app_metadata?.ferocalc_role === 'ADMIN' &&
      u?.app_metadata?.is_service_account !== true &&
      u.id !== STAGING_HUMAN_ADMIN_UUID
  ) || users.find(
    (u) =>
      u?.app_metadata?.ferocalc_role === 'ADMIN' &&
      u?.app_metadata?.is_service_account !== true
  );

  let botUser = users.find(
    (u) =>
      u?.app_metadata?.ferocalc_role === 'SYSTEM_BOT' &&
      u?.app_metadata?.is_service_account === true
  );

  if (isDryRun) {
    console.log(`  [DRY-RUN] Existing ADMIN user: ${adminUser ? adminUser.id : 'NONE (would create)'}`);
    console.log(`  [DRY-RUN] Existing SYSTEM_BOT user: ${botUser ? botUser.id : 'NONE (would create)'}`);
    return {
      prodAdminUserId: adminUser ? adminUser.id : null,
      systemBotUserId: botUser ? botUser.id : null,
    };
  }

  if (!adminUser) {
    const existingByEmail = users.find((u) => (u.email || '').toLowerCase() === PROD_ADMIN_EMAIL);
    if (existingByEmail) {
      const { data, error } = await supabaseAdmin.auth.admin.updateUserById(existingByEmail.id, {
        email_confirm: true,
        app_metadata: { ...(existingByEmail.app_metadata || {}), ferocalc_role: 'ADMIN' },
      });
      if (error || !data?.user) {
        throw new Error(`Failed to update Production ADMIN user metadata: ${error?.message || 'unknown'}`);
      }
      adminUser = data.user;
      console.log(`  Updated existing Production ADMIN user: ${adminUser.id}`);
    } else {
      const { data, error } = await supabaseAdmin.auth.admin.createUser({
        email: PROD_ADMIN_EMAIL,
        password: generateStrongPassword(),
        email_confirm: true,
        app_metadata: { ferocalc_role: 'ADMIN' },
        user_metadata: { display_name: 'FeroCalc Production Admin' },
      });
      if (error || !data?.user) {
        throw new Error(`Failed to create Production ADMIN user: ${error?.message || 'unknown'}`);
      }
      adminUser = data.user;
      console.log(`  Created Production ADMIN user: ${adminUser.id}`);
    }
  } else {
    console.log(`  Reusing existing Production ADMIN user: ${adminUser.id}`);
  }

  if (!botUser) {
    const existingByEmail = users.find((u) => (u.email || '').toLowerCase() === SYSTEM_BOT_EMAIL);
    if (existingByEmail) {
      const { data, error } = await supabaseAdmin.auth.admin.updateUserById(existingByEmail.id, {
        email_confirm: true,
        app_metadata: {
          ...(existingByEmail.app_metadata || {}),
          ferocalc_role: 'SYSTEM_BOT',
          is_service_account: true,
        },
      });
      if (error || !data?.user) {
        throw new Error(`Failed to update Production SYSTEM_BOT user metadata: ${error?.message || 'unknown'}`);
      }
      botUser = data.user;
      console.log(`  Updated existing Production SYSTEM_BOT user: ${botUser.id}`);
    } else {
      const { data, error } = await supabaseAdmin.auth.admin.createUser({
        email: SYSTEM_BOT_EMAIL,
        password: generateStrongPassword(),
        email_confirm: true,
        app_metadata: { ferocalc_role: 'SYSTEM_BOT', is_service_account: true },
        user_metadata: { display_name: 'FeroCalc Automated Rate Pipeline Bot' },
      });
      if (error || !data?.user) {
        throw new Error(`Failed to create Production SYSTEM_BOT user: ${error?.message || 'unknown'}`);
      }
      botUser = data.user;
      console.log(`  Created Production SYSTEM_BOT user: ${botUser.id}`);
    }
  } else {
    console.log(`  Reusing existing Production SYSTEM_BOT user: ${botUser.id}`);
  }

  if (!adminUser?.id || !botUser?.id) {
    throw new Error('Failed to resolve Production ADMIN or SYSTEM_BOT user UUIDs.');
  }
  if (adminUser.id === botUser.id) {
    throw new Error('SAFETY VIOLATION: PROD_ADMIN_USER_ID and SYSTEM_BOT_USER_ID must be distinct.');
  }

  // Expose SYSTEM_BOT_USER_ID in-process for PromotionService checks
  process.env.SYSTEM_BOT_USER_ID = botUser.id;

  return {
    prodAdminUserId: adminUser.id,
    systemBotUserId: botUser.id,
  };
}

async function seedAllBanks(supabaseAdmin, sources, { isDryRun }) {
  console.log('\n--- Step B: Seed All 16 Banks ---');

  const { data: existingBanks, error: fetchErr } = await supabaseAdmin
    .from('banks')
    .select('id, name, short_name, type, status, official_website');
  if (fetchErr) {
    throw new Error(`Failed to read public.banks: ${fetchErr.message}`);
  }

  const existingByShortName = new Map((existingBanks || []).map((b) => [b.short_name, b]));
  const records = [];

  for (const src of sources) {
    const meta = BANK_CATALOG_META[src.bankCode];
    if (!meta) {
      throw new Error(`Missing bank type/metadata mapping for bankCode: ${src.bankCode}`);
    }
    const existing = existingByShortName.get(src.bankCode);
    records.push({
      name: src.bankName,
      short_name: src.bankCode,
      type: meta.type,
      status: 'ACTIVE',
      official_website: existing?.official_website || meta.officialWebsite,
    });
  }

  if (isDryRun) {
    const toInsert = records.filter((r) => !existingByShortName.has(r.short_name)).map((r) => r.short_name);
    console.log(`  [DRY-RUN] Existing banks: ${existingByShortName.size}, Would upsert ${records.length} banks (new: ${toInsert.join(', ') || 'none'})`);
    return existingByShortName;
  }

  const { data: upsertedBanks, error: upsertErr } = await supabaseAdmin
    .from('banks')
    .upsert(records, { onConflict: 'short_name' })
    .select('id, name, short_name, type, status, official_website');

  if (upsertErr) {
    throw new Error(`Failed to upsert public.banks: ${upsertErr.message}`);
  }

  const bankMap = new Map((upsertedBanks || []).map((b) => [b.short_name, b]));
  console.log(`  Upserted ${bankMap.size} ACTIVE banks in public.banks.`);
  return bankMap;
}

async function upsertAllRateSources(supabaseAdmin, sources, bankMap, { isDryRun }) {
  console.log('\n--- Step C: Upsert All 16 Rate Sources ---');

  const rows = sources.map((src) => {
    const bankRow = bankMap.get(src.bankCode);
    if (!bankRow?.id) {
      throw new Error(`Bank UUID missing for short_name=${src.bankCode}`);
    }
    return {
      id: src.id,
      bank_id: bankRow.id,
      bank_code: src.bankCode,
      source_url: src.sourceUrl,
      source_type: src.sourceType,
      parser_id: src.parserId,
      parser_version: src.parserVersion,
      is_enabled: true,
      polling_interval_h: src.pollingIntervalHours || 24,
    };
  });

  if (isDryRun) {
    console.log(`  [DRY-RUN] Would upsert ${rows.length} enabled rate_sources.`);
    return;
  }

  const { error } = await supabaseAdmin
    .from('rate_sources')
    .upsert(rows, { onConflict: 'id' });

  if (error) {
    throw new Error(`Failed to upsert public.rate_sources: ${error.message}`);
  }

  console.log(`  Upserted ${rows.length} enabled sources in public.rate_sources.`);
}

function normalizeBoundaryOperator(op) {
  const s = String(op || '').trim().toUpperCase();
  if (s === '>=' || s === 'GTE') return 'GTE';
  if (s === '>' || s === 'GT') return 'GT';
  if (s === '<=' || s === 'LTE') return 'LTE';
  if (s === '<' || s === 'LT') return 'LT';
  return s;
}

function normalizeCalendarBounds(row) {
  const minOp = normalizeBoundaryOperator(row.min_operator ?? row.minOperator);
  const maxOp = normalizeBoundaryOperator(row.max_operator ?? row.maxOperator);

  const hasLower = Boolean(minOp) ||
    (row.min_years ?? row.minYears) != null ||
    (row.min_months ?? row.minMonths) != null ||
    (row.min_days_cal ?? row.minDaysCal) != null;
  const hasUpper = Boolean(maxOp) ||
    (row.max_years ?? row.maxYears) != null ||
    (row.max_months ?? row.maxMonths) != null ||
    (row.max_days_cal ?? row.maxDaysCal) != null;

  const minY = hasLower ? Number(row.min_years ?? row.minYears ?? 0) : 'NULL';
  const minM = hasLower ? Number(row.min_months ?? row.minMonths ?? 0) : 'NULL';
  const minD = hasLower ? Number(row.min_days_cal ?? row.minDaysCal ?? 0) : 'NULL';

  const maxY = hasUpper ? Number(row.max_years ?? row.maxYears ?? 0) : 'NULL';
  const maxM = hasUpper ? Number(row.max_months ?? row.maxMonths ?? 0) : 'NULL';
  const maxD = hasUpper ? Number(row.max_days_cal ?? row.maxDaysCal ?? 0) : 'NULL';

  return {
    lowerKey: `${minY}_${minM}_${minD}_${minOp}`,
    upperKey: `${maxY}_${maxM}_${maxD}_${maxOp}`,
  };
}

function buildCandidateMatchKey(row) {
  const domain = String(row.tenure_domain || row.tenureDomain || 'DAYS').toUpperCase().trim();
  const cust = String(row.customer_type || row.customerType || 'REGULAR').toUpperCase().trim();
  const callable = row.is_callable !== undefined && row.is_callable !== null
    ? Boolean(row.is_callable)
    : Boolean(row.isCallable ?? true);
  const cat = String(row.rate_category || row.rateCategory || 'STANDARD').toUpperCase().trim();
  const scheme = cat === 'SPECIAL_SCHEME'
    ? String(row.scheme_name ?? row.schemeName ?? '').replace(/[\t\r\n\u00a0\v\f]+/g, ' ').trim().toUpperCase()
    : '';
  const label = String(row.tenure_label || row.tenureLabel || '').replace(/\s+/g, ' ').trim().toLowerCase();

  if (domain === 'CALENDAR') {
    const { lowerKey, upperKey } = normalizeCalendarBounds(row);
    return `${cust}|${callable}|${cat}|${scheme}|CALENDAR|${lowerKey}|${upperKey}|${label}`;
  }

  const minDays = Number(row.min_tenure_days ?? row.minTenureDays ?? 0);
  const maxDays = Number(row.max_tenure_days ?? row.maxTenureDays ?? 0);
  return `${cust}|${callable}|${cat}|${scheme}|DAYS|${minDays}|${maxDays}`;
}

async function hydrateStagedCandidateIds(supabaseAdmin, bankCode, sourceContentHash, candidates) {
  const { data: stagedRows, error } = await supabaseAdmin
    .from('staged_rate_candidates')
    .select('*')
    .eq('bank_code', bankCode)
    .eq('source_content_hash', sourceContentHash);

  if (error) {
    throw new Error(`Failed querying staged_rate_candidates for ${bankCode}: ${error.message}`);
  }

  const byKey = new Map();
  for (const row of stagedRows || []) {
    const key = buildCandidateMatchKey(row);
    const existing = byKey.get(key);
    if (!existing || (existing.staging_status === 'PROMOTED' && row.staging_status !== 'PROMOTED')) {
      byKey.set(key, row);
    }
  }

  let matchedCount = 0;
  for (const c of candidates) {
    const match = byKey.get(buildCandidateMatchKey(c));
    if (match?.id) {
      c.id = match.id;
      c._candidate_id = match.id;
      c.stagedCandidateId = match.id;
      c.stagingStatus = match.staging_status;
      c.staging_status = match.staging_status;
      c.promotedRateId = match.promoted_rate_id || c.promotedRateId;
      c.promoted_rate_id = match.promoted_rate_id || c.promoted_rate_id;
      matchedCount++;
    }
  }

  return { matchedCount, totalRows: (stagedRows || []).length };
}

function resolveBatchEffectiveFrom(stagingReport) {
  if (stagingReport?.effectiveFrom && ISO_DATE_RE.test(stagingReport.effectiveFrom)) {
    return stagingReport.effectiveFrom;
  }
  const candDate = (stagingReport?.candidates || []).find(
    (c) => c?.effectiveFrom && ISO_DATE_RE.test(c.effectiveFrom)
  )?.effectiveFrom;
  return candDate || null;
}

function normalizeTenureDomain(value) {
  return String(value || 'DAYS').toUpperCase().trim();
}

function toIsoDateOnly(value) {
  if (!value) return null;
  if (typeof value === 'string' && ISO_DATE_RE.test(value.trim())) {
    return value.trim();
  }
  const parsed = new Date(value);
  if (Number.isNaN(parsed.getTime())) return null;
  return parsed.toISOString().slice(0, 10);
}

function buildLiveScheduleIdentityKey(row) {
  const domain = normalizeTenureDomain(row.tenure_domain || row.tenureDomain);
  const cust = String(row.customer_type || row.customerType || 'REGULAR').toUpperCase().trim();
  const callable = row.is_callable !== undefined && row.is_callable !== null
    ? Boolean(row.is_callable)
    : Boolean(row.isCallable ?? true);
  const cat = String(row.rate_category || row.rateCategory || 'STANDARD').toUpperCase().trim();
  const scheme = cat === 'SPECIAL_SCHEME'
    ? String(row.scheme_name ?? row.schemeName ?? '').replace(/[\t\r\n\u00a0\v\f]+/g, ' ').trim().toUpperCase()
    : '';

  if (domain === 'CALENDAR') {
    const { lowerKey, upperKey } = normalizeCalendarBounds(row);
    return `${cust}|${callable}|${cat}|${scheme}|CALENDAR|${lowerKey}|${upperKey}`;
  }

  const minDays = Number(row.min_tenure_days ?? row.minTenureDays ?? 0);
  const maxDays = Number(row.max_tenure_days ?? row.maxTenureDays ?? 0);
  return `${cust}|${callable}|${cat}|${scheme}|DAYS|${minDays}|${maxDays}`;
}

function isSlabLiveAndIdentical(candidate, liveRow, batchEffectiveFrom = null) {
  if (!candidate || !liveRow) return false;
  if (buildLiveScheduleIdentityKey(candidate) !== buildLiveScheduleIdentityKey(liveRow)) {
    return false;
  }

  const candEff = toIsoDateOnly(candidate.effectiveFrom ?? candidate.effective_from) || toIsoDateOnly(batchEffectiveFrom);
  const liveEff = toIsoDateOnly(liveRow.effective_from ?? liveRow.effectiveFrom);
  if (!candEff || !liveEff || candEff !== liveEff) {
    return false;
  }

  const candRate = Number(candidate.interestRate ?? candidate.interest_rate);
  const liveRate = Number(liveRow.interest_rate ?? liveRow.interestRate);
  if (!Number.isFinite(candRate) || !Number.isFinite(liveRate)) {
    return false;
  }

  return Math.abs(candRate - liveRate) < 1e-6;
}

function compareCandidatesWithLiveRates({ candidates = [], liveRates = [], batchEffectiveFrom = null }) {
  const validCandidates = (candidates || []).filter(
    (c) => (c?.validationStatus || c?.validation_status || 'VALID') === 'VALID'
  );
  const activeRows = Array.isArray(liveRates) ? liveRates : [];

  const liveByKey = new Map();
  const matchedLiveIndices = new Set();

  for (let i = 0; i < activeRows.length; i++) {
    const row = activeRows[i];
    const key = buildLiveScheduleIdentityKey(row);
    if (!liveByKey.has(key)) liveByKey.set(key, []);
    liveByKey.get(key).push({ row, idx: i });
  }

  const matchedCandidates = [];
  const missingCandidates = [];

  for (const candidate of validCandidates) {
    const key = buildLiveScheduleIdentityKey(candidate);
    const bucket = liveByKey.get(key) || [];
    const matchEntry = bucket.find(
      ({ row, idx }) => !matchedLiveIndices.has(idx) && isSlabLiveAndIdentical(candidate, row, batchEffectiveFrom)
    );

    if (matchEntry) {
      matchedLiveIndices.add(matchEntry.idx);
      matchedCandidates.push(candidate);
    } else {
      missingCandidates.push(candidate);
    }
  }

  const unmatchedLiveRows = [];
  for (let i = 0; i < activeRows.length; i++) {
    if (!matchedLiveIndices.has(i)) {
      unmatchedLiveRows.push(activeRows[i]);
    }
  }

  const isAlreadyCurrent =
    validCandidates.length > 0 &&
    activeRows.length === validCandidates.length &&
    missingCandidates.length === 0 &&
    unmatchedLiveRows.length === 0;

  return {
    isAlreadyCurrent,
    matchedCandidates,
    missingCandidates,
    unmatchedLiveRows,
    liveCount: activeRows.length,
    candidateCount: validCandidates.length,
  };
}

async function fetchActiveVerifiedRatesForBank(supabaseAdmin, bankCode) {
  if (!supabaseAdmin || !bankCode) return [];

  const bankQuery = supabaseAdmin
    .from('banks')
    .select('id')
    .eq('short_name', bankCode);

  const { data: bankRow, error: bankErr } = typeof bankQuery.maybeSingle === 'function'
    ? await bankQuery.maybeSingle()
    : await bankQuery.single();

  if (bankErr) {
    throw new Error(`Failed resolving bank_id for ${bankCode}: ${bankErr.message}`);
  }
  if (!bankRow?.id) {
    return [];
  }

  let rateQuery = supabaseAdmin
    .from('fd_rates')
    .select('*')
    .eq('bank_id', bankRow.id)
    .eq('status', 'VERIFIED');

  if (typeof rateQuery.is === 'function') {
    rateQuery = rateQuery.is('effective_until', null);
  }

  const { data: activeVerified, error: countErr } = await rateQuery;
  if (countErr) {
    throw new Error(`Failed querying active verified rates for ${bankCode}: ${countErr.message}`);
  }

  return (activeVerified || []).filter(
    (row) => (row.effective_until ?? row.effectiveUntil ?? null) === null
  );
}

async function resolveAttestationBatchId({ attestationService, defaultBatchId, candidates, isPartialSubset }) {
  const sortedTokens = (candidates || [])
    .map((c) => `${c.id || c._candidate_id || ''}:${buildLiveScheduleIdentityKey(c)}:${c.interestRate ?? c.interest_rate}`)
    .sort()
    .join('|');
  const subsetDigest = crypto.createHash('sha256').update(sortedTokens).digest('hex').slice(0, 8);

  const candidateBatchId = isPartialSubset ? `${defaultBatchId}_delta_${subsetDigest}` : defaultBatchId;

  if (typeof attestationService.getAttestationByBatchId !== 'function') {
    return candidateBatchId;
  }

  const existing = await attestationService.getAttestationByBatchId(candidateBatchId);
  if (!existing || existing.attestationStatus === 'PENDING') {
    return candidateBatchId;
  }

  const existingIds = new Set(existing.metadata?.candidateIds || []);
  const currentIds = (candidates || []).map((c) => c.id || c._candidate_id || c.stagedCandidateId).filter(Boolean);
  const candidateSetChanged = currentIds.length > 0 && (
    existingIds.size !== currentIds.length || currentIds.some((id) => !existingIds.has(id))
  );

  if (existing.promotionStatus === 'PROMOTED' || candidateSetChanged || isPartialSubset) {
    const retryDigest = crypto
      .createHash('sha256')
      .update(`${sortedTokens}:${Date.now()}`)
      .digest('hex')
      .slice(0, 8);
    return `${defaultBatchId}_${isPartialSubset ? 'delta' : 'retry'}_${retryDigest}`;
  }

  return candidateBatchId;
}

function isPreBatchLegacyRate(rateRecord, batchEffectiveFrom) {
  if (!rateRecord) return false;
  if (!batchEffectiveFrom) return true;
  const recordDate = toIsoDateOnly(rateRecord.effective_from || rateRecord.effectiveFrom);
  if (!recordDate) return true;
  return recordDate < batchEffectiveFrom;
}

async function archiveVerifiedRateRecord(supabaseAdmin, rateRecord, adminUserId, notes) {
  const { error: arcErr } = await supabaseAdmin.rpc('transition_rate_status', {
    p_rate_id: rateRecord.id,
    p_new_status: 'ARCHIVED',
    p_performed_by: adminUserId,
    p_notes: notes,
  });
  if (arcErr) {
    throw new Error(`Failed archiving conflicting legacy rate ${rateRecord.id}: ${arcErr.message}`);
  }

  const oldEffFrom = rateRecord.effective_from ? new Date(rateRecord.effective_from) : null;
  const nowDate = new Date();
  const safeUntil = (!oldEffFrom || nowDate > oldEffFrom)
    ? nowDate.toISOString()
    : new Date(oldEffFrom.getTime() + 1000).toISOString();

  await supabaseAdmin
    .from('fd_rates')
    .update({ effective_until: safeUntil })
    .eq('id', rateRecord.id);
}

async function archiveStaleSeedRatesForBank({
  supabaseAdmin,
  bankCode,
  activeRates,
  adminUserId,
  cutoffDate = ICICI_STALE_SEED_CUTOFF,
  archivedIds = new Set(),
}) {
  if (bankCode !== 'ICICI' || !Array.isArray(activeRates) || activeRates.length === 0) {
    return 0;
  }

  let archivedCount = 0;
  for (let i = activeRates.length - 1; i >= 0; i--) {
    const rateRecord = activeRates[i];
    if (!rateRecord?.id || archivedIds.has(rateRecord.id)) continue;
    const effDate = toIsoDateOnly(rateRecord.effective_from || rateRecord.effectiveFrom);
    if (effDate && effDate < cutoffDate) {
      await archiveVerifiedRateRecord(
        supabaseAdmin,
        rateRecord,
        adminUserId,
        `Archived stale legacy ${bankCode} seed rate (effective_from=${effDate} < ${cutoffDate})`,
      );
      archivedIds.add(rateRecord.id);
      activeRates.splice(i, 1);
      archivedCount++;
    }
  }
  return archivedCount;
}

async function reconcileConflictingPreBatchRates({
  supabaseAdmin,
  candidates,
  activeRates,
  promotionService,
  adminUserId,
  batchEffectiveFrom,
  archivedIds = new Set(),
}) {
  if (!Array.isArray(candidates) || !Array.isArray(activeRates) || activeRates.length === 0) {
    return 0;
  }

  let reconciledCount = 0;
  for (const candidate of candidates) {
    let checkPool = [...activeRates];
    while (checkPool.length > 0) {
      const diff = promotionService.diffEngine.diffCandidate(candidate, checkPool);
      const isConflict = diff.diffType === 'UNRESOLVED_DOMAIN_CONFLICT' || diff.diffType === 'TENURE_CHANGED';
      if (!isConflict || !diff.previousRecord?.id) {
        break;
      }

      const conflictRate = diff.previousRecord;
      const conflictId = conflictRate.id;
      checkPool = checkPool.filter((r) => r.id !== conflictId);

      if (archivedIds.has(conflictId)) {
        continue;
      }

      if (isPreBatchLegacyRate(conflictRate, batchEffectiveFrom)) {
        await archiveVerifiedRateRecord(
          supabaseAdmin,
          conflictRate,
          adminUserId,
          `Archived legacy ${conflictRate.tenure_domain || 'DAYS'} seed rate (${diff.diffType}) during Production baseline attestation`,
        );
        archivedIds.add(conflictId);
        const idx = activeRates.findIndex((r) => r.id === conflictId);
        if (idx !== -1) activeRates.splice(idx, 1);
        reconciledCount++;
      }
    }
  }

  return reconciledCount;
}

async function promoteRemainingValidDrafts({
  candidates,
  activeRates,
  promotionService,
  adminUserId,
  bankCode,
  batchId,
}) {
  if (!Array.isArray(candidates) || candidates.length === 0) {
    return 0;
  }

  const currentActive = [...(activeRates || [])];
  let promotedCount = 0;
  const reason = `Production baseline attestation promotion for ${bankCode}`;
  const context = { isBaselineAttested: true, batchId };

  for (const candidate of candidates) {
    const diff = promotionService.diffEngine.diffCandidate(candidate, currentActive);
    if (diff.diffType === 'UNCHANGED') {
      continue;
    }

    const candDomain = normalizeTenureDomain(candidate.tenure_domain || candidate.tenureDomain);
    const sameDomainActive = currentActive.filter(
      (r) => normalizeTenureDomain(r.tenure_domain || r.tenureDomain) === candDomain
    );

    let activeSlice = currentActive;
    if (diff.diffType === 'UNRESOLVED_DOMAIN_CONFLICT') {
      // Bank publishes valid attested slabs in both DAYS and CALENDAR domains (e.g. 365 Days vs 1 Year).
      // Isolate same-domain active rates so promote_staged_candidate promotes as a distinct domain schedule
      // without attempting to supersede an opposite-domain row.
      const sameDomainDiff = promotionService.diffEngine.diffCandidate(candidate, sameDomainActive);
      if (sameDomainDiff.diffType === 'UNCHANGED') {
        continue;
      }
      activeSlice = sameDomainActive;
    }

    let pRes;
    try {
      pRes = await promotionService.promoteCandidate({
        candidate,
        actorType: 'ADMIN',
        actorId: adminUserId,
        reason,
        activeVerifiedRates: activeSlice,
        context,
      });
    } catch (err) {
      if (activeSlice !== sameDomainActive && /tenure_domain mismatch/i.test(err.message || '')) {
        const sameDomainDiff = promotionService.diffEngine.diffCandidate(candidate, sameDomainActive);
        if (sameDomainDiff.diffType === 'UNCHANGED') {
          continue;
        }
        pRes = await promotionService.promoteCandidate({
          candidate,
          actorType: 'ADMIN',
          actorId: adminUserId,
          reason,
          activeVerifiedRates: sameDomainActive,
          context,
        });
      } else {
        throw err;
      }
    }

    if (!pRes.promoted && !pRes.alreadyPromoted) {
      throw new Error(`Fallback promotion failed for candidate ${candidate.id}: ${pRes.reason || 'unknown'}`);
    }
    if (pRes.supersededRecord?.id) {
      const supIdx = currentActive.findIndex((r) => r.id === pRes.supersededRecord.id);
      if (supIdx !== -1) currentActive.splice(supIdx, 1);
    }
    if (pRes.promoted) {
      promotedCount++;
      if (pRes.newVerifiedRate) {
        currentActive.push(pRes.newVerifiedRate);
      }
    }
  }

  return promotedCount;
}

async function onboardSingleBank(sourceConfig, deps) {
  const {
    isDryRun,
    supabaseAdmin,
    collectionService,
    stagingService,
    attestationService,
    promotionService,
    prodAdminUserId,
  } = deps;

  const bankCode = sourceConfig.bankCode;
  const sourceId = sourceConfig.id;

  const outcome = {
    bankCode,
    sourceId,
    status: 'PENDING',
    httpStatus: null,
    effectiveFrom: null,
    extractedCount: 0,
    validCount: 0,
    invalidCount: 0,
    anomalousCount: 0,
    promotedCount: 0,
    activeVerifiedCount: 0,
    error: null,
  };

  try {
    // 1. Collect live official source
    const collectionResult = await collectionService.collectSource(
      sourceConfig,
      isDryRun ? { readOnly: true, skipDbPersist: true, previousHash: null } : {}
    );
    outcome.httpStatus = collectionResult.httpStatus;

    if (collectionResult.status === 'FETCH_FAILED' || collectionResult.httpStatus !== 200 || !collectionResult.contentHash) {
      throw new Error(
        `Collection failed (status=${collectionResult.status}, http=${collectionResult.httpStatus}): ${collectionResult.error || 'no content hash'}`
      );
    }

    // 2. Fetch current active VERIFIED rates in fd_rates (for baseline anomaly checks & idempotency check)
    let activeVerifiedRates = [];
    if (!isDryRun && supabaseAdmin) {
      activeVerifiedRates = await fetchActiveVerifiedRatesForBank(supabaseAdmin, bankCode);
      outcome.activeVerifiedCount = activeVerifiedRates.length;
    }

    // 3. Extract, validate, and stage (read-only in dry-run)
    const anomalyBaselineRates = bankCode === 'ICICI'
      ? activeVerifiedRates.filter((r) => {
          const effDate = toIsoDateOnly(r.effective_from || r.effectiveFrom);
          return !effDate || effDate >= ICICI_STALE_SEED_CUTOFF;
        })
      : activeVerifiedRates;

    const stagingOptions = isDryRun
      ? { forceReExtract: true, requireLock: false, skipDbPersist: true, skipDbAccess: true, baselineRates: [] }
      : {
          forceReExtract: true,
          requireLock: false,
          baselineRates: anomalyBaselineRates.length > 0 ? anomalyBaselineRates : [],
        };

    const stagingReport = await stagingService.processCollectionResult(collectionResult, stagingOptions);

    outcome.extractedCount = stagingReport.candidates?.length || 0;
    outcome.validCount = stagingReport.validation?.validCount ?? stagingReport.validCount ?? 0;
    outcome.invalidCount = stagingReport.validation?.invalidCount ?? stagingReport.invalidCount ?? 0;
    outcome.anomalousCount = stagingReport.anomalies?.candidatesWithAnomalies ?? stagingReport.anomalousCount ?? 0;
    outcome.effectiveFrom = resolveBatchEffectiveFrom(stagingReport);

    if (!stagingReport.extracted || stagingReport.status === 'EXTRACTION_FAILED' || stagingReport.status === 'PARSER_UNAVAILABLE') {
      throw new Error(`Parser extraction failed (${stagingReport.status}): ${stagingReport.message || '0 candidates'}`);
    }
    if (outcome.extractedCount === 0) {
      throw new Error('Parser returned 0 candidates');
    }
    if (outcome.invalidCount > 0) {
      const errSample = (stagingReport.validation?.errors || []).slice(0, 3).join('; ');
      throw new Error(`Validation failed with ${outcome.invalidCount} invalid candidate(s)${errSample ? `: ${errSample}` : ''}`);
    }
    if (!outcome.effectiveFrom) {
      throw new Error('Missing valid live effectiveFrom date (YYYY-MM-DD)');
    }

    if (isDryRun) {
      const batchInspection = attestationService.inspectBaselineBatch({
        bankCode,
        sourceId,
        sourceUrl: sourceConfig.sourceUrl,
        effectiveUrl: collectionResult.effectiveUrl || collectionResult.sourceUrl,
        redirectChain: collectionResult.redirectChain || [],
        sourceType: sourceConfig.sourceType,
        sourceContentHash: collectionResult.contentHash,
        parserId: sourceConfig.parserId,
        parserVersion: sourceConfig.parserVersion,
        candidates: stagingReport.candidates,
        validationSummary: stagingReport.validation,
        anomalySummary: stagingReport.anomalies,
        effectiveFrom: outcome.effectiveFrom,
      });

      outcome.status = batchInspection.attestationEligibility ? 'DRY_RUN_ELIGIBLE' : 'DRY_RUN_ISSUES';
      if (!batchInspection.attestationEligibility) {
        outcome.error = batchInspection.attestationIssues.join('; ');
      }
      return outcome;
    }

    // 4. Compare active VERIFIED rows in fd_rates against newly extracted valid candidates BEFORE batch creation/promotion
    let scheduleDiff = compareCandidatesWithLiveRates({
      candidates: stagingReport.candidates,
      liveRates: activeVerifiedRates,
      batchEffectiveFrom: outcome.effectiveFrom,
    });

    if (
      !scheduleDiff.isAlreadyCurrent &&
      scheduleDiff.missingCandidates.length === 0 &&
      bankCode === 'ICICI' &&
      scheduleDiff.unmatchedLiveRows.some((r) => {
        const effDate = toIsoDateOnly(r.effective_from || r.effectiveFrom);
        return Boolean(effDate && effDate < ICICI_STALE_SEED_CUTOFF);
      })
    ) {
      await archiveStaleSeedRatesForBank({
        supabaseAdmin,
        bankCode,
        activeRates: activeVerifiedRates,
        adminUserId: prodAdminUserId,
        cutoffDate: ICICI_STALE_SEED_CUTOFF,
      });
      activeVerifiedRates = await fetchActiveVerifiedRatesForBank(supabaseAdmin, bankCode);
      outcome.activeVerifiedCount = activeVerifiedRates.length;
      scheduleDiff = compareCandidatesWithLiveRates({
        candidates: stagingReport.candidates,
        liveRates: activeVerifiedRates,
        batchEffectiveFrom: outcome.effectiveFrom,
      });
    }

    if (scheduleDiff.isAlreadyCurrent) {
      outcome.promotedCount = 0;
      outcome.activeVerifiedCount = scheduleDiff.liveCount;
      outcome.status = 'ALREADY_CURRENT';
      return outcome;
    }

    if (scheduleDiff.missingCandidates.length === 0) {
      throw new Error(
        `Live verified schedule count mismatch for ${bankCode}: all ${scheduleDiff.candidateCount} extracted slabs ` +
        `already match fd_rates, but ${scheduleDiff.unmatchedLiveRows.length} extra active VERIFIED row(s) remain ` +
        `(live=${scheduleDiff.liveCount}, extracted=${scheduleDiff.candidateCount})`
      );
    }

    // 5. Ensure staged candidates persisted, filter down to missing slabs only, and hydrate DB IDs
    if (stagingReport.persistedCount === 0) {
      throw new Error('Staging persistence wrote 0 rows to staged_rate_candidates');
    }

    const isPartialSubset = scheduleDiff.missingCandidates.length < stagingReport.candidates.length;
    if (isPartialSubset) {
      stagingReport.candidates = scheduleDiff.missingCandidates;
    }

    const missingIds = stagingReport.candidates.some((c) => !c.id);
    if (missingIds) {
      await hydrateStagedCandidateIds(supabaseAdmin, bankCode, collectionResult.contentHash, stagingReport.candidates);
    }

    // 6. Create Baseline Batch (scoped strictly to missing/changed candidates)
    const defaultBatchId = attestationService.generateBatchId(bankCode, sourceId, collectionResult.contentHash);
    const batchId = await resolveAttestationBatchId({
      attestationService,
      defaultBatchId,
      candidates: stagingReport.candidates,
      isPartialSubset,
    });

    const batchValidationSummary = isPartialSubset
      ? {
          ...(stagingReport.validation || {}),
          total: stagingReport.candidates.length,
          validCount: stagingReport.candidates.length,
          invalidCount: 0,
        }
      : stagingReport.validation;

    const batchAnomalySummary = isPartialSubset
      ? {
          ...(stagingReport.anomalies || {}),
          candidatesWithAnomalies: stagingReport.candidates.filter(
            (c) => Array.isArray(c.anomalyFlags) && c.anomalyFlags.length > 0
          ).length,
        }
      : stagingReport.anomalies;

    const pendingBatch = await attestationService.createBaselineBatch({
      batchId,
      bankCode,
      sourceId,
      sourceUrl: collectionResult.sourceUrl,
      effectiveUrl: collectionResult.effectiveUrl || collectionResult.sourceUrl,
      redirectChain: collectionResult.redirectChain || [],
      sourceType: sourceConfig.sourceType,
      sourceContentHash: collectionResult.contentHash,
      parserId: sourceConfig.parserId,
      parserVersion: sourceConfig.parserVersion,
      candidates: stagingReport.candidates,
      validationSummary: batchValidationSummary,
      anomalySummary: batchAnomalySummary,
      effectiveFrom: outcome.effectiveFrom,
      notes: `${bankCode} Production baseline schedule effective ${outcome.effectiveFrom}`,
    });

    // 7. Attest Baseline
    const attestedBatch = await attestationService.attestBaseline({
      attestationId: pendingBatch.id,
      adminUserId: prodAdminUserId,
      notes: 'Production baseline attestation',
    });

    // 8. Archive stale ICICI seed rows (< 2026-11-01) and any pre-batch legacy domain/tenure seed conflicts
    const activeBeforePromote = [...(await promotionService._getActiveVerifiedRates(bankCode))];
    const archivedLegacyIds = new Set();

    await archiveStaleSeedRatesForBank({
      supabaseAdmin,
      bankCode,
      activeRates: activeBeforePromote,
      adminUserId: prodAdminUserId,
      cutoffDate: ICICI_STALE_SEED_CUTOFF,
      archivedIds: archivedLegacyIds,
    });

    await reconcileConflictingPreBatchRates({
      supabaseAdmin,
      candidates: stagingReport.candidates,
      activeRates: activeBeforePromote,
      promotionService,
      adminUserId: prodAdminUserId,
      batchEffectiveFrom: outcome.effectiveFrom,
      archivedIds: archivedLegacyIds,
    });

    // 9. Promote all valid missing/changed slabs (callable + non-callable, regular + senior + super senior)
    const promoResult = await attestationService.promoteBaseline({
      attestationId: attestedBatch.id,
      adminUserId: prodAdminUserId,
      isCallable: 'all',
      dryRun: false,
    });
    outcome.promotedCount = promoResult.promotedCount || 0;

    // 10. Fallback via PromotionService for any remaining DRAFT/IN_REVIEW + VALID candidates in this scoped batch
    //     (handles dual-domain slabs like HDFC/CANARA/AXIS/BOB where DAYS & CALENDAR coexist,
    //      including slabs previously escalated to IN_REVIEW by automated policy runs)
    const { data: remainingCandidates, error: remErr } = await supabaseAdmin
      .from('staged_rate_candidates')
      .select('*')
      .eq('bank_code', bankCode)
      .eq('source_content_hash', collectionResult.contentHash)
      .eq('validation_status', 'VALID');

    if (remErr) {
      throw new Error(`Failed querying remaining unpromoted candidates: ${remErr.message}`);
    }

    const targetCandidateIds = new Set(
      stagingReport.candidates.map((c) => c.id || c._candidate_id || c.stagedCandidateId).filter(Boolean)
    );
    const scopedRemainingDrafts = (remainingCandidates || []).filter((r) => {
      const status = r.staging_status || r.stagingStatus;
      if (status !== 'DRAFT' && status !== 'IN_REVIEW') return false;
      return targetCandidateIds.size === 0 || targetCandidateIds.has(r.id);
    });

    if (scopedRemainingDrafts.length > 0) {
      const activeRates = await promotionService._getActiveVerifiedRates(bankCode);
      const fallbackPromotedCount = await promoteRemainingValidDrafts({
        candidates: scopedRemainingDrafts,
        activeRates,
        promotionService,
        adminUserId: prodAdminUserId,
        bankCode,
        batchId: attestedBatch.batchId,
      });
      outcome.promotedCount += fallbackPromotedCount;
    }

    // 11. Verify active VERIFIED count in Production fd_rates
    const finalLiveRates = await fetchActiveVerifiedRatesForBank(supabaseAdmin, bankCode);
    outcome.activeVerifiedCount = finalLiveRates.length;
    outcome.status = 'PROMOTED';
    return outcome;
  } catch (err) {
    outcome.status = 'FAILED';
    outcome.error = err.message;
    if (!isDryRun && supabaseAdmin) {
      try {
        const liveRates = await fetchActiveVerifiedRatesForBank(supabaseAdmin, bankCode);
        outcome.activeVerifiedCount = liveRates.length;
      } catch {
        // Preserve original failure reason and keep last known activeVerifiedCount if count query fails
      }
    }
    console.error(`[${bankCode}] ERROR: ${err.message}`);
    return outcome;
  }
}

async function main() {
  const { isDryRun, isExecute } = parseCliFlags(process.argv.slice(2));
  const envInfo = loadAndValidateProductionEnv(isExecute);

  // Require Supabase-dependent services AFTER env loading and fail-closed validation
  const { supabaseAdmin, isSupabaseAvailable } = require('../supabase/supabase_client');
  const { RateCollectionService } = require('../collectors/collection_service');
  const { defaultRegistry } = require('../collectors/source_registry');
  const { CandidateStagingService } = require('../staging/candidate_staging_service');
  const { BaselineAttestationService } = require('../attestation/baseline_attestation_service');
  const { PromotionService } = require('../promotion/promotion_service');

  const sources = defaultRegistry.getAllSources();

  console.log('================================================================');
  console.log(' FeroCalc Production 16-Bank Onboarding & Promotion Runner      ');
  console.log('================================================================');
  console.log(`Mode:              ${isDryRun ? 'DRY-RUN (Zero DB/Auth Mutations)' : 'EXECUTE (Live Production)'}`);
  console.log(`Target Project:    ${envInfo.targetRef}`);
  console.log(`Registry Sources:  ${sources.length}`);

  let prodAdminUserId = null;
  let systemBotUserId = null;
  let bankMap = new Map();

  if (envInfo.hasDbCredentials && isSupabaseAvailable() && supabaseAdmin) {
    ({ prodAdminUserId, systemBotUserId } = await ensureProductionAuthIdentities(supabaseAdmin, { isDryRun }));
    bankMap = await seedAllBanks(supabaseAdmin, sources, { isDryRun });
    await upsertAllRateSources(supabaseAdmin, sources, bankMap, { isDryRun });
  } else if (isDryRun) {
    console.log('\n[DRY-RUN] Skipping DB/Auth read-only checks (service-role/anon keys not supplied). Running live source collection & parser checks.');
  } else {
    throw new Error('SAFETY FAIL-CLOSED: Supabase Admin client unavailable in --execute mode.');
  }

  console.log('\n--- Step D: Collect, Stage, Attest & Promote All 16 Banks ---');
  const collectionService = new RateCollectionService({ skipDbPersist: isDryRun });
  const stagingService = new CandidateStagingService();
  const attestationService = new BaselineAttestationService({ skipDbPersist: isDryRun });
  const promotionService = new PromotionService();

  const results = [];
  for (const sourceConfig of sources) {
    console.log(`\n[${sourceConfig.bankCode}] Processing ${sourceConfig.id}...`);
    const res = await onboardSingleBank(sourceConfig, {
      isDryRun,
      supabaseAdmin,
      collectionService,
      stagingService,
      attestationService,
      promotionService,
      prodAdminUserId,
    });
    results.push(res);
    console.log(
      `[${res.bankCode}] Status=${res.status}, HTTP=${res.httpStatus ?? 'N/A'}, ` +
      `EffectiveFrom=${res.effectiveFrom || 'N/A'}, Extracted=${res.extractedCount}, ` +
      `Valid=${res.validCount}, Invalid=${res.invalidCount}, Promoted=${res.promotedCount}, ` +
      `LiveVerified=${res.activeVerifiedCount}${res.error ? `, Note=${res.error}` : ''}`
    );
  }

  console.log('\n================================================================');
  console.log(' PRODUCTION ONBOARDING SUMMARY                                  ');
  console.log('================================================================');
  if (prodAdminUserId || systemBotUserId) {
    console.log(`PROD_ADMIN_USER_ID=${prodAdminUserId || 'NOT_CREATED_DRY_RUN'}`);
    console.log(`SYSTEM_BOT_USER_ID=${systemBotUserId || 'NOT_CREATED_DRY_RUN'}`);
  }
  console.table(
    results.map((r) => ({
      bankCode: r.bankCode,
      status: r.status,
      http: r.httpStatus,
      effectiveFrom: r.effectiveFrom || '-',
      extracted: r.extractedCount,
      invalid: r.invalidCount,
      anomalies: r.anomalousCount,
      promoted: r.promotedCount,
      liveVerified: r.activeVerifiedCount,
    }))
  );

  const attentionList = results.filter((r) => r.status === 'FAILED' || r.status === 'DRY_RUN_ISSUES');
  if (attentionList.length > 0) {
    console.log('\nSources Needing Attention:');
    for (const item of attentionList) {
      console.log(`  - ${item.bankCode} (${item.sourceId}): ${item.error}`);
    }
  }
}

if (require.main === module) {
  main().catch((err) => {
    console.error('PRODUCTION ONBOARDING RUNNER FAILED:', err.message);
    process.exit(1);
  });
}

module.exports = {
  parseCliFlags,
  loadAndValidateProductionEnv,
  BANK_CATALOG_META,
  PROD_PROJECT_REF,
  ICICI_STALE_SEED_CUTOFF,
  normalizeBoundaryOperator,
  normalizeCalendarBounds,
  buildCandidateMatchKey,
  buildLiveScheduleIdentityKey,
  isSlabLiveAndIdentical,
  compareCandidatesWithLiveRates,
  fetchActiveVerifiedRatesForBank,
  resolveAttestationBatchId,
  isPreBatchLegacyRate,
  archiveVerifiedRateRecord,
  archiveStaleSeedRatesForBank,
  reconcileConflictingPreBatchRates,
  promoteRemainingValidDrafts,
  onboardSingleBank,
};
