// Generates the Arena catalogs of the nine RSC turrets and seven RSC hulls from rsc_items.json
// (docs/RSC_PORT_SPEC.md §2, §5, §4.10; decisions D1-D5):
//
//   server/src/Arena.Server/Garage/GarageCatalog.Rsc.g.cs   turret and hull modification rows for GarageCatalog
//   client/game/scenes/battle/weapons/weapon_catalog_rsc.gd       turret rows (WeaponStats fields + extras) for WeaponCatalog
//
// Both outputs are data only. Which RSC value feeds which Arena field, and why, is written down here (the tables
// below) and in the hand-written readers (GarageCatalog.cs, weapon_catalog.gd). Every row is the RSC data verbatim
// (corrections C1-C6, policy P-PHYS; docs/RSC_PORT_SPEC.md §0.5-§0.6, D6) and carries the RSC citations rsc_items.json
// holds for it. The owner's 2026-10-22 ProTLVK Firebird/Freeze acceleration profile below is applied after extraction.
// Hammer, vulcan and the striker are not RSC turrets and are not generated (D3). rsc_items.json holds the RSC items' four
// modifications; the owner's 2026-10-25 progression (server/tools/progression/m4_progression.json, derive_m4.js) re-gates
// M2/M3 and adds a fifth row, M4, to every item. O-R1 (no "M3+" row) still holds: M4 is a modification, not a micro-upgrade.
//
// Usage: node generate_catalogs.js            (writes both files)
//        node generate_catalogs.js --check    (exits 1 when either file on disk differs from what it would write)
'use strict';
const fs = require('fs');
const path = require('path');

const HERE = __dirname;
const ITEMS_FILE = path.join(HERE, 'rsc_items.json');
const CS_OUT = path.resolve(HERE, '..', '..', 'src', 'Arena.Server', 'Garage', 'GarageCatalog.Rsc.g.cs');
const GD_OUT = path.resolve(HERE, '..', '..', '..', 'client', 'game', 'scenes', 'battle', 'weapons', 'weapon_catalog_rsc.gd');

const PROGRESSION_FILE = path.resolve(HERE, '..', 'progression', 'm4_progression.json');

const items = JSON.parse(fs.readFileSync(ITEMS_FILE, 'utf8'));
const progression = JSON.parse(fs.readFileSync(PROGRESSION_FILE, 'utf8'));

// The nine RSC turrets in garage order (GarageCatalog.BuildDefaultItems) and the seven hulls.
const TURRETS = ['smoky', 'firebird', 'twins', 'railgun', 'isida', 'thunder', 'freeze', 'ricochet', 'shaft'];
const HULLS = ['wasp', 'hornet', 'hunter', 'viking', 'dictator', 'titan', 'mammoth'];

// Owner-selected ProTLVK turret movement (2026-10-22), M0..M3 in degrees/s²; M4's is m4_progression.json protlvkTurnAccelerationDeg.
// protlvk-bin-main/data/weapons.json: flamethrower :464,486,508,530; freeze :557,578,599,620.
// Keep the reference JSON and maximum turn speeds intact; emit the same acceleration for client, server and bots.
const STREAM_TURN_ACCELERATION_DEG = {
  firebird: [169.5, 190.1, 210.7, 237.2],
  freeze: [197.9, 218.7, 239.5, 254.3],
};

function turretTurnAcceleration(id, m) {
  const degrees = streamTurnDegrees(id, m);
  return degrees === undefined ? m.physics.turretTurnAccelerationRadS2 : degrees * Math.PI / 180;
}

function streamTurnDegrees(id, m) {
  if (!STREAM_TURN_ACCELERATION_DEG[id]) return undefined;
  return m.mod === 4 ? m.protlvkTurnAccelerationDeg : STREAM_TURN_ACCELERATION_DEG[id][m.mod];
}

function motionNote(id, m) {
  const degrees = streamTurnDegrees(id, m);
  return degrees === undefined ? '' : `; ProTLVK weapons.json (owner 2026-10-22): turn acceleration ${degrees} deg/s²`;
}

