// FeroCalc Public Configuration Router
// Serves non-secret runtime config such as optional FD affiliate link overrides.
//
// Endpoints:
// - GET /api/config/affiliate-links
//
// Compliance & Safety:
// - Reads optional AFFILIATE_LINKS_JSON from environment at request time.
// - Never throws or returns 404/500 when unset, empty, or malformed; gracefully
//   returns 200 OK with empty links so the app falls back to official bank URLs.
// - Strictly validates every applyUrl starts with https:// with no whitespace
//   and no embedded credentials, rejecting any invalid entry.

'use strict';

const express = require('express');
const router = express.Router();

const DEFAULT_OFFICIAL_CTA_LABEL = 'Check Official FD Page';
const DEFAULT_AFFILIATE_CTA_LABEL = 'Open FD on Bank Website';
const CACHE_CONTROL_HEADER = 'public, max-age=300, s-maxage=900';

/**
 * Strictly validates that an applyUrl starts with `https://`, has a valid host,
 * contains no whitespace or control characters, and has no embedded credentials.
 *
 * @param {unknown} rawUrl
 * @returns {string|null} Validated URL string or null if invalid
 */
function validateHttpsApplyUrl(rawUrl) {
  if (typeof rawUrl !== 'string' || rawUrl.length === 0) {
    return null;
  }

  // Reject any whitespace or ASCII control characters (before trimming or parsing)
  if (/[\s\x00-\x1F\x7F]/.test(rawUrl)) {
    return null;
  }

  // Strictly enforce lowercase https:// scheme
  if (!rawUrl.startsWith('https://')) {
    return null;
  }

  // Reject embedded credentials in authority (including empty user:pass@ like https://:@host)
  const afterScheme = rawUrl.slice('https://'.length);
  const authority = afterScheme.split(/[/?#]/)[0];
  if (!authority || authority.includes('@')) {
    return null;
  }

  let parsed;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return null;
  }

  if (parsed.protocol !== 'https:') {
    return null;
  }

  if (!parsed.hostname || parsed.hostname.trim().length === 0) {
    return null;
  }

  if (parsed.username || parsed.password) {
    return null;
  }

  return rawUrl;
}

/**
 * Extracts the raw bank-code map from a parsed JSON value, supporting both flat
 * `{ "UNITY_SFB": { ... } }` maps and wrapped `{ "links" | "data" | "banks": { ... } }`.
 *
 * @param {unknown} decoded
 * @returns {Record<string, unknown>|null}
 */
function extractBankLinkMap(decoded) {
  if (!decoded || typeof decoded !== 'object' || Array.isArray(decoded)) {
    return null;
  }

  for (const wrapperKey of ['links', 'data', 'banks']) {
    const candidate = decoded[wrapperKey];
    if (
      candidate &&
      typeof candidate === 'object' &&
      !Array.isArray(candidate) &&
      typeof candidate.applyUrl !== 'string'
    ) {
      return candidate;
    }
  }

  return decoded;
}

/**
 * Safely parses and validates AFFILIATE_LINKS_JSON into sanitized link entries.
 *
 * @param {string|undefined|null} rawEnvJson
 * @returns {Record<string, { applyUrl: string, isAffiliate: boolean, ctaLabel: string }>}
 */
function parseAffiliateLinksConfig(rawEnvJson) {
  if (typeof rawEnvJson !== 'string' || rawEnvJson.trim().length === 0) {
    return {};
  }

  let decoded;
  try {
    decoded = JSON.parse(rawEnvJson);
  } catch {
    console.warn('[config/affiliate-links] Malformed AFFILIATE_LINKS_JSON; falling back to empty links.');
    return {};
  }

  const rawMap = extractBankLinkMap(decoded);
  if (!rawMap) {
    return {};
  }

  const sanitizedLinks = {};
  for (const [rawKey, rawEntry] of Object.entries(rawMap)) {
    if (typeof rawKey !== 'string') continue;
    const bankCode = rawKey.trim().toUpperCase();
    if (!bankCode) continue;

    if (!rawEntry || typeof rawEntry !== 'object' || Array.isArray(rawEntry)) {
      continue;
    }

    const validatedUrl = validateHttpsApplyUrl(rawEntry.applyUrl);
    if (!validatedUrl) {
      continue;
    }

    // Strict Google Play compliance: affiliate styling/disclosure only on explicit boolean true
    const isAffiliate = rawEntry.isAffiliate === true;
    const rawLabel = typeof rawEntry.ctaLabel === 'string' ? rawEntry.ctaLabel.trim() : '';
    const ctaLabel = rawLabel.length > 0
      ? rawLabel
      : (isAffiliate ? DEFAULT_AFFILIATE_CTA_LABEL : DEFAULT_OFFICIAL_CTA_LABEL);

    sanitizedLinks[bankCode] = {
      applyUrl: validatedUrl,
      isAffiliate,
      ctaLabel,
    };
  }

  return sanitizedLinks;
}

// ============================================================
// GET /api/config/affiliate-links
// ============================================================

router.get('/affiliate-links', (req, res) => {
  res.setHeader('Cache-Control', CACHE_CONTROL_HEADER);
  const links = parseAffiliateLinksConfig(process.env.AFFILIATE_LINKS_JSON);
  return res.status(200).json({
    version: 1,
    updatedAt: new Date().toISOString(),
    links,
  });
});

router.validateHttpsApplyUrl = validateHttpsApplyUrl;
router.parseAffiliateLinksConfig = parseAffiliateLinksConfig;
router.CACHE_CONTROL_HEADER = CACHE_CONTROL_HEADER;

module.exports = router;
