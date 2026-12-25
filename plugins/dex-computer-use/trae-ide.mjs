// Register a trusted project only. Check every conflict before writing any file.
import {readFileSync,readdirSync,mkdirSync,lstatSync,writeFileSync,renameSync} from 'node:fs'
import {dirname,join} from 'node:path'
import {fileURLToPath} from 'node:url'
import {randomUUID} from 'node:crypto'
import {isDeepStrictEqual} from 'node:util'

const plugin = fileURLToPath(new URL('.', import.meta.url))
const target = process.cwd()
function read(file) {
  for(let p=file; p!==target; p=dirname(p)) {
    if(lstatSync(p,{throwIfNoEntry:false})?.isSymbolicLink()) throw Error('不写入符号链接 '+p)
  }
  return lstatSync(file,{throwIfNoEntry:false}) ? readFileSync(file,'utf8') : undefined
}
const path=join(target,'.trae/mcp.json')
const config=JSON.parse(read(path)??'{}')
const object=v=>!!v && typeof v==='object' && !Array.isArray(v)
if(!object(config) || !object(config.mcpServers??={})) throw Error('无效的 .trae/mcp.json')
const server={command:join(plugin,'dex-mcp'),args:[]}
if(Object.hasOwn(config.mcpServers,'dex') && !isDeepStrictEqual(config.mcpServers.dex,server)) throw Error('已有其他 dex MCP 配置')
config.mcpServers.dex=server
const updates=[]
for(const name of readdirSync(join(plugin,'skills')).filter(f=>f.startsWith('dex-'))) {
  const src=join(plugin,'skills',name,'SKILL.md')
  const file=join(target,'.trae/skills',name,'SKILL.md')
  const content=readFileSync(src,'utf8')+'\n本项目安装的插件目录 D 为 '+plugin+'\n'
  const prior=read(file)
  if(prior!==undefined && prior!==content) throw Error('已有不同的技能 '+file)
  if(prior===undefined) updates.push([file,content])
}
updates.push([path,JSON.stringify(config,null,2)+'\n'])
for(const [file,content] of updates) {
  mkdirSync(dirname(file),{recursive:true})
  const tmp=file+'.'+randomUUID()
  writeFileSync(tmp,content,{flag:'wx',mode:0o600})
  renameSync(tmp,file)
}
console.log('已配置 '+path+' 和四个 Dex 技能。请在 TRAE IDE 中确认项目 MCP。')
