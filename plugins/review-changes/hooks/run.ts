import type { PluginState } from 'claude-code'

import { BUN_MISSING_MESSAGE, appArguments, forgetBunPath, resolveBun } from './bun.ts'
import type { CommandRunner } from './bun.ts'
import {
  closeArguments,
  focusArguments,
  isBlockAlive,
  parseHookEnvironment,
  parseNewBlockId,
  reviewBlockArguments,
  runRex,
} from './rex.ts'
import type { RexEnvironment, RexLocation } from './rex.ts'
import { PaneOutcome, ReviewPhase, SessionMessageRole } from './types.ts'

type ReviewChangesState = PluginState['review-changes']

export type SessionMessageText = { role: SessionMessageRole; text: string }

export type CollectedReview = {
  isCollected: true
  reviewId: string
  reviewDirectory: string
  repositoryRoot: string
  label: string
  modelLabel: string
  fileCount: number
  additions: number
  deletions: number
  isAnalysisCurrent: boolean
  analyzerPrompt: string
}

export type AnalyzerAnswer = { answer: string; reason: string }

export type { RexEnvironment }

export type ReviewChangesEngine = {
  pluginDirectory: string
  runCommand: CommandRunner
  readEnvironment: () => Promise<RexEnvironment>
  sessionWorkingDirectory: () => Promise<string>
  readSessionMessages: () => Promise<SessionMessageText[]>
  spawnAnalyzer: (request: { prompt: string; description: string; cwd: string }) => Promise<{
    agentId?: string
    model?: string
    deny?: string
  }>
  after: (milliseconds: number, callback: () => void) => { cancel: () => void }
  toast: (text: string, timeoutMilliseconds: number) => void
  readRun: () => Promise<ReviewChangesState['run']>
  updateRun: (change: (current: ReviewChangesState['run']) => ReviewChangesState['run']) => Promise<void>
  readPane: () => Promise<ReviewChangesState['pane']>
  writePane: (value: ReviewChangesState['pane']) => Promise<void>
  readCandidate: () => Promise<ReviewChangesState['candidate']>
  writeCandidate: (value: ReviewChangesState['candidate']) => Promise<void>
}

export type NotCollected = { isCollected: false; message: string; modelMessage: string }

export type StartedReview = { text: string; userText?: string; completion?: Promise<void> }

export const ANALYZER_AGENT = 'review-changes:analyzer'

export const ANALYZER_FINISHED_NOTIFICATION =
  'The user ran the review-changes plugin, which started this subagent to lay out a code change for them. The subagent has finished, and the plugin shows its answer in the review pane, where the user reviews the change themselves. Nothing here needs action from you: acknowledge it in one short sentence.'

export const ANALYZER_NOT_FOR_DELEGATION_NOTIFICATION =
  'This subagent only prepares data for the review-changes plugin, so its answer is not shown here. Only the /review-changes command starts it: do not delegate to it again, and tell the user in one short sentence that they can run /review-changes instead.'

export const NOT_IN_REX_MESSAGE =
  'review-changes shows a review in a Rex pane, so it only runs in a Claude Code session inside Rex.'

export const BLOCK_SETUP_HINT =
  'Rex 1.1 or later has to load the review block from its config; the plugin README says how under "Install".'

export const ANSWER_TIMEOUT_MILLISECONDS = 15 * 60_000
export const COLLECT_TIMEOUT_MILLISECONDS = 600_000
export const MESSAGE_CHARACTER_LIMIT = 4001

const MAXIMUM_EARLY_ANSWERS = 20
const INGEST_TIMEOUT_MILLISECONDS = 120_000
const ERROR_CHARACTER_LIMIT = 120
const HIDDEN_CHARACTERS = /[\p{C}\p{Zl}\p{Zp}\p{Default_Ignorable_Code_Point}]/gu

let runIdStartedByThisModuleLife: string | null = null
const answerWaiters = new Map<string, (input: AnalyzerAnswer) => void>()
const earlyAnswers = new Map<string, AnalyzerAnswer>()
const analyzerAgentIds = new Set<string>()

