# 02 UniXNU 主仓

工作区：`/workspace/UniXNU-htrxoh6s`（提交 `d1b0128f764122b2156455c347ec9455d6ebb402`，2026-12-11）。

## 1. 目录结构

| 路径 | 作用 |
| --- | --- |
| `unixnu` | 顶层可执行入口：把 `scripts/` 加入 `sys.path`，可选地接入 `scripts/build-log.py` 输出中继，然后调用 `scripts/unixnu/cli.py:main()`【代码】 |
| `components.toml` | 30 个组件的目录，字段包含 ID、kind、function、scope、仓库/revision、path、hardware、os_abi、dependencies、build_stage、build、outputs、runtime_identifiers、legacy_name 等 |
| `devices.toml` | 官网设备目录索引（`schema_version = 2`），记录公开设备仓、revision、SoC、OS profile、组件列表与记录状态 |
| `feeds.toml` | Apple 开源源码与 `edk2`（`mu_basecore`）的外部引用固定（见第 6 节） |
| `profiles/arch/arm64/`、`profiles/arch/arm64e/` | 架构 profile：页大小/基线组件、`configs/common.config`、XNU patch series（`xnu` 或 `xnu-8796`、`xnu-12377` 等） |
| `profiles/os/<name>/profile.toml` | OS 版本、XNU 源码版本与 revision、IPSW 信息与哈希、预链接参数、ADT/payload 默认项 |
| `drivers/`、`kits/` | 组件子模块路径；本快照除 `drivers/QcomXnuUsbDebug` 和部分 `drivers/DarwinBoot` 外目录为空（未检出子模块） |
| `patches/xnu/` | 通用 XNU 补丁（如 `native-4k-*`、`native-trust-cache-runtime.patch`、`offline-*`、`zzy-*` 等） |
| `package/UniXNUPkg/` | UEFI 应用/驱动/库源码与 DSC：`Application/UniXNU`、`Driver/UniXNUDxe`、`Driver/AdvancedLogDxe`、`Driver/UniXNURamDiskDxe`、`Library/UniXNULib`、`Test/` |
| `package/Scripts/`、`package/build.sh` | UEFI 包辅助脚本（ESP staging、QEMU smoke、kext fixtures、GPT 磁盘、logo 生成） |
| `scripts/` | 299 个顶层脚本：130 个 `check-*`、34 个 `build-*`，覆盖 XNU 构建、prelink、组件/固件检查、GPU/显示、审计、日志等 |
| `scripts/unixnu/` | Python 驱动的核心模块与单测（见第 3 节） |
| `tests/` | 25 个测试文件，按 `build/`、`codesign/`、`macos/`、`terminal/` 分组 |
| `templates/package.sh` | 设备仓打包脚本模板 |
| `examples/device/` | 新设备仓模板（board/porting/feeds/README 等） |
| `docs/`、`docs/zh/` | 英/中双语文档（VitePress），GPU 相关文档引用外部 `UniXNU/LLM-Docs` 作为进度与 NativeMetal 架构的权威跟踪处 |
| `reports/`、`local-tools/` | 审计/分叉覆盖报告与本地分析工具 |
| `LOCAL-PATCHES.md` | 本 checkout 相对上游的本地补丁说明（IN2020 bootimg v2 `dtb_in_header`、`ios-16.5-20F66` profile 首版、`UniXNURamDiskDxe` FAT 扫描回退、payload-in-kernel/shim info page） |

## 2. CLI 速查

入口：`./unixnu <command> [options]`；driver 按 `-D` / `UNIXNU_DEVICE` / 本地配置文件 / `out/state.json` 选择设备仓【文档】。`kernel`、`package`、`firmware`、`payload`、`prelink`、`userdata` 是 `build <step>` 的快捷命令。

