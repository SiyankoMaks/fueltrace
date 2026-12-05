// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {ParticipantRegistry} from "../src/ParticipantRegistry.sol";
import {FuelTraceRegistry} from "../src/FuelTraceRegistry.sol";

interface DeployVm {
    function startBroadcast() external;
    function stopBroadcast() external;
}

contract Deploy {
    DeployVm private constant vm = DeployVm(address(uint160(uint256(keccak256("hevm cheat code")))));

    error ChainIdMismatch(uint256 expected, uint256 actual);

    function run(uint256 expectedChainId) external returns (ParticipantRegistry participants, FuelTraceRegistry trace) {
        if (block.chainid != expectedChainId) revert ChainIdMismatch(expectedChainId, block.chainid);
        vm.startBroadcast();
        participants = new ParticipantRegistry();
        trace = new FuelTraceRegistry(participants);
        vm.stopBroadcast();
    }
}
