# S0 判定树：从会话采集结果到 R1–R7 的最小修复动作

> 状态：本文是基于仓库源码/文档整理的**待执行判定树**；在工作区编写时未在 WSL/真机运行验证。
> 所有命令中的变量先按下面设置；`$S` 是 S0 会话目录（例如 `$REPORT_DIR/sessions/s0-20261222T...`）。

```bash
D=/workspace/UniXNU-okkbqvvp/diagnostics/launchd-dyld
export REPORT_DIR="$PWD/launchd-dyld-report"
export JOBS=6
export UNIXNU_UNIQUE_CHIP_ID=...     # 仅从本地 env/secret 读，不写入记录
S="$REPORT_DIR/sessions/<label>"     # S0 输出的单目录
```

## 0. 使用的采集字段（先读哪几个文件）

| 文件 | 关键字段/内容 | 用途 |
|---|---|---|
| `$S/summary.txt` | 汇总（repos/device/artifacts/A-static/boot） | 快速总览 |
| `$S/artifacts/artifacts-summary.json` | `quick_fields.kernel_sha256`、`kernel_args`、`ramdisk_bytes`、`root_uuids`、`trust_cache`、`config_xnu`、`xnu_inputs.notable_patches`、`warnings` | 判定 R1–R7 的主输入 |
| `$S/artifacts/dot-config-xnu.txt` | `CONFIG_XNU_OWNER_*`、`CONFIG_XNU_SHENG_PMGR`、`CONFIG_XNU_NATIVE_RAM_BLOCK` 等 | 判断 owner 链/PMGR/RamBlock 是否编入 |
| `$S/repos/repos-summary.txt` | 三个仓 `branch/head/dirty` | 判断是否在正确分支、是否有未提交改动 |
| `$S/device/fastboot-summary.json` | `unlocked`、`current_slot`、`partition_sizes`、`is_userspace` | 解锁/槽位/userdata 容量 |
| `$S/A-static/A0-source.env` | `SOURCE_CLASS=...` | 来源分类（UFS/dyld 主线 / pmgr-nub / clean main） |
| `$S/A-static/summary.txt` 与 `A0..A4-*` | A1 产物、A2 字符串/符号/UUID、A3 ADT/APSB、A4 生效补丁/trustcache | 判定与定位发射者 |
| `$S/boot/serial.log`、`$S/boot/checklog.txt` | R1–R7 命中行（仅 `--boot` 时） | 实测信号 |
| `$S/TO-RETURN.txt` | 需回传文件清单 | 无法本地判定时交给维护者 |

## 1. 判定树总览

```text
S0 结果
├─(G) 来源/可构建性检查失败？ ───────────────► 先切分支/确认镜像来源（R7 前置），不要在 clean main 上改 R1/R5
├─(1) root_match_volume_uuid 仍是 95B5AC16 或 APSB UUID ≠ 97A3EB1A/556915A0 ─► R2（先修，否则根卷都找不到）
├─(2) 根 UUID 正确，但无 OWNER_CACHE_MOUNT/STARTUP/UNION_SYSTEMOS 或 _native_owner_cache_*
│       或 kernel 编译了错误 cache UUID（默认 8846FE78） ──────────────► R1
├─(3) trust_cache 只有 a05cfb08/df0f60fd（缺 Cryptex1 501fa23c）或日志 AMFI/cs bad hash ─► R3
├─(4) kernel_args 含 A2 找不到解析点的参数（kona-publish-reverse/boot-progress/launchd_unsecure_cache） ─► R4
├─(5) 日志 mount[3] 66 / /private/var 缺失 / boot-manifest-hash 占位 / Data 卷未挂载 ─► R5
├─(6) probe14 free 页极低 / pmap/shared_region panic / OOM ────────────► R6
└─(7) `cache=0/0` 行存在但 A2 在 kernel/dyld cache 都找不到发射者或来源未知 ─► R7（先取证定位，无盲改）
```

> 判定顺序不是“可能性排序”，而是“依赖顺序”：R2/R1 未通之前，R3/R4/R5 的日志可能只是前一级失败的下游症状。先修上游，再重跑 S0 `--boot` 看下一层信号。

---

## G. 前置检查：镜像/源码来源与可构建性

