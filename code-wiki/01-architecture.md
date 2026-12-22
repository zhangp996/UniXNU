# 01 总体架构

## 1. 系统定位

UniXNU 是一个运行在 ARM64 Qualcomm 设备上的通用 UEFI 环境、驱动加载系统与 XNU 启动/适配层【文档】。它复用了 Mu-Silicium 提供的 UEFI 固件平台服务，在 UEFI 内完成配置解析、块设备切片、驱动加载、设备树修补、kext 暂存和菜单选择，然后通过 `DarwinBoot` 把准备好的 XNU 内核、ADT、trust cache 与 ramdisk 交给内核【文档】。

设计目标决定了它的三个核心抽象：

1. **组件目录（catalog）**：`components.toml` 用规范化 ID 描述每个驱动/kit 的来源、硬件范围、OS ABI、依赖、构建阶段、产物和运行时标识。
2. **三层配置**：主仓提供架构与 OS profile；SoC 仓提供共享 SoC 资源；设备仓提供板级输入和打包规则。
3. **可替换的引导/内核产物**：`unixnu.toml`、payload FAT 卷、`kernel.macho.adt` 与 `kernel.macho.trustcache` 都是可检查、可重建的文件。

## 2. 仓库职责边界

| 层/仓库 | 负责内容 | 不负责内容 |
| --- | --- | --- |
| `UniXNU` 主仓 | `unixnu` CLI 与 Python 驱动、`components.toml` 目录、`profiles/arch/*`、`profiles/os/*`、`patches/`、`kits/`、`package/UniXNUPkg` UEFI 代码、模板、测试、文档站 | 不保存具体板级线序、内存映射、分区几何；不复制组件仓库源码 |
| `UniXNU-<soc>-common`（本任务为 `UniXNU-sm8250-common`） | SoC 共享 CPU 拓扑、GIC/timer、外设寄存器块、共享 config fragment、共享 XNU patch series 与 kit | 不包含板级外设使能与分区/UUID |
| `UniXNU-<device>`（本任务为 `UniXNU-instantnoodlep`） | `board.toml`、`porting.toml`、板级 DTS、defconfig、OS profile 覆盖、板级驱动（如 `KonaUfs`）、板级脚本与打包 | 不复制可复用驱动；不把设备实测值写进 SoC 仓 |
| 组件仓库（`drivers/*`、`kits/*`） | 可复用驱动、库、loader、工具（见 [06-component-catalog.md](./06-component-catalog.md)） | 不携带板级配置；板级依赖通过 `board_dependencies` 声明 |
| UEFI 平台仓（如 `uefi-<device>` / Mu-Silicium） | DSC/FDF、平台 DXE、内存保留、固件 FD | 不决定 XNU 驱动选择；由设备仓提供集成配置和 preflight |

该分工来自主仓 `docs/contributing/repository.md` 与三个仓库的 `AGENTS.md`。主仓 `docs/porting/device-repository.md` 进一步规定 profile 所有权、components 数组“替换而非合并”、defconfig 顺序以及 `porting.toml` 的检查规则。

## 3. 启动链（Boot Chain）

主仓 `docs/concepts/boot-chain.md` 定义四个 handoff；本快照中设备仓的配置仍遵循同一模型【文档】。

```text
Android bootloader (ABL)
  │  读取 boot.img；kernel 字段为 gzip 流：BootShim + UEFI FV；DTB 跟随/位于 dtb 字段
  ▼
BootShim
  │  按 Mu-Silicium 设备配置的 FD_BASE/FD_SIZE 组装；重定位 FV 并进入 UEFI
  ▼
UEFI 固件（Mu-Silicium）
  │  提供 GOP、SimpleTextInput、SimpleFileSystem、BlockIo、SerialIo、ACPI、FV 协议
  │  UniXNUDxe 注册 UniXNU.efi 为 Boot#### 启动项（load option data: unixnu:firmware）
  ▼
UniXNU.efi
  │  扫描卷中的 \EFI\UniXNU\unixnu.toml
  │  1) 发布 [[block_slice]]  2) 加载/启动 [[driver]]
  │  3) 安装 ACPI 表         4) 合并匹配的 kit
  │  5) 生成菜单 → 选择 xnu 条目
  ▼
DarwinBoot
  │  读取 kernel.macho / .adt / .trustcache / ramdisk / DTB
  │  校验 → 拷贝 → 构造 DARWIN_BOOT_ARGS → ExitBootServices → 关 MMU/cache
  │  在 EL1 跳转到内核入口
  ▼
XNU
  │  start.s → C 启动 → ArmDTPlatform 匹配 ADT 根
  │  由 ArmCpu 注册 CPU/GIC/timer，由存储驱动发布 userdata / OS / SystemOS
  ▼
launchd / userland
     按 root_match_volume_uuid 挂载 SystemOS，并启动目标 OS
```

