# IN2020（instantnoodlep）launchd exit 0 / dyld cache=0/0 —— 诊断脚本与命令说明

> 状态：**只做分析，未修改任何现有仓库代码**；本目录是在 `/workspace/UniXNU-okkbqvvp/diagnostics/launchd-dyld/` 新增的交付文件。
> 这些脚本是在云端工作区按仓库源码与文档编写的，**尚未在 WSL、QEMU 或真机上执行/验证**；文中所有“期望/结论”都是待实测判定的假设，不是已验证事实。

## 1. 先核对（工作区现状，供判断来源）

- 设备仓 [`UniXNU-instantnoodlep`](/workspace/UniXNU-instantnoodlep-m1pj1epr)（不是 -10-27）没有 `docs/checkpoint`，`porting.toml` 里没有 launchd/dyld/共享缓存记录，最新只到 `Root: the configured volume mounts and launchd starts` 这一目标句（`porting.toml:187`）。
- 两个仓里都搜不到 `cache=`、`launchd exit`、`cache=0/0` 这类字符串；`launchd_unsecure_cache`、`kona-cryptex-mount` 在两仓当前源码中也没有解析点（`docs-audit/remediation.md:46` 把 `kona-cryptex-mount` 列为已删除的无效参数；`launchd_unsecure_cache` 仅在 nx769j 等其他设备记录里出现）。所以“发射者是谁”必须先靠 A2 定位，不能假设。
- 本工作区的主仓（clean main，`audit/item14-clean`）与设备仓 main 都**不包含** UFS/dyld 主线或 PMGR 主线管线：
  - 设备仓 `board.toml:154` 注释引用 `NativeUfs.cpp:3956` 的 `kona-publish-reverse`，但工作区 `drivers/KonaUfs/NativeUfs.cpp` 只有 2309 行且无该参数解析点；
  - 设备仓 `patches/xnu/series` 只有两条 QcomXnuUsbDebug 补丁，没有 `zzz-*`/owner/union；
  - 主仓 `profiles/arch/arm64/patches/xnu-8796/series` 不含 `sheng-platform-power.patch`（补丁文件存在但不在序列里），`configs/instantnoodlep_defconfig` 也没开 `CONFIG_XNU_SHENG_PMGR`；
  - `scripts/build-virtio-mmio-bindings.py` 没有 `KonaUfs` 支持。
  - 与 `docs-audit/remediation.md` §12 一致：clean main 不能完成 `build kernel + build payload`，**不可能产出能进用户态的镜像**。
- 另有一个静态不一致：`board.toml:190`、主仓 `profiles/os/ios-16.5-20F66/profile.toml` 的 `root_match_volume_uuid` 仍是 `95b5ac16-…`，而设备仓 `porting.toml:169`、`PAYLOAD-INPUTS.md` 记录 20F66 OS 卷为 `97a3eb1a-5218-4936-bc85-9574ec2c8cc9`（`95b5ac16` 是 checksum 无效的 APSB 片段）。这是 R2 的直接检查点，A3 会对照。
- 两个可能来源都**不在**本工作区 checkout 中，只能从信号指纹上区分（见第 4 节）。

## 2. 文件清单

| 文件 | 作用 |
|---|---|
| `env.sh` | 共享路径解析（`UNIXNU_DIR`/`DEVICE_DIR`/`OUT_DIR`/`REPORT_DIR` 等）、工具探测与子模块空树检测；只读 |
| `A-static-checks.sh` | A. 静态判定：A0 源码/分支指纹、A1 产物 JSON 指纹、A2 `cache=` 发射者与内核符号、A3 根卷 UUID/ADT/APSB、A4 补丁序列/.config/trust cache |
| `C-qemu-repro.sh` | C. WSL QEMU 复现：`preflight` / `esp`（UniXNU 加载器冒烟）/ `fixture`（内核入口到 `_panic`）/ `slice-os`（切出 OS 窗口）/ `all` |
| `B-bisect.sh` | B. 真机二分工具：`args`、`snapshot`、`build`（dry-run 默认，`--execute` 才重建）、`capture`（WSL 串口抓取）、`checklog`（日志按 R1–R7 归类） |
| `B-steps-and-record-template.md` | B0–B14 步骤表（命令/期望/结论映射/两来源差异）与单次运行记录模板 |
| `S0-session-collect.sh` | S0 上机会话采集：设备 fastboot 状态、三个仓的 branch/HEAD/status/未提交改动、out 产物 JSON/哈希/关键字段、调用 A-static；默认不 flash/不 reboot，只有显式 `--boot` 才 `fastboot boot` |
| `S0-decision-tree.md` | 从 S0 采集结果到 R1–R7 的最小改动与重建命令判定树 |

