#!/usr/bin/env node
// Writes server/tools/progression/m4_progression.json: the M0..M4 rank ladder, the M4 price and (for the 16 RSC items)
// the full M4 row of every turret and hull (owner decisions 2026-10-25, the M4 progression notes).
//
//   node server/tools/progression/derive_m4.js            (writes the overlay)
//   node server/tools/progression/derive_m4.js --check    (exits 1 when the overlay on disk differs)
//
// Inputs, never modified:
//   server/tools/rsc/rsc_items.json                           the RSC M0..M3 rows (extract_rsc.js)
//   server/tools/balance/balance_2018/balance_2018_pre_oct16.json   the wiki's M0, M1, M2, M3 and fully upgraded M3 ("M3+")
//   server/tools/striker/striker_profile.json                 the striker's garage ladder
//
// Rank ladder. Every RSC item has a tier t = the ladder number of its M1 rank (8..14); RSC gates M2 at t+7 and M3 at t+15.
// The new ladder keeps M0 and M1 and gates M2 at t+6, M3 at t+12, M4 at t+17, so M4 lands on ranks 25..31 and every item
// keeps its place against the others. Hammer, vulcan and the striker are not RSC items: their old M3 (marshal, 27) is
// tier 12's, so M3 = 24 and M4 = 29, and M1/M2 take min(old, rule) so no gate gets later.
//
// M4 stats. Per item and per stat, M4 = M3 x (M3+ / M3) of the same item's 2018 wiki parameter, so each item grows by its
// own documented last step instead of a flat percentage. Two guards keep the RSC curve's shape: a stat that is constant
// over M0..M3 stays constant, and a step is never larger than the largest step the item already takes between two of its
// modifications, nor in the opposite direction to its M0..M3 trend. Display values (garage table, display properties)
// follow the combat value they show by the same applied ratio. Hammer, vulcan and the striker take the M3+ column itself,
// which their M0..M3 already equal (GarageCatalog.cs, striker_profile.json).
//
// M4 price. Reaching M3+ cost a flat 455 900 (turrets) / 388 300 (hulls) in the 2017-2018 micro-upgrade economy
// (client/docs/GARAGE_2017_2019_SPEC.md §2.2). M4 price = round100(M3 price x 455 900 / mean turret M3 price) for turrets,
// x 388 300 / mean hull M3 price for hulls. M0..M3 prices are unchanged.
'use strict';
const fs = require('fs');
const path = require('path');

const HERE = __dirname;
const TOOLS = path.resolve(HERE, '..');
const OUT = path.join(HERE, 'm4_progression.json');
const rsc = JSON.parse(fs.readFileSync(path.join(TOOLS, 'rsc', 'rsc_items.json'), 'utf8'));
const wiki = JSON.parse(fs.readFileSync(path.join(TOOLS, 'balance', 'balance_2018', 'balance_2018_pre_oct16.json'), 'utf8'));
const striker = JSON.parse(fs.readFileSync(path.join(TOOLS, 'striker', 'striker_profile.json'), 'utf8'));

// docs/RANKS.md §1 = Progression.RankIds (ModificationProgressionTests checks they agree).
const RANKS = ['recruit', 'private', 'gefreiter', 'corporal', 'master_corporal', 'sergeant', 'staff_sergeant',
  'master_sergeant', 'first_sergeant', 'sergeant_major', 'warrant_officer_1', 'warrant_officer_2', 'warrant_officer_3',
  'warrant_officer_4', 'warrant_officer_5', 'third_lieutenant', 'second_lieutenant', 'first_lieutenant', 'captain', 'major',
  'lieutenant_colonel', 'colonel', 'brigadier', 'major_general', 'lieutenant_general', 'general', 'marshal',
  'field_marshal', 'commander', 'generalissimo', 'legend'];
const rankNo = (id) => {
  const i = RANKS.indexOf(id);
  if (i < 0) throw new Error('unknown rank ' + id);
  return i + 1;
};
const rankId = (n) => {
  if (n < 1 || n > RANKS.length) throw new Error('rank number out of range ' + n);
  return RANKS[n - 1];
};

