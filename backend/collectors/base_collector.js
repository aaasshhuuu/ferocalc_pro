// FeroCalc Verified FD Rate Engine — Base Collector
//
// Core abstraction for fetching, normalizing, hashing, and detecting changes.
// Bank-specific adapters extend this class or override normalize() as needed.
//
// States:
// - FIRST_SEEN: First time hash has been computed for this source.
// - UNCHANGED: Hash matches previous hash exactly.
// - CHANGED: Hash differs from previous hash (requires review/extraction).
// - FETCH_FAILED: Network, HTTP status, or timeout error occurred.

'use strict';

const crypto = require('crypto');
const { fetchWithRetry, FetchError, DEFAULT_TIMEOUT_MS } = require('./http_fetcher');
const { BANK_OFFICIAL_DOMAINS, validateBankDomain } = require('../attestation/baseline_attestation_service');

/**
 * Creates a strict AbortController-backed fetch budget that guarantees a single
 * bank collection cannot exceed `timeoutMs` even across retries, redirects,
 * curl fallbacks, or PDF landing-page recovery fetches.
 */
function createFetchBudget(timeoutMs, externalSignal) {
  const effectiveTimeoutMs = Number.isFinite(timeoutMs) && timeoutMs > 0
    ? timeoutMs
    : DEFAULT_TIMEOUT_MS;
  const controller = new AbortController();
  const deadlineAt = Date.now() + effectiveTimeoutMs;
  let onExternalAbort = null;
  let timer = null;

  if (externalSignal) {
    if (externalSignal.aborted) {
      controller.abort(externalSignal.reason || new FetchError('Fetch aborted', 'TIMEOUT'));
    } else {
      onExternalAbort = () => {
        controller.abort(externalSignal.reason || new FetchError('Fetch aborted', 'TIMEOUT'));
      };
      externalSignal.addEventListener('abort', onExternalAbort, { once: true });
    }
  }

  if (!controller.signal.aborted) {
    timer = setTimeout(() => {
      controller.abort(new FetchError(`Per-bank fetch timed out after ${effectiveTimeoutMs}ms`, 'TIMEOUT'));
    }, effectiveTimeoutMs);
  }

  const remainingMs = () => Math.max(1, deadlineAt - Date.now());

  const raceWithAbort = (promise) => {
    if (controller.signal.aborted) {
      const reason = controller.signal.reason;
      return Promise.reject(
        reason instanceof Error ? reason : new FetchError(`Per-bank fetch timed out after ${effectiveTimeoutMs}ms`, 'TIMEOUT')
      );
    }
    return new Promise((resolve, reject) => {
      let settled = false;
      const onAbort = () => {
        if (settled) return;
        settled = true;
        const reason = controller.signal.reason;
        reject(
          reason instanceof Error ? reason : new FetchError(`Per-bank fetch timed out after ${effectiveTimeoutMs}ms`, 'TIMEOUT')
        );
      };
      controller.signal.addEventListener('abort', onAbort, { once: true });
      Promise.resolve(promise).then(
        (val) => {
          if (settled) return;
          settled = true;
          controller.signal.removeEventListener('abort', onAbort);
          resolve(val);
        },
        (err) => {
          if (settled) return;
          settled = true;
          controller.signal.removeEventListener('abort', onAbort);
          reject(err);
        }
      );
    });
  };

  const cleanup = () => {
    if (timer) {
      clearTimeout(timer);
      timer = null;
    }
    if (externalSignal && onExternalAbort) {
      externalSignal.removeEventListener('abort', onExternalAbort);
      onExternalAbort = null;
    }
  };

  return {
    controller,
    timeoutMs: effectiveTimeoutMs,
    deadlineAt,
    remainingMs,
    raceWithAbort,
    cleanup,
  };
}

class BaseCollector {
  /**
   * @param {Object} sourceConfig
   */
  constructor(sourceConfig) {
    if (!sourceConfig || !sourceConfig.id || !sourceConfig.sourceUrl) {
      throw new Error('BaseCollector requires sourceConfig with id and sourceUrl');
    }
    this.config = Object.freeze({ ...sourceConfig });
  }

  get id() {
    return this.config.id;
  }

  get bankCode() {
    return this.config.bankCode;
  }

  get sourceUrl() {
    return this.config.sourceUrl;
  }

  get sourceType() {
    return this.config.sourceType || 'HTML';
  }

  get parserVersion() {
    return this.config.parserVersion || '1.0.0';
  }

  get parserId() {
    return this.config.parserId || null;
  }

  /**
   * Normalize source content before hashing.
   * Strips dynamic transient artifacts (timestamps, csrf tokens, session cookies)
   * while preserving table data and text markup.
   *
   * @param {Buffer} buffer
   * @returns {Buffer}
   */
  normalize(buffer) {
    if (this.sourceType === 'HTML') {
      let str = buffer.toString('utf8');
      // Normalize whitespace and carriage returns
      str = str.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
      // Strip script and style blocks which often contain timestamps/analytics
      str = str.replace(/<script\b[^<]*(?:(?!<\/script>)<[^<]*)*<\/script>/gi, '');
      str = str.replace(/<style\b[^<]*(?:(?!<\/style>)<[^<]*)*<\/style>/gi, '');
      return Buffer.from(str.trim(), 'utf8');
    }
    return buffer;
  }

