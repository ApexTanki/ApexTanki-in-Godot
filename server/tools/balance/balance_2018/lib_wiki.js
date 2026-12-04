// lib_wiki.js -- reads the archived tankiwiki pages the pre-October-16-2018 balance is reconstructed from.
//
// Three page kinds, all English or Russian MediaWiki HTML saved from the Wayback Machine ("id_" form: the page as it was
// served, without the archive's toolbar):
//   * an item page (en.tankiwiki.com/<Turret|Hull>): one characteristics table, columns M0, M1, M2, M3, M3+;
//   * a micro-upgrades page (en.tankiwiki.com/Micro-upgrades_<Item>): one table per modification, one row per step;
//   * the Updates page: the dated change list, "old -> new" per modification.
//
// Nothing here knows a balance value; it only turns HTML into rows. The numbers are interpreted by build_balance_2018.js.
'use strict';
const fs = require('fs');

function cellText(html) {
  return html
    .replace(/<script[\s\S]*?<\/script>/gi, '')
    .replace(/<br\s*\/?>/gi, ' ')
    .replace(/<img[^>]*alt="([^"]*)"[^>]*>/gi, ' [$1] ')
    .replace(/<[^>]+>/g, '')
    .replace(/&nbsp;|&#160;/g, ' ')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(Number(n)))
    .replace(/\s+/g, ' ')
    .trim();
}

/** Every <table> of an HTML string as an array of rows of cell texts. */
function tables(html) {
  const out = [];
  const tableRe = /<table[\s\S]*?<\/table>/gi;
  let t;
  while ((t = tableRe.exec(html))) {
    const rows = [];
    const rowRe = /<tr[\s\S]*?<\/tr>/gi;
    let r;
    while ((r = rowRe.exec(t[0]))) {
      const cells = [];
      const cellRe = /<(td|th)[^>]*>([\s\S]*?)<\/\1>/gi;
      let c;
      while ((c = cellRe.exec(r[0]))) cells.push(cellText(c[2]));
      if (cells.some(x => x !== '')) rows.push(cells);
    }
    out.push(rows);
  }
  return out;
}

/** A wiki number: "1 500", "1,500", "302.94", "18/32" (a typo the page carries), "−12", "=0.5s". null when there is none. */
function number(text, opts) {
  if (text === undefined || text === null) return null;
  let s = String(text).replace(/\[[^\]]*\]/g, '').replace(/−/g, '-').replace(/\s+/g, '');
  // Russian pages write a decimal comma ("128,24") and separate thousands with a space; English pages write "1 500" or "1,500".
  s = opts && opts.decimalComma ? s.replace(',', '.') : s.replace(/,(?=\d{3}\b)/g, '');
  if (/^\d+\/\d+$/.test(s)) return null; // "18/32": not a number, the page has a typo
  const m = /^-?\d+(?:\.\d+)?/.exec(s);
  return m ? Number(m[0]) : null;
}

/** The label of a row without the icon alt text the wiki puts in front of it. */
function cleanLabel(text) {
  return text.replace(/\[[^\]]*\]/g, '').replace(/\s+/g, ' ').trim();
}

/**
 * An item page: the characteristics table (the first one whose first row names M0 and M3+).
 * Returns { rows: [{ label, section, raw: [5 strings], values: [5 numbers|null] }], price: [...], availableFrom: [...] }.
 */
function itemPage(html, opts) {
  const found = tables(html).find(rows => rows.length > 4 && rows[0].some(c => /М3\+|M3\+/.test(c)));
  if (!found) throw new Error('no characteristics table (M0..M3+) on the page');
  const out = { rows: [], price: null, availableFrom: null };
  let section = 'upgradable';
  for (const cells of found.slice(1)) {
    const label = cleanLabel(cells[0] || '');
    if (cells.length === 1) {
      if (/^non-?upgradable|^неулучшаемые/i.test(label)) section = 'non-upgradable';
      else if (/^upgradable|^улучшаемые/i.test(label)) section = 'upgradable';
      continue;
    }
    const raw = cells.slice(1, 6);
    if (/^(available from|доступен)/i.test(label)) { out.availableFrom = raw.map(cleanLabel); continue; }
    if (/price/i.test(label) && !/damage/i.test(label)) { out.price = raw.map(x => number(x, opts)); continue; }
    if (raw.length < 5) continue;
    out.rows.push({ label, section, raw, values: raw.map(x => number(x, opts)) });
  }
  return out;
}

/**
 * A micro-upgrades page: per modification a table with a header ("Step", parameter..., "Step cost", "Delay time", "Speed up cost")
 * and one row per step. Returns [{ mod, parameters: [names], steps: [{ step, values: [..], cost, delay, speedUp }] }].
 */
function microUpgradePage(html) {
  const mods = [];
  for (const rows of tables(html)) {
    const header = rows[0] || [];
    if (!/^step$/i.test(header[0] || '') || !header.some(h => /step cost/i.test(h))) continue;
    const costAt = header.findIndex(h => /step cost/i.test(h));
    const parameters = header.slice(1, costAt).map(cleanLabel);
    const steps = [];
    for (const cells of rows.slice(1)) {
      if (!/^\d+$/.test(cells[0] || '')) continue;
      steps.push({
        step: Number(cells[0]),
        values: cells.slice(1, costAt).map(number),
        raw: cells.slice(1, costAt),
        cost: number(cells[costAt]),
        delay: cells[costAt + 1] || null,
        speedUp: number(cells[costAt + 2]),
      });
    }
    mods.push({ mod: mods.length, parameters, steps });
  }
  return mods;
}

function readHtml(file) { return fs.readFileSync(file, 'utf8'); }

module.exports = { tables, number, cleanLabel, itemPage, microUpgradePage, readHtml, cellText };