const TURRETS = ['smoky', 'firebird', 'twins', 'railgun', 'isida', 'thunder', 'hammer', 'freeze', 'ricochet', 'shaft', 'vulcan', 'striker'];
const HULLS = ['wasp', 'hornet', 'hunter', 'viking', 'dictator', 'titan', 'mammoth'];
const HAND = { // the three non-RSC turrets: M0..M3 ranks and prices exactly as their own sources held them on 2026-10-25
  hammer: { ranks: ['private', 'corporal', 'sergeant', 'marshal'], prices: [1250, 19700, 78100, 223900], source: 'GarageCatalog.cs Turret("hammer")' },
  vulcan: { ranks: ['corporal', 'sergeant', 'second_lieutenant', 'marshal'], prices: [2000, 24900, 89500, 232350], source: 'GarageCatalog.cs Turret("vulcan")' },
  striker: { ranks: ['master_corporal', 'warrant_officer_3', 'major', 'marshal'], prices: striker.garage.slice(0, 4).map((g) => g.price), source: 'striker_profile.json garage' },
};
const M3PLUS_TURRET_COST = 455900;
const M3PLUS_HULL_COST = 388300;

// ---- rank ladder --------------------------------------------------------------------------------------------------

// Owner rebalance of 2026-11-05 ("rebalance m0-m4"): every turret's M0..M4 gates typed by the owner; M4 is legend for
// all. It replaces the t / t+6 / t+12 / t+17 rule below for turrets (hulls have levels 0..30 since the same day,
// GarageCatalog.cs HullLevels, so their ranks here only feed the M4 row the levels interpolate to).
const OWNER_TURRET_RANKS = {
  firebird: ['private', 'master_sergeant', 'third_lieutenant', 'general', 'legend'],
  freeze: ['private', 'master_sergeant', 'third_lieutenant', 'general', 'legend'],
  isida: ['sergeant', 'warrant_officer_1', 'captain', 'marshal', 'legend'],
  twins: ['recruit', 'master_sergeant', 'warrant_officer_5', 'brigadier', 'legend'],
  smoky: ['recruit', 'master_sergeant', 'warrant_officer_5', 'brigadier', 'legend'],
  ricochet: ['master_corporal', 'sergeant_major', 'first_lieutenant', 'marshal', 'legend'],
  hammer: ['master_corporal', 'sergeant_major', 'first_lieutenant', 'marshal', 'legend'],
  vulcan: ['master_corporal', 'sergeant_major', 'first_lieutenant', 'marshal', 'legend'],
  thunder: ['sergeant', 'warrant_officer_4', 'colonel', 'marshal', 'legend'],
  railgun: ['sergeant', 'warrant_officer_4', 'colonel', 'marshal', 'legend'],
  striker: ['sergeant', 'warrant_officer_3', 'major', 'marshal', 'legend'],
  shaft: ['sergeant', 'warrant_officer_3', 'major', 'marshal', 'legend'],
};

function ladderOf(id) {
  const r = ruleLadderOf(id);
  if (OWNER_TURRET_RANKS[id]) {
    OWNER_TURRET_RANKS[id].forEach(rankNo); // throws on a misspelt id
    return { ...r, ranks: OWNER_TURRET_RANKS[id] };
  }
  return r;
}

function ruleLadderOf(id) {
  const isRsc = !HAND[id];
  const old = isRsc ? (rsc.turrets[id] || rsc.hulls[id]).modifications.map((m) => m.rankId) : HAND[id].ranks;
  if (isRsc) {
    const t = rankNo(old[1]);
    if (rankNo(old[2]) !== t + 7 || rankNo(old[3]) !== t + 15) throw new Error(`${id}: RSC ladder no longer follows t / t+7 / t+15`);
    return { tier: t, old, ranks: [old[0], old[1], rankId(t + 6), rankId(t + 12), rankId(t + 17)] };
  }
  const t = rankNo(old[3]) - 15; // the tier whose RSC M3 the old hand-tuned M3 matches
  const ranks = [old[0], rankId(Math.min(rankNo(old[1]), t)), rankId(Math.min(rankNo(old[2]), t + 6)), rankId(t + 12), rankId(t + 17)];
  return { tier: t, old, ranks };
}

