// build_balance_2018.js -- reconstructs Tanki Online's turret and hull numbers of 2018-10-15 (the day before Patch 529) from the
// archived wiki pages and the dated change list, and writes the canonical profile and its evidence matrix.
//
//   node build_balance_2018.js            writes balance_2018_pre_oct16.json, evidence_matrix.json, BUILD_REPORT.md
//   node build_balance_2018.js --check    builds in memory and exits 1 when the written files differ
//
// Inputs: sources_2018.js (snapshots), rules_2018.js (the hand-authored change-list overrides). Nothing is fetched here.
// See docs/BALANCE_2018.md for the method and its limits.
'use strict';
const fs = require('fs');
const path = require('path');
const L = require('./lib_wiki');
const S = require('./sources_2018');
const R = require('./rules_2018');

const HERE = __dirname;
const CHECK = process.argv.includes('--check');
const LEVELS = ['M0', 'M1', 'M2', 'M3', 'M3+'];
const CUTOFF = '2018-10-15';

const norm = (label) => label.toLowerCase().replace(/²/g, '2').replace(/[^a-z0-9]+/g, ' ').trim();
const slug = (label) => label.toLowerCase().replace(/²/g, '2').replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '');
const unitOf = (label) => { const m = /\(([^()]*)\)\s*$/.exec(label); return m ? m[1] : ''; };
const round = (x, p = 4) => Math.round(x * 10 ** p) / 10 ** p;
const near = (a, b) => a !== null && b !== null && Math.abs(a - b) <= Math.max(0.011, Math.abs(b) * 0.0006);
// A micro-upgrade cell is rounded to two decimals, and to a whole number for the impact-like columns ("192" for 192.35).
const nearRaw = (raw, b, label) => {
  const whole = /impact force|penetrating|explosion/i.test(label || '');
  return Math.abs(Number(raw) - b) <= (whole ? 0.5 : 0.0051) + 1e-9;
};

// Register the pages fetched for this work (fetched.json says which snapshot the archive returned).
const fetched = JSON.parse(fs.readFileSync(path.join(S.NEW_RAW, 'fetched.json'), 'utf8'));
const addFetched = (id, role, kind, fetchedId, note) => {
  const f = fetched[fetchedId];
  if (!f) throw new Error('not fetched: ' + fetchedId);
  S.add(id, role, kind, path.join(S.NEW_RAW, fetchedId + '.html'), S.wb(f.timestamp, f.url), f.timestamp, note);
};
addFetched('page_twins_ru_before', 'before', 'item-page', 'turret_twins_ru_near201808', 'Russian wiki Twins page, 2018-08-26');
for (const h of R.HULLS) addFetched(`page_${h}_2017`, 'before', 'item-page', `hull_${h}_en_near201707`, 'English wiki hull page, 2017');
for (const id of R.TURRETS) {
  const f = fetched[`turret_${id}_en_near201707`];
  if (f && /^2017/.test(f.timestamp)) addFetched(`page_${id}_2017`, 'before', 'item-page', `turret_${id}_en_near201707`, 'English wiki turret page, 2017');
}
const HULL_AFTER = {};
for (const h of R.HULLS) {
  const f = fetched[`hull_${h}_en_near201907`];
  if (f && /^2019/.test(f.timestamp)) {
    addFetched(`page_${h}_after`, 'after', 'item-page', `hull_${h}_en_near201907`, `English wiki hull page, ${f.timestamp.slice(0, 6)}`);
    HULL_AFTER[h] = `page_${h}_after`;
  }
}
// Viking's page of 2019-07-23 was saved by the earlier research pass as well; the fetched copy above is the same snapshot.
const MU_AFTER = {};
for (const [id, fid] of [['twins', 'mu_twins_en_near201907'], ['smoky', 'mu_smoky_en_near201907'], ['thunder', 'mu_thunder_en_near201907'],
  ['isida', 'mu_isida_en_near201907'], ['hammer', 'mu_hammer_en_near201907'], ['vulcan', 'mu_vulcan_en_near201907'],
  ['shaft', 'mu_shaft_en_near201907'], ['wasp', 'mu_wasp_en_near201907'], ['hunter', 'mu_hunter_en_near201907'],
  ['mammoth', 'mu_mammoth_en_near201907']]) {
  const f = fetched[fid];
  if (f && /^(2019)/.test(f.timestamp)) { addFetched(`mu_${id}_after`, 'after', 'mu-page', fid, `English wiki micro-upgrades page, ${f.timestamp.slice(0, 6)}`); MU_AFTER[id] = `mu_${id}_after`; }
}

