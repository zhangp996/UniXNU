# 05 构建、打包与启动流程

本章汇总从配置解析到最终 `boot.img` 的完整流程，以及构建输入、输出布局、UEFI 固件集成、payload/ADT 和 CI 发布方式。具体命令参数可对照 [02-main-repo.md](./02-main-repo.md) 与主仓 `docs/building.md`、`docs/porting/packaging.md`。

## 1. 主机环境与外部输入

### 1.1 主机分工

| 主机 | 能做什么 | 依赖 |
| --- | --- | --- |
| macOS（Xcode + iphoneos SDK） | kernel、package、firmware、payload、bootimg、`--skip-setup`、Data seed 扩容/生成、userdata | Xcode、Python ≥ 3.11、git/make、cmake/ninja、unifdef、LLVM+lld、Rust 1.98.0（含 rust-src，供 Metal 桥）、mtools、dtc、fastboot、ipsw CLI（AEA 解密）、`aea`/`compression_tool` 等 |
| Linux（glibc） | kernel（经 `scripts/linux/setup-toolchain.py` 安装 `/opt/unixnu-linux` 工具链）、package、payload、firmware（配合 CLANGPDB）、userdata；不适合依赖 `hdiutil`/Xcode 的步骤 | Python ≥ 3.11、git/make、cmake/ninja、unifdef、LLVM+lld、mtools、dtc；安装器支持 apt/dnf/pacman/zypper，构建自编译 clang、cctools-port ld64、bootstrap_cmds mig/iig、xcrun/plutil/codesign shim、lzfse |
| 外部 CI（GitHub macOS runner） | 设备仓 `package.yml` / `data-seed.yml` 在 macOS 26 上执行完整打包/种子生成 | Homebrew 工具、仓库 secret `UNIXNU_UNIQUE_CHIP_ID` |

Linux 工具链安装【文档】：

```sh
scripts/linux/setup-toolchain.py --print-packages
sudo scripts/linux/setup-toolchain.py     # 默认前缀 /opt/unixnu-linux 或 UNIXNU_TOOLCHAIN
scripts/linux/setup-toolchain.py --check
```

### 1.2 不入库的构建输入

| 输入 | 使用阶段 | 来源/选项 |
| --- | --- | --- |
| Mu-Silicium 固件 checkout | firmware、bootimg | `--uefi DIR` / `UNIXNU_UEFI` |
| 目标 IPSW（本地或 HTTPS） | ipsw fetch、kernel prelink、userdata、Data seed | `--ipsw` / `[ipsw]` |
| 解压后的原版 kernelcache | kernel prelink | `--kernelcache FILE` / `UNIXNU_KERNELCACHE` |
| 编译后的设备树 DTB | bootimg | `--dtb FILE` / `UNIXNU_DTB` |
| Trust cache bundle / owner-signed bundle | payload | `--trust-cache` / `--owner-trust-cache`（后者跳过 board allow-list 并携带额外模块） |
| Data seed（`.dbr`） | payload / runtime | `--data-ramdisk FILE` |
| 平台种子（8 位十六进制） | ADT / payload | `--unique-chip-id` / `UNIXNU_UNIQUE_CHIP_ID`；CI 仅从 secret 读取，绝不入库/不作为 dispatch 输入 |
| Mu_Basecore（edk2）checkout | package/firmware | `--edk2 DIR` / `UNIXNU_EDK2` 或自动 fetch |
| 预链接内核/静态归档 | payload/kernel | `--kernel FILE`、构建树 `archives` 产物 |
| GPU addon / owner trust（旧 GPU 路线） | payload | `--gpu-addon` / `--owner-trust-cache`（详见第 07 章） |

`unixnu.local.toml` 保存常见路径（参见主仓 `unixnu.example.toml` 与 `docs/reference/configuration.md`）；优先级：命令行 > 环境变量 > 本地配置 > board 默认。

## 2. 端到端流程

```sh
# 1) 选择设备与配置（在 UniXNU 主仓执行）
./unixnu defconfig instantnoodlep_defconfig -D ../UniXNU-instantnoodlep
./unixnu fetch
./unixnu status --json

# 2) 抓取 IPSW 组件与组装目标树
./unixnu ipsw info
./unixnu ipsw fetch
./unixnu tree

# 3) 分阶段构建（也可直接用设备仓 scripts/package.sh）
./unixnu build kernel      # patches + archives + link + prelink → kernel/kernel.macho
./unixnu build package     # UniXNUPkg → UniXNU.efi
./unixnu build firmware    # Mu-Silicium DSC/FDF → SILICIUM_UEFI.fd
./unixnu build payload     # FAT 卷：unixnu.toml、kernel、ADT、trustcache、Data、kext
./unixnu bootimg --fd <fd> --dtb <dtb>   # Android boot.img
```

