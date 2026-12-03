import { readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

export const uiSrc = process.env.BNG_UI_SRC || join(homedir(), '.local/share/Steam/steamapps/common/BeamNG.drive/ui/ui-vue/src')
export const iconFile = join(uiSrc, 'assets/fonts/bngIcons/bngIcons.js')
export const inventoryFile = new URL('./beamng-icon-names.txt', import.meta.url)

export function readLiveIconNames() {
  const source = readFileSync(iconFile, 'utf8')
  const definitions = source.match(/^const icons = Object\.freeze\(\{\r?\n([\s\S]*?)^\}\)/m)?.[1] ?? ''
  const names = new Set(Array.from(definitions.matchAll(/^ {2}"?(\w+)"?: \{/gm), match => match[1]))
  if (!names.size) throw new Error(`No icon names found in ${iconFile}`)
  return names
}