**触发信号**
- `A-static/A0-source.env` 的 `SOURCE_CLASS` 以 `no UFS/dyld or PMGR pipeline signal` 开头；或
- `A-static/summary.txt` A0：`device_kona_ufs_nativeufs_lines=2309`、`device_kona_ufs_has_kona_publish_reverse=False`、`core_bindings_supports_KonaUfs=False`；或
- `artifacts-summary.json.quick_fields.kernel_sha256` 等于 clean-main 已知值：
  - `6d81256f71e7fe6bff58a7fcc078997406f6cccb6d67c7a5cff5090ab911210e`
  - `bb88552f4b650bdea43c2bc0b8d63e6e925bddbbddca35c0f4bcbb0a283c9a49`
  - `7d789dd8b17695b80565bc97a3bbfcdcc26217dd2630e17c146787aa0f30baf4`

**含义**：clean main 不能完成 `build kernel + build payload`（`docs-audit/remediation.md` §12）；若采集到的 kernel hash 是上述值，它不可能产出“launchd 已运行并退出 0”的镜像，先核对刷入的 `boot.img` 与采集的 `out/` 是否同一产物，并切换/确认构建分支。

**最小动作**：不改配置；在主仓/设备仓切到实际构建分支（UFS/dyld 主线或 feat/pmgr-nub）或让用户在正确分支重新采集 S0。必要时用 `S0-session-collect.sh --boot-image <实际刷入的 boot.img> --boot` 对齐镜像。

**重建**：无（先解决来源）。

---

## R2. 根卷 UUID / 根卷窗口不一致

**触发信号**
- `artifacts-summary.json.warnings` 含 `root_match_volume_uuid is the stale 95b5ac16 fragment` 或 `core OS profile [root].os_volume_uuid is stale`；或
- `root_uuids`：`board_toml_root_match_volume_uuid` / `core_profile_root_match_volume_uuid` / `core_profile_root.os_volume_uuid` 仍是 `95b5ac16-83b3-4a89-8368-6f44a0bd86d2`；或
- `A-static/A3` 的 APSB 扫描给出 OS UUID ≠ `97A3EB1A-5218-4936-BC85-9574EC2C8CC9`、SystemOS ≠ `556915A0-5005-4DE5-B3E4-6B489DBB4C1A`；或
- `boot/checklog.txt` R2 命中：`Waiting for signed UUID`、`root start failed`、`no valid root manifest`、窗口列表异常。

**最小改动**（只改设备仓的值，不复制进主仓）：
1. 编辑 `$DEVICE_DIR/board.toml`：
   - `[payload.adt] root_match_volume_uuid = "97a3eb1a-5218-4936-bc85-9574ec2c8cc9"`（或 B4/B5 实测的 OS UUID）；
   - 新增 `[root]` 覆盖（合并顺序 board 最后，覆盖 OS profile 的 `[root]`；对应 `scripts/unixnu/kernel.py` 的 `XNU_OWNER_ROOT_VOLUME_UUID` / `XNU_OWNER_CACHE_VOLUME_UUID`）：
     ```toml
     [root]
     os_volume_uuid = "97a3eb1a-5218-4936-bc85-9574ec2c8cc9"
     systemos_volume_uuid = "556915a0-5005-4de5-b3e4-6b489dbb4c1a"
     app_volume_uuid = "8846fe78-..."
     ```
     `app_volume_uuid` 仅当 profile/参考记录要求时填写，不要猜。
2. 若 APSB 扫描显示刷入的 `userdata` 真实 UUID 不是证据值：说明 userdata 镜像不对；需重建并在用户明确同意后重新刷入（S0 默认不 flash）：
   ```bash
   ./unixnu build userdata -D "$DEVICE_DIR" --os "$OS_PROFILE" --ipsw "$IPSW" --dry-run
   ./unixnu build userdata -D "$DEVICE_DIR" --os "$OS_PROFILE" --ipsw "$IPSW"
   ```

**重建命令**
```bash
# 仅 board.toml [payload.adt] 改了（内核里没有编译旧 UUID）：只重建 payload + bootimg
bash "$D/B-bisect.sh" build R2-rootuuid --execute \
  --uefi "$UEFI_DIR" --dtb "$DTB" --data-ramdisk "$SEED"

# 若 A2 在 kernel 里看到旧 UUID（例如 95B5AC16 或默认 8846FE78-2910-4297-AF97-D59BB6F8FC16）或改了 [root]：
# 需要内核重建（UUID macro 编译进 owner kernel）；先删 kern_exec.o 避免 stamp 漏掉变更
rm -f "$OUT_DIR/tree/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/bsd/DEVELOPMENT/kern_exec.o"
bash "$D/B-bisect.sh" build R2-rootuuid --execute --rebuild-kernel \
  --uefi "$UEFI_DIR" --dtb "$DTB" --data-ramdisk "$SEED"
```
（`B-bisect.sh build` 先跑 `unixnu kernel --data-ramdisk ...`，再 payload 与 bootimg；boot.img 在 `$REPORT_DIR/B/R2-rootuuid/boot.img`。）

