// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {XaueTimelock} from "../src/XaueTimelock.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

/// @dev Minimal stand-in mirroring the XAUE/Oracle role shape:
///      - DEFAULT_ADMIN_ROLE  -> sensitive config (to be timelocked)
///      - UPGRADER_ROLE       -> upgrades (to be timelocked)
///      - OPERATOR_ROLE       -> operational/instant (NAV update / pause-like), NOT timelocked
contract MockGoverned is AccessControl {
    bytes32 public constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    uint256 public sensitiveParam; // changed via DEFAULT_ADMIN_ROLE (timelocked)
    uint256 public navValue; // changed via OPERATOR_ROLE (instant)

    constructor(address admin) {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
    }

    function setSensitiveParam(uint256 v) external onlyRole(DEFAULT_ADMIN_ROLE) {
        sensitiveParam = v;
    }

    function updateNav(uint256 v) external onlyRole(OPERATOR_ROLE) {
        navValue = v;
    }
}

contract XaueTimelockTest is Test {
    XaueTimelock internal timelock;
    MockGoverned internal target;

    address internal safe = makeAddr("safe"); // proposer + canceller + executor
    address internal operator = makeAddr("operator"); // instant ops
    address internal deployer = makeAddr("deployer"); // bootstrap admin during setup

    uint256 internal constant DELAY = 24 hours;

    bytes32 internal constant DEFAULT_ADMIN_ROLE = 0x00;

    function setUp() public {
        // Deploy timelock: Safe is proposer + executor, deployer is bootstrap admin.
        address[] memory proposers = new address[](1);
        proposers[0] = safe;
        address[] memory executors = new address[](1);
        executors[0] = safe;
        // Deploy governed target; bootstrap admin = deployer for setup.
        target = new MockGoverned(deployer);

        timelock = new XaueTimelock(DELAY, proposers, executors, deployer, address(target), safe);

        // Migration: grant sensitive roles to the timelock, operator stays instant on `operator`,
        // then revoke deployer's direct admin so only the timelock governs sensitive ops.
        vm.startPrank(deployer);
        target.grantRole(DEFAULT_ADMIN_ROLE, address(timelock));
        target.grantRole(target.UPGRADER_ROLE(), address(timelock));
        target.grantRole(target.OPERATOR_ROLE(), operator);
        target.renounceRole(DEFAULT_ADMIN_ROLE, deployer); // Safe/deployer can no longer touch admin directly
        vm.stopPrank();
    }

    function test_minDelayIs24h() public view {
        assertEq(timelock.getMinDelay(), DELAY);
    }

    function test_safeCannotChangeSensitiveParamDirectly() public {
        // Safe has no direct admin on target — bypass impossible.
        vm.prank(safe);
        vm.expectRevert();
        target.setSensitiveParam(42);
    }

    function test_scheduleWaitExecute() public {
        bytes memory data = abi.encodeCall(MockGoverned.setSensitiveParam, (42));
        bytes32 salt = bytes32("p1");

        vm.prank(safe);
        timelock.schedule(address(target), 0, data, bytes32(0), salt, DELAY);

        // Cannot execute before the delay elapses.
        vm.prank(safe);
        vm.expectRevert();
        timelock.execute(address(target), 0, data, bytes32(0), salt);

        // After 24h it executes and the param changes.
        vm.warp(block.timestamp + DELAY);
        vm.prank(safe);
        timelock.execute(address(target), 0, data, bytes32(0), salt);
        assertEq(target.sensitiveParam(), 42);
    }

    function test_cannotScheduleBelowMinDelay() public {
        bytes memory data = abi.encodeCall(MockGoverned.setSensitiveParam, (1));
        vm.prank(safe);
        vm.expectRevert();
        timelock.schedule(address(target), 0, data, bytes32(0), bytes32("p2"), DELAY - 1);
    }

    function test_cancelBeforeExecute() public {
        bytes memory data = abi.encodeCall(MockGoverned.setSensitiveParam, (7));
        bytes32 salt = bytes32("p3");

        vm.prank(safe);
        timelock.schedule(address(target), 0, data, bytes32(0), salt, DELAY);

        bytes32 id = timelock.hashOperation(address(target), 0, data, bytes32(0), salt);
        vm.prank(safe);
        timelock.cancel(id); // proposer also holds CANCELLER_ROLE

        vm.warp(block.timestamp + DELAY);
        vm.prank(safe);
        vm.expectRevert(); // cancelled op is no longer ready
        timelock.execute(address(target), 0, data, bytes32(0), salt);
    }

    function test_operationalRoleStaysInstant() public {
        // NAV-update-like op is NOT timelocked: operator updates immediately.
        vm.prank(operator);
        target.updateNav(1e15);
        assertEq(target.navValue(), 1e15);
    }
}
