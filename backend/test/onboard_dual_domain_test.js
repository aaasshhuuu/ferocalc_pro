// FeroCalc Verified FD Rate Engine — Production Onboarding Dual-Domain & Stale Seed Regression Tests
// Covers:
// 1. Same-batch dual-domain slabs (HDFC 38, CANARA 24, AXIS 36, BOB 30) promoting 100% without tenure_domain mismatch
// 2. Fallback retry when RPC rejects with tenure_domain mismatch
// 3. Stale ICICI seed archival (< 2026-11-01) leaving only 52 current 2026-11-27 slabs (and leaving UNITY_SFB untouched)
// 4. Multi-conflict pre-batch legacy reconciliation preserving same-batch slabs during partial re-runs

'use strict';

const assert = require('assert');
const crypto = require('crypto');
const { BaselineAttestationService } = require('../attestation/baseline_attestation_service');
const { PromotionService } = require('../promotion/promotion_service');
const {
  ICICI_STALE_SEED_CUTOFF,
  isPreBatchLegacyRate,
  archiveStaleSeedRatesForBank,
  reconcileConflictingPreBatchRates,
  promoteRemainingValidDrafts,
  compareCandidatesWithLiveRates,
  onboardSingleBank,
} = require('../scripts/onboard_all_banks_production');

let passed = 0;
let failed = 0;

function runTest(name, fn) {
  try {
    fn();
    console.log(`  PASS: ${name}`);
    passed++;
  } catch (err) {
    console.error(`  FAIL: ${name}`);
    console.error(`        ${err.message}`);
    failed++;
  }
}

async function runAsyncTest(name, fn) {
  try {
    await fn();
    console.log(`  PASS: ${name}`);
    passed++;
  } catch (err) {
    console.error(`  FAIL: ${name}`);
    console.error(`        ${err.message}`);
    failed++;
  }
}

function getApprovedSourceUrl(bankCode) {
  const domainMap = {
    HDFC: 'https://hdfcbank.com/fd-rates',
    CANARA: 'https://canarabank.bank.in/fd-rates',
    AXIS: 'https://axisbank.com/fd-rates',
    BOB: 'https://bankofbaroda.bank.in/fd-rates',
    ICICI: 'https://icicibank.com/fd-rates',
  };
  return domainMap[bankCode] || 'https://example.bank.in/fd-rates';
}

function makeCandidate({
  bankCode,
  customerType = 'REGULAR',
  tenureDomain = 'DAYS',
  tenureLabel,
  minTenureDays = null,
  maxTenureDays = null,
  minYears = null,
  minMonths = null,
  minDaysCal = null,
  minOperator = null,
  maxYears = null,
  maxMonths = null,
  maxDaysCal = null,
  maxOperator = null,
  interestRate = 7.0,
  rateCategory = 'STANDARD',
  schemeName = null,
  effectiveFrom = '2026-11-27',
  isCallable = true,
}) {
  const id = crypto.randomUUID();
  const sourceUrl = getApprovedSourceUrl(bankCode);
  return {
    id,
    candidateId: id,
    bankCode,
    bank_code: bankCode,
    bankId: bankCode,
    bank_id: bankCode,
    productType: 'RETAIL_DOMESTIC_TERM_DEPOSIT',
    product_type: 'RETAIL_DOMESTIC_TERM_DEPOSIT',
    customerType,
    customer_type: customerType,
    tenureDomain,
    tenure_domain: tenureDomain,
    tenureLabel,
    tenure_label: tenureLabel,
    sourceTenureText: tenureLabel,
    source_tenure_text: tenureLabel,
    minTenureDays,
    min_tenure_days: minTenureDays,
    maxTenureDays,
    max_tenure_days: maxTenureDays,
    minYears,
    min_years: minYears,
    minMonths,
    min_months: minMonths,
    minDaysCal,
    min_days_cal: minDaysCal,
    minOperator,
    min_operator: minOperator,
    maxYears,
    max_years: maxYears,
    maxMonths,
    max_months: maxMonths,
    maxDaysCal,
    max_days_cal: maxDaysCal,
    maxOperator,
    max_operator: maxOperator,
    interestRate,
    interest_rate: interestRate,
    rateCategory,
    rate_category: rateCategory,
    schemeName,
    scheme_name: schemeName,
    isCallable,
    is_callable: isCallable,
    minDeposit: 10000,
    min_deposit: 10000,
    maxDeposit: 29999999,
    max_deposit: 29999999,
    effectiveFrom,
    effective_from: effectiveFrom,
    validationStatus: 'VALID',
    validation_status: 'VALID',
    stagingStatus: 'DRAFT',
    staging_status: 'DRAFT',
    sourceUrl,
    source_url: sourceUrl,
    sourceContentHash: 'c'.repeat(64),
    source_content_hash: 'c'.repeat(64),
    parserId: `${bankCode.toLowerCase()}_parser`,
    parser_id: `${bankCode.toLowerCase()}_parser`,
    parserVersion: '1.0.0',
    parser_version: '1.0.0',
  };
}

/**
 * Stateful mock Supabase client enforcing Postgres promote_staged_candidate
 * domain-integrity guards and transition_rate_status archiving.
 */
