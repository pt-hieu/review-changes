import { ReviewCategory, ReviewLineSide, ReviewVisualChange } from '../review/types.ts'
import {
  REVIEW_SESSION_SCHEMA_VERSION,
  type IndexedAnchor,
  type IndexedFileNote,
  type IndexedGroup,
  type IndexedLineNote,
  type IndexedVisual,
  type IndexedVisualLine,
  type SessionAnalysis,
} from '../contract.ts'
import { isNonNegativeInteger, isRecord, memberOf, optionalString, stringOr } from '../json.ts'
import { AnalysisStatus } from '../types.ts'

export const ANALYSIS_FILE_NAME = 'analysis.json'

function parseFileNote(value: unknown): IndexedFileNote | undefined {
  if (!isRecord(value) || !isNonNegativeInteger(value.fileIndex) || typeof value.text !== 'string') return undefined

  return { fileIndex: value.fileIndex, text: value.text, ...(value.critical === true ? { critical: true } : {}) }
}

function parseLineNote(value: unknown): IndexedLineNote | undefined {
  if (!isRecord(value) || !isNonNegativeInteger(value.fileIndex) || typeof value.text !== 'string' || typeof value.line !== 'number') return undefined

  const side = memberOf(Object.values(ReviewLineSide), value.side)

  if (side === undefined) return undefined

  return { fileIndex: value.fileIndex, side, line: value.line, text: value.text, ...(value.critical === true ? { critical: true } : {}) }
}

function parseAnchor(value: unknown): IndexedAnchor | undefined {
  if (!isRecord(value) || !isNonNegativeInteger(value.fileIndex)) return undefined

  const side = memberOf(Object.values(ReviewLineSide), value.side)

  return {
    fileIndex: value.fileIndex,
    ...(side === undefined ? {} : { side }),
    ...(typeof value.line === 'number' ? { line: value.line } : {}),
  }
}

function parseVisualLine(value: unknown): IndexedVisualLine | undefined {
  if (!isRecord(value) || typeof value.text !== 'string') return undefined

  const anchor = parseAnchor(value.anchor)

  return {
    text: value.text,
    depth: typeof value.depth === 'number' ? value.depth : 0,
    change: memberOf(Object.values(ReviewVisualChange), value.change) ?? ReviewVisualChange.Unchanged,
    ...(anchor === undefined ? {} : { anchor }),
  }
}

function parseVisual(value: unknown): IndexedVisual | undefined {
  if (!isRecord(value) || typeof value.caption !== 'string' || !Array.isArray(value.lines)) return undefined

  return { caption: value.caption, lines: value.lines.map(parseVisualLine).filter(line => line !== undefined) }
}

function parseNotes<Note>(value: unknown, parseNote: (note: unknown) => Note | undefined): Note[] | undefined {
  if (value === undefined) return []
  if (!Array.isArray(value)) return undefined

  return value.map(parseNote).filter(note => note !== undefined)
}

function parseGroup(value: unknown): IndexedGroup | undefined {
  if (!isRecord(value) || typeof value.key !== 'string' || typeof value.label !== 'string' || typeof value.summary !== 'string') return undefined
  if (!Array.isArray(value.fileIndexes)) return undefined

  const fileNotes = parseNotes(value.fileNotes, parseFileNote)
  const lineNotes = parseNotes(value.lineNotes, parseLineNote)
  const visual = value.visual === undefined ? undefined : parseVisual(value.visual)

  if (fileNotes === undefined || lineNotes === undefined) return undefined
  if (value.visual !== undefined && visual === undefined) return undefined

  return {
    key: value.key,
    label: value.label,
    category: memberOf(Object.values(ReviewCategory), value.category) ?? ReviewCategory.Other,
    summary: value.summary,
    ...(value.critical === true ? { critical: true } : {}),
    fileIndexes: value.fileIndexes.filter(isNonNegativeInteger),
    fileNotes,
    lineNotes,
    ...(visual === undefined ? {} : { visual }),
  }
}

export function parseSessionAnalysis(value: unknown): SessionAnalysis | undefined {
  if (!isRecord(value) || value.schemaVersion !== REVIEW_SESSION_SCHEMA_VERSION || typeof value.reviewId !== 'string') return undefined
  if (!Array.isArray(value.groups)) return undefined

  const status = memberOf(Object.values(AnalysisStatus), value.status)
  const groups = value.groups.map(parseGroup).filter(group => group !== undefined)
  const model = optionalString(value.model)
  const error = optionalString(value.error)

  if (status === undefined || groups.length !== value.groups.length) return undefined

  return {
    schemaVersion: REVIEW_SESSION_SCHEMA_VERSION,
    reviewId: value.reviewId,
    status,
    analysisStartedAt: stringOr(value.analysisStartedAt, ''),
    ...(model === undefined ? {} : { model }),
    ...(error === undefined ? {} : { error }),
    overallSummary: stringOr(value.overallSummary, ''),
    groups,
  }
}