// Per-turret extras for the client rows: [extras key, where the value comes from]. 'se' = shots-data
// special_entity (the key verbatim, BC:316-437 is where the RSC client reads it); 'derived' = rsc_items.json's derived
// copy of a garage display property (P-DATA, spec §0.6) under a camelCase name, checked equal to the property it copies
// (DERIVED_SOURCE); 'heal' = damage.heal.fixed. Keys the RSC client never reads are left out
// (spec §1.2: shaft's elevation_angle_up/down, fadeInTimeMs, laserPointer*Color, locallyVisible; and the visual
// reticleImageId).
const EXTRAS = {
  smoky: [['critChancePercent', 'derived'], ['critDamageBonusPercent', 'derived']],
  firebird: ['coneAngle', 'range', 'energyCapacity', 'energyDischargeSpeed', 'energyRechargeSpeed', 'tickIntervalMsec'].map((k) => [k, 'se']),
  twins: ['distance', 'shellRadius', 'speed'].map((k) => [k, 'se']),
  railgun: ['chargingTimeMsec', 'weakeningCoeff'].map((k) => [k, 'se']),
  isida: [...['coneAngle', 'capacity', 'chargeRate', 'checkPeriodMsec', 'dischargeIdleRate', 'dischargeDamageRate',
    'dischargeHealingRate', 'radius'].map((k) => [k, 'se']), ['healFixed', 'heal'], ['selfHealPercent', 'derived']],
  thunder: ['impactForce', 'radiusOfMaxSplashDamage', 'minSplashDamagePercent', 'splashDamageRadius'].map((k) => [k, 'se']),
  freeze: ['damageAreaConeAngle', 'damageAreaRange', 'energyCapacity', 'energyRechargeSpeed', 'energyDischargeSpeed',
    'tickIntervalMsec'].map((k) => [k, 'se']),
  ricochet: ['energyCapacity', 'energyPerShot', 'energyRechargeSpeed', 'maxRicochetCount', 'shotDistance', 'shellRadius',
    'shellSpeed'].map((k) => [k, 'se']),
  shaft: [...['max_energy', 'charge_rate', 'discharge_rate', 'vertical_targeting_speed', 'horizontal_targeting_speed',
    'initial_fov', 'minimum_fov', 'shrubs_hiding_radius_min', 'shrubs_hiding_radius_max', 'afterShotPause',
    'aimingImpact', 'fastShotEnergy', 'minAimedShotEnergy', 'rotationCoeffKmin', 'rotationCoeffT1', 'rotationCoeffT2',
    'targetingAcceleration', 'targetingTransitionTime'].map((k) => [k, 'se']), ['aimMaxDamage', 'derived']],
};

// The garage display property each 'derived' extras key copies (rsc_items.json derived block, extract_rsc.js).
const DERIVED_SOURCE = {
  critChancePercent: 'CRITICAL_HIT_CHANCE',
  critDamageBonusPercent: 'CRITICAL_HIT_DAMAGE',
  selfHealPercent: 'ISIS_SELF_HEALING_PERCENT',
  aimMaxDamage: 'SHAFT_AIMING_MODE_MAX_DAMAGE',
};

// The server's range check per turret (TurretMechanics.RangeM): the reach the RSC client itself uses.
const RANGE_SOURCE = {
  firebird: ['se', 'range', 'BC:393-402 coneAngle/range; O/qef/Puge.as:69-74'],
  freeze: ['se', 'damageAreaRange', 'BC:403-412; O/dozas/Zeqyfypoj.as:69-75'],
  isida: ['se', 'radius', 'BC:413-426; O/beteg/Vatejataj.as:65-70'],
  ricochet: ['se', 'shotDistance', 'O/fatik/Pizafi.as:127-131'],
  twins: ['sd', 'minDamageRadiusM', 'flight limit O/venu/Qeg.as:86-89'],
};
// The server's tick period per turret (TurretMechanics.TickMs).
const TICK_SOURCE = { firebird: 'tickIntervalMsec', freeze: 'tickIntervalMsec', isida: 'checkPeriodMsec' };

