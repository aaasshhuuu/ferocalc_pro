// FeroCalc Verified FD Rate Engine — Collection Orchestration Service
//
// Responsibilities:
// - Coordinates collection across registered sources
// - Resilient execution: one failed source does not abort the batch
// - Updates rate_sources state in Supabase if DB is reachable
// - Appends collection audit records to source_collection_logs if DB is reachable
// - Structured non-secret logging

'use strict';

const { defaultRegistry } = require('./source_registry');
const { createCollector } = require('./pilot_collectors');
const { MetadataOnlySnapshotStorage } = require('./snapshot_storage');
const { supabaseAdmin, isSupabaseAvailable } = require('../supabase/supabase_client');
const { runWithBoundedConcurrency } = require('../utils/bounded_pool');
const { DEFAULT_TIMEOUT_MS } = require('./http_fetcher');

const DEFAULT_COLLECTION_CONCURRENCY = 4;

class RateCollectionService {
  constructor(options = {}) {
    this.registry = options.registry || defaultRegistry;
    this.storage = options.storage || new MetadataOnlySnapshotStorage();
    this.logger = options.logger || console;
    this.collectorFactory = options.collectorFactory || createCollector;
    this.skipDbPersist = options.skipDbPersist !== undefined ? Boolean(options.skipDbPersist) : false;
    this.supabaseAdmin = options.supabaseAdmin || null;
  }

  /**
   * Log structured telemetry safely (stripping any credentials/tokens).
   */
  _log(level, event, data = {}) {
    const safeData = { ...data };
    delete safeData.token;
    delete safeData.jwt;
    delete safeData.key;
    delete safeData.bodyBuffer;

    const logEntry = JSON.stringify({
      timestamp: new Date().toISOString(),
      service: 'RateCollectionService',
      level,
      event,
      ...safeData,
    });

    if (level === 'error') {
      this.logger.error(logEntry);
    } else {
      this.logger.log(logEntry);
    }
  }

  /**
   * Fetch previous content hash from Supabase or memory.
   */
  async _getPreviousHash(sourceId) {
    if (this.skipDbPersist) {
      return null;
    }
    if (!isSupabaseAvailable() || !supabaseAdmin) {
      return null;
    }
    try {
      const { data, error } = await supabaseAdmin
        .from('rate_sources')
        .select('last_content_hash')
        .eq('id', sourceId)
        .maybeSingle();

      if (error || !data) return null;
      return data.last_content_hash || null;
    } catch {
      return null;
    }
  }

  /**
   * Persist collection result to Supabase if available.
   */
  async _persistResult(result, options = {}) {
    const shouldSkip = this.skipDbPersist ||
      (options.skipDbPersist !== undefined ? Boolean(options.skipDbPersist) : false) ||
      (options.persistResult === false);

    if (shouldSkip) {
      return null;
    }
    const db = options.supabaseAdmin || this.supabaseAdmin || supabaseAdmin;
    const isAvailable = (options.supabaseAdmin || this.supabaseAdmin) ? true : (isSupabaseAvailable() && Boolean(supabaseAdmin));
    if (!isAvailable || !db) {
      return null;
    }

    const parserId = result.parserId || `${result.bankCode.toLowerCase()}_parser`;

    // 1. Update source state in rate_sources
    const { error: upsertErr } = await db
      .from('rate_sources')
      .upsert({
        id: result.sourceId,
        bank_code: result.bankCode,
        source_url: result.sourceUrl,
        source_type: result.sourceType,
        parser_id: parserId,
        parser_version: result.parserVersion,
        last_checked_at: result.fetchedAt,
        last_success_at: result.httpStatus === 200 ? result.fetchedAt : undefined,
        last_content_hash: result.contentHash || undefined,
        last_status: result.status,
        last_error: result.error || null,
        updated_at: new Date().toISOString(),
      }, { onConflict: 'id' });

    if (upsertErr) {
      this._log('error', 'rate_source_upsert_failed', { error: upsertErr.message, sourceId: result.sourceId });
      throw new Error(`Failed to persist rate_source [${result.sourceId}]: ${upsertErr.message}`);
    }

    // 2. Append audit log in source_collection_logs
    const { data: logData, error: logErr } = await db
      .from('source_collection_logs')
      .insert({
        source_id: result.sourceId,
        bank_code: result.bankCode,
        source_url: result.sourceUrl,
        fetched_at: result.fetchedAt,
        http_status: result.httpStatus,
        content_type: result.contentType,
        content_hash: result.contentHash,
        status: result.status,
        changed: result.changed,
        fetch_duration_ms: result.fetchDurationMs,
        byte_size: result.byteLength,
        error_message: result.error,
        parser_version: result.parserVersion,
      })
      .select('id');

    if (logErr) {
      this._log('error', 'source_collection_log_insert_failed', { error: logErr.message, sourceId: result.sourceId });
      throw new Error(`Failed to insert source_collection_log [${result.sourceId}]: ${logErr.message}`);
    }

    return {
      success: true,
      logId: logData && logData[0] ? logData[0].id : null,
    };
  }

