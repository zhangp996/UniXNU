# B. 真机二分：步骤表与记录模板（IN2020 / instantnoodlep）

> 状态：文件为只读分析后的**待执行清单**，在工作区编写时**未运行、未在 WSL/真机验证**。
> 目标现象：用户态启动时 `launchd` 立即 `exit 0`，`dyld` 共享缓存未命中（`cache=0/0`）。这两个字符串在两个仓库中都搜不到，见第 1 步 A/B 的定位要求。

## 0. 先决条件与纪律

1. 先完成 `A-static-checks.sh`，至少拿到：
   - `SOURCE_CLASS`（clean main / ufs-dyld / feat/pmgr-nub / mixed）；
   - `$OUT_DIR/kernel/kernel.macho` 的 sha256 与 `payload.json.kernel_args`；
   - `board.toml`/ADT 的 `root_match_volume_uuid`；
   - 实际送入 payload 的 trust cache 文件 sha256。
2. WSL 侧准备（一次性）：
   - 主仓/设备仓路径可用 `UNIXNU_DIR`、`DEVICE_DIR` 覆盖；默认按 `/opt/UniXNU`、`/opt/in2020/UniXNU-instantnoodlep` 查找。
   - `export PATH="/opt/unixnu-linux/bin:$PATH"`（或运行 `scripts/linux/setup-toolchain.py --check` 确认 `xcrun`/`plutil`/`codesign` shim 可用）。
   - 导出 `UNIXNU_UNIQUE_CHIP_ID`（平台种子，只从 secret/env 读；脚本不打印值）。
   - 串口：Windows 侧 `usbipd attach --wsl --busid <BUSID>`，WSL 侧确认 `/dev/ttyACM0` 存在且有 `dialout` 权限（`SERIAL_PORT` 可覆盖）。
3. **一次只改一个变量**：每次改动前 `B-bisect.sh snapshot <label>-pre`；每次构建产物都记录 `boot.img`/`kernel.macho` sha256；串口日志或 panic 照片必须落盘。
4. 启动参数由 `payload` 嵌入 `unixnu.toml`，`bootimg` 只打包；改参数后必须 **重新运行 payload 和 bootimg**（`B-bisect.sh build` 两者都跑）。`boot-progress`、`kona-publish-reverse`、`launchd_unsecure_cache` 等参数是否有效取决于镜像内核是否有解析点，先用 `A-static-checks.sh A2` 查字符串/符号，不要假定。
5. 实验性改 `board.toml`（例如 B7 的 root UUID）只允许改对应一行，实验后立即回滚并 `git -C "$DEVICE_DIR" diff -- board.toml` 确认干净。

常用变量（示例）：

```bash
D=/workspace/UniXNU-okkbqvvp/diagnostics/launchd-dyld
export REPORT_DIR="$PWD/launchd-dyld-report"
export UNIXNU_UNIQUE_CHIP_ID=...   # 来自本地 secret，不要写进记录文件
export JOBS=6
bash "$D/A-static-checks.sh"
```

## 1. 两种可能来源在 B 步骤中的预期差异

| 信号 | UFS/dyld 主线 | feat/pmgr-nub 分支 | 对 B 步骤的影响 |
|---|---|---|---|
| `patches/xnu/series` 含 `zzz-*` / owner-union-dyld 补丁 | 预期有（bring-up 线） | 预期无（remediation §10.1 称只保留 10 条，诊断补丁移除） | B10 的 `--diagnostic`/`boot-progress=2` 在 pmgr-nub 很可能无解析点/无页面 |
| `CONFIG_XNU_SHENG_PMGR=y` / `_sheng_pmgr_run` | 可能已并入（payload 守卫要求） | 预期有（该分支主题） | 两者都可能满足；单凭 `pmgr=2` 不能区分 |
| `NativeUfs.cpp` 含 `kona-publish-reverse` 解析点且约 3900+ 行 | 预期有（board.toml:154 注释指向 `:3956`） | 不预期 | 无该解析点时 `kona-publish-reverse=1` 是无效参数（R4 的一个子项） |
| `diagnostic.toml` 的 `kona-allow-unverified`/`kona-cs-attach-nocheck` | 预期有解析点（diagnostic.toml:19-21） | 预期无（注释明说只在 UFS bring-up 分支） | B9/B10 在 pmgr-nub 上不能作为 CS/rootauth 绕过验证 |
| `--owner-trust-cache` bundle（含 `501fa23c…` Cryptex1） | 主线可能支持 | 未知，需实测 | B11 只在 `A1` 显示 board 允许或分支支持时做 |
| kernel 符号 `_native_owner_cache_*` | 若构建时开了 OWNER_* 预期有 | 预期无 | 无此符号则 R1 优先级最高（SystemOS/cryptex 未组合） |
| `native-ufs-probe=10/11/12` | 预期可用（若 KonaUfs 为 bring-up 版本） | 可能仍是旧/精简 KonaUfs，需 A0 行数佐证 | 见 B3–B5；若 `startRoot` 仍走当前 main 的 `validate()` false 路径，12/13 会报 `root start failed (blocks=0)` |