// ---- parsing helpers -------------------------------------------------------------------------------------------------------
const cache = {};
const read = (id) => { const s = S.sources[id]; if (!s) throw new Error('unknown source ' + id); return L.readHtml(s.file); };
function page(id, opts) { return cache[id] || (cache[id] = L.itemPage(read(id), opts)); }
function mu(id) { return cache['mu:' + id] || (cache['mu:' + id] = L.microUpgradePage(read(id))); }

/** The value of every parameter of a micro-upgrade page at the start of M0..M3 and at the end of M3 (strings). */
function muLevels(id) {
  const mods = mu(id);
  const out = {};
  mods[0].parameters.forEach((p, i) => {
    out[p] = [0, 1, 2, 3].map(m => mods[m].steps[0].raw[i]);
    out[p].push(mods[3].steps[mods[3].steps.length - 1].raw[i]);
  });
  return out;
}

const evidence = [];   // flat records of the schema
const flags = [];      // human-readable list of what is only derived or unexplained
const urlsOf = (ids) => [...new Set(ids.map(i => (S.sources[i] || {}).url).filter(Boolean))];

function record(item, level, parameter, value, unit, status, srcIds, effective, note) {
  evidence.push({
    item, modification: LEVELS[level], parameter, value: value === undefined ? null : value, unit, evidence_status: status,
    source_urls: urlsOf(srcIds), effective_date: effective || null, derivation_or_gap: note,
  });
}

// ---- turrets -----------------------------------------------------------------------------------------------------------------
const profile = {
  schema: 'arena.balance.profile/1',
  profile: 'tanki-online-before-patch-529',
  cutoff: CUTOFF,
  levels: LEVELS,
  note: 'Values as of 2018-10-15, the day before Patch 529 (2018-10-16). Standard equipment: no alterations, drones, supplies, protection modules or overdrive. null = no source gives it (status unresolved).',
  turrets: {},
  hulls: {},
};