function fail(message) {
  throw new Error('generate_catalogs: ' + message);
}

// rsc_items.json is written by extract_rsc.js alone (D6): exactly M0..M3 per item, and no key a balance applier used to add.
for (const [kind, ids] of [['turrets', TURRETS], ['hulls', HULLS]]) {
  for (const id of ids) {
    const mods = items[kind][id].modifications;
    if (mods.length !== 4) fail(`${id}: ${mods.length} modifications, expected 4 (re-run extract_rsc.js)`);
    for (const m of mods) {
      for (const key of ['plus', 'balance', 'balance2018', 'balanceBase']) {
        if (key in m) fail(`${id} m${m.mod}: rsc_items.json carries "${key}" (re-run extract_rsc.js)`);
      }
    }
  }
}

// The owner's M0..M4 progression (derive_m4.js): rsc_items.json's rows re-gated, plus the derived M4 row. The M4 row
// reuses the M3 mount, so the client draws M3 art for it.
for (const [kind, ids] of [['turrets', TURRETS], ['hulls', HULLS]]) {
  for (const id of ids) {
    const p = progression.items[id];
    if (!p || !p.m4 || p.ranks.length !== 5) fail(`${id}: no M0..M4 progression in m4_progression.json (run derive_m4.js)`);
    const mods = items[kind][id].modifications;
    mods.forEach((m, level) => {
      if (p.oldRanks[level] !== m.rankId) fail(`${id} m${level}: m4_progression.json is stale (run derive_m4.js)`);
      if (p.ranks[level] !== m.rankId) {
        m.cite = { ...m.cite, rankId: `m4_progression.json (owner 2026-11-05 rebalance; RSC gated it at ${m.rankId})` };
        m.rankId = p.ranks[level];
      }
    });
    mods.push({ ...p.m4, cite: { ...p.m4.cite, rankId: 'm4_progression.json (owner 2026-11-05 rebalance)', rankPrice: 'm4_progression.json priceRule' } });
  }
}

// Shortest round-trip number text, valid in both C# and GDScript.
function num(x) {
  if (typeof x !== 'number' || !Number.isFinite(x)) fail('not a finite number: ' + x);
  return String(x);
}
// A float literal for GDScript (always with a decimal point or exponent).
function gdFloat(x) {
  const s = num(x);
  return /[.eE]/.test(s) ? s : s + '.0';
}
function csDouble(x) {
  const s = num(x);
  return /[.eE]/.test(s) ? s : s + '.0';
}
function csString(s) {
  return '"' + String(s).replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"';
}

// The client weakening triple and the server garage block must be the same curve (spec §1.7).
function checkWeakening(id, m) {
  const sd = m.shotsData;
  const wk = m.damage.weakening;
  if (!sd.hasWeakening) {
    if (wk) fail(`${id} m${m.mod}: garage weakening without has_wwd`);
    return;
  }
  if (!wk) fail(`${id} m${m.mod}: has_wwd without a garage weakening block`);
  const same = (a, b) => Math.abs(a - b) < 1e-9;
  if (!same(wk.fromM, sd.maxDamageRadiusM) || !same(wk.toM, sd.minDamageRadiusM) || !same(wk.minFraction, sd.minDamagePercent / 100)) {
    fail(`${id} m${m.mod}: garage weakening ${JSON.stringify(wk)} differs from shots-data ${sd.maxDamageRadiusM}/${sd.minDamageRadiusM}/${sd.minDamagePercent}`);
  }
}

function damageRoll(id, m) {
  const d = m.damage;
  if (d.rangeFrom !== undefined) return [d.rangeFrom, d.rangeTo];
  if (d.fixed !== undefined) return [d.fixed, d.fixed];
  fail(`${id} m${m.mod}: no damage.range and no damage.fixed`);
}

