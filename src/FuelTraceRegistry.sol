// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IFuelTraceRegistry} from "./IFuelTraceRegistry.sol";
import {IParticipantRegistry} from "./IParticipantRegistry.sol";
import {Identifiers} from "./Identifiers.sol";

contract FuelTraceRegistry is IFuelTraceRegistry {
    uint256 private constant SALE_LIFETIME = 2 hours;

    IParticipantRegistry public immutable participantRegistry;

    mapping(bytes32 => Batch) private batches;
    mapping(bytes32 => Delivery) private deliveries;
    mapping(bytes32 => Unload) private unloads;
    mapping(bytes32 => Acceptance) private acceptances;
    mapping(bytes32 => mapping(bytes32 => Sale)) private sales;

    constructor(IParticipantRegistry registry) {
        if (address(registry).code.length == 0) revert InvalidRegistry();
        participantRegistry = registry;
    }

    function registerBatch(bytes32 batchId, bytes32 supplierId, bytes32 grade, bytes32 passportId, bytes32 passportHash)
        external
    {
        _requireParticipant(supplierId, IParticipantRegistry.Role.Supplier);
        if (!Identifiers.isValid(batchId) || !Identifiers.isValid(grade) || !Identifiers.isValid(passportId)) {
            revert InvalidIdentifier();
        }
        if (passportHash == 0) revert InvalidPassportHash();
        if (batches[batchId].id != 0) revert BatchAlreadyRegistered();

        batches[batchId] = Batch(batchId, supplierId, grade, passportId, passportHash, msg.sender, block.timestamp);
        emit BatchRegistered(batchId, supplierId, grade, passportId, passportHash, msg.sender, block.timestamp);
    }

    function dispatchDelivery(bytes32 deliveryId, Route calldata route) external {
        Batch storage batch = batches[route.batchId];
        if (batch.id == 0) revert UnknownBatch();
        _requireParticipant(batch.supplierId, IParticipantRegistry.Role.Supplier);
        if (deliveries[deliveryId].state != DeliveryState.None) revert DeliveryAlreadyRegistered();
        if (
            !Identifiers.isValid(deliveryId) || !Identifiers.isValid(route.truckId)
                || !Identifiers.isValid(route.compartmentId)
        ) {
            revert InvalidIdentifier();
        }
        IParticipantRegistry.Participant memory station = participantRegistry.getParticipant(route.stationId);
        if (
            _activeHoseSigner(route.hoseId, route.carrierId) == address(0) || !station.active
                || station.role != IParticipantRegistry.Role.Station
        ) {
            revert InvalidRoute();
        }

        deliveries[deliveryId] = Delivery(deliveryId, route, msg.sender, block.timestamp, DeliveryState.Dispatched, 0);
        emit DeliveryDispatched(
            deliveryId,
            route.batchId,
            route.stationId,
            route.carrierId,
            route.truckId,
            route.compartmentId,
            route.hoseId,
            msg.sender,
            block.timestamp
        );
    }

    function recordUnload(bytes32 deliveryId, bytes32 unloadId, Route calldata route, uint256 occurredAt) external {
        Delivery storage delivery = deliveries[deliveryId];
        if (delivery.state != DeliveryState.Dispatched) revert InvalidDeliveryState();
        if (_activeHoseSigner(delivery.route.hoseId, delivery.route.carrierId) != msg.sender) revert Unauthorized();
        if (keccak256(abi.encode(route)) != keccak256(abi.encode(delivery.route))) revert RouteMismatch();
        if (!Identifiers.isValid(unloadId)) revert InvalidIdentifier();
        if (unloads[unloadId].id != 0) revert UnloadAlreadyRecorded();
        if (occurredAt == 0) revert InvalidDeviceTime();

        unloads[unloadId] = Unload(unloadId, deliveryId, msg.sender, occurredAt, block.timestamp);
        delivery.unloadId = unloadId;
        delivery.state = DeliveryState.Unloaded;
        emit UnloadRecorded(deliveryId, unloadId, route.hoseId, msg.sender, occurredAt, block.timestamp);
    }

    function acceptDelivery(bytes32 deliveryId, bytes32 unloadId, bytes32 tankId) external {
        Delivery storage delivery = deliveries[deliveryId];
        if (delivery.state != DeliveryState.Unloaded) revert InvalidDeliveryState();
        bytes32 stationId = delivery.route.stationId;
        _requireParticipant(stationId, IParticipantRegistry.Role.Station);
        if (delivery.unloadId != unloadId) revert UnloadMismatch();
        if (!Identifiers.isValid(tankId)) revert InvalidIdentifier();

        acceptances[deliveryId] = Acceptance(deliveryId, unloadId, stationId, tankId, msg.sender, block.timestamp);
        delivery.state = DeliveryState.Accepted;
        emit DeliveryAccepted(deliveryId, stationId, tankId, unloadId, msg.sender, block.timestamp);
    }

    function publishSale(bytes32 stationId, bytes32 tankId, bytes32[] calldata deliveryIds) external {
        _requireParticipant(stationId, IParticipantRegistry.Role.Station);
        if (!Identifiers.isValid(tankId)) revert InvalidIdentifier();
        if (deliveryIds.length == 0) revert EmptySale();

        bytes32 grade = _validateSaleDeliveries(stationId, tankId, deliveryIds);
        sales[stationId][tankId] = Sale(
            stationId, tankId, grade, deliveryIds, msg.sender, true, block.timestamp, block.timestamp + SALE_LIFETIME
        );
        _emitSaleUpdated(sales[stationId][tankId]);
    }

    function withdrawSale(bytes32 stationId, bytes32 tankId) external {
        _requireParticipant(stationId, IParticipantRegistry.Role.Station);
        Sale storage sale = sales[stationId][tankId];
        if (!sale.forSale) revert SaleNotPublished();

        sale.signer = msg.sender;
        sale.forSale = false;
        sale.updatedAt = block.timestamp;
        sale.expiresAt = 0;
        _emitSaleUpdated(sale);
    }

    function getBatch(bytes32 batchId) external view returns (Batch memory) {
        return batches[batchId];
    }

    function getDelivery(bytes32 deliveryId) external view returns (Delivery memory) {
        return deliveries[deliveryId];
    }

    function getUnload(bytes32 unloadId) external view returns (Unload memory) {
        return unloads[unloadId];
    }

    function getAcceptance(bytes32 deliveryId) external view returns (Acceptance memory) {
        return acceptances[deliveryId];
    }

    function getSale(bytes32 stationId, bytes32 tankId) external view returns (Sale memory sale, SaleState state) {
        sale = sales[stationId][tankId];
        if (sale.stationId == 0) return (sale, SaleState.NeverPublished);
        if (!sale.forSale) return (sale, SaleState.Withdrawn);
        // Sale availability uses the local chain's time.
        // forge-lint: disable-next-line(block-timestamp)
        state = block.timestamp < sale.expiresAt ? SaleState.Available : SaleState.Expired;
    }

    function _requireParticipant(bytes32 participantId, IParticipantRegistry.Role role) private view {
        IParticipantRegistry.Participant memory participant = participantRegistry.getParticipant(participantId);
        if (!participant.active || participant.role != role || participant.signer != msg.sender) revert Unauthorized();
    }

    function _activeHoseSigner(bytes32 hoseId, bytes32 carrierId) private view returns (address) {
        IParticipantRegistry.Hose memory hose = participantRegistry.getHose(hoseId);
        if (!hose.active || hose.carrierId != carrierId) return address(0);
        IParticipantRegistry.Participant memory carrier = participantRegistry.getParticipant(carrierId);
        if (!carrier.active || carrier.role != IParticipantRegistry.Role.Carrier) return address(0);
        return hose.signer;
    }

    // Every delivery must pass validation before the sale can be replaced.
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _validateSaleDeliveries(bytes32 stationId, bytes32 tankId, bytes32[] calldata deliveryIds)
        private
        view
        returns (bytes32 grade)
    {
        for (uint256 i; i < deliveryIds.length; ++i) {
            bytes32 deliveryId = deliveryIds[i];
            Acceptance storage accepted = acceptances[deliveryId];
            if (accepted.stationId != stationId || accepted.tankId != tankId) revert InvalidSaleDelivery();
            for (uint256 j; j < i; ++j) {
                if (deliveryIds[j] == deliveryId) revert DuplicateSaleDelivery();
            }
            bytes32 deliveryGrade = batches[deliveries[deliveryId].route.batchId].grade;
            if (i == 0) grade = deliveryGrade;
            else if (grade != deliveryGrade) revert GradeMismatch();
        }
    }

    function _emitSaleUpdated(Sale storage sale) private {
        emit SaleUpdated(
            sale.stationId,
            sale.tankId,
            sale.grade,
            sale.deliveryIds,
            sale.signer,
            sale.forSale,
            sale.updatedAt,
            sale.expiresAt
        );
    }
}
