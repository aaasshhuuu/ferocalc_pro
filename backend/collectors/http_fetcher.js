// FeroCalc Verified FD Rate Engine — Robust HTTP Fetcher
//
// Features:
// - Timeout control
// - Bounded exponential backoff with max retries
// - Follows safe HTTP redirects (up to maxRedirects)
// - Response size protection (caps memory buffering)
// - Validates HTTP 200..299 status
// - User-Agent identification
// - No external libraries required (pure Node http/https)

'use strict';

const http  = require('http');
const https = require('https');
const { URL } = require('url');
const { validateBankDomain } = require('../attestation/baseline_attestation_service');

const DEFAULT_USER_AGENT = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';
const DEFAULT_TIMEOUT_MS = 18000;
const DEFAULT_MAX_RETRIES = 2;
const DEFAULT_MAX_BYTES = 5 * 1024 * 1024; // 5 MB max response limit
const DEFAULT_MAX_REDIRECTS = 3;

class FetchError extends Error {
  constructor(message, code, statusCode = null) {
    super(message);
    this.name = 'FetchError';
    this.code = code;
    this.statusCode = statusCode;
  }
}

function toFetchError(reason, fallbackMessage, fallbackCode = 'TIMEOUT') {
  if (reason instanceof FetchError) {
    return reason;
  }
  if (reason instanceof Error) {
    return new FetchError(reason.message || fallbackMessage, reason.code || fallbackCode, reason.statusCode || null);
  }
  return new FetchError(
    typeof reason === 'string' && reason ? reason : fallbackMessage,
    fallbackCode
  );
}

function delay(ms, signal) {
  return new Promise((resolve, reject) => {
    if (signal && signal.aborted) {
      return reject(toFetchError(signal.reason, 'Request aborted during retry delay', 'TIMEOUT'));
    }

    let timer = null;
    const onAbort = () => {
      if (timer) clearTimeout(timer);
      reject(toFetchError(signal && signal.reason, 'Request aborted during retry delay', 'TIMEOUT'));
    };

    if (signal) {
      signal.addEventListener('abort', onAbort, { once: true });
    }

    timer = setTimeout(() => {
      if (signal) {
        signal.removeEventListener('abort', onAbort);
      }
      resolve();
    }, ms);
  });
}

/**
 * Performs a single raw HTTP/HTTPS request bounded by an AbortController signal.
 */
