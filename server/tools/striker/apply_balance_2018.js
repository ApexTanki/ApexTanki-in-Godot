#!/usr/bin/env node
// Writes the Striker's per-modification numbers of 2018-10-15 (server/tools/balance/balance_2018/balance_2018_pre_oct16.json,
// the Striker page of the wiki of July 2019 with no change of it listed after the cutoff) into striker_profile.json, then
// run generate_striker.js. docs/BALANCE_2018.md says how the profile is built and how far each value is known.
//
//   node server/tools/striker/apply_balance_2018.js
//
// Idempotent: it rewrites the same values every run. It replaces the PROVISIONAL numbers (a fraction of Thunder's row) of the
// first build of the weapon; the December 2017 guide's facts that the wiki page does not contradict stay as they were.
'use strict';
const fs = require('fs');
const path = require('path');

const here = __dirname;
const profilePath = path.join(here, 'striker_profile.json');
const balance = JSON.parse(fs.readFileSync(path.resolve(here, '..', 'balance', 'balance_2018', 'balance_2018_pre_oct16.json'), 'utf8'));
const profile = JSON.parse(fs.readFileSync(profilePath, 'utf8'));
const striker = balance.turrets.striker.parameters;
const byLabel = Object.fromEntries(Object.values(striker).map(p => [p.label, p]));

const rad = (deg) => (deg * Math.PI) / 180;
const SOURCE = 'derived_2018';

function row(label, level) {
  const p = byLabel[label];
  if (!p) throw new Error('the profile has no Striker row ' + label);
  const v = p.values[level];
  if (v === null || v === undefined) throw new Error(`no value for ${label} at ${level}`);
  return { value: v, status: p.status[level] };
}
const entry = (value, label, extra) => ({
  value,
  provenance: SOURCE,
  note: `the wiki's "${label}" as of 2018-10-15 (balance_2018_pre_oct16.json, striker)` + (extra ? '; ' + extra : ''),
});
// M4 (owner 2026-10-25): the page's fully upgraded M3 column ("M3+", level 4), server/tools/progression/m4_progression.json.
const M4_NOTE = 'M4 = the fully upgraded M3 ("M3+") column (owner 2026-10-25, server/tools/progression/derive_m4.js)';

// ---- what every modification shares ---------------------------------------------------------------------------------------
const c = profile.common;
const m0 = (label) => row(label, 0).value;
c.salvoRockets = entry(m0('Shells per salvo'), 'Shells per salvo');
c.salvoIntervalMs = entry(Math.round(m0('Pause between salvo rockets (sec)') * 1000), 'Pause between salvo rockets (sec)');
c.lockRecoveryGraceMs = entry(Math.round(m0('Aiming recovery time (sec)') * 1000), 'Aiming recovery time (sec)',
  'whether progress freezes or runs on during it is not stated: this build freezes it');
c.accelerationPhaseSeconds = entry(m0('Shell acceleration time (sec)'), 'Shell acceleration time (sec)',
  'the curve inside the phase is not stated: linear');
c.verticalAssistUpDeg = entry(m0('Auto-aim upwards (deg)'), 'Auto-aim upwards (deg)');
c.verticalAssistDownDeg = entry(m0('Auto-aim downwards (deg)'), 'Auto-aim downwards (deg)');
c.splashFullDamageRadiusM = entry(m0('Radius of max splash damage (m)'), 'Radius of max splash damage (m)');
c.splashAverageRadiusM = entry(m0('Radius of average splash damage (m)'), 'Radius of average splash damage (m)');
c.splashAveragePercent = entry(m0('Average splash damage (%)'), 'Average splash damage (%)');
c.splashMinimumDamageRadiusM = entry(m0('Radius of min splash damage (m)'), 'Radius of min splash damage (m)');
c.splashMinimumDamagePercent = entry(m0('Weak splash damage (%)'), 'Weak splash damage (%)');
c.rocketRadiusM = entry(m0('Projectile radius (m)'), 'Projectile radius (m)');
// The reload AFTER A LOCK-ON SALVO is longer than after a single shot (owner's instruction, 2026-10-14). The page lists one
// "Reload time" (taken as the single shot's) and no source gives the after-salvo figure; the game plainly had one (the Hunter
// alteration's "Reloading after salvo -40 %"). The owner's number: 5 seconds, the same on every modification (a single shot's
// reload stays the page's 2.5 s ... 1.8 s).
delete c.salvoReloadFactor; // the first attempt of the same day was a multiple (x2) ...
delete c.salvoReloadExtraMs; // ... the second an addition (+2.5 s); it is an absolute 5 s now
c.salvoReloadMs = {
  value: 5000,
  provenance: 'provisional_policy',
  note: "the reload after a lock-on salvo, ms, on every modification: the owner's instruction of 2026-10-14 (\"use 5 seconds\"); no source gives the figure (the Hunter alteration's 'Reloading after salvo -40 %' shows the game had a separate one)",
};
// Not on the wiki page: kept as policies.
delete c.rocketInitialSpeedMps;
delete c.homingTurnLimitDegPerSecond;
delete c.lockRangeM;

