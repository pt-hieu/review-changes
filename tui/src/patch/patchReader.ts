import { closeSync, fstatSync, openSync } from 'node:fs'

export class PatchReader {
  readonly descriptor: number
  readonly byteLength: number

  constructor(path: string) {
    this.descriptor = openSync(path, 'r')
    this.byteLength = fstatSync(this.descriptor).size
  }

  close(): void {
    closeSync(this.descriptor)
  }
}
