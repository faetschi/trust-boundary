// Reference vectors from Node itself, for the durable read's decode and size format (FuzzDurableRead's oracle check).
// Usage: node fuzz-node-vectors.mjs OUT_DIR
// utf8.txt: "<input hex> <Buffer.toString('utf-8') hex>" per line. formatsize.txt: "<bytes> <formatSize(bytes)>" per line.
// formatSize is pi-coding-agent 0.87.1 dist/core/tools/truncate.js formatSize, copied; no Pi code is loaded.
import { writeFileSync } from "node:fs";
import { join } from "node:path";

const out = process.argv[2];
const edges = [0x00, 0x41, 0x7f, 0x80, 0x8f, 0x90, 0x9f, 0xa0, 0xbf, 0xc0, 0xc1, 0xc2, 0xdf, 0xe0, 0xe1, 0xec, 0xed, 0xee,
  0xef, 0xf0, 0xf1, 0xf3, 0xf4, 0xf5, 0xff];
const lines = [];
const emit = (bytes) => {
  const input = Buffer.from(bytes);
  lines.push(`${input.toString("hex")} ${Buffer.from(input.toString("utf-8"), "utf-8").toString("hex")}`);
};
for (let a = 0; a < 256; a++) {
  emit([a]);
  for (let b = 0; b < 256; b++) emit([a, b]);
}
for (const a of edges) for (const b of edges) for (const c of edges) {
  emit([a, b, c]);
  for (const d of edges) emit([a, b, c, d]);
}
let seed = 0x2545f491;
const next = () => (seed = (seed * 1103515245 + 12345) >>> 0) >>> 24;
for (let i = 0; i < 200000; i++) {
  const n = 1 + (next() % 9);
  emit(Array.from({ length: n }, () => (next() & 1 ? edges[next() % edges.length] : next())));
}
writeFileSync(join(out, "utf8.txt"), lines.join("\n") + "\n");

function formatSize(bytes) {
  if (bytes < 1024) {
    return `${bytes}B`;
  } else if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)}KB`;
  } else {
    return `${(bytes / (1024 * 1024)).toFixed(1)}MB`;
  }
}
const sizes = [];
for (let size = 0; size <= (1 << 20) + 1024; size++) sizes.push(`${size} ${formatSize(size)}`);
writeFileSync(join(out, "formatsize.txt"), sizes.join("\n") + "\n");
console.log(`utf8 ${lines.length} formatsize ${sizes.length}`);