  /**
   * Compute deterministic SHA-256 hash over normalized buffer.
   *
   * @param {Buffer} buffer
   * @returns {string} hex hash
   */
  calculateSha256(buffer) {
    const normalized = this.normalize(buffer);
    return crypto.createHash('sha256').update(normalized).digest('hex');
  }

  /**
   * Determine collection status given previous hash and current hash.
   *
   * @param {string|null} previousHash
   * @param {string} currentHash
   * @returns {'FIRST_SEEN'|'UNCHANGED'|'CHANGED'}
   */
  detectChange(previousHash, currentHash) {
    if (!previousHash) {
      return 'FIRST_SEEN';
    }
    if (previousHash.toLowerCase() === currentHash.toLowerCase()) {
      return 'UNCHANGED';
    }
    return 'CHANGED';
  }

  /**
   * Execute collection for this source.
   *
   * @param {Object} options
   * @param {string|null} [options.previousHash]
   * @param {Object} [options.fetcher] custom fetcher override (e.g. for mock testing)
   * @returns {Promise<CollectionResult>}
   */
  async collect(options = {}) {
    const startTime = Date.now();
    const previousHash = options.previousHash || null;
    const fetchFunc = options.fetchFunc || fetchWithRetry;
    const ownsBudget = !options._budget;
    const budget = options._budget || createFetchBudget(options.timeoutMs, options.signal);

    try {
      let fetchResponse;
      try {
        fetchResponse = await budget.raceWithAbort(
          fetchFunc(this.sourceUrl, {
            bankCode: this.bankCode,
            timeoutMs: budget.remainingMs(),
            maxRetries: options.maxRetries,
            maxBytes: options.maxBytes,
            signal: budget.controller.signal,
          })
        );
      } catch (fetchErr) {
        const allowCurlFallback = (!options.fetchFunc || options.enableCurlFallback === true) &&
          !budget.controller.signal.aborted &&
          (fetchErr.statusCode === 403 || (fetchErr.code === 'HTTP_STATUS_ERROR' && fetchErr.statusCode !== 404));

        if (allowCurlFallback) {
          const { fetchWithHardenedCurlAsync } = require('../scripts/curl_transport');
          const normalizedBank = this.bankCode ? String(this.bankCode).toUpperCase().trim() : '';
          const hasDomainRules = Boolean(normalizedBank && BANK_OFFICIAL_DOMAINS[normalizedBank]);
          const curlRes = await budget.raceWithAbort(
            fetchWithHardenedCurlAsync(this.sourceUrl, {
              allowed: hasDomainRules ? (u) => validateBankDomain(u, normalizedBank).valid : () => true,
              expectedType: this.sourceType === 'PDF' ? /application\/pdf/i : undefined,
              timeoutMs: budget.remainingMs(),
              signal: budget.controller.signal,
            })
          );
          fetchResponse = {
            statusCode: curlRes.status,
            bodyBuffer: curlRes.body,
            byteLength: curlRes.body.length,
            url: curlRes.url,
            contentType: curlRes.type,
            redirectChain: [],
            redirectCount: curlRes.hopCount || 0,
          };
        } else {
          throw fetchErr;
        }
      }

      const fetchDurationMs = Date.now() - startTime;
      const normalizedBuffer = this.normalize(fetchResponse.bodyBuffer);
      const contentHash = crypto.createHash('sha256').update(normalizedBuffer).digest('hex');
      const status = this.detectChange(previousHash, contentHash);
      const changed = status === 'CHANGED' || status === 'FIRST_SEEN';

      return {
        sourceId: this.id,
        bankCode: this.bankCode,
        sourceUrl: this.sourceUrl,
        effectiveUrl: fetchResponse.url || this.sourceUrl,
        finalUrl: fetchResponse.url || this.sourceUrl,
        redirectChain: fetchResponse.redirectChain || [],
        redirectCount: fetchResponse.redirectCount || (fetchResponse.redirectChain ? fetchResponse.redirectChain.length : 0),
        sourceType: this.sourceType,
        fetchedAt: new Date().toISOString(),
        httpStatus: fetchResponse.statusCode,
        contentType: fetchResponse.contentType,
        contentHash,
        previousHash,
        status,
        changed,
        byteLength: fetchResponse.byteLength,
        fetchDurationMs,
        error: null,
        parserId: this.parserId,
        parserVersion: this.parserVersion,
        bodyBuffer: fetchResponse.bodyBuffer, // Available in-memory for extraction
        normalizedBuffer, // Exact normalized bytes hashed for reproducibility
      };

    } catch (err) {
      const fetchDurationMs = Date.now() - startTime;
      return {
        sourceId: this.id,
        bankCode: this.bankCode,
        sourceUrl: this.sourceUrl,
        effectiveUrl: err.currentUrl || this.sourceUrl,
        finalUrl: err.currentUrl || this.sourceUrl,
        redirectChain: err.redirectChain || [],
        redirectCount: err.redirectCount || (err.redirectChain ? err.redirectChain.length : 0),
        sourceType: this.sourceType,
        fetchedAt: new Date().toISOString(),
        httpStatus: err.statusCode || null,
        contentType: null,
        contentHash: null,
        previousHash,
        status: 'FETCH_FAILED',
        changed: false,
        byteLength: 0,
        fetchDurationMs,
        error: err.message,
        parserId: this.parserId,
        parserVersion: this.parserVersion,
        bodyBuffer: null,
      };
    } finally {
      if (ownsBudget) {
        budget.cleanup();
      }
    }
  }
}

module.exports = {
  BaseCollector,
  createFetchBudget,
};
