import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

const checker = fileURLToPath(new URL('./check.mjs', import.meta.url))
const apps = fileURLToPath(new URL('../../client/ui', import.meta.url))

function setup(t) {
  const root = mkdtempSync(join(tmpdir(), 'cnr-vuecheck-'))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  const uiSrc = join(root, 'game')
  const fixture = join(root, 'app.vue')

  return {
    root, uiSrc,
    iconFile: join(uiSrc, 'assets/fonts/bngIcons/bngIcons.js'),
    writeApp: source => writeFileSync(fixture, source),
    check(dir = root) {
      const result = spawnSync(process.execPath, [checker, dir], {
        encoding: 'utf8',
        env: { ...process.env, BNG_UI_SRC: uiSrc },
      })
      assert.ifError(result.error)
      return result
    },
  }
}

test('existing apps pass without game sources', t => {
  const { check } = setup(t)
  const { status, stderr } = check(apps)
  assert.equal(status, 0, stderr)
})

test('unknown icons and BeamNG tag names fail without game sources', t => {
  const { writeApp, check } = setup(t)
  writeApp('<template><BngIcon type="cnrDefinitelyUnknownIcon" /><BngIcon type="vehicle" /></template>')
  const { status, stderr } = check()
  assert.equal(status, 1, stderr)
  assert.match(stderr, /app\.vue: unknown icon "cnrDefinitelyUnknownIcon"/)
  assert.match(stderr, /app\.vue: unknown icon "vehicle"/)
})

test('installed icon definitions take precedence over the inventory', t => {
  const { iconFile, writeApp, check } = setup(t)
  mkdirSync(dirname(iconFile), { recursive: true })
  writeFileSync(iconFile, [
    'const icons = Object.freeze({',
    '  "liveOnlyIcon": {},',
    '})',
    'const iconsByTag = Object.freeze({',
    '  "tagOnly": {},',
    '})',
  ].join('\n'))
  writeApp('<template><BngIcon type="liveOnlyIcon" /></template>')
  const live = check()
  assert.equal(live.status, 0, live.stderr)

  writeApp('<template><BngIcon type="play" /><BngIcon type="tagOnly" /></template>')
  const inventoryOnly = check()
  assert.equal(inventoryOnly.status, 1, inventoryOnly.stderr)
  assert.match(inventoryOnly.stderr, /unknown icon "play"/)
  assert.match(inventoryOnly.stderr, /unknown icon "tagOnly"/)
})

test('refresh writes sorted icon names and excludes tag names', t => {
  const { root, uiSrc, iconFile } = setup(t)
  mkdirSync(dirname(iconFile), { recursive: true })
  writeFileSync(iconFile, [
    'const icons = Object.freeze({',
    '  "zulu": {},',
    '  "alpha": {},',
    '})',
    'const iconsByTag = Object.freeze({',
    '  "tagOnly": {},',
    '})',
  ].join('\n'))
  for (const script of ['beamng-icons.mjs', 'refresh-icons.mjs']) {
    copyFileSync(new URL(script, import.meta.url), join(root, script))
  }
  const result = spawnSync(process.execPath, [join(root, 'refresh-icons.mjs')], {
    env: { ...process.env, BNG_UI_SRC: uiSrc },
    encoding: 'utf8',
  })
  assert.ifError(result.error)
  assert.equal(result.status, 0, result.stderr)
  assert.equal(readFileSync(join(root, 'beamng-icon-names.txt'), 'utf8'), 'alpha\nzulu\n')
})
