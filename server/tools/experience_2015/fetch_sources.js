// fetch_sources.js -- the evidence pack for the Tanki Online 2015 experience system: downloads every listed page (Wayback
// captures of the 2015 tankiwiki, the 2014-2016 ru forum topics, the official tankionline.com posts), turns each into readable
// text and records what was read.
//
//   node server/tools/experience_2015/fetch_sources.js            download all, write raw/<id>.txt + sources.json
//   node server/tools/experience_2015/fetch_sources.js --check    re-hash every raw/ file against sources.json (no network)
//   node server/tools/experience_2015/fetch_sources.js --html-cache <dir>
//                                                                 keep the downloaded HTML in <dir> and reuse it on the next
//                                                                 run (re-extraction without the network)
//
// Output: server/docs/research/experience_2015/raw/<id>.txt (a picture source: raw/<id>.<ext>) and .../sources.json.
// Wayback pages are read in the "id_" form (the page as it was served, without the archive toolbar). Forum topics keep only
// the page header and the first post (the developer's), not the replies. Official posts keep only the post itself (the live
// site's "News and Events" strip changes daily). Nothing here interprets a value; the documents next to sources.json do.
'use strict';
const fs = require('fs');
const path = require('path');
const http = require('http');
const https = require('https');
const zlib = require('zlib');
const crypto = require('crypto');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const OUT_DIR = path.join(ROOT, 'server', 'docs', 'research', 'experience_2015');
const RAW_DIR = path.join(OUT_DIR, 'raw');
const SOURCES_JSON = path.join(OUT_DIR, 'sources.json');

const DELAY_MS = 1500;
const RETRIES = 2;
const USER_AGENT = 'experience-2015-research/1.0 (evidence pack; polite, one request at a time)';

const wb = (ts, original) => `https://web.archive.org/web/${ts}/${original}`;
/** A tankiwiki page as the Wayback CDX index spells it ("http://ru.tankiwiki.com:80/%D0%97..."). */
const wiki = (lang, name, port80 = true) => `http://${lang}.tankiwiki.com${port80 ? ':80' : ''}/${encodeURIComponent(name)}`;
const topic = (n, port80) => `http://ru.tankiforum.com${port80 ? ':80' : ''}/index.php?showtopic=${n}`;

