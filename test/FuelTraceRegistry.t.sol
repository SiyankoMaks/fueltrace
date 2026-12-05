// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IParticipantRegistry as Participants} from "../src/IParticipantRegistry.sol";
import {IFuelTraceRegistry as Trace} from "../src/IFuelTraceRegistry.sol";
import {ParticipantRegistry} from "../src/ParticipantRegistry.sol";
import {FuelTraceRegistry} from "../src/FuelTraceRegistry.sol";
import {RegistryTest} from "./TestVm.sol";

abstract contract FuelTraceFixture is RegistryTest {
    address internal constant SUPPLIER = address(0x101);
    address internal constant OTHER_SUPPLIER = address(0x102);
    address internal constant CARRIER = address(0x103);
    address internal constant HOSE_ONE = address(0x104);
    address internal constant HOSE_TWO = address(0x105);
    address internal constant STATION = address(0x106);
    address internal constant OTHER_STATION = address(0x107);
    address internal constant REPLACEMENT = address(0x108);

    bytes32 internal constant SUPPLIER_ID = "SUPPLIER-01";
    bytes32 internal constant CARRIER_ID = "CARRIER-01";
    bytes32 internal constant STATION_ID = "STATION-01";
    bytes32 internal constant OTHER_STATION_ID = "STATION-02";
    bytes32 internal constant TANK = "TANK-01";
    bytes32 internal constant OTHER_TANK = "TANK-02";
    bytes32 internal constant GRADE = "AI-95";
    bytes32 internal constant BATCH_ONE = "BATCH-95-001";
    bytes32 internal constant BATCH_TWO = "BATCH-95-002";
    bytes32 internal constant PASSPORT_ONE = "PASSPORT-001";
    bytes32 internal constant PASSPORT_TWO = "PASSPORT-002";
    bytes32 internal constant HASH_ONE = 0xdd1a7f363481acef02c19729cf06ffdc915edafda1a58fb7b2b34faad955a4b9;
    bytes32 internal constant HASH_TWO = 0xff74e2517d8245b1b3309f7657dd9b416dd4e8619b56f2495ea2ed6b5c70bacf;
    bytes32 internal constant DELIVERY_ONE = "DELIVERY-001";
    bytes32 internal constant DELIVERY_TWO = "DELIVERY-002";
    bytes32 internal constant UNLOAD_ONE = "UNLOAD-001";
    bytes32 internal constant UNLOAD_TWO = "UNLOAD-002";
    uint256 internal constant START = 1_796_460_000;

    Participants internal participants;
    Trace internal trace;

    function setUp() public {
        vm.warp(START);
        participants = new ParticipantRegistry();
        trace = new FuelTraceRegistry(participants);
        participants.setParticipant(SUPPLIER_ID, Participants.Role.Supplier, SUPPLIER);
        participants.setParticipant("SUPPLIER-02", Participants.Role.Supplier, OTHER_SUPPLIER);
        participants.setParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER);
        participants.setParticipant(STATION_ID, Participants.Role.Station, STATION);
        participants.setParticipant(OTHER_STATION_ID, Participants.Role.Station, OTHER_STATION);
        participants.setHose("HOSE-01", CARRIER_ID, HOSE_ONE);
        participants.setHose("HOSE-02", CARRIER_ID, HOSE_TWO);
    }

    function routeOne() internal pure returns (Trace.Route memory) {
        return Trace.Route(BATCH_ONE, CARRIER_ID, "TRUCK-01", "TRUCK-01-C1", "HOSE-01", STATION_ID);
    }

    function routeTwo() internal pure returns (Trace.Route memory) {
        return Trace.Route(BATCH_TWO, CARRIER_ID, "TRUCK-01", "TRUCK-01-C2", "HOSE-02", STATION_ID);
    }

    function dispatchFirst() internal {
        vm.prank(SUPPLIER);
        trace.registerBatch(BATCH_ONE, SUPPLIER_ID, GRADE, PASSPORT_ONE, HASH_ONE);
        vm.prank(SUPPLIER);
        trace.dispatchDelivery(DELIVERY_ONE, routeOne());
    }

    function dispatchSecond(bytes32 grade) internal {
        vm.prank(SUPPLIER);
        trace.registerBatch(BATCH_TWO, SUPPLIER_ID, grade, PASSPORT_TWO, HASH_TWO);
        vm.prank(SUPPLIER);
        trace.dispatchDelivery(DELIVERY_TWO, routeTwo());
    }

    function unloadFirst() internal {
        vm.prank(HOSE_ONE);
        trace.recordUnload(DELIVERY_ONE, UNLOAD_ONE, routeOne(), block.timestamp);
    }

    function acceptFirst() internal {
        dispatchFirst();
        unloadFirst();
        vm.prank(STATION);
        trace.acceptDelivery(DELIVERY_ONE, UNLOAD_ONE, TANK);
    }

    function acceptSecond(bytes32 grade, bytes32 tank) internal {
        dispatchSecond(grade);
        vm.prank(HOSE_TWO);
        trace.recordUnload(DELIVERY_TWO, UNLOAD_TWO, routeTwo(), block.timestamp);
        vm.prank(STATION);
        trace.acceptDelivery(DELIVERY_TWO, UNLOAD_TWO, tank);
    }

    function oneDelivery() internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](1);
        ids[0] = DELIVERY_ONE;
    }

    function twoDeliveries(bytes32 second) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](2);
        ids[0] = DELIVERY_ONE;
        ids[1] = second;
    }
}