> 这些是**待验证指纹**：本工作区没有 `feat/pmgr-nub` 分支 ref，也没有用户镜像的构建记录，不能把"预期"当成事实。

## 2. 真机二分步骤表

| 步骤 | 要隔离的问题 | WSL 命令 | 期望信号 | 结论映射（R1–R7） |
|---|---|---|---|---|
| **B0** 记录基线 | 固定当前镜像和输入，避免后续混淆 | `bash "$D/B-bisect.sh" args`；`bash "$D/B-bisect.sh" snapshot B0-baseline`；`sha256sum <你刷入的 boot.img>` | 打印 10 项 formal args / diagnostic overlay 6 项；生成 `B/B0-baseline/manifest.txt`、`payload.json`、`boot.json`、`kernel.json` | 无结论；若 `manifest.txt` 的 kernel sha 命中 clean-main 记录 hash（`6d81256f…`/`bb88552f…`/`7d789dd8…`）→ 来源是 clean main（与“出现 launchd”矛盾，见 README 来源表） |
| **B1** 抓基线日志 | 确认“launchd exit 0 / cache=0/0”出现的阶段和前后行 | `bash "$D/B-bisect.sh" capture "$REPORT_DIR/B/B1-baseline.log" 120`（先按设备进入 fastboot 再执行？见备注） | 抓到串口字节；日志含 `load_init_program: attempting to load`、`launchd`、`cache=` 行的上下文 | 若出现 `shared_region:`/`not on process`/`cache=0/0` → 记 R1/R7（需 A2 定位发射者）；出现 `AMFI`/`CS_VALIDATE`/`EBADEXEC` → R3；出现 `mount[3]` 66/`/private/var` → R5；无任何关键行 → 资料不足（R7） |
| **B2** 分类日志 | 自动归类并保存证据 | `bash "$D/B-bisect.sh" checklog "$REPORT_DIR/B/B1-baseline.log"` | 输出 R1–R7 各类命中行、markers 和提示；若任一类 hits>0，记录行号 | 命中 R2 的 `Waiting for signed UUID`/`no valid root manifest` → 先修 R2；R1 命中但 R2 无命中 → 重点 R1；R3 命中 → 重点 R3；仅 R5 → R5 |
| **B3** GPT/root 预检（只读，刷机前） | 确认 `userdata` 分区与 manifest 存在 | `bash "$D/B-bisect.sh" build B3-probe10 --execute --kernel-arg native-ufs-probe=10`；`fastboot boot "$REPORT_DIR/B/B3-probe10/boot.img"`；拍照/串口 | panic 文本 `NATIVE_UFS root check`：`userdata first=… last=…`、`manifest status=… windows=…`；`ext4magic` 等 | 若 panic 为 `bring-up failed` 或 `root layout` 失败：存储 GPT/窗口布局问题（R2）；`manifest status` 非预期/`windows=0` → R2；正常列出 2 窗口 → R2 的 GPT 层排除 |
| **B4** 根窗口与 sha | 核对两个窗口的偏移/大小/GPT/sha 是否与 `profile.toml` 一致 | `bash "$D/B-bisect.sh" build B4-probe11 --execute --kernel-arg native-ufs-probe=11`；`fastboot boot …/B4-probe11/boot.img` | panic `NATIVE_UFS root windows`：`w0 OS off=0x100000 size=…`、`w1 SystemOS off=0x14fa00000 size=…`、GPT 魔数、`w0 sha`/`w1 sha` | 窗口名/偏移/大小不符合（如 OS/SystemOS 反序、缺失 SystemOS、size 不对）→ R2；sha 与 `PAYLOAD-INPUTS.md` 记录不符 → 刷入镜像版本不一致（R2）；若 w1 不存在 → R1（无 SystemOS 可挂载） |
| **B5** UFS 媒体报告 | 看每个 IOMedia 的真实卷 UUID 与发布状态 | `bash "$D/B-bisect.sh" build B5-probe12 --execute --kernel-arg native-ufs-probe=12`；`fastboot boot …/B5-probe12/boot.img` | 正常：panic `NATIVE_UFS media report` 列出 media 的 bsd/size/uuid；失败：`NATIVE_UFS media report: root start failed (blocks=0)` | 列出 OS UUID=`97A3EB1A…`、SystemOS=`556915A0…` → 窗口正确，R2 排除（若 ADT root-match 仍是 `95B5AC16…` 则 R2 仍成立）；只列出 `95B5AC16…` 或无 SystemOS → R2/R1；`root start failed (blocks=0)` 且 A0 显示 NativeUfs 2309 行无 `kona-publish-reverse` → 说明镜像内核的 KonaUfs 校验路径在当前 main 版本没有发布窗口，**不能仅据此判真机 R1**，属于来源/构建差异（R7 前置） |
| **B6** 内存快照 | 排除/确认 3 GB 缓存整读把内存吃光或 shared region/页表问题 | `bash "$D/B-bisect.sh" build B6-probe14 --execute --kernel-arg native-ufs-probe=14`（早期）；需要延迟版用 `--kernel-arg native-ufs-probe=13` | panic 含 `NATIVE_UFS early memory snapshot`：`pages total=… free=… wired=… procs=…` | 若 free 极少（接近 0）或 `max_mem` 远小于 4 GiB/`available=0` → R6；若 free 充足 → R6（内存总量）排除，但 shared region 映射仍需 B1 日志中的 `shared_region_map`/`pmap` 判断 |
| **B7** 根卷 UUID 纠正实验 | 验证 `root_match_volume_uuid` 是否导致错卷/找不到根 | 手动把 `"$DEVICE_DIR/board.toml"` 的 `[payload.adt] root_match_volume_uuid` 从 `95b5ac16-…` 改为实测 `97a3eb1a-5218-4936-bc85-9574ec2c8cc9`（只改此行）；`bash "$D/B-bisect.sh" build B7-rootuuid --execute`；`fastboot boot …/B7-rootuuid/boot.img`；抓日志；随后回滚 | 期望内核根卷匹配行为改变：`Waiting for signed UUID 97A3EB1A-…` 或成功挂载 OS/SystemOS；`cache=`/launchd 现象随之变化 | 行为改变且改善 → R2 成立；行为无变化 → R2（作为主因）排除（可能是 95B5AC16 恰好未被用于匹配，或问题在 R1/R3）；新 panic `no valid root manifest` → R5/R2 的 manifest 问题 |
| **B8** CS 调试日志 | 区分签名/哈希缓存失败与路径/挂载失败 | `bash "$D/B-bisect.sh" build B8-csdebug --execute --kernel-arg cs_debug=1`；`fastboot boot …/B8-csdebug/boot.img`；`bash "$D/B-bisect.sh" capture "$REPORT_DIR/B/B8.log" 120` | 串口出现 `cs_debug` 相关 `cs_validate`/`cs_blob`/`AMFI` 输出；或更多 `AMFI` 拒绝行 | 出现 `bad hash`/`EBADEXEC`/`cs_validate` 失败 → R3；只有 `cs_debug` 使能输出而无拒绝 → R3 弱化，回到 R1/R2 |
| **B9** 关闭 AMFI 的对照 | 看 AMFI 配置是否有影响 | `bash "$D/B-bisect.sh" build B9-amfi --execute --diag-amfi --diagnostic`（会先 `unixnu kernel` 再 payload/bootimg，耗时）；`fastboot boot …/B9-amfi/boot.img` | `kernel.prelink` 含 `UNIXNU_DIAGNOSTIC_AMFI=1` 的 AMFI ConfigurationSettings 补丁；启动日志 AMFI 拒绝消失（仅当分支支持该 prelink 补丁） | 若 AMFI 拒绝消失且 `cache=` 不再是 0/0 → R3；若 AMFI 拒绝仍在 → 该补丁未生效/分支不支持（查 `A1 kernel.json.prelink_inputs.diagnostic_amfi`），不作 R3 否证；若 AMFI 消失但仍是 cache=0/0 → R1 优先 |
| **B10** 诊断 overlay / 启动进度 | 看 `boot-progress=2`、`build-tag=diag` 是否被内核识别，并显示最后检查点 | `bash "$D/B-bisect.sh" build B10-diag --execute --diagnostic`；`fastboot boot …/B10-diag/boot.img` | 屏幕/日志出现启动进度页或 `build-tag=diag`；`payload.json.kernel_args` 含 `boot-progress=2 build-tag=diag amfi_get_out_of_my_way=1 kona-allow-unverified=1 kona-cs-attach-nocheck=1 cs_debug=1` | 若页面/标签完全不变且 A2 无 `boot-progress`/`zzz-boot-progress` 字符串 → 内核无这些解析点（R4，且提示来源为 pmgr-nub/clean 分支而非带诊断的 UFS 主线）；若进度页出现并停在某检查点 → 按最后检查点归 R1/R2/R3/R5 |
| **B11** trust cache 对照 | 验证 SystemOS/Cryptex1 trust cache 缺失（单 cache vs bundle） | 仅在 A1/A4 确认分支支持多模块 bundle 时：用分支/主仓提供的打包器（本快照只有 `scripts/bundle-ipsw-trust.py`，nx769j 记录用的是不在本快照的 `scripts/make-ipsw-trust-bundle.py`）把 static/raw trst/Cryptex1 三个 v2 模块打成 bundle，然后 `bash "$D/B-bisect.sh" build B11-ownertc --execute --owner-trust-cache <out.bundle>`；`fastboot boot …` | `payload.json.trust_cache_sha256`/`trust_cache_fileset_sha256` 改变，payload 接受 bundle；日志中 `501fa23c…`/Cryptex1 相关拒绝消失 | 若 `cache=`/launchd 行为改善 → R3 成立（单 cache 缺 Cryptex1）；若 payload 拒绝（本快照 `payload.py:fileset_trustcache` 只接受单个 Apple v2 cache/IMG4，对多模块 bundle 会报 `neither IMG4-wrapped nor raw Apple v2 cache`）→ 记录“工具链不支持”，不据此下结论 |
| **B12** `launchd_unsecure_cache=1`（条件执行） | 验证其他设备使用的 dyld 缓存 ignition 跳过参数是否适用本镜像 | **仅当** `A2` 在 kernel 字符串中找到 `launchd_unsecure_cache` 才执行：`bash "$D/B-bisect.sh" build B12-unsecure --execute --kernel-arg launchd_unsecure_cache=1`；否则跳过并记录"内核无解析点" | 若内核对参数有解析：dyld/launchd 日志变化；若完全无变化：参数惰性 | 行为改善 → 原来卡在 ignition/缓存路径（R1/R4）；无变化且 A2 无字符串 → 参数无效，记 R4/R7，不作否证 |
| **B13** Data 卷与早期 launchd 任务 | 区分 `/private/var`/`boot-manifest-hash`/mount 66 与 launchd 自身退出 | 不改包，复查 B1 日志与 panic；必要时 `B-bisect.sh checklog` 检索 `mount[3]`、`boot-manifest-hash`、`Launchd`、`exited: 0`、`watchdogd` | 出现 `mount[3]` 或 `mount -P 1` 退出 66、`/private/var` 空、`boot-manifest-hash` 全 `a5` 占位相关的失败；或 `launchd exited 0` 且无前置 mount 失败 | mount 66/占位 hash → R5；`launchd exited 0` 前无 mount/AMFI/shared_region 报错 → 先查 `launchd` 实际参数/共享缓存路径（R1/R7），不要先归 R5 |
| **B14** QEMU 交叉验证（可选） | 区分“板级存储/挂载”与“内核/ABI/签名” | 见 `C-qemu-repro.sh`：先 `preflight`，再 `esp`/`fixture`；若手上有 OS 窗口镜像可 `slice-os` 后 `VIRTIO_BLOCK_IMAGE=… fixture` | QEMU 到 `_panic` 或超时；UART 含/不含 R1–R6 对应行 | QEMU 同配置能过而真机不能 → R2/R1（板级存储/挂载/UUID）；QEMU 也报签名/AMFI/内存 → R3/R6；QEMU 无磁盘只验证 R4/R6 早期 |

