// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IFuelTraceRegistry} from "./IFuelTraceRegistry.sol";
import {IParticipantRegistry} from "./IParticipantRegistry.sol";

contract FuelTraceRegistry is IFuelTraceRegistry {
    IParticipantRegistry public immutable participantRegistry;

    constructor(IParticipantRegistry registry) {
        participantRegistry = registry;
    }

    // Test-first scaffold. Mutations have no implementation yet.
    function registerBatch(bytes32, bytes32, bytes32, bytes32, bytes32) external pure {}
    function dispatchDelivery(bytes32, Route calldata) external pure {}
    function recordUnload(bytes32, bytes32, Route calldata, uint256) external pure {}
    function acceptDelivery(bytes32, bytes32, bytes32) external pure {}
    function publishSale(bytes32, bytes32, bytes32[] calldata) external pure {}
    function withdrawSale(bytes32, bytes32) external pure {}

    function getBatch(bytes32) external pure returns (Batch memory batch) {
        return batch;
    }

    function getDelivery(bytes32) external pure returns (Delivery memory delivery) {
        return delivery;
    }

    function getUnload(bytes32) external pure returns (Unload memory unload) {
        return unload;
    }

    function getAcceptance(bytes32) external pure returns (Acceptance memory acceptance) {
        return acceptance;
    }

    function getSale(bytes32, bytes32) external pure returns (Sale memory sale, SaleState state) {
        return (sale, state);
    }
}
