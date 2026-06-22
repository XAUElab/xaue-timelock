# 时间锁升级操作文档（SOP）

> 时间锁启用后，**所有** XAUE / Oracle 的升级、参数变更、角色授权都必须走
> `schedule → 等 minDelay → execute`。本文给出精确命令与范例。
> 启用前的角色迁移见 [`MIGRATION_RUNBOOK.md`](MIGRATION_RUNBOOK.md)。

## 适用对象
- 🔒 走时间锁：XAUE/Oracle 的 `upgradeToAndCall`（升级）、`DEFAULT_ADMIN_ROLE` 下的所有 setter（`setOracle`/`setVault`/`setMin*`/`grantRole`/`revokeRole` 等）。
- 🚫 不走时间锁（即时，照常直接调）：Oracle `updateRate`(NAV_UPDATER)、XAUE `pause`(EMERGENCY_GUARDIAN)、`approveRedemption`/`rejectRedemption`(REDEMPTION_APPROVER)、白名单/黑名单(MANAGER)。

## 前置
- `XaueTimelock` 已持有目标合约的 `DEFAULT_ADMIN_ROLE` + `UPGRADER_ROLE`，旧直接持有者已撤销（见 runbook）。
- 你（Safe）持 `PROPOSER_ROLE`+`CANCELLER_ROLE`+`EXECUTOR_ROLE`。
- `minDelay`：**主网 = 86400 (24h)**；测试网演练用 120s。

## 地址（Sepolia 演练栈）
| | 地址 |
|---|---|
| XaueTimelock | `0x2f3c172B4B0edbDD5B4DE4b812649E7B2E6bc1b7`（drill, minDelay=120s） |
| XAUE 代理 | `0x904F3aE26E9f3e84eBb5369B5B782caF52facD65` |
| NAV Oracle | `0xD386FDF5eDBC6A852B7eF654f52F3056CF67d4b5` |
| Safe（演练=部署人 EOA） | `0xe8cCd93C02eE84A158ada3D841FCAdD8436b8414` |

> 主网：XAUE `0xd5D6840e…`、Oracle `0x0618BD11…`、Safe `0x3dB9A4DD…`。

---

## 标准流程（以"升级 XAUE 到新 impl"为例）

设 `$TL` = 时间锁，`$TARGET` = XAUE 代理，`$NEWIMPL` = 新实现地址，`$PK` = Safe 签名。

### 1. 构造 calldata（目标合约要执行的调用）
```bash
# 升级： upgradeToAndCall(newImpl, initData)；纯切 impl 时 initData = 0x
DATA=$(cast calldata 'upgradeToAndCall(address,bytes)' $NEWIMPL 0x)

# 参数变更示例： Oracle.setMinUpdateInterval(86400)
# DATA=$(cast calldata 'setMinUpdateInterval(uint256)' 86400)
# 角色授权示例： XAUE.grantRole(role, account)
# DATA=$(cast calldata 'grantRole(bytes32,address)' $ROLE $ACCOUNT)
```

### 2. schedule（登记，启动 24h 倒计时）
```bash
SALT=0x0000000000000000000000000000000000000000000000000000000000000001   # 每笔唯一
ZERO=0x0000000000000000000000000000000000000000000000000000000000000000   # predecessor=无依赖
cast send $TL 'schedule(address,uint256,bytes,bytes32,bytes32,uint256)' \
  $TARGET 0 $DATA $ZERO $SALT 86400 \
  --private-key $PK --rpc-url $RPC
```
- 第 2 参 `value=0`（不带 ETH）；第 6 参 `delay` 必须 ≥ `minDelay`。
- 记下操作 id（用于查询/取消）：
```bash
OPID=$(cast call $TL 'hashOperation(address,uint256,bytes,bytes32,bytes32)(bytes32)' \
  $TARGET 0 $DATA $ZERO $SALT --rpc-url $RPC)
```

