// Extracts every RSC turret/hull number the Arena port needs, with file:line citations,
// into rsc_items.json (next to this script). Read-only on the RSC tree. Excludes terminator and
// juggernaut (docs/RSC_PORT_SPEC.md §0.4). README.md in this folder says what it reads and how to
// run it; generate_catalogs.js turns the JSON into the Arena catalogs and gen_tables.js into the
// §2 / §5 tables of the spec.
//
// History: written and verified in the session scratchpad (scratchpad/rsc_analysis/extract_rsc.js);
// the spec checker then edited rsc_items.json by hand (the units.angle and
// policies.missingPhysicsBlock wording, and ten chassis constants from oneTrackTurnCapFactor to
// turnOverPollMs). Those edits are folded in below, so a re-run reproduces the verified JSON
// exactly; the one intended difference is generatedBy, which now names this repository path.
// Since 2026-10-18 this script is again the only writer of rsc_items.json (owner decision D6:
// RSC numbers for the 16 items; the balance appliers were deleted).
'use strict';
const fs = require('fs');
const path = require('path');

const D = '<local>/RSC/Server/src/main/resources/data';
const OUT = path.join(__dirname, 'rsc_items.json');

// ---------- line-tracking JSON parser: returns {value, line} trees ----------
function parseWithLines(text) {
  let i = 0, line = 1;
  const ws = () => { while (i < text.length && /\s/.test(text[i])) { if (text[i] === '\n') line++; i++; } };
  function val() {
    ws();
    const l = line, c = text[i];
    if (c === '{') {
      i++; const obj = {}; ws();
      if (text[i] === '}') { i++; return { v: obj, l }; }
      for (;;) {
        ws(); const k = str(); ws(); i++; // ':'
        obj[k] = val(); ws();
        if (text[i] === ',') { i++; continue; }
        if (text[i] === '}') { i++; break; }
        throw new Error('bad object at line ' + line);
      }
      return { v: obj, l };
    }
    if (c === '[') {
      i++; const arr = []; ws();
      if (text[i] === ']') { i++; return { v: arr, l }; }
      for (;;) {
        arr.push(val()); ws();
        if (text[i] === ',') { i++; continue; }
        if (text[i] === ']') { i++; break; }
        throw new Error('bad array at line ' + line);
      }
      return { v: arr, l };
    }
    if (c === '"') return { v: str(), l };
    const m = /^(-?\d+(\.\d+)?([eE][+-]?\d+)?|true|false|null)/.exec(text.slice(i, i + 64));
    if (!m) throw new Error('bad token at line ' + line);
    i += m[0].length;
    const t = m[0];
    return { v: t === 'true' ? true : t === 'false' ? false : t === 'null' ? null : Number(t), l, raw: t };
  }
  function str() {
    i++; let s = '';
    while (text[i] !== '"') { if (text[i] === '\\') { s += text[i] + text[i + 1]; i += 2; continue; } s += text[i++]; }
    i++; return JSON.parse('"' + s + '"');
  }
  if (text.charCodeAt(0) === 0xFEFF) i = 1;
  return val();
}
const load = (rel) => parseWithLines(fs.readFileSync(path.join(D, rel), 'utf8'));
const V = (n) => (n === undefined ? undefined : n.v);
const L = (n) => (n === undefined ? undefined : n.l);
// last line of a subtree
function lastLine(n) {
  if (n === undefined) return undefined;
  let m = n.l;
  if (Array.isArray(n.v)) for (const e of n.v) m = Math.max(m, lastLine(e));
  else if (n.v && typeof n.v === 'object') for (const k of Object.keys(n.v)) m = Math.max(m, lastLine(n.v[k]));
  return m;
}
const span = (file, n) => (n === undefined ? null : `${file}:${L(n)}-${lastLine(n)}`);
const at = (file, n) => (n === undefined ? null : `${file}:${L(n)}`);

// ---------- shots-data ----------
const SD_FILE = 'D/shots-data.json';
const sd = load('shots-data.json');
const shots = {};
for (const e of sd.v.weapons.v) {
  const id = V(e.v.id);
  if (/terminator|_xt_/.test(id)) continue; // excluded / unreachable rows
  shots[id] = e;
}

// ---------- RSC wire fallback (K/garage/ServerEntities.kt:338-343) ----------
const FALLBACK = {
  turretRotationSpeedRadS: 1.2473868164003472,
  turretTurnAccelerationRadS2: 1.3264502315156905,
  impactForce: 1.75,
  kickback: 1.4043,
  cite: 'K/garage/ServerEntities.kt:338-343',
};

const TURRETS = [
  ['smoky', 'smoky'], ['firebird', 'flamethrower'], ['twins', 'twins'], ['railgun', 'railgun'],
  ['isida', 'isida'], ['thunder', 'thunder'], ['freeze', 'freeze'], ['ricochet', 'ricochet'], ['shaft', 'shaft'],
];
const HULLS = ['wasp', 'hornet', 'hunter', 'viking', 'dictator', 'titan', 'mammoth'];

const RANK_IDS = ['recruit','private','gefreiter','corporal','master_corporal','sergeant','staff_sergeant','master_sergeant','first_sergeant','sergeant_major','warrant_officer_1','warrant_officer_2','warrant_officer_3','warrant_officer_4','warrant_officer_5','third_lieutenant','second_lieutenant','first_lieutenant','captain','major','lieutenant_colonel','colonel','brigadier','major_general','lieutenant_general','general','marshal','field_marshal','commander','generalissimo'];
const rankId = (r) => RANK_IDS[r - 1];
const rankCite = (r) => `K/client/UserRank.kt:${3 + r} (value ${r}) = docs/RANKS.md ladder #${r}`;
const IMPULSE_NS_PER_POINT = 1650; // 5e6 (WeaponConst.as:9) x 0.033 s (BattleRunner.as:28-30) x 0.01 m/cm
const round = (x, d = 6) => (x === null || x === undefined ? x : Math.round(x * 10 ** d) / 10 ** d);

function flattenProps(propsNode, file) {
  const out = {};
  const walk = (arr) => {
    for (const p of arr.v) {
      const name = V(p.v.property);
      if (p.v.value !== undefined) out[name] = { value: V(p.v.value), cite: at(file, p.v.value) };
      if (p.v.properties !== undefined) walk(p.v.properties);
    }
  };
  if (propsNode) walk(propsNode);
  return out;
}

