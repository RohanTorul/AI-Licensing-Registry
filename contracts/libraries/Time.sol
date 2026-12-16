// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @dev Single audited place for the `block.timestamp` -> `uint64` conversion.
library Time {
    function nowTs() internal view returns (uint64) {
        // casting to 'uint64' is safe because Unix timestamps (~1.7e9 in 2024) stay
        // many orders of magnitude below uint64::max (1.8e19).
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint64(block.timestamp);
    }
}
