# xaue-timelock

24h governance timelock (**UR-001**) for the Cobo Fund stack — **XAUE (CoboFundToken)** and the **NAV Oracle**.

This repo does **not** modify XAUE/Oracle source. Per the UR-001 assessment (and standard
industry practice — Compound/Uniswap/Aave all route upgrades through an external timelock), it
adds an OpenZeppelin **`TimelockController`** that *holds* the sensitive roles on the existing
UUPS + AccessControl contracts. Sensitive ops then become `schedule → wait 24h → execute`.

## What is gated (selective)

| Contract | Role → moved to timelock (24h) | Roles kept INSTANT (not moved) |
|---|---|---|
| **XAUE** (CoboFundToken) | `UPGRADER_ROLE`, `DEFAULT_ADMIN_ROLE` (setOracle/setVault/setMin*/授角色…) | `EMERGENCY_GUARDIAN_ROLE` (pause), `REDEMPTION_APPROVER_ROLE`, `MANAGER_ROLE` |
| **NAV Oracle** | `UPGRADER_ROLE`, `DEFAULT_ADMIN_ROLE` (setMaxAPR/护栏/授角色…) | `NAV_UPDATER_ROLE` (`updateRate`, 日级改价) |

> Rationale: upgrades and admin/param changes are rare + high-impact → 24h delay. Price
> updates, emergency pause, redemption approval, whitelist are operational/emergency → must
> stay instant (a 24h delay on NAV or pause would be harmful).

## Governance wiring

- **Proposer + Canceller** = Fund Protocol Admin Safe (`0x3dB9A4DD…` on mainnet).
- **Executor** = the Safe (closed execution; pass `EXECUTOR=0x0` only if you want open execution).
- `minDelay` = **86400 (24h)**, changeable later only via the timelock itself.

## Layout

```
src/XaueTimelock.sol      thin named wrapper over OZ TimelockController (no added logic)
script/Deploy.s.sol       deploy (MIN_DELAY / PROPOSER / EXECUTOR / ADMIN via env)
test/XaueTimelock.t.sol   schedule→wait→execute, cancel, min-delay, no-bypass, instant-ops
docs/MIGRATION_RUNBOOK.md  the careful role-migration steps + SOP (READ before mainnet)
```

## Build / test

```bash
forge install            # OZ v5.0.2 + forge-std (submodules)
forge build
forge test -vv
```

## Deploy

```bash
export PROPOSER=0x...         # the Safe (also becomes canceller)
export EXECUTOR=0x...         # the Safe (or 0x0 for open execution)
export MIN_DELAY=86400        # 24h (default)
forge script script/Deploy.s.sol --rpc-url $RPC_URL --private-key $PK --broadcast
```

**Deploying ≠ enabling.** The timelock only takes effect after you migrate roles — see
[`docs/MIGRATION_RUNBOOK.md`](docs/MIGRATION_RUNBOOK.md). The migration has a critical
ordering (grant timelock **before** revoking the Safe) or you can permanently lose admin.

## Status

- 2026-06-22: contract + deploy + tests done (6/6 green). Mainnet not yet deployed.
- Related: `../docs/UPGRADE_REQUESTS.md` (UR-001), `../docs/DEPLOYMENTS.md` (addresses),
  `../docs/UPGRADE_REVIEW_NOTE.md`.
