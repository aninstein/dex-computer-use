// Adapted from OpenSkydive src/mcp.mjs. Newline JSON-RPC on stdio only.
import {createInterface} from 'node:readline'
import {readFileSync} from 'node:fs'
import {definition,invoke} from './tool.mjs'

const {name,version}=JSON.parse(readFileSync(new URL('../package.json',import.meta.url)))
const pending=new Map()
const versions=['2025-11-25','2025-06-18','2025-03-26','2024-11-05']
let initialized=false
const write=message=>process.stdout.write(JSON.stringify({jsonrpc:'2.0',...message})+'\n')
async function handle(line) {
  let q
  try {q=JSON.parse(line)} catch {return write({id:null,error:{code:-32700,message:'Parse error'}})}
  const {id,method,params}=q??{}
  const fail=(code,message)=>write({id:id??null,error:{code,message}})
  if(q?.jsonrpc!=='2.0'||typeof method!=='string')return fail(-32600,'Invalid request')
  if(id==null){
    if(method==='notifications/cancelled')pending.get(params?.requestId)?.abort()
    return
  }
  const ok=result=>write({id,result})
  if(method==='initialize'){
    initialized=true
    return ok({protocolVersion:versions.includes(params?.protocolVersion)?params.protocolVersion:versions[0],
      serverInfo:{name,version},capabilities:{tools:{}}})
  }
  if(method==='ping')return ok({})
  if(!initialized)return fail(-32600,'Initialize first')
  if(method==='tools/list')return ok({tools:[definition]})
  if(method!=='tools/call')return fail(-32601,'Method not found')
  if(params?.name!==definition.name||pending.has(id))return fail(-32602,'Invalid tool or duplicate request')
  const ctrl=new AbortController()
  pending.set(id,ctrl)
  try{
    const result=await invoke(params.arguments,ctrl.signal)
    ok({content:[{type:'text',text:JSON.stringify(result)}],structuredContent:result})
  }catch(error){
    ok({isError:true,content:[{type:'text',text:error.message}]})
  }finally{pending.delete(id)}
}
const lines=createInterface({input:process.stdin})
try{
  for await(const line of lines) void handle(line).catch(()=>lines.close())
}finally{
  for(const ctrl of pending.values())ctrl.abort()
}
