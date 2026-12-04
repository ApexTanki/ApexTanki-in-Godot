// Does a TL "_lc" (Legacy) or "_pr" (Prime) skin fit the project's base mesh? (docs/GARAGE_2017_2019_SPEC.md §4.2 "Added 2026-10-06", §4.4 "Checks per skin")
//
// A skin here is the mesh of a standard part with the skin's own details.png / lightmap.jpg, so its texture only looks right when its UV
// layout is the base mesh's. For each triangle of the project's base GLB (client/gamedata/tanks_gltf, modification 0 and 3) this looks for a
// triangle with the same three UV corners (rounded to 1/2048) among the faces of the TL model's object.3ds. "matched/base" is the evidence
// quoted in skins.json ("136/136" = every triangle found). The 3DS has its V axis the other way round: the "flipV" row is the one to read, and
// the one that is 0 for every mesh the skin does not fit. Controls: the four skins that already ship (viking, thunder, hornet, railgun) are
// printed too.
//
// Result of 2026-10-06, flipV, against the part named in skins.json: dictator 136/136 (m3), titan 112/112, mammoth 132/132, hammer 168/168,
// ricochet 108/108, shaft 178/178, twins 144/144 (m3), smoky 80/80 (m3) -> shipped. wasp 75/120 and hunter 94/108: the tracks do not fit
// (tank_skin_check: the tread picture does not move when the tracks scroll) -> dropped. flamethrower 0/86, freeze 0/102, isida 0/84: another
// mesh (the LC model has 142 / 186 / 276 triangles) -> dropped. vulcan: no LC model in TL.
//
// 2026-10-06 (Prime, --type=pr, flipV row): hunter 108/108, vulcan 314/328 (the fit of vulcan_xt), titan 64/112 (the render decided: body, paint mask and treads are right) -> all three shipped.
//
// Usage: node skin_uv_fit.js              (every Legacy candidate and control)
//        node skin_uv_fit.js --type=pr    (the Prime candidates and controls)
"use strict";
const fs = require("fs");
const TL = "<local>/tlvk-reload-resources-main/models/";
const TYPE = (process.argv.find((a) => a.startsWith("--type=")) || "--type=lc").slice(7);
const GLTF = require("path").join(__dirname, "..", "..", "..", "client", "gamedata", "tanks_gltf") + "/";

function parse3ds(file) {
  const buf = fs.readFileSync(file);
  const meshes = [];
  function walk(pos, end, ctx) {
    while (pos + 6 <= end) {
      const id = buf.readUInt16LE(pos);
      const len = buf.readUInt32LE(pos + 2);
      const body = pos + 6;
      const next = pos + len;
      if (len < 6 || next > end) break;
      if (id === 0x4d4d || id === 0x3d3d) walk(body, next, ctx);
      else if (id === 0x4000) {
        let p = body;
        while (buf[p] !== 0) p++;
        ctx.mesh = { name: buf.toString("latin1", body, p), verts: [], uvs: [], faces: [] };
        meshes.push(ctx.mesh);
        walk(p + 1, next, ctx);
      } else if (id === 0x4100) walk(body, next, ctx);
      else if (id === 0x4110) {
        const n = buf.readUInt16LE(body);
        for (let i = 0; i < n; i++) ctx.mesh.verts.push([buf.readFloatLE(body + 2 + i * 12), buf.readFloatLE(body + 6 + i * 12), buf.readFloatLE(body + 10 + i * 12)]);
      } else if (id === 0x4140) {
        const n = buf.readUInt16LE(body);
        for (let i = 0; i < n; i++) ctx.mesh.uvs.push([buf.readFloatLE(body + 2 + i * 8), buf.readFloatLE(body + 6 + i * 8)]);
      } else if (id === 0x4120) {
        const n = buf.readUInt16LE(body);
        for (let i = 0; i < n; i++) ctx.mesh.faces.push([buf.readUInt16LE(body + 2 + i * 8), buf.readUInt16LE(body + 4 + i * 8), buf.readUInt16LE(body + 6 + i * 8)]);
      }
      pos = next;
    }
  }
  walk(0, buf.length, {});
  return meshes;
}

