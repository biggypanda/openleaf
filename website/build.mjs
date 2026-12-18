// Statik site üreticisi: her dil için ayrı HTML yazar (/, /tr/, /de/).
// Metinler src/i18n/<dil>.json dosyalarında; şablonlar src/templates altında.
// Kullanım: node build.mjs  ->  dist/ klasörü Hostinger'a (public_html) yüklenir.
import { readFileSync, writeFileSync, mkdirSync, rmSync, cpSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execSync } from 'node:child_process';

const ROOT = dirname(fileURLToPath(import.meta.url));
const SRC = join(ROOT, 'src');
const OUT = join(ROOT, 'dist');
const SITE = 'https://openleafnotes.com';

export const LANGS = [
  { code: 'en', base: '/' },
  { code: 'tr', base: '/tr/' },
  { code: 'de', base: '/de/' },
];
const PAGES = [
  { template: 'index.html', path: '' },
  { template: 'privacy.html', path: 'privacy/' },
];

// Arama motorları için uygulama bilgisi (yalnızca ana sayfada). Puan, yazar gibi doğrulanamayan alanlar yok.
function jsonLd(t, lang, url) {
  const data = {
    '@context': 'https://schema.org',
    '@type': 'SoftwareApplication',
    name: 'OpenLeaf',
    url,
    description: t.meta.description,
    inLanguage: lang,
    applicationCategory: 'EducationalApplication',
    operatingSystem: 'iPadOS 18 or later',
    downloadUrl: 'https://apps.apple.com/app/id6832556915',
    installUrl: 'https://apps.apple.com/app/id6832556915',
    image: `${SITE}/assets/img/og-${lang}.png`,
    license: 'https://www.gnu.org/licenses/gpl-3.0.html',
    isAccessibleForFree: true,
    offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
    sameAs: ['https://github.com/biggypanda/openleaf'],
  };
  // </script> kaçışı: metinde "<" geçerse etiketi kapatamasın
  return `<script type="application/ld+json">${JSON.stringify(data).replace(/</g, '\\u003c')}</script>\n`;
}

