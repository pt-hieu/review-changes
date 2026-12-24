export enum AnalysisStatus {
  Pending = 'pending',
  Ready = 'ready',
  Failed = 'failed',
}

export enum FileStatusCode {
  Modified = 0,
  Added = 1,
  Removed = 2,
  Renamed = 3,
  Copied = 4,
}

export enum FileFlag {
  Binary = 1,
  Generated = 2,
}

export enum CommandKind {
  Collect = 'collect',
  Ingest = 'ingest',
  Candidate = 'candidate',
  Usage = 'usage',
}

export enum ExitCode {
  Usage = 64,
  UnsupportedSchema = 2,
  Unreadable = 66,
}