// ---- prices -------------------------------------------------------------------------------------------------------

const oldPrices = (id) => (HAND[id] ? HAND[id].prices : (rsc.turrets[id] || rsc.hulls[id]).modifications.map((m) => m.price));
const mean = (xs) => xs.reduce((a, b) => a + b, 0) / xs.length;
const turretM3Mean = mean(TURRETS.map((id) => oldPrices(id)[3]));
const hullM3Mean = mean(HULLS.map((id) => oldPrices(id)[3]));
const turretFactor = M3PLUS_TURRET_COST / turretM3Mean;
const hullFactor = M3PLUS_HULL_COST / hullM3Mean;
const m4Price = (id) => Math.round(oldPrices(id)[3] * (TURRETS.includes(id) ? turretFactor : hullFactor) / 100) * 100;

// ---- stats --------------------------------------------------------------------------------------------------------

const round = (x, d) => {
  const f = 10 ** d;
  return Math.round(x * f) / f;
};
const decimalsOf = (x) => {
  const s = String(x);
  const i = s.indexOf('.');
  return i < 0 ? 0 : s.length - i - 1;
};
const sampleDecimals = (xs, cap = 4) => Math.min(cap, Math.max(...xs.map(decimalsOf)));

function getPath(o, p) {
  return p.split('.').reduce((a, k) => (a == null ? undefined : a[k]), o);
}
function setPath(o, p, v) {
  const ks = p.split('.');
  let a = o;
  for (const k of ks.slice(0, -1)) a = a[k];
  if (!(ks[ks.length - 1] in a)) throw new Error('no field ' + p);
  a[ks[ks.length - 1]] = v;
}
function tableCell(m, prop) {
  return (m.garageTable || []).find((c) => c.property === prop);
}

function wikiRatio(kind, id, param) {
  const p = wiki[kind][id].parameters[param];
  if (!p) throw new Error(`${id}: no 2018 parameter ${param}`);
  const [v3, v4] = [p.values[3], p.values[4]];
  if (!(v3 > 0) || !(v4 > 0)) throw new Error(`${id}: 2018 ${param} M3/M3+ not positive`);
  return { ratio: v4 / v3, m3: v3, m3plus: v4 };
}

// One guarded step. samples = the M0..M3 values of the field; returns {value, note}.
function step(samples, ratio, decimals) {
  const v3 = samples[3];
  const eq = (a, b) => Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a));
  if (samples.every((s) => eq(s, samples[0]))) return { value: v3, note: 'constant over M0..M3' };
  const trend = Math.sign(samples[3] - samples[0]);
  let target = v3 * ratio;
  if (trend !== 0 && Math.sign(target - v3) !== trend && !eq(target, v3)) return { value: v3, note: 'wiki step against the M0..M3 trend: kept M3' };
  let maxStep = 0;
  for (let k = 0; k < 3; k++) maxStep = Math.max(maxStep, Math.abs(samples[k + 1] - samples[k]));
  let note = 'ratio';
  if (Math.abs(target - v3) > maxStep) {
    target = v3 + Math.sign(target - v3) * maxStep;
    note = 'capped at the largest M0..M3 step';
  }
  return { value: decimals === null ? target : round(target, decimals), note };
}

