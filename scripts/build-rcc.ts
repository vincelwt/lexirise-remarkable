import { readFileSync, statSync, writeFileSync } from "node:fs"
import { dirname, resolve } from "node:path"

/**
 * Zero-dependency Qt Binary Resource (.rcc format v3, uncompressed) compiler.
 * Produces files readable by Qt 5 and Qt 6 QResource::registerResource().
 */

const FLAG_DIRECTORY = 0x02
const FLAG_FILE = 0x00
const QLOCALE_ANY_TERRITORY = 0
const QLOCALE_C = 1
const RCC_VERSION = 3
const HEADER_BYTES = 24
const TREE_NODE_BYTES = 22

export type RccInputFile = {
  /** Resource path inside the archive, e.g. "ui/main.qml" */
  resourcePath: string
  bytes: Uint8Array
  mtimeMs?: bigint
}

type TreeNode = {
  name: string
  isDir: boolean
  children: Map<string, TreeNode>
  bytes?: Uint8Array
  mtimeMs: bigint
  nameOffset: number
  dataOffset: number
  childOffset: number
}

/** Exact port of Qt's qt_hash(QStringView) used by QResourceRoot::findNode. */
export function qtHash(value: string): number {
  let h = 0
  for (let i = 0; i < value.length; i++) {
    h = (((h << 4) >>> 0) + value.charCodeAt(i)) >>> 0
    h = (h ^ ((h & 0xf0000000) >>> 23)) >>> 0
  }
  return (h & 0x0fffffff) >>> 0
}

function makeDirNode(name: string): TreeNode {
  return {
    name,
    isDir: true,
    children: new Map(),
    mtimeMs: 0n,
    nameOffset: 0,
    dataOffset: 0,
    childOffset: 0,
  }
}

function normalizeResourceSegments(resourcePath: string): string[] {
  return resourcePath
    .replace(/\\/g, "/")
    .split("/")
    .map((segment) => segment.trim())
    .filter((segment) => segment.length > 0 && segment !== ".")
}

function sortedChildren(node: TreeNode): TreeNode[] {
  return Array.from(node.children.values()).sort((a, b) => {
    const ha = qtHash(a.name)
    const hb = qtHash(b.name)
    if (ha !== hb) return ha - hb
    return a.name < b.name ? -1 : a.name > b.name ? 1 : 0
  })
}

