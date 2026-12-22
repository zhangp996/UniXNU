# 09 贡献、验证与运维约定

本章整理仓库规则与可执行的检查/验证步骤，供后续修改者使用。本 Wiki 本身未修改代码/配置，也未在云端执行构建或真机验证。

## 1. 仓库职责与修改归属

来自主仓 `AGENTS.md`、`CONTRIBUTING.md`、`docs/contributing/repository.md` 与三个仓库各自的 `AGENTS.md`【文档】：

| 改动类型 | 应该改哪里 | 不应该改哪里 |
| --- | --- | --- |
| CLI、构建/预链接/打包工具、catalog、arm64 基线、OS profile、UEFI `UniXNU.efi` 代码、文档站 | `UniXNU` 主仓 | 不要把具体设备地址、分区或板级策略写进主仓 |
| CPU 拓扑、GIC/timer、SoC 寄存器块、共享 DTSI、共享 config/patch series/kit | `UniXNU-sm8250-common` | 不要把板级外设使能/UUID 写进 SoC 仓 |
| `board.toml`、`porting.toml`、板级 DTS、defconfig、`os_overrides`、分区/打包、板级驱动（`KonaUfs`） | 设备仓 `UniXNU-instantnoodlep` | 不要复制可复用驱动源；用 catalog 选择组件 |
| 可复用驱动/库/kit | 对应组件仓库 | 不要在主仓或 Device-Binaries 复制源码 |
| UEFI 平台整合（DSC/FDF、内存保留、DXF 配置） | `uefi-<device>` / Mu-Silicium 移植仓 | 不要在设备仓复制平台 DXE 源码 |
| UEFI 二进制与补丁 | `Device-Binaries`，按设备分目录、来源可追溯 | 不携带 Apple 固件/系统镜像 |

硬性禁止入库：Apple IPSW/kernelcache/trust cache/Data seed、厂商专有固件、平台种子 `UNIXNU_UNIQUE_CHIP_ID`、`unixnu.local.toml`/`local.toml`、任何镜像/密钥。`proprietary-files.txt` 列输入名称/来源，实际文件留在 `.cache/firmware` 或 CI/本机外部路径。

## 2. 提交流程（当前临时规则）

设备仓 `docs/process.md` 声明（主仓之外各仓也遵循分支/评审惯例）【文档】：

1. 从 `main` 拉分支（`audit/...`、`fix/...`、`bring-up/...`）；不要直接推 `main`。
2. 推送分支并开 PR；等待 `Porting record` 与相关 package workflow 在分支头变绿；在分支上修复而不是改 `main`。
3. 评审通过且检查变绿后再 merge；删除分支。
4. 需要回滚时在分支上 revert 并重新跑检查。

状态：这是**临时声明**，不是强制控制；main 尚未启用 GitHub branch protection / required checks。结束条件：main 启用分支保护、`Porting record` 成为 required check，且该流程至少完整走过一个变更周期。

Commit message 前缀（主仓 `CONTRIBUTING.md`）：`feat(<area>)`、`fix(<area>)`、`docs`、`build(<area>)`、`chore`；一个提交一个主题，提交说明描述变更，文档描述当前行为。

## 3. 双语与文档规则

主仓 `docs/contributing/documentation.md` 与 `AGENTS.md` 要求【文档】：

- 英文 `docs/` 与中文 `docs/zh/` 页面一一对应，**同一 PR 同步更新两侧**；新增页面要同时加入 `docs/.vitepress/config.mts` 的中英侧边栏，并从 `Port a device`/技术参考可达页面链接；`npm --prefix docs run build` 在内部链接断开时失败。
- 写作规则：标准术语、直接陈述当前行为、避免破折号和比喻、中性标题、每页聚焦单一主题、参考内容用表格/步骤用列表、**设备特有值放设备页**、每个过程给出具体命令与预期结果；引用真实源文件时注明符号/调用顺序/数据所有权/错误处理，并区分 host 与 device 证据。
- GPU/显示：开始前先读 `UniXNU/LLM-Docs`；进度、boot arguments、路线图、测试报告、已知限制与 native-metal architecture notes 维护在那里；**每个 GPU/显示 PR 必须更新 `UniXNU/LLM-Docs` 并按该仓 `CONTRIBUTING.md` 互链两个 PR**；未经实测的 GPU/显示 PR 保持 Draft。
- Porting record：代码修改必须同步更新 `porting.toml` 中受影响 area 的 `findings` 或 `evidence`；`porting.toml` 是设备记录的权威来源；记录写简洁英文，站点以 `devices.toml` pin 的 revision 渲染中英页。

## 4. Porting record 结构与校验