**验证**
- 重跑 `S0-session-collect.sh --boot-image "$REPORT_DIR/B/R2-rootuuid/boot.img" --boot --capture-seconds 90`；
- 新会话 `artifacts-summary.json.root_uuids` 为 `97a3eb1a-...` 与 `556915a0-...`；`A-static/A3` ADT `root-matching` 含 `97A3EB1A-...`；`A-static/A2-kernel-uuids.txt` 不再出现旧 `95B5AC16`（若内核重编）。
- 日志不再停在 `Waiting for signed UUID 95B5AC16-...`；进入下一层判定。

**回滚**：`git -C "$DEVICE_DIR" diff -- board.toml`；恢复原值后重跑同样的 build 命令。若 `unixnu defconfig` 被运行过，注意 `.config` 的 `CONFIG_XNU_OWNER_DATA_VOLUME_UUID` 会丢失，需重跑 `kernel --data-ramdisk`（见 R5）。

---

## R1. SystemOS / cryptex 未按 dyld 可见方式挂载（owner cache/union 链缺失或 UUID 默认值错误）

**触发信号**（满足其一，且 R2 已处理）
- `artifacts-summary.json.config_xnu` 中 `CONFIG_XNU_OWNER_CACHE_MOUNT`、`CONFIG_XNU_OWNER_CACHE_STARTUP`、`CONFIG_XNU_OWNER_UNION_SYSTEMOS` 缺失或为 `not set` / `0`（当前 clean main 的 defconfig 就没有这些开关）；或
- `A-static/A2` 符号检查：`_native_owner_cache_stage`、`_native_owner_cache_status`、`_native_owner_cache_dyld_flags` 不存在；或
- `artifacts-summary.json.warnings` 含 `no systemos_volume_uuid ... falls back to sheng default 8846FE78-...`（`scripts/build-xnu-4k-baseline.sh` 生成 owner-data-volume.h 时的默认值 `8846FE78-2910-4297-AF97-D59BB6F8FC16`（约 :450）），或 A2 kernel UUID 字符串只有 sheng 的 `8846FE78`/`04769D26`；或
- `boot/checklog.txt` R1 命中：`shared_region`、`not on process' root volume`、`scdir`、`cache=0/0`，且没有 AMFI/CS 拒绝。

**最小改动**（前提：G 检查通过，分支有 KonaUfs/PMGR 存储发布和 owner 补丁；否则先切分支）
1. 在 `$DEVICE_DIR/board.toml` 加 `[root]`（同 R2：`os_volume_uuid` + `systemos_volume_uuid = "556915a0-5005-4de5-b3e4-6b489dbb4c1a"`）。这会把 `XNU_OWNER_CACHE_VOLUME_UUID` 从 sheng 默认值改为 20F66 SystemOS UUID。
2. 在 `$DEVICE_DIR/configs/instantnoodlep_defconfig` 按 `scripts/build-xnu-4k-baseline.sh` 的校验链开启（**只开启该分支已有前置的组合；先对照 `dot-config-xnu.txt` 和分支 defconfig**）：
   ```ini
   CONFIG_XNU_OWNER_ROOT_AUDIT=y
   CONFIG_XNU_OWNER_ROOT_TRUST=y
   CONFIG_XNU_VERIFIED_ROOT_PROBE=y
   CONFIG_XNU_OWNER_CACHE_MOUNT=y
   CONFIG_XNU_OWNER_CACHE_STARTUP=y
   CONFIG_XNU_OWNER_UNION_SYSTEMOS=y
   # 与 UNION_SYSTEMOS 互斥，保持关闭：CONFIG_XNU_OWNER_CRYPTEX_FILES 不为 y
   ```
   依赖校验（见 `scripts/build-xnu-4k-baseline.sh:288-300, 395-452, 520-560`）：
   - `OWNER_CACHE_MOUNT=1` 要求 `OWNER_ROOT_TRUST=1`；
   - `OWNER_ROOT_TRUST=1` 要求 `OWNER_ROOT_AUDIT=1` 且 `XNU_NATIVE_VIRTIO_BLOCK=1` 或 `XNU_SOURCE_STORAGE=1`；
   - `OWNER_ROOT_AUDIT=1` 要求 `OWNER_ROOT_PROBE=1` 或 `XNU_SOURCE_STORAGE=1`；
   - `OWNER_ROOT_PROBE=1` 要求已满足的 `CONFIG_XNU_SOURCE_CORECRYPTO14=y` 与 `CONFIG_XNU_CRYPTO_BOOTSTRAP="prelinked"`（`ios.config` 已有）；
   - `OWNER_CACHE_STARTUP=1` 要求 `OWNER_CACHE_MOUNT=1`；
   - `OWNER_UNION_SYSTEMOS=1` 要求 `OWNER_CACHE_STARTUP=1` 且 `OWNER_CRYPTEX_FILES=0`。
   - **不要**在 20F66 上直接开 `CONFIG_XNU_OWNER_CACHE_CARRIER=y`：`patches/xnu/offline-owner-cache-carrier.patch:17-18` 硬编码了 sheng 的 `04769D26-...`/`8846FE78-...`，会拒绝本板 SystemOS；除非同时把该设备的 UUID 适配进补丁（超出本次最小改动）。