关键接口与校验点【文档】：

- **BootShim**：`BootShim.S` 由 `FD_BASE`、`FD_SIZE`、`REQUIRES_KERNEL_HEADER` 宏配置，使 bootloader 能把 shim + FV 加载到指定物理地址。
- **UniXNU 配置**：`\EFI\UniXNU\unixnu.toml` 来自 payload FAT 卷；payload 卷可由 Mu-Silicium FDT initrd + `UniXNURamDiskDxe` + DiskIoDxe + FAT 暴露（`docs/porting/uefi-firmware.md`）。
- **DTB 修补顺序**：取 firmware DTB / 文件 DTB / 无 DTB → 复制并留 64 KiB 余量 → 全局 patch 与 kit patch → entry patch → 最后应用 `[entry.chosen]`。
- **DarwinBoot 校验**：Mach-O 头（`MH_MAGIC_64`、`CPU_TYPE_ARM64`、`MH_EXECUTE`、1 个 `LC_MAIN`、至少 1 个 `LC_SEGMENT_64`）；入口落在可执行段；段页对齐、不重叠且位于 256 MiB 窗口内；trust cache 项数/偏移/哈希有序；失败返回 `EFI_COMPROMISED_DATA` 并保留固件。
- **XNU 入口参数**：`DARWIN_BOOT_ARGS` 与 Darwin 23 布局一致（0x00 revision/version、0x08 virtual base、0x10 physical base、0x18 memory size、0x28 video 6×u64、0x60 device tree 指针、0x6c 1024 字节命令行等）。
- **平台契约**：`ArmDTPlatform` 要求 ADT 含 `/cpus`、`/arm-io`、`/defaults`、`/options` 与 `/chosen` 下的 CHRP NVRAM 代理；`ArmCpu` 负责 CPU 注册、GIC/timer、secondary entry 与 IPI。

## 4. 配置分层与解析

主仓配置通常由四层叠加而成【文档】：

| 顺序 | 来源 | 文件/字段 | 合并规则 |
| --- | --- | --- | --- |
| 1 | 架构 | `profiles/arch/arm64/` 或 `profiles/arch/arm64e/`（`profile.toml`、`configs/common.config`、`patches/xnu/series`） | 基线 |
| 2 | SoC | `soc.toml`、`configs/sm8250.config`、`patches/xnu/series`、`dts/sm8250.dtsi` | 表按 key 合并，数组整体替换 |
| 3 | OS | `profiles/os/<profile>/profile.toml`、`configs/*.config`、`patches/xnu/<abi>/series` | 同上；`os_overrides` 仅保留当前 profile 的表 |
| 4 | 设备 | `board.toml`、`configs/<defconfig>`、`dts/<board>.dts` | 最高优先级；`[os_overrides."<profile>"]` 再按 profile 覆盖/移除点号键 |

解析规则【文档】：

- 配置片段（`kernel.config_fragments`）按顺序应用；`defconfig` 在片段之后应用。`CONFIG_XNU_<NAME>=y/n` 转成内核构建环境变量 `XNU_<NAME>=1/0`。
- patch series 使用 `arch:`、`soc:`、`os:`、`device:` 前缀，以及 `component:<ID>/<path>`（设备仓 `patches/xnu/series` 用 `component:QcomXnuUsbDebug/...` 把两个 console/worker 补丁放在最后）。
- 设备 `[components] include` 为完整列表，替换继承值；解析器按依赖拓扑排序。
- 本地覆盖优先级：命令行 > 环境变量 > `unixnu.local.toml` > 设备默认值；模块本地覆盖在设备仓 `local.toml`（如 `--local-module`）。
- legacy/兼容名称只在与 catalog 记录的仓库 identity 匹配时解析（例如官方 `UniXNU/NativeAdreno` → `Adreno740`；不同 owner 的同名仓保持独立）。

### 4.1 静态配置与本地构建输入

- **静态配置（仓库内）**：`board.toml`、`soc.toml`、`profiles/*`、`components.toml`、`feeds.toml`、`unixnu.lock`。
- **本地构建输入（仓库外）**：`unixnu.local.toml`，字段包括 `device`、`uefi`、`edk2`、`clang_bin`、`kernel_sdk`、`kernel_tools`、`kernelcache`、`trust_cache`、`owner_trust_cache`、`data_ramdisk`、`gpu_addon`、`dtb`、`fd`、`ramdisk`、`ipsw`、`unique_chip_id`、`jobs`、`target`、`boot_menu_theme`、`kernel_args` 等（`docs/reference/configuration.md`）。
- **绝不入库**：Apple IPSW/内核缓存/trust cache、厂商专有固件、Data seed、平台种子 `UNIXNU_UNIQUE_CHIP_ID`、`local.toml` / `unixnu.local.toml`。