设备仓一键入口【代码/文档】：

```sh
scripts/package.sh --check --os ios-16.5-20F66      # deps + preflight + patches，列出补丁后停止
scripts/package.sh --os ios-16.5-20F66 --uefi ../uefi-instantnoodlep
```

`scripts/package.sh` 只从 `board.toml [package].unixnu` 读取主仓路径，然后 `exec python3 "$ROOT/unixnu" release -D "$DEVICE" "$@"`；脚本正文在所有设备仓一致，不得按板子修改。`unixnu release` 固定步骤：

| Step | 动作 | 读取 |
| --- | --- | --- |
| `deps` | 更新模块子模块、抓取 git 源、写设备仓 `unixnu.lock`、提取 `[ipsw] fetch` 成员 | `feeds.toml`、`.gitmodules`、`[ipsw]` |
| `preflight` | 选择该 OS profile 的 defconfig 并写出有效配置 | `[package.defconfig]`、`[kernel]` |
| `patches` | 解析并按顺序列出补丁系列 | `[kernel] patch_series` |
| `build` | 按依赖顺序构建 kernel、package、payload、firmware | `[components]`、`[kernel]`、`[firmware]`、`[payload]` |
| `pack` | 用 FD、DTB、payload 打包 boot.img | `[bootimg]`、`[device_tree]` |
| `verify` | 写 `package.manifest.json` 并核对输出 | 产物 |

`verify` 在产物缺失/与 manifest 不符、kernel cmdline 达到 1000 字节、或 `boot.img` 超过 `[package] boot_partition_bytes` 时失败。

## 3. 输出布局

Format 2 路径为 `out/<device>/<os_profile>/<config>/`（Format 1 为 `out/<board>/`）【文档】：

```text
out/
  state.json
  feeds/<repo>-<hash>/
  ipsw/<build>/
  <device>/<os_profile>/<config>/
    .config
    tree/                  # 组装的构建树（drivers/kits/patches/refer/scripts/package/build/.cache）
    logs/
    device-tree/hardware.dtb
    kernel/kernel.macho
    package/Build/Out/     # AARCH64-DEBUG 或 AARCH64-RELEASE 下的 UniXNU.efi
    payload/payload.img
    payload/payload.json
    boot/boot.img
    boot/boot.json
    userdata/userdata-root.img
    userdata/userdata-root.json
    runtime/               # Data seed / runtime 输入（iOS 27/设备流程使用）
```

日志文件：

| 日志 | 步骤 |
| --- | --- |
| `kernel.log` / `kernel-bootstrap.log` | XNU 构建 / 首次 compile-record pass |
| `archive-NN-<name>.log` | `[kernel] archives` 的每个 builder |
| `prelink.log` | 预链接 |
| `package.log` | EDK II package 构建 |
| `firmware-preflight.log`、`firmware.log`、`basetools.log` | 固件 preflight / EDK II / BaseTools |
| `payload.log`、`payload-adt.log`、`payload-patch.log`、`payload-skip-setup.log` | payload 卷、ADT、panic 屏补丁、跳过 Setup |
| `userdata.log` | userdata 镜像 |

元数据文件：`boot.json`（`kernel_sha256`、`ramdisk_bytes`、`header_version`、`kernel_address`、`tags_address`、`image_sha256/bytes`、`fd_sha256`、`dtb_sha256`、`shim_bytes`、`hardware_tested`），`payload.json`（输入/输出 kernel 哈希、ADT、`kernel_args`、trust cache、Data seed、`skip_setup`、`panic_screen`、`payload_sha256/bytes`、`hardware_tested`），`userdata-root.json`（镜像与 manifest 哈希、窗口、分区容量、`flash_command` 等）。