### 备注
- B1 的 `capture` 需在真机已经开始输出串口时可抓到；如果 USB CDC-ACM 只在 `qcom-usb-debug=1` 且内核已经运行后枚举，先 `fastboot boot` 再立刻抓，或使用 `fastboot boot` 后在 `/dev/ttyACM0` 出现时启动抓取。若 ABL 在 `fastboot boot` 期间占用 USB，串口可能抓不到启动最早期，只能抓内核启动后的日志；早期失败用 panic 照片。
- `native-ufs-probe=12/13` 在当前 main 版 `NativeUfs.cpp` 会调用 `startRoot()`；该版本的 `configureVerification()` 直接 `return true` 而不分配 `verifiedStorage`，使 `signedVolumeUuid()` 返回 false，`validate()` 失败 → `root start failed (blocks=0)`（见 `NativeUfs.cpp:1656-1661, 1754-1757, 2258-2271, 2289-2299`）。这说明该镜像内核的 KonaUfs 不是当前 main 源码，不能据此判断真机根因。
- 所有 probe panic 会停止在固定文本；拍照/串口二选一记录，并把完整文本贴进记录模板。

## 3. 记录模板（每次运行复制一份）

文件命名：`$REPORT_DIR/B/<label>/record.md`；同目录保留 `manifest.txt`、`payload.json`、`boot.json`、`boot.img`、`<label>.log`、panic 照片。