**重建命令**
```bash
# 1) 重新生成 .config（会丢掉 bind_seed 写入的 CONFIG_XNU_OWNER_DATA_VOLUME_UUID，随后必须带 --data-ramdisk）
./unixnu defconfig -D "$DEVICE_DIR" --os "$OS_PROFILE" instantnoodlep

# 2) 内核 + payload + bootimg（先删 bsd_init.o/kern_exec.o 或让 stamp 自动失效；这里保守删 kern_exec.o）
rm -f "$OUT_DIR/tree/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/bsd/DEVELOPMENT/kern_exec.o"
bash "$D/B-bisect.sh" build R1-union --execute --rebuild-kernel \
  --uefi "$UEFI_DIR" --dtb "$DTB" --data-ramdisk "$SEED"
```
（若只想先做最小对照，可保持 `CONFIG_XNU_OWNER_UNION_SYSTEMOS` 关闭、只开 `CACHE_MOUNT`+`CACHE_STARTUP`，看 `DYLD_SHARED_CACHE_DIR` preboot 路径是否可见；再决定是否切 union。）

**验证**
- 新 S0：`artifacts-summary.json.config_xnu` 中上述开关= y；`A-static/A2-kernel-symbols.txt` 出现 `_native_owner_cache_stage/_status/_dyld_flags`；`A-static/A2-kernel-uuids.txt` 含 `556915A0-...`（或 `97A3EB1A-...`）而不是只有 sheng UUID。
- `boot/checklog.txt` R1 命中减少/消失；日志出现 SystemOS 挂载/共享缓存加载相关行；launchd 不再因 cache=0/0 立即退出。

**回滚**：还原 `board.toml` 的 `[root]` 与 defconfig 行，重跑 `defconfig` + build 命令；注意保留原 `SEED` 绑定（带上 `--data-ramdisk`）。

---

## R3. 共享缓存 / 代码签名认证失败（trust cache 缺 Cryptex1、4 KiB CS、AMFI）

**触发信号**
- `artifacts-summary.json.trust_cache.payload_sha256` 为 `a05cfb08...`（OS raw trst）或 `df0f60fd...`（Static），不是 `501fa23c...`（Cryptex1,SystemTrustCache），也不是 owner bundle 哈希；或 `warnings` 含 `trust entries may be missing`；或
- `boot/checklog.txt` R3 命中：`AMFI`、`CS_VALIDATE`、`EBADEXEC`、`bad hash`、`code signature`、`_cs_native4k`；或
- `B-bisect.sh build ... --kernel-arg cs_debug=1` 后出现 `cs_validate`/`bad hash` 失败。