// ---- the sources --------------------------------------------------------------------------------------------------------
// pageLastEdited: the footer date as printed on the capture ("This page was last modified on ..." / "Последнее изменение этой
// страницы: ..."); a run that reads a different date says so in the entry's notes. Forum posts and official posts have no
// footer date; their publication date is read off the page into sources.json "published".
// group: "experience" (the XP / score / rank rules) or "balance" (BALANCE_2015.md, reference only).
// Every Wayback timestamp below was checked against the CDX index (2015 captures, status 200) on 2026-10-15.
const SOURCES = [
  // ranks
  { id: 'ranks_en_2015-01', kind: 'wiki-capture', group: 'experience', title: 'Ranks (en wiki)',
    url: wb('20150107160537', wiki('en', 'Ranks')), pageLastEdited: '24 March 2014, at 22:07' },
  { id: 'ranks_en_2015-10', kind: 'wiki-capture', group: 'experience', title: 'Ranks (en wiki)',
    url: wb('20151007084028', wiki('en', 'Ranks')), pageLastEdited: '9 September 2015, at 04:15' },
  { id: 'ranks_en_2015-12', kind: 'wiki-capture', group: 'experience', title: 'Ranks (en wiki)',
    url: wb('20151225143228', wiki('en', 'Ranks')), pageLastEdited: '17 December 2015, at 15:18' },
  { id: 'ranks_ru_2015-05', kind: 'wiki-capture', group: 'experience', title: 'Звания / Ranks (ru wiki)',
    url: wb('20150506074757', wiki('ru', 'Звания')), pageLastEdited: '20:29, 9 января 2015' },
  // The rank-up crystal "tables" on the Ranks pages are pictures; these are the pictures themselves.
  { id: 'img_rank_crystals_ru', kind: 'wiki-image', group: 'experience', ext: 'jpg',
    title: 'Kri_za_zvaniya.jpg: crystals per new rank (the picture on ranks_ru_2015-05 and crystals_ru_2015-05)',
    url: wb('20151106040547', 'http://ru.tankiwiki.com/images/thumb/a/a0/Kri_za_zvaniya.jpg/800px-Kri_za_zvaniya.jpg'),
    pageLastEdited: null },
  { id: 'img_rank_crystals_en', kind: 'wiki-image', group: 'experience', ext: 'jpg',
    title: 'Referals_new_en.jpg: crystals per new rank (the picture on ranks_en_2015-12; earliest capture of the file is 2016-03)',
    url: wb('20160305130026', 'http://en.tankiwiki.com/images/thumb/5/5e/Referals_new_en.jpg/771px-Referals_new_en.jpg'),
    pageLastEdited: null },
  { id: 'rank_limits_en_2015-07', kind: 'wiki-capture', group: 'experience', title: 'Rank limits (en wiki)',
    url: wb('20150712232501', wiki('en', 'Rank_limits')), pageLastEdited: '25 January 2015, at 22:10' },
  // battle modes and scoring
  { id: 'battle_modes_en_2015-05', kind: 'wiki-capture', group: 'experience', title: 'Battle modes (en wiki)',
    url: wb('20150501114854', wiki('en', 'Battle_modes', false)), pageLastEdited: '30 July 2014, at 12:44' },
  { id: 'battle_modes_ru_2015-06', kind: 'wiki-capture', group: 'experience', title: 'Режимы боя / Battle modes (ru wiki)',
    url: wb('20150620055019', wiki('ru', 'Режимы_боя')), pageLastEdited: '03:14, 17 января 2015' },
  { id: 'dm_ru_2015-03', kind: 'wiki-capture', group: 'experience', title: 'Каждый сам за себя / DM (ru wiki)',
    url: wb('20150317183757', wiki('ru', 'Каждый_сам_за_себя')), pageLastEdited: '12:05, 17 января 2015' },
  { id: 'tdm_ru_2015-06', kind: 'wiki-capture', group: 'experience', title: 'Командный бой / TDM (ru wiki)',
    url: wb('20150621182203', wiki('ru', 'Командный_бой')), pageLastEdited: '12:05, 17 января 2015' },
  { id: 'ctf_ru_2015-06', kind: 'wiki-capture', group: 'experience', title: 'Захват флага / CTF (ru wiki)',
    url: wb('20150621182127', wiki('ru', 'Захват_флага')), pageLastEdited: '12:05, 17 января 2015' },
  { id: 'ctf_ru_2015-11', kind: 'wiki-capture', group: 'experience', title: 'Захват флага / CTF (ru wiki)',
    url: wb('20151118043159', wiki('ru', 'Захват_флага')), pageLastEdited: '18:08, 8 июля 2015' },
  { id: 'cp_ru_2015-06', kind: 'wiki-capture', group: 'experience', title: 'Контроль точек / CP (ru wiki)',
    url: wb('20150620055203', wiki('ru', 'Контроль_точек')), pageLastEdited: '00:02, 14 февраля 2015' },
  { id: 'crystals_ru_2015-05', kind: 'wiki-capture', group: 'experience', title: 'Кристаллы / Crystals (ru wiki)',
    url: wb('20150506083601', wiki('ru', 'Кристаллы')), pageLastEdited: '20:42, 4 марта 2015' },
  { id: 'isida_ru_2015-11', kind: 'wiki-capture', group: 'experience', title: 'Изида / Isida (ru wiki; also the Isida row of BALANCE_2015.md)',
    url: wb('20151110054336', wiki('ru', 'Изида')), pageLastEdited: '16:36, 15 октября 2015' },
  { id: 'isida_guide_en_2015-02', kind: 'wiki-capture', group: 'experience', title: 'Isida guide (en wiki, player guide)',
    url: wb('20150219063936', wiki('en', 'Isida_guide')), pageLastEdited: '27 March 2014, at 00:28' },
  { id: 'passes_ru_2015-04', kind: 'wiki-capture', group: 'experience', title: 'Абонементы / Passes (ru wiki)',
    url: wb('20150417012457', wiki('ru', 'Абонементы')), pageLastEdited: '16:49, 19 марта 2015' },
  { id: 'premium_ru_2015-12', kind: 'wiki-capture', group: 'experience', title: 'Премиум аккаунт / Premium account (ru wiki)',
    url: wb('20151226102844', wiki('ru', 'Премиум_аккаунт')), pageLastEdited: '10:33, 17 декабря 2015' },
  // ru forum topics (page header + first post only)
  { id: 'forum_490774', kind: 'forum-post', group: 'experience', title: 'Улучшаем игру! (27 Nov 2014: shared kills in CTF/CP, fund split)',
    url: wb('20141129190208', topic(490774, true)), pageLastEdited: null },
  { id: 'forum_484472', kind: 'forum-post', group: 'experience', title: 'Ящики падают по-новому! (18 Nov 2014: update 292, crystal boxes removed 20 Nov)',
    url: wb('20160112123202', topic(484472, false)), pageLastEdited: null },
  { id: 'forum_509411', kind: 'forum-post', group: 'experience', title: 'Досрочное завершение битв (26 Dec 2014: early battle finish)',
    url: wb('20150106184939', topic(509411, true)), pageLastEdited: null },
  { id: 'forum_559015', kind: 'forum-post', group: 'experience', title: 'Обсуждаем повышение заработков младших званий (26 Feb 2015: faster funds at low ranks)',
    url: wb('20160112123221', topic(559015, false)), pageLastEdited: null },
  { id: 'forum_559055', kind: 'forum-post', group: 'experience', title: 'Обсуждаем новые абонементы на повышенный опыт (26 Feb 2015: 30/50/100 % XP passes)',
    url: wb('20160112123223', topic(559055, false)), pageLastEdited: null },
  { id: 'forum_562987', kind: 'forum-post', group: 'experience', title: 'Обсуждаем обновлённую систему автозавершения (2 Mar 2015: early finish reworked)',
    url: wb('20160112123220', topic(562987, false)), pageLastEdited: null },
  { id: 'forum_746236', kind: 'forum-post', group: 'experience', title: 'Премиум аккаунт уже в игре! (20 Oct 2015: Premium, +50 % XP)',
    url: wb('20160112124531', topic(746236, false)), pageLastEdited: null },
  // official posts (live site; the post body only)
  { id: 'post_update_331_2015-03', kind: 'official-post', group: 'experience', title: 'Update 331',
    url: 'https://tankionline.com/en/2015/03/update-331/', pageLastEdited: null },
  { id: 'post_premium_accounts_2015-10', kind: 'official-post', group: 'experience', title: 'Premium Accounts are in the game!',
    url: 'https://tankionline.com/en/2015/10/premium-accounts/', pageLastEdited: null },
  { id: 'post_premium_changes_2015-11', kind: 'official-post', group: 'experience', title: 'Changes to Premium Account and more',
    url: 'https://tankionline.com/en/2015/11/changes-to-premium-account-and-more/', pageLastEdited: null },
  { id: 'post_garage_cp_2015-12', kind: 'official-post', group: 'experience', title: 'Changes in garage and reworked CP',
    url: 'https://tankionline.com/en/2015/12/changes-in-garage-and-reworked-cp/', pageLastEdited: null },
  { id: 'post_legend_rank_2016-11', kind: 'official-post', group: 'experience', title: 'The Legend Rank is here!',
    url: 'https://tankionline.com/en/2016/11/the-legend-rank-is-coming/', pageLastEdited: null },
];

