// rules_2018.js -- the hand-authored part of the pre-October-16-2018 reconstruction.
//
// WHAT THE BUILD DOES. For every turret and hull it reads the item's characteristics table from a snapshot (build_balance_2018.js)
// and decides, per parameter and per level (M0, M1, M2, M3, M3+), which value held on 2018-10-15 and how well that is known:
//
//   verified   a dated source states the value (a change list's "old -> new", an official post), or two snapshots on both
//              sides of the cutoff agree and no listed change falls between them;
//   derived    the value follows from a snapshot after the cutoff by reversing the changes listed in between, or from a
//              snapshot before it with no listed change since; the derivation is written next to it;
//   calibrated an engine equivalent chosen here, not a source value (only the hull acceleration);
//   unresolved no source gives it. It stays null in the profile and the runtime keeps the project's own value, labelled.
//
// WHAT IS HERE. (1) which snapshots belong to which item and how micro-upgrade labels map to page labels (ITEMS);
// (2) the values a CHANGE LIST gives for the day before a change after the cutoff (OVERRIDES): the "old" of "old -> new"
// in Update 529, 540, 547, 551, 564 of the wiki's Updates page (S9). Nothing is taken from memory: every override quotes
// the line it comes from.
'use strict';

// ---- change-list citations (sections of the cached Updates page, source S9) -------------------------------------------------
const UPD = {
  529: 'October 16 (Update 529)', 540: 'January 25 (Update 540)', 547: 'March 1 (Update 547)', 551: 'April 10 (Update 551)',
  564: 'July 18 (Update 564)',
};

// ---- items: which pages, and how a micro-upgrade column maps onto a page row ---------------------------------------------
const TURRETS = ['smoky', 'firebird', 'twins', 'railgun', 'isida', 'thunder', 'hammer', 'freeze', 'ricochet', 'shaft', 'vulcan', 'striker'];
const HULLS = ['wasp', 'hornet', 'hunter', 'viking', 'dictator', 'titan', 'mammoth'];