// The turret rules: [rsc_items.json path of the combat value, 2018 parameter]. Every display value that shows one of
// these follows it (the MIRRORS below). A path absent from the item is skipped.
const TURRET_RULES = {
  smoky: [['damage.rangeFrom', 'min_damage_hp'], ['damage.rangeTo', 'max_damage_hp'], ['shotsData.reloadMs', 'reload_time_sec'],
    ['physics.impactForce', 'impact_force'], ['physics.kickback', 'recoil'],
    ['shotsData.maxDamageRadiusM', 'range_of_max_damage_m'], ['shotsData.minDamageRadiusM', 'range_of_min_damage_m']],
  firebird: [['damage.fixed', 'damage_hp_sec'], ['shotsData.minDamageRadiusM', 'range_of_min_damage_m'],
    ['shotsData.specialEntity.range', 'range_of_min_damage_m']],
  twins: [['damage.rangeFrom', 'min_damage_hp'], ['damage.rangeTo', 'max_damage_hp'], ['shotsData.reloadMs', 'reload_time_sec'],
    ['physics.impactForce', 'impact_force'], ['physics.kickback', 'recoil'], ['shotsData.specialEntity.speed', 'projectile_speed_m_sec'],
    ['shotsData.specialEntity.distance', 'range_of_min_damage_m'], ['shotsData.minDamageRadiusM', 'range_of_min_damage_m']],
  railgun: [['damage.rangeFrom', 'min_damage_hp'], ['damage.rangeTo', 'max_damage_hp'], ['shotsData.reloadMs', 'reload_sec'],
    ['physics.impactForce', 'impact_force'], ['physics.kickback', 'recoil'], ['shotsData.specialEntity.chargingTimeMsec', 'charge_time_sec'],
    ['shotsData.specialEntity.weakeningCoeff', 'penetrating_power']],
  isida: [['damage.fixed', 'damage_hp_sec'], ['damage.healFixed', 'healing_hp_sec'], ['shotsData.specialEntity.radius', 'range_m']],
  thunder: [['damage.rangeFrom', 'min_damage_hp'], ['damage.rangeTo', 'max_damage_hp'], ['shotsData.reloadMs', 'reload_sec'],
    ['physics.impactForce', 'impact_force'], ['physics.kickback', 'recoil'], ['shotsData.specialEntity.impactForce', 'explosion_impact'],
    ['shotsData.maxDamageRadiusM', 'range_of_max_damage_m'], ['shotsData.minDamageRadiusM', 'range_of_min_damage_m']],
  freeze: [['damage.fixed', 'damage_hp_sec'], ['shotsData.minDamageRadiusM', 'range_of_min_damage_m'],
    ['shotsData.specialEntity.damageAreaRange', 'range_of_min_damage_m']],
  ricochet: [['damage.rangeFrom', 'min_damage_hp'], ['damage.rangeTo', 'max_damage_hp'], ['shotsData.reloadMs', 'recharge_time_eng_sec'],
    ['shotsData.specialEntity.energyPerShot', 'energy_per_shot_eng_shot'], ['physics.impactForce', 'impact_force'],
    ['physics.kickback', 'recoil'], ['shotsData.specialEntity.shellSpeed', 'projectile_speed_m_sec'],
    ['shotsData.specialEntity.shotDistance', 'range_of_min_damage_m'], ['shotsData.maxDamageRadiusM', 'range_of_max_damage_m'],
    ['shotsData.minDamageRadiusM', 'range_of_min_damage_m']],
  shaft: [['damage.rangeFrom', 'min_arcade_damage_hp'], ['damage.rangeTo', 'max_arcade_damage_hp'],
    ['displayProperties.SHAFT_AIMING_MODE_MAX_DAMAGE', 'max_damage_sniping_mode_hp'], ['shotsData.reloadMs', 'arcade_shot_reload_sec'],
    ['physics.impactForce', 'impact_force_arcade_mode'], ['physics.kickback', 'recoil'],
    ['shotsData.specialEntity.aimingImpact', 'impact_force_sniping_mode'], ['shotsData.specialEntity.charge_rate', 'charge_eng_sec'],
    ['shotsData.specialEntity.vertical_targeting_speed', 'vertical_aiming_speed_deg_sec'],
    ['shotsData.specialEntity.horizontal_targeting_speed', 'horizontal_aiming_speed_deg_sec']],
};
for (const id of Object.keys(TURRET_RULES)) {
  TURRET_RULES[id].push(['physics.turretRotationSpeedRadS', 'rotation_speed_deg_sec'],
    ['physics.turretTurnAccelerationRadS2', 'rotation_acceleration_deg_sec2']);
}
// A ratio above this would make a value meaningless (railgun's pierce coefficient is the fraction kept per target).
const CEILING = { 'shotsData.specialEntity.weakeningCoeff': 1 };

