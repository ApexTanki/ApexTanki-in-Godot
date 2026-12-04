// sources_2018.js -- every document the pre-October-16-2018 balance is read from, with its snapshot URL and local copy.
//
// Raw pages live in client/docs/research/balance_2018/raw (fetched for this work, see fetched.json there) and, for the
// pages an earlier research pass saved, client/docs/research/garage_2017_2019/raw. `role` says what a document may prove:
//   before  - a snapshot BEFORE the cutoff (2018-10-15): a value on it held then, unless a later listed change says otherwise;
//   after   - a snapshot AFTER the cutoff: a value on it held at the cutoff unless a change listed between the two reverts it;
//   change  - the dated change list (old -> new per modification) or an official patch post.
'use strict';
const path = require('path');

const ROOT = path.resolve(__dirname, '..', '..', '..', '..');
const NEW_RAW = path.join(ROOT, 'client', 'docs', 'research', 'balance_2018', 'raw');
const OLD_RAW = path.join(ROOT, 'client', 'docs', 'research', 'garage_2017_2019', 'raw');

const wb = (ts, url) => `https://web.archive.org/web/${ts}/${url}`;

const sources = {};
function add(id, role, kind, file, url, snapshot, note) {
  sources[id] = { id, role, kind, file, url, snapshot, note: note || '' };
}

// ---- item pages after the cutoff (Jul-Aug 2019) --------------------------------------------------------------------
const TURRET_PAGES_2019 = {
  smoky: ['20190723085958', 'Smoky'], firebird: ['20190723093042', 'Firebird'], twins: ['20190818125155', 'Twins'],
  railgun: ['20190723091802', 'Railgun'], isida: ['20190818132234', 'Isida'], thunder: ['20190818130555', 'Thunder'],
  hammer: ['20190723093654', 'Hammer'], freeze: ['20190723093230', 'Freeze'], ricochet: ['20190723103608', 'Ricochet'],
  shaft: ['20190723104956', 'Shaft'], vulcan: ['20190818125202', 'Vulcan'],
};
for (const [id, [ts, name]] of Object.entries(TURRET_PAGES_2019)) {
  add(`page_${id}`, 'after', 'item-page', path.join(OLD_RAW, `turret_${id}_en_2019.html`),
    wb(ts, `https://en.tankiwiki.com/${name}`), ts, 'English wiki turret page, July-August 2019');
}
add('page_striker', 'after', 'item-page', path.join(NEW_RAW, 'turret_striker_en_2019.html'),
  wb('20190723092955', 'https://en.tankiwiki.com/Striker'), '20190723092955', 'English wiki turret page, July 2019');

// ---- micro-upgrade tables before the cutoff ---------------------------------------------------------------------------
const MU_BEFORE = {
  firebird: ['20170521062031', 'Firebird'], freeze: ['20170521061621', 'Freeze'], isida: ['20180111150621', 'Isida'],
  hammer: ['20180112222727', 'Hammer'], twins: ['20180111180722', 'Twins'], ricochet: ['20170523052456', 'Ricochet'],
  smoky: ['20170521054028', 'Smoky'], thunder: ['20180114190109', 'Thunder'], railgun: ['20180111181523', 'Railgun'],
  shaft: ['20180111113213', 'Shaft'], vulcan: ['20170519110409', 'Vulcan'],
  wasp: ['20170519062108', 'Wasp'], hornet: ['20170521060622', 'Hornet'], hunter: ['20180111114129', 'Hunter'],
  viking: ['20180111180541', 'Viking'], dictator: ['20180111182346', 'Dictator'], titan: ['20170519061742', 'Titan'],
  mammoth: ['20180111180759', 'Mammoth'],
};
for (const [id, [ts, name]] of Object.entries(MU_BEFORE)) {
  add(`mu_${id}_before`, 'before', 'mu-page', path.join(OLD_RAW, `mu_${id}_${ts}.html`),
    wb(ts, `https://en.tankiwiki.com/Micro-upgrades_${name}`), ts, 'English wiki micro-upgrades page, 2017-2018');
}

// ---- the change list ------------------------------------------------------------------------------------------------
add('S9', 'change', 'changelog', path.join(OLD_RAW, 'updates_en_20191215.html'),
  wb('20191215082115', 'https://en.tankiwiki.com/Updates'), '20191215082115',
  'English wiki "Updates" page, December 2019 snapshot: dated lists with old -> new values per modification');

const POSTS = {
  S1: ["xt-skins-drones-balance-update", "https://tankionline.com/en/2018/06/xt-skins-drones-balance-update/", "2018-06-22"],
  S2: ["juggernaut-balance-new-xts", "https://tankionline.com/en/2018/07/juggernaut-balance-new-xts/", "2018-07-19"],
  S4: ["balance-mm-sandbox-smoky-xt-new-paints", "https://tankionline.com/en/2018/08/balance-mm-sandbox-smoky-xt-new-paints/", "2018-08-09"],
  S5: ["turret-balance-nuclear-energy", "https://tankionline.com/en/2018/08/turret-balance-nuclear-energy/", "2018-08-20"],
  S6: ["mm-turret-balance-gifts", "https://tankionline.com/en/2018/09/mm-turret-balance-gifts/", "2018-09-06"],
  S7: ["maps-turret-balance-new-xt", "https://tankionline.com/en/?p=27785", "2018-09-24"],
  S8: ["turret-balance-holiday-paint-update", "https://tankionline.com/en/2018/10/turret-balance-holiday-paint-update/", "2018-10-15"],
  S10: ["overdrives-release", "https://tankionline.com/en/2019/04/overdrives-release/", "2019-04"],
  S11: ["important-changes-game", "https://tankionline.com/en/2019/01/important-changes-game/", "2019-01"],
};
for (const [id, [slug, url, date]] of Object.entries(POSTS)) {
  add(id, 'change', 'official-post', path.join(NEW_RAW, 'posts', `${id}.html`), url, date,
    'Official Tanki Online news post (read from the live site 2026-10-14)');
}

module.exports = { sources, ROOT, NEW_RAW, OLD_RAW, wb, add, TURRET_PAGES_2019, MU_BEFORE, POSTS };
