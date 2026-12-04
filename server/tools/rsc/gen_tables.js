// Generates the §2 (turret) and §5 (hull) markdown tables of docs/RSC_PORT_SPEC.md from the same
// extraction that writes rsc_items.json, so the spec and the JSON cannot drift. It re-runs the
// extraction itself (require('./extract_rsc.js')), because the per-value source lines it prints live
// in the parse and are not stored in the JSON — so it needs the RSC tree, like extract_rsc.js.
//
// Usage: node gen_tables.js [out.md]   (no argument: the tables go to stdout)
'use strict';
const fs = require('fs');
const path = require('path');
const items = require('./extract_rsc.js');

const fmt = (x) => {
  if (x === null || x === undefined) return '—';
  if (typeof x === 'boolean') return String(x);
  if (typeof x !== 'number') return String(x);
  if (Number.isInteger(x)) return String(x);
  const s = Number(x.toPrecision(7));
  return String(s);
};
const deg = (r) => Number((r * 180 / Math.PI).toFixed(2));
const lines = (mods, key) => mods.map((m) => m._lines[key]);
const src = (file, ls) => {
  if (ls.every((l) => l === undefined)) return '—';
  const first = ls.findIndex((l) => l !== undefined);
  return `\`${file}:${ls.map((l, i) => (l === undefined ? '—' : l)).join(' / ')}\``;
};
const src2 = (file, a, b) => `\`${file}:${a.map((l, i) => (l === undefined ? '—' : (b[i] !== undefined && b[i] !== l ? (b[i] > l ? `${l}-${b[i]}` : `${l},${b[i]}`) : `${l}`))).join(' / ')}\``;