export function buildBinaryRcc(files: RccInputFile[]): Uint8Array {
  const root = makeDirNode("")

  for (const file of files) {
    const segments = normalizeResourceSegments(file.resourcePath)
    if (segments.length === 0) {
      throw new Error(`Invalid empty resource path: "${file.resourcePath}"`)
    }
    let current = root
    for (let i = 0; i < segments.length - 1; i++) {
      const seg = segments[i]!
      let next = current.children.get(seg)
      if (!next) {
        next = makeDirNode(seg)
        current.children.set(seg, next)
      } else if (!next.isDir) {
        throw new Error(`Path collision at "${seg}" in "${file.resourcePath}"`)
      }
      current = next
    }
    const fileName = segments[segments.length - 1]!
    if (current.children.has(fileName)) {
      throw new Error(`Duplicate resource entry: "${file.resourcePath}"`)
    }
    current.children.set(fileName, {
      name: fileName,
      isDir: false,
      children: new Map(),
      bytes: file.bytes,
      mtimeMs: file.mtimeMs ?? 0n,
      nameOffset: 0,
      dataOffset: 0,
      childOffset: 0,
    })
  }

  // 1. Serialize uncompressed data blobs
  const dataChunks: Uint8Array[] = []
  let dataCursor = 0
  const dataStack: TreeNode[] = [root]
  while (dataStack.length > 0) {
    const dir = dataStack.pop()!
    for (const child of sortedChildren(dir)) {
      if (child.isDir) {
        dataStack.push(child)
      } else {
        const payload = child.bytes ?? new Uint8Array(0)
        child.dataOffset = dataCursor
        const lenBuf = new Uint8Array(4)
        new DataView(lenBuf.buffer).setUint32(0, payload.byteLength, false)
        dataChunks.push(lenBuf, payload)
        dataCursor += 4 + payload.byteLength
      }
    }
  }

  // 2. Serialize UTF-16BE deduplicated names table
  const nameOffsets = new Map<string, number>()
  const nameChunks: Uint8Array[] = []
  let nameCursor = 0
  const nameStack: TreeNode[] = [root]
  while (nameStack.length > 0) {
    const dir = nameStack.pop()!
    for (const child of sortedChildren(dir)) {
      if (child.isDir) {
        nameStack.push(child)
      }
      const existing = nameOffsets.get(child.name)
      if (existing !== undefined) {
        child.nameOffset = existing
      } else {
        child.nameOffset = nameCursor
        nameOffsets.set(child.name, nameCursor)
        const entry = new Uint8Array(2 + 4 + child.name.length * 2)
        const view = new DataView(entry.buffer)
        view.setUint16(0, child.name.length, false)
        view.setUint32(2, qtHash(child.name), false)
        for (let i = 0; i < child.name.length; i++) {
          view.setUint16(6 + i * 2, child.name.charCodeAt(i), false)
        }
        nameChunks.push(entry)
        nameCursor += entry.byteLength
      }
    }
  }

  // 3. Assign child indices (LIFO stack order matching Qt rcc.cpp)
  const indexStack: TreeNode[] = [root]
  let nodeIndex = 1
  while (indexStack.length > 0) {
    const dir = indexStack.pop()!
    dir.childOffset = nodeIndex
    for (const child of sortedChildren(dir)) {
      nodeIndex += 1
      if (child.isDir) {
        indexStack.push(child)
      }
    }
  }

  // 4. Serialize tree nodes (22 bytes each, big-endian)
  const treeBuf = new Uint8Array(nodeIndex * TREE_NODE_BYTES)
  const treeView = new DataView(treeBuf.buffer)
  let writeNodeIdx = 0

  const writeNode = (node: TreeNode) => {
    const base = writeNodeIdx * TREE_NODE_BYTES
    writeNodeIdx += 1
    treeView.setUint32(base, node.nameOffset, false)
    if (node.isDir) {
      treeView.setUint16(base + 4, FLAG_DIRECTORY, false)
      treeView.setUint32(base + 6, node.children.size, false)
      treeView.setUint32(base + 10, node.childOffset, false)
    } else {
      treeView.setUint16(base + 4, FLAG_FILE, false)
      treeView.setUint16(base + 6, QLOCALE_ANY_TERRITORY, false)
      treeView.setUint16(base + 8, QLOCALE_C, false)
      treeView.setUint32(base + 10, node.dataOffset, false)
    }
    treeView.setBigUint64(base + 14, node.mtimeMs, false)
  }

  writeNode(root)
  const writeStack: TreeNode[] = [root]
  while (writeStack.length > 0) {
    const dir = writeStack.pop()!
    for (const child of sortedChildren(dir)) {
      writeNode(child)
      if (child.isDir) {
        writeStack.push(child)
      }
    }
  }

  // 5. Assemble final binary: [Header][Data][Names][Tree]
  const dataOffset = HEADER_BYTES
  const namesOffset = dataOffset + dataCursor
  const treeOffset = namesOffset + nameCursor
  const totalBytes = treeOffset + treeBuf.byteLength

  const out = new Uint8Array(totalBytes)
  const headerView = new DataView(out.buffer)
  out[0] = 0x71 // 'q'
  out[1] = 0x72 // 'r'
  out[2] = 0x65 // 'e'
  out[3] = 0x73 // 's'
  headerView.setUint32(4, RCC_VERSION, false)
  headerView.setUint32(8, treeOffset, false)
  headerView.setUint32(12, dataOffset, false)
  headerView.setUint32(16, namesOffset, false)
  headerView.setUint32(20, 0, false) // overall_flags = NoCompression

  let pos = dataOffset
  for (const chunk of dataChunks) {
    out.set(chunk, pos)
    pos += chunk.byteLength
  }
  for (const chunk of nameChunks) {
    out.set(chunk, pos)
    pos += chunk.byteLength
  }
  out.set(treeBuf, treeOffset)

  return out
}

/**
 * Minimal .qrc parser supporting <qresource prefix="..."> and <file alias="...">path</file>.
 */
export function parseQrcManifest(
  qrcContent: string,
  qrcFilePath: string,
): RccInputFile[] {
  const baseDir = dirname(qrcFilePath)
  const files: RccInputFile[] = []
  const qresourceRegex = /<qresource([^>]*)>([\s\S]*?)<\/qresource>/gi
  const fileRegex = /<file([^>]*)>([\s\S]*?)<\/file>/gi

  for (const resMatch of qrcContent.matchAll(qresourceRegex)) {
    const attrs = resMatch[1] ?? ""
    const inner = resMatch[2] ?? ""
    const prefixMatch = attrs.match(/prefix\s*=\s*["']([^"']*)["']/i)
    const prefix = (prefixMatch?.[1] ?? "/").replace(/^\/+|\/+$/g, "")

    for (const fileMatch of inner.matchAll(fileRegex)) {
      const fileAttrs = fileMatch[1] ?? ""
      const relPath = (fileMatch[2] ?? "").trim()
      if (!relPath) continue

      const aliasMatch = fileAttrs.match(/alias\s*=\s*["']([^"']*)["']/i)
      const alias = (aliasMatch?.[1] ?? relPath).replace(/^\/+/, "")
      const resourcePath = prefix ? `${prefix}/${alias}` : alias
      const absPath = resolve(baseDir, relPath)
      const bytes = new Uint8Array(readFileSync(absPath))
      const stat = statSync(absPath)

      files.push({
        resourcePath,
        bytes,
        mtimeMs: BigInt(Math.trunc(stat.mtimeMs)),
      })
    }
  }

  return files
}