contract FuelTraceDeliveryTest is FuelTraceFixture {
    function testPassportToSalePreservesRouteTimesSignersAndEvents() public {
        assert(address(trace.participantRegistry()) == address(participants));
        vm.expectEmit(true, true, false, true, address(trace));
        emit Trace.BatchRegistered(BATCH_ONE, SUPPLIER_ID, GRADE, PASSPORT_ONE, HASH_ONE, SUPPLIER, START);
        vm.prank(SUPPLIER);
        trace.registerBatch(BATCH_ONE, SUPPLIER_ID, GRADE, PASSPORT_ONE, HASH_ONE);
        Trace.Batch memory batch = trace.getBatch(BATCH_ONE);
        Trace.Batch memory expectedBatch =
            Trace.Batch(BATCH_ONE, SUPPLIER_ID, GRADE, PASSPORT_ONE, HASH_ONE, SUPPLIER, START);
        assert(keccak256(abi.encode(batch)) == keccak256(abi.encode(expectedBatch)));

        vm.warp(START + 10);
        vm.expectEmit(true, true, true, true, address(trace));
        emit Trace.DeliveryDispatched(
            DELIVERY_ONE, BATCH_ONE, STATION_ID, CARRIER_ID, "TRUCK-01", "TRUCK-01-C1", "HOSE-01", SUPPLIER, START + 10
        );
        vm.prank(SUPPLIER);
        trace.dispatchDelivery(DELIVERY_ONE, routeOne());
        Trace.Delivery memory dispatched = trace.getDelivery(DELIVERY_ONE);
        Trace.Delivery memory expected =
            Trace.Delivery(DELIVERY_ONE, routeOne(), SUPPLIER, START + 10, Trace.DeliveryState.Dispatched, bytes32(0));
        assert(keccak256(abi.encode(dispatched)) == keccak256(abi.encode(expected)));

        vm.warp(START + 30);
        vm.expectEmit(true, true, true, true, address(trace));
        emit Trace.UnloadRecorded(DELIVERY_ONE, UNLOAD_ONE, "HOSE-01", HOSE_ONE, START + 25, START + 30);
        vm.prank(HOSE_ONE);
        trace.recordUnload(DELIVERY_ONE, UNLOAD_ONE, routeOne(), START + 25);
        Trace.Unload memory unload = trace.getUnload(UNLOAD_ONE);
        assert(unload.id == UNLOAD_ONE && unload.deliveryId == DELIVERY_ONE && unload.signer == HOSE_ONE);
        assert(unload.occurredAt == START + 25 && unload.recordedAt == START + 30);
        assert(trace.getDelivery(DELIVERY_ONE).state == Trace.DeliveryState.Unloaded);

        vm.warp(START + 40);
        vm.expectEmit(true, true, true, true, address(trace));
        emit Trace.DeliveryAccepted(DELIVERY_ONE, STATION_ID, TANK, UNLOAD_ONE, STATION, START + 40);
        vm.prank(STATION);
        trace.acceptDelivery(DELIVERY_ONE, UNLOAD_ONE, TANK);
        Trace.Acceptance memory accepted = trace.getAcceptance(DELIVERY_ONE);
        Trace.Acceptance memory expectedAcceptance =
            Trace.Acceptance(DELIVERY_ONE, UNLOAD_ONE, STATION_ID, TANK, STATION, START + 40);
        assert(keccak256(abi.encode(accepted)) == keccak256(abi.encode(expectedAcceptance)));
        expected.state = Trace.DeliveryState.Accepted;
        expected.unloadId = UNLOAD_ONE;
        assert(keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE))) == keccak256(abi.encode(expected)));

        (, Trace.SaleState beforeSale) = trace.getSale(STATION_ID, TANK);
        assert(beforeSale == Trace.SaleState.NeverPublished);
        vm.expectEmit(true, true, true, true, address(trace));
        emit Trace.SaleUpdated(STATION_ID, TANK, GRADE, oneDelivery(), STATION, true, START + 40, START + 7240);
        vm.prank(STATION);
        trace.publishSale(STATION_ID, TANK, oneDelivery());
        (Trace.Sale memory sale, Trace.SaleState state) = trace.getSale(STATION_ID, TANK);
        assert(state == Trace.SaleState.Available);
        assert(sale.stationId == STATION_ID && sale.tankId == TANK && sale.signer == STATION && sale.forSale);
        assert(sale.grade == GRADE && sale.deliveryIds.length == 1 && sale.deliveryIds[0] == DELIVERY_ONE);
        assert(sale.updatedAt == START + 40 && sale.expiresAt == START + 7240);
    }

    function testOnlyActiveOwnerRegistersAndDispatchesItsBatch() public {
        expectRejectedCall(CARRIER, Trace.Unauthorized.selector);
        trace.registerBatch(BATCH_ONE, CARRIER_ID, GRADE, PASSPORT_ONE, HASH_ONE);
        assertNoEvents();
        assert(trace.getBatch(BATCH_ONE).id == bytes32(0));
        expectRejectedCall(SUPPLIER, Trace.UnknownBatch.selector);
        trace.dispatchDelivery(DELIVERY_ONE, routeOne());
        assertNoEvents();
        assert(trace.getDelivery(DELIVERY_ONE).state == Trace.DeliveryState.None);
        dispatchFirst();

        bytes32 originalBatch = keccak256(abi.encode(trace.getBatch(BATCH_ONE)));
        bytes32 originalDelivery = keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE)));
        expectRejectedCall(SUPPLIER, Trace.BatchAlreadyRegistered.selector);
        trace.registerBatch(BATCH_ONE, SUPPLIER_ID, GRADE, PASSPORT_TWO, HASH_TWO);
        assertNoEvents();
        expectRejectedCall(OTHER_SUPPLIER, Trace.Unauthorized.selector);
        trace.dispatchDelivery(DELIVERY_TWO, routeOne());
        assertNoEvents();
        expectRejectedCall(SUPPLIER, Trace.DeliveryAlreadyRegistered.selector);
        trace.dispatchDelivery(DELIVERY_ONE, routeOne());
        assertNoEvents();
        participants.revokeParticipant(SUPPLIER_ID);
        expectRejectedCall(SUPPLIER, Trace.Unauthorized.selector);
        trace.dispatchDelivery(DELIVERY_TWO, routeOne());
        assertNoEvents();
        assert(keccak256(abi.encode(trace.getBatch(BATCH_ONE))) == originalBatch);
        assert(keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE))) == originalDelivery);
        assert(trace.getDelivery(DELIVERY_TWO).state == Trace.DeliveryState.None);
    }

    function testDispatchRequiresValidPassportAndActiveAssignedHoseAndStation() public {
        expectRejectedCall(SUPPLIER, Trace.InvalidPassportHash.selector);
        trace.registerBatch(BATCH_ONE, SUPPLIER_ID, GRADE, PASSPORT_ONE, "");
        assertNoEvents();
        assert(trace.getBatch(BATCH_ONE).id == bytes32(0));
        vm.prank(SUPPLIER);
        trace.registerBatch(BATCH_ONE, SUPPLIER_ID, GRADE, PASSPORT_ONE, HASH_ONE);
        Trace.Route memory route = routeOne();
        route.carrierId = "CARRIER-02";
        expectRejectedCall(SUPPLIER, Trace.InvalidRoute.selector);
        trace.dispatchDelivery(DELIVERY_ONE, route);
        assertNoEvents();
        route = routeOne();
        route.stationId = "STATION-03";
        expectRejectedCall(SUPPLIER, Trace.InvalidRoute.selector);
        trace.dispatchDelivery(DELIVERY_ONE, route);
        assertNoEvents();
        participants.revokeHose("HOSE-01");
        expectRejectedCall(SUPPLIER, Trace.InvalidRoute.selector);
        trace.dispatchDelivery(DELIVERY_ONE, routeOne());
        assertNoEvents();
        assert(trace.getDelivery(DELIVERY_ONE).state == Trace.DeliveryState.None);
    }

    function testSecondHoseCannotSignFirstDelivery() public {
        dispatchFirst();
        rejectUnload(HOSE_TWO, routeOne(), Trace.Unauthorized.selector);
        unloadFirst();
        assert(trace.getUnload(UNLOAD_ONE).signer == HOSE_ONE);
    }

    function testRevokedKeyFailsAndReplacementCanSignOpenDelivery() public {
        dispatchFirst();
        participants.revokeHose("HOSE-01");
        rejectUnload(HOSE_ONE, routeOne(), Trace.Unauthorized.selector);
        participants.setHose("HOSE-01", CARRIER_ID, REPLACEMENT);
        rejectUnload(HOSE_ONE, routeOne(), Trace.Unauthorized.selector);
        vm.prank(REPLACEMENT);
        trace.recordUnload(DELIVERY_ONE, UNLOAD_ONE, routeOne(), START);
        participants.setHose("HOSE-01", CARRIER_ID, HOSE_ONE);
        assert(trace.getUnload(UNLOAD_ONE).signer == REPLACEMENT);
        assert(trace.getDelivery(DELIVERY_ONE).state == Trace.DeliveryState.Unloaded);
    }

    function testCarrierRevocationBlocksItsHose() public {
        dispatchFirst();
        participants.revokeParticipant(CARRIER_ID);
        rejectUnload(HOSE_ONE, routeOne(), Trace.Unauthorized.selector);
    }

    function testEachSubstitutedRouteFieldRevertsWithoutChangingDelivery() public {
        dispatchFirst();
        Trace.Route memory route = routeOne();
        route.batchId = BATCH_TWO;
        rejectUnload(HOSE_ONE, route, Trace.RouteMismatch.selector);
        route = routeOne();
        route.carrierId = "CARRIER-02";
        rejectUnload(HOSE_ONE, route, Trace.RouteMismatch.selector);
        route = routeOne();
        route.truckId = "TRUCK-02";
        rejectUnload(HOSE_ONE, route, Trace.RouteMismatch.selector);
        route = routeOne();
        route.compartmentId = "TRUCK-01-C2";
        rejectUnload(HOSE_ONE, route, Trace.RouteMismatch.selector);
        route = routeOne();
        route.hoseId = "HOSE-02";
        rejectUnload(HOSE_ONE, route, Trace.RouteMismatch.selector);
        route = routeOne();
        route.stationId = OTHER_STATION_ID;
        rejectUnload(HOSE_ONE, route, Trace.RouteMismatch.selector);
        unloadFirst();
        assert(trace.getDelivery(DELIVERY_ONE).unloadId == UNLOAD_ONE);
    }

    function testUnloadCannotBeRepeatedOrReuseAnEventId() public {
        dispatchFirst();
        dispatchSecond(GRADE);
        unloadFirst();
        bytes32 first = keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE), trace.getUnload(UNLOAD_ONE)));
        bytes32 second = keccak256(abi.encode(trace.getDelivery(DELIVERY_TWO)));
        expectRejectedCall(HOSE_ONE, Trace.InvalidDeliveryState.selector);
        trace.recordUnload(DELIVERY_ONE, UNLOAD_TWO, routeOne(), START);
        assertNoEvents();
        expectRejectedCall(HOSE_TWO, Trace.UnloadAlreadyRecorded.selector);
        trace.recordUnload(DELIVERY_TWO, UNLOAD_ONE, routeTwo(), START);
        assertNoEvents();

        assert(keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE), trace.getUnload(UNLOAD_ONE))) == first);
        assert(keccak256(abi.encode(trace.getDelivery(DELIVERY_TWO))) == second);
        assert(trace.getUnload(UNLOAD_TWO).id == bytes32(0));
        vm.prank(HOSE_TWO);
        trace.recordUnload(DELIVERY_TWO, UNLOAD_TWO, routeTwo(), START);
        assert(trace.getUnload(UNLOAD_TWO).deliveryId == DELIVERY_TWO);
    }

    function testOnlyAssignedStationCanAcceptTheRecordedUnloadOnce() public {
        dispatchFirst();
        rejectAcceptance(STATION, UNLOAD_ONE, Trace.InvalidDeliveryState.selector);
        unloadFirst();
        rejectAcceptance(OTHER_STATION, UNLOAD_ONE, Trace.Unauthorized.selector);
        rejectAcceptance(STATION, UNLOAD_TWO, Trace.UnloadMismatch.selector);
        vm.prank(STATION);
        trace.acceptDelivery(DELIVERY_ONE, UNLOAD_ONE, TANK);
        bytes32 original = keccak256(abi.encode(trace.getAcceptance(DELIVERY_ONE), trace.getDelivery(DELIVERY_ONE)));
        expectRejectedCall(STATION, Trace.InvalidDeliveryState.selector);
        trace.acceptDelivery(DELIVERY_ONE, UNLOAD_ONE, OTHER_TANK);
        assertNoEvents();
        assert(keccak256(abi.encode(trace.getAcceptance(DELIVERY_ONE), trace.getDelivery(DELIVERY_ONE))) == original);
    }

    function rejectUnload(address signer, Trace.Route memory route, bytes4 errorSelector) private {
        bytes32 beforeCall = keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE)));
        expectRejectedCall(signer, errorSelector);
        trace.recordUnload(DELIVERY_ONE, UNLOAD_ONE, route, START);
        assertNoEvents();
        assert(keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE))) == beforeCall);
        assert(trace.getDelivery(DELIVERY_ONE).state == Trace.DeliveryState.Dispatched);
        assert(trace.getUnload(UNLOAD_ONE).id == bytes32(0));
    }

    function rejectAcceptance(address signer, bytes32 unloadId, bytes4 errorSelector) private {
        bytes32 beforeCall = keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE)));
        expectRejectedCall(signer, errorSelector);
        trace.acceptDelivery(DELIVERY_ONE, unloadId, TANK);
        assertNoEvents();
        assert(keccak256(abi.encode(trace.getDelivery(DELIVERY_ONE))) == beforeCall);
        assert(trace.getAcceptance(DELIVERY_ONE).deliveryId == bytes32(0));
    }
}