设备仓 `porting.toml` diagnostics 记录了一个**输出布局偏差**：IN2020 本地端把 boot 镜像放在 `/opt/in2020/boot/`，EDK II 构建在 `/opt/in2020/uefi-build/`，因此该端 `out/.../boot/` 与 `out/.../package/` 不一定存在；但 `tree/`、`.config`、`logs/`、`kernel/`、`payload/`、`userdata/`、`runtime/`、`device-tree/` 仍按标准布局。CI 工作流仍按标准 `out/instantnoodlep/...` 上传产物。

## 4. 内核构建与预链接

### 4.1 构建步骤

1. `fetch`：抓取 XNU、libpthread、corecrypto-2023 与 Apple 源（由 `feeds.toml`/`unixnu.lock` 固定）。
2. 应用 patch series：按 `arch → soc → os → device` 顺序，`component:<ID>/...` 可插入组件自带的补丁；补丁数量与顺序可由 `unixnu status --json` 的 `patch_order` 查看。
3. 生成 compile records：若树中缺少记录，先跑一遍 XNU 编译（可能在链接阶段停止）；记录用于 archive builders 解析符号名。
4. 运行 `[kernel].archives`：例如设备仓的 corecrypto、Arm 组件、`build-ufs-vr-stub.py`、`build-software-aes-bindings.py`、`build-mockfs-fixture.py`、`build-libpthread-kernel.py`；`component:<ID>` 指定组件归档位置。
5. 编译并链接原生内核（XNU + 归档），随后 prelink。
6. 输出 `kernel/kernel.macho`；只改预链接输入时可 `./unixnu build prelink` 跳过 XNU 重建。

`CONFIG_XNU_<NAME>` 转成内核构建变量 `XNU_<NAME>`；完整开关表见 `docs/guide/build-kernel.md`（`XNU_SOURCE_CORECRYPTO14`、`XNU_SOURCE_PTHREAD`、`XNU_ARM_DT_PLATFORM`、`XNU_ARMCPU`、`XNU_NATIVE_UFS`、`XNU_NATIVE_AES`、`XNU_NATIVE_ADRENO`、`XNU_VERIFIED_ROOT_PROBE`、`XNU_NATIVE_CS_HASH_CACHE`、`XNU_DT_PANIC_REGION`、`XNU_QCOM_USB_DEBUG` 等）。`XNU_NATIVE_ADRENO` 当前为未设置；`CONFIG_XNU_NATIVE_AES` 因 prelink 尚未重定位 kernel→component 分支而禁用（见设备 defconfig 注释）。

### 4.2 Prelink 原理

`kits/XnuPrelink/emit_prelink.py` 把「自编译原生内核」与「原始 Apple kernelcache」组合【文档】：

1. 解析两个 Mach-O，读取原 kernelcache 的 `__PRELINK_INFO`；
2. 选择 `[kernel.prelink] roots` 列出的 bundle 及其导入的 kernel interfaces（`com.apple.kpi.*`）；
3. 把选中组件的段复制到原生内核的空 coalesced 段（`__PRELINK_TEXT→__TEXT`、`__PLK_TEXT_EXEC→__TEXT_EXEC`、`__PLK_DATA_CONST→__DATA_CONST`、`__PRELINK_DATA→__DATA`）；
4. 重绑定所有指向选中组件的指针，按 `slide` 调整地址；
5. 改写模块头/kmod 项，生成 sparse prelink index；
6. 输出 `kernel.macho` 与报告（`components`、`kernel_interfaces`、`bindings`、`instruction_inventory`、`module_entrypoints`、`early_security_initializers`）。

关键输入：

- `kernelcache_sha256`：不匹配则拒绝（把内核与它验证过的组件 ABI 绑定）；
- `slide`：如 iPadOS 17.7.11 为 `-0x1000000`，iOS 16.5 实测为 `-0xdcc000`；
- `roots`：保留的闭源组件（`ApplePMGR`、`AppleMobileFileIntegrity`、`IOGPUFamily`、`IOStorageFamily`、`IOSurface` 等，具体列表见各 OS profile）；
- `early_security_init`：AMFI 等安全扩展的可执行入口地址；16.5 profile 因签名/符号剥离未测得而保持未设置，记录在设备仓 `PRELINK-RECORD.md`。

iOS 16.5 还使用了 fork 扩展 `[kernel.prelink] diagnostic_patches`，仅当 `UNIXNU_DIAGNOSTIC_AMFI=1` 时由主仓 `scripts/unixnu/kernel.py` 追加到补丁列表并写入 prelink key；正式路径不应用 AMFI 跳过补丁。