function singleRequest(targetUrl, options = {}) {
  return new Promise((resolve, reject) => {
    let parsed;
    try {
      parsed = new URL(targetUrl);
    } catch (e) {
      return reject(new FetchError(`Invalid URL: ${targetUrl}`, 'INVALID_URL'));
    }

    const timeoutMs = Number.isFinite(options.timeoutMs) && options.timeoutMs > 0
      ? options.timeoutMs
      : DEFAULT_TIMEOUT_MS;

    if (options.signal && options.signal.aborted) {
      return reject(toFetchError(options.signal.reason, `Request aborted for ${targetUrl}`, 'TIMEOUT'));
    }

    const reqController = new AbortController();
    let settled = false;
    let timer = null;
    let activeRes = null;
    let req = null;
    let onExternalAbort = null;

    const cleanup = () => {
      if (timer) {
        clearTimeout(timer);
        timer = null;
      }
      if (options.signal && onExternalAbort) {
        options.signal.removeEventListener('abort', onExternalAbort);
        onExternalAbort = null;
      }
      reqController.signal.removeEventListener('abort', onControllerAbort);
    };

    const settleResolve = (value) => {
      if (settled) return;
      settled = true;
      cleanup();
      resolve(value);
    };

    const settleReject = (err) => {
      if (settled) return;
      settled = true;
      cleanup();
      reject(err);
    };

    const onControllerAbort = () => {
      const abortErr = toFetchError(
        reqController.signal.reason,
        `Request timed out after ${timeoutMs}ms for ${targetUrl}`,
        'TIMEOUT'
      );
      settleReject(abortErr);
      if (activeRes && !activeRes.destroyed) {
        activeRes.destroy();
      }
      if (req && !req.destroyed) {
        req.destroy(abortErr);
      }
    };

    reqController.signal.addEventListener('abort', onControllerAbort, { once: true });

    if (options.signal) {
      onExternalAbort = () => {
        reqController.abort(options.signal.reason || new FetchError(`Request aborted for ${targetUrl}`, 'TIMEOUT'));
      };
      options.signal.addEventListener('abort', onExternalAbort, { once: true });
    }

    timer = setTimeout(() => {
      reqController.abort(new FetchError(`Request timed out after ${timeoutMs}ms`, 'TIMEOUT'));
    }, timeoutMs);

    const transport = parsed.protocol === 'https:' ? https : http;
    const reqOptions = {
      protocol: parsed.protocol,
      hostname: parsed.hostname,
      port: parsed.port || (parsed.protocol === 'https:' ? 443 : 80),
      path: parsed.pathname + parsed.search,
      method: 'GET',
      headers: {
        'User-Agent': options.userAgent || DEFAULT_USER_AGENT,
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,application/pdf;q=0.8,image/avif,image/webp,*/*;q=0.8',
        'Accept-Language': 'en-US,en;q=0.9',
        'Cache-Control': 'no-cache',
        'Sec-Fetch-Dest': 'document',
        'Sec-Fetch-Mode': 'navigate',
        'Sec-Fetch-Site': 'none',
        'Sec-Fetch-User': '?1',
        'Upgrade-Insecure-Requests': '1',
      },
      timeout: timeoutMs,
      signal: reqController.signal,
    };

    req = transport.request(reqOptions, (res) => {
      activeRes = res;
      const statusCode = res.statusCode;
      const contentType = res.headers['content-type'] || '';

      res.on('error', (err) => {
        settleReject(new FetchError(err.message, err.code || 'NETWORK_ERROR'));
      });

      // Handle Redirects
      if ([301, 302, 303, 307, 308].includes(statusCode) && res.headers.location) {
        res.resume(); // Discard redirect body
        try {
          const redirectUrl = new URL(res.headers.location, targetUrl).href;
          return settleResolve({ isRedirect: true, redirectUrl, statusCode });
        } catch (urlErr) {
          return settleReject(new FetchError(`Invalid redirect URL: ${res.headers.location}`, 'INVALID_URL'));
        }
      }

      // Check Status Code
      if (statusCode < 200 || statusCode >= 300) {
        res.resume();
        return settleReject(new FetchError(
          `HTTP Error ${statusCode} for ${targetUrl}`,
          'HTTP_STATUS_ERROR',
          statusCode
        ));
      }

      const chunks = [];
      let totalBytes = 0;
      const maxBytes = options.maxBytes || DEFAULT_MAX_BYTES;

      res.on('data', (chunk) => {
        if (settled) return;
        totalBytes += chunk.length;
        if (totalBytes > maxBytes) {
          const sizeErr = new FetchError(`Response size exceeded ${maxBytes} bytes limit`, 'MAX_SIZE_EXCEEDED');
          settleReject(sizeErr);
          req.destroy(sizeErr);
          return;
        }
        chunks.push(chunk);
      });

      res.on('end', () => {
        const bodyBuffer = Buffer.concat(chunks);
        settleResolve({
          isRedirect: false,
          statusCode,
          contentType,
          headers: res.headers,
          bodyBuffer,
          byteLength: bodyBuffer.length,
        });
      });

      res.on('close', () => {
        if (!settled && !res.complete) {
          settleReject(new FetchError(`Connection closed prematurely for ${targetUrl}`, 'NETWORK_ERROR'));
        }
      });
    });

    req.on('timeout', () => {
      reqController.abort(new FetchError(`Request timed out after ${timeoutMs}ms`, 'TIMEOUT'));
    });

    req.on('error', (err) => {
      if (settled) return;
      if (err && err.name === 'AbortError') {
        settleReject(toFetchError(reqController.signal.reason, `Request timed out after ${timeoutMs}ms`, 'TIMEOUT'));
        return;
      }
      settleReject(new FetchError(err.message, err.code || 'NETWORK_ERROR'));
    });

    req.end();
  });
}

/**
 * Fetch a URL with automatic redirects, bounded exponential backoff retries,
 * and a strict per-fetch AbortController deadline across all attempts/hops.
 */
async function fetchWithRetry(url, options = {}) {
  const maxRetries = Number.isInteger(options.maxRetries) ? options.maxRetries : DEFAULT_MAX_RETRIES;
  const maxRedirects = options.maxRedirects || DEFAULT_MAX_REDIRECTS;
  const timeoutMs = Number.isFinite(options.timeoutMs) && options.timeoutMs > 0
    ? options.timeoutMs
    : DEFAULT_TIMEOUT_MS;

  let attempt = 0;
  let currentUrl = url;
  let redirectsCount = 0;
  const redirectChain = [];
  const visitedUrls = new Set([url]);

  // Initial URL bank domain verification if bankCode is provided
  if (options.bankCode) {
    const initCheck = validateBankDomain(url, options.bankCode, { requireHttps: options.requireHttps !== false });
    if (!initCheck.valid) {
      throw new FetchError(
        `Initial URL is not an authorized official domain for bank [${options.bankCode}]: ${initCheck.reason}`,
        'UNAUTHORIZED_DOMAIN'
      );
    }
  }

  if (options.signal && options.signal.aborted) {
    throw toFetchError(options.signal.reason, `Request aborted for ${url}`, 'TIMEOUT');
  }

  const fetchController = new AbortController();
  const deadlineAt = Date.now() + timeoutMs;
  let onExternalAbort = null;

  if (options.signal) {
    onExternalAbort = () => {
      fetchController.abort(options.signal.reason || new FetchError(`Request aborted for ${url}`, 'TIMEOUT'));
    };
    options.signal.addEventListener('abort', onExternalAbort, { once: true });
  }

  const overallTimer = setTimeout(() => {
    fetchController.abort(new FetchError(`Request timed out after ${timeoutMs}ms`, 'TIMEOUT'));
  }, timeoutMs);

  try {
    while (attempt <= maxRetries) {
      if (fetchController.signal.aborted) {
        throw toFetchError(fetchController.signal.reason, `Request timed out after ${timeoutMs}ms`, 'TIMEOUT');
      }

      const remainingMs = Math.max(1, deadlineAt - Date.now());

      try {
        const result = await singleRequest(currentUrl, {
          ...options,
          timeoutMs: remainingMs,
          signal: fetchController.signal,
        });

        if (result.isRedirect) {
          redirectsCount++;
          if (redirectsCount > maxRedirects) {
            throw new FetchError(`Exceeded maximum redirect limit of ${maxRedirects}`, 'TOO_MANY_REDIRECTS');
          }

          const nextUrl = result.redirectUrl;

          // Loop detection
          if (visitedUrls.has(nextUrl)) {
            throw new FetchError(
              `Redirect loop detected: "${currentUrl}" redirects back to previously visited "${nextUrl}"`,
              'REDIRECT_LOOP'
            );
          }

          // Bank-scoped redirect destination validation BEFORE following!
          if (options.bankCode) {
            const redirectCheck = validateBankDomain(nextUrl, options.bankCode, { requireHttps: options.requireHttps !== false });
            if (!redirectCheck.valid) {
              throw new FetchError(
                `Redirect target "${nextUrl}" is not an authorized official domain for bank [${options.bankCode}]: ${redirectCheck.reason}`,
                'UNAUTHORIZED_REDIRECT'
              );
            }
          }

          // Record redirect hop
          redirectChain.push({
            fromUrl: currentUrl,
            toUrl: nextUrl,
            statusCode: result.statusCode,
          });

          visitedUrls.add(nextUrl);
          currentUrl = nextUrl;
          continue; // Immediately follow redirect without counting as a failed attempt
        }

        return {
          url: currentUrl,
          originalUrl: url,
          redirectChain,
          redirectCount: redirectsCount,
          statusCode: result.statusCode,
          contentType: result.contentType,
          headers: result.headers,
          bodyBuffer: result.bodyBuffer,
          byteLength: result.byteLength,
          attemptsMade: attempt + 1,
        };

      } catch (err) {
        err.redirectChain = redirectChain;
        err.currentUrl = currentUrl;
        err.redirectCount = redirectsCount;

        if (fetchController.signal.aborted) {
          throw err;
        }

        attempt++;
        // Do not retry on non-transient errors like 404, 403, 401, or invalid/unauthorized URL
        const isClientError = err.statusCode && err.statusCode >= 400 && err.statusCode < 500;
        const isUnrecoverable = [
          'INVALID_URL',
          'MAX_SIZE_EXCEEDED',
          'TOO_MANY_REDIRECTS',
          'REDIRECT_LOOP',
          'UNAUTHORIZED_DOMAIN',
          'UNAUTHORIZED_REDIRECT',
          'ABORTED',
        ].includes(err.code);

        if (attempt > maxRetries || isClientError || isUnrecoverable) {
          throw err;
        }

        const timeLeftMs = deadlineAt - Date.now();
        if (timeLeftMs <= 0) {
          throw new FetchError(`Request timed out after ${timeoutMs}ms`, 'TIMEOUT');
        }

        // Exponential backoff: 300ms, 600ms, 1200ms... capped by remaining deadline
        const backoffMs = Math.min(300 * Math.pow(2, attempt - 1), 3000, timeLeftMs);
        await delay(backoffMs, fetchController.signal);
      }
    }
  } finally {
    clearTimeout(overallTimer);
    if (options.signal && onExternalAbort) {
      options.signal.removeEventListener('abort', onExternalAbort);
    }
  }
}

module.exports = {
  fetchWithRetry,
  singleRequest,
  FetchError,
  DEFAULT_TIMEOUT_MS,
};