所有脚本的输出只写到 `$REPORT_DIR`（默认 `$PWD/launchd-dyld-report`），不写入仓库；`C-qemu-repro.sh` 会在 `$REPORT_DIR/C-qemu/qemu-wrapper/` 建私有 QEMU 包装器来指向 AAVMF，不动系统目录。

## 3. 前置条件（WSL）

### 3.1 仓库与子模块

默认按用户 WSL 布局查找，可用环境变量覆盖：

```bash
export UNIXNU_DIR=/opt/UniXNU                         # 你的主仓 checkout
export DEVICE_DIR=/opt/in2020/UniXNU-instantnoodlep   # 板级仓（不是 -10-27）
export UEFI_DIR=/opt/in2020/uefi-instantnoodlep
export SOC_DIR=/opt/in2020/UniXNU-sm8250-common       # 第三个仓（feeds.toml 的 ../UniXNU-sm8250-common）
export REPORT_DIR="$PWD/launchd-dyld-report"          # 证据输出目录
```

`A-static-checks.sh` 只依赖主仓脚本与设备仓文件，不要求子模块已填充（缺子模块时 `unixnu status` 可能失败，脚本会记录并继续）。
`C-qemu-repro.sh` 需要主仓 `drivers/*`、`kits/*`、`package/Mu_Basecore` 子模块：

```bash
cd "$UNIXNU_DIR"
./unixnu fetch -D "$DEVICE_DIR" --os ios-16.5-20F66
# 或：git submodule update --init --recursive
```

`C-qemu-repro.sh preflight` 会列出仍为空（`git submodule status` 前缀 `-`）的子模块和缺失产物；`feeds.toml` 依赖的相邻仓 `UniXNU-sm8250-common` 若不在 `$UNIXNU_DIR/..` 或 `$DEVICE_DIR/..` 会给出警告。

### 3.2 Linux 工具链

```bash
# 若尚未安装 /opt/unixnu-linux：
sudo python3 "$UNIXNU_DIR/scripts/linux/setup-toolchain.py"
export PATH="/opt/unixnu-linux/bin:$PATH"   # 确保 xcrun/plutil/codesign/lzfse 等 shim 可见
# 通用：python3 >= 3.11、git、make、cmake/ninja、unifdef、LLVM+lld、Rust 1.98.0、mtools、dtc
```

### 3.3 QEMU / AAVMF（仅 C 需要）

```bash
sudo apt-get update
sudo apt-get install -y qemu-system-arm qemu-efi-aarch64 device-tree-compiler mtools
qemu-system-aarch64 --version
ls /usr/share/AAVMF/AAVMF_CODE.fd /usr/share/AAVMF/AAVMF_VARS.fd
```

`C-qemu-repro.sh` 自动按 `/usr/share/AAVMF/AAVMF_CODE.fd`（vars 同名）或 `/usr/share/edk2/aarch64/*` 查找；找不到可用 `AAVMF_CODE=... AAVMF_VARS=...` 指定。
注意：`probe-darwinboot-xnu.py` / `gdb-stop.py` 默认到 `qemu-system-aarch64` 同级的 `share/qemu/edk2-aarch64-code.fd` 找固件；`C-qemu-repro.sh` 用私有包装器 + symlink 解决，不改仓库也不改系统。

### 3.4 本地构建输入（B 的 `build` 模式需要）