## 5. 组件构建阶段与产物

`components.toml` 用 `build_stage` 把集成点分成五类【代码/文档】：

| `build_stage` | 含义 | 典型产物/落点 |
| --- | --- | --- |
| `firmware` | 编进 UEFI 固件卷 | `DarwinBoot.inf` 等（由 Mu-Silicium DSC/FDF 包含） |
| `kernel` | 作为内核源码/静态归档链接进 XNU | `build/<component>/lib*.a` |
| `embedded` | 由消费者随源码或板级 ABI 绑定一起编译的 kit/驱动（如 `AdrenoPM4`、`ArmSmmu4K`、`VerifiedRoot`、`GopFramebuffer`） | 由板级/消费者构建脚本嵌入 |
| `prelink` | 内核预链接与 ABI 检查工具 | `XnuPrelink` 等 |
| `payload` | 打包进 payload 的运行时插件/资源 | `AdrenoMetal`（旧路线）→ `NativeAdrenoMetal.bundle`；`NativeMetal` 官方路线需按主仓文档接入 |

`[kernel.embedded_components]` 用于声明某个组件由板级 archive builder 编译而不是走默认 recipe（文档示例：`SoftwareAES = "build-gop-legacy-display-27.py"`）。每个选择的组件及其 catalog 依赖都必须在设备 `porting.toml` 中有对应的 area 覆盖。

## 6. 内核预链接（Prelink）概览

`XnuPrelink`（主仓 `docs/concepts/prelink.md`、`docs/drivers/xnu-prelink.md`）解决的问题是：把**自编译的 XNU** 与**原始 Apple kernelcache 里的闭源 kext/符号**组合成一个可启动内核，同时不绕过苹果的地址布局与安全初始化。

核心要素：

- **输入**：原生内核 `mach.development...`、原版 kernelcache（SHA-256 固定）、目标 bundle 列表 `roots`、地址 slide、`early_security_init`（如 `com.apple.driver.AppleMobileFileIntegrity=0x...`）、板级/OS profile 扩展参数。
- **步骤**：按 kernelcache 的段与符号重建布局 → 合并/合并段（coalesced segments） → 重定位原生内核符号 → 指针重绑定（根据 ABI 与 slide） → 保留指定 roots 与 early security init → 输出 `kernel.macho` 与报告（映射段、未解析符号、slide、原始/目标哈希）。
- **输出**：`out/<device>/<os_profile>/<config>/kernel/kernel.macho` 与 prelink 报告；生成的 `kernel.macho.adt`、`kernel.macho.trustcache` 由 payload 步骤配套生成。
- **设备例外**：本快照的 iOS 16.5 profile 使用 fork 扩展 `[kernel.prelink] patches`（设备仓 `os-profiles/ios-16.5-20F66/profile.toml`），该键只被本 fork 的 `scripts/unixnu/kernel.py` 识别；AMFI 诊断补丁现已由 `UNIXNU_DIAGNOSTIC_AMFI=1` 门控（主仓 HEAD 提交）。

## 7. 信任与完整性模型

主仓 `docs/concepts/security.md` 描述了完整的安全链，当前设备快照处于早期 bring-up 阶段，使用 deviated 路径（详见 [03-device-repo.md](./03-device-repo.md) 与 [08-porting-status.md](./08-porting-status.md)）【文档】：

| 机制 | 官方模型 | 在 instantnoodlep 快照中的对应 |
| --- | --- | --- |
| Trust cache | `kernel.macho.trustcache` 随 payload/owner bundle 提供，DarwinBoot 校验后交给 XNU | 设备 `[payload] trust_cache_sha256` 固定 3 个哈希；`VerifiedRoot` 已选择但未验证 |
| 4 KiB 代码签名 | `XNU_NATIVE_CS_HASH_CACHE` 从已验证的 16 KiB 块推导 4 KiB 哈希 | 领域仍在 bring-up，`VerifiedRoot` 为占位实现 |
| AMFI 策略 | 预链接保留 `ApplePMGR` 等 roots 使 AMFI 正常初始化 | 当前正式镜像依赖 `ApplePMGR` 预链接，AMFI 跳过补丁降级为仅诊断镜像（`UNIXNU_DIAGNOSTIC_AMFI`） |
| 根卷认证 | 由 iBoot 签名 root hash 完成；`VerifiedRoot` 提供认证块读取 | 当前无 iBoot 签名 root hash；正式镜像会在 `rootvp not authenticated after mounting` panic；诊断镜像用 `kona-allow-unverified=1` 绕过（记录在 `docs-audit/remediation.md`） |
| 用户应用安装 | AppSync 适配器 + `[payload.runtime] appsync = true` 与对应补丁 | 本设备 `os_overrides` 含 `libappsync` 替换项；最终硬件结果未记录为 device-verified |

## 8. 构建数据流

