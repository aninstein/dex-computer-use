import { mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { frames, seconds, vector } from '../brand/canopy.mjs'

const path = process.argv[2]
if (!path) throw Error('Specify the output folder')
mkdirSync(path, { recursive: true })
const save = (file, txt) => writeFileSync(join(path, file), txt)
for (const theme of ['light', 'dark', 'mono']) {
  save(theme + '.svg', vector(theme))
  if (theme === 'mono') continue
  if (process.argv.includes('--app')) {
    const images = frames.map((frame) => vector(theme, { frame }))
    save(theme + '.json', JSON.stringify({ seconds, images }))
  } else {
    save(theme + '-icon.svg', vector(theme, { tile: true }))
    save(theme + '-animated.svg', vector(theme, { moving: true }))
  }
}