- 导出 `UNIXNU_UNIQUE_CHIP_ID`（平台种子，只来自本地 secret；脚本只显示 `set/NOT SET`，不打印值）。
- `UNIXNU_UNIQUE_CHIP_ID`、`JOBS`、`UNIXNU_DIAGNOSTIC_AMFI` 在重建时按需设置；`B-bisect.sh` 不会把种子写进命令行或记录。
- 默认输入：`SEED=/opt/in2020/payload/data.dbr`、`DTB=/opt/in2020/data/partitions/fdt.dtb`、`IPSW=/mnt/c/Users/132/Downloads/iPhone10,3,iPhone10,6_16.5_20F66_Restore.ipsw`、`TRUST_CACHE`（不设则从主仓 `out/ipsw/20F66/*.trustcache` 找第一个）；均可用同名环境变量或选项覆盖。

## 4. 两个可能来源的判定信号

> 依据：设备仓 `docs-audit/remediation.md` §3/§10.1–10.2/§11/§12。注意这是“信号矩阵”，不是对用户镜像的断言。

| 信号 | UFS/dyld 主线（bring-up） | feat/pmgr-nub 分支 | clean main（本工作区） |
|---|---|---|---|
| 设备仓 `patches/xnu/series` | 预期含 `zzz-*`、owner/union/dyld 补丁（`remediation.md:3,331,471`） | 预期只保留 10 条，诊断/绕过补丁已移除（`:331`） | 只有 `QcomXnuUsbDebug` 两条 |
| 主仓 arch series / defconfig | 预期有 bring-up 线补丁与 KonaUfs 构建支持 | 预期含 `sheng-platform-power.patch`、`CONFIG_XNU_SHENG_PMGR=y` | 无 `sheng-platform-power` 于 series、defconfig 无 PMGR、bindings 无 KonaUfs |
| `NativeUfs.cpp` | 预期含 `kona-publish-reverse` 解析点，约 3900+ 行（`board.toml:154` 引用 `:3956`） | 可能不具备该解析点 | 2309 行、无 `kona-publish-reverse` |
| 内核符号 | 若开了 OWNER_* 预期有 `_native_owner_cache_*`；有 `_sheng_pmgr_run` | 预期有 `_sheng_pmgr_run`；`_native_owner_cache_*` 未知/可能无 | 无 `_sheng_pmgr_run`、无 owner cache/union |
| `payload.json.kernel_args` | 可能含 `kona-publish-reverse=1`，诊断构建可能带 `kona-allow-unverified`/`kona-cs-attach-nocheck`/`cs_debug`（`diagnostic.toml:19-21`） | 正式/诊断参数可能只含通用项；`kona-*` 绕过预期无解析点 | 正式 10 项含 `kona-publish-reverse=1` 但源码无解析点（R4 观察点） |
| trust cache | 分支是否支持多模块 `--owner-trust-cache` bundle（含 `501fa23c…` Cryptex1）待实测 | 未知 | 单 cache；`--owner-trust-cache` 只跳过白名单，仍走 `fileset_trustcache` 单 v2 cache 转换 |
| 能否产出用户态镜像 | 是（修复路径） | 是（PMGR 主线 + bring-up） | **否**：§12 明确 `build payload` 被 `check_native_root` 拒绝 |

A0 会输出 `source-classification` 并写入 `A-static/A0-source.env`；A1/A2/A4 再交叉校验（`kernel_sha256` 若命中 clean main 已知 hash `6d81256f…`/`bb88552f…`/`7d789dd8…` 则不是这两条 bring-up 分支的产物）。

## 5. A. 静态判定（WSL 直接执行）

```bash
D=/workspace/UniXNU-okkbqvvp/diagnostics/launchd-dyld    # 或你复制到的路径
export REPORT_DIR="$PWD/launchd-dyld-report"
bash "$D/A-static-checks.sh"            # 跑 A0..A4；也可只跑其中几步：bash "$D/A-static-checks.sh" A0 A2
```

