# 迁移 Runbook — 启用 24h 时间锁（UR-001）

> 把 XAUE 与 NAV Oracle 的 `UPGRADER_ROLE` + `DEFAULT_ADMIN_ROLE` 迁移到 `XaueTimelock`，
> 使所有升级/admin 操作强制走 24h。**顺序错误会永久失去 admin —— 严格按步骤执行。**

## 0. 角色与地址

| | 主网 | 测试网 (Sepolia) |
|---|---|---|
| XAUE / FundToken | `0xd5D6840ed95F58FAf537865DcA15D5f99195F87a` | `0x904F3aE26E9f3e84eBb5369B5B782caF52facD65` |
| NAV Oracle | `0x0618BD112C396060d2b37B537b3d92e757644169` | `0xD386FDF5eDBC6A852B7eF654f52F3056CF67d4b5` |
| 当前 admin（proposer/executor 来源） | Fund Protocol Admin Safe `0x3dB9A4DD1BFF3494982D4A4b0191495E32DA5D30` | 部署人 EOA `0xe8cCd93C02eE84A158ada3D841FCAdD8436b8414`（代演 Safe） |
| XaueTimelock | 待部署 | 待部署 |

要迁移的角色（两个合约各两个）：`DEFAULT_ADMIN_ROLE`(=`0x00`) 与 `UPGRADER_ROLE`(=`keccak256("UPGRADER_ROLE")`)。

**保持即时、绝不迁移**：Oracle `NAV_UPDATER_ROLE`；XAUE `EMERGENCY_GUARDIAN_ROLE`(pause)、`REDEMPTION_APPROVER_ROLE`、`MANAGER_ROLE`。

## 1. 部署 timelock
```bash
export PROPOSER=<Safe>    # 主网=0x3dB9A4DD…；测试网=0xe8cCd93C…
export EXECUTOR=<Safe>    # 同上（限 Safe 执行）
export MIN_DELAY=86400
forge script script/Deploy.s.sol --rpc-url $RPC --private-key $PK --broadcast
# 记下 timelock 地址 => $TL
```
核验：`getMinDelay()==86400`；`hasRole(PROPOSER_ROLE, Safe)`、`hasRole(EXECUTOR_ROLE, Safe)`、`hasRole(CANCELLER_ROLE, Safe)` 均 true。

## 2. 授权（grant）—— 先授，务必先授
由当前 admin（Safe/部署人）对两个合约执行：
```
XAUE.grantRole(DEFAULT_ADMIN_ROLE, $TL)
XAUE.grantRole(UPGRADER_ROLE,      $TL)
Oracle.grantRole(DEFAULT_ADMIN_ROLE, $TL)
Oracle.grantRole(UPGRADER_ROLE,      $TL)
```
核验四个 `hasRole(role, $TL) == true` 后再继续。

## 3. 冒烟验证（撤销前，必须先确认 timelock 真的能管）
用 timelock 走一次完整流程（挑一个无害操作，如 Oracle `setMinUpdateInterval` 改成同值，或 XAUE `setMinRedeemShares` 同值）：
```
Safe -> TL.schedule(target, 0, calldata, 0, salt, 86400)
等 24h
Safe -> TL.execute(target, 0, calldata, 0, salt)   # 成功 => timelock 已能行使 admin
```
> 测试网可用 `vm.warp`/快进或直接等待；主网必须真实等 24h。**这一步通过，才说明撤销 Safe 后不会失去控制。**

## 4. 撤销（revoke）—— 最后一步，确认 step 3 通过后才做
从旧直接持有者（Safe/部署人）撤销同样四个角色：
```
XAUE.revokeRole(UPGRADER_ROLE,      <Safe>)
XAUE.revokeRole(DEFAULT_ADMIN_ROLE, <Safe>)
Oracle.revokeRole(UPGRADER_ROLE,      <Safe>)
Oracle.revokeRole(DEFAULT_ADMIN_ROLE, <Safe>)
```
> ⚠️ 合约有"最后一个 DEFAULT_ADMIN 不可撤"保护 —— 因 step 2 已把 admin 授予 timelock，故此处可安全撤销 Safe。**顺序必须是先 grant timelock（step 2）再 revoke Safe（step 4）。**

撤销后核验：`hasRole(DEFAULT_ADMIN_ROLE, Safe)==false`、`hasRole(UPGRADER_ROLE, Safe)==false`（两合约），且 Safe 直接调 `setOracle/upgradeToAndCall` 等应 **revert**（绕过已不可能）。即时角色仍在原持有者、`pause`/`updateRate` 仍可即时调。

## 5.（可选）放弃 timelock 的 bootstrap admin
若部署时给了 `ADMIN`（bootstrap），设置完成后 renounce，使只有"经 timelock 治理"才能改角色：
```
TL.renounceRole(TIMELOCK_ADMIN_ROLE / DEFAULT_ADMIN_ROLE, <deployer>)
```
（部署时 `ADMIN=0x0` 则无需此步。）

## 日常 SOP（启用后）
所有升级/admin 改动：
```
1) Safe: TL.schedule(target, 0, abi.encodeCall(...), 0, salt, 86400)
2) 等 ≥24h（期间任何人可观察；Safe 可 TL.cancel(id) 撤销）
3) Safe: TL.execute(target, 0, abi.encodeCall(...), 0, salt)
```
- **升级**：target=代理，calldata=`upgradeToAndCall(newImpl, data)`。
- **改参数 / 改 Oracle·Vault 地址 / 授角色**：target=XAUE 或 Oracle，calldata=对应 setter / `grantRole`。
- `id = TL.hashOperation(target, 0, calldata, 0, salt)`，用于 `cancel` 与状态查询。

## 回滚 / 应急
- 误调度：`TL.cancel(id)`（Safe 持 CANCELLER）。
- 紧急冻结：`pause` 不在锁内，guardian 即时可用，不受 24h 影响。
- 时间锁本身要改 `minDelay` 或重配角色：也得经 timelock 自己调度（24h）。

## 测试网演练清单
- [ ] 部署 timelock（PROPOSER=EXECUTOR=部署人 EOA）
- [ ] grant 四角色给 timelock（两合约）
- [ ] schedule→（快进/等）→execute 一个无害操作成功
- [ ] revoke 部署人四角色；确认部署人直接调 admin 失败
- [ ] 确认 `updateRate`/`pause` 仍即时