/**
 * Independent Qt QResourceRoot::findNode binary lookup verifier (mirrors Qt qresource.cpp).
 */
export function lookupFileInBinaryRcc(
  rcc: Uint8Array,
  path: string,
): Uint8Array | null {
  if (rcc.byteLength < HEADER_BYTES) return null
  if (
    rcc[0] !== 0x71 ||
    rcc[1] !== 0x72 ||
    rcc[2] !== 0x65 ||
    rcc[3] !== 0x73
  ) {
    return null
  }
  const view = new DataView(rcc.buffer, rcc.byteOffset, rcc.byteLength)
  const version = view.getUint32(4, false)
  if (version < 1 || version > 3) return null
  const treeOffset = view.getUint32(8, false)
  const dataOffset = view.getUint32(12, false)
  const namesOffset = view.getUint32(16, false)
  const stride = version >= 2 ? 22 : 14

  const nodeOffset = (idx: number) => treeOffset + idx * stride
  const nodeHash = (idx: number) => {
    const nOff = view.getUint32(nodeOffset(idx), false)
    return view.getUint32(namesOffset + nOff + 2, false)
  }
  const nodeName = (idx: number) => {
    const nOff = view.getUint32(nodeOffset(idx), false)
    const len = view.getUint16(namesOffset + nOff, false)
    let s = ""
    for (let i = 0; i < len; i++) {
      s += String.fromCharCode(
        view.getUint16(namesOffset + nOff + 6 + i * 2, false),
      )
    }
    return s
  }

  const segments = normalizeResourceSegments(path)
  let childCount = view.getUint32(nodeOffset(0) + 6, false)
  let firstChild = view.getUint32(nodeOffset(0) + 10, false)

  for (let sIdx = 0; sIdx < segments.length; sIdx++) {
    const segment = segments[sIdx]!
    const targetHash = qtHash(segment)
    if (childCount === 0) return null

    let l = 0
    let r = childCount - 1
    let mid = Math.floor((l + r + 1) / 2)
    while (r !== l) {
      const h = nodeHash(firstChild + mid)
      if (targetHash === h) break
      if (targetHash < h) r = mid - 1
      else l = mid
      mid = Math.floor((l + r + 1) / 2)
    }

    let cursor = firstChild + mid
    if (nodeHash(cursor) !== targetHash) return null
    while (cursor > firstChild && nodeHash(cursor - 1) === targetHash) {
      cursor -= 1
    }

    let matched = -1
    for (
      ;
      cursor < firstChild + childCount && nodeHash(cursor) === targetHash;
      cursor += 1
    ) {
      if (nodeName(cursor) === segment) {
        matched = cursor
        break
      }
    }
    if (matched === -1) return null

    const base = nodeOffset(matched)
    const flags = view.getUint16(base + 4, false)
    const isLast = sIdx === segments.length - 1
    if (isLast) {
      if (flags & FLAG_DIRECTORY) return null
      const dOff = view.getUint32(base + 10, false)
      const len = view.getUint32(dataOffset + dOff, false)
      return rcc.subarray(dataOffset + dOff + 4, dataOffset + dOff + 4 + len)
    }
    if (!(flags & FLAG_DIRECTORY)) return null
    childCount = view.getUint32(base + 6, false)
    firstChild = view.getUint32(base + 10, false)
  }

  return null
}

if (import.meta.main) {
  const args = process.argv.slice(2)
  const qrcPath = args[0]
  const outPath = args[1]
  if (!qrcPath || !outPath) {
    console.error(
      "Usage: bun remarkable/scripts/build-rcc.ts <input.qrc> <output.rcc>",
    )
    process.exit(1)
  }
  const absQrc = resolve(qrcPath)
  const files = parseQrcManifest(readFileSync(absQrc, "utf8"), absQrc)
  if (files.length === 0) {
    console.error(`No <file> entries found in ${absQrc}`)
    process.exit(1)
  }
  const binary = buildBinaryRcc(files)
  for (const file of files) {
    const found = lookupFileInBinaryRcc(binary, `/${file.resourcePath}`)
    if (!found || found.byteLength !== file.bytes.byteLength) {
      throw new Error(`RCC self-check failed for /${file.resourcePath}`)
    }
  }
  writeFileSync(resolve(outPath), binary)
  console.log(
    `Built ${outPath} (${binary.byteLength} bytes, ${files.length} resources verified)`,
  )
}
