// FeroCalc Verified FD Rate Engine — Pipeline Timeout, Bounded Concurrency & Soft Budget Tests
//
// Verifies:
// 1. Strict per-bank HTTP fetch timeout (AbortController / signal) on hanging headers,
//    mid-stream stalls, backoff delays, BaseCollector, and AxisCollector recovery.
// 2. Bounded concurrency (default concurrency = 4) and deterministic ordering in both
//    PipelineSchedulerService and RateCollectionService.
// 3. Per-bank try/catch isolation so slow/failing/crashing banks never block other banks.
// 4. Overall soft time-budget guard (default 230s) returning partial JSON response with
//    processedCount, failedSources, and skippedDueToBudget well before Vercel's 300s 504 cutoff.

'use strict';

process.env.SYSTEM_BOT_USER_ID = process.env.SYSTEM_BOT_USER_ID || '11111111-2222-4333-8444-555555555555';

const assert = require('assert');
const http = require('http');
const express = require('express');
const { fetchWithRetry, FetchError, DEFAULT_TIMEOUT_MS } = require('../collectors/http_fetcher');
const { BaseCollector } = require('../collectors/base_collector');
const { AxisCollector } = require('../collectors/pilot_collectors');
const { SourceRegistry } = require('../collectors/source_registry');
const { RateCollectionService } = require('../collectors/collection_service');
const {
  PipelineSchedulerService,
  DEFAULT_CONCURRENCY,
  DEFAULT_TIME_BUDGET_MS,
  DEFAULT_PER_BANK_TIMEOUT_MS,
} = require('../scheduling/pipeline_scheduler_service');
const { AlertNotifier } = require('../monitoring/alert_notifier');
const { JobLockManager } = require('../monitoring/job_lock_manager');
const { createCronRouter } = require('../routes/cron_pipeline');
const { fetchWithHardenedCurlAsync } = require('../scripts/curl_transport');

let passed = 0;
let failed = 0;

function runTest(name, fn) {
  try {
    fn();
    console.log(`  PASS: ${name}`);
    passed++;
  } catch (err) {
    console.error(`  FAIL: ${name}`);
    console.error(`        ${err.stack || err.message}`);
    failed++;
  }
}

async function runTestAsync(name, fn) {
  try {
    await fn();
    console.log(`  PASS: ${name}`);
    passed++;
  } catch (err) {
    console.error(`  FAIL: ${name}`);
    console.error(`        ${err.stack || err.message}`);
    failed++;
  }
}

function delay(ms) {
  return new Promise(resolve => setTimeout(resolve, ms));
}

function createMockSources(count) {
  return Array.from({ length: count }, (_, idx) => {
    const bankCode = `BANK_${String(idx + 1).padStart(2, '0')}`;
    return {
      id: `${bankCode.toLowerCase()}-retail-domestic`,
      bankCode,
      sourceUrl: `https://${bankCode.toLowerCase()}.bank.in/fd-rates`,
      sourceType: 'HTML',
      parserId: `${bankCode.toLowerCase()}_parser`,
      parserVersion: '1.0.0',
      enabled: true,
      isEnabled: true,
    };
  });
}

function startLocalServer(handler) {
  return new Promise((resolve, reject) => {
    const server = http.createServer(handler);
    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({
        server,
        url: `http://127.0.0.1:${addr.port}`,
        close: () => new Promise(res => {
          server.closeAllConnections?.();
          server.close(() => res());
        }),
      });
    });
  });
}