// Sitemap lastmod: src/ altındaki son commit tarihi; git yoksa bugünün tarihi
function lastModified() {
  try {
    const d = execSync('git log -1 --format=%cs -- src', { cwd: ROOT, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    if (/^\d{4}-\d{2}-\d{2}$/.test(d)) return d;
  } catch {}
  return new Date().toISOString().slice(0, 10);
}

const esc = (s) => String(s)
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function lookup(data, key) {
  return key.split('.').reduce((o, k) => (o == null ? undefined : o[k]), data);
}

// {{#each list}} ... {{/each}} içinde {{.}} ya da {{alan}} kullanılır; önce dış sözlük, sonra öğe aranır.
// {{key}} kaçışlı metin, {{{key}}} ham HTML (metinde <em>, <br> gibi küçük işaretler için).
function render(tpl, data, file) {
  tpl = tpl.replace(/\{\{#each ([\w.]+)\}\}([\s\S]*?)\{\{\/each\}\}/g, (_, key, body) => {
    const list = lookup(data, key);
    if (!Array.isArray(list)) throw new Error(`${file}: "${key}" bir liste değil`);
    return list.map((item, i) => render(body, { ...data, ...(typeof item === 'object' ? item : {}), '.': item, '@index': i, '@n': i + 1 }, file)).join('');
  });
  return tpl
    .replace(/\{\{\{\s*([\w.@]+)\s*\}\}\}/g, (_, key) => {
      const v = key === '.' ? data['.'] : lookup(data, key) ?? data[key];
      if (v === undefined) throw new Error(`${file}: eksik metin "${key}" (${data.lang})`);
      return String(v);
    })
    .replace(/\{\{\s*([\w.@]+)\s*\}\}/g, (_, key) => {
      const v = key === '.' ? data['.'] : lookup(data, key) ?? data[key];
      if (v === undefined) throw new Error(`${file}: eksik metin "${key}" (${data.lang})`);
      return esc(v);
    });
}

function build() {
  const t0 = Date.now();
  rmSync(OUT, { recursive: true, force: true });
  mkdirSync(OUT, { recursive: true });

  const partials = {
    head: readFileSync(join(SRC, 'templates/_head.html'), 'utf8'),
    bar: readFileSync(join(SRC, 'templates/_bar.html'), 'utf8'),
    foot: readFileSync(join(SRC, 'templates/_foot.html'), 'utf8'),
  };
  const cssVersion = Date.now().toString(36);
  const sitemap = [];

  for (const page of PAGES) {
    let tpl = readFileSync(join(SRC, 'templates', page.template), 'utf8');
    tpl = tpl.replace(/\{\{>\s*(\w+)\s*\}\}/g, (_, name) => partials[name]);
    for (const lang of LANGS) {
      const t = JSON.parse(readFileSync(join(SRC, 'i18n', `${lang.code}.json`), 'utf8'));
      const alt = Object.fromEntries(LANGS.map((l) => [l.code, `${SITE}${l.base}${page.path}`]));
      const data = {
        ...t,
        lang: lang.code,
        og_locale: { en: 'en_US', tr: 'tr_TR', de: 'de_DE' }[lang.code],
        base: lang.base,
        root: '/',
        v: cssVersion,
        page: page.path === '' ? 'home' : 'privacy',
        url: alt[lang.code],
        alt_en: alt.en, alt_tr: alt.tr, alt_de: alt.de,
        // Dil seçicideki bağlantılar aynı sayfanın diğer dillerine gider
        link_en: `/${page.path}`, link_tr: `/tr/${page.path}`, link_de: `/de/${page.path}`,
        cur_en: lang.code === 'en' ? 'page' : 'false',
        cur_tr: lang.code === 'tr' ? 'page' : 'false',
        cur_de: lang.code === 'de' ? 'page' : 'false',
        meta: page.path === '' ? t.meta : t.privacy.meta,
        jsonld: page.path === '' ? jsonLd(t, lang.code, alt[lang.code]) : '',
      };
      const html = render(tpl, data, page.template);
      const dir = join(OUT, lang.base.slice(1), page.path);
      mkdirSync(dir, { recursive: true });
      writeFileSync(join(dir, 'index.html'), html);
      sitemap.push({ url: alt[lang.code], alt });
    }
  }

  // Varlıklar
  cpSync(join(SRC, 'css'), join(OUT, 'assets/css'), { recursive: true });
  cpSync(join(SRC, 'js'), join(OUT, 'assets/js'), { recursive: true });
  cpSync(join(SRC, 'assets'), join(OUT, 'assets'), { recursive: true });
  mkdirSync(join(OUT, 'assets/vendor'), { recursive: true });
  for (const f of ['gsap.min.js', 'ScrollTrigger.min.js']) {
    cpSync(join(ROOT, 'node_modules/gsap/dist', f), join(OUT, 'assets/vendor', f));
  }
  mkdirSync(join(OUT, 'assets/fonts'), { recursive: true });
  const fonts = [
    ['caveat', 'caveat-latin-600-normal.woff2'], ['caveat', 'caveat-latin-ext-600-normal.woff2'],
    ['newsreader', 'newsreader-latin-400-normal.woff2'], ['newsreader', 'newsreader-latin-ext-400-normal.woff2'],
    ['newsreader', 'newsreader-latin-500-normal.woff2'], ['newsreader', 'newsreader-latin-ext-500-normal.woff2'],
    ['newsreader', 'newsreader-latin-400-italic.woff2'], ['newsreader', 'newsreader-latin-ext-400-italic.woff2'],
  ];
  for (const [pkg, f] of fonts) cpSync(join(ROOT, `node_modules/@fontsource/${pkg}/files`, f), join(OUT, 'assets/fonts', f));

  // Kök dosyalar
  if (existsSync(join(SRC, 'static'))) cpSync(join(SRC, 'static'), OUT, { recursive: true });
  const lastmod = lastModified();
  const urls = sitemap.map(({ url, alt }) => `  <url>
    <loc>${url}</loc>
    <lastmod>${lastmod}</lastmod>
${LANGS.map((l) => `    <xhtml:link rel="alternate" hreflang="${l.code}" href="${alt[l.code]}"/>`).join('\n')}
    <xhtml:link rel="alternate" hreflang="x-default" href="${alt.en}"/>
  </url>`).join('\n');
  writeFileSync(join(OUT, 'sitemap.xml'), `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">
${urls}
</urlset>
`);
  writeFileSync(join(OUT, 'robots.txt'), `User-agent: *\nAllow: /\n\nSitemap: ${SITE}/sitemap.xml\n`);
  console.log(`dist/ hazır (${Date.now() - t0} ms)`);
}

build();