// The RSC client's modification table (AS/alternativa/tanks/gui/ModTable.as:30-122; ItemInfoPanel.as:775-837): one column per
// top-level garage property, named by AS/Lobby.as:2050-2061 (the first ItemGarageProperty whose name contains the JSON name;
// AS/projects/tanks/client/garage/models/item/properties/ItemGarageProperty.as:38,40,84 — so IMPACT_FORCE is
// WEAPON_IMPACT_FORCE), sorted by the index AS/alternativa/tanks/service/itempropertyparams/Nijazote.as:49-83 registers
// (stable on equal indices: JSON order, which the reference PNGs show — railgun impact before reload), its value the sum of
// its sub-properties times the factor (Nijazote.as:53 HULL_POWER x 100), DAMAGE a from-to range (Nijazote.as:54).
const GARAGE_PROPERTY_ALIAS = { IMPACT_FORCE: 'WEAPON_IMPACT_FORCE' };
const NIJAZOTE = {
  HULL_ARMOR: { sort: 1, line: 49 }, HULL_SPEED: { sort: 2, line: 50 }, HULL_TURN_SPEED: { sort: 3, line: 51 },
  HULL_MASS: { sort: 4, line: 52 }, HULL_POWER: { sort: 5, factor: 100, line: 53 },
  DAMAGE: { sort: 3, range: ['DAMAGE_FROM', 'DAMAGE_TO'], line: 54 },
  ISIS_HEALING_PER_SECOND: { sort: 1, line: 55 }, ISIS_DAMAGE: { sort: 2, line: 56 },
  ISIS_SELF_HEALING_PERCENT: { sort: 3, line: 57 }, DAMAGE_PER_SECOND: { sort: 3, line: 59 },
  WEAPON_CHARGE_RATE: { sort: 4, line: 61 }, AIMING_MODE_DAMAGE: { sort: 1, line: 62 },
  TURRET_TURN_SPEED: { sort: 7, line: 65 }, SHOT_RANGE: { sort: 9, line: 66 },
  WEAPON_MIN_DAMAGE_PERCENT: { sort: 30, line: 67 }, WEAPON_IMPACT_FORCE: { sort: 4, line: 78 },
  WEAPON_WEAKENING_COEFF: { sort: 28, line: 79 }, CRITICAL_HIT_CHANCE: { sort: 23, line: 80 },
  CRITICAL_HIT_DAMAGE: { sort: 24, line: 81 }, FIRE_DAMAGE: { sort: 25, line: 82 },
};
function garageTable(propsNode, file) {
  const cells = propsNode.v.map((p, order) => {
    const json = V(p.v.property);
    const property = GARAGE_PROPERTY_ALIAS[json] ?? json;
    const def = NIJAZOTE[property];
    if (!def) throw new Error(`${file}: garage property ${json} has no Nijazote.as entry`);
    const subs = p.v.properties ? p.v.properties.v.map((s) => [V(s.v.property), V(s.v.value)]) : [[json, V(p.v.value)]];
    const cell = { property, sort: def.sort, order, cite: `${span(file, p)}; AS/alternativa/tanks/service/itempropertyparams/Nijazote.as:${def.line}` };
    if (def.range) { const by = Object.fromEntries(subs); cell.value = by[def.range[0]]; cell.to = by[def.range[1]]; }
    else cell.value = round(subs.reduce((sum, [, v]) => sum + v, 0) * (def.factor ?? 1), 6);
    return cell;
  });
  return cells.sort((a, b) => a.sort - b.sort || a.order - b.order).map(({ order, ...cell }) => cell);
}

function shotsBlock(id) {
  const e = shots[id];
  if (!e) return null;
  const o = e.v;
  const se = o.special_entity ? o.special_entity.v : {};
  const special = {};
  for (const k of Object.keys(se)) special[k] = V(se[k]);
  return {
    data: {
      reloadMs: V(o.reload),
      autoAimingUpRad: V(o.auto_aiming_up),
      autoAimingDownRad: V(o.auto_aiming_down),
      numRaysUp: V(o.num_rays_up),
      numRaysDown: V(o.num_rays_down),
      hasWeakening: V(o.has_wwd),
      maxDamageRadiusM: V(o.max_damage_radius),
      minDamageRadiusM: V(o.min_damage_radius),
      minDamagePercent: V(o.min_damage_percent),
      specialEntity: special,
    },
    cite: span(SD_FILE, e),
  };
}

const items = {
  generatedBy: 'server/tools/rsc/extract_rsc.js (Node, line-tracking JSON parser over the RSC data tree)',
  spec: 'docs/RSC_PORT_SPEC.md',
  citationRoots: {
    'D/': '<local>/RSC/Server/src/main/resources/data/',
    'W/': 'D/garage/items/weapons/default/',
    'H/': 'D/garage/items/hulls/default/',
    'K/': '<local>/RSC/Server/src/main/kotlin/flashtanki/server/',
    'AS/': 'scratchpad/rsc_decompiled2/full_as/scripts/ (decompiled RSC/Client/library.swf)',
  },
  units: {
    length: 'm (RSC JSON is already metres; the RSC client multiplies by 100 into cm, AS/alternativa/tanks/battle/BattleUtils.as:29,42-45)',
    speed: 'm/s', acceleration: 'm/s^2',
    angle: 'rad (turret and aim angles); hull turn values are given in rad AND deg because Arena HullPhysics stores deg (GarageCatalog.cs HullPhysics doc). The deg fields (and derived.turretRotationSpeedDegS) are rounded to 0.01 deg (hulls: within 2e-5 deg of the rad value); the rad field is the RSC value, so convert from it at full precision as GarageCatalog does today',
    angularSpeed: 'rad/s (turret: Arena TurretCfg.TurretRotationSpeed is rad/s)', angularAcceleration: 'rad/s^2',
    time: 'ms',
    mass: 'kg', damping: 'N per m/s (= RSC kg/s, unit-invariant)',
    damage: 'HP against hull maxHealth (Arena "armor")',
    weakeningMinFraction: 'fraction 0..1 (garage damage.weakening.minimum); shots-data min_damage_percent is the same number x100',
    impactForce_kickback: 'RSC coefficient points; impulse = points x impulseNsPerPoint',
    impulseNsPerPoint: IMPULSE_NS_PER_POINT,
    impulseNsPerPointDerivation: '5e6 (AS/alternativa/tanks/models/weapon/WeaponConst.as:9) x 0.033 s (AS/alternativa/tanks/battle/BattleRunner.as:28-30) x 0.01 m/cm',
    energy: 'raw RSC units; only ratios matter (capacity, per-second rates, per-shot cost), see spec §1.5',
    health: 'HP',
    rank: 'RSC rank value 1..30 (K/client/UserRank.kt:4-33), identical to the Arena ladder number in docs/RANKS.md; rankId is the Arena rank id', price: 'crystals (RSC)',
  },
  policies: {
    missingPhysicsBlock: 'Modifications without a garage physics block: impactForce = IMPACT_FORCE/100 and turretRotationSpeed = TURRET_TURN_SPEED*pi/180. On rows that have both, these relations are exact on every M3 row and smoky M0; elsewhere IMPACT_FORCE is impactForce*100 truncated to an integer (twins M1 117 vs 1.1761, railgun M0 369 vs 3.6958) and TURRET_TURN_SPEED is rounded to 0.1 deg, so a derived impactForce can be low by up to 0.01 point and a derived turret speed is within +-0.05 deg/s. kickback and turretTurnAcceleration = RSC wire fallback (no data exists). Open decision O-W16 and ASSUMPTION A-9 in the spec. The literal RSC wire fallback is carried as physicsWireFallback.',
    railgunM1DamageTypo: 'railgun M1 damage.range 90-137 (W/railgun.json:219-222) replaced by the DAMAGE property 569-1089 (decision D2).',
    ricochetM0Min: 'ricochet M0 damage.range.from 159 (W/ricochet.json:68, the roll the RSC server makes, K/battles/DamageCalculator.kt:33-58) is kept for combat (O-W12); the garage table shows the DAMAGE_FROM property 150 (W/ricochet.json:25), as the RSC client does (AS/alternativa/tanks/gui/ItemInfoPanel.as:775-837).',
    garageTable: 'Per modification, the RSC client\'s modification-table row: one column per top-level garage property (AS/Lobby.as:2050-2061), sorted by the Nijazote index (stable: JSON order on ties), value = the sum of its sub-properties x the factor (HULL_POWER x 100), DAMAGE a from-to range. Published as modifications[].properties.',
  },
  turrets: {},
  hulls: {},
};