const MU_MAP = {
  firebird: { Damage: ['Damage (HP/sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'], 'Burning time': ['Burning time (sec)'] },
  freeze: { Damage: ['Damage (HP/sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'] },
  isida: { Healing: ['Healing (HP/sec)'], Damage: ['Damage (HP/sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range (m)'] },
  hammer: { Damage: ['Damage per shot (HP)'], 'Impact force': ['Impact force'], Reloading: ['Reload between shots (sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'] },
  twins: { Damage: ['Min damage (HP)', 'Max damage (HP)'], 'Impact force': ['Impact force'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'] },
  ricochet: { Damage: ['Min damage (Hp)', 'Max damage (Hp)'], 'Impact force': ['Impact force'], Reloading: ['Recharge time (eng/sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'], 'Projectile speed': ['Projectile speed (m/sec)'] },
  smoky: { Damage: ['Min damage (HP)', 'Max damage (HP)'], 'Impact force': ['Impact force'], Reloading: ['Reload time (sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'], 'Critical Chance': ['Critical chance (%)'], 'Critical damage': ['Critical damage (HP)'] },
  thunder: { Damage: ['Min damage (HP)', 'Max damage (HP)'], 'Impact force': ['Impact force'], Reloading: ['Reload (sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'] },
  railgun: { Damage: ['Min damage (HP)', 'Max damage (HP)'], 'Impact force': ['Impact force'], Reloading: ['Reload (sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], 'Penetrating power': ['Penetrating power (%)'] },
  shaft: { 'Damage in sniping mode': ['Max damage sniping mode (HP)'], 'Damage in arcade mode': ['Min Arcade damage (HP)', 'Max Arcade damage (HP)'], 'Impact force': ['Impact force arcade mode'], Reloading: ['Arcade shot reload (sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'] },
  vulcan: { Damage: ['Damage (HP/sec)'], 'Impact force': ['Impact force'], 'Time to overheat': ['Overheat resistance (sec)'], 'Rotation speed': ['Rotation speed (deg/sec)'], Range: ['Range of min damage (m)'] },
};

// The Russian Twins page of 2018-08-26 (a snapshot BEFORE the cutoff, after the August balance and before Update 529): its rows
// by the English label of the 2019 page.
const TWINS_RU_LABELS = {
  'Урон мин. (hp)': 'Min damage (HP)',
  'Урон макс. (hp)': 'Max damage (HP)',
  'Перезарядка (с)': 'Reload time (sec)',
  'Сила удара (усл. ед)': 'Impact force',
  'Сила удара взрыва (усл. ед)': 'Explosion Impact',
  'Отдача (усл. ед)': 'Recoil',
  'Скорость поворота (град/с)': 'Rotation speed (deg/sec)',
  'Ускорение поворота (град/с²)': 'Rotation acceleration (deg/sec²)',
  'Дальность мин. поражения (м)': 'Range of min damage (m)',
  'Дальность макс. поражения (м)': 'Range of max damage (m)',
  'Скорость снаряда (м/c)': 'Projectile speed (m/sec)',
  'Процент слабого поражения (%)': 'Weak damage (%)',
  'Радиус макс. поражения (м)': 'Max splash damage radius (m)',
  'Радиус мин. поражения (м)': 'Min splash damage radius (m)',
  'Процент слабого поражения (взрыв) (%)': 'Weak damage splash (%)',
  'Радиус снаряда (м)': 'Projectile radius (m)',
  'Автоприцел угол вверх (град)': 'Auto-aim upwards (deg)',
  'Автоприцел угол вниз (град)': 'Auto-aim downwards (deg)',
};

// Hull rows: the page labels of 2017-2020 normalised to one key each.
function hullKey(label) {
  const l = label.toLowerCase().replace(/\s+/g, ' ').trim();
  if (/^protection/.test(l)) return 'protection_hp';
  if (/^top speed|^maximum speed/.test(l)) return 'top_speed_m_s';
  if (/^lateral acceleration/.test(l)) return 'lateral_acceleration_m_s2';
  if (/^turning speed/.test(l)) return 'turning_speed_deg_s';
  if (/^turning acceleration/.test(l)) return 'turning_acceleration_deg_s2';
  if (/^anti-inertial/.test(l)) return 'anti_inertial_turning_acceleration_deg_s2';
  if (/^weight/.test(l)) return 'weight_kg';
  if (/^power/.test(l)) return 'power';
  if (/^reverse acceleration/.test(l)) return 'reverse_acceleration_m_s2';
  return null;
}
const HULL_UNITS = {
  protection_hp: 'hp', top_speed_m_s: 'm/s', lateral_acceleration_m_s2: 'm/s^2', turning_speed_deg_s: 'deg/s',
  turning_acceleration_deg_s2: 'deg/s^2', anti_inertial_turning_acceleration_deg_s2: 'deg/s^2', weight_kg: 'wiki weight unit (not SI)',
  power: 'wiki power unit (garage display; not an acceleration)', reverse_acceleration_m_s2: 'm/s^2',
};

// ---- OVERRIDES: the value on 2018-10-15 where a CHANGE AFTER that day reverses what the after-cutoff snapshot shows --------
// values: [M0, M1, M2, M3, M3+]; a null is a level the source does not give. `status` is verified when the change list names the
// old value itself, derived when it is computed from it.
const OVERRIDES = [
  {
    id: 'U529-freeze-reload', item: 'freeze', label: 'Reload (sec)', unit: 's', values: [8, 8, 8, 8, 8], status: 'verified',
    effective: '2018-10-16', sources: ['S9', 'S8'], section: UPD[529],
    quote: 'Freeze: full-reload time increased from 8 to 9 seconds.',
    note: 'The ammo tank refills to the maximum in 8 s until 2018-10-15 (S8: "will be replenished to the max in 9 seconds, and not in 8").',
  },
  {
    id: 'U564-freeze-discharge', item: 'freeze', label: 'Energy consumption (eng/sec)', unit: 'energy units/s',
    values: [1000 / 7, 1000 / 7, 1000 / 7, 1000 / 7, 1000 / 7], status: 'derived', effective: '2019-07-18', sources: ['S9'], section: UPD[564],
    quote: 'Freeze: Reduced time of full cylinder discharge from 7 seconds to 6.5 seconds.',
    note: 'A full 1 000 unit tank lasts 7 s before Update 564: 1 000 / 7 = 142.857 units/s (the July 2019 page shows 154 = 1 000 / 6.5). The 2017 balance page rounded the same value to 142.',
  },
  {
    id: 'U529-twins-splash-radius', item: 'twins', label: 'Min splash damage radius (m)', unit: 'm', values: [4, 4, 4, 4, 4], status: 'verified',
    effective: '2018-10-16', sources: ['S9'], section: UPD[529],
    quote: 'Twins: minimal hit radius increased from 4 to 5 meters on all modifications;',
    note: 'Agrees with the Russian Twins page of 2018-08-26 (radius of min damage 4).',
  },
  {
    id: 'U529-shaft-aimed-min-damage', item: 'shaft', label: 'Min damage sniping mode (HP)', unit: 'hp', values: [355, 448, 551, 623, 705],
    status: 'verified', effective: '2018-10-16', sources: ['S9', 'S8'], section: UPD[529],
    quote: 'Shaft: increased minimal aimed damage: M0: 355 -> 380; M1: 448 -> 478; M2: 551 -> 587; M3: 623 -> 663; M3+: 705 -> 750.',
    note: 'Whole numbers only: the change list rounds. S8: "the minimal damage in Sniper mode will be increased by 6-7%".',
  },
  {
    id: 'U529-shaft-recovery', item: 'shaft', label: 'Charge (eng/sec)', unit: 'energy units/s', values: [100, 107, 114, 119, 125],
    status: 'verified', effective: '2018-10-16', sources: ['S9', 'S8'], section: UPD[529],
    quote: 'Shaft: increased ammo recovery speed: M0: 100 -> 111; M1: 107 -> 119; M2: 114 -> 129; M3: 119 -> 135; M3+: 125 -> 143.',
    note: 'The July 2019 page shows 125 / 144.85 / 166.91 / 182.35 / 200 because Update 540 (2019-01-25) raised it again (111 -> 125, 119 -> 136, 129 -> 148, 135 -> 156, 143 -> 166).',
  },
  {
    id: 'U529-shaft-arcade-reload', item: 'shaft', label: 'Arcade shot reload (sec)', unit: 's', values: [2.5, 2.37, 2.22, 2.12, 2],
    status: 'verified', effective: '2018-10-16', sources: ['S9', 'S8'], section: UPD[529],
    quote: 'Shaft: reduced reload time between shots without aiming: M0: 2,5 -> 2; M1: 2,37 -> 1,87; M2: 2,22 -> 1,72; M3: 2,12 -> 1,62; M3+: 2 -> 1,5.',
    note: 'S8: "the quick reload between shots will be faster by the full 0.5 seconds".',
  },
  {
    id: 'U529-shaft-aimed-energy', item: 'shaft', label: 'Energy consumption sniping (eng/sec)', unit: 'energy units (per aimed shot)', values: [250, 250, 250, 250, 250],
    status: 'verified', effective: '2018-10-16', sources: ['S9', 'S8'], section: UPD[529],
    quote: 'Shaft: energy for an aimed shot increased from 250 to 1000 on all modifications.',
    note: 'The page row "Energy consumption sniping" is this quantity: 250 on the July 2017 page, 1000 on the July 2019 page. S8: "the aimed shot will fully deplete the ammo tank".',
  },
  {
    id: 'U540-isida-healing', item: 'isida', label: 'Healing (HP/sec)', unit: 'hp/s', values: [375, 476.91, 544.85, 669.41, 760],
    status: 'verified', effective: '2019-01-25', sources: ['S9', 'MU_ISIDA'], section: UPD[540],
    quote: 'Isida: Reduced repairs: M0: 375 -> 200; M1: 477 -> 253; M2: 545 -> 288; M3: 669 -> 353; M3+: 760 -> 400.',
    note: 'Unrounded values from the micro-upgrade table of 2018-01-11 (375 -> 476.91 -> 544.85 -> 669.41 -> 760), which agrees with the rounded old values.',
  },
  {
    id: 'U540-isida-attack-energy', item: 'isida', label: 'Energy consumption damaging (eng/sec)', unit: 'energy units/s', values: [200, 200, 200, 200, 200],
    status: 'verified', effective: '2019-01-25', sources: ['S9'], section: UPD[540],
    quote: 'Isida: Consumption of energy in attack mode reduced from 200 to 166 u/S.',
    note: 'The official post of 2019-01-24 says the same as seconds: "The energy gauge for attacking now gives you an additional 1 second of action" (5 s -> 6 s of a 1 000 tank).',
  },
  {
    id: 'U540-isida-heal-energy', item: 'isida', label: 'Energy consumption healing (eng/sec)', unit: 'energy units/s', values: [100, 100, 100, 100, 100],
    status: 'verified', effective: '2019-01-25', sources: ['S9'], section: UPD[540],
    quote: 'Isida: Energy consumption in repair mode is reduced from 100 to 80 u/s.',
    note: 'The official post of 2019-01-24: "when repairing other tanks now gives you an additional 2.5 seconds of action" (10 s -> 12.5 s).',
  },
  {
    id: 'U547-firebird-temperature', item: 'firebird', label: 'Temperature limit', unit: 'temperature units', values: [0.3, 0.44, 0.69, 0.79, 1],
    status: 'verified', effective: '2019-03-01', sources: ['S9'], section: UPD[547],
    quote: 'Firebird: Changes in heating temperature boost: M0: 0.3 -> 0.1; M1: 0.44 -> 0.29; M2: 0.69 -> 0.6; M3: 0.79 -> 0.7; M3+: no change.',
    note: 'The M3 line reads 0.79 -> 0.7 while the July 2019 page still shows 0.79; the old value 0.79 is the same either way. The August 10 2018 patch had "increased temperature limit for beginner and medium MUs levels".',
  },
  {
    id: 'U551-vulcan-overheat-damage', item: 'vulcan', label: 'Damage after overheat (HP/sec)', unit: 'hp/s',
    values: [300, 397.06, 441.18, 529.41, 600], status: 'verified', effective: '2019-04-10', sources: ['S9'], section: UPD[551],
    quote: 'Vulcan: Reduced damage after overheating: M0: 300 -> 90; M1: 397.06 -> 119.12; M2: 441.18 -> 132.35; M3: 529.41 -> 158.82; M3+: 600 -> 180.',
    note: 'The July 2019 page shows 82.5 / 109.19 / 131.32 / 145.59 / 165 (25 % of 330 ... 660), which is not what Update 551 says it set; the change list is followed.',
  },
  {
    id: 'U551-vulcan-barrel-startup', item: 'vulcan', label: 'Barrel startup (sec)', unit: 's', values: [3.5, 3.28, 3.03, 2.74, 2.5],
    status: 'derived', effective: '2019-04-10', sources: ['S9', 'S5'], section: UPD[551],
    quote: 'Vulcan: Reduced barrel spin time by 0.5 s for all modifications.',
    note: 'The July 2019 page shows 3 / 2.78 / 2.53 / 2.24 / 2 for the barrel start-up; +0.5 s gives the values before Update 551. Which of the two barrel rows the change list means is read from the August 2018 post (S5: "slower turning and barrel spin-up before firing").',
  },
];

// ---- changes BEFORE the cutoff that explain why an older snapshot differs from the after-cutoff page ---------------------
// "<item>/<page label>" -> the list entry. Used only to say WHY a value moved; it never changes a value.
const EXPLAINED = {
  'firebird/Damage (HP/sec)': 'Update 521 (2018-08-10): direct damage lowered, 375 -> 200 on M0 (S9, S4)',
  'firebird/Range of min damage (m)': 'Update 521 (2018-08-10): minimal impact distance lowered, 17 -> 15 on M0 (S9)',
  'firebird/Burning time (sec)': 'Update 521 (2018-08-10) and the 2018-08-21 correction of the burn duration on lower modifications (S4, S5)',
  'freeze/Damage (HP/sec)': 'Updates 515 (2018-06-23) and 521 (2018-08-10): damage 375 -> 529 -> 450 on M0 (S9)',
  'freeze/Range of min damage (m)': 'Update 521 (2018-08-10): minimal impact distance lowered, 17 -> 15 on M0 (S9)',
  'thunder/Impact force': 'Update 518 (2018-07-20): "slightly reduced the impact power of the shot" (S9, S2)',
  'thunder/Reload (sec)': 'Update 518 (2018-07-20): "slightly reduced reload time" (S9, S2)',
  'thunder/Range of min damage (m)': 'Update 518 (2018-07-20): "slightly increased the distance of minimal damage" (S9)',
  'thunder/Range of max damage (m)': 'Update 518 (2018-07-20): "considerably increased the distance of maximum damage" (S9)',
  'thunder/Explosion impact': 'Update 518 (2018-07-20): "increased the power of the splash explosion" (S9)',
  'smoky/Critical damage (HP)': 'Update 525 (2018-09-06): "improved critical damage" (S9, S6)',
  'smoky/Range of min damage (m)': 'Update 525 (2018-09-06): "increased the maximum hit range" / weaker falloff starting farther (S9, S6)',
  'smoky/Range of max damage (m)': 'Update 525 (2018-09-06): falloff "will start at a longer range than now" (S6)',
  'shaft/Arcade shot reload (sec)': 'Update 518 (2018-07-20): "slightly reduced the recharge time between shots while NOT in Sniper mode" (S9, S2)',
  'shaft/Range of min damage (m)': 'Update 518 (2018-07-20): range of minimal impact of non-sniper shots reduced two times (S9)',
  'shaft/Weak damage (%)': 'Update 518 (2018-07-20): percentage of weak impact of non-sniper shots reduced two times (S9)',
  'vulcan/Damage (HP/sec)': 'The 2018-08-21 Vulcan changes: "increased damage" (S5)',
  'vulcan/Overheat resistance (sec)': 'The 2018-08-21 Vulcan changes: "longer time before overheating" (S5)',
  'vulcan/Range of min damage (m)': 'The 2018-08-21 Vulcan changes: "increased firing distance" (S5)',
  'vulcan/Range of max damage (m)': 'The 2018-08-21 Vulcan changes: "increased firing distance" (S5)',
  'hammer/Weak damage (%)': 'Update 519 (2018-07-28): "low damage percentage for Hammer increased from 10% to 25%" (S9)',
};

module.exports = { TURRETS, HULLS, MU_MAP, TWINS_RU_LABELS, hullKey, HULL_UNITS, OVERRIDES, EXPLAINED, UPD };

// ---- PUBLISHED: values a change list states as the result of a change BEFORE the cutoff ---------------------------------------
// The page after the cutoff carries the unrounded number; where it rounds to the published one the value is verified by a dated
// source, and the date it took effect is known.
const PUBLISHED = [
  { item: 'ricochet', label: 'Energy per shot (eng/shot)', values: [100, 88, 80, 69, 60], tol: 0.51, effective: '2018-09-25', section: 'September 25 (Update 527)',
    quote: 'Ricochet: reduced the energy cost for shots: M0: 126 -> 100; M1: 121 -> 88; M2: 118 -> 80; M3: 115 -> 69; M3+: 111 -> 60.', sources: ['S9', 'S7'] },
  { item: 'ricochet', label: 'Reloading (eng/sec)', values: [50, 50, 50, 50, 50], tol: 0.01, effective: '2018-09-25', section: 'September 25 (Update 527)',
    quote: 'Ricochet: reduced the reload speed for the energy tank from 83,33 to 50 units per second on all modifications.', sources: ['S9', 'S7'] },
  { item: 'ricochet', label: 'Range of min damage (m)', values: [50, 56, 60, 65, 70], tol: 0.51, effective: '2018-09-25', section: 'September 25 (Update 527)',
    quote: 'Ricochet: reduced the minimal hit range: M0: 70 -> 50; M1: 79 -> 56; M2: 85 -> 60; M3: 93 -> 65; M3+: 100 -> 70.', sources: ['S9', 'S7'] },
  { item: 'firebird', label: 'Damage (HP/sec)', values: [200, 303, 479, 582, 700], tol: 0.51, effective: '2018-08-10', section: 'August 10 (Update 521)',
    quote: 'Firebird: lowered direct damage: M0: 375 -> 200; M1: 454 -> 303; M2: 590 -> 479; M3: 669 -> 582; M3+: 760 -> 700.', sources: ['S9', 'S4'] },
  { item: 'firebird', label: 'Range of min damage (m)', values: [15, 16, 17.8, 18.8, 20], tol: 0.06, effective: '2018-08-10', section: 'August 10 (Update 521)',
    quote: 'Firebird: lowered minimal impact distance: M0: 17 -> 15; M1: 18,6 -> 16; M2: 21,5 -> 17,8; M3: 23,1 -> 18,8; M3+: 25 -> 20.', sources: ['S9', 'S4'] },
  { item: 'firebird', label: 'Weak damage (%)', values: [10, 10, 10, 10, 10], tol: 0.01, effective: '2018-08-10', section: 'August 10 (Update 521)',
    quote: 'Firebird: weak impact percentage increased from 0 to 10%.', sources: ['S9'] },
  { item: 'firebird', label: 'Cone angle (deg)', values: [25, 25, 25, 25, 25], tol: 0.01, effective: '2018-08-10', section: 'August 10 (Update 521)',
    quote: 'Firebird: cone angle increased from 20 to 25 degrees.', sources: ['S9'] },
  { item: 'freeze', label: 'Damage (HP/sec)', values: [450, 582, 635, 794, 900], tol: 0.51, effective: '2018-08-10', section: 'August 10 (Update 521)',
    quote: 'Freeze: lowered damage: M0: 529 -> 450; M1: 647 -> 582; M2: 706 -> 635; M3: 882 -> 794; M3+: 1000 -> 900.', sources: ['S9', 'S4'] },
  { item: 'freeze', label: 'Range of min damage (m)', values: [15, 16.5, 17.1, 18.8, 20], tol: 0.06, effective: '2018-08-10', section: 'August 10 (Update 521)',
    quote: 'Freeze: lowered minimal impact distance: M0: 17 -> 15; M1: 19,3 -> 16,5; M2: 20,3 -> 17,1; M3: 23,1 -> 18,8; M3+: 25 -> 20.', sources: ['S9', 'S4'] },
  { item: 'freeze', label: 'Weak damage (%)', values: [10, 10, 10, 10, 10], tol: 0.01, effective: '2018-08-10', section: 'August 10 (Update 521)',
    quote: 'Freeze: weak impact percentage increased from 0 to 10%.', sources: ['S9'] },
  { item: 'freeze', label: 'Cone angle (deg)', values: [25, 25, 25, 25, 25], tol: 0.01, effective: '2018-08-10', section: 'August 10 (Update 521)',
    quote: 'Freeze: cone angle increased from 20 to 25 degrees.', sources: ['S9'] },
  { item: 'hammer', label: 'Weak damage (%)', values: [25, 25, 25, 25, 25], tol: 0.01, effective: '2018-07-28', section: 'July 28 (Update 519)',
    quote: 'The low damage percentage for Hammer increased from 10% to 25%.', sources: ['S9'] },
];
EXPLAINED['ricochet/Range of min damage (m)'] = 'Update 527 (2018-09-25): minimal hit range reduced, 70 -> 50 on M0 (S9, S7)';
EXPLAINED['ricochet/Energy per shot (eng/shot)'] = 'Update 527 (2018-09-25): energy cost of a shot reduced, 126 -> 100 on M0 (S9, S7)';
module.exports.PUBLISHED = PUBLISHED;

// ---- more explanations (changes before the cutoff that cover a difference between a 2017 and a 2019 snapshot) -----------
Object.assign(EXPLAINED, {
  'smoky/Weak damage (%)': 'Update 525 (2018-09-06): "the damage fall off will be noticeably weaker and will start at a longer range" (S6, S9)',
  'smoky/Range of max damage (m)': 'Update 525 (2018-09-06): the falloff starts at a longer range (S6, S9)',
  'firebird/Heating rate (temp/sec)': 'Update 521 (2018-08-10): "heating up speed became upgradable" (S9); S4: the burning mechanic was reworked',
  'shaft/Range of max damage (m)': 'Update 518 (2018-07-20): the reach of non-sniper shots was changed (S9, S2)',
  'shaft/Energy per arcade shot (eng)': 'Update 518 (2018-07-20): "the amount of energy per shot slightly reduced, and the parameter is no longer upgradable" (S9)',
  'vulcan/Self-heating (temp/sec)': 'The 2018-08-21 Vulcan changes (longer time before overheating, S5)',
  'vulcan/Maximum overheat temperature (temp)': 'The 2018-08-21 Vulcan changes (longer time before overheating, S5)',
  'vulcan/Turret slowdown rate (%)': 'The 2018-08-21 Vulcan changes ("slower turning", S5)',
  'striker/Aiming time (sec)': 'Update 525 (2018-09-06): "reduced target acquiring time for rockets" (S9, S6)',
  'striker/Min projectile speed (m/sec)': 'Update 525 (2018-09-06): "improved the starting speed for rockets" (S9, S6)',
  'striker/Shell angular velocity (deg/sec)': 'Update 525 (2018-09-06): "improved the angle speed for rockets" (S9, S6)',
  'striker/Projectile radius (m)': 'Update 527 (2018-09-25): "splash damage effectiveness was increased" (S7); the radius row was reworked with it',
  'striker/Radius of min splash damage (m)': 'Update 527 (2018-09-25): "splash damage effectiveness was increased" (S7)',
  'striker/Weak splash damage (%)': 'Update 527 (2018-09-25): "splash damage effectiveness was increased" (S7)',
  'hammer/Damage per pellet (HP)': 'a typo of the July 2017 page: its M3 / M3+ cells (101.18 / 105.88) do not fit the 9 pellets of its own damage per shot (952.94 / 1 080); the 2019 page fits',
  'hammer/Damage per clip (HP)': 'a typo of the July 2017 page: 24 477.65 for 2 477.65',
  'shaft/Min Arcade damage (HP)': 'a rounding of the page: 417.35 and 417.53 for the same step',
});

// ---- hull cells where the pages of one date disagree and the arithmetic of the page decides ------------------------------
const HULL_RULES = [
  { item: 'titan', key: 'protection_hp', level: 1, value: 2411.76, status: 'derived', sources: ['mu_titan_before', 'page_titan_2017'],
    note: 'The July 2017 page says 2711.76 and the May 2017 micro-upgrade table 2411.76. Weight and protection of the Titan move together (2 000 -> 1 900, 3 235.29 -> 3 073.53, 4 000 -> 3 800: x0.95); the M1 weight 2 291.18 / 0.95 = 2 411.76, so the table is right and the page cell a typo.' },
];
module.exports.HULL_RULES = HULL_RULES;

// ---- single cells and absent rows -----------------------------------------------------------------------------------------------
const CELL_FIXES = [
  { item: 'freeze', label: 'Range of min damage (m)', level: 3, value: 18.82, status: 'derived', sources: ['S9'],
    note: 'The July 2019 page has the typo "18/32" in this cell. The change list gives 18.8 for it (Update 521 (2018-08-10): "M3: 23,1 -> 18,8"), and the unrounded value follows from the page\'s own line: the earlier table\'s 17 -> 25 maps to 15 -> 20 (M1 19.35 -> 16.47 and M2 20.29 -> 17.06 on the page), so M3 23.12 -> 15 + 5 x (23.12 - 17) / 8 = 18.82.' },
];
// Rows the page after the cutoff has and the snapshot before it does not: the quantity did not exist yet.
const ABSENT_BEFORE = {
  twins: {
    labels: ['Avg splash damage radius (m)', 'Avg damage splash (%)'],
    note: 'Update 529 (2018-10-16) "added new parameters average hit radius and average hit percentage"; the Russian Twins page of 2018-08-26 has no such row: the splash was a two-point falloff (maximum radius 1 m, minimum radius 4 m) until then.',
  },
};
OVERRIDES.push({
  id: 'U441-isida-selfheal', item: 'isida', label: 'Self-healing (%)', unit: '%', values: [0, 0, 0, 0, 0], status: 'verified',
  effective: '2017-02-16', sources: ['S9'], section: 'February 16 (Update 441)',
  quote: 'Changes in the balance of Shaft, Hammer and Isida and their alterations: Removal of self-healing function for Isida.',
  note: 'Neither the July 2017 page nor the July 2019 page lists a self-healing row for Isida; the 2017 balance page still did.',
});
module.exports.CELL_FIXES = CELL_FIXES;
module.exports.ABSENT_BEFORE = ABSENT_BEFORE;