| 步骤 | 命令（同上脚本内） | 期望输出 | 对应结论（R1–R7） |
|---|---|---|---|
| A0 源码指纹 | 自动；输出 `A-static/A0-source.env`、`summary.txt` | 仓库 HEAD/branch/dirty；arch/设备 series；KonaUfs 行数与 `kona-publish-reverse`；PMGR 信号；`source-classification` | `no UFS/dyld or PMGR pipeline signal…` → 本 checkout 不能产出镜像（来源未定，R7 前置）；`ufs-dyld…` → 重点 R1/R2/R3；`feat/pmgr-nub…` → 无 owner union 时 R1 优先 |
| A1 产物记录 | 读 `$OUT_DIR/{payload/payload.json,boot/boot.json,kernel/kernel.json,xnu-inputs.json}`（可用 `PAYLOAD_JSON=…` 等覆盖） | 打印 `kernel_args`、`kernel_sha256`、trust cache、`prelink_inputs`、`xnu-inputs` 中 `owner/union/zzz/sheng` 补丁 | JSON 全缺 → 资料不足；hash 命中 clean main → 镜像来源不符；args 含 `launchd_unsecure_cache`/`kona-cryptex-mount` → 分支不同（R4/R7）；trust cache 为 `a05cfb08`/`df0f60fd` 而非 `501fa23c` → R3 |
| A2 `cache=` 发射者 | 从 `$OUT_DIR/kernel/kernel.macho` 或 `PAYLOAD_IMG`/`BOOT_IMG` 解包；`strings` 扫 `cache=`、`shared_region`、AMFI 标记、UUID；`nm` 查 `_native_owner_cache_*`、`_sheng_pmgr_run`、`_cs_native4k_*`；有 `DYLD_CACHE` 时扫其字符串 | 生成 `A2-kernel-cache-strings.txt`、`A2-kernel-relations-strings.txt`、`A2-kernel-markers.txt`、`A2-kernel-uuids.txt`、`A2-kernel-symbols.txt` | 命中内核 → 发射者在 kernel（R7 已定位，按 print 语义归 R1/R3）；仅 dyld cache/用户态命中 → R1/R3；都无 → R7/资料不足；owner cache 符号缺失 → R1 优先；`_sheng_pmgr_run` 缺失但 args 有 `native-ufs-root=1` → 产物非本树 |
| A3 根卷 UUID | 读 `board.toml`、主仓 `profiles/os/ios-16.5-20F66/profile.toml`、设备仓快照 profile；`mcopy` 取 ADT 并跑 `local-tools/adt-chosen.py`；`USERDATA_ROOT_IMG` 存在则 mmap 扫 APSB UUID | 打印三处 `root_match_volume_uuid`/`[root]` 键；`A3-adt-chosen.txt` 的 `root-matching`；`A3` APSB 的 OS/SystemOS UUID | 任一为 `95b5ac16-…` 或 APSB 的 OS≠`97a3eb1a-…`/SystemOS≠`556915a0-…` → R2；均为 `97a3eb1a-…` → 静态层 R2 排除，需 B3–B5 实测 |
| A4 序列/开关/trust cache | `unixnu status --json`；读 `$OUT_DIR/.config` 的 `XNU_OWNER_*`/`XNU_SHENG_PMGR`/`XNU_NATIVE_CS_HASH_CACHE` 等；`sha256sum` 所有 trustcache 候选 | `A4-status.json` 中生效补丁列表；`.config` 开关行；trustcache sha256 | 无 owner/union 补丁或 `XNU_OWNER_*=0` → R1；有 owner 但 `UNION_SYSTEMOS` 未开 → R1（取决于分支实现）；`501fa23c` 不在嵌入项 → R3 |

> 提示：如果 A2 解包出 `kernel.macho`，之后所有步骤可复用 `$REPORT_DIR/A-static/kernel-from-payload.macho`（传 `KERNEL=...`）。

## 6. C. QEMU 复现（WSL，TCG + AAVMF）

```bash
D=/workspace/UniXNU-okkbqvvp/diagnostics/launchd-dyld
export REPORT_DIR="$PWD/launchd-dyld-report"
bash "$D/C-qemu-repro.sh" preflight     # 先看工具/子模块/产物缺项，不启动 VM
```