function extraValue(id, m, key, kind) {
  let v;
  if (kind === 'se') v = m.shotsData.specialEntity[key];
  else if (kind === 'derived') {
    v = m.derived[key];
    const source = m.displayProperties[DERIVED_SOURCE[key]];
    if (v !== source) fail(`${id} m${m.mod}: derived ${key} ${v} != display property ${DERIVED_SOURCE[key]} ${source}`);
  }
  else if (kind === 'heal') v = m.damage.healFixed;
  if (v === undefined) fail(`${id} m${m.mod}: missing ${kind} ${key}`);
  return v;
}

function rowCites(m) {
  const c = m.cite;
  return {
    rank: c.rankPrice + ' (' + c.rankId + ')',
    damage: c.damage,
    physics: c.physics + (m.physicsSource.startsWith('NO') ? ' [P-PHYS, spec §0.6 / O-W16]' : ''),
    shots: c.shotsData,
  };
}

// ---------------------------------------------------------------------------------------------------------
// C# (GarageCatalog.Rsc.g.cs)
// ---------------------------------------------------------------------------------------------------------

function csMechanics(id, m) {
  const sd = m.shotsData;
  const se = sd.specialEntity;
  const d = m.damage;
  const p = m.physics;
  const args = [];
  args.push(`ImpulsePerPointNs: RscImpulseNewtonSecondsPerPoint`);
  args.push(`ImpactForce: ${csDouble(p.impactForce)}`);
  args.push(`Kickback: ${csDouble(p.kickback)}`);
  args.push(`Weakening: ${d.weakening ? `new TurretWeakening(${csDouble(d.weakening.fromM)}, ${csDouble(d.weakening.toM)}, ${csDouble(d.weakening.minFraction)})` : 'null'}`);
  args.push(`FixedDamage: ${d.fixed !== undefined ? csDouble(d.fixed) : 'null'}`);
  args.push(`HealPerTick: ${d.healFixed !== undefined ? csDouble(d.healFixed) : 'null'}`);
  const props = m.displayProperties;
  args.push(`SelfHealPercent: ${id === 'isida' ? csDouble(props.ISIS_SELF_HEALING_PERCENT) : 'null'}`);
  // No crit fields: combat rolls RSC's server literal (50 %, x2.0; owner decision r2, CombatService.SmokyCritical*), so
  // CRITICAL_HIT_CHANCE / CRITICAL_HIT_DAMAGE are display text only. The client rows keep them (EXTRAS smoky) while client
  // code reads them (weapon_catalog.gd EXTRAS_KEYS "smoky", weapon_check.gd _check_catalog's crit comparison; lead ruling B7).
  args.push(`PierceCoeff: ${id === 'railgun' ? csDouble(se.weakeningCoeff) : 'null'}`);
  args.push(`ChargeMs: ${id === 'railgun' ? num(se.chargingTimeMsec) : 'null'}`);
  args.push(`Splash: ${id === 'thunder' ? `new TurretSplash(${csDouble(se.radiusOfMaxSplashDamage)}, ${csDouble(se.splashDamageRadius)}, ${csDouble(se.minSplashDamagePercent)}, ${csDouble(se.impactForce)})` : 'null'}`);
  let range = 'null';
  if (RANGE_SOURCE[id]) {
    const [kind, key] = RANGE_SOURCE[id];
    const v = kind === 'se' ? se[key] : sd[key];
    if (v === undefined) fail(`${id} m${m.mod}: missing range ${key}`);
    range = csDouble(v);
  }
  args.push(`RangeM: ${range}`);
  args.push(`TickMs: ${TICK_SOURCE[id] ? num(se[TICK_SOURCE[id]]) : 'null'}`);
  if (id === 'shaft') {
    args.push(`Shaft: new ShaftMechanics(AimMaxDamage: ${csDouble(props.SHAFT_AIMING_MODE_MAX_DAMAGE)}, AimingImpact: ${csDouble(se.aimingImpact)}, ` +
      `MaxEnergy: ${csDouble(se.max_energy)}, ChargeRate: ${csDouble(se.charge_rate)}, DischargeRate: ${csDouble(se.discharge_rate)}, ` +
      `FastShotEnergy: ${csDouble(se.fastShotEnergy)}, MinAimedShotEnergy: ${csDouble(se.minAimedShotEnergy)})`);
  } else {
    args.push('Shaft: null');
  }
  return args;
}