function turretTable(id) {
  const t = items.turrets[id];
  const W = `W/${t.rscId}.json`;
  const ms = t.modifications;
  const rows = [];
  const row = (name, vals, source) => rows.push(`| ${name} | ${vals.join(' | ')} | ${source} |`);
  row('Rank (Arena id) / price (crystals)', ms.map((m) => `${m.rank} (${m.rankId}) / ${m.price}`), src2(W, lines(ms, 'rank'), lines(ms, 'price')));
  const d0 = ms[0].damage;
  if (d0.rangeFrom !== undefined) {
    const rf = ms.map((m) => (m.corrections.length ? m._lines['prop:DAMAGE_FROM'] : m._lines.rangeFrom));
    const rt = ms.map((m) => (m.corrections.length ? m._lines['prop:DAMAGE_TO'] : m._lines.rangeTo));
    row('Damage roll `damage.range` (HP)', ms.map((m) => `${m.damage.rangeFrom}–${m.damage.rangeTo}${m.corrections.length ? ' ‡' : ''}`), src2(W, rf, rt));
  }
  if (d0.fixed !== undefined) row('Damage `damage.fixed` (HP per tick)', ms.map((m) => fmt(m.damage.fixed)), src(W, lines(ms, 'fixed')));
  if (d0.healFixed !== undefined) row('Heal `damage.heal.fixed` (HP per tick)', ms.map((m) => fmt(m.damage.healFixed)), src(W, lines(ms, 'healFixed')));
  if (d0.weakening && d0.weakening.fromM < d0.weakening.toM) {
    row('Server weakening `from → to` (m), `minimum`', ms.map((m) => `${fmt(m.damage.weakening.fromM)} → ${fmt(m.damage.weakening.toM)}, ${fmt(m.damage.weakening.minFraction)}`), src2(W, lines(ms, 'wkFrom'), lines(ms, 'wkMin')));
  } else if (d0.weakening) {
    row('Server weakening block', ms.map((m) => `{${fmt(m.damage.weakening.fromM)}, ${fmt(m.damage.weakening.toM)}, ${fmt(m.damage.weakening.minFraction)}} = none`), src2(W, lines(ms, 'wkFrom'), lines(ms, 'wkMin')));
  }
  if (d0.splashGarage) row('Server `damage.splash {from,to,radius}`', ms.map((m) => `{${m.damage.splashGarage.from}, ${m.damage.splashGarage.to}, ${m.damage.splashGarage.radiusM}}`), src2(W, lines(ms, 'splFrom'), lines(ms, 'splR')));
  const s0 = ms[0].shotsData;
  const SD = 'SD';
  if (s0.reloadMs > 0) row('`reload` (ms)', ms.map((m) => fmt(m.shotsData.reloadMs)), src(SD, lines(ms, 'sd:reload')));
  else row('`reload` (ms)', ms.map((m) => `${m.shotsData.reloadMs} (unused)`), src(SD, lines(ms, 'sd:reload')));
  if (s0.autoAimingUpRad > 0 || s0.autoAimingDownRad > 0) {
    row('`auto_aiming_up` / `auto_aiming_down` (rad)', ms.map((m) => `${fmt(m.shotsData.autoAimingUpRad)} / ${fmt(m.shotsData.autoAimingDownRad)}`), src2(SD, lines(ms, 'sd:auto_aiming_up'), lines(ms, 'sd:auto_aiming_down')));
    row('`num_rays_up` / `num_rays_down`', ms.map((m) => `${m.shotsData.numRaysUp} / ${m.shotsData.numRaysDown}${id === 'ricochet' ? '' : ' (unused)'}`), src2(SD, lines(ms, 'sd:num_rays_up'), lines(ms, 'sd:num_rays_down')));
  }
  row('`has_wwd`', ms.map((m) => String(m.shotsData.hasWeakening)), src(SD, lines(ms, 'sd:has_wwd')));
  if (s0.hasWeakening) row('Client weakening `max_damage_radius` / `min_damage_radius` (m) / `min_damage_percent`', ms.map((m) => `${fmt(m.shotsData.maxDamageRadiusM)} / ${fmt(m.shotsData.minDamageRadiusM)} / ${fmt(m.shotsData.minDamagePercent)}`), src2(SD, lines(ms, 'sd:max_damage_radius'), lines(ms, 'sd:min_damage_percent')));
  for (const k of Object.keys(s0.specialEntity)) {
    if (['laserPointerBlueColor', 'laserPointerRedColor', 'locallyVisible', 'fadeInTimeMs', 'reticleImageId', 'elevation_angle_up', 'elevation_angle_down'].includes(k)) continue;
    row(`\`special_entity.${k}\``, ms.map((m) => fmt(m.shotsData.specialEntity[k])), src(SD, lines(ms, 'se:' + k)));
  }
  // physics
  const fb = (m) => (m.physicsWireFallback ? ' †' : '');
  const FBL = { pRot: 339, pAcc: 340, pImp: 341, pKick: 342 };
  const physLine = (m, key, prop) => m._lines[key] !== undefined ? `${m._lines[key]}` : (m._lines[prop] !== undefined ? `${m._lines[prop]}*` : '†');
  const physSrc = (key, prop) => {
    const parts = ms.map((m) => physLine(m, key, prop));
    return `\`${W}:${parts.join(' / ')}\`` + (parts.includes('†') ? `; † = \`K/garage/ServerEntities.kt:${FBL[key]}\`` : '');
  };
  const noForce = ['firebird', 'freeze', 'isida'].includes(id);
  const force = (m, v, ns) => (noForce ? `${fmt(v)} (not used: no force)` : `${fmt(v)} [${fmt(ns)}]${m.physicsWireFallback ? ' †' : ''}`);
  row('Turret speed (rad/s) [°/s]', ms.map((m) => `${fmt(m.physics.turretRotationSpeedRadS)} [${deg(m.physics.turretRotationSpeedRadS)}]${m.physicsWireFallback ? ' †' : ''}`), physSrc('pRot', 'prop:TURRET_TURN_SPEED'));
  row('Turret acceleration (rad/s²)', ms.map((m) => `${fmt(m.physics.turretTurnAccelerationRadS2)}${m.physicsWireFallback ? ' †' : ''}`), physSrc('pAcc', 'none'));
  row('`impactForce` (points) [N·s at 1650/point]', ms.map((m) => force(m, m.physics.impactForce, m.derived.impactImpulseNs)), physSrc('pImp', 'prop:IMPACT_FORCE'));
  row('`kickback` (points) [N·s at 1650/point]', ms.map((m) => (id === 'shaft' ? `${fmt(m.physics.kickback)} (not used: shaft recoil = impactForce)` : force(m, m.physics.kickback, m.derived.kickbackImpulseNs))), physSrc('pKick', 'none'));
  // display-only properties that the spec uses
  const DISP = ['CRITICAL_HIT_CHANCE', 'CRITICAL_HIT_DAMAGE', 'SHAFT_AIMING_MODE_MAX_DAMAGE', 'ISIS_SELF_HEALING_PERCENT', 'ISIS_HEALING_PER_PERIOD', 'FLAME_TEMPERATURE_LIMIT', 'WEAPON_WEAKENING_COEFF', 'IMPACT_FORCE', 'TURRET_TURN_SPEED', 'DAMAGE_FROM', 'DAMAGE_TO', 'WEAPON_RELOAD_TIME'];
  for (const k of DISP) {
    if (ms[0].displayProperties[k] === undefined && ms[1].displayProperties[k] === undefined) continue;
    row(`Property \`${k}\``, ms.map((m) => fmt(m.displayProperties[k])), src(W, lines(ms, 'prop:' + k)));
  }
  // derived
  const dkeys = Object.keys(ms[0].derived).filter((k) => !['impactImpulseNs', 'kickbackImpulseNs', 'turretRotationSpeedDegS', 'rangeM', 'critChancePercent', 'critDamageBonusPercent', 'selfHealPercent', 'aimMaxDamage', 'chargeMs', 'pierceCoeff', 'shellFlightLimitM'].includes(k));
  const DD = {
    fireTimeS: ['stream time from full (s)', 'capacity / discharge (`Luzim.as:289-293`)'],
    fullRechargeS: ['full recharge from empty (s)', 'capacity / recharge (`Luzim.as:282-287`; `Docokesy.as:206-209`; `Futybywil.as:404-409`; `Hora.as:375-379`)'],
    ticksPerFullCharge: ['ticks per full charge', '`int(1000·E/(rate·tick))` (`Luzim.as:233-236`; `Futybywil.as:325-350`)'],
    coneHalfAngleRad: ['cone half angle (rad)', 'coneAngle / 2 (`Hebesed.as:54`; `Ryryvigep.as:23-28`)'],
    splashImpulseNs: ['splash push at the centre (N·s)', 'special_entity.impactForce × 1650 (`Lyfiqok.as:45`)'],
    splashFalloffAtEdge: ['splash falloff at 12 m', 'minSplashDamagePercent / 100 (`Luvidiki.as:36-50`)'],
    critMultiplier: ['crit damage multiplier', '1 + CRITICAL_HIT_DAMAGE/100 (ASSUMPTION A-2, §8)'],
    aimingImpulseNs: ['full-drain aimed push (N·s)', 'aimingImpact × 1650 (`Fofewago.as:185`; `Hora.as:671-675`)'],
    fullDrainS: ['aim drain from full (s)', 'max_energy / discharge_rate (`Hora.as:637-653`)'],
    quickShotRefillS: ['refill after a quick shot from full (s)', 'fastShotEnergy / charge_rate'],
    turretMaxSpeedAimingRadS: ['turret max speed in AIMING (rad/s)', 'horizontal_targeting_speed × targetingAcceleration (`O/gitepy/Mafew.as:107-112`), O-W5'],
    turretMaxSpeedActivationRadS: ['turret max speed in ACTIVATION (rad/s)', 'horizontal_targeting_speed × turret acceleration row (`O/gitepy/Pys.as:106-108`)'],
    shotsPerFullPool: ['shots from a full pool', 'energyCapacity / energyPerShot (`Docokesy.as:150`)'],
    refillPerShotS: ['refill time per shot (s)', 'energyPerShot / energyRechargeSpeed'],
    beamTimeS: ['beam time from full (s)', 'capacity / discharge rate (`Futybywil.as:411-415`)'],
  };
  for (const k of dkeys.filter((x) => x !== 'holdThresholdMs')) row(`*Derived:* ${DD[k] ? DD[k][0] : k}`, ms.map((m) => fmt(m.derived[k])), DD[k] ? DD[k][1] : 'arithmetic on the rows above');
  let out = `| Parameter | M0 | M1 | M2 | M3 | Source (M0 / M1 / M2 / M3) |\n|---|---|---|---|---|---|\n` + rows.join('\n') + '\n';
  const notes = [];
  if (ms.some((m) => m.physicsWireFallback)) notes.push('† No garage `physics` block for this modification. Values follow policy **P-PHYS** (§0.6): `impactForce = IMPACT_FORCE/100` and turret speed = `TURRET_TURN_SPEED`·π/180 from the display properties (source line marked `*`); turret acceleration and kickback are the RSC wire fallback `K/garage/ServerEntities.kt:338-343` (marked †). The literal RSC wire values (1.2473868 rad/s, 1.3264502 rad/s², 1.75, 1.4043) are in `rsc_items.json` → `physicsWireFallback`. Open decision **O-W16**.');
  if (ms.some((m) => m.corrections.length)) notes.push('‡ ' + ms.filter((m) => m.corrections.length).map((m) => `M${m.mod}: ${m.corrections[0].field} ${m.corrections[0].from.join('–')} → ${m.corrections[0].to.join('–')} (${m.corrections[0].cite}; ${m.corrections[0].decision})`).join('; '));
  notes.push(`Physics usage: ${t.physicsUsage}.`);
  return out + '\n' + notes.map((n) => `- ${n}`).join('\n') + '\n';
}