| 模式 | 命令 | 前置 | 期望输出 | 对应结论（R1–R7） |
|---|---|---|---|---|
| `preflight` | `C-qemu-repro.sh preflight` | 无（只检查） | 逐项 `[ok]/[miss]/[warn]`：qemu/dtc/mtools/python≥3.11/AAVMF、xcrun、`/opt/unixnu-linux`、空子模块、kernel/UniXNU.efi/DarwinBoot.efi、payload/userdata 文件 | 未满足项计数；据此决定先 `./unixnu fetch`、装 AAVMF、还是构建 package/DarwinBoot；**不作 R 结论** |
| `esp` | `C-qemu-repro.sh esp` | `package/Build/Out/AARCH64-DEBUG/{UniXNU.efi,HelloPayload.efi,SampleDriver.efi}`（`cd $UNIXNU_DIR/package && ./build.sh -b DEBUG` 或 `package/Scripts/smoke.sh`） | `esp.log` 出现 `UNIXNU: UniXNU … starting as application`、`UNIXNU: menu: shown`、`UNIXNU-HELLO: RESULT PASS`，rc=0；截图 `C-qemu/menu.png` | 通过 → 固件/UniXNU/载荷装载层正常，排除加载器层（不涉及 R1–R5）；无输出/停固件 → AAVMF/ESP 路径问题；菜单有但 Hello 失败 → 载荷/kit 问题 |
| `fixture` | `C-qemu-repro.sh fixture` | 同 `preflight` 的 kernel + UniXNU.efi + DarwinBoot.efi（`TARGET=DEBUG JOBS=8 bash scripts/build-darwinboot.sh`）；可选 `TRUST_CACHE=…` | 在私有 ESP（`UniXNU.efi` + `DarwinBoot.efi` + `kernel.macho` + `make-dt.py` 生成的 4K ADT + `unixnu.toml`）上经 AAVMF 启动；`gdb-stop.py` 停在 `_panic`；输出 `C-qemu/gdb-stop.json`、`gdb-uart.log`、`fixture-run.txt` | 见下方“fixture 结论映射”；无磁盘时只验证内核入口/参数/平台/内存早期，**不验证 R1/R2/R3/R5** |
| `fixture` + 磁盘 | `C-qemu-repro.sh slice-os` 生成 OS 窗口 raw（依赖 `userdata-root.img` + `userdata-root.json`）；`VIRTIO_BLOCK_IMAGE=$REPORT_DIR/C-qemu/os-window.raw C-qemu-repro.sh fixture` | 上述 + userdata 镜像；脚本用 `qemu-system-aarch64 -M virt,dumpdtb=…` 生成 FDT（失败时用 `VIRTIO_MMIO_FDT=…` 传入）；默认 `ROOT_MATCH_UUID` 取 `board.toml`，可用 `ROOT_MATCH_UUID=97a3eb1a-…` 覆盖 | UART/panic 出现根卷匹配、APFS、`shared_region`、AMFI/cs 等行；`gdb-stop.json` | 出现 `Waiting for signed UUID`/`root start failed`/`no valid root manifest` → R2；`AMFI`/`code signature`/`bad hash`/`EBADEXEC` → R3；`mount[3]` 66/Data → R5；到 `load_init_program` 后超时并有 shared cache 日志 → R1/R4 可在 QEMU 对照；无 UART 到内核入口 → 工具链/DarwinBoot/AAVMF 配置问题 |
| 高级（已钉死哈希的参考路径） | 仅当工作区存在 `.cache/firmware/target-volumes/os-mount` 等参考产物时，可另用 `scripts/probe-darwinboot-xnu.py` / `scripts/probe-target-dyld.py` / `scripts/check-owner-dyld-startup-checkpoints.py` | 参考产物与固定哈希（见这些脚本内常量） | 精确检查点 JSON | 不是用户镜像的复现路径；只在具备该环境时作为离线 oracle，不据此给用户镜像下结论 |