for (const [arenaId, rscId] of TURRETS) {
  const file = `W/${rscId}.json`;
  const w = load(`garage/items/weapons/default/${rscId}.json`);
  const mods = [];
  for (let m = 0; m < 4; m++) {
    const mn = w.v.modifications.v[String(m)];
    const mo = mn.v;
    const props = flattenProps(mo.properties, file);
    const dmg = mo.damage ? mo.damage.v : {};
    const damage = {};
    const dcite = span(file, mo.damage);
    if (dmg.range) { damage.rangeFrom = V(dmg.range.v.from); damage.rangeTo = V(dmg.range.v.to); }
    if (dmg.fixed) { damage.fixed = V(dmg.fixed.v.value); }
    if (dmg.heal) { const h = dmg.heal.v; if (h.fixed) damage.healFixed = V(h.fixed.v.value); }
    if (dmg.weakening) {
      damage.weakening = { fromM: V(dmg.weakening.v.from), toM: V(dmg.weakening.v.to), minFraction: V(dmg.weakening.v.minimum) };
    }
    if (dmg.splash) {
      damage.splashGarage = { from: V(dmg.splash.v.from), to: V(dmg.splash.v.to), radiusM: V(dmg.splash.v.radius),
        meaning: '{radiusOfMaxSplashDamage, minSplashDamagePercent, splashDamageRadius} (client reading, AS/obfuscation/buzoduhe/Lyfiqok.as:45)' };
    }
    if (dmg.stream) {
      const s = dmg.stream.v; damage.streamGarage = {}; for (const k of Object.keys(s)) damage.streamGarage[k] = V(s[k]);
      damage.streamGarage.note = 'parsed by the RSC server into WeaponDamage.Stream and read by nothing (K/garage/ServerEntities.kt:291-296)';
    }
    const corrections = [];
    if (rscId === 'railgun' && m === 1) {
      corrections.push({ field: 'damage.rangeFrom/rangeTo', from: [damage.rangeFrom, damage.rangeTo], to: [props.DAMAGE_FROM.value, props.DAMAGE_TO.value],
        cite: `${file}:219-222 -> ${props.DAMAGE_FROM.cite}, ${props.DAMAGE_TO.cite}`, decision: 'D2 typo correction' });
      damage.rangeFrom = props.DAMAGE_FROM.value; damage.rangeTo = props.DAMAGE_TO.value;
    }
    // physics
    let physics, physicsSource, physicsCite;
    if (mo.physics) {
      const p = mo.physics.v;
      physics = { turretRotationSpeedRadS: V(p.turretRotationSpeed), turretTurnAccelerationRadS2: V(p.turretTurnAcceleration),
        impactForce: V(p.impactForce), kickback: V(p.kickback) };
      physicsSource = 'garage physics block'; physicsCite = span(file, mo.physics);
    } else {
      const derived = {};
      if (props.IMPACT_FORCE) derived.impactForce = round(props.IMPACT_FORCE.value / 100, 6);
      if (props.TURRET_TURN_SPEED) derived.turretRotationSpeedRadS = round(props.TURRET_TURN_SPEED.value * Math.PI / 180, 9);
      physics = {
        turretRotationSpeedRadS: derived.turretRotationSpeedRadS ?? FALLBACK.turretRotationSpeedRadS,
        turretTurnAccelerationRadS2: FALLBACK.turretTurnAccelerationRadS2,
        impactForce: derived.impactForce ?? FALLBACK.impactForce,
        kickback: FALLBACK.kickback,
      };
      physicsSource = 'NO garage physics block: policy missingPhysicsBlock (spec O-W16, A-9)';
      physicsCite = [props.IMPACT_FORCE ? `IMPACT_FORCE ${props.IMPACT_FORCE.cite}` : null,
        props.TURRET_TURN_SPEED ? `TURRET_TURN_SPEED ${props.TURRET_TURN_SPEED.cite}` : null, FALLBACK.cite].filter(Boolean).join('; ');
    }
    const mount = `${rscId}_m${m}`;
    const LN = {};
    LN.rank = L(mo.rank); LN.price = L(mo.price);
    if (dmg.range) { LN.rangeFrom = L(dmg.range.v.from); LN.rangeTo = L(dmg.range.v.to); }
    if (dmg.fixed) LN.fixed = L(dmg.fixed.v.value);
    if (dmg.heal && dmg.heal.v.fixed) LN.healFixed = L(dmg.heal.v.fixed.v.value);
    if (dmg.weakening) { LN.wkFrom = L(dmg.weakening.v.from); LN.wkTo = L(dmg.weakening.v.to); LN.wkMin = L(dmg.weakening.v.minimum); }
    if (dmg.splash) { LN.splFrom = L(dmg.splash.v.from); LN.splTo = L(dmg.splash.v.to); LN.splR = L(dmg.splash.v.radius); }
    if (mo.physics) { const p = mo.physics.v; LN.pRot = L(p.turretRotationSpeed); LN.pAcc = L(p.turretTurnAcceleration); LN.pImp = L(p.impactForce); LN.pKick = L(p.kickback); }
    for (const k of Object.keys(props)) LN["prop:" + k] = Number(props[k].cite.split(":").pop());
    const se0 = shots[mount];
    if (se0) { const o = se0.v; for (const k of Object.keys(o)) if (k !== "special_entity") LN["sd:" + k] = L(o[k]);
      if (o.special_entity) for (const k of Object.keys(o.special_entity.v)) LN["se:" + k] = L(o.special_entity.v[k]); }
    const sdb = shotsBlock(mount);
    const display = {};
    for (const k of Object.keys(props)) display[k] = props[k].value;
    const entry = {
      mod: m,
      rscMountName: mount,
      rank: V(mo.rank), rankId: rankId(V(mo.rank)), price: V(mo.price),
      shotsData: sdb ? sdb.data : null,
      damage,
      physics,
      physicsSource,
      physicsWireFallback: mo.physics ? null : { turretRotationSpeedRadS: FALLBACK.turretRotationSpeedRadS, turretTurnAccelerationRadS2: FALLBACK.turretTurnAccelerationRadS2, impactForce: FALLBACK.impactForce, kickback: FALLBACK.kickback },
      displayProperties: display,
      garageTable: garageTable(mo.properties, file),
      derived: {
        impactImpulseNs: round(physics.impactForce * IMPULSE_NS_PER_POINT, 3),
        kickbackImpulseNs: round(physics.kickback * IMPULSE_NS_PER_POINT, 3),
        turretRotationSpeedDegS: round(physics.turretRotationSpeedRadS * 180 / Math.PI, 4),
      },
      corrections,
      cite: {
        rankPrice: `${file}:${L(mo.rank)}-${L(mo.price)}`, rankId: rankCite(V(mo.rank)),
        damage: dcite,
        physics: physicsCite,
        shotsData: sdb ? sdb.cite : null,
        displayProperties: span(file, mo.properties),
      },
    };
    Object.defineProperty(entry, "_lines", { value: LN, enumerable: false });
    mods.push(entry);
  }
  items.turrets[arenaId] = { rscId, rscIndex: V(w.v.index), file, modifications: mods };
}