function hullTable(h) {
  const t = items.hulls[h];
  const H = `H/${h}.json`;
  const ms = t.modifications;
  const rows = [];
  const row = (name, vals, source) => rows.push(`| ${name} | ${vals.join(' | ')} | ${source} |`);
  const L = (k) => ms.map((m) => m._lines[k]);
  row('Rank (Arena id) / price (crystals)', ms.map((m) => `${m.rank} (${m.rankId}) / ${m.price}`), src2(H, L('rank'), L('price')));
  row('`maxHealth` → Arena `armor` (HP)', ms.map((m) => `${m.maxHealth}${m.displayMismatches.some((d) => d.field === 'maxHealth') ? ' ◊' : ''}`), src(H, L('maxHealth')));
  const P = (name, key, f, k2) => row(name, ms.map((m) => f(m.physics)), src(H, L('p:' + key)));
  P('`speed` (m/s)', 'speed', (p) => `${fmt(p.speedMS)}`);
  P('`turnSpeed` (rad/s) [°/s]', 'turnSpeed', (p) => `${fmt(p.turnSpeedRadS)} [${p.turnSpeedDegS}]`);
  P('`acceleration` (m/s²)', 'acceleration', (p) => fmt(p.accelerationMS2));
  P('`reverseAcceleration` (m/s²)', 'reverseAcceleration', (p) => fmt(p.reverseAccelerationMS2));
  P('`sideAcceleration` (m/s²)', 'sideAcceleration', (p) => fmt(p.sideAccelerationMS2));
  P('`turnAcceleration` (rad/s²) [°/s²]', 'turnAcceleration', (p) => `${fmt(p.turnAccelerationRadS2)} [${p.turnAccelerationDegS2}]`);
  P('`reverseTurnAcceleration` (rad/s²) [°/s²]', 'reverseTurnAcceleration', (p) => `${fmt(p.reverseTurnAccelerationRadS2)} [${p.reverseTurnAccelerationDegS2}]`);
  P('`damping` (N per m/s)', 'damping', (p) => fmt(p.dampingNsPerM));
  P('`mass` (kg)', 'mass', (p) => fmt(p.massKg));
  P('`power` (display only, never read by the client)', 'power', (p) => fmt(p.powerDisplayOnly));
  let out = `| Parameter | M0 | M1 | M2 | M3 | Source (M0 / M1 / M2 / M3) |\n|---|---|---|---|---|---|\n` + rows.join('\n') + '\n';
  const mm = ms.flatMap((m) => m.displayMismatches.map((d) => `M${m.mod} ${d.field}: server ${d.server}, display ${d.display} (\`${d.cite}\`)`));
  if (mm.length) out += `\n- Display properties that differ from the server values (the server value above is authoritative, decision D5): ${mm.join('; ')}.${ms.some((m) => m.displayMismatches.some((d) => d.field === 'maxHealth')) ? ' ◊ marks the health row affected.' : ''}\n`;
  return out;
}

const order = ['smoky', 'firebird', 'twins', 'railgun', 'isida', 'thunder', 'freeze', 'ricochet', 'shaft'];
let md = '';
for (const id of order) md += `<!-- TABLE turret ${id} -->\n` + turretTable(id) + '\n';
for (const h of ['wasp', 'hornet', 'hunter', 'viking', 'dictator', 'titan', 'mammoth']) md += `<!-- TABLE hull ${h} -->\n` + hullTable(h) + '\n';
const out = process.argv[2];
if (out) {
  fs.writeFileSync(path.resolve(out), md);
  console.error('wrote', path.resolve(out), md.length, 'chars');
} else {
  process.stdout.write(md);
}