**最小改动**
1. **缺 Cryptex1 trust cache（`501fa23c…`）**：走官方 runtime 路径生成 owner trust bundle，而不是手工塞单个文件：
   - 确认 `profiles/os/ios-16.5-20F66/profile.toml` `[payload.runtime]` 的 `trust_components = ["StaticTrustCache", "Cryptex1,SystemTrustCache"]`（当前文件已有，见 `:158`）；
   - 确认 `$IPSW` 可用（`S0` 的 `IPSW` 路径）；用 `unixnu build payload`（会触发 `runtime.prepare` → `scripts/bundle-ipsw-trust.py` 生成 owner trust bundle 并写入 payload），**不要**只用裸 `unixnu payload --trust-cache <单文件>`（本快照 `payload.py:fileset_trustcache` 只接受单个 Apple v2 cache，`--owner-trust-cache` 也只跳过白名单，仍是单 cache 转换；若分支的 `payload.py` 支持 bundle 则按其支持方式使用）。
   ```bash
   # 先确认 IPSW 与 profile [payload.runtime] 状态（只读）
   ls -l "$IPSW"
   ./unixnu build payload -D "$DEVICE_DIR" --os "$OS_PROFILE" --uefi "$UEFI_DIR" \
     --kernel "$OUT_DIR/kernel/kernel.macho" --data-ramdisk "$SEED"
   ./unixnu bootimg -D "$DEVICE_DIR" --os "$OS_PROFILE" --uefi "$UEFI_DIR" \
     --dtb "$DTB" --ramdisk "$OUT_DIR/payload/payload.img" -o "$REPORT_DIR/B/R3-trust/boot.img"
   ```
   若分支 payload 不支持 bundle 并报 `neither IMG4-wrapped nor raw Apple v2 cache`：这是工具链缺口，不改板级文件；改用分支自带的 owner trust cache 方式（记录在会话记录里），或把 `--owner-trust-cache` bundle 交给能接受它的分支。
2. **AMFI / 4 KiB CS hash 认证（`EBADEXEC`/`bad hash`）**：
   - 先做**仅诊断**对照：`bash "$D/B-bisect.sh" build R3-amfi --execute --diag-amfi --diagnostic` + 抓日志（会重编内核并启用 `UNIXNU_DIAGNOSTIC_AMFI=1`）；
   - 若 AMFI 绕过能越过且说明是签名/哈希校验问题：**不要**把绕过作为最终修复；最小永久动作是保留 `cs_debug=1` 取证，并在对应分支修 `native-4k-signature-hash-cache`/trust cache 条目（内核补丁/组件仓），设备仓不改。
   - 若 `cs_debug` 显示是某个具体 blobs 校验失败，记录该 file/hash 行后再决定是否需要新增 trust cache 条目（回到 R3.1）。

**验证**
- 新 S0：`artifacts-summary.json.trust_cache` 的 `payload_sha256`/`payload_fileset_sha256` 变化，`known_labels` 不再只有 OS/Static；`boot/checklog.txt` R3 命中消失；launchd 不再立即 exit 0。

**回滚**：`git -C "$DEVICE_DIR" diff`；重建前记录原 `trust_cache_sha256` 到会话记录。

---

## R4. 启动参数缺失/惰性或不匹配

**触发信号**
- `artifacts-summary.json.quick_fields.kernel_args` 含以下之一，且 `A-static/A2-kernel-related-strings.txt` **没有**对应解析字符串：
  - `kona-publish-reverse=1`（当前 workspace `NativeUfs.cpp` 2309 行无该解析点）；
  - `boot-progress=1`（当前 8796 arch series 无 `zzz-boot-progress.patch`，除非常用分支已带）；
  - `launchd_unsecure_cache=1`（两仓当前源码都无解析点，仅 nx769j 等其他设备记录出现）；
  - `kona-cryptex-mount=1`（remediation C3 已列为删除的无效参数）。
- 或 `A-static/A4` `.config`/defconfig 与 `kernel_args` 不一致（例如 `native-ufs-root=1` 但无 `_sheng_pmgr_run`）。

**最小改动**：编辑 `$DEVICE_DIR/board.toml` 的 `[payload] kernel_args` 列表，删掉 A2 证明无解析点的参数；不要用 `B-bisect.sh --kernel-arg` 删除（它只替换同名参数），可用它做单参数对照。
- 仅在 A2 找到对应解析点/符号且分支需要时，才保留或加入：
  - `boot-progress=2`：要求内核含 `boot-progress` 字符串且有 `zzz-boot-progress.patch` 编译（当前 clean main 没有）；
  - `launchd_unsecure_cache=1`：仅 A2 在 kernel 找到该字符串时测试；
  - `kona-publish-reverse=1`：仅 A2 找到该解析点时保留。

**重建命令**（只需 payload + bootimg，无需重编内核）
```bash
bash "$D/B-bisect.sh" build R4-args --execute \
  --uefi "$UEFI_DIR" --dtb "$DTB" --data-ramdisk "$SEED"
```

**验证**
- 新 S0 `quick_fields.kernel_args` 与 `artifacts/unixnu.toml` 一致；若加了 `boot-progress=2`，`boot/checklog.txt`/画面出现进度页或对应检查点（无解析点则页面不变，不应强求）；
- 参数清理本身可能不改变 `cache=0/0`（它只是消除误导），随后按 R1/R3 继续。