// ---- per-turret derived mechanics numbers that the spec relies on ----
function addDerived(id, fn) { for (const m of items.turrets[id].modifications) Object.assign(m.derived, fn(m)); }
addDerived('railgun', (m) => ({ chargeMs: m.shotsData.specialEntity.chargingTimeMsec, pierceCoeff: m.shotsData.specialEntity.weakeningCoeff }));
addDerived('thunder', (m) => ({ splashImpulseNs: round(m.shotsData.specialEntity.impactForce * IMPULSE_NS_PER_POINT, 3),
  splashFalloffAtEdge: m.shotsData.specialEntity.minSplashDamagePercent / 100 }));
addDerived('shaft', (m) => {
  const s = m.shotsData.specialEntity;
  return {
    aimingImpulseNs: round(s.aimingImpact * IMPULSE_NS_PER_POINT, 3),
    fullDrainS: round(s.max_energy / s.discharge_rate, 4),
    fullRechargeS: round(s.max_energy / s.charge_rate, 4),
    quickShotRefillS: round(s.fastShotEnergy / s.charge_rate, 4),
    turretMaxSpeedAimingRadS: round(s.horizontal_targeting_speed * s.targetingAcceleration, 6),
    turretMaxSpeedActivationRadS: round(s.horizontal_targeting_speed * m.physics.turretTurnAccelerationRadS2, 6),
    holdThresholdMs: 200,
    aimMaxDamage: m.displayProperties.SHAFT_AIMING_MODE_MAX_DAMAGE,
  };
});
for (const id of ['firebird', 'freeze']) addDerived(id, (m) => {
  const s = m.shotsData.specialEntity;
  return { fireTimeS: round(s.energyCapacity / s.energyDischargeSpeed, 4), fullRechargeS: round(s.energyCapacity / s.energyRechargeSpeed, 4),
    ticksPerFullCharge: Math.floor(1000 * s.energyCapacity / (s.energyDischargeSpeed * s.tickIntervalMsec) + 1e-9),
    coneHalfAngleRad: round((s.coneAngle ?? s.damageAreaConeAngle) / 2, 9),
    rangeM: s.range ?? s.damageAreaRange };
});
addDerived('ricochet', (m) => {
  const s = m.shotsData.specialEntity;
  return { shotsPerFullPool: round(s.energyCapacity / s.energyPerShot, 4), refillPerShotS: round(s.energyPerShot / s.energyRechargeSpeed, 4),
    fullRechargeS: round(s.energyCapacity / s.energyRechargeSpeed, 4) };
});
addDerived('isida', (m) => {
  const s = m.shotsData.specialEntity;
  return { beamTimeS: round(s.capacity / s.dischargeDamageRate, 4), fullRechargeS: round(s.capacity / s.chargeRate, 4),
    ticksPerFullCharge: Math.floor(1000 * s.capacity / (s.dischargeDamageRate * s.checkPeriodMsec) + 1e-9),
    coneHalfAngleRad: round(s.coneAngle / 2, 9), selfHealPercent: m.displayProperties.ISIS_SELF_HEALING_PERCENT };
});
addDerived('smoky', (m) => ({ critChancePercent: m.displayProperties.CRITICAL_HIT_CHANCE, critDamageBonusPercent: m.displayProperties.CRITICAL_HIT_DAMAGE,
  critMultiplier: round(1 + m.displayProperties.CRITICAL_HIT_DAMAGE / 100, 4) }));
addDerived('twins', (m) => ({ shellFlightLimitM: m.shotsData.minDamageRadiusM }));