function createStatefulMockSupabase({ bankCode, candidates, initialRates = [] }) {
  const bankUuid = crypto.randomUUID();
  const rateMap = new Map(initialRates.map((r) => [r.id, { ...r, bank_id: bankUuid }]));
  const candMap = new Map(candidates.map((c) => [c.id, { ...c }]));
  const transitionCalls = [];

  const mockDb = {
    rateMap,
    candMap,
    transitionCalls,
    promoteRpcCalls: [],
    async rpc(fnName, params) {
      if (fnName === 'transition_rate_status') {
        const rate = rateMap.get(params.p_rate_id);
        if (!rate) return { data: null, error: { message: `Rate ${params.p_rate_id} not found` } };
        rate.status = params.p_new_status;
        transitionCalls.push({ ...params });
        return { data: [{ id: rate.id, status: rate.status }], error: null };
      }

      if (fnName === 'promote_staged_candidate') {
        mockDb.promoteRpcCalls.push({ ...params });
        const cand = candMap.get(params.p_staged_candidate_id);
        if (!cand) {
          return { data: null, error: { message: `Candidate ${params.p_staged_candidate_id} not found` } };
        }

        const candDomain = String(cand.tenure_domain || cand.tenureDomain || 'DAYS').toUpperCase().trim();
        let supersededId = null;

        if (params.p_supersede_rate_id) {
          const oldRate = rateMap.get(params.p_supersede_rate_id);
          if (!oldRate) {
            return { data: null, error: { message: `Previous rate ${params.p_supersede_rate_id} not found` } };
          }
          const oldDomain = String(oldRate.tenure_domain || oldRate.tenureDomain || 'DAYS').toUpperCase().trim();
          if (oldDomain !== candDomain) {
            return {
              data: null,
              error: {
                message: `tenure_domain mismatch between candidate (${candDomain}) and previous rate (${oldDomain})`,
              },
            };
          }
          const oldEffMs = oldRate.effective_from ? new Date(oldRate.effective_from).getTime() : null;
          const newEffMs = params.p_effective_at ? new Date(params.p_effective_at).getTime() : null;
          if (oldEffMs !== null && newEffMs !== null && newEffMs <= oldEffMs) {
            return {
              data: null,
              error: {
                message: 'new row for relation "fd_rates" violates check constraint "fd_rates_validity_window"',
              },
            };
          }
          oldRate.status = 'ARCHIVED';
          oldRate.effective_until = params.p_effective_at;
          supersededId = oldRate.id;
        }

        const newId = crypto.randomUUID();
        const inserted = {
          id: newId,
          bank_id: bankUuid,
          bankCode,
          bank_code: bankCode,
          customer_type: cand.customer_type,
          product_type: cand.product_type,
          tenure_domain: candDomain,
          source_tenure_text: cand.tenure_label,
          min_tenure_days: candDomain === 'DAYS' ? cand.min_tenure_days : null,
          max_tenure_days: candDomain === 'DAYS' ? cand.max_tenure_days : null,
          min_years: candDomain === 'CALENDAR' ? (cand.min_years ?? 0) : null,
          min_months: candDomain === 'CALENDAR' ? (cand.min_months ?? 0) : null,
          min_days_cal: candDomain === 'CALENDAR' ? (cand.min_days_cal ?? 0) : null,
          min_operator: candDomain === 'CALENDAR' ? cand.min_operator : null,
          max_years: candDomain === 'CALENDAR' ? (cand.max_years ?? 0) : null,
          max_months: candDomain === 'CALENDAR' ? (cand.max_months ?? 0) : null,
          max_days_cal: candDomain === 'CALENDAR' ? (cand.max_days_cal ?? 0) : null,
          max_operator: candDomain === 'CALENDAR' ? cand.max_operator : null,
          interest_rate: cand.interest_rate,
          min_deposit: cand.min_deposit != null ? Number(cand.min_deposit) : (cand.minDeposit != null ? Number(cand.minDeposit) : 0),
          max_deposit: cand.max_deposit != null ? Number(cand.max_deposit) : (cand.maxDeposit != null ? Number(cand.maxDeposit) : null),
          is_callable: cand.is_callable,
          rate_category: cand.rate_category,
          scheme_name: cand.scheme_name,
          effective_from: params.p_effective_at,
          effective_until: null,
          status: 'VERIFIED',
          banks: { short_name: bankCode },
        };
        rateMap.set(newId, inserted);
        cand.staging_status = 'PROMOTED';
        cand.stagingStatus = 'PROMOTED';
        cand.promoted_rate_id = newId;
        cand.promotedRateId = newId;

        return {
          data: [{ new_rate_id: newId, superseded_rate_id: supersededId }],
          error: null,
        };
      }

      return { data: null, error: { message: `Unknown RPC ${fnName}` } };
    },
    from(table) {
      if (table === 'banks') {
        return {
          select() {
            return {
              eq() {
                return {
                  single: async () => ({ data: { id: bankUuid }, error: null }),
                  maybeSingle: async () => ({ data: { id: bankUuid }, error: null }),
                };
              },
            };
          },
        };
      }
      if (table === 'fd_rates') {
        return {
          select() {
            const filters = {};
            const isFilters = {};
            const chain = {
              eq(col, val) {
                filters[col] = val;
                return chain;
              },
              is(col, val) {
                isFilters[col] = val;
                return chain;
              },
              then(resolve) {
                const rows = [...rateMap.values()].filter((r) => {
                  for (const [k, v] of Object.entries(filters)) {
                    if (r[k] !== v) return false;
                  }
                  for (const [k, v] of Object.entries(isFilters)) {
                    if ((r[k] ?? null) !== v) return false;
                  }
                  return true;
                });
                resolve({ data: rows, error: null });
              },
            };
            return chain;
          },
          update(patch) {
            return {
              async eq(col, val) {
                for (const row of rateMap.values()) {
                  if (row[col] === val) Object.assign(row, patch);
                }
                return { data: null, error: null };
              },
            };
          },
        };
      }
      if (table === 'staged_rate_candidates') {
        return {
          select() {
            const filters = {};
            const chain = {
              eq(col, val) {
                filters[col] = val;
                return chain;
              },
              then(resolve) {
                const rows = [...candMap.values()].filter((c) => {
                  for (const [k, v] of Object.entries(filters)) {
                    if (c[k] !== v) return false;
                  }
                  return true;
                });
                resolve({ data: rows, error: null });
              },
            };
            return chain;
          },
          update(patch) {
            return {
              async eq(col, val) {
                for (const cand of candMap.values()) {
                  if (cand[col] === val) Object.assign(cand, patch);
                }
                return { data: null, error: null };
              },
            };
          },
        };
      }
      throw new Error(`Unexpected table ${table}`);
    },
  };

  return mockDb;
}

function buildDualDomainBatch(bankCode, totalSlabs, dualPairs) {
  const candidates = [];
  for (const pair of dualPairs) {
    candidates.push(makeCandidate({ bankCode, ...pair.cal }));
    candidates.push(makeCandidate({ bankCode, ...pair.days }));
  }
  let dayStart = 1000;
  while (candidates.length < totalSlabs) {
    const dayEnd = dayStart + 10;
    const customerType = candidates.length % 2 === 0 ? 'REGULAR' : 'SENIOR_CITIZEN';
    candidates.push(
      makeCandidate({
        bankCode,
        customerType,
        tenureDomain: 'DAYS',
        tenureLabel: `${dayStart} - ${dayEnd} Days`,
        minTenureDays: dayStart,
        maxTenureDays: dayEnd,
        interestRate: customerType === 'SENIOR_CITIZEN' ? 6.5 : 6.0,
      })
    );
    if (customerType === 'SENIOR_CITIZEN') dayStart = dayEnd + 1;
  }
  return candidates;
}

