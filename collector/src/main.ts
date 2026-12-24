import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { findReviewCandidate } from './review/git.ts'
import { ingestAnalysis } from './analysis/ingest.ts'
import { ANALYSIS_FILE_NAME } from './analysis/sessionAnalysis.ts'
import { collect, parseCollectInput } from './collect/collect.ts'
import { createCommandRunner } from './collect/commandRunner.ts'
import { isRecord } from './json.ts'
import { CommandKind, ExitCode } from './types.ts'
import { UnsupportedSchemaError } from './session/readSession.ts'

const USAGE = [
  'usage: review-changes collect --cwd DIR            (stdin: {"target": string, "messages": [...]})',
  '       review-changes ingest <reviewDirectory> --review-id ID [--failed REASON]   (stdin: the analyzer answer)',
  '       review-changes candidate --cwd DIR',
].join('\n')

type Command =
  | { kind: CommandKind.Collect; workingDirectory: string }
  | { kind: CommandKind.Ingest; reviewDirectory: string; reviewId: string; failedReason: string | undefined }
  | { kind: CommandKind.Candidate; workingDirectory: string }
  | { kind: CommandKind.Usage }

function valueOfOption(argumentsList: string[], name: string): string | undefined {
  const position = argumentsList.indexOf(name)

  return position === -1 ? undefined : argumentsList[position + 1]
}

function print(value: unknown): void {
  process.stdout.write(`${JSON.stringify(value)}\n`)
}

function readCollectInput(text: string): ReturnType<typeof parseCollectInput> {
  try {
    return parseCollectInput(JSON.parse(text))
  } catch {
    return undefined
  }
}

async function runCollect(workingDirectory: string): Promise<number> {
  const input = readCollectInput(await Bun.stdin.text())

  if (input === undefined) {
    print({ isCollected: false, message: 'review-changes collect expects JSON on stdin.', modelMessage: 'review-changes collect expects JSON on stdin.' })

    return ExitCode.Usage
  }

  print(await collect(input, workingDirectory))

  return 0
}

async function runIngest(reviewDirectory: string, reviewId: string, failedReason: string | undefined): Promise<number> {
  let analysisStartedAt = new Date().toISOString()

  try {
    const existing: unknown = JSON.parse(readFileSync(join(reviewDirectory, ANALYSIS_FILE_NAME), 'utf8'))

    if (isRecord(existing) && typeof existing.analysisStartedAt === 'string') analysisStartedAt = existing.analysisStartedAt
  } catch {
    analysisStartedAt = new Date().toISOString()
  }

  try {
    const outcome = ingestAnalysis({
      reviewDirectory,
      reviewId,
      analysisStartedAt,
      ...(failedReason === undefined ? { answer: await Bun.stdin.text() } : { failedReason }),
    })

    print(outcome)

    return outcome.isIngested ? 0 : ExitCode.Unreadable
  } catch (error) {
    print({ isIngested: false, message: error instanceof Error ? error.message : 'unreadable review' })

    return error instanceof UnsupportedSchemaError ? ExitCode.UnsupportedSchema : ExitCode.Unreadable
  }
}

async function runCandidate(workingDirectory: string): Promise<number> {
  print(await findReviewCandidate(createCommandRunner(), workingDirectory))

  return 0
}

function parseCommandLine(argumentsList: string[], currentDirectory: string): Command {
  const [subcommand, reviewDirectory] = argumentsList
  const workingDirectory = valueOfOption(argumentsList, '--cwd') ?? currentDirectory

  if (subcommand === CommandKind.Collect) return { kind: CommandKind.Collect, workingDirectory }
  if (subcommand === CommandKind.Candidate) return { kind: CommandKind.Candidate, workingDirectory }

  if (subcommand === CommandKind.Ingest) {
    const reviewId = valueOfOption(argumentsList, '--review-id')

    if (reviewDirectory === undefined || reviewId === undefined) return { kind: CommandKind.Usage }

    return { kind: CommandKind.Ingest, reviewDirectory, reviewId, failedReason: valueOfOption(argumentsList, '--failed') }
  }

  return { kind: CommandKind.Usage }
}

async function main(command: Command): Promise<number> {
  switch (command.kind) {
    case CommandKind.Collect:
      return runCollect(command.workingDirectory)
    case CommandKind.Ingest:
      return runIngest(command.reviewDirectory, command.reviewId, command.failedReason)
    case CommandKind.Candidate:
      return runCandidate(command.workingDirectory)
    case CommandKind.Usage:
      process.stderr.write(`${USAGE}\n`)

      return ExitCode.Usage
    default: {
      const unhandledCommand: never = command
      return unhandledCommand
    }
  }
}

process.exit(await main(parseCommandLine(process.argv.slice(2), process.cwd())))