// ---------- hulls ----------
for (const h of HULLS) {
  const file = `H/${h}.json`;
  const hj = load(`garage/items/hulls/default/${h}.json`);
  const mods = [];
  for (let m = 0; m < 4; m++) {
    const mo = hj.v.modifications.v[String(m)].v;
    const p = mo.physics.v;
    const props = flattenProps(mo.properties, file);
    const display = {}; for (const k of Object.keys(props)) display[k] = props[k].value;
    const deg = (x) => round(x * 180 / Math.PI, 4);
    const physics = {
      speedMS: V(p.speed),
      turnSpeedRadS: V(p.turnSpeed), turnSpeedDegS: deg(V(p.turnSpeed)),
      accelerationMS2: V(p.acceleration),
      reverseAccelerationMS2: V(p.reverseAcceleration),
      sideAccelerationMS2: V(p.sideAcceleration),
      turnAccelerationRadS2: V(p.turnAcceleration), turnAccelerationDegS2: deg(V(p.turnAcceleration)),
      reverseTurnAccelerationRadS2: V(p.reverseTurnAcceleration), reverseTurnAccelerationDegS2: deg(V(p.reverseTurnAcceleration)),
      dampingNsPerM: V(p.damping),
      massKg: V(p.mass),
      powerDisplayOnly: V(p.power),
    };
    const displayMismatches = [];
    if (display.HULL_ARMOR !== undefined && display.HULL_ARMOR !== V(mo.maxHealth)) displayMismatches.push({ field: 'maxHealth', server: V(mo.maxHealth), display: display.HULL_ARMOR, cite: props.HULL_ARMOR.cite });
    if (display.HULL_SPEED !== undefined && Math.abs(display.HULL_SPEED - physics.speedMS) > 1e-9) displayMismatches.push({ field: 'speed', server: physics.speedMS, display: display.HULL_SPEED, cite: props.HULL_SPEED.cite });
    if (display.HULL_MASS !== undefined && display.HULL_MASS !== physics.massKg) displayMismatches.push({ field: 'mass', server: physics.massKg, display: display.HULL_MASS, cite: props.HULL_MASS.cite });
    const HL = { rank: L(mo.rank), price: L(mo.price), maxHealth: L(mo.maxHealth) }; for (const k of Object.keys(p)) HL["p:" + k] = L(p[k]); for (const k of Object.keys(props)) HL["prop:" + k] = Number(props[k].cite.split(":").pop());
    const hentry = ({
      mod: m,
      rank: V(mo.rank), rankId: rankId(V(mo.rank)), price: V(mo.price),
      maxHealth: V(mo.maxHealth),
      physics,
      displayProperties: display,
      garageTable: garageTable(mo.properties, file),
      displayMismatches,
      cite: {
        rankPrice: `${file}:${L(mo.rank)}-${L(mo.price)}`, rankId: rankCite(V(mo.rank)),
        maxHealth: at(file, mo.maxHealth),
        physics: span(file, mo.physics),
        displayProperties: span(file, mo.properties),
      },
    });
    Object.defineProperty(hentry, "_lines", { value: HL, enumerable: false });
    mods.push(hentry);
  }
  items.hulls[h] = { rscIndex: V(hj.v.index), file, modifications: mods };
}

// ---------- per-turret usage notes (which physics fields RSC actually consumes) ----------
const USAGE = {
  smoky: 'impactForce pushes the target (x weakening(t)); kickback = shooter recoil at the barrel origin (AS/alternativa/tanks/models/weapon/smoky/Fiwyge.as:126,133-137)',
  firebird: 'impactForce/kickback NOT used: stream weapons apply no force (no addWorldForceScaled/tyvedyz in obfuscation/vynoq, qef); Arena impulse = 0',
  twins: 'impactForce x weakening(travelled) pushes the target (AS/obfuscation/venu/Qeg.as:91-101); kickback = recoil at the muzzle (Duq.as:143-159)',
  railgun: 'impactForce x weakeningCoeff^i per pierced target (AS/obfuscation/zoniseg/Gyly.as:182-196); kickback = recoil at the muzzle (Gyly.as:163)',
  isida: 'impactForce/kickback NOT used: no force anywhere in obfuscation/beteg; Arena impulse = 0',
  thunder: 'impactForce x weakening(t) on the direct target; specialEntity.impactForce x weakening(t) x splashFalloff(d) radial on splash victims (AS/obfuscation/buzoduhe/Lyfiqok.as:45,82-84); kickback = recoil at the barrel origin (AS/obfuscation/jihadufef/Masevyfe.as:139)',
  freeze: 'impactForce/kickback NOT used: stream weapon, no force (obfuscation/dozas, vynoq); Arena impulse = 0',
  ricochet: 'impactForce x weakening(path) along the current shell direction (AS/obfuscation/fatik/Pizafi.as:334-342); kickback = recoil at the muzzle (Docokesy.as:165,178-181)',
  shaft: 'impactForce = quick-shot push AND the recoil of both shots (WeaponForces(aimingImpact*5e6, commonImpact), AS/alternativa/tanks/models/weapon/shaft/Fofewago.as:185); kickback NOT used; aimed push = impactForce + (aimingImpact - impactForce) * used/max_energy (Hora.as:671-675)',
};
for (const id of Object.keys(USAGE)) items.turrets[id].physicsUsage = USAGE[id];

