import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const configPath = join(process.env.SRC, 'packages/vitest/rollup.config.js')
const { default: makeConfig } = await import(pathToFileURL(configPath).href)

export default options => makeConfig(options).slice(0, 2)