contract FuelTraceSaleTest is FuelTraceFixture {
    function testUnacceptedDeliveryAndWrongStationCannotPublish() public {
        dispatchFirst();
        unloadFirst();
        rejectSale(STATION, oneDelivery(), Trace.InvalidSaleDelivery.selector);
        assert(trace.getDelivery(DELIVERY_ONE).state == Trace.DeliveryState.Unloaded);
        vm.prank(STATION);
        trace.acceptDelivery(DELIVERY_ONE, UNLOAD_ONE, TANK);
        rejectSale(OTHER_STATION, oneDelivery(), Trace.Unauthorized.selector);
        (, Trace.SaleState state) = trace.getSale(STATION_ID, TANK);
        assert(state == Trace.SaleState.NeverPublished);
    }

    function testEmptyDuplicateAndWrongTankCannotOverwriteASale() public {
        acceptFirst();
        acceptSecond(GRADE, OTHER_TANK);
        publishFirst();
        vm.warp(START + 60);
        rejectSale(STATION, new bytes32[](0), Trace.EmptySale.selector);
        rejectSale(STATION, twoDeliveries(DELIVERY_ONE), Trace.DuplicateSaleDelivery.selector);
        rejectSale(STATION, twoDeliveries(DELIVERY_TWO), Trace.InvalidSaleDelivery.selector);
        assert(trace.getAcceptance(DELIVERY_TWO).tankId == OTHER_TANK);
    }

    function testDifferentGradeCannotOverwriteASale() public {
        acceptFirst();
        acceptSecond("AI-92", TANK);
        publishFirst();
        rejectSale(STATION, twoDeliveries(DELIVERY_TWO), Trace.GradeMismatch.selector);
    }

    function testExpiryBeforeAtAndAfterTwoHoursAndRenewal() public {
        acceptFirst();
        publishFirst();
        vm.warp(START + 600);
        publishFirst();
        (Trace.Sale memory refreshed, Trace.SaleState state) = trace.getSale(STATION_ID, TANK);
        assert(state == Trace.SaleState.Available);
        assert(refreshed.updatedAt == START + 600 && refreshed.expiresAt == START + 7800);
        vm.warp(refreshed.expiresAt - 1);
        assertSaleState(Trace.SaleState.Available);
        vm.warp(refreshed.expiresAt);
        assertSaleState(Trace.SaleState.Expired);
        vm.warp(refreshed.expiresAt + 1);
        assertSaleState(Trace.SaleState.Expired);
        (Trace.Sale memory expired,) = trace.getSale(STATION_ID, TANK);
        assert(keccak256(abi.encode(expired)) == keccak256(abi.encode(refreshed)));
        publishFirst();
        assertSaleState(Trace.SaleState.Available);
    }

    function testWithdrawalIsImmediateAndSaleCanBeRepublished() public {
        acceptFirst();
        expectRejectedCall(STATION, Trace.SaleNotPublished.selector);
        trace.withdrawSale(STATION_ID, TANK);
        assertNoEvents();
        publishFirst();
        vm.warp(START + 45);
        bytes32 beforeCall = saleSnapshot();
        expectRejectedCall(OTHER_STATION, Trace.Unauthorized.selector);
        trace.withdrawSale(STATION_ID, TANK);
        assertNoEvents();
        assert(saleSnapshot() == beforeCall);

        vm.expectEmit(true, true, true, true, address(trace));
        emit Trace.SaleUpdated(STATION_ID, TANK, GRADE, oneDelivery(), STATION, false, START + 45, 0);
        vm.prank(STATION);
        trace.withdrawSale(STATION_ID, TANK);
        (Trace.Sale memory sale, Trace.SaleState state) = trace.getSale(STATION_ID, TANK);
        assert(state == Trace.SaleState.Withdrawn && !sale.forSale);
        assert(sale.updatedAt == START + 45 && sale.expiresAt == 0 && sale.deliveryIds[0] == DELIVERY_ONE);
        beforeCall = saleSnapshot();
        expectRejectedCall(STATION, Trace.SaleNotPublished.selector);
        trace.withdrawSale(STATION_ID, TANK);
        assertNoEvents();
        assert(saleSnapshot() == beforeCall);
        publishFirst();
        assertSaleState(Trace.SaleState.Available);
    }

    function testMixedSaleKeepsBothPassportLinksAndUsesTheLatestList() public {
        acceptFirst();
        acceptSecond(GRADE, TANK);
        vm.prank(STATION);
        trace.publishSale(STATION_ID, TANK, twoDeliveries(DELIVERY_TWO));
        (Trace.Sale memory mixed, Trace.SaleState state) = trace.getSale(STATION_ID, TANK);
        assert(state == Trace.SaleState.Available && mixed.grade == GRADE && mixed.deliveryIds.length == 2);
        Trace.Batch memory first = trace.getBatch(trace.getDelivery(mixed.deliveryIds[0]).route.batchId);
        Trace.Batch memory second = trace.getBatch(trace.getDelivery(mixed.deliveryIds[1]).route.batchId);
        assert(first.id == BATCH_ONE && first.passportId == PASSPORT_ONE && first.sha256 == HASH_ONE);
        assert(second.id == BATCH_TWO && second.passportId == PASSPORT_TWO && second.sha256 == HASH_TWO);

        publishFirst();
        (Trace.Sale memory updated,) = trace.getSale(STATION_ID, TANK);
        assert(updated.deliveryIds.length == 1 && updated.deliveryIds[0] == DELIVERY_ONE);
    }

    function publishFirst() private {
        vm.prank(STATION);
        trace.publishSale(STATION_ID, TANK, oneDelivery());
    }

    function rejectSale(address signer, bytes32[] memory ids, bytes4 errorSelector) private {
        bytes32 beforeCall = saleSnapshot();
        expectRejectedCall(signer, errorSelector);
        trace.publishSale(STATION_ID, TANK, ids);
        assertNoEvents();
        assert(saleSnapshot() == beforeCall);
    }

    function saleSnapshot() private view returns (bytes32) {
        (Trace.Sale memory sale, Trace.SaleState state) = trace.getSale(STATION_ID, TANK);
        return keccak256(abi.encode(sale, state));
    }

    function assertSaleState(Trace.SaleState expected) private view {
        (, Trace.SaleState state) = trace.getSale(STATION_ID, TANK);
        assert(state == expected);
    }
}
