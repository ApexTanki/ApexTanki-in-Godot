// Resolves the owner's container paint list of 2026-10-25 (owner_container_paints.json: names grouped by six rarities) to catalog
// ids and writes what the generator and the client need (docs/GARAGE_SPEC.md §10.2, §12.9):
//
//   server/tools/garage/container_paints.json       every listed paint's id and rarity, the six pools' weights, the names found nowhere
//   client/gamedata/protlvk_data/colormaps.json     an entry for every listed paint of paints_folder.json (an animated one: the TL
//                                                    sheet and its frame block), the rest of the file untouched
//   client/deploy/windows/packer/paint_colormap_ids.json   the listed folder paints join the ids the release pack ships
//
// A name is a garage paint (GarageCatalog.cs, GarageCatalog.ReferencePaints.cs) when one has that English name, else a paint of
// paints_folder.json with that English name (letters and digits only, lower case; "Snowman (paint)" is "Snowman"). A name listed
// under two rarities drops at the rarer one. Only the folder paints of the list come back into the catalog (generate_garage.js);
// the others stay removed. Then copy the art and regenerate:
//
//   node server/tools/garage/select_container_paints.js --tl=<TL folder> [--dry]
//   godot --headless --path client/game res://tools/import_paints_folder.tscn ++ --stage=copy --paints=<folder> --tl=<TL folder>
//   node server/tools/garage/generate_garage.js
'use strict';
const fs = require('fs');
const path = require('path');

const HERE = __dirname;
const REPO = path.resolve(HERE, '..', '..', '..');
const OWNER_FILE = path.join(HERE, 'owner_container_paints.json');
const PAINTS_FILE = path.join(HERE, 'paints_folder.json');
const OUT_FILE = path.join(HERE, 'container_paints.json');
const GARAGE_DIR = path.join(REPO, 'server', 'src', 'Arena.Server', 'Garage');
const COLORMAP_INDEX = path.join(REPO, 'client', 'gamedata', 'protlvk_data', 'colormaps.json');
const PACK_IDS = path.join(REPO, 'client', 'deploy', 'windows', 'packer', 'paint_colormap_ids.json');

function fail(message) {
  console.error('select_container_paints: ' + message);
  process.exit(1);
}

function readJson(file) {
  return JSON.parse(fs.readFileSync(file, 'utf8').replace(/^﻿/, ''));
}

