# SPDX-License-Identifier: MIT
#!/usr/bin/env python3
"""Verify deployed contract sources on an Etherscan-compatible explorer.

Usage:
    ETHERSCAN_API_KEY=... python3 script/verify_sources.py <chainId> [--dry-run]

Reads deployments/<chainId>.json, ABI-encodes each constructor's arguments with
`cast abi-encode`, and calls `forge verify-contract` for the four contracts.
Use --dry-run to print the commands without contacting the explorer.
Requires `forge` and `cast` on PATH.

The API key is passed to forge through the child process environment
(ETHERSCAN_API_KEY), never printed or placed in command-line arguments.
"""
import json
import os
import pathlib
import subprocess
import sys

REQUIRED_FIELDS = [
    "admin",
    "workRegistry",
    "licenseRegistry",
    "modelRegistry",
    "royaltyVault",
    "paymentToken",
]


def main(argv):
    positional = [a for a in argv[1:] if not a.startswith("--")]
    flags = {a for a in argv[1:] if a.startswith("--")}
    if len(positional) != 1:
        print(__doc__)
        return 1

    chain = int(positional[0])
    dep_path = pathlib.Path("deployments") / f"{chain}.json"
    if not dep_path.exists():
        print(f"missing deployment descriptor: {dep_path}", file=sys.stderr)
        return 1

    try:
        d = json.loads(dep_path.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        print(f"error: cannot read {dep_path}: {exc}", file=sys.stderr)
        return 1
    missing = [k for k in REQUIRED_FIELDS if k not in d]
    if missing:
        print(
            f"error: {dep_path} is missing required field(s): {', '.join(missing)}",
            file=sys.stderr,
        )
        return 1

    admin = d["admin"]
    work = d["workRegistry"]
    license_registry = d["licenseRegistry"]
    jobs = [
        ("WorkRegistry", work, "contracts/WorkRegistry.sol:WorkRegistry", ["address"], [admin]),
        (
            "LicenseRegistry",
            license_registry,
            "contracts/LicenseRegistry.sol:LicenseRegistry",
            ["address", "address"],
            [admin, work],
        ),
        (
            "ModelRegistry",
            d["modelRegistry"],
            "contracts/ModelRegistry.sol:ModelRegistry",
            ["address", "address"],
            [admin, license_registry],
        ),
        (
            "RoyaltyVault",
            d["royaltyVault"],
            "contracts/RoyaltyVault.sol:RoyaltyVault",
            ["address", "address"],
            [d["paymentToken"], license_registry],
        ),
    ]

    dry_run = "--dry-run" in flags
    api_key = os.environ.get("ETHERSCAN_API_KEY", "")
    if not dry_run and not api_key:
        print("error: set ETHERSCAN_API_KEY", file=sys.stderr)
        return 1

    child_env = os.environ.copy()
    if api_key:
        child_env["ETHERSCAN_API_KEY"] = api_key

    for name, address, source, types, values in jobs:
        signature = "constructor(" + ",".join(types) + ")"
        try:
            encoded = subprocess.check_output(
                ["cast", "abi-encode", signature, *values], text=True
            ).strip()
        except (OSError, subprocess.CalledProcessError) as exc:
            print(f"error: cast abi-encode failed for {name}: {exc}", file=sys.stderr)
            return 1
        cmd = [
            "forge",
            "verify-contract",
            address,
            source,
            "--chain",
            str(chain),
            "--constructor-args",
            encoded,
        ]
        # Never print the API key; forge reads ETHERSCAN_API_KEY from the child env.
        print(f"[{name}] {' '.join(cmd)}")
        if dry_run:
            continue
        try:
            rc = subprocess.run(cmd, env=child_env).returncode
        except OSError as exc:
            print(f"error: could not run forge: {exc}", file=sys.stderr)
            return 1
        if rc != 0:
            return rc
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
