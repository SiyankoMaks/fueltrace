// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IParticipantRegistry} from "./IParticipantRegistry.sol";

contract ParticipantRegistry is IParticipantRegistry {
    address public immutable admin = msg.sender;

    // Test-first scaffold. Mutations have no implementation yet.
    function setParticipant(bytes32, Role, address) external pure {}
    function revokeParticipant(bytes32) external pure {}
    function setHose(bytes32, bytes32, address) external pure {}
    function revokeHose(bytes32) external pure {}

    function getParticipant(bytes32) external pure returns (Participant memory participant) {
        return participant;
    }

    function getHose(bytes32) external pure returns (Hose memory hose) {
        return hose;
    }
}