// The RSC client's modification table of one modification (rsc_items.json garageTable, extract_rsc.js): one
// GaragePropertyDto per column, in order — the ItemGarageProperty name, the shown value, and DAMAGE's upper end.
function csTable(id, m) {
  if (!Array.isArray(m.garageTable) || m.garageTable.length === 0) fail(`${id} m${m.mod}: no garageTable (re-run extract_rsc.js)`);
  const cells = m.garageTable.map((c) => `new(${csString(c.property)}, ${csDouble(c.value)}` + (c.to !== undefined ? `, ${csDouble(c.to)}` : '') + ')');
  return `[${cells.join(', ')}]`;
}

function csTurretRowLines(id, m) {
  const lines = [];
  {
    checkWeakening(id, m);
    const [lo, hi] = damageRoll(id, m);
    const cites = rowCites(m);
    lines.push(`        // m${m.mod} (${m.rscMountName}) — rank/price ${cites.rank}; damage ${cites.damage}; physics ${cites.physics}; shots-data ${cites.shots}` +
      (m.corrections.length ? `; CORRECTED ${m.corrections.map((c) => `${c.field} ${JSON.stringify(c.from)} → ${JSON.stringify(c.to)} (${c.decision}, ${c.cite})`).join('; ')}` : ''));
    lines.push(`        new(Level: ${m.mod}, RankId: ${csString(m.rankId)}, Price: ${num(m.price)}, ReloadMs: ${num(m.shotsData.reloadMs)},`);
    lines.push(`            DamageMin: ${csDouble(lo)}, DamageMax: ${csDouble(hi)},`);
    if (motionNote(id, m)) lines.push(`        //${motionNote(id, m).slice(1)}`);
    lines.push(`            TurretRotationSpeed: ${csDouble(m.physics.turretRotationSpeedRadS)}, TurretTurnAcceleration: ${csDouble(turretTurnAcceleration(id, m))},`);
    const mech = csMechanics(id, m);
    lines.push('            Mechanics: new TurretMechanics(');
    lines.push(mech.map((a) => '                ' + a).join(',\n') + '),');
    lines.push(`            Table: ${csTable(id, m)}),`);
  }
  return lines;
}

function csTurret(id) {
  const t = items.turrets[id];
  const lines = [];
  lines.push(`    /// <summary>${id} (RSC <c>${t.rscId}</c>, index ${t.rscIndex}): <c>${t.file}</c> + shots-data rows <c>${t.rscId}_m0..m3</c>, m4 derived (m4_progression.json). ${t.physicsUsage}.</summary>`);
  lines.push(`    private static RscTurretRow[] Rsc${id[0].toUpperCase()}${id.slice(1)}() =>`);
  lines.push('    [');
  for (const m of t.modifications) lines.push(...csTurretRowLines(id, m));
  lines.push('    ];');
  return lines.join('\n');
}

