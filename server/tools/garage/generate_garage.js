// Generates the garage tables of docs/GARAGE_2017_2019_SPEC.md from their data files (the twin of
// server/tools/rsc/generate_catalogs.js):
//
//   server/tools/garage/skins.json        ->  server/src/Arena.Server/Garage/GarageCatalog.Skins.g.cs         the skins (§4.2, §4.4)
//   server/tools/garage/paints_folder.json, container_tiers.json, retired_paints.json
//                                          ->  server/src/Arena.Server/Garage/GarageCatalog.FolderPaints.g.cs  the paints of the owner's paints folder (or, while
//                                                                                                         the file says "removed", their ids only), the
//                                                                                                         container's four drop tiers and the retired TLVK paints
//                                                                                                         (import_paints_folder.js writes the first two JSON files)
//
// The output is data only: the records it fills and the lookups over them are hand-written (GarageCatalog.Skins.cs).
// Every row carries the citations its JSON holds for it.
//
// Usage: node generate_garage.js                    (writes the generated files)
//        node generate_garage.js --skins-only       (writes only GarageCatalog.Skins.g.cs; with --check, checks only that file)
//        node generate_garage.js --check            (exits 1 when a file on disk differs from what it would write)
//        node generate_garage.js --verify-sources   (also hashes every texture source that exists on this machine and
//                                                    exits 1 when one differs from the SHA-256 skins.json records)
'use strict';
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const HERE = __dirname;
const SKINS_FILE = path.join(HERE, 'skins.json');
const SKINS_CS_OUT = path.resolve(HERE, '..', '..', 'src', 'Arena.Server', 'Garage', 'GarageCatalog.Skins.g.cs');
const PAINTS_FILE = path.join(HERE, 'paints_folder.json');
const TIERS_FILE = path.join(HERE, 'container_tiers.json');
const POOLS_FILE = path.join(HERE, 'container_paints.json');
const RETIRED_FILE = path.join(HERE, 'retired_paints.json');
const GARAGE_DIR = path.resolve(HERE, '..', '..', 'src', 'Arena.Server', 'Garage');
const PAINTS_CS_OUT = path.join(GARAGE_DIR, 'GarageCatalog.FolderPaints.g.cs');

// The game's items in garage order (GarageCatalog.BuildDefaultItems), with the folder the tank pipeline keeps each in
// (client TankParts.ITEM_FOLDER_ALIASES: firebird is "flamethrower").
const HULLS = ['wasp', 'hornet', 'hunter', 'viking', 'dictator', 'titan', 'mammoth'];
const TURRETS = ['smoky', 'firebird', 'twins', 'railgun', 'isida', 'thunder', 'hammer', 'freeze', 'ricochet', 'shaft', 'vulcan'];
const FOLDER_ALIASES = { firebird: 'flamethrower' };

// Skin type id -> the GarageSkinTypes constant of GarageCatalog.Skins.cs. Since 2026-10-15 (owner request: "on weapons and tanks, in
// the skin selection leave only Legacy, XT and Tanki X XT skins") the types are XT, Legacy and Tanki X XT ("tx", the TL skin
// "tx_xt", an own-model type); Prime, Demonic, Ultra and Dark (pr, dc, ut, dk) left the game and are refused here.
const TYPE_CONSTANTS = { xt: 'Xt', lc: 'Legacy', tx: 'TankiXXt' };
const OWN_MODEL_TYPES = new Set(['tx']);

function fail(message) {
  throw new Error('generate_garage: ' + message);
}

// A C# string literal.
function cs(text) {
  if (typeof text !== 'string') fail('not a string: ' + text);
  return '"' + text.replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\r/g, '').replace(/\n/g, '\\n') + '"';
}

// One line of a C# comment: no line breaks, no comment terminators.
function comment(text) {
  return String(text).replace(/\s+/g, ' ').trim();
}

// ── skins ────────────────────────────────────────────────────────────────────────────────────────────────