const HULL_RULES = [['maxHealth', 'protection_hp'], ['physics.speedMS', 'top_speed_m_s'],
  ['physics.turnSpeedRadS', 'turning_speed_deg_s'], ['physics.accelerationMS2', 'power'],
  ['physics.reverseAccelerationMS2', 'reverse_acceleration_m_s2'], ['physics.sideAccelerationMS2', 'lateral_acceleration_m_s2'],
  ['physics.turnAccelerationRadS2', 'turning_acceleration_deg_s2'],
  ['physics.reverseTurnAccelerationRadS2', 'anti_inertial_turning_acceleration_deg_s2'], ['physics.massKg', 'weight_kg']];

// Display values that show a combat value: [display path, the combat path it follows]. 'table:X.value' is a garage
// table cell. The display value scales by the combat value's applied ratio, rounded like its own M0..M3 values.
const TURRET_MIRRORS = [
  ['displayProperties.DAMAGE_FROM', 'damage.rangeFrom'], ['displayProperties.DAMAGE_TO', 'damage.rangeTo'],
  ['table:DAMAGE.value', 'damage.rangeFrom'], ['table:DAMAGE.to', 'damage.rangeTo'],
  ['displayProperties.DAMAGE_PER_PERIOD', 'damage.fixed'], ['table:DAMAGE_PER_SECOND.value', 'damage.fixed'],
  ['table:ISIS_DAMAGE.value', 'damage.fixed'], ['displayProperties.ISIS_HEALING_PER_PERIOD', 'damage.healFixed'],
  ['table:ISIS_HEALING_PER_SECOND.value', 'damage.healFixed'],
  ['displayProperties.IMPACT_FORCE', 'physics.impactForce'], ['table:WEAPON_IMPACT_FORCE.value', 'physics.impactForce'],
  ['displayProperties.TURRET_TURN_SPEED', 'physics.turretRotationSpeedRadS'], ['table:TURRET_TURN_SPEED.value', 'physics.turretRotationSpeedRadS'],
  ['derived.turretRotationSpeedDegS', 'physics.turretRotationSpeedRadS'],
  ['derived.impactImpulseNs', 'physics.impactForce'], ['derived.kickbackImpulseNs', 'physics.kickback'],
  ['table:AIMING_MODE_DAMAGE.value', 'displayProperties.SHAFT_AIMING_MODE_MAX_DAMAGE'],
  ['derived.aimMaxDamage', 'displayProperties.SHAFT_AIMING_MODE_MAX_DAMAGE'],
  ['derived.aimingImpulseNs', 'shotsData.specialEntity.aimingImpact'],
  ['derived.splashImpulseNs', 'shotsData.specialEntity.impactForce'],
  ['derived.chargeMs', 'shotsData.specialEntity.chargingTimeMsec'], ['derived.pierceCoeff', 'shotsData.specialEntity.weakeningCoeff'],
  ['displayProperties.WEAPON_WEAKENING_COEFF', 'shotsData.specialEntity.weakeningCoeff'],
  ['table:WEAPON_WEAKENING_COEFF.value', 'shotsData.specialEntity.weakeningCoeff'],
  ['derived.rangeM', 'shotsData.minDamageRadiusM'], ['derived.shellFlightLimitM', 'shotsData.specialEntity.distance'],
  ['damage.weakening.fromM', 'shotsData.maxDamageRadiusM'], ['damage.weakening.toM', 'shotsData.minDamageRadiusM'],
];
// The reload display is the reload of the shot weapons only; the stream weapons show their energy figure (kept).
const RELOAD_MIRRORS = [['displayProperties.WEAPON_RELOAD_TIME', 'shotsData.reloadMs'], ['table:WEAPON_CHARGE_RATE.value', 'shotsData.reloadMs']];
// The range shown in the table: which shots-data radius it is, per turret (equal over M0..M3 in rsc_items.json).
const RANGE_DISPLAY = { firebird: 'shotsData.minDamageRadiusM', twins: 'shotsData.minDamageRadiusM', freeze: 'shotsData.minDamageRadiusM',
  thunder: 'shotsData.maxDamageRadiusM', ricochet: 'shotsData.maxDamageRadiusM' };