## 5. UEFI package 与固件集成

### 5.1 package 构建

`./unixnu build package` 构建 `package/UniXNUPkg`（`UniXNU.inf`、`UniXNUDxe.inf`、`AdvancedLogDxe.inf`、`UniXNURamDiskDxe.inf`、`UniXNULib.inf` 与测试靶）。输出为 `<output>/package/Build/Out/AARCH64-DEBUG/UniXNU.efi`（`--target RELEASE` 时为 `AARCH64-RELEASE`）。

### 5.2 固件必需集成

按 `docs/porting/uefi-firmware.md`，DSC `[Components]` 与 FDF 固件卷必须包含：

| 模块 | 作用 |
| --- | --- |
| `UniXNUPkg/Application/UniXNU/UniXNU.inf` | 启动菜单与配置读取 |
| `UniXNUPkg/Driver/UniXNUDxe/UniXNUDxe.inf` | 注册固件启动项（`Boot####`，load option data `unixnu:firmware`） |
| `DarwinBootPkg/Driver/DarwinBoot.inf` | XNU loader |
| `UniXNUPkg/Driver/UniXNURamDiskDxe/UniXNURamDiskDxe.inf` | 把 Mu-Silicium FDT initrd 发布为只读块设备 |
| `MdeModulePkg/Universal/Disk/DiskIoDxe/DiskIoDxe.inf` | 块访问 |
| `FatPkg/EnhancedFatDxe/Fat.inf` | 暴露 payload FAT 文件系统 |

还需在 DSC `[LibraryClasses]` 映射 `HobLib`/`FdtLib`；若 payload 使用分区表则加 `PartitionDxe`，FAT 还需要平台的 Unicode collation 服务。

所需 UEFI 服务：GOP（菜单、DarwinBoot framebuffer、XNU console）、SimpleTextInput（菜单）、SimpleFileSystem（配置/payload/kernel）、BlockIo（userdata/块切片）、SerialIo（UART 日志）、ACPI（可选注入）、FV2（启动项注册）。缺服务会限制相应阶段。

### 5.3 payload 发现与 IN2020 例外

通用路径：Android bootloader 把 FAT payload 放在 RAM，并在固件 FDT 写入 `/chosen/linux,initrd-start` / `linux,initrd-end`；Mu-Silicium SEC 把原 FDT 地址放进 entry-argument HOB（GUID `DAEE82E6-8090-4E72-BFB9-78C13CD4E359`），`UniXNURamDiskDxe` 读取后发布 BlockIo，DiskIoDxe + FAT 暴露 `EFI_SIMPLE_FILE_SYSTEM_PROTOCOL`，UniXNU 即可读取 `\EFI\UniXNU\unixnu.toml`。

IN2020 的特殊处理（主仓 `LOCAL-PATCHES.md` 与设备 `board.toml` 注释）【代码/文档】：

- ABL 不写 `/chosen` 的 initrd 属性；`UniXNURamDiskDxe` 依次尝试 `/chosen` → shim info page（magic `0x53484D31`）→ UEFI 内存表内按 2 MiB 步长扫描 FAT16/32 引导扇区，发布找到的卷。
- `[bootimg.image] payload_in_kernel` 把 payload FAT 追加在 BootShim + UEFI FD 之后，`BootShim.S` 把它复制到 `payload_base`（默认 `0xA4000000`）并写 32 字节 info page 到 `shim_info_base`（`0x9FFE0000`）；因为 ABL 的 `kernel:uefi` 路径不传 ramdisk 字段。
- IN2020 `board.toml` 选择 header v2、`dtb_in_header = true`、`ramdisk_offset = 0x2400000`；`bootimg` 会校验 header version、非零 dtb size、FDT magic、kernel 字段不携带追加 DTB，且 ramdisk 范围不与 DTB 与 `0x0a600000` 的 USB 区域冲突。

## 6. Payload、ADT 与 Data 卷

### 6.1 卷布局与配置

FAT 卷默认布局【文档】：

```text
/EFI/UniXNU/unixnu.toml
/EFI/UniXNU/Payloads/kernel.macho
/EFI/UniXNU/Payloads/kernel.macho.adt
/EFI/UniXNU/Payloads/kernel.macho.trustcache
/EFI/UniXNU/Payloads/scratch-data.img
```