// ---- per modification ---------------------------------------------------------------------------------------------------------
const labels = {
  damageMin: ['Min damage (HP)', (v) => v],
  damageMax: ['Max damage (HP)', (v) => v],
  reloadMs: ['Reload time (sec)', (v) => Math.round(v * 1000)],
  acquisitionMs: ['Aiming time (sec)', (v) => Math.round(v * 1000)],
  rocketMaxSpeedMps: ['Max projectile speed (m/sec)', (v) => v],
  rocketInitialSpeedMps: ['Min projectile speed (m/sec)', (v) => v],
  homingTurnLimitDegPerSecond: ['Shell angular velocity (deg/sec)', (v) => v],
  lockRangeM: ['Range (m)', (v) => v],
  impactForce: ['Impact force', (v) => v / 100],
  splashImpactForce: ['Explosion impact', (v) => v / 100],
  kickback: ['Recoil', (v) => v / 100],
  turretRotationRadPerSecond: ['Rotation speed (deg/sec)', (v) => rad(v)],
  turretTurnAccelerationRadPerSecond2: ['Rotation acceleration (deg/sec²)', (v) => rad(v)],
};
function fill(target, level) {
  for (const [key, [label, convert]] of Object.entries(labels)) {
    const { value } = row(label, level);
    const rounded = Math.round(convert(value) * 1e6) / 1e6;
    target[key] = entry(rounded, label, level === 4 ? M4_NOTE : undefined);
  }
}
if (profile.modifications.length === 4) profile.modifications.push({ mod: 4, values: {} });
profile.modifications.forEach((m, level) => fill(m.values, level));

// ---- the garage's gate and price: the wiki's own, no longer a placeholder ---------------------------------------------------------
// "Available from" and "Price of modification" of the Striker page of 2019-07-23 (client/docs/research/balance_2018/raw/
// turret_striker_en_2019.html): Master Corporal / Warrant Officer 3 / Major / Marshal, 600 / 24 300 / 117 100 / 217 150. The
// 2017-07 snapshot lists the same prices and the same M1-M3 gates; M0's gate is dated by Update 473 (2017-08-04, "Available from
// Master Corporal: Striker, Magnum, Shaft"), and no later rank or price change of the Striker is listed before the cutoff.
// Since 2026-10-25 the gates and M4's price are the owner's M0..M4 progression (m4_progression.json, derive_m4.js reads the
// four wiki prices above from this file's garage): M0 600 at master_corporal kept; M1, M2, M3 gated earlier; M4 added.
const progression = JSON.parse(fs.readFileSync(path.resolve(here, '..', 'progression', 'm4_progression.json'), 'utf8')).items.striker;
const GARAGE = progression.ranks.map((rankId, mod) => ({ mod, rankId, price: progression.prices[mod] }));
profile.garage = GARAGE;

profile.comment = 'The single source of every Striker number (docs/STRIKER_SPEC.md section 4, docs/BALANCE_2018.md). generate_striker.js writes server/src/Arena.Server/Garage/GarageCatalog.Striker.g.cs and client/game/scenes/battle/weapons/striker_profile.gd from it. apply_balance_2018.js fills it from server/tools/balance/balance_2018/balance_2018_pre_oct16.json. provenance: derived_2018 = the Striker page of the wiki (July 2019) with no change listed after the cutoff 2018-10-15 and the September 2018 changes (Updates 525 and 527) already in it; tapMaxMs, maxFlightSeconds = an implementation policy no source gives. Nothing here is a fraction of another turret any more.';
profile.historicalProfile = 'The Striker as of 2018-10-15, the day before Patch 529: no alterations, drones, supplies or overdrive. Unmodified.';
profile.unresolvedHistorical = [
  'Lifetime or maximum travel distance of a rocket (maxFlightSeconds is a policy)',
  'The shape of the rocket\'s acceleration inside the phase and its homing equation',
  'Whether lock progress freezes or runs on during the recovery grace',
  'The tap window (tapMaxMs)',
];
if (!profile.common.tapMaxMs || !profile.common.maxFlightSeconds) throw new Error('policy entries missing');

fs.writeFileSync(profilePath, JSON.stringify(profile, null, 2) + '\n');
console.log('wrote', profilePath);
