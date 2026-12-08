// FeroCalc Verified FD Rate Engine — Bounded Concurrency & Time-Budget Pool
//
// Executes async per-item work with a fixed concurrency cap, isolated per-item
// error handling, and an optional soft time-budget guard that stops starting
// remaining items once the budget expires.

'use strict';

/**
 * Runs `workerFn` across `items` with bounded concurrency and optional time budget.
 *
 * @template T, R
 * @param {Array<T>} items
 * @param {(item: T, index: number, ctx: { signal: AbortSignal }) => Promise<R>} workerFn
 * @param {Object} [options]
 * @param {number} [options.concurrency=4]
 * @param {number} [options.timeBudgetMs]
 * @param {number} [options.startTimeMs]
 * @param {number} [options.hardGraceMs]
 * @param {() => number} [options.now]
 * @param {AbortSignal} [options.signal]
 * @param {(item: T, index: number, err: Error) => R} [options.onItemError]
 * @param {(item: T, index: number) => R} [options.onItemTimeout]
 * @returns {Promise<{
 *   results: Array<R|null>,
 *   states: Array<'COMPLETED'|'SKIPPED_BUDGET'|'TIMED_OUT'>,
 *   processedIndices: Array<number>,
 *   skippedIndices: Array<number>,
 *   timedOutIndices: Array<number>,
 *   budgetExceeded: boolean
 * }>}
 */
async function runWithBoundedConcurrency(items, workerFn, options = {}) {
  if (!Array.isArray(items) || items.length === 0) {
    return {
      results: [],
      states: [],
      processedIndices: [],
      skippedIndices: [],
      timedOutIndices: [],
      budgetExceeded: false,
    };
  }

  const requestedConcurrency = Number(options.concurrency);
  const concurrency = Math.min(
    items.length,
    Math.max(1, Number.isFinite(requestedConcurrency) ? Math.floor(requestedConcurrency) : 4)
  );

  const now = typeof options.now === 'function' ? options.now : Date.now;
  const startTimeMs = Number.isFinite(options.startTimeMs) ? options.startTimeMs : now();
  const hasBudget = Number.isFinite(options.timeBudgetMs) && options.timeBudgetMs > 0;
  const softDeadlineAt = hasBudget ? startTimeMs + options.timeBudgetMs : Infinity;
  const defaultGraceMs = hasBudget ? Math.min(25000, Math.max(2000, options.timeBudgetMs)) : 0;
  const hardGraceMs = hasBudget
    ? (Number.isFinite(options.hardGraceMs) && options.hardGraceMs >= 0 ? options.hardGraceMs : defaultGraceMs)
    : 0;
  const hardDeadlineAt = hasBudget ? softDeadlineAt + hardGraceMs : Infinity;

  const results = new Array(items.length).fill(null);
  const states = new Array(items.length).fill('PENDING');
  let nextIndex = 0;
  let budgetExceeded = false;

  const abortController = new AbortController();
  let externalAbortListener = null;

  if (options.signal) {
    if (options.signal.aborted) {
      budgetExceeded = true;
      abortController.abort(options.signal.reason);
    } else {
      externalAbortListener = () => {
        budgetExceeded = true;
        abortController.abort(options.signal.reason);
      };
      options.signal.addEventListener('abort', externalAbortListener, { once: true });
    }
  }

  async function worker() {
    while (true) {
      if (abortController.signal.aborted || (hasBudget && now() >= softDeadlineAt)) {
        budgetExceeded = true;
        return;
      }

      const idx = nextIndex;
      if (idx >= items.length) {
        return;
      }
      nextIndex++;
      states[idx] = 'RUNNING';

      try {
        const value = await workerFn(items[idx], idx, { signal: abortController.signal });
        if (states[idx] === 'RUNNING') {
          results[idx] = value;
          states[idx] = 'COMPLETED';
        }
      } catch (err) {
        if (states[idx] === 'RUNNING') {
          results[idx] = options.onItemError
            ? options.onItemError(items[idx], idx, err)
            : { error: err && err.message ? err.message : String(err) };
          states[idx] = 'COMPLETED';
        }
      }
    }
  }

  try {
    const allWorkers = Promise.all(Array.from({ length: concurrency }, () => worker()));

    if (hasBudget) {
      await new Promise((resolve) => {
        let done = false;
        let hardTimer = null;
        let settleTimer = null;

        const finish = () => {
          if (done) return;
          done = true;
          if (hardTimer) clearTimeout(hardTimer);
          if (settleTimer) clearTimeout(settleTimer);
          resolve();
        };

        allWorkers.then(finish, finish);

        const waitMs = Math.max(0, hardDeadlineAt - now());
        hardTimer = setTimeout(() => {
          budgetExceeded = true;
          abortController.abort(new Error('Pipeline soft time-budget hard grace limit reached'));
          // Allow in-flight workers a brief tick to record their abort/error cleanly
          settleTimer = setTimeout(finish, 50);
        }, waitMs);
      });
    } else {
      await allWorkers;
    }
  } finally {
    if (options.signal && externalAbortListener) {
      options.signal.removeEventListener('abort', externalAbortListener);
    }
  }

  const processedIndices = [];
  const skippedIndices = [];
  const timedOutIndices = [];

  for (let i = 0; i < items.length; i++) {
    if (states[i] === 'PENDING') {
      states[i] = 'SKIPPED_BUDGET';
      budgetExceeded = true;
      skippedIndices.push(i);
    } else if (states[i] === 'RUNNING') {
      states[i] = 'TIMED_OUT';
      results[i] = options.onItemTimeout ? options.onItemTimeout(items[i], i) : null;
      timedOutIndices.push(i);
      processedIndices.push(i);
    } else {
      processedIndices.push(i);
    }
  }

  return {
    results,
    states,
    processedIndices,
    skippedIndices,
    timedOutIndices,
    budgetExceeded,
  };
}

module.exports = {
  runWithBoundedConcurrency,
};
