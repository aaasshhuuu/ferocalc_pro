// FeroCalc Public Config API — Affiliate Links Regression Test Suite
// Exercises GET /api/config/affiliate-links end-to-end against backend/server.js
// as well as unit validation helpers in backend/routes/config.js.

'use strict';

process.env.VERCEL = '1';

const assert = require('assert');
const app = require('../server');
const configRouter = require('../routes/config');
const {
  validateHttpsApplyUrl,
  parseAffiliateLinksConfig,
  CACHE_CONTROL_HEADER,
} = configRouter;

async function main() {
  console.log('======================================================');
  console.log('FeroCalc Affiliate Links Config API Regression Tests');
  console.log('======================================================\n');

  const originalAffiliateJson = process.env.AFFILIATE_LINKS_JSON;

  const server = await new Promise((resolve) => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
  const port = server.address().port;
  const baseUrl = `http://127.0.0.1:${port}`;

  let passed = 0;
  let failed = 0;

  async function test(name, fn) {
    try {
      await fn();
      passed++;
      console.log(`  PASS: ${name}`);
    } catch (err) {
      failed++;
      console.error(`  FAIL: ${name}`);
      console.error(`    ${err.message}`);
    }
  }

  try {
    // 1. Default 200 response when AFFILIATE_LINKS_JSON is unset or empty
    await test('1.1 Unset AFFILIATE_LINKS_JSON returns 200 OK with empty links and Cache-Control header', async () => {
      delete process.env.AFFILIATE_LINKS_JSON;

      const res = await fetch(`${baseUrl}/api/config/affiliate-links`);
      assert.strictEqual(res.status, 200);
      assert.strictEqual(res.headers.get('cache-control'), CACHE_CONTROL_HEADER);

      const json = await res.json();
      assert.strictEqual(json.version, 1);
      assert.strictEqual(typeof json.updatedAt, 'string');
      assert.strictEqual(new Date(json.updatedAt).toISOString(), json.updatedAt);
      assert.deepStrictEqual(json.links, {});
    });

    await test('1.2 Empty or whitespace-only AFFILIATE_LINKS_JSON returns 200 OK with empty links', async () => {
      for (const emptyVal of ['', '   ', '\n\t']) {
        process.env.AFFILIATE_LINKS_JSON = emptyVal;
        const res = await fetch(`${baseUrl}/api/config/affiliate-links`);
        assert.strictEqual(res.status, 200);
        assert.strictEqual(res.headers.get('cache-control'), 'public, max-age=300, s-maxage=900');

        const json = await res.json();
        assert.strictEqual(json.version, 1);
        assert.ok(!Number.isNaN(Date.parse(json.updatedAt)));
        assert.deepStrictEqual(json.links, {});
      }
    });

    await test('1.3 Versioned alias /api/v1/config/affiliate-links also returns 200 OK', async () => {
      delete process.env.AFFILIATE_LINKS_JSON;
      const res = await fetch(`${baseUrl}/api/v1/config/affiliate-links`);
      assert.strictEqual(res.status, 200);
      const json = await res.json();
      assert.strictEqual(json.version, 1);
      assert.deepStrictEqual(json.links, {});
    });

    // 2. Valid AFFILIATE_LINKS_JSON overrides
    await test('2.1 Valid AFFILIATE_LINKS_JSON overrides return sanitized partner and official entries', async () => {
      process.env.AFFILIATE_LINKS_JSON = JSON.stringify({
        UNITY_SFB: {
          applyUrl: 'https://partners.ferocalc.app/unity-fd?ref=v130',
          isAffiliate: true,
          ctaLabel: 'Open FD on Bank Website',
        },
        idfc_first: {
          applyUrl: 'https://partners.ferocalc.app/idfc-fd',
          isAffiliate: true,
        },
        SBI: {
          applyUrl: 'https://sbi.co.in/web/interest-rates/deposit-rates/retail-domestic-term-deposits',
          isAffiliate: false,
        },
        AXIS: {
          applyUrl: 'https://partners.ferocalc.app/@verified/axis-fd',
          isAffiliate: 'true', // Non-boolean must NOT escalate to isAffiliate: true
        },
      });

      const res = await fetch(`${baseUrl}/api/config/affiliate-links`);
      assert.strictEqual(res.status, 200);
      assert.strictEqual(res.headers.get('cache-control'), 'public, max-age=300, s-maxage=900');

      const json = await res.json();
      assert.strictEqual(json.version, 1);
      assert.deepStrictEqual(json.links, {
        UNITY_SFB: {
          applyUrl: 'https://partners.ferocalc.app/unity-fd?ref=v130',
          isAffiliate: true,
          ctaLabel: 'Open FD on Bank Website',
        },
        IDFC_FIRST: {
          applyUrl: 'https://partners.ferocalc.app/idfc-fd',
          isAffiliate: true,
          ctaLabel: 'Open FD on Bank Website',
        },
        SBI: {
          applyUrl: 'https://sbi.co.in/web/interest-rates/deposit-rates/retail-domestic-term-deposits',
          isAffiliate: false,
          ctaLabel: 'Check Official FD Page',
        },
        AXIS: {
          applyUrl: 'https://partners.ferocalc.app/@verified/axis-fd',
          isAffiliate: false,
          ctaLabel: 'Check Official FD Page',
        },
      });
    });

    await test('2.2 Supports wrapped { "links": { ... } } AFFILIATE_LINKS_JSON format', async () => {
      process.env.AFFILIATE_LINKS_JSON = JSON.stringify({
        version: 1,
        links: {
          HDFC: {
            applyUrl: 'https://partners.ferocalc.app/hdfc',
            isAffiliate: true,
            ctaLabel: '  Apply via Partner  ',
          },
        },
      });

      const res = await fetch(`${baseUrl}/api/config/affiliate-links`);
      assert.strictEqual(res.status, 200);
      const json = await res.json();
      assert.deepStrictEqual(json.links, {
        HDFC: {
          applyUrl: 'https://partners.ferocalc.app/hdfc',
          isAffiliate: true,
          ctaLabel: 'Apply via Partner',
        },
      });
    });

    // 3. Malformed JSON resilience
    await test('3.1 Malformed JSON in AFFILIATE_LINKS_JSON fails gracefully with 200 OK and empty links', async () => {
      const malformedPayloads = [
        '{bad json',
        '{"UNITY_SFB": ',
        '[]',
        'null',
        '12345',
        '"string-payload"',
        'true',
      ];

      for (const payload of malformedPayloads) {
        process.env.AFFILIATE_LINKS_JSON = payload;
        const res = await fetch(`${baseUrl}/api/config/affiliate-links`);
        assert.strictEqual(res.status, 200, `Expected 200 for payload: ${payload}`);
        assert.strictEqual(res.headers.get('cache-control'), 'public, max-age=300, s-maxage=900');

        const json = await res.json();
        assert.strictEqual(json.version, 1);
        assert.ok(!Number.isNaN(Date.parse(json.updatedAt)));
        assert.deepStrictEqual(json.links, {});
      }
    });

    // 4. Non-https, whitespace, embedded credentials, and malformed entry rejection
    await test('4.1 Strictly rejects non-https URLs, whitespace, embedded credentials, and invalid entries while keeping valid ones', async () => {
      process.env.AFFILIATE_LINKS_JSON = JSON.stringify({
        HTTP_BANK: { applyUrl: 'http://insecure.bank.in/fd', isAffiliate: true },
        UPPER_SCHEME: { applyUrl: 'HTTPS://sbi.co.in/fd', isAffiliate: true },
        JS_SCHEME: { applyUrl: 'javascript:alert(1)', isAffiliate: true },
        DATA_SCHEME: { applyUrl: 'data:text/html,<script>alert(1)</script>', isAffiliate: true },
        FILE_SCHEME: { applyUrl: 'file:///etc/passwd', isAffiliate: true },
        NO_SCHEME: { applyUrl: 'sbi.co.in/fd', isAffiliate: true },
        LEADING_SPACE: { applyUrl: ' https://sbi.co.in/fd', isAffiliate: true },
        TRAILING_SPACE: { applyUrl: 'https://sbi.co.in/fd ', isAffiliate: true },
        INNER_SPACE: { applyUrl: 'https://sbi.co.in/fd rates', isAffiliate: true },
        CONTROL_CHAR: { applyUrl: 'https://sbi.co.in/fd\n', isAffiliate: true },
        CREDS_USER_PASS: { applyUrl: 'https://user:pass@sbi.co.in/fd', isAffiliate: true },
        CREDS_USER_ONLY: { applyUrl: 'https://user@sbi.co.in/fd', isAffiliate: true },
        CREDS_EMPTY_AT: { applyUrl: 'https://:@sbi.co.in/fd', isAffiliate: true },
        NO_HOST: { applyUrl: 'https://', isAffiliate: true },
        EMPTY_URL: { applyUrl: '', isAffiliate: true },
        NOT_OBJECT: 'https://sbi.co.in/fd',
        ARRAY_ENTRY: ['https://sbi.co.in/fd'],
        '   ': { applyUrl: 'https://sbi.co.in/fd', isAffiliate: true },
        INDUSIND: {
          applyUrl: 'https://partners.ferocalc.app/indusind-fd',
          isAffiliate: true,
        },
      });

      const res = await fetch(`${baseUrl}/api/config/affiliate-links`);
      assert.strictEqual(res.status, 200);
      const json = await res.json();
      assert.deepStrictEqual(json.links, {
        INDUSIND: {
          applyUrl: 'https://partners.ferocalc.app/indusind-fd',
          isAffiliate: true,
          ctaLabel: 'Open FD on Bank Website',
        },
      });
    });

    await test('4.2 Unit validation helpers enforce strict https:// URL rules', () => {
      assert.strictEqual(validateHttpsApplyUrl('https://unity.bank.in/fd'), 'https://unity.bank.in/fd');
      assert.strictEqual(validateHttpsApplyUrl('http://unity.bank.in/fd'), null);
      assert.strictEqual(validateHttpsApplyUrl('https://user:secret@unity.bank.in/fd'), null);
      assert.strictEqual(validateHttpsApplyUrl('https://unity.bank.in/bad path'), null);
      assert.strictEqual(validateHttpsApplyUrl(' https://unity.bank.in/fd'), null);
      assert.strictEqual(validateHttpsApplyUrl(null), null);
      assert.deepStrictEqual(parseAffiliateLinksConfig(undefined), {});
    });
  } finally {
    if (originalAffiliateJson === undefined) {
      delete process.env.AFFILIATE_LINKS_JSON;
    } else {
      process.env.AFFILIATE_LINKS_JSON = originalAffiliateJson;
    }
    server.close();
  }

  console.log(`\nAffiliate Links Config test summary: ${passed} passed, ${failed} failed.`);
  if (failed > 0) {
    process.exit(1);
  }
}

main().catch((err) => {
  console.error('Fatal test error:', err);
  process.exit(1);
});
