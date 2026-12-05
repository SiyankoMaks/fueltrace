// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

library Identifiers {
    function isValid(bytes32 value) internal pure returns (bool) {
        if (value[0] == 0 || value[31] != 0) return false;

        bool padding = false;
        for (uint256 i; i < 31; ++i) {
            bytes1 character = value[i];
            if (character == 0) {
                padding = true;
                continue;
            }
            bool alphanumeric = (character >= "A" && character <= "Z") || (character >= "0" && character <= "9");
            if (padding || (!alphanumeric && (i == 0 || character != "-"))) return false;
        }
        return true;
    }
}