function readSkins() {
  const doc = JSON.parse(fs.readFileSync(SKINS_FILE, 'utf8'));
  const skins = doc.skins;
  if (!Array.isArray(skins) || skins.length === 0) fail('skins.json holds no "skins" array');
  const seen = new Set();
  for (const skin of skins) {
    const where = 'skin ' + JSON.stringify(skin.id);
    if (typeof skin.id !== 'string' || !/^[a-z]+_[a-z]+$/.test(skin.id)) fail(where + ': bad id');
    if (seen.has(skin.id)) fail(where + ': listed twice');
    seen.add(skin.id);
    const isHull = HULLS.includes(skin.itemId);
    const isTurret = TURRETS.includes(skin.itemId);
    if (!isHull && !isTurret) fail(where + ': itemId ' + skin.itemId + ' is not a turret or hull of the game');
    if (skin.kind !== (isHull ? 'hull' : 'turret')) fail(where + ': kind ' + skin.kind + ' does not match its item');
    if (!(skin.type in TYPE_CONSTANTS)) fail(where + ': unknown type ' + skin.type + ' (the types are ' + Object.keys(TYPE_CONSTANTS).join(', ') + '; pr, dc, ut and dk were removed on 2026-10-15)');
    if (OWN_MODEL_TYPES.has(skin.type) && skin.mesh !== 'own') fail(where + ': a ' + skin.type + ' skin is an own-model row (mesh "own")');
    // A skin id is <item>_<type>.
    if (skin.id !== skin.itemId + '_' + skin.type) fail(where + ': the id must be <itemId>_<type>');
    if (skin.folder !== (FOLDER_ALIASES[skin.itemId] || skin.itemId)) fail(where + ': folder ' + skin.folder);
    if (skin.geometryModification !== 0 && skin.geometryModification !== 3) fail(where + ': geometryModification must be 0 or 3 (spec §4.4)');
    // The own-model route (spec §4.4 "The own-model route"): a row with a model of its own — a hull row also its tread image.
    if ('modelSource' in skin) {
      if (skin.mesh !== 'own' || skin.geometryModification !== 3) fail(where + ': a modelSource row has mesh "own" and geometryModification 3');
      if (!/.(3ds|a3d)$/i.test(skin.modelSource)) fail(where + ': modelSource is not a .3ds or .a3d file');
      if (!/^[0-9a-f]{64}$/.test(String(skin.modelSha256))) fail(where + ': modelSha256 is not a SHA-256');
      if ((skin.kind === 'hull') !== ('tracksSource' in skin)) fail(where + ': a hull model row has a tracksSource, a turret model row has none');
      if ('tracksSource' in skin && !/^[0-9a-f]{64}$/.test(String(skin.tracksSha256))) fail(where + ': tracksSha256 is not a SHA-256');
    } else if (skin.mesh === 'own') {
      fail(where + ': mesh "own" needs a modelSource');
    }
    for (const key of ['name', 'description']) {
      for (const language of ['en', 'ru']) {
        if (typeof skin[key]?.[language] !== 'string' || skin[key][language].trim() === '') fail(where + ': ' + key + '.' + language + ' is empty');
      }
    }
    if (skin.price !== null && !(Number.isInteger(skin.price) && skin.price > 0)) fail(where + ': price must be a positive integer or null');
    for (const key of ['detailsSource', 'lightmapSource', 'modelSource', 'tracksSource']) {
      if (!(key in skin)) {
        if (key === 'detailsSource' || key === 'lightmapSource') fail(where + ': no ' + key);
        continue;
      }
      const root = String(skin[key]).split('/')[0];
      if (!(root in doc.sourceRoots)) fail(where + ': ' + key + ' has no root in sourceRoots');
    }
    for (const key of ['detailsSha256', 'lightmapSha256']) {
      if (!/^[0-9a-f]{64}$/.test(String(skin[key]))) fail(where + ': ' + key + ' is not a SHA-256');
    }
  }
  return doc;
}