`unixnu.toml`（version 1）包含 `[boot]`（timeout/default）、`[kits] autoload` 与 `[[entry]]`（`id`、`title`、`type = "xnu"`、`path`、`initrd`、`args`）。`args` 为 `[payload] kernel_args` 与 `--kernel-arg` 合并后的命令行；格式校验规则：每个参数匹配 `[A-Za-z0-9_.\-]+`（可选 `=value` 匹配 `[A-Za-z0-9_.,\-]+`），总长 ≤ 1000 字节（DarwinBoot 拷贝进 1024 字节缓冲）。卷用 `mformat`/`mcopy` 生成、时间戳固定为 1980-01-01；但 ADT 含随机种子，因此不同 payload 仍可能字节不同。

### 6.2 ADT sidecar

- Format 2：编译 `[device_tree] source`（使用 `include_dirs`），通用生成器合并硬件 DTB、OS/设备属性与 payload 输入（`chip_id`、`owned_memory_size`、`psci_method`、`unique_chip_id`、`panic_log_region`、`root_match_volume_uuid`、`packed_data_ramdisk`、`ipad_identity` 等）生成 Apple 节点编码。
- Format 1：由 `[payload.adt] tool` 脚本接受 `--dram-size`、`--owned-memory-size`、`--root-match-volume-uuid`、`--chip-id`、`--cpu-regs`、`--psci-method`、`--unique-chip-id`、`--packed-data-ramdisk`、`--data-ramdisk`、`--trust-cache`、`--owner-trust-cache`、`--ipad-identity` 等参数。
- DarwinBoot 要求以下占位属性存在，否则报 `EFI_COMPROMISED_DATA`：`/chosen/memory-map/RAMDisk` 或 `/chosen/memory-map/PackedRAMDisk`、`TrustCache`、`/chosen/darwinboot-memory-size`（请求 > 256 MiB 窗口）、`/chosen/darwinboot-memory-excluded`、`/chosen/darwinboot-loader-inputs`。
- 17.7.11/26/27 profile 的 ADT 属性与 `[adt]` 段在 profile.toml 中定义；iOS 16.5 还包含 AppleImage4/AMFI 读取的 `/chosen` 属性（`mix-n-match-prevention-status = 0`、占位 `boot-manifest-hash`、`BNCH`、`amfi-only-platform-code`、`certificate-security-mode` 等；占位值不构成真实验证，见 [03-device-repo.md](./03-device-repo.md) 第 11 节）。

### 6.3 Trust cache 与 Data seed

- **Trust cache 校验**（DarwinBoot）：32 位 count（1..128）、每项 offset、每缓存以 version 2 开头、每条 24 字节、hash type 1..4、哈希升序；bundle 拷贝进内核窗口并替换 `TrustCache` 占位。`--owner-trust-cache` 跳过 `[payload] trust_cache_sha256` 白名单。
- **Data seed 两种交付形态**：

| 形态 | ADT 占位 | 行为 |
| --- | --- | --- |
| Dense | `RAMDisk` | DarwinBoot 拷贝整个镜像 |
| Packed | `PackedRAMDisk` | 校验/解析 `DBRDISK1`（version 1、页大小、展开大小、extent 表 `(offset, length)`）；缺失范围补零 |

  IN2020 使用 `packed_data_ramdisk = true`（8 GiB 逻辑卷打包为 1,032,320 字节，避免 dense 展开超出 4 GiB 窗口）；`prepare-data-seed-ci.py` 生成首装 Data seed，并在 seed 的 launchd 数据库禁用 `com.apple.watchdogd`；`scripts/seed-data-grow.py` 用于扩容。Data seed 与设备/安装绑定，不能随意重建（APFS UUID 要匹配内核 `CONFIG_XNU_OWNER_DATA_VOLUME_UUID`，payload-only 构建检查该 UUID）。
- 当配置启用 `CONFIG_XNU_OWNER_DATA_MOUNT` 时，缺少 Data seed 会在写出 payload 前停止。

## 7. 设备仓 CI 与发布工作流