const HULL_MIRRORS = [
  ['displayProperties.HULL_ARMOR', 'maxHealth'], ['table:HULL_ARMOR.value', 'maxHealth'],
  ['displayProperties.HULL_SPEED', 'physics.speedMS'], ['table:HULL_SPEED.value', 'physics.speedMS'],
  ['displayProperties.HULL_TURN_SPEED', 'physics.turnSpeedRadS'], ['table:HULL_TURN_SPEED.value', 'physics.turnSpeedRadS'],
  ['physics.turnSpeedDegS', 'physics.turnSpeedRadS'], ['physics.turnAccelerationDegS2', 'physics.turnAccelerationRadS2'],
  ['physics.reverseTurnAccelerationDegS2', 'physics.reverseTurnAccelerationRadS2'],
  ['displayProperties.HULL_MASS', 'physics.massKg'], ['table:HULL_MASS.value', 'physics.massKg'],
  ['physics.powerDisplayOnly', 'physics.accelerationMS2'],
];

function readValue(m, p) {
  if (p.startsWith('table:')) {
    const [prop, key] = p.slice(6).split('.');
    const c = tableCell(m, prop);
    return c ? c[key] : undefined;
  }
  return getPath(m, p);
}
function writeValue(m, p, v) {
  if (p.startsWith('table:')) {
    const [prop, key] = p.slice(6).split('.');
    tableCell(m, prop)[key] = v;
    return;
  }
  setPath(m, p, v);
}

function deriveRow(kind, id, rules, mirrors) {
  const mods = rsc[kind][id].modifications;
  const m4 = JSON.parse(JSON.stringify(mods[3]));
  const report = [];
  const applied = {}; // combat path -> m4 / m3
  m4.mod = 4;
  delete m4.rank;
  for (const [p, param] of rules) {
    const samples = mods.map((m) => getPath(m, p));
    if (samples.some((s) => s === undefined)) continue;
    const { ratio, m3, m3plus } = wikiRatio(kind, id, param);
    const isRad = /RadS2?$/.test(p) || /targeting_speed$/.test(p); // radians stay at full precision
    const decimals = isRad ? null : sampleDecimals(samples);
    let { value, note } = step(samples, ratio, decimals);
    if (CEILING[p] !== undefined && value > CEILING[p]) {
      value = CEILING[p];
      note = `kept at its ceiling ${CEILING[p]}`;
    }
    setPath(m4, p, value);
    applied[p] = samples[3] === 0 ? 1 : value / samples[3];
    report.push({ field: p, wiki: param, wikiM3: m3, wikiM3plus: m3plus, wikiRatio: round(ratio, 4), m3: samples[3], m4: value, note });
  }
  for (const [dp, cp] of mirrors) {
    const samples = mods.map((m) => readValue(m, dp));
    if (samples.some((s) => s === undefined) || applied[cp] === undefined) continue;
    writeValue(m4, dp, round(samples[3] * applied[cp], sampleDecimals(samples, 2)));
  }
  return { m4, report, applied, mods };
}

// Every M4 citation names the M3 source it was derived from.
function derivedCite(cite) {
  const out = {};
  for (const [k, v] of Object.entries(cite)) out[k] = `derive_m4.js from M3 ${v}`;
  return out;
}

function deriveTurret(id) {
  const mirrors = [...TURRET_MIRRORS];
  if (rsc.turrets[id].modifications[3].shotsData.reloadMs > 0) mirrors.push(...RELOAD_MIRRORS);
  if (RANGE_DISPLAY[id]) mirrors.push(['displayProperties.WEAPON_MIN_DAMAGE_RADIUS', RANGE_DISPLAY[id]], ['table:SHOT_RANGE.value', RANGE_DISPLAY[id]]);
  const r = deriveRow('turrets', id, TURRET_RULES[id], mirrors);
  // The shots-data weakening is the same curve as damage.weakening (generate_catalogs.js checkWeakening).
  if (r.m4.damage.weakening) {
    r.m4.damage.weakening.fromM = r.m4.shotsData.maxDamageRadiusM;
    r.m4.damage.weakening.toM = r.m4.shotsData.minDamageRadiusM;
    r.m4.damage.weakening.minFraction = r.m4.shotsData.minDamagePercent / 100;
  }
  r.m4.cite = derivedCite(r.m4.cite);
  return r;
}