async function runBankDualDomainScenario(bankCode, totalSlabs, dualPairs, initialRates = []) {
  const adminUserId = crypto.randomUUID();
  const candidates = buildDualDomainBatch(bankCode, totalSlabs, dualPairs);
  const mockDb = createStatefulMockSupabase({ bankCode, candidates, initialRates });

  const promotionService = new PromotionService({
    supabaseClient: mockDb,
    isOfflineTestMode: true,
  });

  const attestationService = new BaselineAttestationService({
    promotionService,
    skipDbPersist: true,
  });

  const sourceUrl = getApprovedSourceUrl(bankCode);
  const pending = await attestationService.createBaselineBatch({
    batchId: `batch-${bankCode.toLowerCase()}-test`,
    bankCode,
    sourceId: `${bankCode.toLowerCase()}-retail-domestic`,
    sourceUrl,
    effectiveUrl: sourceUrl,
    sourceType: 'HTML',
    sourceContentHash: 'c'.repeat(64),
    parserId: `${bankCode.toLowerCase()}_parser`,
    parserVersion: '1.0.0',
    candidates,
    validationSummary: { validCount: candidates.length, invalidCount: 0 },
    anomalySummary: { candidatesWithAnomalies: 0 },
    effectiveFrom: '2026-11-27',
  });

  const attested = await attestationService.attestBaseline({
    attestationId: pending.id,
    adminUserId,
    notes: 'Test attestation',
  });

  const activeBefore = [...(await promotionService._getActiveVerifiedRates(bankCode))];
  const archivedIds = new Set();
  await reconcileConflictingPreBatchRates({
    supabaseAdmin: mockDb,
    candidates,
    activeRates: activeBefore,
    promotionService,
    adminUserId,
    batchEffectiveFrom: '2026-11-27',
    archivedIds,
  });

  const baselineRes = await attestationService.promoteBaseline({
    attestationId: attested.id,
    adminUserId,
    isCallable: 'all',
    dryRun: false,
  });

  const remainingDrafts = candidates.filter(
    (c) => mockDb.candMap.get(c.id)?.staging_status === 'DRAFT'
  );
  const activeAfterBaseline = await promotionService._getActiveVerifiedRates(bankCode);
  const fallbackPromoted = await promoteRemainingValidDrafts({
    candidates: remainingDrafts,
    activeRates: activeAfterBaseline,
    promotionService,
    adminUserId,
    bankCode,
    batchId: attested.batchId,
  });

  const activeFinal = await promotionService._getActiveVerifiedRates(bankCode);
  return {
    totalPromoted: baselineRes.promotedCount + fallbackPromoted,
    activeFinalCount: activeFinal.length,
    remainingDraftsAfter: [...mockDb.candMap.values()].filter((c) => c.staging_status !== 'PROMOTED').length,
  };
}