// Balance appendix (reference only): ru item pages, the 2015 capture closest to 2015-11-15 (Isida: isida_ru_2015-11 above).
// Titan has no capture between 2015-05-06 and the end of 2015, so its May capture is the closest one.
const BALANCE_PAGES = [
  // [id, ru page name, timestamp, CDX spells it with :80, footer date]
  ['bal_smoky_ru', 'Смоки', '20151113074051', true, '09:53, 12 ноября 2015'],
  ['bal_firebird_ru', 'Огнемёт', '20151109160156', true, '14:41, 12 октября 2015'],
  ['bal_twins_ru', 'Твинс', '20151102050812', true, '22:10, 20 сентября 2015'],
  ['bal_railgun_ru', 'Рельса', '20151109161428', true, '22:12, 20 сентября 2015'],
  ['bal_thunder_ru', 'Гром', '20151114110538', true, '09:57, 12 ноября 2015'],
  ['bal_freeze_ru', 'Фриз', '20151114105101', true, '09:45, 12 ноября 2015'],
  ['bal_vulcan_ru', 'Вулкан', '20151210200601', true, '09:54, 12 ноября 2015'],
  ['bal_shaft_ru', 'Шафт', '20151126092904', true, '10:01, 12 ноября 2015'],
  ['bal_hammer_ru', 'Молот', '20151225142933', true, '09:50, 12 ноября 2015'],
  ['bal_ricochet_ru', 'Рикошет', '20151118042231', true, '09:52, 12 ноября 2015'],
  ['bal_hunter_ru', 'Хантер', '20151021051246', true, '22:24, 20 сентября 2015'],
  ['bal_wasp_ru', 'Васп', '20151205123248', true, '09:24, 12 ноября 2015'],
  ['bal_titan_ru', 'Титан', '20150506080604', true, '14:05, 23 апреля 2015'],
  ['bal_hornet_ru', 'Хорнет', '20151113074015', true, '09:28, 12 ноября 2015'],
  ['bal_viking_ru', 'Викинг', '20151117044217', true, '09:32, 12 ноября 2015'],
  ['bal_dictator_ru', 'Диктатор', '20151205123619', true, '09:33, 12 ноября 2015'],
  ['bal_mammoth_ru', 'Мамонт', '20151106040534', false, '22:25, 20 сентября 2015'],
  ['bal_supplies_ru', 'Припасы', '20151113074011', true, '00:17, 16 сентября 2015'],
];
for (const [id, name, ts, port80, edited] of BALANCE_PAGES) {
  SOURCES.push({ id, kind: 'wiki-capture', group: 'balance', title: `${name} (ru wiki)`, url: wb(ts, wiki('ru', name, port80)),
    pageLastEdited: edited });
}

