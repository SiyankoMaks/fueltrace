// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

interface IParticipantRegistry {
    enum Role {
        None,
        Supplier,
        Carrier,
        Station
    }

    struct Participant {
        bytes32 id;
        Role role;
        address signer;
        bool active;
    }

    struct Hose {
        bytes32 id;
        bytes32 carrierId;
        address signer;
        bool active;
    }

    error Unauthorized();
    error InvalidIdentifier();
    error InvalidSigner();
    error InvalidRole();
    error SignerInUse();
    error InactiveParticipant();
    error InactiveHose();
    error InvalidCarrier();

    event ParticipantUpdated(bytes32 indexed participantId, address indexed signer, Role role, bool active);
    event HoseUpdated(bytes32 indexed hoseId, bytes32 indexed carrierId, address indexed signer, bool active);

    function admin() external view returns (address);
    function setParticipant(bytes32 participantId, Role role, address signer) external;
    function revokeParticipant(bytes32 participantId) external;
    function setHose(bytes32 hoseId, bytes32 carrierId, address signer) external;
    function revokeHose(bytes32 hoseId) external;
    function getParticipant(bytes32 participantId) external view returns (Participant memory);
    function getHose(bytes32 hoseId) external view returns (Hose memory);
}