| 命令 | 行为 |
| --- | --- |
| `defconfig [NAME]` | 列出设备仓 `configs/*_defconfig`；给定名字时把架构/SoC/OS/设备片段按序合并成 `out/<device>/<os_profile>/<config>/.config` 并解析 |
| `fetch [NAME...] [--update]` | 更新本仓与设备仓子模块，再抓取 git 源；`--update` 忽略锁定 ref；结果写回设备仓 `unixnu.lock` |
| `tree` | 解析模块、抓取引用并组装 `out/<device>/<os_profile>/<config>/tree` |
| `ipsw info` / `ipsw fetch` | 打印/提取 IPSW manifest 中的组件（KernelCache、DeviceTree、StaticTrustCache、Cryptex1 等） |
| `build [kernel] [package] [firmware] [payload] [prelink] [userdata]` | 依次执行选中的阶段；默认/`all` = `kernel package payload firmware`。`build prelink` 仅重做预链接；`build userdata --dry-run` 检查 IPSW 与分区尺寸 |
| `bootimg` | 打包 Android boot 镜像；默认用 `--uefi` 输出下的 FD 和 payload 输出作为 ramdisk |
| `vendor_boot --stock FILE` | 重写 stock `vendor_boot` v4 的 vendor ramdisk；`--verify-against` 先验证 stock ramdisk 可逐字节复现 |
| `status [--json]` | 输出设备、输出目录、profile 根、组件范围、源 revision、本地覆盖与补丁顺序（`--json` 含 `schema_version`、`configuration`、`config_path`、`modules`、`patch_order` 等） |
| `clean` | 删除该设备输出下的 `tree`、`logs`、`kernel`、`package`、`boot`、`edk2-conf`，保留已抓取源 |
| `release [--os VERSION] [--no-deps] [--check]` | 运行固定步骤 `deps → preflight → patches → build → pack → verify`，生成 `package.manifest.json`；由设备仓 `scripts/package.sh` 调用 |

常用选项【文档】：`-D/--device`、`--os`（`17`/`26`/`27`/`macos-27` 或 `profiles/os` 目录名）、`--out`、`-j/--jobs`、`--local*`（本地仓库/驱动/kit/补丁/脚本/包目录）、`--local-module [KIND:]NAME=PATH`、`--uefi`、`--edk2`、`--kernelcache`、`--skip-preflight`、`--kernel`、`--kernel-arg NAME[=VALUE]`、`--boot-menu-theme`、`--trust-cache`、`--owner-trust-cache`、`--skip-setup`、`--data-ramdisk`、`--unique-chip-id`、`--ipsw`、`--dry-run`、`--target DEBUG|RELEASE`、`--fd`、`--dtb`、`--ramdisk FILE|none`、`-o/--output`、`--stock`、`--ramdisk-addr`、`--verify-against`。

环境变量与选项对应：`UNIXNU_DEVICE`、`UNIXNU_OUT`、`UNIXNU_UEFI`、`UNIXNU_EDK2`、`UNIXNU_KERNELCACHE`、`UNIXNU_DTB`、`UNIXNU_IPSW`、`UNIXNU_UNIQUE_CHIP_ID`、`JOBS`；本地配置项还可以由 `--config FILE` 选择其他文件。

## 3. Python 驱动模块（`scripts/unixnu/`）

| 模块 | 职责 |
| --- | --- |
| `cli.py` | 命令分发、全局选项与上下文初始化 |
| `config.py` | 合并本地构建输入、设备配置、命令行覆盖；定义输出布局 |
| `profiles.py` | 加载架构/OS profile、校验组件与 OS ABI |
| `feeds.py` | 解析 `feeds.toml` / 设备 `feeds.toml` / `unixnu.lock`，抓取外部源 |
| `components.py` | 组件解析、依赖闭包、legacy 名称/仓库 identity 匹配与本地模块覆盖 |
| `tree.py` | 组装构建树、子模块检出与本地/远程模块物化 |
| `patches.py` | 按 series 顺序应用/回滚补丁，校验补丁来源前缀 |
| `devicetree.py` | 合并 SoC/设备 DTS、调用 `dtc`、生成硬件 DTB 与 ADT 属性 |
| `kernel.py` | 应用 XNU 补丁、编译记录 pass、archive builders、内核链接与 prelink（含 fork 扩展 `[kernel.prelink] patches` / `diagnostic_patches` 门控） |
| `ipsw.py`、`udif.py` | IPSW 解析/提取与 DMG/APFS 卷读取 |
| `package.py` | 构建/打包 UniXNUPkg UEFI 产物 |
| `firmware.py` | 驱动 Mu-Silicium 固件构建、preflight、DSC/FDF、子模块与补丁 |
| `payload.py` | 生成 payload FAT 卷、`unixnu.toml`、ADT/trust cache/Data、kext 与驱动、kernel args 校验 |
| `root_policies.py`、`userdata.py`、`ramdisk.py` | root 策略、userdata 窗口、ramdisk 处理 |
| `bootimg.py`、`vendor_boot.py`、`boot_template.py` | boot/vendor_boot 镜像打包、BootShim 编译、头字段与重叠校验 |
| `runtime.py` | 首装 Data seed/runtime 输入绑定 |
| `toolchain.py` | 交叉编译工具链探测（CLANGPDB/内核 SDK/tools） |
| `pipeline.py` | 阶段编排与日志/输出路径 |
| `test_*.py` | 模块级单测 |

顶层脚本的命名形态体现两类工作：`check-*` 用于静态/输入/构建审计（例如 `check-metal2vulkan-pin.py`、`check-native-metal-frontend-host.py`），`build-*` 用于生成驱动绑定/归档/插件/镜像。