```text
components.toml + feeds.toml + unixnu.lock
profiles/arch/arm64 + profiles/os/<os>                    （主仓）
soc.toml + dts/sm8250.dtsi + configs + patches            （SoC 仓）
board.toml + dts/instantnoodlep.dts + configs + os_overrides（设备仓）
        │
        ▼  ./unixnu tree / status  （解析、依赖排序、配置合并）
out/<device>/<profile>/<config>/tree/  （检出 XNU/组件/SoC/设备的组装树）
        │
        ├─ ./unixnu build kernel   → 原生 XNU + archives → kernel.macho（prelink）
        ├─ ./unixnu build package  → UniXNU.efi + UniXNUDxe 等（UniXNUPkg）
        ├─ ./unixnu build firmware → 引入 Mu-Silicium 生成 UEFI FD（需外部 UEFI 仓）
        ├─ ./unixnu build payload  → FAT payload 卷（unixnu.toml、kernel.macho、ADT、trustcache、Data、kext、驱动）
        └─ ./unixnu bootimg        → Android boot.img（BootShim + FD + DTB + payload ramdisk）
```

设备仓的 `scripts/package.sh`（复制自主仓 `templates/package.sh`）把上述阶段按发布口径串起来：`clean` → `setup` → `fetch` → `kernel` → `package` → `firmware` → `payload` → `bootimg`，并在每个阶段核对 `board.toml`、`[os_overrides]`、组件 revision 与 Apple 输入哈希。详见 [05-build-boot-flow.md](./05-build-boot-flow.md)。

## 9. 仓库关系与外部输入

```text
                    ┌──────────────────────────────┐
                    │        UniXNU 主仓            │
                    │ CLI / catalog / profiles      │
                    │ patches / UEFI package / docs │
                    └──────────────┬───────────────┘
                                   │ feeds.toml / unixnu.lock / components.toml
              ┌────────────────────┼─────────────────────┐
              ▼                    ▼                     ▼
   UniXNU-sm8250-common     UniXNU-instantnoodlep   组件仓库（drivers/kits）
   soc.toml / sm8250.dtsi   board.toml / dts /      ArmCpu、KonaUfs、
   configs / patches        KonaUfs / os-profiles   QcomXnuUsbDebug、
              │                    │                Adreno740、AdrenoMetal 等
              └────────┬───────────┘                     │
                       ▼                                 ▼
             Mu-Silicium / uefi-instantnoodlep    Apple 开源源码（XNU、
             （外部，DSC/FDF/FD、BootShim）        libpthread、corecrypto 等）
                       │                                 │
                       └───────────┬─────────────────────┘
                                   ▼
            Apple IPSW / kernelcache / SDK / trust cache / Data seed
            （外部输入，不入库；由 unixnu.local.toml 或 CI Secret 提供）
```

- 主仓 `feeds.toml` 固定 Apple 上游：XNU `xnu-10063.141.1`（commit `d8b80295118ef25ac3a784134bcf95cd8e88109f`，Darwin `23.6.0`）、`libplatform-316.100.10`、`libdispatch-1477.100.9`、`AvailabilityVersions-141.1`、`edk2` 的 `mu_basecore` `release/202608`、`libpthread-519.120.4`、`corecrypto-2023`（`ONLYA/corecrypto-2023`）与 `IOStorageFamily`（`main`）；OS profile 还可以用 `unixnu.lock` 覆盖【代码】。
- 设备仓 `feeds.toml` 指向本地同级主仓与 SoC 仓（`../UniXNU`、`../UniXNU-sm8250-common`），各在 `main` 分支；其 `unixnu.lock` 中固定了 Apple 参考源（XNU `xnu-10063.141.1`、libplatform、libpthread、corecrypto-2023、`mu_basecore` 与 IOStorageFamily 等）。SoC 仓没有单独的 feed 配置，依赖版本由设备仓 `feeds.toml` 与主仓目录共同决定。

## 10. 当前快照的阅读注意

1. **组件子模块未检出**：`drivers/*` 和 `kits/*` 除 `drivers/QcomXnuUsbDebug` 外多为空目录；`components.toml` 中记录的 revision 不等于当前工作区文件存在。
2. **GPU 路线存在代际差异**：主仓文档已经写入官方 NativeMetal 接口说明，但 catalog 与设备配置仍是旧 `AdrenoMetal`/m2v 体系；详见 [07-gpu-nativemetal.md](./07-gpu-nativemetal.md)。
3. **设备仓的 README 仍是模板文本**，实际 `board.toml` 已配置 IN2020 / SM8250 / iOS 16.5；两者不一致，见 [08-porting-status.md](./08-porting-status.md)。
4. **SoC DTSI 与板级 DTS 存在标签/内存窗口不一致**：本 Wiki 按文件现状记录，不推断外部修复。
