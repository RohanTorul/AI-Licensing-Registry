//! Off-chain encoding conventions shared by the contracts, the CLI and any client.
//!
//! The chain stores commitments, not prose. Every value a grant, offer or manifest
//! refers to is a hash produced by the functions in this crate:
//!
//! | On-chain value  | How it is computed                                                         |
//! |-----------------|----------------------------------------------------------------------------|
//! | `deedHash`      | `keccak256(utf8("ailr:v1:deed:") || utf8(deed text))`                       |
//! | `scopeHash`     | `keccak256(utf8("ailr:v1:scope:") || utf8(canonical_json(scope)))`          |
//! | `manifestHash`  | `keccak256(utf8("ailr:v1:manifest:") || utf8(canonical_json(manifest)))`    |
//! | `reportHash`    | `keccak256(utf8("ailr:v1:report:") || utf8(canonical_json(report)))`        |
//! | Merkle leaf     | `keccak256(keccak256(abi.encode(uint256 workId)))`                          |
//!
//! Each hash is domain-separated with a versioned prefix (`ailr:v1:<type>:`), so a
//! digest produced for one role cannot be reinterpreted as another. Canonical JSON
//! sorts object keys, removes whitespace, and rejects non-integer numbers (use
//! integers or strings such as `"0.0004"` for decimals). Merkle trees sort work ids
//! ascending and reject duplicates.