**回滚**：还原 `board.toml` 列表并重建 payload+bootimg。

---

## R5. Data 卷 / launchd 早期任务（mount 66、`/private/var`、`boot-manifest-hash`、Data seed UUID）

**触发信号**
- `boot/checklog.txt` R5 命中：`mount[3]`、`mount -P 1` 退出 66、`boot-manifest-hash`、`/private/var`；或
- `artifacts-summary.json.config_xnu`：`CONFIG_XNU_OWNER_DATA_MOUNT` / `CONFIG_XNU_OWNER_BOOT_MANIFEST` / `CONFIG_XNU_NATIVE_RAM_BLOCK` 缺失或非 y；或
- `runtime_inputs.data_volume_uuid` 与 Data seed 的 APFS UUID 不一致（`artifacts/data.dbr.json` 的 `volume_uuid`），或 `runtime_inputs.data_volume_uuid` 为空。

**最小改动**
1. **只是 UUID 不匹配 / 已开启 Data mount**（按 `profiles/os/ios-16.5-20F66/DATA-UUID-REBUILD.md` §A）：
   - 不要先跑 `./unixnu defconfig`（它会重写 `.config` 丢失 `CONFIG_XNU_OWNER_DATA_VOLUME_UUID`，导致 `runtime Data requires exactly one CONFIG_XNU_OWNER_DATA_VOLUME_UUID`）；
   - 删除 `kern_exec.o` 防止 stamp 漏掉 UUID 变更，然后带 `--data-ramdisk` 重编：
   ```bash
   rm -f "$OUT_DIR/tree/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/bsd/DEVELOPMENT/kern_exec.o"
   ./unixnu build kernel -D "$DEVICE_DIR" --os "$OS_PROFILE" --uefi "$UEFI_DIR" --data-ramdisk "$SEED"
   ./unixnu build payload -D "$DEVICE_DIR" --os "$OS_PROFILE" --uefi "$UEFI_DIR" --data-ramdisk "$SEED"
   ./unixnu bootimg -D "$DEVICE_DIR" --os "$OS_PROFILE" --uefi "$UEFI_DIR" \
     --dtb "$DTB" --ramdisk "$OUT_DIR/payload/payload.img" -o "$REPORT_DIR/B/R5-data/boot.img"
   ```
2. **Data mount 尚未编译（`OWNER_DATA_MOUNT=0`，当前里程碑默认关闭，见 DATA-UUID-REBUILD §E）**：
   - 这是 bring-up 决策而非单纯 UUID swap（§C：需要 `OWNER_BOOT_MANIFEST` 前置链 + `NATIVE_RAM_BLOCK` 组件/驱动 + payload packed Data seed 接线）；
   - 若决定开启，在设备仓 defconfig 加：
     ```ini
     CONFIG_XNU_OWNER_BOOT_MANIFEST=y
     CONFIG_XNU_OWNER_DATA_MOUNT=y
     CONFIG_XNU_NATIVE_RAM_BLOCK=y
     CONFIG_XNU_OWNER_DATA_VOLUME_UUID="00000000-0000-0000-0000-000000000000"  # 占位已存在于当前 defconfig，bind_seed 会替换
     ```
     并满足 `OWNER_DATA_MOUNT` → `OWNER_BOOT_MANIFEST` → `OWNER_CACHE_STARTUP` → ... 的依赖链（`build-xnu-4k-baseline.sh:398-408`）。随后 `./unixnu defconfig ...` 并走上面 kernel/payload 命令。
   - 若没有有效 Data seed：按 profile 的 `[payload.runtime]` 用首次安装生成 seed（`--init-data` 需与 kernel 构建同一命令，`runtime.py:63-67`），或继续使用已有 `--data-ramdisk "$SEED"`；先 `--dry-run` 检查 IPSW/分区容量。
3. **`boot-manifest-hash` 占位**：ADT 里的 48×`a5` 是占位，不是手改 ADT 的值；只有编译 `offline-owner-boot-manifest.patch`（`OWNER_BOOT_MANIFEST=1` + 发布链）时内核才发布真实 manifest。若 chain 未开，不要手工改 `profile.toml` 的 `bytes` 占位。

**验证**：新 S0 `config_xnu` 中相应开关=y；`runtime_inputs.data_volume_uuid` 与 `data.dbr.json.volume_uuid` 一致；日志不再出现 `/private/var` 缺失或 `mount[3]` 66；`boot-manifest-hash` 相关失败消失。

**回滚**：恢复 defconfig `[payload] runtime` 与 seed；注意重建前保留原 `kern_exec.o` 对应 `.config` 记录（会话目录有副本）。

