// Off-chain encoding conventions shared by the contracts, scripts and any client.
// Everything a grant or manifest refers to on-chain is a hash produced here.
const { ethers } = require("ethers");

/** Deterministic JSON: object keys sorted, no whitespace. */
function canonicalJson(value) {
  if (value === null || typeof value !== "object") return JSON.stringify(value);
  if (Array.isArray(value)) return "[" + value.map(canonicalJson).join(",") + "]";
  const keys = Object.keys(value)
    .filter((k) => value[k] !== undefined)
    .sort();
  return (
    "{" +
    keys.map((k) => JSON.stringify(k) + ":" + canonicalJson(value[k])).join(",") +
    "}"
  );
}

const hashUtf8 = (text) => ethers.keccak256(ethers.toUtf8Bytes(text));

/** keccak256 of the exact license text bytes stored off-chain. */
const deedHash = (deedText) => hashUtf8(deedText);

/** keccak256 of the canonical JSON of the machine-readable scope object. */
const scopeHash = (scopeObject) => hashUtf8(canonicalJson(scopeObject));

/** keccak256 of the canonical JSON of a model manifest object. */
const manifestHash = (manifestObject) => hashUtf8(canonicalJson(manifestObject));

/** keccak256 of a usage report object (canonical JSON). */
const reportHash = (reportObject) => hashUtf8(canonicalJson(reportObject));

/** Merkle leaf for a work id. Must match `LicenseRegistry.leafFor`. */
const workLeaf = (workId) =>
  ethers.keccak256(
    ethers.keccak256(ethers.AbiCoder.defaultAbiCoder().encode(["uint256"], [workId]))
  );

/** Commutative pair hash used by OpenZeppelin's MerkleProof. */
function hashPair(a, b) {
  const [x, y] = BigInt(a) < BigInt(b) ? [a, b] : [b, a];
  return ethers.keccak256(ethers.concat([x, y]));
}

/**
 * Build a Merkle tree over work ids.
 * @returns {{ root: string, leaves: { workId: string, leaf: string, proof: string[] }[] }}
 */
function buildMerkleTree(workIds) {
  if (!workIds || workIds.length === 0) throw new Error("workIds must not be empty");

  const ids = workIds.map((id) => BigInt(id));
  const leaves = ids.map((id) => workLeaf(id));
  const proofs = ids.map(() => []);
  // layer entries carry their origin leaf indexes so proofs can be assembled
  let layer = leaves.map((leaf, i) => ({ leaf, origins: [i] }));

  while (layer.length > 1) {
    const next = [];
    for (let i = 0; i < layer.length; i += 2) {
      if (i + 1 === layer.length) {
        // odd node is promoted unchanged; no hash at this level
        next.push(layer[i]);
        continue;
      }
      const a = layer[i];
      const b = layer[i + 1];
      for (const o of a.origins) proofs[o].push(b.leaf);
      for (const o of b.origins) proofs[o].push(a.leaf);
      next.push({ leaf: hashPair(a.leaf, b.leaf), origins: [...a.origins, ...b.origins] });
    }
    layer = next;
  }

  return {
    root: layer[0].leaf,
    leaves: ids.map((workId, i) => ({
      workId: workId.toString(),
      leaf: leaves[i],
      proof: proofs[i],
    })),
  };
}

module.exports = {
  canonicalJson,
  hashUtf8,
  deedHash,
  scopeHash,
  manifestHash,
  reportHash,
  workLeaf,
  hashPair,
  buildMerkleTree,
};
