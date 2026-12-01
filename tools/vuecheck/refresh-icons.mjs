import { writeFileSync } from 'node:fs'
import { inventoryFile, readLiveIconNames } from './beamng-icons.mjs'

const names = [...readLiveIconNames()].sort()
writeFileSync(inventoryFile, names.join('\n') + '\n')
