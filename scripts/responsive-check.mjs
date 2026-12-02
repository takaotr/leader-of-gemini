// Responsive layout check: opens pages at multiple widths in a headless touch-enabled browser.
// Reports horizontal overflow, touch targets smaller than 44x44, and form fields with font size < 16px; optionally saves screenshots.
// Usage:
//   node responsive-check.mjs --base http://127.0.0.1:8000 --pages "/,/about"
//        [--protected "/admin,/admin/posts" --login /admin/login]   credentials: CHECK_EMAIL, CHECK_PASSWORD env vars
//        [--widths 320,375,768,1024,1440] [--screens "375:/admin/posts,1280:/"] [--output folder]
// Playwright is not installed separately: uses playwright-core from the npx cache (or set PLAYWRIGHT_CORE).
import { createRequire } from 'node:module';
import { existsSync, mkdirSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';

const arg = (name, def = '') => {
    const i = process.argv.indexOf('--' + name);
    return i > -1 ? process.argv[i + 1] : def;
};
const list = (s) => s.split(',').map((x) => x.trim()).filter(Boolean);

const base = arg('base', 'http://127.0.0.1:8000');
const pages = list(arg('pages', '/'));
const protectedPages = list(arg('protected'));
const loginPath = arg('login');
const widths = list(arg('widths', '320,375,768,1024,1440')).map(Number);
const screens = list(arg('screens')).map((s) => { const [w, path] = s.split(':'); return { w: Number(w), path }; });
const outputDir = arg('output', '.');

function findPlaywright() {
    if (process.env.PLAYWRIGHT_CORE) return [process.env.PLAYWRIGHT_CORE];
    const npx = join(process.env.LOCALAPPDATA || '', 'npm-cache', '_npx');
    if (!existsSync(npx)) return [];
    return readdirSync(npx)
        .map((d) => join(npx, d, 'node_modules', 'playwright-core'))
        .filter((p) => existsSync(p))
        .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs);
}

async function launchBrowser() {
    for (const p of findPlaywright()) {
        try {
            const { chromium } = createRequire(join(p, 'package.json'))(p);
            return await chromium.launch({ headless: true });
        } catch { /* version mismatch with installed browser; try next */ }
    }
    throw new Error('playwright-core or compatible browser not found (set PLAYWRIGHT_CORE)');
}

// Runs inside page: overflow, small touch targets, small form input font size
function measure() {
    const visible = (e) => {
        const r = e.getBoundingClientRect();
        return r.width > 0 && r.height > 0 && !e.closest('.table-responsive,.app-sidebar,.visually-hidden,.sr-only');
    };
    const label = (e) => (e.getAttribute('aria-label') || e.textContent.trim().replace(/\s+/g, ' ').slice(0, 16) || e.tagName.toLowerCase());
    const overflowEls = [...document.querySelectorAll('body *')]
        .filter((e) => visible(e) && getComputedStyle(e).position !== 'fixed' && e.getBoundingClientRect().right > innerWidth + 1)
        .slice(0, 3).map((e) => e.tagName.toLowerCase() + '.' + [...e.classList].slice(0, 2).join('.'));
    // Touch target: check if points 20px from center in 4 directions still hit this element (accounts for ::after hit area)
    const narrow = [...document.querySelectorAll('a,button,select,input:not([type=hidden]),summary')].filter((e) => {
        if (!visible(e)) return false;
        const r = e.getBoundingClientRect();
        if (r.width >= 44 && r.height >= 44) return false;
        const cx = r.left + r.width / 2, cy = r.top + r.height / 2;
        if (cy < 0 || cy > innerHeight) return false;
        const hits = [[cx - 20, cy], [cx + 20, cy], [cx, cy - 20], [cx, cy + 20]]
            .filter(([x, y]) => { const h = document.elementFromPoint(x, y); return h && (h === e || e.contains(h)); }).length;
        return hits < 4 && Math.min(r.width, r.height) < 40;
    }).map((e) => { const r = e.getBoundingClientRect(); return `${label(e)} ${Math.round(r.width)}x${Math.round(r.height)}`; });
    const smallFont = [...document.querySelectorAll('input:not([type=checkbox]):not([type=radio]):not([type=hidden]),select,textarea')]
        .filter((e) => visible(e) && parseFloat(getComputedStyle(e).fontSize) < 16).length;
    return { overflow: Math.max(0, document.documentElement.scrollWidth - innerWidth), overflowEls, narrow, smallFont };
}

const browser = await launchBrowser();
const lines = [];
let issues = 0;
try {
    if (screens.length) mkdirSync(outputDir, { recursive: true });
    for (const w of widths) {
        const touch = w < 1024;
        const ctx = await browser.newContext({ viewport: { width: w, height: 800 }, isMobile: w < 768, hasTouch: touch, deviceScaleFactor: 2 });
        const page = await ctx.newPage();
        const urls = [...pages];
        if (protectedPages.length && loginPath) {
            await page.goto(base + loginPath, { waitUntil: 'networkidle' });
            await page.fill('input[type=email],input[name=email]', process.env.CHECK_EMAIL || '');
            await page.fill('input[type=password]', process.env.CHECK_PASSWORD || '');
            await Promise.all([page.waitForNavigation(), page.press('input[type=password]', 'Enter')]);
            urls.push(...protectedPages);
        }
        for (const path of urls) {
            const resp = await page.goto(base + path, { waitUntil: 'networkidle' });
            const m = await page.evaluate(measure);
            // Touch target and 16px rules apply only at touch widths
            const narrow = touch ? m.narrow : [];
            const narrowText = narrow.length ? `(${narrow.length}) ` + narrow.slice(0, 4).join(', ') : '-';
            const small = touch ? m.smallFont : 0;
            const status = resp ? resp.status() : 0;
            if (m.overflow || narrow.length || small || status >= 400) {
                issues++;
                lines.push(`${w} ${path} [${status}] overflow:${m.overflow}px ${m.overflowEls.join(' ')} | narrow: ${narrowText} | <16px inputs: ${small}`);
            }
        }
        for (const sc of screens.filter((x) => x.w === w)) {
            await page.goto(base + sc.path, { waitUntil: 'networkidle' });
            const file = join(outputDir, `screen-${w}-${sc.path.replace(/[^a-z0-9]+/gi, '_') || 'home'}.png`);
            await page.screenshot({ path: file });
            lines.push(`screen: ${file}`);
        }
        await ctx.close();
    }
} finally {
    await browser.close();
}
console.log(issues ? lines.join('\n') : `CLEAN: ${widths.join('/')} px, ${pages.length + protectedPages.length} page(s)\n` + lines.join('\n'));
process.exit(issues ? 1 : 0);