---

## R6. 内存映射 / shared region（4 KiB ABI、内存窗口、OOM）

**触发信号**
- `boot/checklog.txt` R6 命中：`vm_page_free` 很低、`jetsam`、`out of memory`、`panic.*alloc`、`pmap`、`shared region`；或
- `B-bisect.sh build ... --kernel-arg native-ufs-probe=14`（或 `=13`）的 panic 显示 `free=` 接近 0，或 `max_mem/available` 与预期 4 GiB 不符；或
- `A-static/A2` 显示 `_shared_region_map*` 相关 panic 文本（stall/panic）。

**最小改动**
1. 先核对 ADT 内存窗口与设备树/板级配置是否一致：`$DEVICE_DIR/board.toml` 的 `[payload.adt] owned_memory_size = "0x100000000"`、`owned_memory_outside_ranges`，以及设备 DTS 的 memory 节点（`drivers/KonaUfs/...` 不涉及；看 `dts/instantnoodlep.dts`）。只有确证不一致时才改 `board.toml [payload.adt]` 数值；`owned_memory_outside_ranges` 依赖分支的 `window-outside-memory-adoption.patch`（先在 A2 字符串/符号确认存在），不要凭空加 `memory-outside=` 参数。
2. 若只改了 ADT 字段，重建 payload+bootimg 即可（复用 `B-bisect.sh build R6-mem --execute`）。
3. 若 probe 14 显示 free 页充足但 panic 在 `pmap`/`shared_region`/`kmem_alloc`：属于 4 KiB 内核映射/ABI 问题（`native-4k-user-abi.patch`、`native-4k-signature-hash-cache.patch` 所在内核层），设备仓不改内存大小；保留 `cs_debug=1`、`debug=0x14e`、`native-ufs-probe=14` 证据，在对应内核补丁/组件修复。
4. 不要因为“3 GB dyld 缓存”就盲加内存参数：`native-4k-signature-hash-cache.patch` 的整文件校验是分块读（`1 MiB` 临时缓冲）且 `IO_NOCACHE`，是否耗尽内存以 probe 14 的 `free` 值为准。

**验证**：probe 14 `free` 不再接近 0；日志通过 `pmap`/早期内核到 `load_init_program`；`cache=0/0` 若仍存在再回到 R1/R3。

**回滚**：恢复 `board.toml [payload.adt]` 原值并重建 payload+bootimg。

---

## R7. 日志语义/来源未知（`cache=0/0` 发射者未定位）

**触发信号**
- `A-static/A2-kernel-cache-strings.txt` 为空、无 `DYLD_CACHE` 扫描结果或 `A-static/summary.txt` 的 A2 结论为“两处都无命中”；或
- `boot/checklog.txt` 出现 `cache=0/0`/`launchd exited 0`，但 R1–R6 所需字段都正常或相互矛盾；或
- `SOURCE_CLASS` 仍为 `unclassified/mixed` / 镜像来源不明。

**最小动作**（**无代码盲改**）：
1. 重新采集并确保带以下证据：
   ```bash
   # 需要内核二进制作字符串/符号定位时
   bash "$D/S0-session-collect.sh" --label s0-r7 --copy-kernel --boot --capture-seconds 120
   # 若已有解出的 dyld cache 路径，供 A2 扫描（在运行 S0 或 A-static 时导出）
   export DYLD_CACHE=/path/to/dyld_shared_cache_arm64e
   ```
2. 在本地分支源码搜 `grep -rn "cache=" "$UNIXNU_DIR" "$DEVICE_DIR" --include=*.patch --include=*.cpp --include=*.py --include=*.c`（包括未提交修改）确认是否分支诊断 print；
3. 用 `A-static/A2-kernel-uuids.txt`、`A2-kernel-symbols.txt`、`A2-kernel-markers.txt` 与 `DYLD_CACHE` 字符串判断发射者：
   - 命中 kernel 字符串 → 是分支/本地诊断补丁，按该 print 的计数语义并入 R1/R3；
   - 命中 dyld cache 或用户态二进制 → 按 R1/R3 处理；
   - 仍无命中 → 回传 `TO-RETURN.txt` 清单 + `kernel.macho`（见下）。

**回传（当无法本地定位）**：按 `$S/TO-RETURN.txt` 打包，至少包含 `summary.txt`、`artifacts/artifacts-summary.json`、`artifacts/*.json`、`repos/*.txt`、`A-static/summary.txt`、`A-static/A2-*`、`boot/serial.log`；如果 `A2` 没拿到 kernel，再加 `artifacts/kernel.macho`（`--copy-kernel`）。