`fixture` 的判定依据（对应需求 3）：
- 停在 `_panic` 且 panic/UART 含 `root start failed`/`Waiting for signed UUID`/`no valid root manifest`（有磁盘时）→ **R2**；
- 停在 `_panic` 且含 `AMFI`/`code signature`/`EBADEXEC`/`cs_validate`/`bad hash` → **R3**；
- 在 `load_init_program` 之前就 panic（platform provider/pmap/panic region）→ 先归 **R6**；
- 含 `mount[3]`/`/private/var`/Data 相关 66 → **R5**；
- 到 `load_init_program: attempting to load` 后超时并出现 dyld/launchd/共享缓存行 → QEMU 侧复现，用同参数/同卷对照真机 → **R1/R4**；
- 内核入口就超时/无 UART → QEMU/DarwinBoot/AAVMF 配置问题，不作根因结论。

## 6.5 S0. 上机会话采集（手机已连接本地 WSL 后一键执行）

```bash
D=/workspace/UniXNU-okkbqvvp/diagnostics/launchd-dyld
export REPORT_DIR="$PWD/launchd-dyld-report"
# 默认采集：只读 fastboot devices/getvar all + 三仓状态 + out 产物 + A-static；不 flash、不 reboot
bash "$D/S0-session-collect.sh"

# 需要启动验证时显式加 --boot（仅执行 fastboot boot <image>；可选串口抓取）
bash "$D/S0-session-collect.sh" --boot --capture-seconds 90
bash "$D/S0-session-collect.sh" --boot-image "$REPORT_DIR/B/B7-rootuuid/boot.img" --boot
```

- 会话目录默认为 `$REPORT_DIR/sessions/s0-<UTC>`（可用 `--label`/`--out` 指定），包含：
  - `device/`：`fastboot-devices.txt`、`fastboot-getvar-all.txt`、解析后的 `fastboot-summary.{json,txt}`（unlocked、current-slot、slot-count、partition-size 等）；
  - `repos/`：`unixnu.txt`、`instantnoodlep.txt`、`sm8250-common.txt`、`repos-summary.txt`（branch/HEAD/status/dirty/未提交计数）、`unixnu-submodules.txt`；
  - `artifacts/`：`payload.json`、`boot.json`、`kernel.json`、`xnu-inputs.json`、`runtime-inputs.json`、`userdata-root.json`、哈希、`.config` 的 `CONFIG_XNU_*` 摘录、配置快照、`artifacts-summary.json`（`kernel_args`、`ramdisk_bytes`、`root_match_volume_uuid`、trust cache、warnings）；
  - `A-static/`：以 `REPORT_DIR=<session>` 运行 `A-static-checks.sh` 的结果；
  - `boot/`：默认写 `NOT-RUN.txt`；仅 `--boot` 时写 `boot-cmd.txt`（fastboot boot 输出）、`serial.log`、`checklog.txt`（可用 `--serial-port`/`SERIAL_PORT` 指定串口，默认 `/dev/ttyACM0`）；
  - `summary.txt`、`TO-RETURN.txt`（需要回传的小文件清单）、`manifest.sha256`、`session.log`。
- 安全：脚本不执行 `fastboot flash/reboot/set_active/erase/format/oem`；不复制/打印 `UNIXNU_UNIQUE_CHIP_ID`、`unixnu.local.toml`、Data seed 内容或 IPSW。
- 隐私：`device/fastboot-getvar-all.txt` 含设备 `serialno`，回传前可按需脱敏。
- 采集结果判定：见 [`S0-decision-tree.md`](./S0-decision-tree.md)。

## 7. B. 真机二分（步骤表与模板）

见 [`B-steps-and-record-template.md`](./B-steps-and-record-template.md)：B0 基线 → B1 抓日志 → B2 归类 → B3–B5 `native-ufs-probe=10/11/12` → B6 `=14/13` 内存 → B7 根卷 UUID 纠正 → B8 `cs_debug=1` → B9 AMFI 对照 → B10 diagnostic overlay/`boot-progress=2` → B11 `--owner-trust-cache` → B12 `launchd_unsecure_cache=1`（仅当 A2 找到解析点）→ B13 Data/早期任务 → B14 QEMU 交叉。每行都有 WSL 命令、期望信号、R 映射与两来源差异；文末含单次运行记录模板（Markdown + YAML 骨架）。

## 8. R1–R7 定义（与上表对应）

