// The host writes stable locators and expected receipts. Only the native
// stage draws the explanation, so browser pages remain unmodified.
import { chromium } from 'playwright-core'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { join, dirname, resolve } from 'node:path'
import assert from 'node:assert/strict'

const viewport = { width: 1280, height: 720 }
function validate(spec) {
  assert(typeof spec.title === 'string' && spec.title.trim() && [...spec.title].length <= 40)
  assert(Array.isArray(spec.steps) && spec.steps.length && spec.steps.length <= 500, 'Empty or oversized case')
  assert(Boolean(spec.url) !== Boolean(spec.fixture), 'Set url or fixture')
  if (spec.url) {
    const url = new URL(spec.url)
    assert(['https:', 'http:'].includes(url.protocol) && !url.username && !url.password)
  } else assert(/^[\w-]+\.html$/.test(spec.fixture), 'Expected a sibling HTML fixture')
  for (const s of spec.steps) {
    assert(['click','fill','expect','show'].includes(s.op), 'Unsupported browser action')
    assert(typeof s.role === 'string' && s.role, 'Missing role')
    assert(s.op === 'expect' ? typeof s.text === 'string' && s.text.trim() : s.name, 'Missing target')
    if (s.op === 'fill') assert(typeof s.value === 'string')
    for (const [value, limit] of [[s.say,54],[s.label ?? s.name ?? '查看结果',16],[s.note ?? '-',26]]) {
      assert(typeof value === 'string' && value.trim() && [...value].length <= limit && !/[\x00-\x1f]/.test(value),
        'Missing or invalid explanation, label or note')
    }
    if (s.seconds !== undefined) assert(Number.isFinite(s.seconds) && s.seconds >= 1.4 && s.seconds <= 180)
  }
  assert(spec.steps.at(-1).op === 'expect', 'End with a visible receipt')
}

function geometry(box) {
  const x = box.x / viewport.width, y = box.y / viewport.height
  const w = box.width / viewport.width, h = box.height / viewport.height
  assert(x >= 0 && y >= 0 && x+w <= 1 && y+h <= 1 && w*h > 0, 'Target outside viewport')
  const clamp = t => Math.max(0, Math.min(.99999, t))
  return {
    point: [x+w*.90, y+h*.76],
    marks: [{kind:'ring', points:[[clamp(x-.012),clamp(y-.022)], [clamp(x+w+.012),clamp(y+h+.022)]]}]
  }
}

async function run(file, directory, headed) {
  const data = await readFile(file, 'utf8')
  const spec = JSON.parse(data)
  validate(spec)
  await mkdir(dirname(directory), {recursive:true})
  await mkdir(directory)
  const save = (name, value) => writeFile(join(directory,name), JSON.stringify(value,null,2)+'\n')
  await save('case.json',spec)
  if (spec.fixture) {
    await writeFile(join(directory,spec.fixture), await readFile(join(dirname(file),spec.fixture)))
  }
  const browser = await chromium.launch({channel:'chrome', headless:!headed})
  const events = []
  try {
    const page = await browser.newPage({viewport,acceptDownloads:false})
    page.setDefaultTimeout(8000)
    if (spec.fixture) await page.setContent(await readFile(join(directory,spec.fixture),'utf8'))
    else await page.goto(spec.url, {waitUntil:'domcontentloaded'})
    const plan = {version:1,title:spec.title,pages:{},steps:[]}
    for (const [i,s] of spec.steps.entries()) {
      const id = 'web'+(i+1)
      const target = page.getByRole(s.role, s.name ? {name:s.name,exact:true} : {})
      await target.waitFor({state:'visible'})
      if (s.op === 'fill') await target.fill(s.value)
      if (s.op === 'click') await target.click({trial:true})
      if (s.op === 'expect') {
        await target.filter({hasText:s.text})
          .waitFor({state:'visible'})
        assert.equal((await target.innerText()).trim(),s.text)
      }
      await target.scrollIntoViewIfNeeded()
      const box = await target.boundingBox()
      const guide = geometry(box)
      await page.screenshot({path:join(directory,id+'.png'),animations:'disabled',caret:'hide'})
      plan.pages[id] = {kind:'image',image:id+'.png'}
      plan.steps.push({page:id,say:s.say,seconds:s.seconds ?? 4,label:s.label ?? s.name ?? '查看结果',
                       note:s.note,...guide})
      if (s.op === 'click') await target.click()
      events.push({id,op:s.op,box,receipt:s.op==='expect' ? s.text : undefined})
      await save('events.json',events)
    }
    await save('lesson.json',plan)
    console.log(JSON.stringify({lesson:join(directory,'lesson.json'),verified:events.filter(e=>e.receipt)}))
  } finally {
    await browser.close()
  }
}
const [file,dir,mode] = process.argv.slice(2)
run(resolve(file), resolve(dir), mode==='--headed').catch(e=>{console.error(e.message);process.exitCode=1})