设备 `porting.toml`（schema v1）身份字段（`device.name`/`soc`/`os_profile`）必须与 `board.toml` 一致。每个 `[[area]]` 包含 `id`、`status`、`components`、`paths`、`inputs`、`configuration`、`procedure`、`findings`、`completion`、`limits`、`next_action`、`evidence`。完成级别：

| 状态 | 证据要求 |
| --- | --- |
| `planned` | 必需输入与下一步动作 |
| `implemented` | 源码引用与实现范围 |
| `host-verified` | 主机命令、完整源码 commit、结果与可访问日志 |
| `device-verified` | 设备命令、完整源码 commit、结果与标识设备/固件/镜像的可访问日志 |
| `not-applicable` | 在 `limits` 说明范围，组件列表为空 |

要求：

- 每个选中组件及其 catalog 依赖都必须归属某个 area；
- 每个变更的代码路径都要有 owner area，且该 area 的 findings/evidence 有更新（或引用覆盖相同源文件的已发布验证）；
- `evidence` 的 host/device 条目需要 `command` 与完整 40 位 `revision`；引用使用 HTTPS 或已提交文件相对路径；大日志放 release/CI artifact；
- `porting-record.py check` 校验结构、身份、area 覆盖与 changed-path ownership；`--verify-components` 用 GitHub API 验证每个 pin 的 40 位 commit 存在。

常用命令（在主仓 checkout 中）【文档】：

```sh
python3 scripts/porting-record.py check --device /path/to/UniXNU-instantnoodlep
python3 scripts/porting-record.py check --device /path/to/UniXNU-instantnoodlep --base origin/main
python3 scripts/porting-record.py check --device /path/to/UniXNU-instantnoodlep --verify-components
```

设备仓的分支检查（`.github/workflows/porting-record.yml`）因上游 catalog 缺少 `KonaUfs`/`QcomXnuUsbDebug`，临时从分叉 `zhangp996/UniXNU` 运行；Exit condition：上游 `components.toml` 收录两组件后改用 `UniXNU/UniXNU/.github/workflows/porting-record.yml@main` 并移除分叉 checkout。

## 5. 本地构建与验证

### 5.1 主仓与工具链

```sh
# 主仓 Python 单测（不需要硬件）
python3 -m unittest discover -s scripts/unixnu -p 'test_*.py'

# 文档构建（Node 22+ / npm 10+）
cd docs && npm install && npm run build

# 设备配置检查和预检（在设备仓执行；需主仓位于 ../UniXNU 或按 board.toml [package].unixnu 指定）
scripts/package.sh --check --os ios-16.5-20F66
# 等效：<UniXNU>/unixnu release --check -D <device>
```

`--check` 会跑 `deps → preflight → patches` 后停止，不构建内核/固件；它会检查依赖 pin、defconfig/patch 顺序、组件 revision、Apple 输入存在性、配置/profile 解析等。当前快照的 `origin/main` 即使通过 `--check`，也**不能**直接完成 `build kernel` + `build payload`（详见 [08-porting-status.md](./08-porting-status.md) 第 2 节）。

### 5.2 主机侧可验证项

- **配置解析**：`./unixnu status --json` 检查 `configuration`、`modules`、`patch_order`、有效 `.config`、NATIVE 开关（`CONFIG_XNU_NATIVE_ADRENO` 必须保持未设置，直到官方 GPU 组件落地）。
- **DTS 编译**：用带 `-i <soc-dts>` 的 `dtc` 检查板级 DTS/DTSI 标签与内存窗口；当前快照预计先暴露标签缺口（见 [03-device-repo.md](./03-device-repo.md) 第 5 节）。
- **预链接 ABI**：检查 `kernel.macho` 报告中的 `components`、`kernel_interfaces`、`bindings`、`instruction_relocation_complete`、`early_security_initializers`，不应以单个哈希判断可复现（预链接非位复现）。
- **Payload 校验**：`payload.json` 的 `kernel_args`（正式 10 项 / 诊断叠加 6 项）、trust cache 数量与哈希、Data seed UUID、`packed_data_ramdisk` 是否与 `board.toml`/profile 一致；ADT 占位属性是否齐全。
- **boot.img**：`bootimg verify()` 检查 header version、dtb magic、kernel/ramdisk/dtb 范围不重叠（IN2020：ramdisk `0x2400000` 结束 `0x0a400000`，低于 USB30_PRIM `0x0a600000`）、不超 `boot_partition_bytes`。
- **组件脚本**：例如 QcomXnuUsbDebug 的主机测试（vendored `drivers/QcomXnuUsbDebug/tests/check.py`，文档称 38 项检查含 SM8250 profile、native control handler 与 C-reply→Unix socket→PNG CLI）。旧 GPU 相关 `check-native-metal-frontend-host.py` 只验证旧 AdrenoMetal bridge，不能作为官方 NativeMetal 验证。

