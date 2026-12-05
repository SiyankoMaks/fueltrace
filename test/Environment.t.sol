// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

contract EnvironmentProbe {
    uint256 public immutable chainId = block.chainid;

    function chainTime() external view returns (uint256) {
        return block.timestamp;
    }
}

contract EnvironmentTest {
    function testProbeReportsChainContext() public {
        EnvironmentProbe probe = new EnvironmentProbe();

        assert(probe.chainId() == block.chainid);
        assert(probe.chainTime() == block.timestamp);
    }
}
