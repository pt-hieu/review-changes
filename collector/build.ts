import { readdirSync, readFileSync, statSync } from 'node:fs'
import { dirname, join, relative } from 'node:path'

const collectorDirectory = import.meta.dir
const repositoryRoot = dirname(collectorDirectory)
const sourceDirectory = join(collectorDirectory, 'src')
const defaultOutputDirectory = join(repositoryRoot, 'plugins/review-changes/assets')
const bundleByteLimitUnderFileSystemCap = 3 * 1024 * 1024
const fileAllowedToUseStreams = 'main.ts'
const streamPattern = /process\.(stdout|stderr)|\bconsole\./

function sourceFiles(directory: string): string[] {
  return readdirSync(directory, { withFileTypes: true }).flatMap(entry => {
    const path = join(directory, entry.name)

    if (entry.isDirectory()) return entry.name === '__test__' ? [] : sourceFiles(path)

    return entry.name.endsWith('.ts') ? [path] : []
  })
}

const streamViolations = sourceFiles(sourceDirectory)
  .map(path => relative(sourceDirectory, path))
  .filter(path => path !== fileAllowedToUseStreams)
  .filter(path => streamPattern.test(readFileSync(join(sourceDirectory, path), 'utf8')))

if (streamViolations.length > 0) {
  console.error(`only main.ts may write to a stream, because the plugin parses stdout; found in: ${streamViolations.join(', ')}`)
  process.exit(1)
}

const outputDirectory = process.argv[2] ?? defaultOutputDirectory

const result = await Bun.build({
  entrypoints: [join(sourceDirectory, 'main.ts')],
  target: 'bun',
  format: 'esm',
  minify: true,
  splitting: false,
  outdir: outputDirectory,
  naming: { entry: 'review-changes.js' },
})

for (const message of result.logs) console.warn(message)

if (!result.success) process.exit(1)

const totalBytes = result.outputs.reduce((total, output) => total + statSync(output.path).size, 0)

if (totalBytes > bundleByteLimitUnderFileSystemCap) {
  console.error(`bundle is ${totalBytes} bytes, over the ${bundleByteLimitUnderFileSystemCap} byte limit`)
  process.exit(1)
}
