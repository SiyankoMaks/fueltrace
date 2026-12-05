// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IParticipantRegistry} from "./IParticipantRegistry.sol";

interface IFuelTraceRegistry {
    enum DeliveryState {
        None,
        Dispatched,
        Unloaded,
        Accepted
    }

    enum SaleState {
        NeverPublished,
        Available,
        Expired,
        Withdrawn
    }

    struct Batch {
        bytes32 id;
        bytes32 supplierId;
        bytes32 grade;
        bytes32 passportId;
        bytes32 sha256;
        address signer;
        uint256 registeredAt;
    }

    struct Route {
        bytes32 batchId;
        bytes32 carrierId;
        bytes32 truckId;
        bytes32 compartmentId;
        bytes32 hoseId;
        bytes32 stationId;
    }

    struct Delivery {
        bytes32 id;
        Route route;
        address signer;
        uint256 dispatchedAt;
        DeliveryState state;
        bytes32 unloadId;
    }

    struct Unload {
        bytes32 id;
        bytes32 deliveryId;
        address signer;
        uint256 occurredAt;
        uint256 recordedAt;
    }

    struct Acceptance {
        bytes32 deliveryId;
        bytes32 unloadId;
        bytes32 stationId;
        bytes32 tankId;
        address signer;
        uint256 acceptedAt;
    }

    struct Sale {
        bytes32 stationId;
        bytes32 tankId;
        bytes32 grade;
        bytes32[] deliveryIds;
        address signer;
        bool forSale;
        uint256 updatedAt;
        uint256 expiresAt;
    }

    error Unauthorized();
    error InvalidIdentifier();
    error InvalidPassportHash();
    error InvalidRegistry();
    error UnknownBatch();
    error BatchAlreadyRegistered();
    error DeliveryAlreadyRegistered();
    error InvalidRoute();
    error InvalidDeliveryState();
    error RouteMismatch();
    error UnloadAlreadyRecorded();
    error InvalidDeviceTime();
    error UnloadMismatch();
    error EmptySale();
    error InvalidSaleDelivery();
    error DuplicateSaleDelivery();
    error GradeMismatch();
    error SaleNotPublished();

    event BatchRegistered(
        bytes32 indexed batchId,
        bytes32 indexed supplierId,
        bytes32 grade,
        bytes32 passportId,
        bytes32 sha256,
        address signer,
        uint256 registeredAt
    );
    event DeliveryDispatched(
        bytes32 indexed deliveryId,
        bytes32 indexed batchId,
        bytes32 indexed stationId,
        bytes32 carrierId,
        bytes32 truckId,
        bytes32 compartmentId,
        bytes32 hoseId,
        address signer,
        uint256 dispatchedAt
    );
    event UnloadRecorded(
        bytes32 indexed deliveryId,
        bytes32 indexed unloadId,
        bytes32 indexed hoseId,
        address signer,
        uint256 occurredAt,
        uint256 recordedAt
    );
    event DeliveryAccepted(
        bytes32 indexed deliveryId,
        bytes32 indexed stationId,
        bytes32 indexed tankId,
        bytes32 unloadId,
        address signer,
        uint256 acceptedAt
    );
    event SaleUpdated(
        bytes32 indexed stationId,
        bytes32 indexed tankId,
        bytes32 indexed grade,
        bytes32[] deliveryIds,
        address signer,
        bool forSale,
        uint256 updatedAt,
        uint256 expiresAt
    );

    function participantRegistry() external view returns (IParticipantRegistry);
    function registerBatch(bytes32 batchId, bytes32 supplierId, bytes32 grade, bytes32 passportId, bytes32 passportHash)
        external;
    function dispatchDelivery(bytes32 deliveryId, Route calldata route) external;
    function recordUnload(bytes32 deliveryId, bytes32 unloadId, Route calldata route, uint256 occurredAt) external;
    function acceptDelivery(bytes32 deliveryId, bytes32 unloadId, bytes32 tankId) external;
    function publishSale(bytes32 stationId, bytes32 tankId, bytes32[] calldata deliveryIds) external;
    function withdrawSale(bytes32 stationId, bytes32 tankId) external;
    function getBatch(bytes32 batchId) external view returns (Batch memory);
    function getDelivery(bytes32 deliveryId) external view returns (Delivery memory);
    function getUnload(bytes32 unloadId) external view returns (Unload memory);
    function getAcceptance(bytes32 deliveryId) external view returns (Acceptance memory);
    function getSale(bytes32 stationId, bytes32 tankId) external view returns (Sale memory, SaleState);
}
