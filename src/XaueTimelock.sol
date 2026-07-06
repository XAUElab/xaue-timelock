// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

interface IUnpausable {
    function unpause() external;
}

/// @title XaueTimelock
/// @notice 24h governance timelock (UR-001) for the Cobo Fund stack: XAUE (CoboFundToken)
///         and the NAV Oracle — with ONE narrowly-scoped instant exemption: emergency-unpause
///         of XAUE.
///
/// @dev Wraps OpenZeppelin's audited `TimelockController`. Adds exactly one function
///      (`emergencyUnpause`) and one role (`EMERGENCY_UNPAUSER_ROLE`); everything else is
///      unchanged OZ behavior.
///
///      Why the exemption exists: XAUE's `unpause()` is hardcoded `onlyRole(DEFAULT_ADMIN_ROLE)`
///      (asymmetric: pause is guardian-callable, unpause is admin-only). Once DEFAULT_ADMIN is
///      migrated to this timelock, a normal unpause would take 24h — unacceptable for an
///      emergency recovery. This contract holds XAUE's DEFAULT_ADMIN_ROLE, so it can unpause;
///      `emergencyUnpause()` exposes ONLY that single action instantly, without touching XAUE.
///
///      Intended wiring (see docs/MIGRATION_RUNBOOK.md):
///        - This contract HOLDS `UPGRADER_ROLE` + `DEFAULT_ADMIN_ROLE` on XAUE and Oracle.
///        - Fund Protocol Admin Safe = PROPOSER + CANCELLER (schedule / cancel) + EXECUTOR (closed).
///        - Fund Protocol Admin Safe = EMERGENCY_UNPAUSER_ROLE (instant XAUE unpause).
///        - Off the timelock / instant: Oracle NAV_UPDATER, XAUE EMERGENCY_GUARDIAN (pause),
///          XAUE REDEMPTION_APPROVER / MANAGER.
///
///      Sensitive ops (upgrade / setOracle / setVault / setMin* / forceRedeem / role changes)
///      become: schedule() -> wait minDelay (24h) -> execute(). The ONLY instant paths are
///      XAUE guardian `pause()` and this contract's `emergencyUnpause()`.
contract XaueTimelock is TimelockController {
    /// @notice XAUE (CoboFundToken) proxy. The ONLY contract `emergencyUnpause()` can touch.
    address public immutable xaue;

    /// @notice Holders may INSTANTLY unpause XAUE, bypassing the 24h delay. This role can do
    ///         nothing else — `emergencyUnpause()` is hardcoded to `xaue.unpause()`.
    bytes32 public constant EMERGENCY_UNPAUSER_ROLE = keccak256("EMERGENCY_UNPAUSER_ROLE");

    /// @param minDelay          Mandatory delay in seconds (24h = 86400).
    /// @param proposers         Granted PROPOSER_ROLE + CANCELLER_ROLE (the Safe).
    /// @param executors         Granted EXECUTOR_ROLE (the Safe; address(0) for open).
    /// @param admin             Optional bootstrap admin; address(0) for none.
    /// @param xaue_             XAUE proxy address (immutable target of emergencyUnpause).
    /// @param emergencyUnpauser Granted EMERGENCY_UNPAUSER_ROLE (the Safe).
    constructor(
        uint256 minDelay,
        address[] memory proposers,
        address[] memory executors,
        address admin,
        address xaue_,
        address emergencyUnpauser
    ) TimelockController(minDelay, proposers, executors, admin) {
        require(xaue_ != address(0) && emergencyUnpauser != address(0), "XaueTimelock: zero");
        xaue = xaue_;
        _grantRole(EMERGENCY_UNPAUSER_ROLE, emergencyUnpauser);
    }

    /// @notice Instantly unpause XAUE (no timelock delay). Restricted to EMERGENCY_UNPAUSER_ROLE.
    /// @dev Hardcoded to `xaue.unpause()` — accepts no calldata and can reach no other function,
    ///      so it is NOT a general timelock bypass. Re-pausing stays on XAUE's guardian role.
    ///      Admin of EMERGENCY_UNPAUSER_ROLE is DEFAULT_ADMIN_ROLE (this timelock), so changing
    ///      who can emergency-unpause is itself a 24h-timelocked governance action.
    function emergencyUnpause() external onlyRole(EMERGENCY_UNPAUSER_ROLE) {
        IUnpausable(xaue).unpause();
    }
}