```markdown
# Run record: <LABEL>

- 日期(UTC): 2026-__-__T__:__:__
- 操作者 / 设备: <user> / instantnoodlep (OnePlus 8 Pro, 661)
- 镜像来源分类 (A0): <clean main | ufs-dyld | feat/pmgr-nub | mixed | unknown>
- 主仓 HEAD / branch / dirty: <sha> / <branch> / <n>
- 设备仓 HEAD / branch / dirty: <sha> / <branch> / <n>
- boot.img: <path>  sha256=<sha256>
- kernel.macho: <path>  sha256=<sha256>
- payload.json: <path>  kernel_args="<...>"
- kernel.json diagnostic_amfi / prelink: <true/false/unknown>
- trust cache: <path> sha256=<sha256>  (owner bundle: <yes/no>)
- ADT root_match_volume_uuid: <uuid>  (board.toml [payload.adt])
- 改动（单变量）: <例如 native-ufs-probe=12 / root_match_volume_uuid=97A3EB1A-... / --diag-amfi>
- 是否回滚: <yes/no/n/a>
- 启动方式: <fastboot boot <file> | fastboot flash boot ...>
- 日志: <path>  (串口/照片；字节数)
- 最后确认阶段: <green bar / DarwinBoot / XNU entry / platform / storage / root mount / launchd / unknown>
- 观察到的关键行:
  ```
  <粘贴 5–20 行，含 panic 或 cache=/launchd/AMFI 上下文>
  ```
- 结论: <R1 | R2 | R3 | R4 | R5 | R6 | R7 | 多项: ...>  置信度: <高/中/低>
- 依据（对应 A/B 步骤）: <例如 B5 输出 w0=97A3EB1A..., w1=556915A0...；A3 ADT=95B5AC16...>
- 下一步: <...>
```

机器可读骨架（可贴进 `record.yaml`，保持同样字段）：

```yaml
label: B5-probe12
utc: "2026-__-__T__:__:__Z"
device: instantnoodlep
source_class: unknown        # A0-source.env 的 SOURCE_CLASS
unixnu: {head: "", branch: "", dirty: 0}
device_repo: {head: "", branch: "", dirty: 0}
boot_img: {path: "", sha256: ""}
kernel: {sha256: "", args: ""}
trust_cache: {path: "", sha256: "", owner_bundle: false}
adt_root_match_volume_uuid: ""
single_change: ""
rolled_back: false
log: {path: "", bytes: 0}
last_stage: ""
key_lines: []
conclusion: {r: ["R?"], confidence: "low", evidence: ""}
next: ""
```

## 4. 汇总索引（追加式）

`B-bisect.sh build` 会自动维护 `$REPORT_DIR/B/index.tsv`；手工实验可在末尾追加：

```text
label  utc  boot_sha256  kernel_sha256  kernel_args  note/结论
```