function nameKey(name) {
  return String(name).toLowerCase().replace(/\(paint\)/g, '').replace(/['’]/g, '').replace(/[^a-z0-9]+/g, '');
}

// The garage's own paints by English name: Paint("id", "Name", ...) and ReferencePaint("id", "Name", ...).
function garagePaintsByName() {
  const source = fs.readFileSync(path.join(GARAGE_DIR, 'GarageCatalog.cs'), 'utf8')
    + fs.readFileSync(path.join(GARAGE_DIR, 'GarageCatalog.ReferencePaints.cs'), 'utf8');
  const byName = new Map();
  for (const m of source.matchAll(/Paint\(\s*"([a-z0-9_]+)",\s*"([^"]+)"/g)) byName.set(nameKey(m[2]), m[1]);
  return byName;
}

function sniffExtension(file) {
  const head = fs.readFileSync(file).subarray(0, 4);
  return head[0] === 0x89 && head[1] === 0x50 && head[2] === 0x4e && head[3] === 0x47 ? 'png' : 'jpg';
}

function main() {
  const options = Object.fromEntries(process.argv.slice(2).filter((a) => a.startsWith('--')).map((a) => {
    const i = a.indexOf('=');
    return i < 0 ? [a.slice(2), true] : [a.slice(2, i), a.slice(i + 1)];
  }));
  if (!options.tl) fail('usage: node select_container_paints.js --tl=<TL folder> [--paints=<paints folder>] [--dry]');
  const tl = String(options.tl).replace(/\\/g, '/').replace(/\/$/, '');
  const paintsRoot = String(options.paints || path.join(REPO, '..', 'paints')).replace(/\\/g, '/').replace(/\/$/, '');

  const owner = readJson(OWNER_FILE);
  if (owner.format !== 'owner-container-paints-v1') fail('owner_container_paints.json: unknown format ' + owner.format);
  const folder = readJson(PAINTS_FILE).paints;
  const folderByName = new Map();
  for (const paint of folder) {
    const key = nameKey(paint.name.en);
    if (!folderByName.has(key)) folderByName.set(key, paint);
  }
  const garage = garagePaintsByName();

  // 1. Each name to an id; a paint listed under two rarities keeps the rarer one (the later of the six).
  const order = owner.rarities.map((r) => r.name);
  const rarityOf = new Map();
  const notFound = [];
  for (const rarity of order) {
    for (const name of owner.names[rarity] || []) {
      const key = nameKey(name);
      const id = garage.get(key) || folderByName.get(key)?.id;
      if (!id) { notFound.push(name); continue; }
      const known = rarityOf.get(id);
      if (known && known !== rarity) console.log('listed twice: ' + name + ' (' + known + ', ' + rarity + ') drops as ' + rarity);
      rarityOf.set(id, rarity);
    }
  }
  const rarities = owner.rarities.map((r) => ({ ...r, paints: [...rarityOf].filter(([, rarity]) => rarity === r.name).map(([id]) => id) }));
  for (const r of rarities) console.log(r.name + ': ' + r.paints.length + ' paints, weight ' + r.weight + ', wire rarity ' + r.wireRarity);
  console.log('names found nowhere (' + notFound.length + '): ' + (notFound.join(', ') || '-'));

  // 2. The colormaps of the listed folder paints.
  const folderById = new Map(folder.map((p) => [p.id, p]));
  const listedFolder = [...rarityOf.keys()].filter((id) => folderById.has(id)).map((id) => folderById.get(id));
  const index = readJson(COLORMAP_INDEX);
  const byId = new Map(index.data.map((e) => [e.id, e]));
  const stats = { reused: 0, still: 0, sheet: 0, sheetOverExisting: 0 };
  for (const paint of listedFolder) {
    const here = byId.get(paint.id);
    if (paint.animated) {
      const frame = readJson(tl + '/multiframe_textures/paint_' + paint.tlId + '/frame.json');
      const block = { frameWidth: frame.frameWidth, frameHeight: frame.frameHeight, fps: frame.fps, numFrames: frame.numFrames };
      if (here && here.frame) { stats.reused++; continue; }
      if (here) { here.file = 'tlvk/' + paint.id + '.png'; here.frame = block; stats.sheetOverExisting++; continue; }
      const row = { id: paint.id, file: 'tlvk/' + paint.id + '.png', resistances: [], frame: block };
      index.data.push(row);
      byId.set(paint.id, row);
      stats.sheet++;
      continue;
    }
    if (here) { stats.reused++; continue; }
    const source = paint.tlTexture
      ? tl + '/textures/paint_' + paint.tlId + '/image.png'
      : paintsRoot + '/' + paint.folder + '/' + ['texture.png', 'texture.jpg', 'texture.jpeg'].find((n) => fs.existsSync(paintsRoot + '/' + paint.folder + '/' + n));
    if (!fs.existsSync(source)) fail(paint.id + ': no texture at ' + source);
    const row = { id: paint.id, file: 'tlvk/' + paint.id + '.' + sniffExtension(source), resistances: [] };
    index.data.push(row);
    byId.set(paint.id, row);
    stats.still++;
  }
  console.log('folder paints listed: ' + listedFolder.length + ' (animated ' + listedFolder.filter((p) => p.animated).length + '); colormaps ' + JSON.stringify(stats));
  console.log('listed paints without an animation sheet (stills): ' + listedFolder.filter((p) => !p.animated && ['legendary', 'exotic'].includes(rarityOf.get(p.id))).map((p) => p.name.en).join(', '));
  if (options.dry) return;

  fs.writeFileSync(OUT_FILE, JSON.stringify({
    format: 'container-paints-v1',
    source: 'owner_container_paints.json (the owner\'s message of 2026-10-25), resolved by select_container_paints.js',
    rarities,
    notFound,
  }, null, 1) + '\n');
  fs.writeFileSync(COLORMAP_INDEX, JSON.stringify(index, null, '\t').replace(/\n/g, '\r\n'));

  const pack = readJson(PACK_IDS);
  const ids = new Set(pack.ids);
  for (const paint of listedFolder) ids.add(paint.id);
  pack.ids = [...ids].sort();
  fs.writeFileSync(PACK_IDS, JSON.stringify(pack, null, 2) + '\n');
  console.log('wrote container_paints.json, colormaps.json (' + index.data.length + ' entries) and paint_colormap_ids.json (' + pack.ids.length + ' ids)');
}

main();
