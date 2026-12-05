// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

interface TestVm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function prank(address sender) external;
    function expectRevert(bytes4 selector) external;
    function expectEmit(bool topic1, bool topic2, bool topic3, bool data, address emitter) external;
    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function warp(uint256 timestamp) external;
}

abstract contract RegistryTest {
    TestVm internal constant vm = TestVm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function expectRejectedCall(address signer, bytes4 errorSelector) internal {
        vm.recordLogs();
        vm.prank(signer);
        vm.expectRevert(errorSelector);
    }

    function assertNoEvents() internal {
        assert(vm.getRecordedLogs().length == 0);
    }
}