function buildTurret(id) {
  const pageId = `page_${id}`;
  const after = page(pageId);
  const before = id === 'twins' ? page('page_twins_ru_before', { decimalComma: true }) : null;
  const beforeByLabel = {};
  if (before) {
    for (const r of before.rows) { const en = R.TWINS_RU_LABELS[r.label]; if (en) beforeByLabel[en] = r; }
  }
  const before17Id = `page_${id}_2017`;
  const before17 = {};
  if (S.sources[before17Id]) for (const r of page(before17Id).rows) before17[norm(r.label)] = r;
  const muId = `mu_${id}_before`;
  const muVals = S.sources[muId] ? muLevels(muId) : null;
  const muMap = R.MU_MAP[id] || {};
  const muByLabel = {};   // page label -> { col, cols, vals[5] strings }
  for (const [muLabel, labels] of Object.entries(muMap)) {
    if (!muVals || !muVals[muLabel]) continue;
    labels.forEach((l, i) => { muByLabel[l] = { muLabel, i, n: labels.length, raw: muVals[muLabel] }; });
  }
  const out = { name: id, source_page: S.sources[pageId].url, parameters: {} };
  const overridesFor = R.OVERRIDES.filter(o => o.item === id);
  const usedOverrides = new Set();

  const rows = after.rows.filter(r => !/^(price|modification price|price of modification)/i.test(r.label));
  const labels = rows.map(r => r.label);
  // synthetic rows an override adds (a quantity the page has no row for)
  for (const o of overridesFor) if (!labels.includes(o.label)) rows.push({ label: o.label, section: 'non-upgradable', raw: [], values: [null, null, null, null, null], synthetic: true });
  // rows only the pre-cutoff page has
  for (const [en, r] of Object.entries(beforeByLabel)) if (!labels.includes(en) && !rows.some(x => x.label === en)) rows.push({ label: en, section: r.section, raw: [], values: [null, null, null, null, null], onlyBefore: true });

  for (const row of rows) {
    const key = slug(row.label);
    const override = overridesFor.find(o => o.label === row.label);
    const bRow = beforeByLabel[row.label];
    const published = R.PUBLISHED.find(p => p.item === id && p.label === row.label);
    const mCol = muByLabel[row.label];
    const unit = (override && override.unit) || unitOf(row.label);
    const param = { label: row.label, unit, section: row.section, values: [], status: [], source_ids: [] };
    for (let l = 0; l < 5; l++) {
      let value = row.values[l] === undefined ? null : row.values[l];
      let status; let srcs = []; let note; let eff = null;
      if (override) {
        usedOverrides.add(override.id);
        value = override.values[l];
        status = override.status;
        srcs = [...override.sources, pageId];
        eff = null;
        note = `${override.quote} [${override.id}; ${override.section}] ${override.note}`;
        if (override.effective) note += ` Value held until ${override.effective}.`;
      } else if (published && published.values[l] !== null && value !== null && Math.abs(published.values[l] - value) <= published.tol) {
        status = 'verified';
        srcs = [...published.sources, pageId];
        eff = published.effective;
        note = `${published.quote} [${published.section}] The page of ${S.sources[pageId].snapshot.slice(0, 8)} carries the unrounded value ${value}; no later change is listed.`;
      } else if (bRow) {
        value = bRow.values[l];
        status = value === null ? 'unresolved' : 'verified';
        srcs = ['page_twins_ru_before', 'S9'];
        note = 'Read from the Russian wiki page of 2018-08-26 (after the August balance, before Update 529); the change list names no Twins change between 2018-08-26 and 2018-10-15.';
        const afterVal = row.values[l];
        if (afterVal !== null && afterVal !== undefined && !near(afterVal, value)) note += ` The July 2019 English page shows ${afterVal} (a later change or a rounding of the page).`;
        eff = '2018-08-26';
      } else if (row.onlyBefore) {
        status = 'unresolved'; note = 'Only the pre-cutoff page has this row.';
      } else if (value === null) {
        status = 'unresolved';
        srcs = [pageId];
        note = `The page cell is not a number (${JSON.stringify(row.raw[l])}).`;
      } else {
        srcs = [pageId];
        const why = R.EXPLAINED[`${id}/${row.label}`];
        // Snapshots before the cutoff that show this row: the micro-upgrade table and the item page of July 2017.
        const refs = [];
        if (mCol) {
          const muStr = String(mCol.raw[l]).split(/\s*-\s*/);
          const raw = muStr[mCol.n === 2 ? mCol.i : 0];
          refs.push({ src: muId, snap: S.sources[muId].snapshot, num: Number(raw), same: nearRaw(raw, value, row.label) });
        }
        const b17 = before17[norm(row.label)];
        if (b17 && b17.values[l] !== null && b17.values[l] !== undefined) {
          refs.push({ src: before17Id, snap: S.sources[before17Id].snapshot, num: b17.values[l], same: near(b17.values[l], value) });
        }
        for (const r of refs) srcs.push(r.src);
        const differing = refs.filter(r => !r.same);
        const date = (s) => s.slice(0, 8);
        if (refs.length && !differing.length) {
          status = 'verified';
          note = `Equal on ${refs.map(r => 'the snapshot of ' + date(r.snap)).join(' and ')} (before the cutoff) and on the page of ${date(S.sources[pageId].snapshot)} (after it); no change to it is listed in between.`;
        } else if (differing.length) {
          const earlier = differing.map(r => `${r.num} on ${date(r.snap)}`).join(', ');
          if (why) {
            status = 'derived';
            note = `Earlier snapshots show ${earlier}; the page after the cutoff shows ${value}. The difference is a change before the cutoff: ${why}. No later change is listed, so ${value} held on ${CUTOFF}.`;
            srcs.push('S9');
          } else {
            status = 'derived';
            note = `Earlier snapshots show ${earlier}; the page after the cutoff shows ${value}. No listed change accounts for the difference. None is listed between the cutoff and ${date(S.sources[pageId].snapshot)} either, and that window's list names every base-stat change of the turrets, so ${value} is taken to have held on ${CUTOFF}; the date of the change itself is not known (unattributed change).`;
            flags.push(`${id} / ${row.label} / ${LEVELS[l]}: ${earlier} -> ${value} (${date(S.sources[pageId].snapshot)}), no listed change`);
          }
        } else {
          status = 'derived';
          note = `Only the page of ${date(S.sources[pageId].snapshot)} has this row; no change to it is listed between ${CUTOFF} and that date${why ? '. Earlier change: ' + why : ''}.`;
        }
      }
      {
        const fix = (R.CELL_FIXES || []).find(f => f.item === id && f.label === row.label && f.level === l);
        if (fix) { value = fix.value; status = fix.status; srcs = [...fix.sources, pageId]; note = fix.note; }
        const absent = R.ABSENT_BEFORE && R.ABSENT_BEFORE[id];
        if (absent && absent.labels.includes(row.label) && !override) {
          value = null; status = 'verified'; srcs = ['page_twins_ru_before', 'S9']; note = absent.note; eff = null;
        }
      }
      if (value !== null && Number.isFinite(value)) value = round(value, 6);
      param.values.push(value);
      param.status.push(status);
      record(id, l, row.label, value, unit, status, srcs, eff, note);
      for (const s of srcs) if (!param.source_ids.includes(s)) param.source_ids.push(s);
    }
    out.parameters[key] = param;
  }
  for (const o of overridesFor) if (!usedOverrides.has(o.id)) throw new Error('override unused: ' + o.id);
  profile.turrets[id] = out;
}