// ---------- engine / chassis / targeting constants (all cited to the decompiled RSC client unless K/) ----------
const c = (value, unit, cite, note) => (note ? { value, unit, cite, note } : { value, unit, cite });
items.constants = {
  engine: {
    worldUnitPerMetre: c(100, 'cm per m', 'AS/alternativa/tanks/battle/BattleUtils.as:29,42-45', 'toClientScale; JSON linear values are metres'),
    physicsStepMs: c(33, 'ms', 'AS/alternativa/tanks/battle/BattleRunner.as:28'),
    physicsStepS: c(0.033, 's', 'AS/alternativa/tanks/battle/BattleRunner.as:30'),
    baseImpactForce: c(5000000, 'kg*cm/s^2 per point', 'AS/alternativa/tanks/models/weapon/WeaponConst.as:9'),
    impulseNsPerPoint: c(1650, 'N*s per point', 'derived: WeaponConst.as:9 x BattleRunner.as:30 x 0.01'),
    gravityFromMap: c('map gravity / 100', 'm/s^2', 'AS/obfuscation/kyre/Ziki.as:32; D/maps/<map>/<theme>.json:17', '1000 on 163 map files -> 10 m/s^2'),
  },
  chassis: {
    raysPerTrack: c(5, 'count', 'AS/alternativa/tanks/battle/objects/tank/Nun.as:8'),
    rayOriginAboveBoxBottomM: c(0.10, 'm', 'AS/alternativa/tanks/battle/objects/tank/Nun.as:6'),
    maxSlopeRad: c(Math.PI / 3, 'rad', 'AS/alternativa/tanks/battle/objects/tank/Nun.as:10', 'ground gate normal.up > cos(pi/3) = 0.5 (AS/obfuscation/zuhelo/Tezy.as:78-81)'),
    maxRayLengthM: c(0.50, 'm', 'AS/obfuscation/zuhelo/Karysud.as:6'),
    nominalRayLengthM: c(0.25, 'm', 'AS/obfuscation/zuhelo/Karysud.as:8'),
    defaultDamping: c(1250, 'N per m/s', 'AS/obfuscation/zuhelo/Karysud.as:12', 'always overwritten by the hull damping at tank creation (TankModel.as:1421)'),
    trackHalfWidth: c('0.5 * (meshWidth - 0.40)', 'm', 'AS/obfuscation/zuhelo/Havyra.as:75-77', 'no minimum'),
    raySpreadFractionOfLength: c(0.8, 'fraction', 'AS/obfuscation/zuhelo/Havyra.as:74'),
    springStiffness: c('|g| * mass / (2 * 5 * (0.50 - 0.25))', 'N/m', 'AS/obfuscation/zuhelo/Havyra.as:134-138'),
    minDriveAccelerationMS2: c(4, 'm/s^2', 'AS/obfuscation/zuhelo/Havyra.as:15', '400 cm/s^2'),
    driveForce: c('(dv/dt) * m * (n + 0.21*(20 - n)) / 10', 'N', 'AS/obfuscation/zuhelo/Havyra.as:277-279'),
    tractionFadeStartRad: c(Math.PI / 4, 'rad', 'AS/obfuscation/zuhelo/Havyra.as:190-203'),
    tractionFadeEndRad: c(Math.PI / 3, 'rad', 'AS/obfuscation/zuhelo/Havyra.as:190-203'),
    turnReleaseBrake: c('turnAcceleration', '-', 'AS/obfuscation/zuhelo/Havyra.as:244,296-303; p-code pass1_pcode/.../Havyra.pcode:1499-1502,1832'),
    speedCapSmootherRiseFallMS2: c([1, 10], 'm/s^2', 'AS/alternativa/tanks/battle/objects/tank/Tank.as:244', 'Myba(100,1000,0,0) cm/s^2'),
    turnCapSmootherRiseFallRadS2: c([0.3, 10], 'rad/s^2', 'AS/alternativa/tanks/battle/objects/tank/Tank.as:245'),
    turretSpeedSmootherRiseFallRadS2: c([0.3, 10], 'rad/s^2', 'AS/obfuscation/garud/Rib.as:50', 'setTankSpec always resets it immediately (TankModel.as:1412)'),
    linearDampingPerStep: c(0.997, 'factor per 33 ms', 'AS/alternativa/physics/Body.as:17'),
    rotationalDampingPerStep: c(0.997, 'factor per 33 ms', 'AS/alternativa/physics/Body.as:19'),
    maxVerticalSpeedMS: c(15, 'm/s', 'AS/alternativa/physics/Body.as:21'),
    maxVerticalRisePerStepMS: c(6, 'm/s per 33 ms', 'AS/alternativa/physics/Body.as:69'),
    minVerticalAccelerationMS2: c(-11, 'm/s^2', 'AS/alternativa/physics/Body.as:71'),
    maxAngularSpeedRadS: c(10, 'rad/s', 'AS/alternativa/physics/Body.as:411-414'),
    hullUpSpeedLimitMS: c(2, 'm/s', 'AS/obfuscation/kyre/Ziki.as:17'),
    collisionIterations: c(4, 'count', 'AS/obfuscation/kyre/Ziki.as:34'),
    contactIterations: c(4, 'count', 'AS/obfuscation/kyre/Ziki.as:35'),
    allowedPenetrationM: c(0.05, 'm', 'AS/obfuscation/kyre/Ziki.as:36'),
    penetrationCorrection: c('0.7 * min(pen - 0.05, 0.10) / dt', 'm/s', 'AS/alternativa/physics/PhysicsScene.as:19-21; AS/alternativa/physics/ShapeContact.as:198-231'),
    tankBoxFriction: c(0.2, '-', 'AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:16'),
    upperCentralMapBoxFriction: c(1.0, '-', 'AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:14'),
    mapGeometryFriction: c(1.0, '-', 'AS/obfuscation/raryzuzif/Wywowema.as:14'),
    centralBoxLengthFraction: c(0.82, 'fraction', 'AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:30'),
    soaringProbeM: c(0.125, 'm', 'AS/obfuscation/kyre/Kysusufyk.as:18'),
    tankBoxHeight: c('meshHeight - 0.15', 'm', 'AS/alternativa/tanks/battle/objects/tank/Tank.as:502-507'),
    corpseSolidMs: c(3000, 'ms', 'AS/alternativa/tanks/models/tank/TankModel.as:1094,1098; AS/alternativa/tanks/models/tank/spawn/Nava.as:54-63', 'Arena ports it: wrecks are solid for 3 000 ms (owner decision O-R5, 2026-10-18)'),
    remotePacketBlend: c(0.5, 'fraction', 'AS/alternativa/tanks/models/tank/TankModel.as:878-892'),
    remoteVisualSmoother: c(0.3, 'fraction per frame', 'AS/alternativa/tanks/battle/objects/tank/Fufyzyky.as:18', 'pi/10.4719'),
    turnOverM22: c(0.22, '-', 'AS/alternativa/tanks/battle/BattleUtils.as:35'),
    // The ten constants below were added by the spec checker (docs/RSC_PORT_SPEC.md §5.2).
    oneTrackTurnCapFactor: c(0.5, 'factor', 'AS/obfuscation/zuhelo/Havyra.as:290-294,316', 'turn cap halved while one track has no ray hit'),
    antiCreepMinHitsPerTrack: c(2, 'count', 'AS/obfuscation/zuhelo/Havyra.as:471', 'gavime >> 1 with 5 rays per track'),
    antiCreepGravityUpFraction: c(Math.SQRT1_2, 'fraction of |g|', 'AS/obfuscation/zuhelo/Havyra.as:475-483', 'force (up*(g.up) - g)*m when |g.up| > sqrt(1/2)*|g|'),
    hullUpWeaponAllowance: c('(sum of hit forces . up) * invMass * 0.033 s = (sum of hit impulses . up) / mass; ignored below 2 m/s', 'm/s', 'AS/obfuscation/kyre/Ziki.as:129-135', 'Arena keeps impulse/dt (Godot step) in _addition_forces_sum, so it must multiply by its own dt, not 0.033 (spec §1.6)'),
    slipperyMode: c('friction 0 against immovable (static) shapes while no suspension ray hits static ground and the tank is soaring', '-', 'AS/alternativa/tanks/battle/objects/tank/Tank.as:1035; AS/alternativa/physics/ShapeContact.as:107-110'),
    spawnLiftM: c(2, 'm', 'K/battles/BattleTank.kt:266', 'server spawn z + 200 cm; Arena keeps its own spawn rule'),
    driveSignDeadZoneMS2: c(0.001, 'm/s^2', 'AS/obfuscation/zuhelo/Havyra.as:275; AS/alternativa/tanks/utils/MathUtils.as:114-125', 'numberSign(a, 0.1 cm/s^2) used with the 4 m/s^2 minimum demand'),
    centralBoxHeightFraction: c(0.75, 'fraction of the tank-box height h', 'AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:74,81'),
    restitution: c(0, '-', 'AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:14,16; AS/alternativa/physics/PhysicsMaterial.as:12-16', 'PhysicsMaterial(restitution, friction)'),
    turnOverPollMs: c(100, 'ms', 'AS/obfuscation/gyny/TankTurnOverModel.as:28'),
  },
  targeting: {
    sectorRaysPerInterval: c(16, 'count', 'AS/obfuscation/reniril/Wit.as:14'),
    evaluatorBase: c(1000, '-', 'AS/alternativa/tanks/models/battle/battlefield/CommonTargetEvaluatorConst.as:6'),
    evaluatorDistanceWeight: c(0.65, '-', 'AS/alternativa/tanks/models/battle/battlefield/CommonTargetEvaluatorConst.as:8'),
    evaluatorAngleWeight: c(0.35, '-', 'AS/obfuscation/mujusaqim/Lib.as:41 (1 - 0.65)'),
    ctfFlagCarrierBonusCommon: c(5, '-', 'AS/obfuscation/mujusaqim/Lib.as:13'),
    railgunPriorityDistanceM: c(100, 'm', 'AS/obfuscation/zima/Rarimequ.as:19', '10000 cm'),
    railgunCommonMix: c(0.000001, '-', 'AS/obfuscation/zima/Rarimequ.as:17'),
    railgunCtfFlagCarrierPriority: c(10, '-', 'AS/obfuscation/mujusaqim/Nodof.as:34'),
    maxDistanceSmokyThunderM: c(10000, 'm', 'AS/alternativa/tanks/models/weapon/smoky/Riqicuso.as:49; AS/obfuscation/jihadufef/Mihadiwo.as:47', '1e6 cm'),
    maxDistanceRailgunShaftM: c(1e8, 'm', 'AS/alternativa/tanks/models/weapons/targeting/Mybuwine.as:12; AS/alternativa/tanks/models/weapon/shaft/Fofewago.as:58,184', '1e10 cm'),
    marginalColliderHalfWidthM: c(0.065, 'm', 'AS/alternativa/tanks/models/weapon/shared/Zicoha.as:17'),
    shotFromMuzzleDotThreshold: c(0.9999, '-', 'AS/obfuscation/kajiz/Vopefow.as:19'),
  },
  shells: {
    twinsRadialRays: c(8, 'count', 'AS/obfuscation/facod/Jybawabaz.as:244-247'),
    radialAngleStepRad: c(2 * Math.PI / 8, 'rad', 'AS/obfuscation/facod/Jybawabaz.as:45'),
    ricochetRadialRays: c(6, 'count', 'AS/obfuscation/fatik/Pizafi.as:43,428-431', 'with the 2pi/8 step: covers 0..225 deg only (engine quirk)'),
    staticImpactPullbackM: c(0.01, 'm', 'AS/obfuscation/facod/Jybawabaz.as:181; AS/obfuscation/facod/Fiwugowyr.as:44'),
    ricochetShellBounceEscapeM: c(0.001, 'm', 'AS/obfuscation/fatik/Pizafi.as:218'),
    ricochetFanBounceEscapeM: c(0.005, 'm', 'AS/obfuscation/fatik/Bakybyb.as:147'),
    ricochetDirectHitBonus: c(2, '-', 'AS/obfuscation/fatik/Fujujys.as:22'),
    ricochetCtfFlagCarrierBonus: c(3, '-', 'AS/obfuscation/fatik/Kadiwitu.as:12'),
    ricochetDirectionQuantisation: c(32767, '-', 'AS/obfuscation/fatik/Fugorybo.as:47-55'),
  },
  stream: {
    coneRaysPerHalfPlane: c(5, 'count', 'AS/obfuscation/jete/Fodehuqym.as:6'),
    coneHalfPlanes: c(6, 'count', 'AS/obfuscation/jete/Fodehuqym.as:8', '1 + 6*2*5 = 61 rays'),
    coneApexFractionOfBarrel: c(0.3, 'fraction', 'AS/obfuscation/vynoq/Luzim.as:24'),
    coneReach: c('range + 0.7 * barrelLength', 'm', 'AS/alternativa/tanks/models/weapon/shared/Hebesed.as:79'),
  },
  isida: {
    gridSize: c(11, 'count', 'AS/obfuscation/tyhyzah/Ryryvigep.as:11', '81 of the 11x11 directions fall inside the 10 deg half cone'),
    targetResendMs: c(250, 'ms', 'AS/obfuscation/beteg/Futybywil.as:35'),
    evaluatorWeight: c(0.0001, '-', 'AS/obfuscation/tyhyzah/Dyn.as:17'),
    distanceBaseOffsetM: c(0.5, 'm', 'AS/obfuscation/tyhyzah/Dyn.as:19', 'maxDist = radius - 0.5 m'),
    currentTargetBonus: c(100, '-', 'AS/obfuscation/tyhyzah/Dyn.as:21'),
    lockedDirectionBonus: c(10, '-', 'AS/obfuscation/tyhyzah/Ryryvigep.as:73'),
    teamBase: c({ allyFullHealth: 1, allyHurt: 3, burningBonus: 5, frozenBonus: 4, enemy: 2 }, '-', 'AS/obfuscation/qasa/Mowupime.as:26-44'),
  },
  shaft: {
    holdThresholdMs: c(200, 'ms', 'AS/alternativa/tanks/models/weapon/shaft/Hora.as:81'),
    mouseYawFreedomRad: c(15 * Math.PI / 180, 'rad', 'AS/obfuscation/gur/Wonesegy.as:32-34'),
    aimedHitAdvanceM: c(0.001, 'm', 'AS/alternativa/tanks/models/weapon/shaft/Hora.as:518'),
  },
  thunder: {
    hitPointNormalOffsetM: c(0.01, 'm', 'AS/obfuscation/jihadufef/Masevyfe.as:63-66,144'),
    splashLosProbeFractionOfHalfLength: c(0.75, 'fraction', 'AS/obfuscation/buzoduhe/Lyfiqok.as:92-107'),
  },
  serverRsc: {
    damageRoll: c('clamp(N((a+b)/2, (b-a)/6), a, b)', 'HP', 'K/extensions/Random.kt:6-10'),
    weakening: c('1 if d<=from; min if d>=to; min + (to-d)(1-min)/(to-from)', '-', 'K/battles/DamageCalculator.kt:64-76'),
    doubleDamage: c(2.0, 'factor', 'K/battles/DamageProcessor.kt:77-81'),
    doubleArmorDivisor: c(2.0, 'divisor', 'K/battles/DamageProcessor.kt:83-85'),
    selfDamageEnabledDefault: c(true, '-', 'K/battles/BattleProperty.kt:11'),
    friendlyFireDefault: c(false, '-', 'K/battles/BattleProperty.kt:10'),
    firebirdHitTemperature: c(0.7, '-', 'K/battles/weapons/FlamethrowerWeaponHandler.kt:32,48-49'),
    firebirdStopTemperature: c(0, '-', 'K/battles/weapons/FlamethrowerWeaponHandler.kt:62,81'),
    freezeSlowFactor: c(0.3, 'factor on speed, turnSpeed, turretRotationSpeed', 'K/battles/weapons/FreezeWeaponHandler.kt:29-47,75'),
    freezeHitTemperature: c(-0.8, '-', 'K/battles/weapons/FreezeWeaponHandler.kt:77'),
    freezeRestoreDelayMs: c(3500, 'ms after the shooter stops', 'K/battles/weapons/FreezeWeaponHandler.kt:91,97'),
    freezeThawSchedule: c([[-0.6, 500], [-0.3, 1000], [0, 1500]], '[temperature, sequential delay ms] after the restore', 'K/battles/weapons/FreezeWeaponHandler.kt:122-126'),
    smokyServerCrit: c({ chancePercent: 50, multiplier: 2.0, neverTwiceInARow: true }, '-', 'K/battles/weapons/SmokyWeaponHandler.kt:18,44-57', 'RSC server literal; Arena ports it (O-R2, 2026-10-18)'),
    shaftServerEchoImpact: c(5.0, 'points', 'K/battles/weapons/ShaftWeaponHandler.kt:53,72', 'RSC server placeholder; spec O-W6'),
    nitroSpeedFactor: c(1.3, 'factor', 'K/battles/effect/NitroEffect.kt:13,25-39', 'supplies are out of scope here'),
  },
};