- **R1**：SystemOS/cryptex 卷未按 dyld 可见方式挂载（owner cache 路径/union/`DYLD_SHARED_CACHE_DIR`/skipIgnition 缺失或无效）。
- **R2**：根卷 UUID/窗口不一致（`root_match_volume_uuid` 为 `95b5ac16-…`、实际卷 `97a3eb1a-…`/`556915a0-…`、窗口顺序/大小/manifest 异常）。
- **R3**：共享缓存/代码签名认证失败（trust cache 只嵌入单个 cache、缺 Cryptex1 `501fa23c…`、4 KiB CS hash cache 整文件认证、AMFI 拒绝）。
- **R4**：启动参数缺失或与镜像不匹配（`kona-publish-reverse`、`boot-progress`、`launchd_unsecure_cache`、`kona-cryptex-mount` 等解析点不存在/惰性，或基线不同）。
- **R5**：Data 卷/launchd 早期任务（mount 66、`boot-manifest-hash` 占位、seed UUID、watchdogd）。
- **R6**：内存映射/shared region/页表（4 KiB ABI、3 GB 缓存整读占用内存、free pages 不足、pmap/shared region 映射失败）。
- **R7**：日志语义未知/来源未确认（`cache=0/0` 发射者不在本仓字符串中；镜像来源分支不清）。

## 9. 还需要哪些额外输入才能确认根因

1. 实际刷入镜像对应的构建记录：`boot.img`/`kernel.macho`/`payload.img` 的 sha256，`payload.json`、`boot.json`、`kernel.json`、`xnu-inputs.json`（或至少其中 `kernel_sha256` 与 `kernel_args`）。
2. 构建它的两个仓的 git branch/HEAD/未提交改动（是 UFS/dyld 主线、`feat/pmgr-nub`，还是其他本地树）；该分支的 `patches/xnu/series` 与 `NativeUfs.cpp` 版本。
3. 完整启动日志（串口 `qcom-usb-debug=1` 输出，含 launchd exec 前后、`shared_region`/`cs_debug`/AMFI/`cache=` 上下文）或清晰的 panic/绿条照片。
4. `kernel.macho` 本身（用于 A2 的字符串/符号/UUID 扫描，定位 `cache=` 发射者）。
5. 实际刷入的 `userdata-root.img` + `userdata-root.json`（或 B3–B5 probe 输出：`root check`/`root windows`/`media report` 的完整文本）。
6. 传给 payload 的 trust cache 文件及其来源（Static `df0f60fd…` / raw trst `a05cfb08…` / Cryptex1 `501fa23c…` / `--owner-trust-cache` bundle）。
7. IPSW 侧信息：20F66 OS 与 Cryptex1/SystemOS dmg 的真实卷 UUID、SystemOS 内 `System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e` 路径与大小、两份 trustcache。
8. 真机侧：`native-ufs-probe=10/11/12` 的 panic 文本、当前 userdata GPT 是否被 Android/其他镜像重写过、内存快照（`=14/13`）。

## 10. 未验证声明

- 本目录脚本只做了编写、`bash -n` 语法检查，以及在云端工作区快照上的**无产物空跑/合成输入测试**（A 脚本在无 `out/`、无镜像时按设计报告缺失；B 只测了 `args`/dry-run 命令生成/合成日志的 `checklog`；C 只测了 `preflight` 对缺失工具的逐项报告；S0 只测了 `--no-device`、缺失 fastboot、合成 `fastboot getvar all` 输出与合成 `out/` JSON 的解析路径）。**没有对任何真实镜像、QEMU、fastboot 设备或真机运行，也没有验证过任何根因结论**；任何“期望输出/判定树结论”都不是已观察结果。
- 工作区 `drivers/*`、`kits/*` 子模块为空，云端没有 `out/` 产物、IPSW、Data seed 或平台种子，因此 A/C/B 的实际结果以用户 WSL 执行输出为准。
- `launchd_unsecure_cache`、`kona-publish-reverse`（在用户分支上的实现）、`cache=0/0` 的发射者均不在本工作区源码中；文中涉及它们的判断均标注为待实测/条件执行，未做猜测性结论。
