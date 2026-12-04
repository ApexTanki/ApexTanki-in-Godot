// Reproducible import of the user's classic shot resource families; no runtime dependency on Desktop sources.
const fs=require('fs');const path=require('path');const crypto=require('crypto');
const source=process.argv[2]||'<local>/tlvk-reload-resources-main';
const stage=path.resolve(process.argv[3]||path.join(__dirname,'../../..'));
const out=path.join(stage,'client/game/assets/shot_effects_2019');
const read=name=>JSON.parse(fs.readFileSync(path.join(source,'configs',name+'.json'),'utf8').replace(/^\uFEFF/,''));
const weapons=read('weapons'),turrets=read('turrets'),resources=read('resources'),lights=read('lights');
const resourceMap=new Map(resources.map(row=>[row.id,row]));
const types={smoky:'smoky',firebird:'flamethrower',twins:'twins',railgun:'railgun',isida:'isida',thunder:'thunder',hammer:'hammer',freeze:'freeze',ricochet:'ricochet',shaft:'shaft',vulcan:'vulcan',striker:'striker'};
const colorFamilies=new Set(['firebird','freeze','twins','railgun','isida','ricochet','shaft','striker','hammer']);
const manifest={format:1,era:'2018-2019',source:'tlvk-reload-resources-main',license:'CC-BY-NC-4.0',profiles:{},resources:{},lights:{}};
const roster=[];const copied=new Set();
fs.mkdirSync(out,{recursive:true});
function copy(relative,destination) {
  if(copied.has(destination))return;
  const bytes=fs.readFileSync(path.join(source,relative));
  const target=path.join(out,destination);fs.mkdirSync(path.dirname(target),{recursive:true});
  fs.writeFileSync(target,bytes);
  const digest=crypto.createHash('sha256').update(bytes).digest('hex');
  if(crypto.createHash('sha256').update(fs.readFileSync(target)).digest('hex')!==digest)throw new Error('Copy integrity failure');
  roster.push({source:relative,path:destination,bytes:bytes.length,sha256:digest});copied.add(destination);
}
function admit(id) {
  const resource=resourceMap.get(id);if(!resource)throw new Error('Unknown resource '+id);
  if(!['textures','multiframe_textures'].includes(resource.type))throw new Error('Unexpected resource type '+id+': '+resource.type);
  const relative=path.posix.join(resource.type,id,'image.png');
  const bytes=fs.readFileSync(path.join(source,relative));
  if(bytes.subarray(1,4).toString()!=='PNG')throw new Error('Not PNG '+relative);
  const width=bytes.readUInt32BE(16),height=bytes.readUInt32BE(20);
  let frame={frameWidth:width,frameHeight:height,numFrames:1,fps:0};
  if(resource.type==='multiframe_textures') {
    const framePath=path.posix.join(resource.type,id,'frame.json');
    frame={...frame,...JSON.parse(fs.readFileSync(path.join(source,framePath),'utf8').replace(/^\uFEFF/,''))};
    copy(framePath,id+'/frame.json');
  }
  const capacity=Math.floor(width/frame.frameWidth)*Math.floor(height/frame.frameHeight);
  if(frame.numFrames<1||frame.numFrames>capacity)throw new Error('Invalid frame count '+id);
  const target=id+'/image.png';copy(relative,target);
  const res='res://assets/shot_effects_2019/'+target;
  manifest.resources[res]={...frame,width,height};
  return res;
}
copy('images/shot_skin_standard_icon/image.png','logos/standard.png');
const definitions=[];
for(const [weapon,type]of Object.entries(types)) {
  manifest.profiles[weapon]={};const turret=turrets.find(row=>row.id===type);
  for(const raw of weapons[type]||[]) {
    if(raw.id!=='standard'&&(!colorFamilies.has(weapon)||/legacy|fake|electric|blaster|new_year/.test(raw.id)))continue;
    const text=turret?.shotSkins?.find(row=>row.id===raw.id)||{};
    const title=raw.id==='standard'?'Standard settings':raw.id.replace(/_/g,' ').replace(/^./,s=>s.toUpperCase());
    const profile={id:raw.id,effectId:raw.id==='standard'?'':`shot_${weapon}_${raw.id}`,name:{en:text.nameEN||text.name||title,ru:text.nameRU||text.name||title},description:{en:text.descriptionEN||'',ru:text.descriptionRU||''},assets:{},lights:{}};
    for(const [key,value]of Object.entries(raw)) {
      if(typeof value!=='string'||key==='id')continue;
      if(/Light$/.test(key)) {
        const light=lights.find(row=>row.id===value);if(!light)throw new Error('Missing light '+value);
        manifest.lights[value]=light.light;profile.lights[key]=value;
      }else profile.assets[key]=admit(value);
    }
    // Healing's ball/ray stay green regardless of the selected damaging shot color.
    if(weapon==='isida') {profile.assets.healBall=admit('shot_skin_isida_heal_ball');profile.assets.healRay=admit('shot_skin_isida_heal_ray');}
    const logoName=weapon+'_'+raw.id+'.png';
    const logoFile=path.join(out,'logos',logoName);
    profile.icon=fs.existsSync(logoFile)?'res://assets/shot_effects_2019/logos/'+logoName:'';
    if(!profile.icon && weapon==='isida' && raw.id==='heal')profile.icon='res://assets/shot_effects_2019/logos/isida_standard.png';
    manifest.profiles[weapon][raw.id]=profile;
    if(profile.effectId)definitions.push({id:profile.effectId,turretId:weapon,variant:raw.id,name:profile.name,description:profile.description});
  }
}
// Smoky's pre-2021 critical effect is distinct from its ordinary impact.
manifest.critical=admit('shot_skin_smoky_standard_critical_hit');
copy('LICENCE.md','LICENCE.md');
fs.writeFileSync(path.join(out,'catalog.json'),JSON.stringify(manifest,null,2)+'\n');
fs.writeFileSync(path.join(out,'PROVENANCE.json'),JSON.stringify({sourceRoot:source,license:'LICENCE.md',files:roster},null,2)+'\n');
fs.writeFileSync(path.join(__dirname,'shot_effect_definitions.json'),JSON.stringify(definitions,null,2)+'\n');
const cs=JSON.stringify;
const rows=definitions.map(d=>`        new(${cs(d.id)}, ${cs(d.turretId)}, ${cs(d.variant)}, new(${cs(d.name.en)}, ${cs(d.name.ru)})),`).join('\n');
const server=path.join(stage,'server/src/Arena.Server/Garage/ShotEffectCatalog.g.cs');fs.mkdirSync(path.dirname(server),{recursive:true});
fs.writeFileSync(server,`// Generated from the user's tlvk-reload-resources-main configs; see client/game/assets/shot_effects_2019/PROVENANCE.json.\n#nullable enable\nusing Arena.Contracts.Garage;\nnamespace Arena.Server.Garage;\npublic sealed record GarageShotEffect(string Id, string TurretId, string Variant, LocalizedTextDto Name);\npublic static class ShotEffectCatalog\n{\n    public static IReadOnlyList<GarageShotEffect> All { get; } =\n    [\n${rows}\n    ];\n    public static GarageShotEffect? Find(string? id) => All.FirstOrDefault(effect => effect.Id == id);\n}\n`);
console.log(JSON.stringify({weapons:Object.keys(manifest.profiles).length,cosmetics:definitions.length,files:roster.length,megabytes:Math.round(roster.reduce((n,row)=>n+row.bytes,0)/1048576)},null,2));
