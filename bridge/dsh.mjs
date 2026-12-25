import { readFileSync, readdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { join } from 'node:path'
import { definition, invoke } from './tool.mjs'

export const name = 'dsh-dex-computer-use'
export const inject = ['tools']
const root = fileURLToPath(new URL('../', import.meta.url))

export function apply(ctx) {
  ctx.tools.register({
    name: definition.name,
    parameters: definition.inputSchema,
    description: definition.description,
    async execute(args, {signal}) {
      signal.throwIfAborted()
      if ((args.control || args.switch || args.op === 'web') && ctx.get('cuaInputPreference')?.blocked.get()) {
        throw Error('DSH 已禁用电脑输入')
      }
      // DSH invokes the same implementation as tools/call, without a second server.
      // Finish installation before detaching a UI invocation on a cold machine.
      if (['settings','float','board','teach'].includes(args.op)) await invoke({op:'status'},signal)
      return invoke(args, signal)
    },
    output: {
      schema: {type:'object'},
      render(_, result) { return [{type:'text', text:JSON.stringify(result)}] }
    }
  })
  ctx.inject(['skills'], scope => {
    for (const folder of readdirSync(join(root, 'skills')).filter(f => f.startsWith('dex-'))) {
      const text = readFileSync(join(root, 'skills', folder, 'SKILL.md'), 'utf8')
      const [, header, content] = text.split(/^---$/m)
      scope.skills.register({
        name:folder, source:'runtime', provider:name,
        description:header.match(/^description: (.+)$/m)[1],
        content:content.trim() + '\n本次插件目录 D 为 ' + root
      })
    }
  })
}