async function runSuite() {
  console.log('================================================================');
  console.log('FeroCalc Pipeline Timeout, Concurrency & Soft Budget Test Suite ');
  console.log('================================================================\n');

  const silentLogger = { log: () => {}, warn: () => {}, error: () => {} };

  // ------------------------------------------------------------------
  // Group 1: Strict Per-Bank Fetch Timeout via AbortController/Signal
  // ------------------------------------------------------------------
  console.log('Group 1: Strict Per-Bank Fetch Timeout (AbortController/signal)...');

  runTest('1.1 Default timeout/concurrency/budget constants match Vercel safety targets', () => {
    assert.ok(DEFAULT_TIMEOUT_MS >= 15000 && DEFAULT_TIMEOUT_MS <= 20000, 'DEFAULT_TIMEOUT_MS must be 15-20s');
    assert.ok(DEFAULT_PER_BANK_TIMEOUT_MS >= 15000 && DEFAULT_PER_BANK_TIMEOUT_MS <= 20000, 'DEFAULT_PER_BANK_TIMEOUT_MS must be 15-20s');
    assert.strictEqual(DEFAULT_CONCURRENCY, 4, 'DEFAULT_CONCURRENCY should be 4');
    assert.strictEqual(DEFAULT_TIME_BUDGET_MS, 230000, 'DEFAULT_TIME_BUDGET_MS should be 230s');
  });

  await runTestAsync('1.2 fetchWithRetry aborts hanging server headers within timeoutMs without retrying past deadline', async () => {
    let requestHits = 0;
    const openSockets = new Set();
    const srv = await startLocalServer((req, res) => {
      requestHits++;
      openSockets.add(req.socket);
      req.socket.on('close', () => openSockets.delete(req.socket));
      // Intentionally hang and never send headers
    });

    try {
      const start = Date.now();
      let caught = null;
      try {
        await fetchWithRetry(`${srv.url}/hang`, { timeoutMs: 150, maxRetries: 2 });
      } catch (err) {
        caught = err;
      }
      const elapsed = Date.now() - start;

      assert.ok(caught instanceof FetchError, 'Should throw FetchError on timeout');
      assert.strictEqual(caught.code, 'TIMEOUT');
      assert.strictEqual(requestHits, 1, 'Should not retry after overall AbortController deadline expires');
      assert.ok(elapsed < 1000, `Expected prompt abort around 150ms, took ${elapsed}ms`);
    } finally {
      for (const s of openSockets) s.destroy();
      await srv.close();
    }
  });

  await runTestAsync('1.3 fetchWithRetry aborts stalled mid-stream PDF/HTML transfer via AbortController', async () => {
    const openSockets = new Set();
    const srv = await startLocalServer((req, res) => {
      openSockets.add(req.socket);
      req.socket.on('close', () => openSockets.delete(req.socket));
      res.writeHead(200, { 'Content-Type': 'application/pdf' });
      res.write('%PDF-1.4 partial');
      // Intentionally stall stream forever without res.end()
    });

    try {
      const start = Date.now();
      let caught = null;
      try {
        await fetchWithRetry(`${srv.url}/stalled.pdf`, { timeoutMs: 160, maxRetries: 2 });
      } catch (err) {
        caught = err;
      }
      const elapsed = Date.now() - start;

      assert.ok(caught instanceof FetchError, 'Should throw FetchError when body transfer stalls');
      assert.strictEqual(caught.code, 'TIMEOUT');
      assert.ok(elapsed < 1000, `Expected mid-stream abort around 160ms, took ${elapsed}ms`);
    } finally {
      for (const s of openSockets) s.destroy();
      await srv.close();
    }
  });

  await runTestAsync('1.4 fetchWithRetry stops immediately on external AbortSignal during retry backoff', async () => {
    let hits = 0;
    const srv = await startLocalServer((req, res) => {
      hits++;
      res.writeHead(503, { 'Content-Type': 'text/plain' });
      res.end('Service Unavailable');
    });

    try {
      const externalController = new AbortController();
      setTimeout(() => externalController.abort(new FetchError('Aborted externally', 'ABORTED')), 60);

      const start = Date.now();
      let caught = null;
      try {
        await fetchWithRetry(`${srv.url}/flaky`, {
          timeoutMs: 5000,
          maxRetries: 5,
          signal: externalController.signal,
        });
      } catch (err) {
        caught = err;
      }
      const elapsed = Date.now() - start;

      assert.ok(caught, 'Should reject when external signal aborts');
      assert.strictEqual(hits, 1, 'Should abort during backoff instead of retrying');
      assert.ok(elapsed < 1000, `Expected immediate abort around 60ms, took ${elapsed}ms`);
    } finally {
      await srv.close();
    }
  });

  await runTestAsync('1.5 BaseCollector enforces per-bank timeout even if fetchFunc ignores signal', async () => {
    const collector = new BaseCollector({
      id: 'hang-bank',
      bankCode: 'HANGBANK',
      sourceUrl: 'https://sbi.co.in/hang',
    });

    const start = Date.now();
    const res = await collector.collect({
      timeoutMs: 120,
      fetchFunc: () => new Promise(() => {}), // Never resolves and ignores signal
    });
    const elapsed = Date.now() - start;

    assert.strictEqual(res.status, 'FETCH_FAILED');
    assert.match(res.error, /timed out/i);
    assert.ok(elapsed < 1000, `BaseCollector must abort at ~120ms, took ${elapsed}ms`);
  });

  await runTestAsync('1.6 AxisCollector shares single per-bank AbortController budget across primary & recovery', async () => {
    const axis = new AxisCollector();
    let calls = 0;

    const start = Date.now();
    const res = await axis.collect({
      timeoutMs: 150,
      maxRetries: 0,
      fetchFunc: async (_url, opts) => {
        calls++;
        assert.ok(opts.signal instanceof AbortSignal, 'fetchFunc must receive AbortSignal');
        return new Promise((_resolve, reject) => {
          opts.signal.addEventListener('abort', () => {
            reject(new FetchError('Aborted by per-bank controller', 'TIMEOUT'));
          }, { once: true });
        });
      },
    });
    const elapsed = Date.now() - start;

    assert.strictEqual(res.status, 'FETCH_FAILED');
    assert.strictEqual(calls, 1, 'Should NOT trigger extra landing-page fetches after per-bank timeout');
    assert.ok(elapsed < 1000, `Expected single per-bank timeout ~150ms, took ${elapsed}ms`);
  });

  await runTestAsync('1.7 fetchWithHardenedCurlAsync enforces AbortSignal and handles async PDF responses', async () => {
    const allowed = (u) => u.startsWith('https://axis.bank.in/');
    const pdfRes = await fetchWithHardenedCurlAsync('https://axis.bank.in/rates.pdf', {
      allowed,
      expectedType: /application\/pdf/i,
      minBytes: 10,
      timeoutMs: 500,
      singleHopAsyncFn: async () => ({
        status: 200,
        contentType: 'application/pdf',
        urlEffective: 'https://axis.bank.in/rates.pdf',
        headers: { 'content-type': 'application/pdf' },
        body: Buffer.from('%PDF-1.4 valid test content'),
      }),
    });
    assert.strictEqual(pdfRes.status, 200);
    assert.strictEqual(pdfRes.fetchMethod, 'curl');

    const ctrl = new AbortController();
    ctrl.abort();
    await assert.rejects(
      () => fetchWithHardenedCurlAsync('https://axis.bank.in/rates.pdf', {
        allowed,
        signal: ctrl.signal,
        singleHopAsyncFn: async () => ({ status: 200, contentType: 'text/html', body: Buffer.from('x'.repeat(2000)) }),
      }),
      /aborted/i
    );
  });

  // ------------------------------------------------------------------
  // Group 2: Bounded Concurrency & Isolated Per-Bank Error Handling
  // ------------------------------------------------------------------
  console.log('\nGroup 2: Bounded Concurrency & Per-Bank Error Isolation...');

  await runTestAsync('2.1 PipelineSchedulerService processes 16 banks with concurrency = 4 and deterministic order', async () => {
    const sources = createMockSources(16);
    let active = 0;
    let peakActive = 0;

    const service = new PipelineSchedulerService({
      concurrency: 4,
      timeBudgetMs: 10000,
      logger: silentLogger,
      lockManager: new JobLockManager({ useInMemoryOnly: true }),
    });

    service.collectionService = {
      collectSource: async (src) => {
        active++;
        if (active > peakActive) peakActive = active;
        await delay(25);
        active--;
        return {
          sourceId: src.id,
          bankCode: src.bankCode,
          sourceUrl: src.sourceUrl,
          status: 'UNCHANGED',
          httpStatus: 200,
          contentHash: 'a'.repeat(64),
        };
      },
    };

    const summary = await service.executePipeline({
      triggerType: 'CRON',
      sources,
    });

    assert.strictEqual(summary.status, 'SUCCESS');
    assert.strictEqual(summary.sourceCount, 16);
    assert.strictEqual(summary.processedCount, 16);
    assert.strictEqual(summary.successCount, 16);
    assert.strictEqual(summary.failureCount, 0);
    assert.strictEqual(summary.skippedDueToBudget, 0);
    assert.deepStrictEqual(summary.failedSources, []);
    assert.strictEqual(peakActive, 4, `Expected peak concurrency of 4 across 16 banks, got ${peakActive}`);
    assert.deepStrictEqual(
      summary.sourceResults.map(r => r.bankCode),
      sources.map(s => s.bankCode),
      'sourceResults should preserve deterministic source order'
    );
  });

  await runTestAsync('2.2 Failing, throwing, and timed-out banks are isolated and never block or crash the remaining banks', async () => {
    const sources = createMockSources(16);
    const service = new PipelineSchedulerService({
      concurrency: 4,
      perBankTimeoutMs: 120,
      timeBudgetMs: 10000,
      notifier: new AlertNotifier({ channels: ['mock'], logger: silentLogger }),
      logger: silentLogger,
      lockManager: new JobLockManager({ useInMemoryOnly: true }),
    });

    const realCollector = new BaseCollector({
      id: sources[0].id,
      bankCode: sources[0].bankCode,
      sourceUrl: sources[0].sourceUrl,
    });

    service.collectionService = {
      collectSource: async (src, opts) => {
        if (src.bankCode === 'BANK_01') {
          // Simulates hanging bank aborted by per-bank timeout
          return realCollector.collect({
            timeoutMs: opts.timeoutMs,
            fetchFunc: () => new Promise(() => {}),
          });
        }
        if (src.bankCode === 'BANK_02') {
          // Simulates unexpected uncaught throw outside normal FETCH_FAILED path
          throw new Error('Unexpected crash with secret?token=TOP_SECRET_VALUE');
        }
        if (src.bankCode === 'BANK_03') {
          return {
            sourceId: src.id,
            bankCode: src.bankCode,
            sourceUrl: src.sourceUrl,
            status: 'FETCH_FAILED',
            httpStatus: 500,
            error: 'Upstream HTTP 500 error',
          };
        }
        await delay(10);
        return {
          sourceId: src.id,
          bankCode: src.bankCode,
          sourceUrl: src.sourceUrl,
          status: 'UNCHANGED',
          httpStatus: 200,
          contentHash: 'b'.repeat(64),
        };
      },
    };

    const summary = await service.executePipeline({
      triggerType: 'CRON',
      sources,
    });

    assert.strictEqual(summary.status, 'PARTIAL_SUCCESS');
    assert.strictEqual(summary.sourceCount, 16);
    assert.strictEqual(summary.processedCount, 16);
    assert.strictEqual(summary.successCount, 13);
    assert.strictEqual(summary.failureCount, 3);
    assert.strictEqual(summary.skippedDueToBudget, 0);
    assert.strictEqual(summary.failedSources.length, 3);

    const failedCodes = summary.failedSources.map(f => f.bankCode);
    assert.deepStrictEqual(failedCodes, ['BANK_01', 'BANK_02', 'BANK_03']);

    const crashedBank = summary.failedSources.find(f => f.bankCode === 'BANK_02');
    assert.ok(!crashedBank.error.includes('TOP_SECRET_VALUE'), 'Secrets in error messages must be redacted');
    assert.ok(crashedBank.error.includes('[REDACTED]'));
  });

  await runTestAsync('2.3 RateCollectionService.collectAllEnabledSources uses bounded concurrency and isolates errors', async () => {
    const sources = createMockSources(8);
    const registry = new SourceRegistry(sources);
    const collectionService = new RateCollectionService({
      registry,
      skipDbPersist: true,
      logger: silentLogger,
    });

    let active = 0;
    let peakActive = 0;

    const { results, summary } = await collectionService.collectAllEnabledSources({
      concurrency: 4,
      timeoutMs: 120,
      fetchFunc: async (url) => {
        active++;
        if (active > peakActive) peakActive = active;
        await delay(20);
        active--;
        if (url.includes('bank_03')) {
          throw new FetchError('Simulated connection failure', 'ECONNREFUSED');
        }
        return {
          statusCode: 200,
          contentType: 'text/html',
          headers: {},
          bodyBuffer: Buffer.from(`<html>${url}</html>`),
          byteLength: 30,
          attemptsMade: 1,
        };
      },
    });

    assert.strictEqual(results.length, 8);
    assert.strictEqual(peakActive, 4, `Expected peak concurrency 4, got ${peakActive}`);
    assert.strictEqual(summary.total, 8);
    assert.strictEqual(summary.processedCount, 8);
    assert.strictEqual(summary.failed, 1);
    assert.strictEqual(results[2].status, 'FETCH_FAILED');
    assert.strictEqual(results[2].bankCode, 'BANK_03');
  });

  // ------------------------------------------------------------------
  // Group 3: Soft Time-Budget Guard & Route JSON Response
  // ------------------------------------------------------------------
  console.log('\nGroup 3: Soft Time-Budget Guard & HTTP Route JSON Contract...');

  await runTestAsync('3.1 Soft time-budget stops starting remaining banks and returns partial summary cleanly', async () => {
    const sources = createMockSources(16);
    const startedBanks = [];
    let fakeNowMs = 1_000_000;
    let releaseBatchGate;
    const batchGate = new Promise(resolve => { releaseBatchGate = resolve; });

    const service = new PipelineSchedulerService({
      concurrency: 4,
      timeBudgetMs: 230000,
      now: () => fakeNowMs,
      logger: silentLogger,
      lockManager: new JobLockManager({ useInMemoryOnly: true }),
    });

    service.collectionService = {
      collectSource: async (src) => {
        startedBanks.push(src.bankCode);
        if (startedBanks.length === 4) {
          // Advance deterministic clock past 230s soft budget before any worker in batch 1 completes
          fakeNowMs += 235000;
          releaseBatchGate();
        }
        await batchGate;
        if (src.bankCode === 'BANK_02') {
          return {
            sourceId: src.id,
            bankCode: src.bankCode,
            sourceUrl: src.sourceUrl,
            status: 'FETCH_FAILED',
            httpStatus: 504,
            error: 'Bank gateway timeout',
          };
        }
        return {
          sourceId: src.id,
          bankCode: src.bankCode,
          sourceUrl: src.sourceUrl,
          status: 'UNCHANGED',
          httpStatus: 200,
          contentHash: 'c'.repeat(64),
        };
      },
    };

    const summary = await service.executePipeline({
      triggerType: 'CRON',
      sources,
    });

    assert.strictEqual(summary.sourceCount, 16);
    assert.strictEqual(summary.processedCount, 4, `Expected exactly first batch (4) processed, got ${summary.processedCount}`);
    assert.strictEqual(summary.skippedDueToBudget, 12);
    assert.strictEqual(summary.processedCount + summary.skippedDueToBudget, 16);
    assert.strictEqual(summary.budgetExceeded, true);
    assert.strictEqual(summary.status, 'PARTIAL_SUCCESS');
    assert.strictEqual(summary.failedSources.length, 1);
    assert.strictEqual(summary.failedSources[0].bankCode, 'BANK_02');
    assert.strictEqual(startedBanks.length, summary.processedCount, 'Unstarted banks must never be invoked after soft budget');
    assert.strictEqual(summary.skippedSources.length, summary.skippedDueToBudget);

    // Lock must be released cleanly so next run isn't blocked
    const nextLock = await service.lockManager.acquireLock('verify_released');
    assert.strictEqual(nextLock.acquired, true, 'Lock must be released after soft-budget return');
  });

  await runTestAsync('3.2 Hard grace deadline bounds unabortable in-flight bank stalls without hanging', async () => {
    const sources = createMockSources(6);
    const service = new PipelineSchedulerService({
      concurrency: 2,
      timeBudgetMs: 40,
      hardGraceMs: 160,
      logger: silentLogger,
      lockManager: new JobLockManager({ useInMemoryOnly: true }),
    });

    service.collectionService = {
      collectSource: async (src) => {
        if (src.bankCode === 'BANK_01') {
          return new Promise(() => {}); // Never resolves, ignores signal
        }
        // Clearly exceeds timeBudgetMs (40ms) while completing well before hard deadline (200ms)
        await delay(120);
        return {
          sourceId: src.id,
          bankCode: src.bankCode,
          sourceUrl: src.sourceUrl,
          status: 'UNCHANGED',
          httpStatus: 200,
          contentHash: 'd'.repeat(64),
        };
      },
    };

    const start = Date.now();
    const summary = await service.executePipeline({
      triggerType: 'CRON',
      sources,
    });
    const elapsed = Date.now() - start;

    assert.ok(elapsed < 1000, `Expected hard grace completion well under 1s, took ${elapsed}ms`);
    assert.strictEqual(summary.budgetExceeded, true);
    assert.strictEqual(summary.processedCount, 2, `Expected only initial 2 in-flight banks processed, got ${summary.processedCount}`);
    assert.strictEqual(summary.skippedDueToBudget, 4);
    assert.strictEqual(summary.processedCount + summary.skippedDueToBudget, 6);
    assert.ok(summary.failedSources.some(f => f.bankCode === 'BANK_01' && f.status === 'TIMEOUT'));
  });

  await runTestAsync('3.3 POST /api/internal/jobs/run-pipeline returns HTTP 200 JSON with processedCount, failedSources, and skippedDueToBudget', async () => {
    const origSecret = process.env.CRON_SECRET;
    process.env.CRON_SECRET = 'test-cron-secret-value';

    const sources = createMockSources(10);
    let fakeNowMs = 2_000_000;
    let startedCount = 0;
    let releaseBatchGate;
    const batchGate = new Promise(resolve => { releaseBatchGate = resolve; });

    const scheduler = new PipelineSchedulerService({
      concurrency: 2,
      timeBudgetMs: 230000,
      now: () => fakeNowMs,
      logger: silentLogger,
      lockManager: new JobLockManager({ useInMemoryOnly: true }),
    });

    scheduler.collectionService = {
      collectSource: async (src) => {
        startedCount++;
        if (startedCount === 2) {
          fakeNowMs += 235000;
          releaseBatchGate();
        }
        await batchGate;
        if (src.bankCode === 'BANK_01') {
          return {
            sourceId: src.id,
            bankCode: src.bankCode,
            sourceUrl: src.sourceUrl,
            status: 'FETCH_FAILED',
            httpStatus: 502,
            error: 'Bad Gateway',
          };
        }
        return {
          sourceId: src.id,
          bankCode: src.bankCode,
          sourceUrl: src.sourceUrl,
          status: 'UNCHANGED',
          httpStatus: 200,
          contentHash: 'e'.repeat(64),
        };
      },
    };

    // Override defaultRegistry lookup cleanly by wrapping executePipeline default sources
    const origExecute = scheduler.executePipeline.bind(scheduler);
    scheduler.executePipeline = (p) => origExecute({ ...p, sources });

    const app = express();
    app.use(express.json());
    app.use('/api/internal/jobs', createCronRouter({ pipelineScheduler: scheduler }));

    const srv = await new Promise((resolve, reject) => {
      const server = app.listen(0, '127.0.0.1', () => {
        const addr = server.address();
        resolve({
          url: `http://127.0.0.1:${addr.port}`,
          close: () => new Promise(res => {
            server.closeAllConnections?.();
            server.close(() => res());
          }),
        });
      });
      server.on('error', reject);
    });

    try {
      const res = await fetch(`${srv.url}/api/internal/jobs/run-pipeline`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer test-cron-secret-value',
        },
        body: JSON.stringify({ triggerType: 'CRON', dryRun: true }),
      });

      assert.strictEqual(res.status, 200);
      const body = await res.json();

      assert.strictEqual(body.status, 'success');
      assert.strictEqual(typeof body.processedCount, 'number');
      assert.ok(body.processedCount > 0 && body.processedCount < 10);
      assert.ok(Array.isArray(body.failedSources));
      assert.strictEqual(body.failedSources.length, 1);
      assert.strictEqual(body.failedSources[0].bankCode, 'BANK_01');
      assert.strictEqual(typeof body.skippedDueToBudget, 'number');
      assert.strictEqual(body.processedCount + body.skippedDueToBudget, 10);

      // Verify nested data object preserves workflow contract
      assert.ok(body.data && typeof body.data === 'object');
      assert.strictEqual(body.data.dryRun, true);
      assert.strictEqual(body.data.promotedCount, 0);
      assert.strictEqual(body.data.processedCount, body.processedCount);
      assert.strictEqual(body.data.skippedDueToBudget, body.skippedDueToBudget);
      assert.deepStrictEqual(body.data.failedSources, body.failedSources);
      assert.strictEqual(body.data.status, 'PARTIAL_SUCCESS');
    } finally {
      await srv.close();
      if (origSecret !== undefined) process.env.CRON_SECRET = origSecret;
      else delete process.env.CRON_SECRET;
    }
  });

  console.log('\n================================================================');
  console.log(`Results: ${passed} passed, ${failed} failed (Total: ${passed + failed})`);
  console.log('================================================================');

  if (failed > 0) {
    process.exit(1);
  }
}

runSuite().catch((err) => {
  console.error('Unhandled test error:', err);
  process.exit(1);
});