// ---- hulls -------------------------------------------------------------------------------------------------------------------
const HULL_MU_LABELS = { Protection: 'protection_hp', 'Maximum speed': 'top_speed_m_s', 'Turning speed': 'turning_speed_deg_s', Weight: 'weight_kg', Power: 'power' };

function buildHull(id) {
  const beforeId = `page_${id}_2017`;
  const before = page(beforeId);
  const afterId = HULL_AFTER[id];
  const after = afterId ? page(afterId) : null;
  const muId = `mu_${id}_before`;
  const muVals = muLevels(muId);
  const muByKey = {};
  for (const [muLabel, key] of Object.entries(HULL_MU_LABELS)) if (muVals[muLabel]) muByKey[key] = muVals[muLabel];
  const afterByKey = {};
  if (after) for (const r of after.rows) { const k = R.hullKey(r.label); if (k) afterByKey[k] = r; }
  const out = { name: id, source_page: S.sources[beforeId].url, parameters: {} };
  for (const r of before.rows) {
    const key = R.hullKey(r.label);
    if (!key) continue;
    const unit = R.HULL_UNITS[key];
    const param = { label: r.label, unit, section: 'upgradable', values: [], status: [], source_ids: [] };
    const date = (s) => s.slice(0, 8);
    const muAfterVals = MU_AFTER[id] ? muLevels(MU_AFTER[id]) : null;
    const muAfterLabel = Object.entries(HULL_MU_LABELS).find(([, k]) => k === key);
    for (let l = 0; l < 5; l++) {
      let value = r.values[l];
      const srcs = [beforeId];
      let status; let note;
      // every snapshot that shows this cell, the item page of 2017 first
      const cells = [{ what: `the hull page of ${date(S.sources[beforeId].snapshot)}`, v: value }];
      if (muByKey[key]) { srcs.push(muId); cells.push({ what: `the micro-upgrade table of ${date(S.sources[muId].snapshot)}`, v: Number(String(muByKey[key][l]).split(/\s*-\s*/)[0]) }); }
      if (afterByKey[key] && afterByKey[key].values[l] !== null) { srcs.push(afterId); cells.push({ what: `the hull page of ${date(S.sources[afterId].snapshot)}`, v: afterByKey[key].values[l] }); }
      if (muAfterVals && muAfterLabel && muAfterVals[muAfterLabel[0]]) {
        srcs.push(MU_AFTER[id]);
        cells.push({ what: `the micro-upgrade table of ${date(S.sources[MU_AFTER[id]].snapshot)}`, v: Number(String(muAfterVals[muAfterLabel[0]][l]).split(/\s*-\s*/)[0]) });
      }
      const rule = (R.HULL_RULES || []).find(x => x.item === id && x.key === key && x.level === l);
      const groups = [];
      for (const c of cells) {
        if (c.v === null || Number.isNaN(c.v)) continue;
        const g = groups.find(x => near(x.v, c.v));
        if (g) g.members.push(c); else groups.push({ v: c.v, members: [c] });
      }
      groups.sort((a, b) => b.members.length - a.members.length);
      if (rule) {
        value = rule.value; status = rule.status; note = rule.note;
        for (const s of rule.sources) if (!srcs.includes(s)) srcs.push(s);
        flags.push(`${id} / ${r.label} / ${LEVELS[l]}: ${note}`);
      } else if (!groups.length) {
        status = 'unresolved'; value = null; note = `No snapshot gives a number for this cell (${JSON.stringify(r.raw[l])}).`;
      } else if (groups.length === 1) {
        value = groups[0].v;
        if (cells.length > 1) {
          status = 'verified';
          note = `${cells.map(c => c.what).join(', ')} agree; no hull change is listed between 2017 and the cutoff.`;
        } else {
          status = 'derived';
          note = `Only the page of ${date(S.sources[beforeId].snapshot)} has this cell; no hull change is listed between it and ${CUTOFF}.`;
        }
      } else if (groups[0].members.length > groups[1].members.length) {
        value = groups[0].v; status = 'verified';
        note = `${groups[0].members.map(c => c.what).join(' and ')} say ${value}; ${groups.slice(1).flatMap(g => g.members).map(c => `${c.what} says ${c.v}`).join('; ')}: the odd cell is a typo of its page. No hull change is listed that would explain it.`;
        flags.push(`${id} / ${r.label} / ${LEVELS[l]}: ${note}`);
      } else {
        status = 'unresolved'; value = null;
        note = `Snapshots disagree and none outnumbers the other: ${groups.map(g => `${g.v} (${g.members.map(c => c.what).join(', ')})`).join(' against ')}. No listed change explains it.`;
        flags.push(`${id} / ${r.label} / ${LEVELS[l]}: ${note}`);
      }
      param.values.push(value);
      param.status.push(status);
      record(id, l, r.label, value, unit, status, srcs, null, note);
      for (const s of srcs) if (!param.source_ids.includes(s)) param.source_ids.push(s);
    }
    // a hull with an unresolved value must not publish the page's number
    if (param.status.includes('unresolved')) param.values = param.values.map((v, i) => (param.status[i] === 'unresolved' ? null : v));
    out.parameters[key] = param;
  }
  profile.hulls[id] = out;
}

