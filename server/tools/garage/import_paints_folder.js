// Decides WHICH paints of the owner's `paints` folder the game takes, their ids, texts, prices and container tiers (owner request of
// 2026-10-06: "put absolutely every paint of this folder into the game"; the container drops only the paints the owner named),
// and writes the tables generate_garage.js turns into C#:
//
//   server/tools/garage/paints_folder.json     every folder paint that is not already a garage paint (container-less: /addpaint only,
//                                              unless a container tier names it)
//   server/tools/garage/container_tiers.json   the owner's four drop tiers resolved to catalog ids (+ the names found nowhere)
//
// It also rewrites the client's colormaps.json (client/gamedata/protlvk_data): the 513 TLVK entries of 1.0.3b leave, the new
// ones come in, and every animated paint gets the TL sheet and its `frame` block.
//
//   godot --headless --path client/game res://tools/import_paints_folder.tscn ++ --stage=scan --paints=<folder> --out=<scan.json>
//   node server/tools/garage/import_paints_folder.js --scan=<scan.json> --paints=<folder> --tl=<TL folder>      (this script)
//   godot --headless --path client/game res://tools/import_paints_folder.tscn ++ --stage=copy --paints=<folder> --tl=<TL folder>
//   node server/tools/garage/generate_garage.js
//
// Usage: node import_paints_folder.js --scan=<scan.json> --paints=<paints folder> --tl=<TL folder> [--dry]
//   (--dry prints the counts and writes nothing)
//
// Rules (each prints how many it applied):
//   - a folder paint whose id is already a garage paint (the 5 originals and the 42 reference paints) keeps the garage art and the
//     garage item: it is not imported again, but it can still be named by a container tier;
//   - purple, carbon and cobalt are never imported: the startup migration deletes those ids at every start;
//   - an id that already has a colormap outside tlvk/ (root, special, holiday, football) reuses it, so no second picture is shipped;
//   - a paint that TL has as an animated sheet (multiframe_textures) gets that sheet and its frame block, container tier or not
//     (owner request of 2026-10-07: "all animated paints has no animations" - before, only the tiers' paints were animated);
//   - the id is TL's id when TL names the paint the same (so a paint someone already owns keeps its id), else the folder name
//     normalised to [a-z0-9_].
// Prices: a paint of a container tier costs its tier's price (which is also half of the duplicate payout); any other paint costs
// by the folder's own rarity (owner_container_lists.json "rarityPrices"). The numbers are ASSUMPTIONS, tune them there and rerun.
'use strict';
const fs = require('fs');
const path = require('path');

const HERE = __dirname;
const REPO = path.resolve(HERE, '..', '..', '..');
const OUT_PAINTS = path.join(HERE, 'paints_folder.json');
const OUT_TIERS = path.join(HERE, 'container_tiers.json');
const LISTS = path.join(HERE, 'owner_container_lists.json');
const COLORMAP_INDEX = path.join(REPO, 'client', 'gamedata', 'protlvk_data', 'colormaps.json');
const NEVER_IMPORT = new Set(['purple', 'carbon', 'cobalt']);
const PLACEHOLDER = /^(|-|steam|todo)$/i;

function fail(message) {
  console.error('import_paints_folder: ' + message);
  process.exit(1);
}

function parseArgs() {
  const options = {};
  for (const argument of process.argv.slice(2)) {
    if (!argument.startsWith('--')) continue;
    const separator = argument.indexOf('=');
    if (separator < 0) options[argument.slice(2)] = true;
    else options[argument.slice(2, separator)] = argument.slice(separator + 1);
  }
  return options;
}

function readJson(file) {
  return JSON.parse(fs.readFileSync(file, 'utf8').replace(/^﻿/, ''));
}

function clean(text) {
  return String(text || '').replace(/[​-‏⁠﻿‪-‮]/g, '').replace(/\s+/g, ' ').trim();
}