function skinsCs(doc) {
  const lines = [];
  lines.push('// <auto-generated>');
  lines.push('//   GENERATED by server/tools/garage/generate_garage.js from server/tools/garage/skins.json');
  lines.push('//   (docs/GARAGE_2017_2019_SPEC.md §4.2, §4.4). Do not edit by hand: edit skins.json and run');
  lines.push('//   `node server/tools/garage/generate_garage.js`.');
  lines.push('// </auto-generated>');
  lines.push('#nullable enable');
  lines.push('');
  lines.push('namespace Arena.Server.Garage;');
  lines.push('');
  lines.push('/// <summary>');
  lines.push(`/// The ${doc.skins.length} skins of docs/GARAGE_2017_2019_SPEC.md §4.2, in that table's order, verbatim from`);
  lines.push('/// <c>server/tools/garage/skins.json</c>: the id, the turret or hull it belongs to, its type, the name and description');
  lines.push('/// (en, ru) and the crystal price. <see cref="GarageCatalog"/> reads them (<c>GarageCatalog.Skins.cs</c>); the texture');
  lines.push('/// sources and the mesh a skin is built on are the client pipeline\'s business and stay in the JSON.');
  lines.push('/// </summary>');
  lines.push('public sealed partial class GarageCatalog');
  lines.push('{');
  lines.push('    private static GarageSkin[] GeneratedSkins() =>');
  lines.push('    [');
  doc.skins.forEach((skin, index) => {
    const cite = skin.cite || {};
    lines.push(`        // ${index + 1}. ${skin.id} — ${comment(cite.list)}`);
    lines.push(`        //    texts ${comment(cite.texts)}; price ${comment(cite.price)}; mesh ${comment(skin.mesh)}, UV ${comment(cite.uv)}`);
    lines.push(`        new(${cs(skin.id)}, ${cs(skin.itemId)}, GarageSkinTypes.${TYPE_CONSTANTS[skin.type]},`);
    lines.push(`            new(${cs(skin.name.en)}, ${cs(skin.name.ru)}),`);
    lines.push('            new(');
    lines.push(`                ${cs(skin.description.en)},`);
    lines.push(`                ${cs(skin.description.ru)}),`);
    lines.push(`            Price: ${skin.price === null ? 'null' : skin.price}),`);
  });
  lines.push('    ];');
  lines.push('}');
  return lines.join('\n') + '\n';
}

// Hashes every texture source that exists here; a root that is not on this machine is reported and skipped.
function verifySources(doc) {
  let checked = 0;
  let missing = 0;
  let wrong = 0;
  for (const skin of doc.skins) {
    for (const [sourceKey, hashKey] of [['detailsSource', 'detailsSha256'], ['lightmapSource', 'lightmapSha256'], ['modelSource', 'modelSha256'], ['tracksSource', 'tracksSha256']]) {
      const tagged = skin[sourceKey];
      if (tagged === undefined) continue;
      const slash = tagged.indexOf('/');
      const file = path.join(doc.sourceRoots[tagged.slice(0, slash)], tagged.slice(slash + 1));
      if (!fs.existsSync(file)) {
        missing++;
        console.log('missing  ' + skin.id + ' ' + sourceKey + ': ' + file);
        continue;
      }
      checked++;
      const actual = crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
      if (actual !== skin[hashKey]) {
        wrong++;
        console.log('CHANGED  ' + skin.id + ' ' + sourceKey + ': ' + actual + ' != ' + skin[hashKey]);
      }
    }
  }
  console.log(`sources: ${checked} verified, ${missing} missing, ${wrong} changed`);
  return wrong === 0;
}

// ── the paints folder and the container tiers (owner request of 2026-10-06; docs/GARAGE_SPEC.md §10, §12) ─────
// Since 2026-10-15 paints_folder.json carries "removed" (the owner kept only the official garage paints): its paints are then
// generated as removed ids, not as catalog rows, and the startup migration deletes them from every garage.

const NEVER_PAINT_IDS = new Set(['purple', 'carbon', 'cobalt', 'nordic']);

