// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Script, console2 as console} from "forge-std/Script.sol";
import {XaueTimelock} from "../src/XaueTimelock.sol";

/// @title Deploy XaueTimelock
/// @dev   forge script script/Deploy.s.sol --rpc-url $RPC --private-key $PK --broadcast
///
///        Env:
///          MIN_DELAY           delay seconds (default 86400 = 24h)
///          PROPOSER            address granted PROPOSER + CANCELLER (the Safe)
///          EXECUTOR            address granted EXECUTOR (the Safe; set to 0x0 for OPEN execution)
///          ADMIN               optional bootstrap admin (default 0x0 = none; renounce if set)
///          XAUE                XAUE proxy (immutable target of emergencyUnpause)
///          EMERGENCY_UNPAUSER  address granted EMERGENCY_UNPAUSER_ROLE (the Safe)
///
///        This ONLY deploys the timelock. Granting UPGRADER_ROLE/DEFAULT_ADMIN_ROLE on
///        XAUE/Oracle to this timelock (and revoking the Safe) is a separate, careful
///        migration — see docs/MIGRATION_RUNBOOK.md.
contract Deploy is Script {
    function run() public {
        uint256 minDelay = vm.envOr("MIN_DELAY", uint256(86400));
        address proposer = vm.envAddress("PROPOSER");
        // EXECUTOR: explicit 0x0 means OPEN execution (anyone can execute after the delay).
        address executor = vm.envOr("EXECUTOR", address(0));
        address admin = vm.envOr("ADMIN", address(0));
        address xaue = vm.envAddress("XAUE");
        address emergencyUnpauser = vm.envAddress("EMERGENCY_UNPAUSER");

        address[] memory proposers = new address[](1);
        proposers[0] = proposer;

        address[] memory executors = new address[](1);
        executors[0] = executor; // address(0) => OZ treats it as open executor

        console.log("MIN_DELAY         :", minDelay);
        console.log("PROPOSER          :", proposer, "(also CANCELLER)");
        console.log("EXECUTOR          :", executor, executor == address(0) ? "(OPEN)" : "(closed)");
        console.log("ADMIN             :", admin, admin == address(0) ? "(none)" : "(bootstrap - renounce after setup)");
        console.log("XAUE              :", xaue);
        console.log("EMERGENCY_UNPAUSER:", emergencyUnpauser);

        vm.startBroadcast();
        XaueTimelock timelock = new XaueTimelock(minDelay, proposers, executors, admin, xaue, emergencyUnpauser);
        vm.stopBroadcast();

        console.log("XaueTimelock deployed:", address(timelock));
        console.log("minDelay() =", timelock.getMinDelay());
    }
}