// [a-z0-9_] only; a leading digit gets a "p_" prefix (the rule of the TLVK import, so an id someone owns does not change).
function normaliseId(id) {
  let out = clean(id).toLowerCase().replace(/['’]/g, '').replace(/[^a-z0-9_]+/g, '_').replace(/_+/g, '_').replace(/^_|_$/g, '');
  if (/^[0-9]/.test(out)) out = 'p_' + out;
  return out;
}

// The key two spellings of one name share: letters and digits only, lower case.
function nameKey(name) {
  return clean(name).toLowerCase().replace(/['’]/g, '').replace(/[^a-z0-9]+/g, '');
}

function sniffExtension(file) {
  const head = fs.readFileSync(file).subarray(0, 4);
  return head[0] === 0x89 && head[1] === 0x50 && head[2] === 0x4e && head[3] === 0x47 ? 'png' : 'jpg';
}

function findTexture(folder) {
  for (const name of ['texture.png', 'texture.jpg', 'texture.jpeg']) {
    if (fs.existsSync(path.join(folder, name))) return name;
  }
  return null;
}

function garagePaintIds() {
  const source = fs.readFileSync(path.join(REPO, 'server/src/Arena.Server/Garage/GarageCatalog.cs'), 'utf8')
    + fs.readFileSync(path.join(REPO, 'server/src/Arena.Server/Garage/GarageCatalog.ReferencePaints.cs'), 'utf8');
  return new Set([...source.matchAll(/Paint\(\s*"([a-z0-9_]+)"/g)].map((m) => m[1]));
}

function main() {
  const options = parseArgs();
  if (!options.scan || !options.paints || !options.tl) fail('usage: node import_paints_folder.js --scan=<scan.json> --paints=<paints folder> --tl=<TL folder> [--dry]');
  const paintsRoot = String(options.paints).replace(/\\/g, '/').replace(/\/$/, '');
  const tl = String(options.tl).replace(/\\/g, '/').replace(/\/$/, '');
  const scan = readJson(options.scan);
  const lists = readJson(LISTS);
  const tlConfig = readJson(tl + '/configs/paints.json');
  const animatedTl = new Set(fs.readdirSync(tl + '/multiframe_textures').filter((d) => d.startsWith('paint_')).map((d) => d.slice(6)));
  const staticTl = new Set(fs.readdirSync(tl + '/textures').filter((d) => d.startsWith('paint_')).map((d) => d.slice(6)));
  const garageIds = garagePaintIds();
  if (garageIds.size !== 47) fail('expected 47 garage paints (5 original + 42 reference), found ' + garageIds.size);

  // TL's config by the English name (letters and digits only); among several, the one that has a texture wins.
  const tlByName = new Map();
  for (const entry of tlConfig) {
    const key = nameKey(entry.nameEN);
    if (!key) continue;
    const has = staticTl.has(entry.id) || animatedTl.has(entry.id);
    const known = tlByName.get(key);
    if (!known || (has && !(staticTl.has(known.id) || animatedTl.has(known.id)))) tlByName.set(key, entry);
  }

  // 1. Every folder paint.
  const folders = fs.readdirSync(paintsRoot, { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name).sort();
  const taken = new Set();
  const found = [];
  for (const folder of folders) {
    const dir = paintsRoot + '/' + folder;
    const info = readJson(dir + '/info.json');
    const texture = findTexture(dir);
    if (!texture) fail(folder + ': no texture file');
    const entry = tlByName.get(nameKey(info.name || folder));
    const tlId = entry && (staticTl.has(entry.id) || animatedTl.has(entry.id)) ? entry.id : null;
    let id = normaliseId(tlId || folder);
    if (!id) fail(folder + ': no usable id');
    for (let n = 2; taken.has(id); n++) id = normaliseId(tlId || folder) + '_' + n;
    taken.add(id);
    found.push({ folder, id, tlId, entry: tlId ? entry : null, info, texture });
  }

  // 2. The owner's tiers: each name to an id (a garage paint, else a folder paint), or "not found".
  const byKey = new Map();
  for (const paint of found) byKey.set(nameKey(paint.info.name || paint.folder), paint);
  const tiers = [];
  const notFound = [];
  const tierOf = new Map();
  const garageInTiers = [];
  for (const tier of lists.tiers) {
    const ids = [];
    for (const name of tier.names) {
      const key = nameKey(name);
      let id = null;
      if (garageIds.has(normaliseId(name))) {
        id = normaliseId(name);
        garageInTiers.push(id);
      } else if (byKey.has(key)) {
        id = byKey.get(key).id;
      }
      if (id === null) { notFound.push(name); continue; }
      if (tierOf.has(id)) fail('"' + name + '" (' + id + ') is in two tiers: ' + tierOf.get(id) + ' and ' + tier.name);
      tierOf.set(id, tier.name);
      ids.push(id);
    }
    tiers.push({ name: tier.name, title: tier.title, wireRarity: tier.wireRarity, weight: tier.weight, price: tier.price, paints: ids });
  }

  // 3. The paints to import and what ships for each.
  const rarityPrices = lists.rarityPrices;
  const index = readJson(COLORMAP_INDEX);
  const existing = new Map(index.data.filter((e) => !String(e.file).startsWith('tlvk/')).map((e) => [e.id, e]));
  const stats = { garage: 0, never: 0, reused: 0, copied: 0, sheets: 0 };
  const paints = [];
  const colormapPlan = [];
  for (const paint of found) {
    if (NEVER_IMPORT.has(paint.id)) { stats.never++; console.log('never imported: ' + paint.folder + ' (' + paint.id + ')'); continue; }
    if (garageIds.has(paint.id)) { stats.garage++; continue; }
    const rarity = String(paint.info.rarity || 'common').toLowerCase();
    if (!(rarity in rarityPrices)) fail(paint.folder + ': unknown rarity ' + rarity);
    const tierName = tierOf.get(paint.id);
    const tier = tierName ? tiers.find((t) => t.name === tierName) : null;
    const scanned = scan[paint.folder];
    if (!scanned || !/^#[0-9a-f]{6}$/.test(String(scanned.avg))) fail(paint.folder + ': the scan has no colour (rerun the scan stage)');
    const entry = paint.entry;
    const nameEn = clean(paint.info.name) || paint.folder;
    let nameRu = clean(entry && entry.nameRU) || nameEn;
    if (!/[Ѐ-ӿ]/.test(nameRu)) nameRu = 'Краска «' + nameRu + '»';
    let descriptionEn = clean(paint.info.description).replace(/\s*See also:\s*Paints\s*$/i, '').trim();
    if (PLACEHOLDER.test(descriptionEn)) descriptionEn = 'A paint from the containers.';
    let descriptionRu = clean(entry && entry.descriptionRU);
    if (PLACEHOLDER.test(descriptionRu)) descriptionRu = 'Краска из контейнеров.';

    const animated = Boolean(paint.tlId) && animatedTl.has(paint.tlId);
    let plan;
    if (animated) {
      const frame = readJson(tl + '/multiframe_textures/paint_' + paint.tlId + '/frame.json');
      plan = { id: paint.id, mode: 'sheet', source: tl + '/multiframe_textures/paint_' + paint.tlId + '/image.png', file: 'tlvk/' + paint.id + '.png',
        frame: { frameWidth: frame.frameWidth, frameHeight: frame.frameHeight, fps: frame.fps, numFrames: frame.numFrames } };
      stats.sheets++;
    } else if (existing.has(paint.id)) {
      plan = { id: paint.id, mode: 'existing' };
      stats.reused++;
    } else {
      plan = { id: paint.id, mode: 'copy', source: paintsRoot + '/' + paint.folder + '/' + paint.texture, file: 'tlvk/' + paint.id + '.' + sniffExtension(paintsRoot + '/' + paint.folder + '/' + paint.texture) };
      stats.copied++;
    }
    colormapPlan.push(plan);
    paints.push({
      id: paint.id, folder: paint.folder, tlId: paint.tlId, rarity,
      price: tier ? tier.price : rarityPrices[rarity],
      name: { en: nameEn, ru: nameRu },
      description: { en: descriptionEn, ru: descriptionRu },
      color: scanned.avg,
      animated: plan.mode === 'sheet',
    });
  }

  // 4. Report.
  const perRarity = {};
  for (const paint of paints) perRarity[paint.rarity] = (perRarity[paint.rarity] || 0) + 1;
  console.log('folder paints: ' + found.length + '; imported ' + paints.length + ' ' + JSON.stringify(perRarity));
  console.log('left out: ' + JSON.stringify({ alreadyGaragePaint: stats.garage, neverImported: stats.never }));
  console.log('colormaps: ' + JSON.stringify({ reusedExisting: stats.reused, copiedStill: stats.copied, animatedSheet: stats.sheets }));
  for (const tier of tiers) console.log('tier ' + tier.name + ' (rarity ' + tier.wireRarity + ', weight ' + tier.weight + ', price ' + tier.price + '): ' + tier.paints.length + ' paints');
  console.log('garage paints named by a tier: ' + garageInTiers.length);
  console.log('names found nowhere (' + notFound.length + '): ' + notFound.join(', '));
  console.log('animated: ' + paints.filter((p) => p.animated).map((p) => p.id).join(', '));
  const clashes = colormapPlan.filter((p) => p.mode === 'sheet' && existing.has(p.id)).map((p) => p.id);
  console.log('sheets that replace an existing colormap entry: ' + (clashes.join(', ') || '-'));
  if (options.dry) return;

  const tierTable = {
    format: 'container-tiers-v1',
    source: 'owner_container_lists.json (the owner\'s message of 2026-10-06), resolved by import_paints_folder.js',
    tiers,
    notFound,
  };
  fs.writeFileSync(OUT_TIERS, JSON.stringify(tierTable, null, 1) + '\n');
  fs.writeFileSync(OUT_PAINTS, JSON.stringify({
    format: 'folder-paints-v1',
    source: 'the owner\'s paints folder (655 paints: info.json + banner + texture each); selected by import_paints_folder.js',
    paints,
  }, null, 1) + '\n');
  console.log('wrote ' + path.relative(REPO, OUT_PAINTS) + ' and ' + path.relative(REPO, OUT_TIERS));

  // 5. colormaps.json: the TLVK tail of 1.0.3b goes, the new entries come in. The file round-trips JSON.stringify with tabs and CRLF.
  index.data = index.data.filter((e) => !String(e.file).startsWith('tlvk/'));
  const byId = new Map(index.data.map((e) => [e.id, e]));
  for (const plan of colormapPlan) {
    if (plan.mode === 'existing') continue;
    const here = byId.get(plan.id);
    if (plan.mode === 'sheet' && here) {
      if (!here.frame) { here.file = plan.file; here.frame = plan.frame; }
      continue;
    }
    const row = { id: plan.id, file: plan.file, resistances: [] };
    if (plan.frame) row.frame = plan.frame;
    index.data.push(row);
    byId.set(plan.id, row);
  }
  fs.writeFileSync(COLORMAP_INDEX, JSON.stringify(index, null, '\t').replace(/\n/g, '\r\n'));
  console.log('colormaps.json: ' + index.data.length + ' entries');
}

main();