// ---- network --------------------------------------------------------------------------------------------------------
const sleep = ms => new Promise(r => setTimeout(r, ms));

/** The URL actually downloaded: Wayback captures in the "id_" form, everything else as listed. */
function fetchUrlOf(url) {
  const m = /^https:\/\/web\.archive\.org\/web\/(\d{14})\/(.*)$/.exec(url);
  return m ? `https://web.archive.org/web/${m[1]}id_/${m[2]}` : url;
}

function captureTimestampOf(url) {
  const m = /web\.archive\.org\/web\/(\d{14})/.exec(url || '');
  return m ? m[1] : null;
}

function getOnce(url, redirectsLeft) {
  return new Promise((resolve, reject) => {
    const lib = url.startsWith('https:') ? https : http;
    const req = lib.get(url, {
      headers: { 'User-Agent': USER_AGENT, 'Accept': 'text/html,*/*', 'Accept-Encoding': 'gzip, deflate' },
      timeout: 60000,
    }, res => {
      if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
        res.resume();
        if (redirectsLeft <= 0) return reject(new Error(`too many redirects at ${url}`));
        const next = new URL(res.headers.location, url).toString();
        return resolve(getOnce(next, redirectsLeft - 1));
      }
      const chunks = [];
      res.on('data', c => chunks.push(c));
      res.on('end', () => {
        let body = Buffer.concat(chunks);
        const enc = String(res.headers['content-encoding'] || '').toLowerCase();
        try {
          if (enc === 'gzip') body = zlib.gunzipSync(body);
          else if (enc === 'deflate') body = zlib.inflateSync(body);
        } catch (e) { return reject(new Error(`cannot decode ${enc} body: ${e.message}`)); }
        if (res.statusCode !== 200) return reject(new Error(`HTTP ${res.statusCode} at ${url}`));
        resolve({ finalUrl: url, contentType: String(res.headers['content-type'] || ''), body });
      });
      res.on('error', reject);
    });
    req.on('timeout', () => req.destroy(new Error(`timeout at ${url}`)));
    req.on('error', reject);
  });
}