// The 5 original (green, holiday, sandstone, emerald, inferno) and 42 reference paints: the ids a tier may name without the folder having them.
function readGaragePaintIds() {
  const source = fs.readFileSync(path.join(GARAGE_DIR, 'GarageCatalog.cs'), 'utf8')
    + fs.readFileSync(path.join(GARAGE_DIR, 'GarageCatalog.ReferencePaints.cs'), 'utf8');
  return new Set([...source.matchAll(/Paint\(\s*"([a-z0-9_]+)"/g)].map((m) => m[1]));
}

function readFolderPaints() {
  const doc = JSON.parse(fs.readFileSync(PAINTS_FILE, 'utf8'));
  if (doc.format !== 'folder-paints-v1') fail('paints_folder.json: unknown format ' + doc.format);
  if (!Array.isArray(doc.paints) || doc.paints.length === 0) fail('paints_folder.json holds no paints');
  if (doc.removed !== undefined && (typeof doc.removed !== 'string' || doc.removed.trim() === '')) fail('paints_folder.json: "removed" must say when and why');
  const seen = new Set();
  for (const paint of doc.paints) {
    const where = 'paint ' + JSON.stringify(paint.id);
    if (typeof paint.id !== 'string' || !/^[a-z][a-z0-9_]*$/.test(paint.id)) fail(where + ': bad id');
    if (NEVER_PAINT_IDS.has(paint.id)) fail(where + ': a removed paint id (the startup migration deletes it)');
    if (seen.has(paint.id)) fail(where + ': listed twice');
    seen.add(paint.id);
    if (!(Number.isInteger(paint.price) && paint.price > 0)) fail(where + ': price must be a positive integer');
    for (const key of ['name', 'description']) {
      for (const language of ['en', 'ru']) {
        if (typeof paint[key]?.[language] !== 'string' || paint[key][language].trim() === '') fail(where + ': ' + key + '.' + language + ' is empty');
      }
    }
    if (!/^#[0-9a-f]{6}$/.test(String(paint.color))) fail(where + ': color must be #rrggbb');
  }
  return doc;
}

function readContainerTiers(folderIds, garageIds) {
  const doc = JSON.parse(fs.readFileSync(TIERS_FILE, 'utf8'));
  if (doc.format !== 'container-tiers-v1') fail('container_tiers.json: unknown format ' + doc.format);
  if (!Array.isArray(doc.tiers) || doc.tiers.length === 0) fail('container_tiers.json holds no tiers');
  const rarities = new Set();
  const named = new Set();
  for (const tier of doc.tiers) {
    const where = 'tier ' + JSON.stringify(tier.name);
    if (typeof tier.name !== 'string' || !/^[a-z][a-z0-9_]*$/.test(tier.name)) fail(where + ': bad name');
    if (!(Number.isInteger(tier.wireRarity) && tier.wireRarity >= 0 && tier.wireRarity <= 5)) fail(where + ': wireRarity must be 0..5');
    if (rarities.has(tier.wireRarity)) fail(where + ': wireRarity ' + tier.wireRarity + ' is used by another tier');
    rarities.add(tier.wireRarity);
    if (!(typeof tier.weight === 'number' && tier.weight > 0)) fail(where + ': weight must be positive');
    if (!(Number.isInteger(tier.price) && tier.price > 0)) fail(where + ': price must be a positive integer');
    if (!Array.isArray(tier.paints) || tier.paints.length === 0) fail(where + ': no paints');
    for (const id of tier.paints) {
      if (!folderIds.has(id) && !garageIds.has(id)) fail(where + ': ' + JSON.stringify(id) + ' is neither a folder paint nor a garage paint');
      if (named.has(id)) fail(where + ': ' + JSON.stringify(id) + ' is in two tiers');
      named.add(id);
    }
  }
  return doc;
}

// The owner's container paints of 2026-10-25 by rarity (select_container_paints.js writes the file): one pool per rarity.
function readContainerPaints(folderIds, garageIds) {
  const doc = JSON.parse(fs.readFileSync(POOLS_FILE, 'utf8'));
  if (doc.format !== 'container-paints-v1') fail('container_paints.json: unknown format ' + doc.format);
  if (!Array.isArray(doc.rarities) || doc.rarities.length === 0) fail('container_paints.json holds no rarities');
  const listed = new Set();
  for (const pool of doc.rarities) {
    const where = 'rarity ' + JSON.stringify(pool.name);
    if (typeof pool.name !== 'string' || !/^[a-z][a-z0-9_]*$/.test(pool.name)) fail(where + ': bad name');
    if (!(Number.isInteger(pool.wireRarity) && pool.wireRarity >= 0 && pool.wireRarity <= 5)) fail(where + ': wireRarity must be 0..5');
    if (!(typeof pool.weight === 'number' && pool.weight > 0)) fail(where + ': weight must be positive');
    if (!(Number.isInteger(pool.price) && pool.price > 0)) fail(where + ': price must be a positive integer');
    if (!Array.isArray(pool.paints) || pool.paints.length === 0) fail(where + ': no paints');
    for (const id of pool.paints) {
      if (!folderIds.has(id) && !garageIds.has(id)) fail(where + ': ' + JSON.stringify(id) + ' is neither a folder paint nor a garage paint');
      if (listed.has(id)) fail(where + ': ' + JSON.stringify(id) + ' is in two rarities');
      listed.add(id);
    }
  }
  return doc;
}

function readRetiredPaints(keepIds) {
  const doc = JSON.parse(fs.readFileSync(RETIRED_FILE, 'utf8'));
  if (doc.format !== 'retired-paints-v1') fail('retired_paints.json: unknown format ' + doc.format);
  const rows = [];
  for (const paint of doc.paints) {
    if (typeof paint.id !== 'string' || !/^[a-z][a-z0-9_]*$/.test(paint.id)) fail('retired paint ' + JSON.stringify(paint.id) + ': bad id');
    if (!(Number.isInteger(paint.price) && paint.price > 0)) fail('retired paint ' + paint.id + ': price must be a positive integer');
    if (!keepIds.has(paint.id)) rows.push(paint); // an id the catalog still has is not retired: its owners keep it
  }
  return rows;
}

function csNumber(value) {
  return Number.isInteger(value) ? value + '.0' : String(value);
}

function paintsCs(paintsDoc, tiersDoc, poolsDoc, retired) {
  const removed = paintsDoc.removed !== undefined;
  // While the file says "removed", the paints the owner's container list names (2026-10-25) stay, at their pool's price.
  const poolOf = new Map();
  for (const pool of poolsDoc.rarities) for (const id of pool.paints) poolOf.set(id, pool);
  const rows = removed
    ? paintsDoc.paints.filter((paint) => poolOf.has(paint.id)).map((paint) => ({ ...paint, price: poolOf.get(paint.id).price }))
    : paintsDoc.paints;
  const removedIds = removed ? paintsDoc.paints.filter((paint) => !poolOf.has(paint.id)) : [];
  const lines = [];
  lines.push('// <auto-generated>');
  lines.push('//   GENERATED by server/tools/garage/generate_garage.js from server/tools/garage/paints_folder.json,');
  lines.push('//   container_tiers.json, container_paints.json and retired_paints.json (docs/GARAGE_SPEC.md §10, §12). Do not edit by');
  lines.push('//   hand: edit those files (or rerun select_container_paints.js) and run `node server/tools/garage/generate_garage.js`.');
  lines.push('// </auto-generated>');
  lines.push('#nullable enable');
  lines.push('');
  lines.push('using System.Collections.Immutable;');
  lines.push('');
  lines.push('namespace Arena.Server.Garage;');
  lines.push('');
  lines.push('/// <summary>One paint of the owner\x27s paints folder: its price (the container tier\x27s, else by the folder\x27s rarity; half of it is the duplicate payout), texts and the colormap\x27s average colour.</summary>');
  lines.push('public sealed record FolderPaintRow(string Id, int Price, string NameEn, string NameRu, string DescriptionEn, string DescriptionRu, string Color);');
  lines.push('');
  lines.push('/// <summary>One drop tier of the container: the wire rarity the client tints it with, its weight, the price of its new paints and the paint ids it can drop.</summary>');
  lines.push('public sealed record ContainerTierRow(string Name, int WireRarity, double Weight, int Price, ImmutableArray<string> PaintIds);');
  lines.push('');
  lines.push('/// <summary>');
  if (removed) {
    lines.push('/// ' + removedIds.length + ' of the ' + paintsDoc.paints.length + ' folder paints are REMOVED (' + comment(paintsDoc.removed) + '); the ' + rows.length + ' the');
    lines.push('/// owner\x27s container list of 2026-10-25 names stay (<see cref="GeneratedContainerPaintPools"/>), at their pool\x27s price.');
    lines.push('/// <see cref="GeneratedRemovedFolderPaints"/> lists the removed ids for the startup migration; the container\x27s ' + tiersDoc.tiers.length + ' drop tiers');
  } else {
    lines.push('/// The ' + paintsDoc.paints.length + ' folder paints (garage-less: only <c>/addpaint</c> or a container tier gives one), the container\x27s ' + tiersDoc.tiers.length + ' drop tiers');
  }
  lines.push('/// and the ' + retired.length + ' TLVK paints of 1.0.3b that left the game with their refund. Source: <c>' + comment(paintsDoc.source) + '</c>.');
  lines.push('/// </summary>');
  lines.push('public sealed partial class GarageCatalog');
  lines.push('{');
  lines.push('    private static FolderPaintRow[] GeneratedFolderPaints() =>');
  lines.push('    [');
  for (const paint of rows) {
    lines.push('        new(' + cs(paint.id) + ', ' + paint.price + ', ' + cs(paint.name.en) + ', ' + cs(paint.name.ru) + ',');
    lines.push('            ' + cs(paint.description.en) + ',');
    lines.push('            ' + cs(paint.description.ru) + ', ' + cs(paint.color) + '),');
  }
  lines.push('    ];');
  lines.push('');
  lines.push('    private static string[] GeneratedRemovedFolderPaints() =>');
  lines.push('    [');
  for (let i = 0; i < removedIds.length; i += 8) {
    lines.push('        ' + removedIds.slice(i, i + 8).map((paint) => cs(paint.id) + ',').join(' '));
  }
  lines.push('    ];');
  lines.push('');
  lines.push('    /// <summary>The container\x27s paint pools of 2026-10-25, one per rarity (container_paints.json): wire rarity, weight, price, paint ids.</summary>');
  lines.push('    private static ContainerTierRow[] GeneratedContainerPaintPools() =>');
  lines.push('    [');
  for (const pool of poolsDoc.rarities) {
    lines.push('        new(' + cs(pool.name) + ', ' + pool.wireRarity + ', ' + csNumber(pool.weight) + ', ' + pool.price + ',');
    for (let i = 0; i < pool.paints.length; i += 10) {
      const last = i + 10 >= pool.paints.length;
      lines.push('            ' + (i === 0 ? '[' : ' ') + pool.paints.slice(i, i + 10).map(cs).join(', ') + (last ? ']),' : ','));
    }
  }
  lines.push('    ];');
  lines.push('');
  lines.push('    private static ContainerTierRow[] GeneratedContainerTiers() =>');
  lines.push('    [');
  for (const tier of tiersDoc.tiers) {
    lines.push('        new(' + cs(tier.name) + ', ' + tier.wireRarity + ', ' + csNumber(tier.weight) + ', ' + tier.price + ',');
    lines.push('            [' + tier.paints.map(cs).join(', ') + ']),');
  }
  lines.push('    ];');
  lines.push('');
  lines.push('    /// <summary>The names the owner listed that no paint of the folder or the garage has (docs/GARAGE_SPEC.md §10.2): not droppable until their art exists.</summary>');
  lines.push('    internal static ImmutableArray<string> ContainerNamesNotFound { get; } = [' + tiersDoc.notFound.map(cs).join(', ') + '];');
  lines.push('');
  lines.push('    private static (string Id, int Refund)[] GeneratedRetiredTlvkPaints() =>');
  lines.push('    [');
  for (const paint of retired) lines.push('        (' + cs(paint.id) + ', ' + paint.price + '),');
  lines.push('    ];');
  lines.push('}');
  return lines.join('\n') + '\n';
}

// ── main ─────────────────────────────────────────────────────────────────────────────────────────────────

const args = new Set(process.argv.slice(2));
const skinsDoc = readSkins();
const paintsDoc = readFolderPaints();
const folderIds = new Set(paintsDoc.paints.map((p) => p.id));
const garageIds = readGaragePaintIds();
const tiersDoc = readContainerTiers(folderIds, garageIds);
const poolsDoc = readContainerPaints(folderIds, garageIds);
const retiredRows = readRetiredPaints(new Set([...folderIds, ...garageIds]));
const outputs = [
  [SKINS_CS_OUT, skinsCs(skinsDoc)],
  [PAINTS_CS_OUT, paintsCs(paintsDoc, tiersDoc, poolsDoc, retiredRows)],
].filter(([file]) => !args.has('--skins-only') || file === SKINS_CS_OUT);

let ok = true;
if (args.has('--check')) {
  for (const [file, text] of outputs) {
    const onDisk = fs.existsSync(file) ? fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n') : null;
    if (onDisk !== text) {
      ok = false;
      console.log('STALE    ' + file);
    } else {
      console.log('current  ' + file);
    }
  }
} else {
  for (const [file, text] of outputs) {
    fs.writeFileSync(file, text, 'utf8');
    console.log('wrote    ' + file);
  }
}

if (args.has('--verify-sources')) {
  ok = verifySources(skinsDoc) && ok;
}

process.exit(ok ? 0 : 1);
