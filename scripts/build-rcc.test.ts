import { describe, expect, test } from "bun:test"
import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import {
  buildBinaryRcc,
  lookupFileInBinaryRcc,
  parseQrcManifest,
  qtHash,
} from "./build-rcc"

describe("Qt Binary RCC v3 compiler", () => {
  test("qtHash matches Qt qresource.cpp hash behavior", () => {
    expect(qtHash("")).toBe(0)
    expect(qtHash("ui")).toBe(((0x75 << 4) + 0x69) & 0x0fffffff)
    // Verify 28-bit mask invariant on long strings
    const longHash = qtHash("ComicReaderView_very_long_name.qml")
    expect(longHash).toBeGreaterThan(0)
    expect(longHash).toBeLessThanOrEqual(0x0fffffff)
  })

  test("round-trips nested files and application.qrc byte-for-byte", () => {
    const qrcPath = resolve(import.meta.dir, "../application.qrc")
    const files = parseQrcManifest(readFileSync(qrcPath, "utf8"), qrcPath)
    expect(files.length).toBeGreaterThanOrEqual(5)

    const rcc = buildBinaryRcc(files)
    expect(String.fromCharCode(rcc[0]!, rcc[1]!, rcc[2]!, rcc[3]!)).toBe("qres")

    for (const file of files) {
      const extracted = lookupFileInBinaryRcc(rcc, `/${file.resourcePath}`)
      expect(extracted).not.toBeNull()
      expect(Buffer.from(extracted!).equals(Buffer.from(file.bytes))).toBe(true)
    }

    expect(lookupFileInBinaryRcc(rcc, "/ui/nonexistent.qml")).toBeNull()
  })
})
