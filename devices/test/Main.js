// The harness's own FFI on Node: file IO and argv. Library calls only.
import fs from "node:fs";

export const machineNames = (directory) => () =>
  fs.readdirSync(directory).filter((f) => f.endsWith(".json")).map((f) => f.slice(0, -5)).sort();

export const readText = (path) => () => fs.readFileSync(path, "utf8");

export const writeText = (path) => (content) => () => fs.writeFileSync(path, content);

export const arg = (i) => () => process.argv[i + 2] ?? "";