async function get(url) {
  let lastErr;
  for (let attempt = 0; attempt <= RETRIES; attempt++) {
    if (attempt > 0) await sleep(DELAY_MS * 2 * attempt);
    try { return await getOnce(url, 10); } catch (e) { lastErr = e; }
  }
  throw lastErr;
}

/** Bytes -> string in the page's own charset (header first, then <meta>), UTF-8 when nothing says otherwise. */
function decode(buf, contentType) {
  let cs = (/charset=([\w-]+)/i.exec(contentType) || [])[1];
  if (!cs) {
    const head = buf.slice(0, 4096).toString('latin1');
    cs = (/<meta[^>]+charset=["']?([\w-]+)/i.exec(head) || [])[1];
  }
  cs = (cs || 'utf-8').toLowerCase();
  try { return new TextDecoder(cs).decode(buf); } catch (e) { return new TextDecoder('utf-8').decode(buf); }
}

// ---- HTML -> text ---------------------------------------------------------------------------------------------------
const ENTITIES = {
  nbsp: ' ', amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", laquo: '«', raquo: '»', mdash: '—', ndash: '–',
  hellip: '…', rsquo: '’', lsquo: '‘', ldquo: '“', rdquo: '”', bdquo: '„', bull: '•', middot: '·', times: '×',
  minus: '−', deg: '°', copy: '©', reg: '®', trade: '™', euro: '€', shy: '', thinsp: ' ', ensp: ' ', emsp: ' ',
  frac12: '½', frac14: '¼', frac34: '¾', plusmn: '±', sup2: '²', sup3: '³', larr: '←', rarr: '→', uarr: '↑', darr: '↓',
};
function decodeEntities(s) {
  return s
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&#(\d+);/g, (_, d) => String.fromCodePoint(Number(d)))
    .replace(/&([a-z][a-z0-9]*);/gi, (m, n) => (Object.prototype.hasOwnProperty.call(ENTITIES, n.toLowerCase())
      ? ENTITIES[n.toLowerCase()] : m));
}

const BLOCK = 'p|div|h[1-6]|ul|ol|dl|dt|dd|table|thead|tbody|tfoot|caption|blockquote|pre|section|article|header|footer|' +
  'nav|aside|form|fieldset|hr|center|figure|figcaption|main';

function htmlToText(html) {
  let s = html
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<script\b[\s\S]*?<\/script\s*>/gi, '')
    .replace(/<style\b[\s\S]*?<\/style\s*>/gi, '')
    .replace(/<noscript\b[\s\S]*?<\/noscript\s*>/gi, '')
    .replace(/\s+/g, ' ') // HTML whitespace is not significant; line breaks come from the elements below
    // An image keeps its alt text: some "tables" on the wiki are pictures (the Dec 2015 rank-up crystals table is one).
    .replace(/<img\b[^>]*?\balt\s*=\s*(["'])([^"']*)\1[^>]*>/gi, (_, q, alt) => (alt.trim() ? ` [image: ${alt.trim()}] ` : ' '))
    // Inside a table cell, block elements are only layout: keep the cell on its row.
    .replace(/<(td|th)\b[^>]*>([\s\S]*?)<\/\1\s*>/gi, (_, tag, inner) =>
      `<${tag}>${inner.replace(new RegExp(`<\\/?(?:${BLOCK}|li)\\b[^>]*>`, 'gi'), ' ').replace(/<br\s*\/?>/gi, ' / ')}</${tag}>`)
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/(td|th)\s*>/gi, ' | ')
    .replace(/<tr\b[^>]*>/gi, '\n')
    .replace(/<\/tr\s*>/gi, '')
    .replace(/<li\b[^>]*>/gi, '\n- ')
    .replace(/<\/li\s*>/gi, '\n')
    .replace(new RegExp(`<\\/?(?:${BLOCK})\\b[^>]*>`, 'gi'), '\n')
    .replace(/<[^>]+>/g, '');
  s = decodeEntities(s).replace(/\r/g, '');
  const lines = s.split('\n').map(l => l.replace(/[ \t  ]+/g, ' ').trim().replace(/(\s*\|\s*)+$/, '').trim());
  return lines.join('\n').replace(/\n{3,}/g, '\n\n').trim() + '\n';
}

/** The part of the page that carries the document, per kind. Falls back to <body> (and says so). */
function region(html, kind) {
  const cut = (startRe, endRe, from) => {
    const a = html.slice(from || 0).search(startRe);
    if (a < 0) return null;
    const start = (from || 0) + a;
    const rest = html.slice(start + 1);
    const b = endRe ? rest.search(endRe) : -1;
    return { text: html.slice(start, b < 0 ? html.length : start + 1 + b), end: b < 0 ? html.length : start + 1 + b };
  };
  if (kind === 'wiki-capture') {
    const body = cut(/<h1[^>]*id=["']firstHeading["']/i, /<div[^>]*id=["']footer["']/i);
    const lastmod = /<li[^>]*id=["']footer-info-lastmod["'][^>]*>([\s\S]*?)<\/li>/i.exec(html);
    if (body) return { html: body.text + (lastmod ? `<p>${lastmod[1]}</p>` : ''), fallback: false };
  } else if (kind === 'forum-post') {
    const title = /<title>([\s\S]*?)<\/title>/i.exec(html);
    const postRe = /<div[^>]*class=["'][^"']*\bpost_block\b/i;
    const head = cut(/<h1[^>]*class=["'][^"']*ipsType_pagetitle/i, postRe);
    const first = head ? cut(postRe, postRe, head.end) : cut(postRe, postRe);
    if (first) {
      const firstHtml = first.text.replace(/<div[^>]*id=["']topic_mod["'][\s\S]*$/i, '');
      return { html: `<p>${title ? title[1] : ''}</p>` + (head ? head.text : '') + '<hr>' + firstHtml, fallback: false };
    }
  } else if (kind === 'official-post') {
    const post = cut(/<section[^>]*class=["'][^"']*post-single/i, /<\/section>/i);
    if (post) {
      const h1 = post.text.search(/<h1[\s>]/i);
      return { html: h1 >= 0 ? post.text.slice(h1) : post.text, fallback: false };
    }
  }
  const body = /<body[^>]*>([\s\S]*)<\/body>/i.exec(html);
  return { html: body ? body[1] : html, fallback: true };
}

// ---- facts read off the text ----------------------------------------------------------------------------------------
function lastEditedOf(text, kind) {
  if (kind === 'wiki-capture') {
    const m = /This page was last modified on ([^\n]+?)\.?\s*$/m.exec(text)
      || /Последнее изменение этой страницы:\s*([^\n]+?)\.?\s*$/m.exec(text)
      || /Эта страница последний раз была отредактирована\s*([^\n]+?)\.?\s*$/m.exec(text);
    return m ? m[1].trim() : null;
  }
  if (kind === 'forum-post') {
    const m = /Сообщение отредактировал\s*([^\n]+?)\s*$/m.exec(text) || /This post has been edited by\s*([^\n]+?)\s*$/m.exec(text);
    return m ? m[1].trim() : null;
  }
  return null;
}

function publishedOf(text, kind, html) {
  if (kind === 'forum-post') {
    const m = /Опубликовано\s*([^\n]+?)\s*$/m.exec(text) || /Posted\s+(\d[^\n]+?)\s*$/m.exec(text);
    return m ? m[1].trim() : null;
  }
  if (kind === 'official-post') {
    const m = /<div class="date">\s*([^<]+?)\s*<\/div>/i.exec(html);
    return m ? m[1].trim() : null;
  }
  return null;
}

function headingOf(text) {
  const first = text.split('\n').find(l => l.trim() !== '');
  return first ? first.trim() : null;
}

const sha256 = buf => crypto.createHash('sha256').update(buf).digest('hex');

// ---- modes ----------------------------------------------------------------------------------------------------------
/** The file a source is written to, under raw/: <id>.txt for a page, <id>.<ext> for a picture. */
const fileOf = src => (src.kind === 'wiki-image' ? `${src.id}.${src.ext || 'bin'}` : `${src.id}.txt`);

function check() {
  if (!fs.existsSync(SOURCES_JSON)) { console.error(`missing ${SOURCES_JSON}`); process.exit(1); }
  const doc = JSON.parse(fs.readFileSync(SOURCES_JSON, 'utf8'));
  let bad = 0, ok = 0, skipped = 0;
  for (const s of doc.sources) {
    if (s.status !== 'ok') { skipped++; console.log(`skip     ${s.id} (status ${s.status})`); continue; }
    const file = path.join(RAW_DIR, s.file || `${s.id}.txt`);
    if (!fs.existsSync(file)) { bad++; console.log(`MISSING  ${s.id}`); continue; }
    const buf = fs.readFileSync(file);
    const h = sha256(buf);
    if (h !== s.sha256 || buf.length !== s.bytes) {
      bad++; console.log(`MISMATCH ${s.id}: ${h.slice(0, 12)} ${buf.length} B, sources.json says ${String(s.sha256).slice(0, 12)} ${s.bytes} B`);
    } else ok++;
  }
  const listed = new Set(doc.sources.map(s => s.file || `${s.id}.txt`));
  const extra = fs.existsSync(RAW_DIR) ? fs.readdirSync(RAW_DIR).filter(f => !listed.has(f)) : [];
  for (const f of extra) console.log(`UNLISTED ${f} (not in sources.json)`);
  console.log(`check: ${ok} ok, ${bad} bad, ${skipped} not fetched, ${extra.length} unlisted`);
  process.exit(bad || skipped || extra.length ? 1 : 0);
}

/** Downloads one source (or reads it from the HTML cache): { finalUrl, contentType, body: Buffer }. */
async function download(src, fetchUrl, cacheFile, politeDelay) {
  if (cacheFile && fs.existsSync(cacheFile)) {
    const c = JSON.parse(fs.readFileSync(cacheFile, 'utf8'));
    return { finalUrl: c.finalUrl, contentType: c.contentType || 'text/html; charset=utf-8',
      body: c.base64 !== undefined ? Buffer.from(c.base64, 'base64') : Buffer.from(c.html, 'utf8'), cached: true };
  }
  if (politeDelay) await sleep(DELAY_MS);
  const res = await get(fetchUrl);
  if (cacheFile) {
    fs.writeFileSync(cacheFile, JSON.stringify({ finalUrl: res.finalUrl, contentType: res.contentType,
      base64: res.body.toString('base64') }));
  }
  return res;
}

async function fetchAll(htmlCache) {
  fs.mkdirSync(RAW_DIR, { recursive: true });
  if (htmlCache) fs.mkdirSync(htmlCache, { recursive: true });
  const ids = new Set();
  for (const s of SOURCES) { if (ids.has(s.id)) throw new Error(`duplicate id ${s.id}`); ids.add(s.id); }

  const out = [];
  let requests = 0;
  for (const src of SOURCES) {
    const fetchUrl = fetchUrlOf(src.url);
    const cacheFile = htmlCache ? path.join(htmlCache, `${src.id}.json`) : null;
    const entry = {
      id: src.id, group: src.group, kind: src.kind, title: src.title, url: src.url, fetchedFrom: fetchUrl,
      captureTimestamp: captureTimestampOf(src.url), servedTimestamp: null, pageHeading: null, pageLastEdited: null,
      published: null, file: fileOf(src), sha256: null, bytes: null, status: 'failed', error: null, notes: [],
    };
    try {
      const res = await download(src, fetchUrl, cacheFile, requests > 0);
      if (!res.cached) requests++;
      entry.servedTimestamp = captureTimestampOf(res.finalUrl);
      if (entry.captureTimestamp && entry.servedTimestamp && entry.servedTimestamp !== entry.captureTimestamp) {
        entry.notes.push(`Wayback served capture ${entry.servedTimestamp} for the listed ${entry.captureTimestamp}`);
      }
      let buf;
      if (src.kind === 'wiki-image') {
        if (!/^image\//i.test(res.contentType)) throw new Error(`expected an image, got "${res.contentType}"`);
        buf = res.body;
        entry.contentType = res.contentType.split(';')[0].trim();
      } else {
        const html = decode(res.body, res.contentType);
        const reg = region(html, src.kind);
        if (reg.fallback) entry.notes.push('document region not found; whole <body> kept');
        const body = htmlToText(reg.html);
        entry.pageHeading = headingOf(body);
        entry.pageLastEdited = lastEditedOf(body, src.kind);
        entry.published = publishedOf(body, src.kind, reg.html);
        const header = [
          `# id: ${src.id}`,
          `# title: ${src.title}`,
          `# kind: ${src.kind}`,
          `# url: ${src.url}`,
          `# fetched from: ${fetchUrl}`,
          entry.captureTimestamp ? `# capture: ${entry.captureTimestamp}` : '# capture: live page (no archive capture)',
          src.kind === 'forum-post' ? '# extract: page header + first post only (replies dropped)' : null,
          src.kind === 'official-post' ? '# extract: the post only (site navigation and news strip dropped)' : null,
          '',
        ].filter(x => x !== null).join('\n');
        buf = Buffer.from(header + '\n' + body, 'utf8');
      }
      if (src.pageLastEdited && entry.pageLastEdited !== src.pageLastEdited) {
        entry.notes.push(`footer date "${entry.pageLastEdited}" differs from the listed "${src.pageLastEdited}"`);
      }
      fs.writeFileSync(path.join(RAW_DIR, entry.file), buf);
      entry.sha256 = sha256(buf);
      entry.bytes = buf.length;
      entry.status = 'ok';
      console.log(`ok     ${src.id.padEnd(32)} ${String(buf.length).padStart(7)} B  edited: ${entry.pageLastEdited || '-'}` +
        (entry.notes.length ? `  NOTE: ${entry.notes.join('; ')}` : ''));
    } catch (e) {
      entry.error = e.message;
      console.log(`FAILED ${src.id.padEnd(32)} ${e.message}`);
    }
    if (!entry.notes.length) delete entry.notes;
    if (!entry.error) delete entry.error;
    out.push(entry);
  }
  const doc = {
    about: 'Tanki Online 2015 experience system: evidence pack. Written by server/tools/experience_2015/fetch_sources.js; ' +
      'raw/<file> is the readable text of each page (or the picture itself for kind wiki-image); sha256/bytes are of that file.',
    sources: out,
  };
  fs.writeFileSync(SOURCES_JSON, JSON.stringify(doc, null, 2) + '\n');
  const failed = out.filter(s => s.status !== 'ok');
  console.log(`\n${out.length - failed.length} ok, ${failed.length} failed -> ${path.relative(ROOT, SOURCES_JSON)}`);
  process.exit(failed.length ? 1 : 0);
}

if (require.main === module) {
  const args = process.argv.slice(2);
  if (args.includes('--check')) check();
  else {
    const i = args.indexOf('--html-cache');
    fetchAll(i >= 0 ? path.resolve(args[i + 1]) : null).catch(e => { console.error(e); process.exit(1); });
  }
}

module.exports = { SOURCES, htmlToText, region, decodeEntities };