## 4. 组件目录与解析

`components.toml` 当前有 30 个 `[[component]]` 条目，共 5 种 `build_stage`（`firmware`、`kernel`、`embedded`、`prelink`、`payload`）。解析规则【文档】：

- `[components] include` 只写规范 ID，解析器自动补齐 `dependencies` 并按拓扑排序；
- 每个选中组件必须有完整 40 位 revision、HTTPS repository，带 `repository_id` 的条目需为正；
- `legacy_name` 是**官方兼容名**，只在仓库 identity 匹配时解析（例如 `Adreno740` 的 `legacy_name = "NativeAdreno"`；`AdrenoMetal` 的 `legacy_name = "NativeMetal"`）；
- `[kernel.archives]` 中的 `component:<ID>` 指定归档配方位置；`[kernel.embedded_components]` 指定由板级 ABI 绑定构建的组件；
- `--local-module` 可在 catalog 发布前注入本地源码。

完整的 30 组件清单、依赖与验证状态见 [06-component-catalog.md](./06-component-catalog.md)。

## 5. Profiles

### 5.1 架构 profile

- `profiles/arch/arm64/profile.toml`：`page_size = 4096`；基线组件 `ArmDTPlatform`、`ArmCpu`、`SoftwareAES`、`XnuPrelink`；默认补丁顺序 `arch:patches/xnu/series → soc → os → device`；`kernel.archives` 顺序包含 corecrypto、Arm 组件、AES 绑定、mockfs、libpthread 等。
- `profiles/arch/arm64/patches/xnu/series`：10063/通用 4 KiB 内核补丁系列（实测 56 行含注释）。
- `profiles/arch/arm64/patches/xnu-8796/series`：为 iOS 16.5（Darwin 22.5，`xnu-8796.121.2`）维护的独立系列（77 行含注释；文档称 44 个干净应用 + 6 个 rebase + 2 个 extra，3 个丢弃、3 个延后；对照 `profiles/os/ios-16.5-20F66/PATCH-TRIAGE.md`）。
- `profiles/arch/arm64e/`：用于 26/27 代 iPadOS/macOS profile 的 arm64e 架构配置。

### 5.2 OS profiles（6 个）

| Profile | 架构 / Darwin | XNU 源 | IPSW | Prelink 要点 |
| --- | --- | --- | --- | --- |
| `ios-16.5-20F66` | arm64 / 22.5.0 | `xnu-8796.121.2`（`c54f35ca…`） | iPhone10,3（d22ap），16.5 `20F66` | `slide = -0xdcc000`；kernelcache SHA-256 `e6fa7559…`；使用 `scripts/emit-prelink-8796.py` 包装；`roots` 保留 29 个（含 `ApplePMGR`、`IOGPUFamily`、`IOHIDFamily` 等）；`patches = []`，`diagnostic_patches = ["scripts/patch-amfi-skip-init.py"]` |
| `ios-16.5-20F66-8796` | arm64 / 22.5.0 | 同上 | 同上 | **实验/非生产**，保留 10063→8796 迁移记录；`slide`/`early_security_init` 故意为 `TODO`，勿用于 CI/生产 |
| `ipados-17.7.11-21H461` | arm64 / 23.6.0 | `xnu-10063.141.1`（`d8b80295…`） | iPad7,1（j120ap），17.7.11 `21H461` | `slide = -0x1000000`；`early_security_init` 指向 AMFI；`roots` 含 31 个 bundle；ABI 含 `IOGPUFamily`、`IOHIDFamily-2031.120.4`、`IOMobileGraphicsFamily` |
| `ipados-26.5.2-23F84` | arm64e / 25.5.0 | `xnu-12377.121.6`（`ac9718fb…`） | iPad17,3（j820ap），26.5.2 `23F84` | `slide = -0x1000000`；AMFI early init 使用原始入口 |
| `ipados-27.0.1-24A446` | arm64e / 25.5.0 | `xnu-12377.121.6` | iPad17,3，27.0.1 `24A446` | 额外传入 fileset release reference 与 `--allow-missing`；含 prelink 回归策略文件 |
| `macos-27.3-26C5035r` | arm64e / 25.5.0 | `xnu-12377.121.6` | Mac17,11（k114cap），27.3 `26C5035r` | `target = "macosx"`；使用带符号 kernelcache，文件名建图；取决于 `xnu-12377` 的 macOS machine config 补丁 |

> **注意**：`docs/zh/porting/gpu.md` 与 `docs/porting/gpu.md` 仍把 AdrenoMetal/metal2vulkan/Turnip 写成 GPU 运行路径；而 `docs/xnu/boot-arguments.md` 已记载 `UniXNU/NativeMetal` 的环境变量接口。这是快照内路线文档的新旧并存，详见 [07-gpu-nativemetal.md](./07-gpu-nativemetal.md)。

