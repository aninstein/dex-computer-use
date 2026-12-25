// One contract for the MCP server and DSH. Never accept raw command lines.
import { spawn } from 'node:child_process'
import { isAbsolute, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const cli = fileURLToPath(new URL('../dex', import.meta.url))
const string = { type:'string', minLength:1 }
const path = { ...string, description:'Absolute local path. Resolve against the user workspace, not the plugin cache.' }
const list = { type:'array', items:path, minItems:1, maxItems:500 }
const flag = description => ({type:'boolean',description})
const operations = {
  status:[], config:[], settings:['tab?'], float:[], board:['file?'], teach:['topic?'],
  inbox:[], complete:['id','result'], learn:['id'], learned:[], remember:['id','file'],
  web:['file','directory','headed?'], explore:['directory'], draft:['file','frames'],
  check:['file'], preview:['file','switch?'], record:['file','directory','switch?','desktop?','control?'],
  produce:['file','directory','switch?','desktop?','control?'], merge:['directory'],
  join:['directory','takes'], recognize:['file','online']
}
const properties = {
  op:{type:'string',enum:Object.keys(operations)},
  tab:{type:'string',enum:['display','voice','permissions','appearance','tasks','board','live','models']},
  file:path, directory:path, frames:list, takes:list, id:string, result:string, topic:string,
  switch:flag('Explicit permission to activate the named applications.'),
  control:flag('Explicit permission for verified physical clicks. Off by default.'),
  desktop:flag('Explicit permission to capture the entire main display. Off by default.'),
  online:flag('Only true after explicit authorization to send this image to OpenAI for page recognition.'),
  headed:flag('Show the Chrome window for this case.')
}
export const definition = {
  name:'dex_computer_use',
  description:'Dex for macOS. Start with status. Read the matching dex skill. Use absolute paths. UI calls launch asynchronously. ' +
    'teach opens a confirmation, use inbox after teaching then learn. explore captures the main display. ' +
    'Do not infer permission to upload images, record a desktop, switch apps or click. ' +
    'Operations (? optional): ' + Object.entries(operations).map(([k,v]) => k+'('+v.join(',')+')').join(', '),
  inputSchema:{type:'object',additionalProperties:false,required:['op'],properties}
}

export function command(args) {
  if (!args || typeof args.op !== 'string' || !Object.hasOwn(operations,args.op)) throw Error('Unknown Dex operation')
  const fields=operations[args.op]
  const names=fields.map(f=>f.replace(/\?$/,''))
  for (const key of Object.keys(args)) {
    if (key!=='op' && !names.includes(key)) throw Error('Unexpected argument: '+key)
  }
  const argv=[args.op]
  if (args.op==='teach') argv.push('--defer-learn')
  for (const field of fields) {
    const key=field.replace(/\?$/,'')
    const value=args[key], spec=properties[key]
    if (value===undefined && field.endsWith('?')) continue
    if (spec.type==='boolean') {
      if (typeof value!=='boolean' || (key==='online' && !value)) throw Error('Missing or invalid permission: '+key)
      if (value) argv.push('--'+key)
    } else if (spec.type==='array') {
      if (!Array.isArray(value) || value.length<(key==='takes'?2:1) || value.length>500 || !value.every(p=>typeof p==='string' && isAbsolute(p) && !p.includes('\0'))) throw Error('Expected absolute paths for '+key)
      argv.push(...value)
    } else {
      if (typeof value!=='string' || !value.trim() || value.includes('\0') || (spec===path && !isAbsolute(value)) || (spec.enum && !spec.enum.includes(value))) throw Error('Missing or invalid '+key)
      if (key==='topic' || key==='id') argv.push('--')
      argv.push(value)
    }
  }
  return argv
}

export function invoke(args,signal) {
  const argv=command(args)
  signal?.throwIfAborted()
  const detached=['settings','float','board','teach'].includes(args.op)
  return new Promise((resolve,reject)=>{
    const child=spawn(cli,argv,{detached:true,stdio:detached?'ignore':['ignore','pipe','pipe']})
    child.on('error',reject)
    if (detached) {
      child.once('spawn',()=>{
        child.unref()
        resolve({op:args.op,launched:true,pid:child.pid,...(args.op==='teach' && {next:'Wait for user confirmation and completion. Inspect inbox for the matching new teach entry, then learn(id).'})})
      })
      return
    }
    let stdout='',stderr=''
    const cancel=()=>{try{process.kill(-child.pid,'SIGTERM')}catch{}}
    signal?.addEventListener('abort',cancel,{once:true})
    child.stdout.setEncoding('utf8').on('data',s=>{stdout+=s;if(stdout.length>8000000)cancel()})
    child.stderr.setEncoding('utf8').on('data',s=>{stderr=(stderr+s).slice(-4096)})
    child.on('close',code=>{
      signal?.removeEventListener('abort',cancel)
      if (signal?.aborted) return reject(Error('Dex cancelled'))
      if (code!==0) return reject(Error(stderr.trim()||'Dex exited '+code))
      const output=stdout.trim().split('\n').filter(Boolean).map(line=>{try{return JSON.parse(line)}catch{return line}})
      resolve({op:args.op,ok:true,result:output.length===1?output[0]:output,
        ...(args.directory && {directory:args.directory}),
        ...(args.op==='explore' && {image:join(args.directory,'page.png')})})
    })
  })
}
