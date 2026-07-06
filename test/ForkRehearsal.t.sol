// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {Test} from "forge-std/Test.sol";
import {XaueTimelock} from "../src/XaueTimelock.sol";

interface IXaue {
    function grantRole(bytes32, address) external;
    function revokeRole(bytes32, address) external;
    function hasRole(bytes32, address) external view returns (bool);
    function upgradeToAndCall(address, bytes calldata) external payable;
    function pause() external;
    function unpause() external;
    function paused() external view returns (bool);
}

/// @dev Mainnet fork rehearsal of the UR-001 timelock migration + both execution paths.
///      Run: forge test --fork-url $MAINNET_RPC_URL --match-contract ForkRehearsal -vv
contract ForkRehearsalTest is Test {
    address constant XAUE = 0xd5D6840ed95F58FAf537865DcA15D5f99195F87a;
    address constant FUND_SAFE = 0x3dB9A4DD1BFF3494982D4A4b0191495E32DA5D30;
    address constant CUR_IMPL = 0x51Ba52d3Df4875d8FD087e6d53dABdDE751C6806; // current XAUE impl
    bytes32 constant IMPL_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
    bytes32 constant DEFAULT_ADMIN_ROLE = 0x00;
    bytes32 constant UPGRADER_ROLE = keccak256("UPGRADER_ROLE");
    uint256 constant DELAY = 24 hours;

    XaueTimelock tl;

    function setUp() public {
        address[] memory p = new address[](1);
        p[0] = FUND_SAFE;
        address[] memory e = new address[](1);
        e[0] = FUND_SAFE;
        // admin=0 (no bootstrap super-admin); emergencyUnpauser = Fund Safe
        tl = new XaueTimelock(DELAY, p, e, address(0), XAUE, FUND_SAFE);

        // ── Migration (as Fund Safe, which holds XAUE DEFAULT_ADMIN) ──
        vm.startPrank(FUND_SAFE);
        IXaue(XAUE).grantRole(DEFAULT_ADMIN_ROLE, address(tl));
        IXaue(XAUE).grantRole(UPGRADER_ROLE, address(tl));
        IXaue(XAUE).revokeRole(UPGRADER_ROLE, FUND_SAFE);
        IXaue(XAUE).revokeRole(DEFAULT_ADMIN_ROLE, FUND_SAFE); // last
        vm.stopPrank();
    }

    function testMigration_rolesMovedToTimelock() public view {
        assertTrue(IXaue(XAUE).hasRole(DEFAULT_ADMIN_ROLE, address(tl)), "tl admin");
        assertTrue(IXaue(XAUE).hasRole(UPGRADER_ROLE, address(tl)), "tl upgrader");
        assertFalse(IXaue(XAUE).hasRole(DEFAULT_ADMIN_ROLE, FUND_SAFE), "safe admin gone");
        assertFalse(IXaue(XAUE).hasRole(UPGRADER_ROLE, FUND_SAFE), "safe upgrader gone");
    }

    function testSafeCanNoLongerUpgradeDirectly() public {
        vm.prank(FUND_SAFE);
        vm.expectRevert(); // no UPGRADER_ROLE anymore
        IXaue(XAUE).upgradeToAndCall(CUR_IMPL, "");
    }

    function testPathA_upgradeEnforces24h() public {
        bytes memory data = abi.encodeWithSignature("upgradeToAndCall(address,bytes)", CUR_IMPL, bytes(""));

        // schedule (proposer = Safe)
        vm.prank(FUND_SAFE);
        tl.schedule(XAUE, 0, data, bytes32(0), bytes32(0), DELAY);

        // execute BEFORE 24h -> must revert
        vm.prank(FUND_SAFE);
        vm.expectRevert();
        tl.execute(XAUE, 0, data, bytes32(0), bytes32(0));

        // warp past 24h -> execute succeeds
        vm.warp(block.timestamp + DELAY + 1);
        vm.prank(FUND_SAFE);
        tl.execute(XAUE, 0, data, bytes32(0), bytes32(0));

        address impl = address(uint160(uint256(vm.load(XAUE, IMPL_SLOT))));
        assertEq(impl, CUR_IMPL, "impl set via timelock");
    }

    function testPathB_emergencyUnpauseInstant() public {
        // guardian (Fund Safe) pauses instantly
        vm.prank(FUND_SAFE);
        IXaue(XAUE).pause();
        assertTrue(IXaue(XAUE).paused(), "paused");

        // instant unpause via timelock exemption — NO warp
        vm.prank(FUND_SAFE);
        tl.emergencyUnpause();
        assertFalse(IXaue(XAUE).paused(), "unpaused instantly");
    }

    function testEmergencyUnpause_onlyRole() public {
        vm.prank(FUND_SAFE);
        IXaue(XAUE).pause();
        // random caller cannot emergency-unpause
        vm.prank(address(0xBAD));
        vm.expectRevert();
        tl.emergencyUnpause();
    }
}