## 6. Feeds 与锁定

`feeds.toml` 固定的 Apple 开源/edk2 引用【代码】：

| 名称 | 仓库 | ref | commit |
| --- | --- | --- | --- |
| `xnu` | `apple-oss-distributions/xnu` | `xnu-10063.141.1` | `d8b80295…`（Darwin `23.6.0`，附带 `driverkit_tag`/`trustcache_tag`） |
| `libplatform` | `apple-oss-distributions/libplatform` | `libplatform-316.100.10` | `a00a4cc3…` |
| `libdispatch` | `apple-oss-distributions/libdispatch` | `libdispatch-1477.100.9` | `30fe6a7d…` |
| `AvailabilityVersions` | `apple-oss-distributions/AvailabilityVersions` | `AvailabilityVersions-141.1` | `933f9360…` |
| `edk2` | `microsoft/mu_basecore` | `release/202608` | `cfb93724…`（含 5 个子模块） |
| `libpthread` | `apple-oss-distributions/libpthread` | `libpthread-519.120.4` | `c0e60fb5…` |
| `corecrypto-2023` | `ONLYA/corecrypto-2023` | — | `11fba65b…` |
| `IOStorageFamily` | `apple-oss-distributions/IOStorageFamily` | `main` | `e45fbe30…` |

设备仓可以在自己的 `feeds.toml` 增加本地 feed（如 `local = "../UniXNU-sm8250-common"`），并用 `unixnu.lock` 锁定 Apple 源。

## 7. XNU 补丁与文档约定

- `patches/xnu/` 存放跨设备通用补丁，覆盖 4 KiB 内核、trust cache、panic region、PMP/IOMMU、AppSync/sandbox、offline GPU broker 等主题；GPU 相关的 `zzw-native-adreno-sandbox-grant.patch`、`zzy-native-gpu-addon-mount.patch` 等仍属于旧的 addon/Adreno 方案。
- `docs/xnu/patch-reference.md`、`docs/xnu/source-and-patches.md` 说明补丁命名与维护规则；`docs/xnu/boot-arguments.md` 是启动参数与 NativeMetal 环境变量的**唯一在快照中可核实的官方 NativeMetal 接口文档**。
- 中英双语文档：每个英文页面在 `docs/zh/` 有对应中文页；GPU/显示 PR 还必须同步 `UniXNU/LLM-Docs` 并互链（`docs/porting/gpu.md`、`docs/contributing/documentation.md`）。

## 8. UEFI package 与测试

`package/UniXNUPkg/` 包含：

- `Application/UniXNU`：启动管理器应用；
- `Driver/UniXNUDxe`：注册 `Boot####`；
- `Driver/AdvancedLogDxe`：固件日志导出（配合 Tools 菜单与 QR/持久日志）；
- `Driver/UniXNURamDiskDxe`：把 Mu-Silicium FDT initrd 发布为只读块设备（设备仓 `LOCAL-PATCHES.md` 记录了 IN2020 所需的 FAT 扫描回退与 shim info page 检查）；
- `Library/UniXNULib`：`Boot.c`、`Config.c`、`Kext.c`、`Menu.c`、`Slice.c`、`Toml.c`、`Volume.c` 等；
- `Test/`：HelloPayload、SampleDriver、XnuTest 等固件侧测试靶。

主仓 `tests/` 覆盖构建（payload 卷/日志/root policy/shader cache/Turnip BO trim）、codesign、macOS 输入与 Data seed、终端工具等；`scripts/unixnu/test_*.py` 另外覆盖 boot template、IPSW、kernel、UDIF、vendor_boot 等核心逻辑。GPU 相关主机检查脚本 `scripts/check-native-metal-frontend-host.py` 与构建脚本（`build-adreno-metal-plugin.py`、`build-adreno-metal-bridge.py` 等）仍在旧 AdrenoMetal 路线上，详见第 07 章。

## 9. 主仓边界

- 不写具体设备线序、内存图、分区号；这些在设备仓。
- 共享 SoC 寄存器、CPU/GIC/timer、SoC config/patch series 在 SoC 仓。
- 可复用驱动/kit 在各组件仓；主仓只维护 catalog、ABI/构建工具、通用 UEFI 代码与文档。
- 绝不提交 Apple IPSW/固件、平台种子、`unixnu.local.toml`、`local.toml`。主仓 `CONTRIBUTING.md` 与各仓 `AGENTS.md` 还要求：GPU/显示 PR 同步更新外部 `UniXNU/LLM-Docs`，未经实测的 PR 保持 Draft。
