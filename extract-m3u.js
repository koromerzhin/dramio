#!/usr/bin/env node
// extract-m3u.js — build an M3U playlist from a nartodrama.com "detail/watch/..." URL
// Usage: node extract-m3u.js <url> [output.m3u]
// Requires: playwright (npm i playwright) + a Chromium binary (npx playwright install chromium)

const fs = require('fs');
const path = require('path');

const PLAYWRIGHT_CANDIDATES = [
  process.env.PLAYWRIGHT_PATH,
  '/home/koromerzhin/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright',
  path.join(process.cwd(), 'node_modules', 'playwright'),
];
let pwModule = null;
for (const c of PLAYWRIGHT_CANDIDATES) {
  if (!c) continue;
  try { pwModule = require(c); break; } catch (e) {}
}
if (!pwModule) {
  try { pwModule = require('playwright'); } catch (e) {}
}
if (!pwModule) {
  console.error('playwright not found. Install with: npm i playwright && npx playwright install chromium');
  process.exit(1);
}
const { chromium } = pwModule;

const CHROME_CANDIDATES = [
  process.env.CHROME_PATH,
  '/home/koromerzhin/.cache/ms-playwright/chromium-1254/chrome-linux64/chrome',
  '/home/koromerzhin/.cache/ms-playwright/chromium-1248/chrome-linux64/chrome',
  '/usr/bin/google-chrome',
  '/usr/bin/chromium',
  '/usr/bin/chromium-browser',
];
function findChrome() {
  for (const c of CHROME_CANDIDATES) {
    if (c && fs.existsSync(c)) return c;
  }
  return undefined;
}

function parseUrl(input) {
  const u = new URL(input);
  // /detail/watch/{slug}/{episode}
  const m = u.pathname.match(/\/detail\/watch\/([^/]+)/);
  if (!m) throw new Error('URL must contain /detail/watch/{slug}/...');
  return { origin: u.origin, slug: decodeURIComponent(m[1]), lang: u.searchParams.get('lang') || 'fr-FR' };
}

async function main() {
  const input = process.argv[2];
  if (!input) { console.error('Usage: node extract-m3u.js <url> [output.m3u]'); process.exit(1); }
  const { origin, slug, lang } = parseUrl(input);
  const exe = findChrome();
  const browser = await chromium.launch({ headless: true, ...(exe ? { executablePath: exe } : {}) });
  const context = await browser.newContext({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36', locale: lang });
  const page = await context.newPage();

  const startUrl = `${origin}/detail/watch/${slug}/1?lang=${encodeURIComponent(lang)}`;
  await page.goto(startUrl, { waitUntil: 'domcontentloaded', timeout: 60000 });
  await page.waitForTimeout(6000);
  await page.evaluate(() => { try { if (window.Swal) window.Swal.close(); } catch (e) {} document.querySelectorAll('.swal2-container').forEach(e => e.remove()); });

  // extract rs_ctx token embedded in page
  const html = await page.content();
  const i = html.indexOf('eyJtb3ZpZV9pZCI');
  if (i < 0) { console.error('rs_ctx token not found in page'); await browser.close(); process.exit(1); }
  let j = i;
  while (j < html.length && !'"&<> '.includes(html[j])) j++;
  const token = html.slice(i, j);

  // episode count
  const countUrl = `${origin}/e/rs/detail/watch/${slug}/check-new-episodes?lang=${encodeURIComponent(lang)}`;
  const countRes = await page.evaluate(async (u) => { const r = await fetch(u, { credentials: 'include' }); return r.json(); }, countUrl);
  const total = countRes.current_count || countRes.new_count || countRes.api_count;
  if (!total) { console.error('could not determine episode count'); await browser.close(); process.exit(1); }
  console.error(`Found ${total} episodes for ${slug}`);

  const results = [];
  for (let ep = 1; ep <= total; ep++) {
    const apiUrl = `${origin}/e/rs/detail/watch/${slug}/${ep}/refresh-source?lang=${encodeURIComponent(lang)}&rs_ctx=${encodeURIComponent(token)}&force=1`;
    const data = await page.evaluate(async (u) => { const r = await fetch(u, { credentials: 'include' }); return r.json(); }, apiUrl);
    if (data && data.play_url) {
      results.push({ ep, url: data.play_url });
      const pct = Math.round((ep / total) * 100);
      console.error(`  ${ep}/${total} (${pct}%): ok`);
    } else {
      const pct = Math.round((ep / total) * 100);
      console.error(`  ${ep}/${total} (${pct}%): FAILED ${JSON.stringify(data).slice(0, 120)}`);
    }
    await new Promise(r => setTimeout(r, 150));
  }

  await browser.close();

  const outPath = process.argv[3] || `${slug}.m3u`;
  const lines = ['#EXTM3U'];
  for (const r of results) {
    lines.push(`#EXTINF:-1,Episode ${r.ep}`);
    lines.push(r.url);
  }
  fs.writeFileSync(outPath, lines.join('\n') + '\n');
  console.error(`Wrote ${results.length}/${total} entries (${Math.round(results.length/total*100)}%) to ${outPath}`);
}

main().catch(e => { console.error(e); process.exit(1); });