async function main() {
  console.log('==============================================================');
  console.log('Production Onboarding Dual-Domain & Stale Seed Regression Suite');
  console.log('==============================================================');

  await runAsyncTest('1. CANARA (24), AXIS (36), BOB (30), HDFC (38) dual-domain batches promote 100% cleanly', async () => {
    const canara = await runBankDualDomainScenario('CANARA', 24, [
      {
        cal: {
          customerType: 'REGULAR',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 Year & above to less than 2 Years (Except 444 days)',
          minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
          maxYears: 2, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
          interestRate: 6.25,
        },
        days: {
          customerType: 'REGULAR',
          tenureDomain: 'DAYS',
          tenureLabel: '444 Days',
          minTenureDays: 444, maxTenureDays: 444,
          rateCategory: 'SPECIAL_SCHEME', schemeName: 'CANARA_444',
          interestRate: 6.60,
        },
      },
      {
        cal: {
          customerType: 'SENIOR_CITIZEN',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 Year & above to less than 2 Years (Except 444 days)',
          minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
          maxYears: 2, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
          interestRate: 6.75,
        },
        days: {
          customerType: 'SENIOR_CITIZEN',
          tenureDomain: 'DAYS',
          tenureLabel: '444 Days',
          minTenureDays: 444, maxTenureDays: 444,
          rateCategory: 'SPECIAL_SCHEME', schemeName: 'CANARA_444',
          interestRate: 7.10,
        },
      },
    ]);
    assert.strictEqual(canara.totalPromoted, 24);
    assert.strictEqual(canara.activeFinalCount, 24);
    assert.strictEqual(canara.remainingDraftsAfter, 0);

    const axis = await runBankDualDomainScenario('AXIS', 36, [
      {
        cal: {
          customerType: 'REGULAR',
          tenureDomain: 'CALENDAR',
          tenureLabel: '3 months 25 days < 4 months',
          minYears: 0, minMonths: 3, minDaysCal: 25, minOperator: 'GTE',
          maxYears: 0, maxMonths: 4, maxDaysCal: 0, maxOperator: 'LT',
          interestRate: 4.5,
        },
        days: {
          customerType: 'REGULAR',
          tenureDomain: 'DAYS',
          tenureLabel: '88 days to 3 months 24 days',
          minTenureDays: 88, maxTenureDays: 115,
          interestRate: 4.25,
        },
      },
    ]);
    assert.strictEqual(axis.totalPromoted, 36);
    assert.strictEqual(axis.activeFinalCount, 36);
    assert.strictEqual(axis.remainingDraftsAfter, 0);

    const bob = await runBankDualDomainScenario('BOB', 30, [
      {
        cal: {
          customerType: 'REGULAR',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 year',
          minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
          maxYears: 1, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LTE',
          interestRate: 6.5,
        },
        days: {
          customerType: 'REGULAR',
          tenureDomain: 'DAYS',
          tenureLabel: 'Above 1 year to 400 days',
          minTenureDays: 366, maxTenureDays: 400,
          interestRate: 6.75,
        },
      },
    ]);
    assert.strictEqual(bob.totalPromoted, 30);
    assert.strictEqual(bob.activeFinalCount, 30);
    assert.strictEqual(bob.remainingDraftsAfter, 0);

    // HDFC with 2 pre-batch conflicting legacy DAYS seed rows + same-batch dual-domain slabs
    const legacyHdfcSeeds = [
      {
        id: crypto.randomUUID(),
        bank_id: 'HDFC',
        bankCode: 'HDFC',
        customer_type: 'REGULAR',
        product_type: 'RETAIL_DOMESTIC_TERM_DEPOSIT',
        tenure_domain: 'DAYS',
        min_tenure_days: 365,
        max_tenure_days: 540,
        interest_rate: 6.10,
        is_callable: true,
        rate_category: 'STANDARD',
        effective_from: '2026-04-01T00:00:00.000Z',
        effective_until: null,
        status: 'VERIFIED',
        banks: { short_name: 'HDFC' },
      },
      {
        id: crypto.randomUUID(),
        bank_id: 'HDFC',
        bankCode: 'HDFC',
        customer_type: 'REGULAR',
        product_type: 'RETAIL_DOMESTIC_TERM_DEPOSIT',
        tenure_domain: 'DAYS',
        min_tenure_days: 541,
        max_tenure_days: 729,
        interest_rate: 6.20,
        is_callable: true,
        rate_category: 'STANDARD',
        effective_from: '2026-04-01T00:00:00.000Z',
        effective_until: null,
        status: 'VERIFIED',
        banks: { short_name: 'HDFC' },
      },
    ];

    const hdfc = await runBankDualDomainScenario(
      'HDFC',
      38,
      [
        {
          cal: {
            customerType: 'REGULAR',
            tenureDomain: 'CALENDAR',
            tenureLabel: '1 Year to < 2 Years',
            minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
            maxYears: 2, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
            interestRate: 6.60,
          },
          days: {
            customerType: 'REGULAR',
            tenureDomain: 'DAYS',
            tenureLabel: '18 Months to < 21 Months',
            minTenureDays: 548, maxTenureDays: 639,
            interestRate: 7.05,
          },
        },
      ],
      legacyHdfcSeeds
    );
    assert.strictEqual(hdfc.totalPromoted, 38);
    assert.strictEqual(hdfc.activeFinalCount, 38);
    assert.strictEqual(hdfc.remainingDraftsAfter, 0);
  });

  await runAsyncTest('2. Fallback retry handles tenure_domain mismatch thrown by RPC cleanly', async () => {
    const adminUserId = crypto.randomUUID();
    const calRate = {
      id: crypto.randomUUID(),
      bank_id: 'HDFC',
      bankCode: 'HDFC',
      customer_type: 'REGULAR',
      product_type: 'RETAIL_DOMESTIC_TERM_DEPOSIT',
      tenure_domain: 'CALENDAR',
      min_years: 1, min_months: 0, min_days_cal: 0, min_operator: 'GTE',
      max_years: 1, max_months: 0, max_days_cal: 0, max_operator: 'LTE',
      interest_rate: 6.6,
      is_callable: true,
      rate_category: 'STANDARD',
      effective_from: '2026-11-27T00:00:00.000Z',
      effective_until: null,
      status: 'VERIFIED',
    };
    const daysCandidate = makeCandidate({
      bankCode: 'HDFC',
      customerType: 'REGULAR',
      tenureDomain: 'DAYS',
      tenureLabel: '365 Days Special',
      minTenureDays: 365,
      maxTenureDays: 365,
      interestRate: 6.8,
    });

    const mockDb = createStatefulMockSupabase({
      bankCode: 'HDFC',
      candidates: [daysCandidate],
      initialRates: [calRate],
    });
    const promotionService = new PromotionService({
      supabaseClient: mockDb,
      isOfflineTestMode: true,
    });

    // Simulate an initial diff call returning RATE_CHANGED with opposite-domain record
    // so first promoteCandidate fails with tenure_domain mismatch and triggers catch-retry
    const origDiff = promotionService.diffEngine.diffCandidate.bind(promotionService.diffEngine);
    let diffCalls = 0;
    promotionService.diffEngine.diffCandidate = (cand, active) => {
      diffCalls++;
      if (diffCalls <= 2 && active.some((r) => r.tenure_domain === 'CALENDAR')) {
        return {
          diffType: 'RATE_CHANGED',
          hasChanged: true,
          previousRecord: calRate,
        };
      }
      return origDiff(cand, active);
    };

    const promoted = await promoteRemainingValidDrafts({
      candidates: [daysCandidate],
      activeRates: [calRate],
      promotionService,
      adminUserId,
      bankCode: 'HDFC',
      batchId: 'batch-hdfc-fallback',
    });

    assert.strictEqual(promoted, 1);
    assert.strictEqual(daysCandidate.staging_status, 'PROMOTED');
    assert.ok(diffCalls >= 3);
  });

  await runAsyncTest('3. Stale ICICI seed archival archives all 26 rows (< 2026-11-01) leaving 52 current 2026-11-27 slabs', async () => {
    const adminUserId = crypto.randomUUID();
    const initialRates = [];
    for (let i = 0; i < 26; i++) {
      initialRates.push({
        id: `icici-stale-${i}`,
        bank_id: 'ICICI',
        status: 'VERIFIED',
        tenure_domain: 'DAYS',
        effective_from: '2026-05-15T00:00:00.000Z',
        effective_until: null,
      });
    }
    for (let i = 0; i < 52; i++) {
      initialRates.push({
        id: `icici-live-${i}`,
        bank_id: 'ICICI',
        status: 'VERIFIED',
        tenure_domain: 'DAYS',
        effective_from: '2026-11-27T00:00:00.000Z',
        effective_until: null,
      });
    }

    const mockDb = createStatefulMockSupabase({
      bankCode: 'ICICI',
      candidates: [],
      initialRates,
    });

    const activeRates = [...mockDb.rateMap.values()];
    const archivedCount = await archiveStaleSeedRatesForBank({
      supabaseAdmin: mockDb,
      bankCode: 'ICICI',
      activeRates,
      adminUserId,
      cutoffDate: ICICI_STALE_SEED_CUTOFF,
    });

    assert.strictEqual(archivedCount, 26);
    assert.strictEqual(activeRates.length, 52);
    assert.strictEqual(mockDb.transitionCalls.length, 26);
    assert.ok(mockDb.transitionCalls.every((c) => c.p_new_status === 'ARCHIVED'));

    const remainingLive = [...mockDb.rateMap.values()].filter((r) => r.status === 'VERIFIED');
    assert.strictEqual(remainingLive.length, 52);
    assert.ok(remainingLive.every((r) => r.id.startsWith('icici-live-')));

    // UNITY_SFB current schedule effective 2026-06-11 must NOT be archived by ICICI cleanup
    const unityActive = [{ id: 'unity-1', status: 'VERIFIED', effective_from: '2026-06-11T00:00:00.000Z' }];
    const unityArchived = await archiveStaleSeedRatesForBank({
      supabaseAdmin: mockDb,
      bankCode: 'UNITY_SFB',
      activeRates: unityActive,
      adminUserId,
    });
    assert.strictEqual(unityArchived, 0);
    assert.strictEqual(unityActive.length, 1);
  });

  runTest('4. isPreBatchLegacyRate protects same-batch slabs while flagging older seed rows', () => {
    assert.strictEqual(isPreBatchLegacyRate({ effective_from: '2026-04-01T00:00:00.000Z' }, '2026-11-27'), true);
    assert.strictEqual(isPreBatchLegacyRate({ effective_from: '2026-11-27T00:00:00.000Z' }, '2026-11-27'), false);
    assert.strictEqual(isPreBatchLegacyRate({ effective_from: '2026-11-27' }, '2026-11-27'), false);
  });

  function candidateToLiveRateRow(c, overrides = {}) {
    const domain = String(c.tenureDomain || c.tenure_domain || 'DAYS').toUpperCase().trim();
    const eff = c.effectiveFrom || c.effective_from || '2026-11-27';
    return {
      id: crypto.randomUUID(),
      bank_id: c.bankCode,
      bankCode: c.bankCode,
      bank_code: c.bankCode,
      customer_type: c.customerType || c.customer_type,
      product_type: c.productType || c.product_type || 'RETAIL_DOMESTIC_TERM_DEPOSIT',
      tenure_domain: domain,
      source_tenure_text: c.tenureLabel || c.tenure_label,
      min_tenure_days: domain === 'DAYS' ? (c.minTenureDays ?? c.min_tenure_days) : null,
      max_tenure_days: domain === 'DAYS' ? (c.maxTenureDays ?? c.max_tenure_days) : null,
      min_years: domain === 'CALENDAR' ? (c.minYears ?? c.min_years ?? 0) : null,
      min_months: domain === 'CALENDAR' ? (c.minMonths ?? c.min_months ?? 0) : null,
      min_days_cal: domain === 'CALENDAR' ? (c.minDaysCal ?? c.min_days_cal ?? 0) : null,
      min_operator: domain === 'CALENDAR' ? (c.minOperator || c.min_operator) : null,
      max_years: domain === 'CALENDAR' ? (c.maxYears ?? c.max_years ?? 0) : null,
      max_months: domain === 'CALENDAR' ? (c.maxMonths ?? c.max_months ?? 0) : null,
      max_days_cal: domain === 'CALENDAR' ? (c.maxDaysCal ?? c.max_days_cal ?? 0) : null,
      max_operator: domain === 'CALENDAR' ? (c.maxOperator || c.max_operator) : null,
      interest_rate: Number(c.interestRate ?? c.interest_rate),
      min_deposit: c.minDeposit != null ? Number(c.minDeposit) : (c.min_deposit != null ? Number(c.min_deposit) : 0),
      max_deposit: c.maxDeposit != null ? Number(c.maxDeposit) : (c.max_deposit != null ? Number(c.max_deposit) : null),
      is_callable: c.isCallable !== undefined ? Boolean(c.isCallable) : Boolean(c.is_callable ?? true),
      rate_category: c.rateCategory || c.rate_category || 'STANDARD',
      scheme_name: c.schemeName ?? c.scheme_name ?? null,
      effective_from: `${eff}T00:00:00+00:00`,
      effective_until: null,
      status: 'VERIFIED',
      banks: { short_name: c.bankCode },
      ...overrides,
    };
  }

  function buildOnboardMockEnv({ bankCode, extractedCandidates, initialLiveRates, contentHash = 'c'.repeat(64) }) {
    const adminUserId = crypto.randomUUID();
    const mockDb = createStatefulMockSupabase({
      bankCode,
      candidates: extractedCandidates,
      initialRates: initialLiveRates,
    });
    const promotionService = new PromotionService({
      supabaseClient: mockDb,
      isOfflineTestMode: true,
    });
    const attestationService = new BaselineAttestationService({
      promotionService,
      skipDbPersist: true,
    });

    const sourceUrl = getApprovedSourceUrl(bankCode);
    const sourceConfig = {
      id: `${bankCode.toLowerCase()}-retail-domestic`,
      bankCode,
      sourceUrl,
      sourceType: 'HTML',
      parserId: `${bankCode.toLowerCase()}_parser`,
      parserVersion: '1.0.0',
    };

    const callCounts = {
      createBaselineBatch: 0,
      attestBaseline: 0,
      promoteBaseline: 0,
      lastCreateBatchCandidates: null,
    };

    const origCreate = attestationService.createBaselineBatch.bind(attestationService);
    attestationService.createBaselineBatch = async (args) => {
      callCounts.createBaselineBatch++;
      callCounts.lastCreateBatchCandidates = [...(args.candidates || [])];
      return origCreate(args);
    };

    const origAttest = attestationService.attestBaseline.bind(attestationService);
    attestationService.attestBaseline = async (args) => {
      callCounts.attestBaseline++;
      return origAttest(args);
    };

    const origPromote = attestationService.promoteBaseline.bind(attestationService);
    attestationService.promoteBaseline = async (args) => {
      callCounts.promoteBaseline++;
      return origPromote(args);
    };

    const collectionService = {
      async collectSource() {
        return {
          sourceId: sourceConfig.id,
          bankCode,
          sourceUrl,
          effectiveUrl: sourceUrl,
          redirectChain: [],
          httpStatus: 200,
          status: 'UNCHANGED',
          contentHash,
        };
      },
    };

    const stagingService = {
      async processCollectionResult() {
        const eff = extractedCandidates.find((c) => c.effectiveFrom)?.effectiveFrom || null;
        return {
          sourceId: sourceConfig.id,
          bankCode,
          status: 'EXTRACTION_SUCCESS',
          sourceContentHash: contentHash,
          extracted: true,
          effectiveFrom: eff,
          candidates: extractedCandidates.map((c) => c),
          validation: {
            total: extractedCandidates.length,
            validCount: extractedCandidates.length,
            invalidCount: 0,
            errors: [],
          },
          anomalies: {
            hasAnomalies: false,
            candidatesWithAnomalies: 0,
            flags: [],
          },
          persistedCount: extractedCandidates.length,
        };
      },
    };

    return {
      adminUserId,
      mockDb,
      sourceConfig,
      callCounts,
      deps: {
        isDryRun: false,
        supabaseAdmin: mockDb,
        collectionService,
        stagingService,
        attestationService,
        promotionService,
        prodAdminUserId: adminUserId,
      },
    };
  }

  await runAsyncTest('5. Re-running --execute on identical live schedule marks ALREADY_CURRENT without supersession', async () => {
    const canaraCandidates = buildDualDomainBatch('CANARA', 24, [
      {
        cal: {
          customerType: 'REGULAR',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 Year & above to less than 2 Years',
          minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
          maxYears: 2, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
          interestRate: 6.25,
          effectiveFrom: '2026-11-02',
        },
        days: {
          customerType: 'REGULAR',
          tenureDomain: 'DAYS',
          tenureLabel: '444 Days',
          minTenureDays: 444, maxTenureDays: 444,
          rateCategory: 'SPECIAL_SCHEME', schemeName: 'CANARA_444',
          interestRate: 6.60,
          effectiveFrom: '2026-11-02',
        },
      },
      {
        cal: {
          customerType: 'SENIOR_CITIZEN',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 Year & above to less than 2 Years',
          minYears: null, minMonths: 3, minDaysCal: 25, minOperator: 'GTE',
          maxYears: null, maxMonths: 4, maxDaysCal: 0, maxOperator: 'LT',
          minTenureDays: 115, maxTenureDays: 120,
          interestRate: 6.75,
          effectiveFrom: '2026-11-02',
        },
        days: {
          customerType: 'SENIOR_CITIZEN',
          tenureDomain: 'DAYS',
          tenureLabel: '444 Days',
          minTenureDays: 444, maxTenureDays: 444,
          rateCategory: 'SPECIAL_SCHEME', schemeName: 'CANARA_444',
          interestRate: 7.10,
          effectiveFrom: '2026-11-02',
        },
      },
    ]);
    for (const c of canaraCandidates) {
      c.effectiveFrom = '2026-11-02';
      c.effective_from = '2026-11-02';
    }

    const liveRows = canaraCandidates.map((c) => candidateToLiveRateRow(c));
    const { sourceConfig, deps, callCounts, mockDb } = buildOnboardMockEnv({
      bankCode: 'CANARA',
      extractedCandidates: canaraCandidates,
      initialLiveRates: liveRows,
    });

    const outcome = await onboardSingleBank(sourceConfig, deps);
    assert.strictEqual(outcome.status, 'ALREADY_CURRENT');
    assert.strictEqual(outcome.promotedCount, 0);
    assert.strictEqual(outcome.activeVerifiedCount, 24);
    assert.strictEqual(outcome.extractedCount, 24);
    assert.strictEqual(callCounts.createBaselineBatch, 0);
    assert.strictEqual(callCounts.attestBaseline, 0);
    assert.strictEqual(callCounts.promoteBaseline, 0);
    assert.strictEqual(mockDb.promoteRpcCalls.length, 0);
  });

  await runAsyncTest('6. Schedule update with newer effectiveFrom or changed rate promotes cleanly without false ALREADY_CURRENT', async () => {
    const oldCandidates = buildDualDomainBatch('BOB', 6, []).map((c) => ({
      ...c,
      effectiveFrom: '2026-11-01',
      effective_from: '2026-11-01',
    }));
    const liveOldRows = oldCandidates.map((c) => candidateToLiveRateRow(c));

    // 6a: Same interest rates, newer effectiveFrom -> full promotion supersedes old rows cleanly
    const newDateCandidates = oldCandidates.map((c) => ({
      ...c,
      id: crypto.randomUUID(),
      effectiveFrom: '2026-11-27',
      effective_from: '2026-11-27',
    }));
    for (const c of newDateCandidates) c.candidateId = c.id;

    const envDateChanged = buildOnboardMockEnv({
      bankCode: 'BOB',
      extractedCandidates: newDateCandidates,
      initialLiveRates: liveOldRows,
    });
    const resDateChanged = await onboardSingleBank(envDateChanged.sourceConfig, envDateChanged.deps);
    assert.strictEqual(resDateChanged.status, 'PROMOTED');
    assert.strictEqual(resDateChanged.promotedCount, 6);
    assert.strictEqual(resDateChanged.activeVerifiedCount, 6);
    assert.strictEqual(envDateChanged.callCounts.lastCreateBatchCandidates.length, 6);

    // 6b: Same effectiveFrom, 1 slab rate changed -> only that 1 slab enters createBaselineBatch
    const sameDateCandidates = buildDualDomainBatch('BOB', 6, []);
    const liveSameDateRows = sameDateCandidates.map((c) => candidateToLiveRateRow(c));
    // Give the changed live row an older effective_from so superseding it passes validity window,
    // while keeping the other 5 on same effective_from 2026-11-27 to verify they are NOT touched
    liveSameDateRows[0].effective_from = '2026-11-01T00:00:00+00:00';
    sameDateCandidates[0].interestRate = Number(sameDateCandidates[0].interestRate) + 0.25;
    sameDateCandidates[0].interest_rate = sameDateCandidates[0].interestRate;

    const envOneRateChanged = buildOnboardMockEnv({
      bankCode: 'BOB',
      extractedCandidates: sameDateCandidates,
      initialLiveRates: liveSameDateRows,
    });
    const resOneRateChanged = await onboardSingleBank(envOneRateChanged.sourceConfig, envOneRateChanged.deps);
    assert.strictEqual(resOneRateChanged.status, 'PROMOTED');
    assert.strictEqual(resOneRateChanged.promotedCount, 1);
    assert.strictEqual(resOneRateChanged.activeVerifiedCount, 6);
    assert.strictEqual(envOneRateChanged.callCounts.lastCreateBatchCandidates.length, 1);
    assert.strictEqual(envOneRateChanged.callCounts.lastCreateBatchCandidates[0].id, sameDateCandidates[0].id);
  });

  await runAsyncTest('7. Partial subset missing (CANARA 20/24 live, 4 dual-domain missing) promotes only the 4 missing slabs and converges to ALREADY_CURRENT', async () => {
    const canaraCandidates = buildDualDomainBatch('CANARA', 24, [
      {
        cal: {
          customerType: 'REGULAR',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 Year & above to less than 2 Years (Except 444 days)',
          minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
          maxYears: 2, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
          interestRate: 6.25,
        },
        days: {
          customerType: 'REGULAR',
          tenureDomain: 'DAYS',
          tenureLabel: '444 Days',
          minTenureDays: 444, maxTenureDays: 444,
          rateCategory: 'SPECIAL_SCHEME', schemeName: 'CANARA_444',
          interestRate: 6.60,
        },
      },
      {
        cal: {
          customerType: 'SENIOR_CITIZEN',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 Year & above to less than 2 Years (Except 444 days)',
          minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
          maxYears: 2, maxMonths: 0, maxDaysCal: 0, maxOperator: 'LT',
          interestRate: 6.75,
        },
        days: {
          customerType: 'SENIOR_CITIZEN',
          tenureDomain: 'DAYS',
          tenureLabel: '444 Days',
          minTenureDays: 444, maxTenureDays: 444,
          rateCategory: 'SPECIAL_SCHEME', schemeName: 'CANARA_444',
          interestRate: 7.10,
        },
      },
    ]);

    // First 4 are the dual-domain slabs; last 20 are already live on the exact same effectiveFrom!
    const missingFour = canaraCandidates.slice(0, 4);
    const alreadyLiveTwenty = canaraCandidates.slice(4);
    const liveTwentyRows = alreadyLiveTwenty.map((c) => candidateToLiveRateRow(c));

    const env = buildOnboardMockEnv({
      bankCode: 'CANARA',
      extractedCandidates: canaraCandidates,
      initialLiveRates: liveTwentyRows,
    });

    // Simulate an existing ATTESTED/PARTIALLY_PROMOTED batch for the same contentHash from Run 1
    const defaultBatchId = env.deps.attestationService.generateBatchId(
      'CANARA',
      env.sourceConfig.id,
      'c'.repeat(64)
    );
    const priorBatch = await env.deps.attestationService.createBaselineBatch({
      batchId: defaultBatchId,
      bankCode: 'CANARA',
      sourceId: env.sourceConfig.id,
      sourceUrl: env.sourceConfig.sourceUrl,
      effectiveUrl: env.sourceConfig.sourceUrl,
      sourceType: 'HTML',
      sourceContentHash: 'c'.repeat(64),
      parserId: env.sourceConfig.parserId,
      parserVersion: env.sourceConfig.parserVersion,
      candidates: canaraCandidates,
      validationSummary: { validCount: 24, invalidCount: 0 },
      anomalySummary: { candidatesWithAnomalies: 0 },
      effectiveFrom: '2026-11-27',
    });
    await env.deps.attestationService.attestBaseline({
      attestationId: priorBatch.id,
      adminUserId: env.adminUserId,
    });
    priorBatch.promotionStatus = 'PARTIALLY_PROMOTED';
    priorBatch.promotion_status = 'PARTIALLY_PROMOTED';
    // Reset call counters before running onboardSingleBank
    env.callCounts.createBaselineBatch = 0;
    env.callCounts.attestBaseline = 0;
    env.callCounts.promoteBaseline = 0;
    env.callCounts.lastCreateBatchCandidates = null;

    const outcome = await onboardSingleBank(env.sourceConfig, env.deps);
    assert.strictEqual(outcome.status, 'PROMOTED');
    assert.strictEqual(outcome.extractedCount, 24);
    assert.strictEqual(outcome.promotedCount, 4);
    assert.strictEqual(outcome.activeVerifiedCount, 24);
    assert.strictEqual(env.callCounts.createBaselineBatch, 1);
    assert.strictEqual(env.callCounts.lastCreateBatchCandidates.length, 4);
    assert.deepStrictEqual(
      new Set(env.callCounts.lastCreateBatchCandidates.map((c) => c.id)),
      new Set(missingFour.map((c) => c.id))
    );
    // Ensure NONE of the 20 existing same-date rows were superseded
    assert.strictEqual(env.mockDb.promoteRpcCalls.length, 4);
    assert.ok(env.mockDb.promoteRpcCalls.every((p) => p.p_supersede_rate_id === null));

    // Re-running immediately after converges to ALREADY_CURRENT with 0 promotions
    const rerunCandidates = canaraCandidates.map((c) => ({ ...c, stagingStatus: 'DRAFT', staging_status: 'DRAFT' }));
    const rerunEnv = buildOnboardMockEnv({
      bankCode: 'CANARA',
      extractedCandidates: rerunCandidates,
      initialLiveRates: [...env.mockDb.rateMap.values()].filter((r) => r.status === 'VERIFIED'),
    });
    const rerunOutcome = await onboardSingleBank(rerunEnv.sourceConfig, rerunEnv.deps);
    assert.strictEqual(rerunOutcome.status, 'ALREADY_CURRENT');
    assert.strictEqual(rerunOutcome.promotedCount, 0);
    assert.strictEqual(rerunOutcome.activeVerifiedCount, 24);
    assert.strictEqual(rerunEnv.callCounts.createBaselineBatch, 0);
  });

  await runAsyncTest('8. catch block queries and reports true liveVerified count from fd_rates on failure', async () => {
    const sbiCandidates = buildDualDomainBatch('SBI', 52, []);
    const sbiLiveRows = sbiCandidates.map((c) => candidateToLiveRateRow(c));

    // 8a: Failure during collection
    const fetchFailEnv = buildOnboardMockEnv({
      bankCode: 'SBI',
      extractedCandidates: sbiCandidates,
      initialLiveRates: sbiLiveRows,
    });
    fetchFailEnv.deps.collectionService = {
      async collectSource() {
        return {
          sourceId: fetchFailEnv.sourceConfig.id,
          bankCode: 'SBI',
          httpStatus: 503,
          status: 'FETCH_FAILED',
          contentHash: null,
          error: 'Upstream timeout',
        };
      },
    };
    const fetchFailOutcome = await onboardSingleBank(fetchFailEnv.sourceConfig, fetchFailEnv.deps);
    assert.strictEqual(fetchFailOutcome.status, 'FAILED');
    assert.strictEqual(fetchFailOutcome.activeVerifiedCount, 52);

    // 8b: Failure during promotion
    const canaraCandidates = buildDualDomainBatch('CANARA', 24, []);
    const liveTwenty = canaraCandidates.slice(4).map((c) => candidateToLiveRateRow(c));
    const promoFailEnv = buildOnboardMockEnv({
      bankCode: 'CANARA',
      extractedCandidates: canaraCandidates,
      initialLiveRates: liveTwenty,
    });
    promoFailEnv.deps.attestationService.promoteBaseline = async () => {
      throw new Error('Simulated promotion RPC failure');
    };
    const promoFailOutcome = await onboardSingleBank(promoFailEnv.sourceConfig, promoFailEnv.deps);
    assert.strictEqual(promoFailOutcome.status, 'FAILED');
    assert.strictEqual(promoFailOutcome.activeVerifiedCount, 20);
  });

  await runAsyncTest('9. Extra live rows prevent false ALREADY_CURRENT for non-ICICI while ICICI stale seed cleanup converges cleanly', async () => {
    // 9a: Non-ICICI with 26 active rows when only 24 extracted (all 24 match) must NOT mark ALREADY_CURRENT
    const extracted24 = buildDualDomainBatch('PNB', 24, []);
    const extraRows = buildDualDomainBatch('PNB', 2, []).map((c, idx) =>
      candidateToLiveRateRow({
        ...c,
        minTenureDays: 5000 + idx * 10,
        maxTenureDays: 5005 + idx * 10,
      })
    );
    const live26 = [...extracted24.map((c) => candidateToLiveRateRow(c)), ...extraRows];
    const diffRes = compareCandidatesWithLiveRates({
      candidates: extracted24,
      liveRates: live26,
      batchEffectiveFrom: '2026-11-27',
    });
    assert.strictEqual(diffRes.isAlreadyCurrent, false);
    assert.strictEqual(diffRes.missingCandidates.length, 0);
    assert.strictEqual(diffRes.unmatchedLiveRows.length, 2);

    const pnbEnv = buildOnboardMockEnv({
      bankCode: 'PNB',
      extractedCandidates: extracted24,
      initialLiveRates: live26,
    });
    const pnbOutcome = await onboardSingleBank(pnbEnv.sourceConfig, pnbEnv.deps);
    assert.strictEqual(pnbOutcome.status, 'FAILED');
    assert.strictEqual(pnbOutcome.activeVerifiedCount, 26);

    // 9b: ICICI with 52 current 2026-11-27 slabs + 26 stale (< 2026-11-01) seed slabs archives the 26 stale rows and converges to ALREADY_CURRENT
    const iciciExtracted52 = buildDualDomainBatch('ICICI', 52, []);
    const iciciCurrent52 = iciciExtracted52.map((c) => candidateToLiveRateRow(c));
    const iciciStale26 = [];
    for (let i = 0; i < 26; i++) {
      iciciStale26.push(
        candidateToLiveRateRow({
          ...iciciExtracted52[i],
          minTenureDays: 7000 + i * 10,
          maxTenureDays: 7005 + i * 10,
          effectiveFrom: '2026-05-15',
        })
      );
    }
    const iciciEnv = buildOnboardMockEnv({
      bankCode: 'ICICI',
      extractedCandidates: iciciExtracted52,
      initialLiveRates: [...iciciCurrent52, ...iciciStale26],
    });
    const iciciOutcome = await onboardSingleBank(iciciEnv.sourceConfig, iciciEnv.deps);
    assert.strictEqual(iciciOutcome.status, 'ALREADY_CURRENT');
    assert.strictEqual(iciciOutcome.promotedCount, 0);
    assert.strictEqual(iciciOutcome.activeVerifiedCount, 52);
    assert.strictEqual(iciciEnv.mockDb.transitionCalls.length, 26);
    assert.strictEqual(iciciEnv.callCounts.createBaselineBatch, 0);
  });

  await runAsyncTest('10. Partial subset hydrates missing DB IDs for unhydrated CALENDAR candidates and --dry-run performs zero DB access', async () => {
    const dbBackedCandidates = [
      makeCandidate({
        bankCode: 'AXIS',
        customerType: 'REGULAR',
        tenureDomain: 'CALENDAR',
        tenureLabel: '3 months 25 days < 4 months',
        minYears: 0, minMonths: 3, minDaysCal: 25, minOperator: 'GTE',
        maxYears: 0, maxMonths: 4, maxDaysCal: 0, maxOperator: 'LT',
        interestRate: 4.5,
      }),
      makeCandidate({
        bankCode: 'AXIS',
        customerType: 'REGULAR',
        tenureDomain: 'DAYS',
        tenureLabel: '88 days to 3 months 24 days',
        minTenureDays: 88, maxTenureDays: 115,
        interestRate: 4.25,
      }),
    ];

    // Parser output in memory lacks DB UUIDs and may leave minYears/maxYears null when minMonths is set
    const unhydratedExtracted = dbBackedCandidates.map((c) => {
      const clone = { ...c };
      delete clone.id;
      delete clone.candidateId;
      delete clone._candidate_id;
      delete clone.stagedCandidateId;
      if (clone.tenureDomain === 'CALENDAR') {
        clone.minYears = null;
        clone.min_years = null;
        clone.maxYears = null;
        clone.max_years = null;
      }
      return clone;
    });

    const liveRows = [candidateToLiveRateRow(dbBackedCandidates[1])];
    const env = buildOnboardMockEnv({
      bankCode: 'AXIS',
      extractedCandidates: dbBackedCandidates,
      initialLiveRates: liveRows,
    });
    env.deps.stagingService = {
      async processCollectionResult() {
        return {
          sourceId: env.sourceConfig.id,
          bankCode: 'AXIS',
          status: 'EXTRACTION_SUCCESS',
          sourceContentHash: 'c'.repeat(64),
          extracted: true,
          effectiveFrom: '2026-11-27',
          candidates: unhydratedExtracted,
          validation: { total: 2, validCount: 2, invalidCount: 0, errors: [] },
          anomalies: { hasAnomalies: false, candidatesWithAnomalies: 0, flags: [] },
          persistedCount: 2,
        };
      },
    };

    const outcome = await onboardSingleBank(env.sourceConfig, env.deps);
    assert.strictEqual(outcome.status, 'PROMOTED');
    assert.strictEqual(outcome.promotedCount, 1);
    assert.strictEqual(outcome.activeVerifiedCount, 2);
    assert.strictEqual(env.callCounts.lastCreateBatchCandidates.length, 1);
    assert.strictEqual(env.callCounts.lastCreateBatchCandidates[0].id, dbBackedCandidates[0].id);

    // Dry-run path with null supabaseAdmin still returns DRY_RUN_ELIGIBLE with zero DB access
    const dryOutcome = await onboardSingleBank(env.sourceConfig, {
      ...env.deps,
      isDryRun: true,
      supabaseAdmin: null,
    });
    assert.strictEqual(dryOutcome.status, 'DRY_RUN_ELIGIBLE');
    assert.strictEqual(dryOutcome.activeVerifiedCount, 0);
  });

  await runAsyncTest('11. Previously escalated IN_REVIEW dual-domain slabs (CANARA 4 missing) are recovered and promoted cleanly', async () => {
    const canaraCandidates = buildDualDomainBatch('CANARA', 24, [
      {
        cal: {
          customerType: 'REGULAR',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 Year to 1 year 3 months',
          minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
          maxYears: 1, maxMonths: 3, maxDaysCal: 0, maxOperator: 'LTE',
          interestRate: 6.25,
        },
        days: {
          customerType: 'REGULAR',
          tenureDomain: 'DAYS',
          tenureLabel: '444 Days',
          minTenureDays: 444, maxTenureDays: 444,
          rateCategory: 'SPECIAL_SCHEME', schemeName: 'CANARA_444',
          interestRate: 6.60,
        },
      },
      {
        cal: {
          customerType: 'SENIOR_CITIZEN',
          tenureDomain: 'CALENDAR',
          tenureLabel: '1 Year to 1 year 3 months',
          minYears: 1, minMonths: 0, minDaysCal: 0, minOperator: 'GTE',
          maxYears: 1, maxMonths: 3, maxDaysCal: 0, maxOperator: 'LTE',
          interestRate: 6.75,
        },
        days: {
          customerType: 'SENIOR_CITIZEN',
          tenureDomain: 'DAYS',
          tenureLabel: '444 Days',
          minTenureDays: 444, maxTenureDays: 444,
          rateCategory: 'SPECIAL_SCHEME', schemeName: 'CANARA_444',
          interestRate: 7.10,
        },
      },
    ]);

    for (let i = 0; i < 4; i++) {
      canaraCandidates[i].stagingStatus = 'IN_REVIEW';
      canaraCandidates[i].staging_status = 'IN_REVIEW';
    }

    const liveTwenty = canaraCandidates.slice(4).map((c) => candidateToLiveRateRow(c));
    const env = buildOnboardMockEnv({
      bankCode: 'CANARA',
      extractedCandidates: canaraCandidates,
      initialLiveRates: liveTwenty,
    });

    const outcome = await onboardSingleBank(env.sourceConfig, env.deps);
    assert.strictEqual(outcome.status, 'PROMOTED');
    assert.strictEqual(outcome.promotedCount, 4);
    assert.strictEqual(outcome.activeVerifiedCount, 24);
  });

  console.log('\n==============================================================');
  console.log(`Results: ${passed} passed, ${failed} failed (Total: ${passed + failed})`);
  console.log('==============================================================');

  if (failed > 0) {
    process.exit(1);
  }
}

main().catch((err) => {
  console.error('Unhandled suite error:', err);
  process.exit(1);
});