use alloy_primitives::{keccak256, B256, U256};
use serde::Serialize;
use serde_json::Value;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum Error {
    #[error("workIds must not be empty")]
    EmptyTree,
    #[error("duplicate work id {0}")]
    DuplicateWorkId(U256),
    #[error("non-integer JSON number; use integers or strings for decimals (e.g. \"0.0004\")")]
    NonIntegerNumber,
    #[error("json error: {0}")]
    Json(#[from] serde_json::Error),
}

pub type Result<T> = std::result::Result<T, Error>;

/// Domain-separation prefixes for the four digest types. This prevents a payload
/// hashed for one role (e.g. a deed) from being reinterpreted as another (e.g. a manifest).
const DOMAIN_DEED: &str = "ailr:v1:deed:";
const DOMAIN_SCOPE: &str = "ailr:v1:scope:";
const DOMAIN_MANIFEST: &str = "ailr:v1:manifest:";
const DOMAIN_REPORT: &str = "ailr:v1:report:";

fn hash_prefixed(domain: &str, payload: &str) -> B256 {
    let mut buf = Vec::with_capacity(domain.len() + payload.len());
    buf.extend_from_slice(domain.as_bytes());
    buf.extend_from_slice(payload.as_bytes());
    keccak256(buf)
}

fn validate_integers(value: &Value) -> Result<()> {
    match value {
        Value::Number(n) => {
            if !(n.is_i64() || n.is_u64()) {
                return Err(Error::NonIntegerNumber);
            }
        }
        Value::Array(items) => {
            for item in items {
                validate_integers(item)?;
            }
        }
        Value::Object(map) => {
            for item in map.values() {
                validate_integers(item)?;
            }
        }
        _ => {}
    }
    Ok(())
}

/// Deterministic JSON: object keys sorted, no whitespace.
///
/// Private on purpose: callers must go through [`canonical_json`] (or one of the
/// typed hash helpers), which reject non-integer numbers before reaching this.
fn canonical_value(value: &Value) -> String {
    match value {
        Value::Null => "null".to_string(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => n.to_string(),
        Value::String(s) => serde_json::to_string(s).expect("string serialization cannot fail"),
        Value::Array(items) => {
            let parts: Vec<String> = items.iter().map(canonical_value).collect();
            format!("[{}]", parts.join(","))
        }
        Value::Object(map) => {
            let mut keys: Vec<&String> = map.keys().collect();
            keys.sort();
            let parts: Vec<String> = keys
                .into_iter()
                .map(|k| {
                    format!(
                        "{}:{}",
                        serde_json::to_string(k).expect("key serialization cannot fail"),
                        canonical_value(&map[k])
                    )
                })
                .collect();
            format!("{{{}}}", parts.join(","))
        }
    }
}

/// Canonical JSON of any serializable value. Non-integer JSON numbers (floats)
/// are rejected so every language encodes the same payload identically.
pub fn canonical_json<T: Serialize>(value: &T) -> Result<String> {
    let v = serde_json::to_value(value)?;
    validate_integers(&v)?;
    Ok(canonical_value(&v))
}

/// `keccak256` of the UTF-8 bytes of `text`.
pub fn hash_utf8(text: &str) -> B256 {
    keccak256(text.as_bytes())
}

/// Domain-separated `keccak256` of the exact license text bytes stored off-chain.
pub fn deed_hash(deed_text: &str) -> B256 {
    hash_prefixed(DOMAIN_DEED, deed_text)
}

/// Domain-separated `keccak256` of the canonical JSON of the machine-readable scope object.
pub fn scope_hash<T: Serialize>(scope: &T) -> Result<B256> {
    Ok(hash_prefixed(DOMAIN_SCOPE, &canonical_json(scope)?))
}

/// Domain-separated `keccak256` of the canonical JSON of a model manifest object.
pub fn manifest_hash<T: Serialize>(manifest: &T) -> Result<B256> {
    Ok(hash_prefixed(DOMAIN_MANIFEST, &canonical_json(manifest)?))
}

/// Domain-separated `keccak256` of the canonical JSON of a usage report object.
pub fn report_hash<T: Serialize>(report: &T) -> Result<B256> {
    Ok(hash_prefixed(DOMAIN_REPORT, &canonical_json(report)?))
}

/// Merkle leaf for a work id. Must match `LicenseRegistry.leafFor`.
pub fn work_leaf(work_id: U256) -> B256 {
    let encoded = work_id.to_be_bytes::<32>();
    let inner = keccak256(encoded);
    keccak256(inner)
}

/// Commutative pair hash used by OpenZeppelin's `MerkleProof` (sorted pair).
pub fn hash_pair(a: B256, b: B256) -> B256 {
    let mut buf = [0u8; 64];
    if a < b {
        buf[..32].copy_from_slice(a.as_slice());
        buf[32..].copy_from_slice(b.as_slice());
    } else {
        buf[..32].copy_from_slice(b.as_slice());
        buf[32..].copy_from_slice(a.as_slice());
    }
    keccak256(buf)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MerkleLeaf {
    pub work_id: U256,
    pub leaf: B256,
    pub proof: Vec<B256>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MerkleTree {
    pub root: B256,
    pub leaves: Vec<MerkleLeaf>,
}

/// Build a Merkle tree over work ids.
///
/// Pairs are hashed commutatively and sorted; an odd node is promoted unchanged
/// to the next level. Proofs verify with `LicenseRegistry.isWorkCovered` /
/// OpenZeppelin `MerkleProof`.
pub fn build_merkle_tree(work_ids: &[U256]) -> Result<MerkleTree> {
    if work_ids.is_empty() {
        return Err(Error::EmptyTree);
    }
    // Canonical ordering: ascending work id, duplicates rejected.
    let mut ids = work_ids.to_vec();
    ids.sort();
    for pair in ids.windows(2) {
        if pair[0] == pair[1] {
            return Err(Error::DuplicateWorkId(pair[0]));
        }
    }

    let mut proofs: Vec<Vec<B256>> = vec![Vec::new(); ids.len()];
    let mut layer: Vec<(B256, Vec<usize>)> = ids
        .iter()
        .enumerate()
        .map(|(i, id)| (work_leaf(*id), vec![i]))
        .collect();

    while layer.len() > 1 {
        let mut next: Vec<(B256, Vec<usize>)> = Vec::with_capacity(layer.len().div_ceil(2));
        let mut i = 0;
        while i < layer.len() {
            if i + 1 == layer.len() {
                // odd node is promoted unchanged; no hash at this level
                next.push(layer[i].clone());
                i += 1;
                continue;
            }
            let (a_leaf, a_origins) = &layer[i];
            let (b_leaf, b_origins) = &layer[i + 1];
            for o in a_origins {
                proofs[*o].push(*b_leaf);
            }
            for o in b_origins {
                proofs[*o].push(*a_leaf);
            }
            let mut origins = a_origins.clone();
            origins.extend(b_origins.iter().copied());
            next.push((hash_pair(*a_leaf, *b_leaf), origins));
            i += 2;
        }
        layer = next;
    }

    let root = layer[0].0;
    let leaves = ids
        .iter()
        .enumerate()
        .map(|(i, id)| MerkleLeaf {
            work_id: *id,
            leaf: work_leaf(*id),
            proof: proofs[i].clone(),
        })
        .collect();

    Ok(MerkleTree { root, leaves })
}

/// Recompute the root from a leaf and proof (sorted commutative pairs).
pub fn proof_root(leaf: B256, proof: &[B256]) -> B256 {
    proof
        .iter()
        .fold(leaf, |acc, sibling| hash_pair(acc, *sibling))
}

/// Check a Merkle proof against an expected root.
pub fn verify_proof(leaf: B256, proof: &[B256], expected_root: B256) -> bool {
    proof_root(leaf, proof) == expected_root
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::str::FromStr;

    fn b(hex: &str) -> B256 {
        B256::from_str(hex).unwrap()
    }

    // Golden vectors captured from the original JavaScript implementation.
    // They pin byte-for-byte parity between languages.
    const G_DEED: &str = "0xd7a2957f4e5f48b486bbf24dd39f4a77f2af1b563d95d8ed253db03c9f5193b0";
    const G_DEED_SIMPLE: &str =
        "0x79fb0f7d3d7c81adcbeacd78c1ee967dadc138740e5b7d449f32d9e56b150446";
    const G_SCOPE: &str = "0x17332fdc9a82ce9e89baf36bca7476f18b1c30f4a6406e1439ca8c229316e942";
    const G_SCOPE_SIMPLE: &str =
        "0xab86bd5c35d117a775b37c6ee09228beb1857bb39fad9a2e300280c9228b2601";
    const G_MANIFEST: &str = "0xbc02930c1525b6bb60d58eda5985f2017d90c381a96fde663c71af55e8185e46";
    const G_REPORT: &str = "0x21ef72778c8b0ff409ab8b5c34800981d2dc7750e4517962d5bc1979ff37413d";
    const G_LEAF_1: &str = "0xb5d9d894133a730aa651ef62d26b0ffa846233c74177a591a4a896adfda97d22";
    const G_LEAF_2: &str = "0x1ab0c6948a275349ae45a06aad66a8bd65ac18074615d53676c09b67809099e0";
    const G_LEAF_3: &str = "0x2584db4a68aa8b172f70bc04e2e74541617c003374de6eb4b295e823e5beab01";
    const G_LEAF_7: &str = "0x607bca8f7c1c56da874da29cd62c3769b9880d38a258a91fc6dd1cfb6b4d1a8e";
    const G_LEAF_9: &str = "0xaef723aaf2a9471d0444688035cd22ee9e9408f4d3390ce0a2a80b76aeab390a";
    const G_ROOT_79: &str = "0x9209c2c892c554573d0ff56f4be8f580f11daa6810845189f2d902267ba79693";
    const G_ROOT_123: &str = "0x7bcaa162d2c015da3f7ae4897086d4012ed03a185c8ee8847ff74e236cf58412";
    const G_PROOF_3: &str = "0xe685571b7e25a4a0391fb8daa09dc8d3fbb3382504525f89a2334fbbf8f8e92c";
    const G_ROOT_5: &str = "0x74de2c8261d946092ac7df7fcad6c78ff70edc387759ba6101ace28be0bc4889";

    #[test]
    fn deed_hashes_match_golden() {
        assert_eq!(
            deed_hash(
                "VOICE REPLICATION LICENSE DEED v1 — full legal text is stored off-chain; only its hash is on-chain."
            ),
            b(G_DEED)
        );
        assert_eq!(deed_hash("deed-1"), b(G_DEED_SIMPLE));
    }

    #[test]
    fn scope_hashes_match_golden() {
        let scope = json!({
            "uses": ["voice_replication", "audio_generation"],
            "models": { "class": ["tts", "character_ai"] },
            "territory": ["US", "EU"],
            "sublicensing": false,
            "attributionRequired": true,
            "meteringUnit": "character",
            "ratePerUnit": { "currency": "USDC", "amount": "0.0004" },
            "auditRights": { "noticeDays": 5, "frequencyPerYear": 1 }
        });
        assert_eq!(scope_hash(&scope).unwrap(), b(G_SCOPE));
    }

    #[test]
    fn canonical_json_sorts_keys_and_hashes_identically() {
        let a = json!({ "b": 2, "a": 1 });
        let c = json!({ "a": 1, "b": 2 });
        assert_eq!(canonical_json(&a).unwrap(), r#"{"a":1,"b":2}"#);
        assert_eq!(scope_hash(&a).unwrap(), scope_hash(&c).unwrap());
        assert_eq!(scope_hash(&a).unwrap(), b(G_SCOPE_SIMPLE));
    }

    #[test]
    fn manifest_hash_matches_golden() {
        let manifest = json!({
            "modelId": "acme-voice-3",
            "version": "1.0.0",
            "operator": "0x0000000000000000000000000000000000000001",
            "dataset": { "summaryHash": format!("0x{}", "11".repeat(32)) },
            "licenses": [{
                "chainId": 31337,
                "contract": "0x0000000000000000000000000000000000000002",
                "tokenId": "1"
            }],
            "metering": {
                "unit": "character",
                "reporter": "0x0000000000000000000000000000000000000001"
            }
        });
        assert_eq!(manifest_hash(&manifest).unwrap(), b(G_MANIFEST));
    }

    #[test]
    fn report_hash_matches_golden() {
        let report = json!({
            "licenseTokenId": "1",
            "periodStart": 100,
            "periodEnd": 200,
            "units": 2_000_000,
            "amount": "800"
        });
        assert_eq!(report_hash(&report).unwrap(), b(G_REPORT));
    }

    #[test]
    fn work_leaves_match_golden() {
        assert_eq!(work_leaf(U256::from(1)), b(G_LEAF_1));
        assert_eq!(work_leaf(U256::from(2)), b(G_LEAF_2));
        assert_eq!(work_leaf(U256::from(3)), b(G_LEAF_3));
        assert_eq!(work_leaf(U256::from(7)), b(G_LEAF_7));
        assert_eq!(work_leaf(U256::from(9)), b(G_LEAF_9));
    }

    #[test]
    fn tree_7_9_matches_golden() {
        let ids = [U256::from(7), U256::from(9)];
        let tree = build_merkle_tree(&ids).unwrap();
        assert_eq!(tree.root, b(G_ROOT_79));
        assert_eq!(tree.leaves[0].leaf, b(G_LEAF_7));
        assert_eq!(tree.leaves[0].proof, vec![b(G_LEAF_9)]);
        assert_eq!(tree.leaves[1].proof, vec![b(G_LEAF_7)]);
        for leaf in &tree.leaves {
            assert!(verify_proof(leaf.leaf, &leaf.proof, tree.root));
        }
    }

    #[test]
    fn tree_1_2_3_promotes_odd_node() {
        let ids = [U256::from(1), U256::from(2), U256::from(3)];
        let tree = build_merkle_tree(&ids).unwrap();
        assert_eq!(tree.root, b(G_ROOT_123));

        assert_eq!(tree.leaves[2].proof, vec![b(G_PROOF_3)]);
        assert_eq!(tree.leaves[0].proof, vec![b(G_LEAF_2), b(G_LEAF_3)]);
        assert_eq!(tree.leaves[1].proof, vec![b(G_LEAF_1), b(G_LEAF_3)]);
        for leaf in &tree.leaves {
            assert!(verify_proof(leaf.leaf, &leaf.proof, tree.root));
        }
    }

    #[test]
    fn tree_5_matches_golden() {
        let ids: Vec<U256> = [10u64, 20, 30, 40, 50]
            .iter()
            .map(|v| U256::from(*v))
            .collect();
        let tree = build_merkle_tree(&ids).unwrap();
        assert_eq!(tree.root, b(G_ROOT_5));
        assert_eq!(tree.leaves[0].proof.len(), 3);
        assert_eq!(tree.leaves[4].proof.len(), 1);
        for leaf in &tree.leaves {
            assert!(verify_proof(leaf.leaf, &leaf.proof, tree.root));
        }
    }

    #[test]
    fn single_leaf_tree_has_root_equal_to_leaf() {
        let tree = build_merkle_tree(&[U256::from(7)]).unwrap();
        assert_eq!(tree.root, b(G_LEAF_7));
        assert!(tree.leaves[0].proof.is_empty());
        assert!(verify_proof(tree.leaves[0].leaf, &[], b(G_LEAF_7)));
    }

    #[test]
    fn empty_tree_is_rejected() {
        assert!(matches!(build_merkle_tree(&[]), Err(Error::EmptyTree)));
    }

    #[test]
    fn duplicate_work_ids_are_rejected() {
        let ids = [U256::from(7), U256::from(7)];
        assert!(matches!(
            build_merkle_tree(&ids),
            Err(Error::DuplicateWorkId(_))
        ));
    }

    #[test]
    fn tree_is_order_independent_and_leaves_are_sorted() {
        let a = build_merkle_tree(&[U256::from(9), U256::from(7)]).unwrap();
        let b_tree = build_merkle_tree(&[U256::from(7), U256::from(9)]).unwrap();
        assert_eq!(a.root, b_tree.root);
        assert_eq!(a.root, b(G_ROOT_79));
        assert_eq!(a.leaves[0].work_id, U256::from(7));
        assert_eq!(a.leaves[1].work_id, U256::from(9));
        assert!(verify_proof(a.leaves[0].leaf, &a.leaves[0].proof, a.root));
    }

    #[test]
    fn verifying_with_wrong_root_or_tampered_proof_fails() {
        let tree = build_merkle_tree(&[U256::from(7), U256::from(9)]).unwrap();
        let leaf = &tree.leaves[0];
        assert!(verify_proof(leaf.leaf, &leaf.proof, tree.root));
        assert!(!verify_proof(leaf.leaf, &leaf.proof, b(G_ROOT_123)));
        let tampered = vec![b(G_LEAF_7)];
        assert!(!verify_proof(leaf.leaf, &tampered, tree.root));
    }

    #[test]
    fn float_numbers_are_rejected() {
        assert!(matches!(
            canonical_json(&json!({ "rate": 0.0004 })),
            Err(Error::NonIntegerNumber)
        ));
        assert!(matches!(
            scope_hash(&json!({ "rate": 0.0004 })),
            Err(Error::NonIntegerNumber)
        ));
        assert!(matches!(
            scope_hash(&json!({ "nested": [1, 2.5] })),
            Err(Error::NonIntegerNumber)
        ));
        // strings and integers are fine
        assert!(scope_hash(&json!({ "rate": "0.0004", "count": 3 })).is_ok());
    }

    #[test]
    fn hash_domains_are_separated() {
        // Use byte-identical payloads: the canonical JSON of the string "same-payload"
        // is `"same-payload"` (with quotes), so pass that exact text to deed_hash too.
        let canonical_payload = "\"same-payload\"";
        let deed = deed_hash(canonical_payload);
        let as_scope = scope_hash(&json!("same-payload")).unwrap();
        let as_manifest = manifest_hash(&json!("same-payload")).unwrap();
        let as_report = report_hash(&json!("same-payload")).unwrap();

        // Without domain prefixes these digests would all equal raw keccak256 of the payload.
        assert_ne!(deed, hash_utf8(canonical_payload));
        assert_ne!(as_scope, hash_utf8(canonical_payload));
        assert_ne!(as_manifest, hash_utf8(canonical_payload));
        assert_ne!(as_report, hash_utf8(canonical_payload));
        assert_ne!(deed, as_scope);
        assert_ne!(as_scope, as_manifest);
        assert_ne!(as_manifest, as_report);
    }
}
