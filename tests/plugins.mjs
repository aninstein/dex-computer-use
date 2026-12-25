// Run after scripts/runtime.sh and python3 scripts/plugins.py. No user profile changes.
import assert from 'node:assert/strict'
import {execFile, execFileSync, spawn} from 'node:child_process'
import {promisify} from 'node:util'
import {setTimeout as delay} from 'node:timers/promises'
import {once} from 'node:events'
import {realpathSync, mkdtempSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join, resolve} from 'node:path'
import {createInterface} from 'node:readline'
import {pathToFileURL} from 'node:url'
import {command} from '../bridge/tool.mjs'

const read = path => JSON.parse(readFileSync(path, 'utf8'))
const {name,version} = read('package.json')
const output = resolve('output/release')
const home = realpathSync(mkdtempSync(join(tmpdir(), 'Dex test ')))
const cache = join(home, 'shared runtime')
const env = {...process.env, HOME:home, CODEX_HOME:join(home,'.codex'), TRAE_HOME:join(home,'.trae'),
  CLAUDE_CONFIG_DIR:join(home,'.claude'), DSH_HOME:join(home,'.dsh'), DEX_CONFIG_DIR:join(home,'config'),
  npm_config_cache:join(home,'npm'), DEX_RUNTIME_HOME:cache,
  DEX_RUNTIME_ARCHIVE:join(output,`dex-runtime-${version}-macos-arm64.tar.gz`)}
const options = {cwd:home,env,encoding:'utf8',timeout:120000}
const run = (exe,...args) => execFileSync(exe,args,options)
const root = join(home,'dex-plugins')
const plugin = join(root,'plugins',name)
const install = join(root,'install')
const cli = join(plugin,'dex')
const skills = ['dex-browser','dex-explain','dex-produce','dex-teach']

async function check(folder, web=false) {
  const child = spawn(join(folder,'dex-mcp'),[],{...options,stdio:['pipe','pipe','inherit']})
  const exit = once(child,'exit')
  const lines = createInterface({input:child.stdout})[Symbol.asyncIterator]()
  let id=0
  async function rpc(method,params={}) {
    child.stdin.write(JSON.stringify({jsonrpc:'2.0',id:++id,method,params})+'\n')
    const {value} = await lines.next()
    assert.ok(value, 'MCP closed early')
    const reply=JSON.parse(value)
    assert.equal(reply.id,id)
    assert.equal(reply.error,undefined)
    return reply.result
  }
  const call = args => rpc('tools/call',{name:'dex_computer_use',arguments:args})
  try {
    const init=await rpc('initialize',{protocolVersion:'2025-06-18',capabilities:{},clientInfo:{name:'test',version:'1'}})
    assert.equal(init.serverInfo.version,version)
    child.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
    const {tools}=await rpc('tools/list')
    assert.deepEqual(tools.map(t=>t.name),['dex_computer_use'])
    const status=(await call({op:'status'})).structuredContent.result
    assert.ok(status.packaged && status.native && status.playwright && status.version===version)
    if (web) {
      const cliAsync = (...args) => promisify(execFile)(cli,args,options).then(r=>JSON.parse(r.stdout.trim().split('\n').at(-1)))
      assert.equal(status.service.running,false)
      // 不同宿主并发请求显示悬浮球，两端均需收到同一个服务的回执。
      const [a,b] = await Promise.all([call({op:'float'}),cliAsync('float')])
      const resident = a.structuredContent.result
      assert.equal(resident.pid,b.pid)
      assert.ok(resident.floating && b.floating)
      assert.deepEqual((await call({op:'config'})).structuredContent.result,await cliAsync('config'))
      const job = await cliAsync('enqueue','双宿主验收')
      const claims = await Promise.allSettled([
        call({op:'claim',id:job.id}).then(reply=>{
          if(reply.isError) throw Error(reply.content[0].text)
          return reply.structuredContent.result
        }),cliAsync('claim',job.id)])
      assert.equal(claims.filter(r=>r.status==='fulfilled').length,1)
      assert.match(claims.find(r=>r.status==='rejected').reason.message,/其他宿主领取/)
      const token = claims.find(r=>r.status==='fulfilled').value.token
      assert.equal((await call({op:'complete',id:job.id,result:'无凭据'})).isError,true)
      await cliAsync('complete',job.id,'完成',token)
      assert.deepEqual(await cliAsync('inbox'),[])
      const quick = read(join(folder,'examples/cache.json'))
      quick.steps = [{...quick.steps[0],seconds:2}]
      const plan = join(home,'queue.json')
      writeFileSync(plan,JSON.stringify(quick))
      const previews = Promise.all([call({op:'preview',file:plan}),cliAsync('preview',plan)])
      let queued = false
      for (let i=0;i<40 && !queued;i++) {
        const observed = await cliAsync('service','status')
        queued = observed.active==='preview' && observed.waiting===1
        if (!queued) await delay(40)
      }
      const [mcpPreview,cliPreview] = await previews
      assert.ok(queued)
      // preview 先返回指令链摘要，第二条才是执行回执。
      const jobs = [mcpPreview.structuredContent.result.at(-1).id,cliPreview.id]
        .map(id=>read(join(env.DEX_CONFIG_DIR,'tasks',id+'.json'))).sort((a,b)=>a.created-b.created)
      assert.ok(jobs.every(job=>job.state==='done') && jobs[0].ended<=jobs[1].created)
      console.log('CLI/MCP singleton, shared config, exclusive claim and sequential previews OK')
    }
    const file=join(folder,'examples/cache.json')
    assert.equal((await call({op:'check',file})).structuredContent.result.steps,4)
    assert.equal((await call({op:'check',file,control:true})).isError,true)
    assert.equal((await call({op:'recognize',file,online:false})).isError,true)
    assert.equal(typeof (await call({op:'config'})).structuredContent.result.opacity,'number')
    if(web) {
      const directory=join(home,'web run')
      const reply=await call({op:'web',file:join(folder,'examples/stock.case.json'),directory})
      assert.deepEqual(reply.structuredContent.result.verified.map(e=>e.receipt),['库存不足，还差 2 件','可以分配，剩余 0 件'])
      assert.equal((await call({op:'check',file:join(directory,'lesson.json')})).structuredContent.result.steps,6)
    }
  } finally {
    child.stdin.end()
    assert.equal((await exit)[0],0)
  }
  console.log('MCP OK',folder.slice(home.length))
}