function csHullRowLines(id, m) {
  const lines = [];
  {
    const p = m.physics;
    const power = (m.garageTable || []).find((c) => c.property === 'HULL_POWER');
    if (!power) fail(`${id} m${m.mod}: no HULL_POWER cell in garageTable (re-run extract_rsc.js)`);
    const mism = m.displayMismatches.length
      ? `; combat uses the server value (D2 C2); the garage table shows the display value (properties): ${m.displayMismatches.map((x) => `${x.field} ${x.server} vs ${x.display} ${x.cite}`).join(', ')}`
      : '';
    lines.push(`        // m${m.mod} — rank/price ${m.cite.rankPrice} (${m.cite.rankId}); maxHealth ${m.cite.maxHealth}; physics ${m.cite.physics}${mism}`);
    lines.push(`        new(Level: ${m.mod}, RankId: ${csString(m.rankId)}, Price: ${num(m.price)}, MaxHealth: ${num(m.maxHealth)},`);
    lines.push(`            Speed: ${csDouble(p.speedMS)}, TurnSpeed: ${csDouble(p.turnSpeedRadS)}, Acceleration: ${csDouble(p.accelerationMS2)},`);
    lines.push(`            ReverseAcceleration: ${csDouble(p.reverseAccelerationMS2)}, SideAcceleration: ${csDouble(p.sideAccelerationMS2)},`);
    lines.push(`            TurnAcceleration: ${csDouble(p.turnAccelerationRadS2)}, ReverseTurnAcceleration: ${csDouble(p.reverseTurnAccelerationRadS2)},`);
    lines.push(`            Damping: ${csDouble(p.dampingNsPerM)}, MassKg: ${csDouble(p.massKg)},`);
    lines.push(`            Table: ${csTable(id, m)}),`);
  }
  return lines;
}

function csHull(id) {
  const h = items.hulls[id];
  const lines = [];
  lines.push(`    /// <summary>${id} (RSC index ${h.rscIndex}): <c>${h.file}</c>.</summary>`);
  lines.push(`    private static RscHullRow[] Rsc${id[0].toUpperCase()}${id.slice(1)}() =>`);
  lines.push('    [');
  for (const m of h.modifications) lines.push(...csHullRowLines(id, m));
  lines.push('    ];');
  return lines.join('\n');
}

function generateCs() {
  const out = [];
  out.push('// <auto-generated>');
  out.push('//   GENERATED by server/tools/rsc/generate_catalogs.js from server/tools/rsc/rsc_items.json and');
  out.push('//   server/tools/progression/m4_progression.json (the owner M0..M4 ladder and M4 rows, 2026-10-25)');
  out.push('//   (docs/RSC_PORT_SPEC.md §2, §5). Do not edit by hand: fix the extraction or the generator and run');
  out.push('//   `node server/tools/rsc/generate_catalogs.js` (server/tools/rsc/README.md).');
  out.push('// </auto-generated>');
  out.push('#nullable enable');
  out.push('using Arena.Contracts.Garage;');
  out.push('');
  out.push('namespace Arena.Server.Garage;');
  out.push('');
  out.push('/// <summary>');
  out.push('/// The RSC rows of the nine RSC turrets and the seven hulls, read from the RSC data by server/tools/rsc/extract_rsc.js');
  out.push('/// (corrections C1-C6, policy P-PHYS; docs/RSC_PORT_SPEC.md D6), verbatim in Arena units (rsc_items.json <c>units</c>):');
  out.push('/// Firebird/Freeze turn acceleration uses the owner-selected ProTLVK profile (2026-10-22; server/tools/rsc/README.md).');
  out.push('/// metres, seconds or milliseconds as named, radians (hull turn values too — <see cref="GarageCatalog"/> converts to');
  out.push('/// degrees once), kilograms, raw RSC energy. <see cref="GarageCatalog"/> reads them; the field meanings are on');
  out.push('/// <c>RscTurretRow</c>, <c>RscHullRow</c> and <see cref="TurretMechanics"/>.');
  out.push('/// </summary>');
  out.push('public sealed partial class GarageCatalog');
  out.push('{');
  out.push('    /// <summary>');
  out.push(`    /// N·s per coefficient point for the RSC turrets: ${items.units.impulseNsPerPointDerivation} = ${items.units.impulseNsPerPoint}`);
  out.push('    /// (docs/RSC_PORT_SPEC.md §1.6, ASSUMPTION A-1 for the cm → m factor). Hammer and vulcan keep 1 500 (D3).');
  out.push('    /// </summary>');
  out.push(`    public const double RscImpulseNewtonSecondsPerPoint = ${csDouble(items.units.impulseNsPerPoint)};`);
  out.push('');
  out.push('    /// <summary>The RSC rows of turret <paramref name="id"/> (M0..M4), or null for a turret RSC does not have.</summary>');
  out.push('    private static RscTurretRow[]? RscTurretRows(string id) => id switch');
  out.push('    {');
  for (const id of TURRETS) out.push(`        ${csString(id)} => Rsc${id[0].toUpperCase()}${id.slice(1)}(),`);
  out.push('        _ => null,');
  out.push('    };');
  out.push('');
  out.push('    /// <summary>The RSC rows of hull <paramref name="id"/> (M0..M4), or null for a hull RSC does not have.</summary>');
  out.push('    private static RscHullRow[]? RscHullRows(string id) => id switch');
  out.push('    {');
  for (const id of HULLS) out.push(`        ${csString(id)} => Rsc${id[0].toUpperCase()}${id.slice(1)}(),`);
  out.push('        _ => null,');
  out.push('    };');
  for (const id of TURRETS) {
    out.push('');
    out.push(csTurret(id));
  }
  for (const id of HULLS) {
    out.push('');
    out.push(csHull(id));
  }
  out.push('}');
  return out.join('\n') + '\n';
}