function parseGlbUvTriangles(file) {
  const buf = fs.readFileSync(file);
  let pos = 12;
  let json = null;
  let bin = null;
  while (pos < buf.length) {
    const len = buf.readUInt32LE(pos);
    const type = buf.readUInt32LE(pos + 4);
    if (type === 0x4e4f534a) json = JSON.parse(buf.toString("utf8", pos + 8, pos + 8 + len));
    else if (type === 0x004e4942) bin = buf.subarray(pos + 8, pos + 8 + len);
    pos += 8 + len;
  }
  function accessor(index) {
    const a = json.accessors[index];
    const v = json.bufferViews[a.bufferView];
    const comps = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4 }[a.type];
    const sizes = { 5126: 4, 5123: 2, 5125: 4, 5121: 1 };
    const stride = v.byteStride || comps * sizes[a.componentType];
    const base = (v.byteOffset || 0) + (a.byteOffset || 0);
    const out = [];
    for (let i = 0; i < a.count; i++) {
      const row = [];
      for (let c = 0; c < comps; c++) {
        const at = base + i * stride + c * sizes[a.componentType];
        row.push(a.componentType === 5126 ? bin.readFloatLE(at) : a.componentType === 5123 ? bin.readUInt16LE(at) : a.componentType === 5125 ? bin.readUInt32LE(at) : bin[at]);
      }
      out.push(comps === 1 ? row[0] : row);
    }
    return out;
  }
  const tris = [];
  for (const mesh of json.meshes) {
    for (const prim of mesh.primitives) {
      if (prim.attributes.TEXCOORD_0 === undefined) continue;
      const uv = accessor(prim.attributes.TEXCOORD_0);
      const idx = prim.indices !== undefined ? accessor(prim.indices) : uv.map((_, i) => i);
      for (let i = 0; i + 2 < idx.length; i += 3) tris.push({ mesh: mesh.name, uv: [uv[idx[i]], uv[idx[i + 1]], uv[idx[i + 2]]] });
    }
  }
  return tris;
}

const Q = 2048;
function corner(u, v) { return Math.round(u * Q) + "," + Math.round(v * Q); }
function sig(c) { return [...c].sort().join("|"); }

function fit(kind, item, folder, mod) {
  const dir = TL + kind + "_" + item + "_" + TYPE + "/object.3ds";
  if (!fs.existsSync(dir)) return null;
  const lc = parse3ds(dir);
  const lcTris = [];
  for (const m of lc) for (const f of m.faces) lcTris.push(f.map((i) => m.uvs[i]));
  const baseFile = GLTF + (kind === "hull" ? "hulls/" : "turrets/") + folder + "/m" + mod + "/object.glb";
  const base = parseGlbUvTriangles(baseFile);
  const res = {};
  for (const flip of [false, true]) {
    const set = new Map();
    for (const t of lcTris) {
      const s = sig(t.map((p) => corner(p[0], flip ? 1 - p[1] : p[1])));
      set.set(s, (set.get(s) || 0) + 1);
    }
    let matched = 0;
    const bodyOnly = { total: 0, matched: 0 };
    for (const t of base) {
      const s = sig(t.uv.map((p) => corner(p[0], p[1])));
      const hit = set.has(s);
      if (hit) matched++;
      if (t.mesh && !/track|barrel/i.test(t.mesh)) { bodyOnly.total++; if (hit) bodyOnly.matched++; }
    }
    res[flip ? "flipV" : "asIs"] = { matched, base: base.length, lc: lcTris.length, body: bodyOnly.matched + "/" + bodyOnly.total };
  }
  return res;
}

const items = [
  ["hull", "wasp", "wasp"], ["hull", "hunter", "hunter"], ["hull", "dictator", "dictator"], ["hull", "titan", "titan"], ["hull", "mammoth", "mammoth"],
  ["turret", "flamethrower", "flamethrower"], ["turret", "freeze", "freeze"], ["turret", "isida", "isida"], ["turret", "hammer", "hammer"],
  ["turret", "vulcan", "vulcan"], ["turret", "twins", "twins"], ["turret", "ricochet", "ricochet"], ["turret", "smoky", "smoky"], ["turret", "shaft", "shaft"],
  // controls: the four existing LC / PR skins must fit, or the method is wrong
  ["hull", "viking", "viking"], ["turret", "thunder", "thunder"], ["hull", "hornet", "hornet"], ["turret", "railgun", "railgun"],
];
for (const [kind, item, folder] of items) {
  for (const mod of [0, 3]) {
    let r = null;
    try { r = fit(kind, item, folder, mod); } catch (e) { r = "ERR " + e.message; }
    console.log(kind + " " + item + " vs m" + mod + ": " + (r === null ? "no " + TYPE + " model" : typeof r === "string" ? r : JSON.stringify(r)));
  }
}