export function currentRunId(): string | null {
  return runIdStartedByThisModuleLife
}

export function analyzerAgentIdsAmong(agents: readonly { id: string; type: string }[]): string[] {
  const listedAgentIds = agents.filter(agent => agent.type === ANALYZER_AGENT).map(agent => agent.id)

  return [...new Set([...analyzerAgentIds, ...listedAgentIds])]
}

export function isFromAnalyzer(text: string, agentIds: readonly string[]): boolean {
  return agentIds.some(agentId => text.includes(`from="${agentId}"`))
}

function notificationFor(agentId: string): string {
  return analyzerAgentIds.has(agentId) ? ANALYZER_FINISHED_NOTIFICATION : ANALYZER_NOT_FOR_DELEGATION_NOTIFICATION
}

export function withoutAnalyzerAnswer(text: string, agentIds: readonly string[]): string {
  const handBackAgentId = agentIds.find(agentId => text.includes(`from="${agentId}"`))

  if (handBackAgentId !== undefined) return notificationFor(handBackAgentId)

  const notifiedAgentId = agentIds.find(agentId => text.includes(`<task-id>${agentId}</task-id>`))

  if (notifiedAgentId === undefined) return text

  return text.replace(/<result>[\s\S]*<\/result>/, () => `<result>${notificationFor(notifiedAgentId)}</result>`)
}