// ---------------------------------------------------------------------------------------------------------
// GDScript (weapon_catalog_rsc.gd)
// ---------------------------------------------------------------------------------------------------------

function gdValue(v) {
  if (typeof v === 'boolean') return v ? 'true' : 'false';
  if (typeof v === 'number') return num(v);
  if (typeof v === 'string') return csString(v);
  fail('unsupported value ' + JSON.stringify(v));
}

/** One row of ROWS as lines (a comment, then the dictionary), indented two tabs. */
function gdRowLines(id, m, tag) {
  const lines = [];
  {
    const sd = m.shotsData;
    const [lo, hi] = damageRoll(id, m);
    const cites = rowCites(m);
    lines.push(`\t\t# ${tag} (${m.rscMountName}) — shots-data ${cites.shots}; damage ${cites.damage}; physics ${cites.physics}` +
      (m.corrections.length ? `; CORRECTED ${m.corrections.map((c) => `${c.field} → ${JSON.stringify(c.to)} (${c.decision})`).join('; ')}` : ''));
    lines.push('\t\t{');
    lines.push(`\t\t\t"mount": "${m.rscMountName}",`);
    lines.push(`\t\t\t"reload_seconds": ${gdFloat(sd.reloadMs / 1000)},`);
    lines.push(`\t\t\t"damage_min": ${gdFloat(lo)},`);
    lines.push(`\t\t\t"damage_max": ${gdFloat(hi)},`);
    lines.push(`\t\t\t"aim_angle_up": ${gdFloat(sd.autoAimingUpRad)},`);
    lines.push(`\t\t\t"aim_angle_down": ${gdFloat(sd.autoAimingDownRad)},`);
    lines.push(`\t\t\t"aim_rays_up": ${num(sd.numRaysUp)},`);
    lines.push(`\t\t\t"aim_rays_down": ${num(sd.numRaysDown)},`);
    lines.push(`\t\t\t"impact_coeff": ${gdFloat(m.physics.impactForce)},`);
    lines.push(`\t\t\t"kickback_coeff": ${gdFloat(m.physics.kickback)},`);
    lines.push(`\t\t\t"turn_speed": ${gdFloat(m.physics.turretRotationSpeedRadS)},`);
    if (motionNote(id, m)) lines.push(`\t\t\t#${motionNote(id, m).slice(1)}`);
    lines.push(`\t\t\t"turn_acceleration": ${gdFloat(turretTurnAcceleration(id, m))},`);
    lines.push(`\t\t\t"has_weakening": ${sd.hasWeakening ? 'true' : 'false'},`);
    lines.push(`\t\t\t"max_damage_radius_m": ${gdFloat(sd.hasWeakening ? sd.maxDamageRadiusM : 0)},`);
    lines.push(`\t\t\t"min_damage_radius_m": ${gdFloat(sd.hasWeakening ? sd.minDamageRadiusM : 0)},`);
    lines.push(`\t\t\t"min_damage_percent": ${gdFloat(sd.hasWeakening ? sd.minDamagePercent : 0)},`);
    const extras = EXTRAS[id].map(([key, kind]) => `"${key}": ${gdValue(extraValue(id, m, key, kind))}`);
    lines.push(`\t\t\t"extras": {${extras.join(', ')}},`);
    lines.push('\t\t},');
  }
  return lines;
}

