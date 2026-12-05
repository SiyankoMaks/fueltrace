// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IParticipantRegistry as Participants} from "../src/IParticipantRegistry.sol";
import {ParticipantRegistry} from "../src/ParticipantRegistry.sol";
import {RegistryTest} from "./TestVm.sol";

contract ParticipantRegistryTest is RegistryTest {
    address private constant SUPPLIER = address(1);
    address private constant CARRIER = address(2);
    address private constant STATION = address(3);
    address private constant HOSE_ONE = address(4);
    address private constant HOSE_TWO = address(5);
    address private constant REPLACEMENT = address(6);
    bytes32 private constant SUPPLIER_ID = "SUPPLIER-01";
    bytes32 private constant CARRIER_ID = "CARRIER-01";
    bytes32 private constant STATION_ID = "STATION-01";
    bytes32 private constant HOSE_ONE_ID = "HOSE-01";
    bytes32 private constant HOSE_TWO_ID = "HOSE-02";

    Participants private registry;

    function setUp() public {
        registry = new ParticipantRegistry();
    }

    function testAdminRegistersParticipantsAndIndependentHoseKeys() public {
        assert(registry.admin() == address(this));
        vm.expectEmit(true, true, false, true, address(registry));
        emit Participants.ParticipantUpdated(SUPPLIER_ID, SUPPLIER, Participants.Role.Supplier, true);
        registry.setParticipant(SUPPLIER_ID, Participants.Role.Supplier, SUPPLIER);
        registry.setParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER);
        registry.setParticipant(STATION_ID, Participants.Role.Station, STATION);
        vm.expectEmit(true, true, true, true, address(registry));
        emit Participants.HoseUpdated(HOSE_ONE_ID, CARRIER_ID, HOSE_ONE, true);
        registry.setHose(HOSE_ONE_ID, CARRIER_ID, HOSE_ONE);
        registry.setHose(HOSE_TWO_ID, CARRIER_ID, HOSE_TWO);

        assertParticipant(SUPPLIER_ID, Participants.Role.Supplier, SUPPLIER, true);
        assertParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER, true);
        assertParticipant(STATION_ID, Participants.Role.Station, STATION, true);
        assertHose(HOSE_ONE_ID, HOSE_ONE, true);
        assertHose(HOSE_TWO_ID, HOSE_TWO, true);
    }

    function testOnlyAdminCanAssignOrRevokeKeys() public {
        registry.setParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER);
        registry.setHose(HOSE_ONE_ID, CARRIER_ID, HOSE_ONE);

        expectRejectedCall(CARRIER, Participants.Unauthorized.selector);
        registry.setParticipant(STATION_ID, Participants.Role.Station, STATION);
        assertNoEvents();
        expectRejectedCall(CARRIER, Participants.Unauthorized.selector);
        registry.setHose(HOSE_TWO_ID, CARRIER_ID, HOSE_TWO);
        assertNoEvents();
        expectRejectedCall(CARRIER, Participants.Unauthorized.selector);
        registry.revokeParticipant(CARRIER_ID);
        assertNoEvents();
        expectRejectedCall(HOSE_ONE, Participants.Unauthorized.selector);
        registry.revokeHose(HOSE_ONE_ID);
        assertNoEvents();

        assert(registry.getParticipant(STATION_ID).id == bytes32(0));
        assert(registry.getHose(HOSE_TWO_ID).id == bytes32(0));
        assertParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER, true);
        assertHose(HOSE_ONE_ID, HOSE_ONE, true);
    }

    function testActiveSignerCannotBeSharedBetweenParticipantsOrHoses() public {
        registry.setParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER);
        vm.expectRevert(Participants.SignerInUse.selector);
        registry.setParticipant(STATION_ID, Participants.Role.Station, CARRIER);
        vm.expectRevert(Participants.SignerInUse.selector);
        registry.setHose(HOSE_ONE_ID, CARRIER_ID, CARRIER);
        registry.setHose(HOSE_ONE_ID, CARRIER_ID, HOSE_ONE);
        vm.expectRevert(Participants.SignerInUse.selector);
        registry.setParticipant(STATION_ID, Participants.Role.Station, HOSE_ONE);
        vm.expectRevert(Participants.SignerInUse.selector);
        registry.setHose(HOSE_TWO_ID, CARRIER_ID, HOSE_ONE);

        assert(registry.getParticipant(STATION_ID).id == bytes32(0));
        assert(registry.getHose(HOSE_TWO_ID).id == bytes32(0));
        assertParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER, true);
        assertHose(HOSE_ONE_ID, HOSE_ONE, true);
    }

    function testRotationAndRevocationKeepTheHoseIdentity() public {
        registry.setParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER);
        registry.setHose(HOSE_ONE_ID, CARRIER_ID, HOSE_ONE);
        vm.expectEmit(true, true, true, true, address(registry));
        emit Participants.HoseUpdated(HOSE_ONE_ID, CARRIER_ID, HOSE_ONE, false);
        vm.expectEmit(true, true, true, true, address(registry));
        emit Participants.HoseUpdated(HOSE_ONE_ID, CARRIER_ID, REPLACEMENT, true);
        registry.setHose(HOSE_ONE_ID, CARRIER_ID, REPLACEMENT);
        assertHose(HOSE_ONE_ID, REPLACEMENT, true);

        vm.expectEmit(true, true, true, true, address(registry));
        emit Participants.HoseUpdated(HOSE_ONE_ID, CARRIER_ID, REPLACEMENT, false);
        registry.revokeHose(HOSE_ONE_ID);
        assertHose(HOSE_ONE_ID, REPLACEMENT, false);
        vm.expectRevert(Participants.InactiveHose.selector);
        registry.revokeHose(HOSE_ONE_ID);
        registry.setHose(HOSE_TWO_ID, CARRIER_ID, REPLACEMENT);
        assertHose(HOSE_TWO_ID, REPLACEMENT, true);
    }

    function testParticipantRotationAndRevocationReleaseThePreviousSigner() public {
        registry.setParticipant(SUPPLIER_ID, Participants.Role.Supplier, SUPPLIER);
        registry.setParticipant(SUPPLIER_ID, Participants.Role.Supplier, REPLACEMENT);
        assertParticipant(SUPPLIER_ID, Participants.Role.Supplier, REPLACEMENT, true);
        registry.setParticipant(STATION_ID, Participants.Role.Station, SUPPLIER);
        registry.revokeParticipant(SUPPLIER_ID);
        assertParticipant(SUPPLIER_ID, Participants.Role.Supplier, REPLACEMENT, false);
        vm.expectRevert(Participants.InactiveParticipant.selector);
        registry.revokeParticipant(SUPPLIER_ID);
        registry.setParticipant(STATION_ID, Participants.Role.Station, REPLACEMENT);
        assertParticipant(STATION_ID, Participants.Role.Station, REPLACEMENT, true);
    }

    function testHoseRequiresAnActiveCarrierAndKeepsThatCarrier() public {
        vm.expectRevert(Participants.InvalidCarrier.selector);
        registry.setHose(HOSE_ONE_ID, CARRIER_ID, HOSE_ONE);
        registry.setParticipant(STATION_ID, Participants.Role.Station, STATION);
        vm.expectRevert(Participants.InvalidCarrier.selector);
        registry.setHose(HOSE_ONE_ID, STATION_ID, HOSE_ONE);
        registry.setParticipant(CARRIER_ID, Participants.Role.Carrier, CARRIER);
        registry.setHose(HOSE_ONE_ID, CARRIER_ID, HOSE_ONE);
        registry.setParticipant("CARRIER-02", Participants.Role.Carrier, REPLACEMENT);
        vm.expectRevert(Participants.InvalidCarrier.selector);
        registry.setHose(HOSE_ONE_ID, "CARRIER-02", HOSE_TWO);
        registry.revokeParticipant(CARRIER_ID);
        vm.expectRevert(Participants.InvalidCarrier.selector);
        registry.setHose(HOSE_TWO_ID, CARRIER_ID, HOSE_TWO);
        assert(registry.getHose(HOSE_TWO_ID).id == bytes32(0));
        assert(registry.getHose(HOSE_ONE_ID).carrierId == CARRIER_ID);
    }

    function testInvalidIdentifiersSignersAndRolesAreRejected() public {
        vm.expectRevert(Participants.InvalidIdentifier.selector);
        registry.setParticipant("", Participants.Role.Supplier, SUPPLIER);
        vm.expectRevert(Participants.InvalidIdentifier.selector);
        registry.setParticipant("INVALID\x00ID", Participants.Role.Supplier, SUPPLIER);
        vm.expectRevert(Participants.InvalidIdentifier.selector);
        registry.setParticipant("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", Participants.Role.Supplier, SUPPLIER);
        vm.expectRevert(Participants.InvalidSigner.selector);
        registry.setParticipant(SUPPLIER_ID, Participants.Role.Supplier, address(0));
        vm.expectRevert(Participants.InvalidRole.selector);
        registry.setParticipant(SUPPLIER_ID, Participants.Role.None, SUPPLIER);
        registry.setParticipant(SUPPLIER_ID, Participants.Role.Supplier, SUPPLIER);
        vm.expectRevert(Participants.InvalidRole.selector);
        registry.setParticipant(SUPPLIER_ID, Participants.Role.Carrier, SUPPLIER);
        assertParticipant(SUPPLIER_ID, Participants.Role.Supplier, SUPPLIER, true);
    }

    function assertParticipant(bytes32 id, Participants.Role role, address signer, bool active) private view {
        Participants.Participant memory entry = registry.getParticipant(id);
        assert(entry.id == id && entry.role == role && entry.signer == signer && entry.active == active);
    }

    function assertHose(bytes32 id, address signer, bool active) private view {
        Participants.Hose memory hose = registry.getHose(id);
        assert(hose.id == id && hose.carrierId == CARRIER_ID && hose.signer == signer && hose.active == active);
    }
}