  /**
   * Collect a single registered source.
   */
  async collectSource(sourceConfig, options = {}) {
    const collector = this.collectorFactory(sourceConfig);
    const readOnly = options.readOnly === true || this.skipDbPersist ||
      (options.skipDbPersist !== undefined ? Boolean(options.skipDbPersist) : false) ||
      (options.persistResult === false);

    this._log('info', 'collection_started', {
      sourceId: collector.id,
      bankCode: collector.bankCode,
      url: collector.sourceUrl,
    });

    const previousHash = options.previousHash !== undefined
      ? options.previousHash
      : (readOnly ? null : await this._getPreviousHash(collector.id));

    const result = await collector.collect({
      previousHash,
      fetchFunc: options.fetchFunc,
      timeoutMs: options.timeoutMs !== undefined ? options.timeoutMs : DEFAULT_TIMEOUT_MS,
      maxRetries: options.maxRetries,
      signal: options.signal,
      enableCurlFallback: options.enableCurlFallback,
    });

    // Save snapshot metadata if successful (skipped in read-only / skipDbPersist mode)
    if (!readOnly && result.bodyBuffer && result.contentHash) {
      await this.storage.saveSnapshot({
        sourceId: result.sourceId,
        contentHash: result.contentHash,
        buffer: result.bodyBuffer,
        contentType: result.contentType,
      });
    }

    if (result.status === 'FETCH_FAILED') {
      this._log('error', 'fetch_failed', {
        sourceId: result.sourceId,
        error: result.error,
        durationMs: result.fetchDurationMs,
      });
    } else {
      this._log('info', 'fetch_succeeded', {
        sourceId: result.sourceId,
        status: result.status,
        changed: result.changed,
        hash: result.contentHash,
        bytes: result.byteLength,
        durationMs: result.fetchDurationMs,
      });
    }

    if (!readOnly) {
      const persistResult = await this._persistResult(result, { skipDbPersist: readOnly });
      if (persistResult && persistResult.logId) {
        result.collectionLogId = persistResult.logId;
      }
    }
    return result;
  }

  /**
   * Collect all enabled sources in the registry using bounded concurrency
   * and isolated per-source error handling.
   * Guarantees that failure in one source does not halt the overall run.
   */
  async collectAllEnabledSources(options = {}) {
    const sources = this.registry.getEnabledSources();
    const concurrency = Number.isFinite(Number(options.concurrency)) && Number(options.concurrency) >= 1
      ? Math.floor(Number(options.concurrency))
      : DEFAULT_COLLECTION_CONCURRENCY;
    const timeoutMs = Number.isFinite(Number(options.timeoutMs)) && Number(options.timeoutMs) > 0
      ? Number(options.timeoutMs)
      : DEFAULT_TIMEOUT_MS;

    this._log('info', 'batch_collection_started', {
      totalSources: sources.length,
      concurrency,
      timeoutMs,
    });

    const buildFailedResult = (source, errorMsg) => ({
      sourceId: source.id,
      bankCode: source.bankCode,
      sourceUrl: source.sourceUrl,
      sourceType: source.sourceType,
      fetchedAt: new Date().toISOString(),
      httpStatus: null,
      contentHash: null,
      status: 'FETCH_FAILED',
      changed: false,
      error: errorMsg,
      parserVersion: source.parserVersion,
    });

    const poolResult = await runWithBoundedConcurrency(
      sources,
      async (source, _idx, { signal }) => {
        return this.collectSource(source, {
          ...options,
          timeoutMs,
          signal: options.signal || signal,
        });
      },
      {
        concurrency,
        timeBudgetMs: options.timeBudgetMs,
        hardGraceMs: options.hardGraceMs,
        now: options.now,
        signal: options.signal,
        onItemError: (source, _idx, err) => {
          this._log('error', 'unexpected_collector_crash', {
            sourceId: source.id,
            error: err.message,
          });
          return buildFailedResult(source, err.message);
        },
        onItemTimeout: (source) => {
          const msg = `Collection timed out after exceeding batch time budget`;
          this._log('error', 'batch_source_timed_out', { sourceId: source.id, error: msg });
          return buildFailedResult(source, msg);
        },
      }
    );

    const results = [];
    const skippedSources = [];
    for (let i = 0; i < sources.length; i++) {
      if (poolResult.states[i] === 'SKIPPED_BUDGET') {
        skippedSources.push({ sourceId: sources[i].id, bankCode: sources[i].bankCode });
      } else if (poolResult.results[i]) {
        results.push(poolResult.results[i]);
      }
    }

    const failedSources = results
      .filter(r => r.status === 'FETCH_FAILED')
      .map(r => ({ sourceId: r.sourceId, bankCode: r.bankCode, status: r.status, error: r.error }));

    const summary = {
      total: sources.length,
      processedCount: results.length,
      skippedDueToBudget: skippedSources.length,
      failedSources,
      firstSeen: results.filter(r => r.status === 'FIRST_SEEN').length,
      unchanged: results.filter(r => r.status === 'UNCHANGED').length,
      changed: results.filter(r => r.status === 'CHANGED').length,
      failed: failedSources.length,
    };

    this._log('info', 'batch_collection_completed', summary);

    return {
      results,
      summary,
    };
  }
}

module.exports = {
  RateCollectionService,
  DEFAULT_COLLECTION_CONCURRENCY,
};