### 3. 等待 + 查询
```bash
cast call $TL 'isOperationPending(bytes32)(bool)' $OPID --rpc-url $RPC   # 已登记未执行
cast call $TL 'isOperationReady(bytes32)(bool)'   $OPID --rpc-url $RPC   # 到期可执行
cast call $TL 'getTimestamp(bytes32)(uint256)'    $OPID --rpc-url $RPC   # 最早可执行时间
```
> 主网必须真实等满 24h；倒计时期间任何人可在链上观察这笔待执行操作。

### 4. execute（到期后真正执行）
```bash
cast send $TL 'execute(address,uint256,bytes,bytes32,bytes32)' \
  $TARGET 0 $DATA $ZERO $SALT \
  --private-key $PK --rpc-url $RPC
# 校验： cast implementation $TARGET 应等于 $NEWIMPL
```
> ⚠️ execute 的 5 个参数（target/value/data/predecessor/salt）必须与 schedule **完全一致**，否则 id 不匹配、revert。

### 取消（倒计时内反悔）
```bash
cast send $TL 'cancel(bytes32)' $OPID --private-key $PK --rpc-url $RPC   # 需 CANCELLER_ROLE
```

---

## 注意事项
- **salt 唯一**：同一 (target,value,data,predecessor) 复用 salt 会撞已存在的操作 → revert。每笔换 salt。
- **predecessor**：需要"先 A 后 B"时，把 B 的 predecessor 设为 A 的 id；无依赖填 `0x0`。
- **批量**：多笔一起走用 `scheduleBatch`/`executeBatch`（数组参数），同一延时原子执行。
- **改 minDelay / 重配时间锁角色**：也得经时间锁自己调度（`TL.updateDelay` / `grantRole`，target=$TL）。
- **⚠️ unpause 的取舍**：`unpause` 归 `DEFAULT_ADMIN_ROLE`，被纳入时间锁后，紧急 `pause`（即时）之后的 `unpause` 需走 24h。若要求 pause 后能快速恢复，需在主网启用前决策（见 UPGRADE_REQUESTS.md UR-001 待确认项 b）。`pause` 本身不受影响、仍即时。

---

## 测试网演练记录（2026-06-22, Sepolia, minDelay=120s）— ✅ 全过

完整跑通 runbook 全链路：

1. **部署** `XaueTimelock 0x2f3c172B4B0edbDD5B4DE4b812649E7B2E6bc1b7`（proposer=executor=部署人，minDelay=120）。
2. **授角色**：XAUE+Oracle 的 `DEFAULT_ADMIN`+`UPGRADER` 授予时间锁 → 4 个 `hasRole(role, TL)` 全 `true`。
3. **schedule 升级**：`schedule(XAUE, upgradeToAndCall(0xF603c556…), delay=120)`，op id `0x9d7eaef4…`；`isOperationReady=false`。
4. **提前 execute 被拒** ✓（not ready）。
5. **等满 120s → execute 成功** ✓：`XAUE impl` 由 `0x10Ce08D1…` 切到 **`0xF603c556…`**，`isOperationDone=true`。→ 证明升级确实经时间锁生效。
6. **撤销**部署人 `DEFAULT_ADMIN`+`UPGRADER`（两合约）→ 部署人 `hasRole` 全 `false`。
7. **绕过失败** ✓：撤销后部署人**直接** `upgradeToAndCall` 和 `setMinRedeemShares` 均 **revert**（AccessControl）。
8. **即时角色未受影响** ✓：部署人的 `MANAGER`/`EMERGENCY_GUARDIAN`(XAUE)、`NAV_UPDATER`(Oracle) 仍 `true`。

**结论**：UR-001 时间锁方案（外部 TimelockController + 选择性角色迁移）在真实代理上验证可行；升级/admin 强制 24h，运营/应急保持即时。主网照此 runbook 执行，仅 `minDelay` 换 86400、proposer/executor 换正式 Safe。

> 演练后 Sepolia 栈现状：XAUE/Oracle 的 `DEFAULT_ADMIN`+`UPGRADER` **仅由时间锁 `0x2f3c172B…`(120s) 持有**；如需恢复部署人即时 admin，经时间锁 `schedule grantRole → 等 → execute` 即可。