### 5.3 本机/真机验证（由用户在有设备与工具链的 WSL/macOS 执行）

以下步骤摘自仓库记录模板，**在当前云端快照不可执行**；执行前确认使用正确的分支/目录与外部输入，平台种子只能通过本机 `unixnu.local.toml`/环境提供。

1. **准备输入**（不入库）：IPS（iOS 16.5 20F66）、3 个 trust cache 哈希对应文件、8 GiB `data.dbr`（sha256 `58456fb4…`，不要随意重建）、Mu-Silicium/uefi-instantnoodlep、平台种子（8 位十六进制）。
2. **主机构建**：

   ```sh
   # 主仓目录下；设备仓路径按实际调整
   ./unixnu defconfig instantnoodlep_defconfig -D ../UniXNU-instantnoodlep
   ./unixnu fetch
   ./unixnu build kernel
   ./unixnu build payload --uefi ../uefi-instantnoodlep \
     --trust-cache <trustcache> --data-ramdisk <data.dbr>
   ./unixnu bootimg --uefi ../uefi-instantnoodlep --dtb <hardware.dtb>
   ```

   当前 main 缺 UFS/PMGR 构建管线（见第 08 章），若在 main 上运行会在 KonaUfs/then payload guard 失败；在验证修复前应以文档指出的 UFS/PMGR 主线分支或临时注入为准，并记录实际使用的分支与提交。
3. **刷入/启动**：按仓库记录使用 `fastboot boot <boot.img>`（不要照搬旧 scaffold 分区刷写；不自动操作硬件）；先确认 fastboot 解锁状态与正确镜像。
4. **观察与记录**：
   - 串口/UEFI 日志出现 `UNIXNU: config: loaded...`、`DARWINBOOT: loader v2 installed EL1`、`DARWINBOOT: inputs validated; exiting boot services`；
   - panic 屏幕/Advanced Logger QR/持久日志/panic log region 记录；
   - 记录 image/source revision、命令、日志、设备状态，分别填写 `host` 与 `device` evidence；**不得把主机编译通过写成 device-verified**；
   - QcomXnuUsbDebug 的上机验证：串口枚举 `1209:316d`、`QCOM USB WORKER active`；若 `REFUSED`，在独立分支启用最小 vendor USB DXE 并记录 900E 结果，不靠改参数绕过；
   - 存储/Data：记录是否挂载、重启持久化；当前 UFS 读未认证，**不要将镜像发布到 owner-root 设备**；
   - GPU：在官方 NativeMetal/A650 组件落地前没有可验证的 GPU 路径；不要刷入社区参考镜像或照搬其参数/哈希；未来验证按 [07-gpu-nativemetal.md](./07-gpu-nativemetal.md) 第 5 节分 host/device 记录。

## 6. CI 与制品安全

- `package.yml` / `data-seed.yml` 在 macOS runner 上用仓库 secret `UNIXNU_UNIQUE_CHIP_ID`；制品包含安装态/平台种子，**下载后删除 run/artifact**；Actions 不是备份。
- `porting-record.yml` 运行只读检查；`package.sh` 使用的文件均在 `board.toml` 中声明，不在 workflow 里硬编码。
- 发布设备记录时按主仓 `docs/porting/device-repository.md` 的 publish 清单：`unixnu` GitHub topic、README、AGENTS、双语 docs、porting record 更新成功、catalog 刷新与 `devices.toml` revision 更新。
- 文档站 `sync-devices.yml` 每天 00:00/12:00 UTC 扫描仓库并渲染记录；本地可 `python3 scripts/sync-devices.py`（需 `gh auth`/`GITHUB_TOKEN`）或 `python3 scripts/porting-record.py site --local myboard=/path` 预览。

## 7. 变更前检查清单

- [ ] 改动落在正确仓库层级（主仓/SoC/设备/组件）。
- [ ] 没有提交 Apple 专有文件、固件、种子、镜像、`unixnu.local.toml`/`local.toml`。
- [ ] 选中组件有完整 40 位 revision/HTTPS repository，且 `porting.toml` 有对应 area 与依赖覆盖。
- [ ] `components.toml` 的 `legacy_name` 未与官方 NativeMetal 新路线混淆；GPU 工作遵循官方路线与 `LLM-Docs` 互链/Draft 规则。
- [ ] 双语文档同 PR 更新、侧边栏/链接完整、`npm run build` 通过。
- [ ] `porting-record.py check`（必要时 `--base`/`--verify-components`）通过。
- [ ] `scripts/package.sh --check --os ios-16.5-20F66` 通过（在具备外部输入的本地主机）。
- [ ] 记录 host/device 结果分开，保留命令、revision、日志、预期结果；`limits`/`next_action` 更新。
- [ ] 分支保护未开启期间遵守 PR + green checks 临时流程。