function deriveHull(id) {
  const r = deriveRow('hulls', id, HULL_RULES, HULL_MIRRORS);
  // HULL_POWER = HULL_ACCELERATION x 100 (the RSC table); both follow the acceleration.
  const acc = r.applied['physics.accelerationMS2'];
  const power3 = tableCell(r.mods[3], 'HULL_POWER').value;
  const power4 = Math.round(power3 * acc / 100) * 100;
  tableCell(r.m4, 'HULL_POWER').value = power4;
  r.m4.displayProperties.HULL_ACCELERATION = power4 / 100;
  // Where the garage shows a different number than combat uses (RSC display mismatches), the shown number follows too.
  const follow = { maxHealth: 'maxHealth', speed: 'physics.speedMS', mass: 'physics.massKg' };
  r.m4.displayMismatches = r.mods[3].displayMismatches.map((x) => ({
    ...x,
    server: getPath(r.m4, follow[x.field]),
    display: round(x.display * (r.applied[follow[x.field]] ?? 1), 2),
  }));
  r.m4.cite = derivedCite(r.m4.cite);
  return r;
}

// ---- the owner's ProTLVK firebird/freeze turn acceleration (generate_catalogs.js) gets its fifth value the same way ----
const PROTLVK_TURN = { firebird: [169.5, 190.1, 210.7, 237.2], freeze: [197.9, 218.7, 239.5, 254.3] };
function protlvkM4(id) {
  const { ratio } = wikiRatio('turrets', id, 'rotation_acceleration_deg_sec2');
  return step(PROTLVK_TURN[id], ratio, 1).value;
}

// ---- assemble -----------------------------------------------------------------------------------------------------

const out = {
  schema: 'arena.m4_progression/1',
  generatedBy: 'server/tools/progression/derive_m4.js',
  decision: 'owner 2026-10-25: M4 for every turret and hull; M2/M3 pulled earlier; micro-upgrades stay removed (fully upgraded M4 = M4); M4 reuses the M3 art; bots follow the same gates',
  rankRule: 'turrets: the owner table of 2026-11-05 (OWNER_TURRET_RANKS, M4 = legend for all). Hulls (feeds only their M4 row): RSC tier t = ladder number of M1; M0, M1 kept; M2 = t+6, M3 = t+12, M4 = t+17',
  priceRule: {
    text: 'M4 = round100(M3 x factor); factor = M3+ cost of the 2017-2018 economy / mean M3 price of the category',
    turretFactor: round(turretFactor, 6), hullFactor: round(hullFactor, 6),
    turretM3Mean: round(turretM3Mean, 2), hullM3Mean: round(hullM3Mean, 2),
    m3plusTurretCost: M3PLUS_TURRET_COST, m3plusHullCost: M3PLUS_HULL_COST,
  },
  statRule: 'M4 = M3 x (2018 M3+ / M3) per stat; constant stats stay; no step larger than the largest M0..M3 step or against the M0..M3 trend',
  items: {},
};
for (const id of [...TURRETS, ...HULLS]) {
  const ladder = ladderOf(id);
  const prices = [...oldPrices(id), m4Price(id)];
  const entry = { kind: TURRETS.includes(id) ? 'turret' : 'hull', source: HAND[id] ? HAND[id].source : 'rsc_items.json', tier: ladder.tier,
    oldRanks: ladder.old, ranks: ladder.ranks, prices };
  if (!HAND[id]) {
    const r = TURRETS.includes(id) ? deriveTurret(id) : deriveHull(id);
    r.m4.rankId = ladder.ranks[4];
    r.m4.price = prices[4];
    if (PROTLVK_TURN[id]) r.m4.protlvkTurnAccelerationDeg = protlvkM4(id);
    entry.steps = r.report;
    entry.m4 = r.m4;
  }
  out.items[id] = entry;
}

const text = JSON.stringify(out, null, 2) + '\n';
if (process.argv.includes('--check')) {
  const current = fs.existsSync(OUT) ? fs.readFileSync(OUT, 'utf8').replace(/\r\n/g, '\n') : null;
  if (current !== text) {
    console.error('stale:', OUT);
    process.exit(1);
  }
  console.log('up to date:', OUT);
} else {
  fs.writeFileSync(OUT, text);
  console.log('wrote', OUT, text.length, 'chars');
}