**重建**：无。

---

## 2. 重建命令速查（所有 R 共用）

### 2.1 只改 ADT/参数/trust（不动内核）
```bash
bash "$D/B-bisect.sh" build <LABEL> --execute \
  --uefi "$UEFI_DIR" --dtb "$DTB" --data-ramdisk "$SEED"
# 产物: $REPORT_DIR/B/<LABEL>/boot.img
```
等价直接命令：
```bash
./unixnu payload -D "$DEVICE_DIR" --os "$OS_PROFILE" --uefi "$UEFI_DIR" \
  --kernel "$OUT_DIR/kernel/kernel.macho" --trust-cache "$TRUST_CACHE" --data-ramdisk "$SEED"
./unixnu bootimg -D "$DEVICE_DIR" --os "$OS_PROFILE" --uefi "$UEFI_DIR" \
  --dtb "$DTB" --ramdisk "$OUT_DIR/payload/payload.img" -o "$REPORT_DIR/B/<LABEL>/boot.img"
```
（若改的是 `[payload.runtime]` 信任 bundle/seed 相关并由 runtime 生成，用 `./unixnu build payload ... --data-ramdisk "$SEED"` 以触发 `runtime.prepare`。）

### 2.2 改了 defconfig / 内核宏 / UUID 编译进内核
```bash
# 仅在 defconfig 变化时需要 defconfig；它会重置 .config（含 Data UUID 行），随后必须带 --data-ramdisk
./unixnu defconfig -D "$DEVICE_DIR" --os "$OS_PROFILE" instantnoodlep
rm -f "$OUT_DIR/tree/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/bsd/DEVELOPMENT/kern_exec.o"
bash "$D/B-bisect.sh" build <LABEL> --execute --rebuild-kernel \
  --uefi "$UEFI_DIR" --dtb "$DTB" --data-ramdisk "$SEED"
```
`B-bisect.sh build --rebuild-kernel` 现在的命令顺序为 `unixnu kernel --data-ramdisk ...` → `unixnu payload ...` → `unixnu bootimg ...`。

### 2.3 上机启动验证（显式 `--boot`，不 flash、不 reboot）
```bash
# 把新 boot.img 启动到 RAM 并抓串口；S0 会同时保存 boot/boot-cmd.txt、boot/serial.log、boot/checklog.txt
bash "$D/S0-session-collect.sh" --label s0-<LABEL>-boot \
  --boot-image "$REPORT_DIR/B/<LABEL>/boot.img" --boot --capture-seconds 90
```
S0 默认（无 `--boot`）只做只读采集，不运行 `fastboot flash/reboot/set_active/erase/format/oem`。

### 2.4 每次修复后的判定循环
1. 记录变更（单变量）与回滚点：`git -C "$DEVICE_DIR" diff`、`git -C "$UNIXNU_DIR" diff`。
2. 重建并保留 `boot.img`、`payload.json`、`boot.json`、`kernel.json`。
3. `S0 --boot-image ... --boot` 重新采集；先看 `boot/checklog.txt` 的 R 命中是否下移，再按新字段进入下一节点。
4. 若命中互相矛盾或仍无发射者：停，按 R7 `TO-RETURN.txt` 回传，不继续叠加改动。

## 3. 明确不要做的事

- 不要在 `SOURCE_CLASS=no UFS/dyld or PMGR pipeline signal`（clean main / 未知来源）上直接启用 R1/R5 的配置并当作修复；先确认分支与镜像来源。
- 不要把 `UNIXNU_DIAGNOSTIC_AMFI=1` / `amfi_get_out_of_my_way=1` / `kona-allow-unverified=1` / `kona-cs-attach-nocheck=1` 作为最终交付修复；它们只是诊断对照，且后两者在 clean main/pmgr-nub 可能无解析点。
- 不要在 20F66 上打开 `CONFIG_XNU_OWNER_CACHE_CARRIER=y`（补丁硬编码 sheng UUID），也不要直接手改 profile 里的 `boot-manifest-hash` 占位字节。
- 不要在没有 `probe 14`/`A2` 证据时改 `owned_memory_size` 或添加未知启动参数（如 `launchd_unsecure_cache=1`、`memory-outside=...`）。
- 不要把 `fastboot flash`/`reboot` 纳入自动流程；需要烧写 userdata 或刷槽位时由用户显式执行，并先保存当前镜像/日志。
