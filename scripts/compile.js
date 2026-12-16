// Offline solc-js type-check / compile script.
// Usage: node scripts/compile.js
const fs = require("fs");
const path = require("path");
const solc = require("solc");

const ROOT = path.resolve(__dirname, "..");
const CONTRACTS = path.join(ROOT, "contracts");
const NODE_MODULES = path.join(ROOT, "node_modules");

function walk(dir, acc = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(p, acc);
    else if (entry.name.endsWith(".sol")) acc.push(p);
  }
  return acc;
}

function rel(p) {
  return path.relative(ROOT, p).split(path.sep).join("/");
}

const sources = {};
for (const file of walk(CONTRACTS)) {
  sources[rel(file)] = { content: fs.readFileSync(file, "utf8") };
}

function findImports(importPath) {
  let resolved;
  if (importPath.startsWith(".")) {
    // relative to contracts/ (our files only import from same dir or ./interfaces)
    resolved = path.resolve(CONTRACTS, importPath);
  } else {
    resolved = path.resolve(NODE_MODULES, importPath);
  }
  if (!fs.existsSync(resolved)) {
    return { error: "File not found: " + importPath };
  }
  return { contents: fs.readFileSync(resolved, "utf8") };
}

const input = {
  language: "Solidity",
  sources,
  settings: {
    optimizer: { enabled: true, runs: 200 },
    evmVersion: "cancun",
    outputSelection: {
      "*": {
        "*": ["abi", "evm.bytecode.object", "evm.deployedBytecode.object", "metadata"],
      },
    },
  },
};

const output = JSON.parse(
  solc.compile(JSON.stringify(input), { import: findImports })
);

let hasError = false;
for (const err of output.errors || []) {
  const sev = err.severity === "error" ? "ERROR" : "warn";
  if (err.severity === "error") hasError = true;
  console.log(`[${sev}] ${err.formattedMessage}`);
}

if (hasError) {
  process.exit(1);
}

const outDir = path.join(ROOT, "build");
fs.rmSync(outDir, { recursive: true, force: true });
fs.mkdirSync(outDir, { recursive: true });

for (const [file, contracts] of Object.entries(output.contracts || {})) {
  for (const [name, artifact] of Object.entries(contracts)) {
    if (!artifact.evm || !artifact.evm.bytecode || !artifact.evm.bytecode.object) continue;
    const base = file.split("/").pop().replace(".sol", "");
    fs.writeFileSync(
      path.join(outDir, `${base}__${name}.json`),
      JSON.stringify(
        {
          contractName: name,
          sourceName: file,
          abi: artifact.abi,
          bytecode: "0x" + artifact.evm.bytecode.object,
          deployedBytecode: "0x" + artifact.evm.deployedBytecode.object,
        },
        null,
        2
      )
    );
  }
}

console.log("\nCompiled successfully.");