// ---------- the defaults docs/RSC_PORT_SPEC.md adopts where the reference has two answers or none ----------
items.arenaDefaults = {
  note: 'Each entry names its spec decision id (§0.5 D*, §8 O-*/A-*). Change the spec first, then this block.',
  impulseNsPerPointRscTurrets: { value: 1650, id: 'A-1' },
  impulseNsPerPointHammerVulcan: { value: 1500, id: 'D3 (unchanged TankiVerse scale)' },
  damageRoll: { value: 'gaussian: clamp(N((a+b)/2, (b-a)/6), a, b)', id: 'O-G2' },
  weakeningDistance: { value: 'client-reported hit distance (barrel->hit, shell travel, ricochet path), sanity-checked against server poses', id: 'O-G3, A-10' },
  knockbackAuthority: { value: 'server battle.damaged.impulse computed with the RSC per-weapon formula and direction', id: 'O-G1' },
  smokyCrit: { value: 'RSC server: 50 % chance, x2, never twice in a row per shooter, reset each life, a teammate hit consumes it (K/battles/weapons/SmokyWeaponHandler.kt:44-57)', id: 'O-R2 (replaces O-W1)' },
  thunderSplashDamage: { value: 'roll_j * W(d_shot) * S(d_j); impulse specialEntity.impactForce * W(d_shot) * S(d_j) radial', id: 'O-W2, A-4' },
  railgunPierceDamage: { value: 'independent roll_i * weakeningCoeff^i; impulse impactForce * weakeningCoeff^i', id: 'O-W3, A-5' },
  shaftDamage: { value: 'quick = roll; aimed = roll + (SHAFT_AIMING_MODE_MAX_DAMAGE - roll) * f, f = clamp(aimTime * discharge_rate / max_energy, 0, 1)', id: 'O-W4, A-3' },
  shaftAimingTurretSpeed: { value: 'horizontal_targeting_speed * targetingAcceleration', id: 'O-W5' },
  shaftVictimImpulse: { value: 'quick = impactForce; aimed = impactForce + (aimingImpact - impactForce) * f', id: 'O-W6' },
  isidaDamageTickMs: { value: 500, id: 'O-W7' },
  isidaAmounts: { value: 'enemy damage.fixed per tick; ally heal = damage.heal.fixed; self-heal = damage.fixed * ISIS_SELF_HEALING_PERCENT/100', id: 'O-W8' },
  streamDamage: { value: 'damage.fixed per 500 ms tick * W(d), firebird and freeze', id: 'O-W9' },
  firebirdAfterburn: { value: 'none', id: 'O-W10, O-R3' },
  freezeSlow: { value: 'x0.3 on hull max speed, hull max turn speed and turret max speed while any freezer holds the victim; restore 3.5 s after the last one stops; temperature -0.8 then -0.6/-0.3/0', id: 'O-W11, A-7, A-8' },
  ricochetM0MinDamage: { value: 159, id: 'O-W12' },
  ricochetRadialRing: { value: '6 rays at the 2pi/8 step (verbatim quirk)', id: 'O-W13' },
  shellRangeEnd: { value: 'twins: dies when travelled > limit after the step; ricochet: checked at the step start', id: 'O-W14' },
  maxTargetingDistanceM: { value: 1000, id: 'O-W15' },
  missingPhysicsBlock: { value: 'P-PHYS (see policies.missingPhysicsBlock)', id: 'O-W16, A-9' },
  turnReleaseBrake: { value: 'turnAcceleration (owner wall exception kept)', id: 'O-C1' },
  wrecks: { value: 'solid, rideable, blocking weapon rays and shells for 3 000 ms with the 0.5 s alpha fade; death kick +5 m/s', id: 'O-R5 (replaces O-C2)' },
  slipperyMode: { value: 'ported', id: 'O-C3' },
  remoteRiding: { value: 'pose-stream remotes with analytic ray-vs-box support (spec §6 R1-R5); carrier-relative stream optional', id: 'O-C4, O-C5' },
  railgunAutoAim: { value: 'RSC 6 deg up / 9 deg down (SD:364,363), no horizontal assist', id: 'O-R4' },
  microUpgrades: { value: 'none on the 16 RSC items; no M3+ rows', id: 'O-R1' },
};

module.exports = items;
if (require.main === module) {
  fs.writeFileSync(OUT, JSON.stringify(items, null, 2) + '\n');
  console.log('wrote', OUT, fs.statSync(OUT).size, 'bytes');
}