// ---- micro-upgrades (steps, cost line, time) ----------------------------------------------------------------------------------
function microUpgrades() {
  const out = { steps: { M0: 20, M1: 10, M2: 10, M3: 20 }, exceptions: {}, perItem: {} };
  const items = [...Object.keys(MU_AFTER)];
  for (const id of items) {
    const mods = mu(MU_AFTER[id]);
    const kind = R.HULLS.includes(id) ? 'hull' : 'turret';
    const m0 = mods[0].steps;
    const cost = mods.map(m => m.steps.slice(0, -1).map(s => s.cost));
    const total = cost.map(c => c.reduce((a, b) => a + b, 0));
    const delayRatio = (() => {
      // minutes per crystal of the first stepping row of M0 and of M1
      const mins = (txt) => { let t = 0; for (const [, n, u] of String(txt).matchAll(/(\d+)\s*([dhm])/g)) t += Number(n) * { d: 1440, h: 60, m: 1 }[u]; return t; };
      return [0, 1].map(m => { const s = mods[m].steps[1]; return s ? round(mins(s.delay) / s.cost, 3) : null; });
    })();
    out.perItem[id] = {
      kind, steps: mods.map(m => m.steps.length - 1), firstStepCost: cost.map(c => c[0]), lastStepCost: cost.map(c => c[c.length - 1]),
      totalCost: total, minutesPerCrystal: { M0: delayRatio[0], M1: delayRatio[1] }, snapshot: S.sources[MU_AFTER[id]].snapshot,
    };
  }
  return out;
}

for (const t of R.TURRETS) buildTurret(t);
for (const h of R.HULLS) buildHull(h);
profile.microUpgrades = microUpgrades();
profile.sources = Object.fromEntries(Object.values(S.sources).map(s => [s.id, { role: s.role, kind: s.kind, url: s.url, snapshot: s.snapshot, note: s.note }]));

// ---- output ------------------------------------------------------------------------------------------------------------------
const counts = {};
for (const e of evidence) counts[e.evidence_status] = (counts[e.evidence_status] || 0) + 1;
profile.counts = counts;

const files = {
  'balance_2018_pre_oct16.json': JSON.stringify(profile, null, 1) + '\n',
  'evidence_matrix.json': JSON.stringify(evidence, null, 1) + '\n',
};
const byItem = {};
for (const e of evidence) { const c = (byItem[e.item] ||= {}); c[e.evidence_status] = (c[e.evidence_status] || 0) + 1; }
let report = '# Build report: balance 2018-10-15\n\nGenerated by `build_balance_2018.js`. Statuses count (item x modification x parameter):\n\n';
report += '| item | verified | derived | calibrated | unresolved |\n|---|---|---|---|---|\n';
for (const [item, c] of Object.entries(byItem)) report += `| ${item} | ${c.verified || 0} | ${c.derived || 0} | ${c.calibrated || 0} | ${c.unresolved || 0} |\n`;
report += `| **total** | ${counts.verified || 0} | ${counts.derived || 0} | ${counts.calibrated || 0} | ${counts.unresolved || 0} |\n`;
report += '\n## Differences no listed change explains\n\n' + (flags.length ? flags.map(f => '- ' + f).join('\n') : '(none)') + '\n';
files['BUILD_REPORT.md'] = report;

if (CHECK) {
  let bad = 0;
  for (const [name, text] of Object.entries(files)) {
    const f = path.join(HERE, name);
    if (!fs.existsSync(f) || fs.readFileSync(f, 'utf8') !== text) { console.error('differs: ' + name); bad++; }
  }
  process.exit(bad ? 1 : 0);
} else {
  for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(HERE, name), text);
  console.log(JSON.stringify(counts), 'records:', evidence.length, 'unexplained:', flags.length);
}
