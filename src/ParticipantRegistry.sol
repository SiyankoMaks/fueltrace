// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IParticipantRegistry} from "./IParticipantRegistry.sol";
import {Identifiers} from "./Identifiers.sol";

contract ParticipantRegistry is IParticipantRegistry {
    address public immutable admin = msg.sender;

    mapping(bytes32 => Participant) private participants;
    mapping(bytes32 => Hose) private hoses;
    mapping(address => bool) private assignedSigners;

    modifier onlyAdmin() {
        if (msg.sender != admin) revert Unauthorized();
        _;
    }

    function setParticipant(bytes32 participantId, Role role, address signer) external onlyAdmin {
        if (!Identifiers.isValid(participantId)) revert InvalidIdentifier();
        Participant storage previous = participants[participantId];
        if (role == Role.None || (previous.id != 0 && previous.role != role)) revert InvalidRole();

        _replaceSigner(previous.active ? previous.signer : address(0), signer);
        if (previous.active && previous.signer != signer) {
            emit ParticipantUpdated(participantId, previous.signer, role, false);
        }
        participants[participantId] = Participant(participantId, role, signer, true);
        emit ParticipantUpdated(participantId, signer, role, true);
    }

    function revokeParticipant(bytes32 participantId) external onlyAdmin {
        Participant storage participant = participants[participantId];
        if (!participant.active) revert InactiveParticipant();
        delete assignedSigners[participant.signer];
        participant.active = false;
        emit ParticipantUpdated(participantId, participant.signer, participant.role, false);
    }

    function setHose(bytes32 hoseId, bytes32 carrierId, address signer) external onlyAdmin {
        if (!Identifiers.isValid(hoseId)) revert InvalidIdentifier();
        Participant storage carrier = participants[carrierId];
        Hose storage previous = hoses[hoseId];
        if (!carrier.active || carrier.role != Role.Carrier || (previous.id != 0 && previous.carrierId != carrierId)) {
            revert InvalidCarrier();
        }

        _replaceSigner(previous.active ? previous.signer : address(0), signer);
        if (previous.active && previous.signer != signer) emit HoseUpdated(hoseId, carrierId, previous.signer, false);
        hoses[hoseId] = Hose(hoseId, carrierId, signer, true);
        emit HoseUpdated(hoseId, carrierId, signer, true);
    }

    function revokeHose(bytes32 hoseId) external onlyAdmin {
        Hose storage hose = hoses[hoseId];
        if (!hose.active) revert InactiveHose();
        delete assignedSigners[hose.signer];
        hose.active = false;
        emit HoseUpdated(hoseId, hose.carrierId, hose.signer, false);
    }

    function getParticipant(bytes32 participantId) external view returns (Participant memory) {
        return participants[participantId];
    }

    function getHose(bytes32 hoseId) external view returns (Hose memory) {
        return hoses[hoseId];
    }

    function _replaceSigner(address previousSigner, address signer) private {
        if (signer == address(0)) revert InvalidSigner();
        if (signer == previousSigner) return;
        if (assignedSigners[signer]) revert SignerInUse();
        if (previousSigner != address(0)) delete assignedSigners[previousSigner];
        assignedSigners[signer] = true;
    }
}