async function hosts() {
  for(const dir of [env.CODEX_HOME,env.TRAE_HOME]) mkdirSync(dir,{recursive:true})
  run(install,'codex')
  assert.match(run('codex','mcp','list'),/dex\s+.*enabled/)
  await check(join(env.CODEX_HOME,'plugins/cache/dex-local',name,version))
  run('claude','plugin','validate',plugin)
  run(install,'claude')
  assert.match(run('claude','mcp','list'),/dex.*Connected/)
  await check(join(env.CLAUDE_CONFIG_DIR,'plugins/cache/dex-local',name,version))
  run(install,'trae')
  assert.match(run('traecli','plugin','validate',name),/4 skills, 1 MCP server/)
  assert.match(run('traecli','mcp','list'),/dex\s+.*enabled/)
  await check(join(env.TRAE_HOME,'plugins/cache/local',name,version))
  run('dsh','plugin','--profile','sdk','add',join(output,`dsh-${name}-${version}.tgz`))
  const profile=join(env.DSH_HOME,'profiles/sdk')
  assert.ok(read(join(profile,'package.json')).dsh.profile.bundles.includes('dsh-'+name))
  const folder=join(profile,'node_modules/dsh-'+name)
  const entry=await import(pathToFileURL(join(folder,read(join(folder,'package.json')).exports['.'])))
  // The imported DSH adapter spawns the CLI from this process.
  Object.assign(process.env,env)
  const registered=[]
  let tool
  entry.apply({tools:{register:t=>{tool=t}},get:()=>({blocked:{get:()=>true}}),
    inject:(_,fn)=>fn({skills:{register:s=>registered.push(s.name)}})})
  assert.deepEqual(registered.sort(),skills)
  assert.equal(tool.name,'dex_computer_use')
  const exec={signal:new AbortController().signal}
  assert.equal((await tool.execute({op:'status'},exec)).result.version,version)
  assert.equal((await tool.execute({op:'check',file:join(folder,'examples/cache.json')},exec)).result.steps,4)
  await assert.rejects(tool.execute({op:'web'},exec),/DSH/)
  await check(folder)
  console.log('DSH installation, adapter and input block OK')
}

try {
  run('tar','-xzf',join(output,`${name}-plugins-${version}.tar.gz`))
  assert.throws(()=>command({op:'preview',file:'--desktop'}))
  assert.throws(()=>command({op:'record',file:'/tmp/a',directory:'/tmp/b',control:'true'}))
  assert.deepEqual(command({op:'teach',topic:'--help'}),['teach','--defer-learn','--','--help'])
  assert.deepEqual(command({op:'join',directory:'/a',takes:['/b','/c']}),['join','/a','/b','/c'])
  assert.throws(()=>execFileSync(cli,['status'],{...options,stdio:'pipe',env:{...env,DEX_RUNTIME_ARCHIVE:cli}}),/SHA-256/)
  assert.deepEqual(readdirSync(cache),[])
  if(process.argv.includes('--download')) delete env.DEX_RUNTIME_ARCHIVE
  assert.equal(run(cli,'--version').trim(),version)
  env.DEX_RUNTIME_ARCHIVE=join(home,'nonexistent')
  await check(plugin,true)
  const project=join(home,'project')
  mkdirSync(join(project,'.trae'),{recursive:true})
  const config=join(project,'.trae/mcp.json')
  const setup=()=>execFileSync(install,['trae-ide'],{...options,cwd:project,stdio:'pipe'})
  writeFileSync(config,'{"mcpServers":{"dex":{"command":"existing"}}}')
  assert.throws(setup,/已有其他/)
  assert.equal(read(config).mcpServers.dex.command,'existing')
  writeFileSync(config,'{"mcpServers":{"other":{"command":"existing"}}}')
  setup()
  setup()
  assert.equal(read(config).mcpServers.other.command,'existing')
  assert.equal(read(config).mcpServers.dex.command,join(plugin,'dex-mcp'))
  assert.deepEqual(readdirSync(join(project,'.trae/skills')).sort(),skills)
  console.log('TRAE IDE project configuration, conflicts and repeat install OK')
  if(process.argv.includes('--hosts')) await hosts()
  assert.equal(readdirSync(cache).length,1)
  console.log('One shared runtime OK')
} finally {
  if (readdirSync(home).includes('config')) run(cli,'service','stop')
  rmSync(home,{recursive:true,force:true})
}