function gdTurret(id) {
  const t = items.turrets[id];
  const lines = [];
  lines.push(`\t# ${id} — RSC \`${t.rscId}\` (index ${t.rscIndex}), ${t.file} + shots-data \`${t.rscId}_m0..m3\`.`);
  lines.push(`\t"${id}": [`);
  for (const m of t.modifications) lines.push(...gdRowLines(id, m, `m${m.mod}`));
  lines.push('\t],');
  return lines.join('\n');
}

function generateGd() {
  const out = [];
  out.push('class_name WeaponCatalogRsc');
  out.push('extends RefCounted');
  out.push('## GENERATED by server/tools/rsc/generate_catalogs.js from server/tools/rsc/rsc_items.json and');
  out.push('## server/tools/progression/m4_progression.json (the owner M0..M4 ladder and M4 rows, 2026-10-25)');
  out.push('## (docs/RSC_PORT_SPEC.md §2). Do not edit by hand: fix the extraction or the generator and run');
  out.push('## `node server/tools/rsc/generate_catalogs.js` (server/tools/rsc/README.md).');
  out.push('## Firebird/Freeze turn acceleration uses the owner-selected ProTLVK profile (2026-10-22) documented there.');
  out.push('##');
  out.push('## The nine RSC turrets\' rows for [WeaponCatalog], in Arena units. The row schema (documented in full on');
  out.push('## [WeaponCatalog] "RSC rows"): one key per [WeaponStats] field the data answers — `reload_seconds`, `damage_min`,');
  out.push('## `damage_max`, `aim_angle_up`, `aim_angle_down`, `aim_rays_up`, `aim_rays_down`, `impact_coeff`, `kickback_coeff`,');
  out.push('## `turn_speed`, `turn_acceleration`, `has_weakening`, `max_damage_radius_m`, `min_damage_radius_m`,');
  out.push('## `min_damage_percent` — plus `mount` (the RSC mount name) and `extras`, the per-family block of RSC keys');
  out.push('## ([constant WeaponCatalog.EXTRAS_KEYS] lists them with units and sources).');
  out.push('');
  out.push(`## N·s per coefficient point for these rows: ${items.units.impulseNsPerPointDerivation}`);
  out.push('## (docs/RSC_PORT_SPEC.md §1.6, ASSUMPTION A-1). [WeaponCatalog] puts it on [member WeaponStats.impulse_per_coeff].');
  out.push(`const IMPULSE_PER_COEFF: float = ${gdFloat(items.units.impulseNsPerPoint)}`);
  out.push('');
  out.push('## Turret id -> its five modifications, m0 first (m4 reuses the m3 mount; server/tools/progression/m4_progression.json).');
  out.push('const ROWS: Dictionary = {');
  for (const id of TURRETS) out.push(gdTurret(id));
  out.push('}');
  return out.join('\n') + '\n';
}

// ---------------------------------------------------------------------------------------------------------

const outputs = [[CS_OUT, generateCs()], [GD_OUT, generateGd()]];
const check = process.argv.includes('--check');
let stale = 0;
for (const [file, text] of outputs) {
  const current = fs.existsSync(file) ? fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n') : null;
  if (check) {
    if (current !== text) {
      console.error('stale:', file);
      stale++;
    } else {
      console.log('up to date:', file);
    }
  } else {
    fs.writeFileSync(file, text);
    console.log('wrote', file, text.length, 'chars');
  }
}
if (stale > 0) process.exit(1);