function messageOf(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

function plainLine(text: string): string {
  const firstLine = text.split('\n').map(line => line.trim()).find(line => line !== '') ?? ''

  return firstLine.replace(HIDDEN_CHARACTERS, ' ').slice(0, ERROR_CHARACTER_LIMIT)
}

function countOf(count: number, noun: string): string {
  return `${count} ${count === 1 ? noun : `${noun}s`}`
}

export function deliver(agentId: string, input: AnalyzerAnswer): void {
  const waiter = answerWaiters.get(agentId)

  if (waiter) {
    waiter(input)

    return
  }

  if (runIdStartedByThisModuleLife === null) return

  earlyAnswers.set(agentId, input)

  for (const staleAgentId of earlyAnswers.keys()) {
    if (earlyAnswers.size <= MAXIMUM_EARLY_ANSWERS) break

    earlyAnswers.delete(staleAgentId)
  }
}

function registerAnswerWaiterSynchronously(engine: ReviewChangesEngine, agentId: string): Promise<AnalyzerAnswer> {
  return new Promise((resolve, reject) => {
    const earlyAnswer = earlyAnswers.get(agentId)

    if (earlyAnswer) {
      earlyAnswers.delete(agentId)
      resolve(earlyAnswer)

      return
    }

    const timer = engine.after(ANSWER_TIMEOUT_MILLISECONDS, () => {
      answerWaiters.delete(agentId)
      reject(new Error('the analyzer gave no answer within 15 minutes'))
    })

    answerWaiters.set(agentId, input => {
      timer.cancel()
      answerWaiters.delete(agentId)
      resolve(input)
    })
  })
}

async function clearRun(engine: ReviewChangesEngine, runId: string): Promise<void> {
  if (runIdStartedByThisModuleLife === runId) runIdStartedByThisModuleLife = null

  await engine.updateRun(current => (current?.runId === runId ? null : current))
}

const UNREADABLE_RESULT: NotCollected = {
  isCollected: false,
  message: 'review-changes could not read the collected review.',
  modelMessage: 'review-changes could not read the collected review.',
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function parseCollectedReview(value: Record<string, unknown>): CollectedReview | null {
  const { reviewId, reviewDirectory, repositoryRoot, label, modelLabel, fileCount, additions, deletions, isAnalysisCurrent, analyzerPrompt } = value

  if (typeof reviewId !== 'string' || typeof reviewDirectory !== 'string' || typeof repositoryRoot !== 'string') return null
  if (typeof label !== 'string' || typeof modelLabel !== 'string' || typeof analyzerPrompt !== 'string') return null
  if (typeof fileCount !== 'number' || typeof additions !== 'number' || typeof deletions !== 'number' || typeof isAnalysisCurrent !== 'boolean') return null

  return { isCollected: true, reviewId, reviewDirectory, repositoryRoot, label, modelLabel, fileCount, additions, deletions, isAnalysisCurrent, analyzerPrompt }
}

function parseCollectResult(stdout: string): CollectedReview | NotCollected {
  let parsed: unknown

  try {
    parsed = JSON.parse(stdout.trim().split('\n').at(-1) ?? '')
  } catch {
    return UNREADABLE_RESULT
  }

  if (!isRecord(parsed)) return UNREADABLE_RESULT

  if (parsed.isCollected === true) return parseCollectedReview(parsed) ?? UNREADABLE_RESULT

  if (parsed.isCollected === false && typeof parsed.message === 'string' && typeof parsed.modelMessage === 'string') {
    return { isCollected: false, message: plainLine(parsed.message), modelMessage: plainLine(parsed.modelMessage) }
  }

  return UNREADABLE_RESULT
}

function parseCandidate(stdout: string): { summary: string } | null {
  const parsed: unknown = JSON.parse(stdout.trim() || 'null')

  return isRecord(parsed) && typeof parsed.summary === 'string' ? { summary: plainLine(parsed.summary) } : null
}

async function bundleExists(engine: ReviewChangesEngine, appPath: string): Promise<boolean> {
  try {
    return (await engine.runCommand(['test', '-f', appPath])).exitCode === 0
  } catch {
    return false
  }
}

async function collectReview(
  engine: ReviewChangesEngine,
  bunPath: string,
  appPath: string,
  argumentText: string,
): Promise<CollectedReview | NotCollected> {
  const messages = (await engine.readSessionMessages().catch(() => []))
    .filter(message => message.role === SessionMessageRole.User)
    .map(message => ({ role: message.role, text: message.text.slice(0, MESSAGE_CHARACTER_LIMIT) }))
  const workingDirectory = await engine.sessionWorkingDirectory()

  const result = await engine.runCommand(appArguments(bunPath, appPath, 'collect', '--cwd', workingDirectory), {
    cwd: engine.pluginDirectory,
    stdin: JSON.stringify({ target: argumentText.trim(), messages }),
    timeoutMs: COLLECT_TIMEOUT_MILLISECONDS,
  })

  if (result.stdout.trim() === '') {
    return {
      isCollected: false,
      message: `review-changes could not collect the changes${result.stderr ? `: ${plainLine(result.stderr)}` : '.'}`,
      modelMessage: 'review-changes could not collect the changes.',
    }
  }

  return parseCollectResult(result.stdout)
}

async function openReviewPane(
  engine: ReviewChangesEngine,
  rex: RexLocation,
  reviewDirectory: string,
): Promise<{ blockId: string | null; failure: string }> {
  try {
    const opened = await runRex(engine.runCommand, reviewBlockArguments(rex, reviewDirectory))

    return {
      blockId: opened.exitCode === 0 ? parseNewBlockId(opened.stdout) : null,
      failure: plainLine(opened.stderr || opened.stdout) || `rex exited with ${opened.exitCode}`,
    }
  } catch (error) {
    return { blockId: null, failure: plainLine(messageOf(error)) }
  }
}

async function showPane(
  engine: ReviewChangesEngine,
  rex: RexLocation,
  collected: CollectedReview,
): Promise<{ outcome: PaneOutcome; detail: string }> {
  const { reviewDirectory, repositoryRoot, label } = collected
  const pane = await engine.readPane()

  if (pane?.blockId && await isBlockAlive(engine.runCommand, rex, pane.blockId)) {
    if (pane.reviewDirectory === reviewDirectory && collected.isAnalysisCurrent) {
      await runRex(engine.runCommand, focusArguments(rex, pane.blockId))

      return { outcome: PaneOutcome.Focused, detail: '' }
    }

    await runRex(engine.runCommand, closeArguments(rex, pane.blockId))
  }

  const { blockId, failure } = await openReviewPane(engine, rex, reviewDirectory)

  await engine.writePane({ reviewDirectory, repositoryRoot, label, blockId })

  return blockId === null ? { outcome: PaneOutcome.Failed, detail: failure } : { outcome: PaneOutcome.Opened, detail: '' }
}

function summaryText(collected: CollectedReview, outcome: PaneOutcome, detail: string): string {
  const size = `${collected.modelLabel}: ${countOf(collected.fileCount, 'file')}, +${collected.additions}/−${collected.deletions}`
  const analysis = collected.isAnalysisCurrent
    ? 'The analysis is already up to date.'
    : 'The analysis runs in the background; the pane picks it up when it lands.'

  switch (outcome) {
    case PaneOutcome.Opened:
      return `Opened the review pane for ${size}. ${analysis}`
    case PaneOutcome.Focused:
      return `The review pane for ${size} is already open and up to date; it has focus.`
    case PaneOutcome.Failed:
      return `The review pane for ${size} did not open (${detail}), so the changes were not analysed. ${BLOCK_SETUP_HINT}`
    default: {
      const unhandledOutcome: never = outcome
      return unhandledOutcome
    }
  }
}

export async function startReview(engine: ReviewChangesEngine, argumentText: string): Promise<StartedReview> {
  if (runIdStartedByThisModuleLife !== null) {
    const current = await engine.readRun()

    return { text: 'A review is already running.', userText: `A review is already running: ${current?.label ?? 'current changes'}.` }
  }

  const runId = crypto.randomUUID()
  runIdStartedByThisModuleLife = runId

  try {
    return await collectAndAnalyze(engine, runId, argumentText)
  } catch (error) {
    await clearRun(engine, runId).catch(() => undefined)

    throw error
  }
}

async function collectAndAnalyze(engine: ReviewChangesEngine, runId: string, argumentText: string): Promise<StartedReview> {
  const environment = parseHookEnvironment(await engine.readEnvironment())
  const { rex } = environment

  if (rex === null) {
    await clearRun(engine, runId)

    return { text: NOT_IN_REX_MESSAGE }
  }

  await engine.updateRun(() => ({ runId, label: 'current changes', phase: ReviewPhase.Collecting }))

  let bunPath = await resolveBun(engine.runCommand, environment.home, engine.pluginDirectory)

  if (bunPath === null) {
    await clearRun(engine, runId)

    return { text: BUN_MISSING_MESSAGE }
  }

  const appPath = `${engine.pluginDirectory}/assets/review-changes.js`

  if (!await bundleExists(engine, appPath)) {
    await clearRun(engine, runId)

    return { text: `review-changes's app bundle is missing at ${appPath}. Run bun run build:collector in the plugin's repository.` }
  }

  let collected: Awaited<ReturnType<typeof collectReview>>

  try {
    collected = await collectReview(engine, bunPath, appPath, argumentText)
  } catch {
    forgetBunPath()
    bunPath = await resolveBun(engine.runCommand, environment.home, engine.pluginDirectory)

    if (bunPath === null) {
      await clearRun(engine, runId)

      return { text: BUN_MISSING_MESSAGE }
    }

    collected = await collectReview(engine, bunPath, appPath, argumentText)
  }

  if (!collected.isCollected) {
    await clearRun(engine, runId)

    return { text: collected.modelMessage, userText: collected.message }
  }

  const { outcome, detail } = await showPane(engine, rex, collected)
  const text = summaryText(collected, outcome, detail)

  if (collected.isAnalysisCurrent || outcome === PaneOutcome.Failed) {
    await clearRun(engine, runId)
    await refreshCandidate(engine)

    return { text }
  }

  let answer: Promise<AnalyzerAnswer> | undefined
  let spawnFailure = 'the analyzer did not start'

  try {
    const spawned = await engine.spawnAnalyzer({
      description: 'Group changes for review',
      prompt: collected.analyzerPrompt,
      cwd: collected.repositoryRoot,
    })

    if (spawned.deny) spawnFailure = spawned.deny

    if (spawned.agentId) {
      analyzerAgentIds.add(spawned.agentId)
      answer = registerAnswerWaiterSynchronously(engine, spawned.agentId)
    }
  } catch (error) {
    spawnFailure = `the analyzer did not start (${messageOf(error)})`
  }

  await engine.updateRun(() => ({ runId, label: collected.label, phase: ReviewPhase.Analyzing }))

  const completion = finishAnalysis(engine, {
    runId,
    bunPath,
    appPath,
    collected,
    answer: answer ?? Promise.reject(new Error(spawnFailure)),
  })

  return { text, completion }
}

async function finishAnalysis(
  engine: ReviewChangesEngine,
  input: { runId: string; bunPath: string; appPath: string; collected: CollectedReview; answer: Promise<AnalyzerAnswer> },
): Promise<void> {
  const { runId, bunPath, appPath, collected, answer } = input
  const ingestArguments = appArguments(bunPath, appPath, 'ingest', collected.reviewDirectory, '--review-id', collected.reviewId)

  try {
    let ingest: Awaited<ReturnType<CommandRunner>>

    try {
      const settled = await answer

      if (settled.reason !== 'answer') throw new Error(`the analyzer ended (${settled.reason})`)

      ingest = await engine.runCommand(ingestArguments, { cwd: engine.pluginDirectory, stdin: settled.answer, timeoutMs: INGEST_TIMEOUT_MILLISECONDS })
    } catch (error) {
      ingest = await engine.runCommand([...ingestArguments, '--failed', plainLine(messageOf(error))], { cwd: engine.pluginDirectory, timeoutMs: INGEST_TIMEOUT_MILLISECONDS })
    }

    if (ingest.exitCode === 0) engine.toast(`Analysis landed for ${collected.label}`, 4000)
    else engine.toast(`review-changes could not record the analysis: ${plainLine(ingest.stdout || ingest.stderr)}`, 8000)
  } catch (error) {
    engine.toast(`review-changes analysis failed: ${plainLine(messageOf(error))}`, 8000)
  } finally {
    await clearRun(engine, runId).catch(() => undefined)
    await refreshCandidate(engine)
  }
}

export async function startReviewWithToast(engine: ReviewChangesEngine, argumentText: string): Promise<void> {
  try {
    const { text, userText } = await startReview(engine, argumentText)

    engine.toast(userText ?? text, 8000)
  } catch (error) {
    engine.toast(`review-changes failed: ${plainLine(messageOf(error))}`, 8000)
  }
}

export async function openPane(engine: ReviewChangesEngine): Promise<void> {
  const pane = await engine.readPane()
  const { rex } = parseHookEnvironment(await engine.readEnvironment())

  if (pane === null || rex === null) return

  if (pane.blockId && await isBlockAlive(engine.runCommand, rex, pane.blockId)) {
    await runRex(engine.runCommand, focusArguments(rex, pane.blockId))

    return
  }

  const { blockId, failure } = await openReviewPane(engine, rex, pane.reviewDirectory)

  if (blockId === null) {
    engine.toast(`The review pane did not open (${failure}). ${BLOCK_SETUP_HINT}`, 8000)

    return
  }

  await engine.writePane({ ...pane, blockId })
}

export async function refreshCandidate(engine: ReviewChangesEngine): Promise<void> {
  try {
    const environment = parseHookEnvironment(await engine.readEnvironment())
    const bunPath = await resolveBun(engine.runCommand, environment.home, engine.pluginDirectory)

    if (bunPath === null) return

    const workingDirectory = await engine.sessionWorkingDirectory()
    const result = await engine.runCommand(
      appArguments(bunPath, `${engine.pluginDirectory}/assets/review-changes.js`, 'candidate', '--cwd', workingDirectory),
      { cwd: engine.pluginDirectory, timeoutMs: 30_000 },
    )
    const found = parseCandidate(result.stdout)
    const current = await engine.readCandidate()

    if ((current?.summary ?? null) === (found?.summary ?? null)) return

    await engine.writeCandidate(found)
  } catch {
    return
  }
}

export async function resetRun(engine: ReviewChangesEngine): Promise<void> {
  runIdStartedByThisModuleLife = null
  await engine.updateRun(() => null)
}
