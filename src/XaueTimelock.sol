// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

/// @title XaueTimelock
/// @notice 24h governance timelock (UR-001) for the Cobo Fund stack: XAUE (CoboFundToken)
///         and the NAV Oracle.
///
/// @dev This is a thin, named wrapper over OpenZeppelin's audited `TimelockController`
///      (no logic added) so the deployment is self-documenting and easy to verify.
///
///      Intended wiring (see docs/MIGRATION_RUNBOOK.md):
///        - This contract HOLDS `UPGRADER_ROLE` + `DEFAULT_ADMIN_ROLE` on XAUE and Oracle.
///        - The Fund Protocol Admin Safe is PROPOSER + CANCELLER (schedules / cancels).
///        - EXECUTOR is restricted to the Safe (closed execution).
///        - Operational/emergency roles stay OFF the timelock and instant:
///            Oracle  NAV_UPDATER_ROLE (updateRate)         -> stays on Safe/operator
///            XAUE    EMERGENCY_GUARDIAN_ROLE (pause)         -> stays on guardian
///            XAUE    REDEMPTION_APPROVER_ROLE / MANAGER_ROLE -> stays on operator
///
///      Sensitive ops therefore become: schedule() -> wait minDelay (24h) -> execute().
contract XaueTimelock is TimelockController {
    /// @param minDelay   Mandatory delay in seconds (24h = 86400).
    /// @param proposers  Addresses granted PROPOSER_ROLE + CANCELLER_ROLE (the Safe).
    /// @param executors  Addresses granted EXECUTOR_ROLE (the Safe; use address(0) for open).
    /// @param admin      Optional bootstrap admin; pass address(0) for none. If set, MUST be
    ///                   renounced after setup so only timelock-governed calls can change roles.
    constructor(uint256 minDelay, address[] memory proposers, address[] memory executors, address admin)
        TimelockController(minDelay, proposers, executors, admin)
    {}
}