| 工作流 | 触发/内容 | 关键点 |
| --- | --- | --- |
| `.github/workflows/package.yml` | `workflow_dispatch`：选择 `os`（默认 `ios-16.5-20F66`，另可选 `17`/`26`/`27`）与 `init_data`；`macos-26` runner | checkout 设备仓、`zhangp996/UniXNU`、`zhangp996/UniXNU-sm8250-common@in2020-ci`、`zhangp996/Mu-Silicium`；安装并检查 tools；校验 secret `UNIXNU_UNIQUE_CHIP_ID`；运行 `scripts/package.sh --os ... --uefi ../uefi-example`；上传 `boot.img`、`payload.img`、`kernel.macho`、`package.manifest.json`、可选 `runtime/data.dbr`（1 天保留） |
| `.github/workflows/data-seed.yml` | `workflow_dispatch`：`os`、`gib`（默认 100）；只在一个 macOS runner 上生成 Data seed | 先用 `unixnu ipsw fetch OS` 取 OS 磁盘镜像，再 `sudo prepare-data-seed-ci.py --gib ...`；上传 `data.dbr`、`data.dbr.json`、`seed.log`；artifact 名称由 secret 的 SHA-256 前缀与 OS profile 组成 |
| `.github/workflows/porting-record.yml` | `push`/`pull_request`，job 名 `Porting record` | 从分叉 `zhangp996/UniXNU` main 取 `porting-record.py` 校验结构/area 覆盖/changed-path 归属；再用 GitHub API 验证每个选中组件的 40 位 revision 存在 |

注意：package/data-seed 制品含某一台设备的平台种子或安装态，只能下载保存后删除 run；Actions 不是备份。仓库 `README.md` 还要求：在 fork 中运行，不要把含种子的制品公开传播。

## 8. 调试与失败定位

- **日志来源**：UEFI serial、Kernel serial（需 `serial=`，IN2020 注释说明无有线 XNU UART）、固件 Advanced Logger QR 导出（Tools 菜单，需 `tools = true` + `AdvancedLogDxe`）、持久日志、屏幕诊断页、panic 屏幕、QEMU 日志、构建 JSON 报告；还可使用 `QcomXnuUsbDebug` CDC-ACM（IN2020 已编入，未实机验证）。
- **串口前缀**：UniXNU 行以 `UNIXNU:` 开头，DarwinBoot 行以 `DARWINBOOT:` 开头；早期关键日志包括 `UNIXNU: config: loaded \EFI\UniXNU\unixnu.toml`、`DARWINBOOT: loader v2 installed EL1`、`DARWINBOOT: inputs validated; exiting boot services`。
- **屏幕诊断页**：`boot-progress=1` 启动监控并在 30 秒无进展或 120 秒上限冻结；`boot-progress=2` 持续运行。页面 48×120 字符，面板 ≥ 2160×1400 时放大 3 倍；`build-tag=` 在标题栏显示；`boot-diag-resume=<秒>` 可在用户态停止扫描输出后夺回面板。
- **主机侧 USB 调试工具**（`scripts/debug_terminal.py`，Windows CMD / Linux / macOS）支持 `collect`、`logs gpu`、`save`、`status`、`screen.start/snapshot`、shell、`reboot.fastboot` 等，但只兼容 device 侧实现对应协议（giulia 协议 2 等）的设备；`QcomXnuUsbDebug` 的采集器是 `drivers/QcomXnuUsbDebug/scripts/collect-xnu-usb.py` 与 `xnu_usb_control.py`（见设备仓文档）。
- **启动失败摘要**（`docs/concepts/boot-chain.md`）：bootloader 头不匹配→拒绝镜像保持 fastboot；固件无 GOP/输入→无头/文本；UniXNU 无配置→内置配置与可移动 loader；DarwinBoot 输入非法→`EFI_COMPROMISED_DATA` 并保留固件；XNU 缺平台/存储提供者→panic。

## 9. 本快照的验证状态

本 Wiki 编写于云端 Linux 快照，未安装 `/opt/unixnu-linux` 工具链、未检出组件子模块、没有 IPSW/内核缓存/固件/Data seed，也没有目标设备，因此：

- **未执行** 内核/固件/payload/bootimg 构建，也未运行 `scripts/package.sh --check`；
- 设备仓文档记录的历史结果（例如 2026-12-10 的 boot-refpre 系列已过绿色交接条、panic 位于内核入口阶段；QcomXnuUsbDebug 模块/补丁/prelink 编译通过但未上机）只能作为**历史证据引用**，不代表本快照当前配置已重新验证；
- 本快照存在 DTS 标签不同步、profile/board 记录差异等，实际构建需先按 [08-porting-status.md](./08-porting-status.md) 处理。
