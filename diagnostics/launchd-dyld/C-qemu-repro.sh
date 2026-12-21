#!/usr/bin/env bash
# C. QEMU reproduction / offline isolation for the IN2020 launchd/dyld case (WSL + TCG).
# Writes only under $REPORT_DIR/C-qemu/ (plus a private QEMU wrapper dir used to
# point the harness at Ubuntu's AAVMF firmware without touching the repositories).
# It never writes into UNIXNU_DIR or DEVICE_DIR.
#
# Usage:
#   C-qemu-repro.sh preflight                 # check tools, submodules, artifacts; no VM run
#   C-qemu-repro.sh esp                       # UEFI/UniXNU loader smoke (package test ESP)
#   C-qemu-repro.sh fixture                   # boot our kernel via UniXNU.efi+DarwinBoot.efi under AAVMF, stop at _panic
#   C-qemu-repro.sh slice-os                  # slice the OS window of userdata-root.img into C-qemu/os-window.raw
#   C-qemu-repro.sh all                       # preflight + esp + fixture (no slice)
#
# Environment overrides:
#   TARGET=DEBUG|RELEASE  QEMU_MEMORY_MIB=2048  OWNED_MEMORY_SIZE=0x20000000
#   QEMU_TIMEOUT=60  QEMU_USABLE_TIMEOUT (esp, default 120)
#   KERNEL=/path/kernel.macho  TRUST_CACHE=/path/file  EXP_KERNEL_ARGS="..."
#   AAVMF_CODE=/path/AAVMF_CODE.fd  AAVMF_VARS=/path/AAVMF_VARS.fd
#   VIRTIO_BLOCK_IMAGE=/path/os-window.raw  VIRTIO_MMIO_FDT=/path/fdt.dtb  ROOT_MATCH_UUID=...
#   BREAK_SYMBOL=_panic
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
. "$HERE/env.sh"

MODE="${1:-preflight}"
[ "$#" -gt 0 ] && shift || true

C_DIR="$REPORT_DIR/C-qemu"
mkdir -p "$C_DIR"
TARGET="${TARGET:-DEBUG}"
QEMU_MEMORY_MIB="${QEMU_MEMORY_MIB:-2048}"
OWNED_MEMORY_SIZE="${OWNED_MEMORY_SIZE:-0x20000000}"
QEMU_TIMEOUT="${QEMU_TIMEOUT:-60}"
QEMU_USABLE_TIMEOUT="${QEMU_USABLE_TIMEOUT:-120}"
KERNEL="${KERNEL:-$OUT_DIR/kernel/kernel.macho}"
BREAK_SYMBOL="${BREAK_SYMBOL:-_panic}"

say() { printf '%s\n' "$*"; }
hdr() { printf '\n===== %s =====\n' "$*"; }

find_firmware() {
  local candidates=(
    "${AAVMF_CODE:-}"
    /usr/share/AAVMF/AAVMF_CODE.fd
    /usr/share/edk2/aarch64/QEMU_EFI.fd
    /usr/share/edk2/aarch64/QEMU_CODE.fd
    /usr/share/qemu-efi-aarch64/QEMU_EFI.fd
  )
  local variable_candidates=(
    "${AAVMF_VARS:-}"
    /usr/share/AAVMF/AAVMF_VARS.fd
    /usr/share/edk2/aarch64/QEMU_VARS.fd
  )
  local qdir code vars c q
  qdir="$(command -v qemu-system-aarch64 2>/dev/null || true)"
  if [ -n "$qdir" ]; then
    c="$qdir"
    while [ -L "$c" ]; do c="$(readlink -f "$c")"; done
    candidates+=("$(dirname "$c")/../share/qemu/edk2-aarch64-code.fd")
    variable_candidates+=("$(dirname "$c")/../share/qemu/edk2-arm-vars.fd")
  fi
  code=""
  vars=""
  for c in "${candidates[@]}"; do
    [ -n "$c" ] && [ -f "$c" ] && { code="$c"; break; }
  done
  for c in "${variable_candidates[@]}"; do
    [ -n "$c" ] && [ -f "$c" ] && { vars="$c"; break; }
  done
  [ -n "$code" ] || return 1
  printf '%s\n%s\n' "$code" "${vars:-}"
}

# Build a private qemu wrapper whose ../share/qemu has edk2-aarch64-code.fd /
# edk2-arm-vars.fd, so scripts that look next to the qemu binary find Ubuntu's AAVMF.
setup_qemu_wrapper() {
  local code="$1" vars="$2"
  QW="$C_DIR/qemu-wrapper"
  mkdir -p "$QW/bin" "$QW/share/qemu"
  local real=""
  if [ -f "$QW/real-qemu" ]; then
    real="$(cat "$QW/real-qemu")"
  else
    real="$(command -v qemu-system-aarch64)"
    printf '%s\n' "$real" > "$QW/real-qemu"
  fi
  [ -x "$real" ] || { echo "error: qemu-system-aarch64 not found" >&2; return 1; }
  cat > "$QW/bin/qemu-system-aarch64" <<EOF
#!/bin/sh
exec "$real" "\$@"
EOF
  chmod +x "$QW/bin/qemu-system-aarch64"
  ln -sf "$code" "$QW/share/qemu/edk2-aarch64-code.fd"
  if [ -n "$vars" ]; then
    ln -sf "$vars" "$QW/share/qemu/edk2-arm-vars.fd"
  fi
  export PATH="$QW/bin:$PATH"
}

find_unixnu_efi() {
  local candidates=(
    "$OUT_DIR/package/Build/Out/AARCH64-$TARGET/UniXNU.efi"
    "$UNIXNU_DIR/package/Build/Out/AARCH64-$TARGET/UniXNU.efi"
    "$UNIXNU_DIR/../package/Build/Out/AARCH64-$TARGET/UniXNU.efi"
    "$UNIXNU_DIR/../Build/Out/AARCH64-$TARGET/UniXNU.efi"
  )
  local c
  for c in "${candidates[@]}"; do
    [ -f "$c" ] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}

find_darwinboot_efi() {
  local c
  for c in "$UNIXNU_DIR/build/DarwinBoot/${TARGET}_CLANGPDB/AARCH64/DarwinBoot.efi" \
           "$UNIXNU_DIR/build/DarwinBoot/DEBUG_CLANGPDB/AARCH64/DarwinBoot.efi"; do
    [ -f "$c" ] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}

qemu_preflight() {
  local issues=0
  hdr "C-preflight: 工具与仓库检查"
  for tool in qemu-system-aarch64 dtc mcopy mformat python3 grep; do
    if diag_have "$tool"; then
      say "  [ok]   $tool: $(command -v "$tool")"
    else
      say "  [miss] $tool"
      issues=$((issues + 1))
    fi
  done
  if diag_have qemu-system-aarch64; then
    say "  qemu version: $(qemu-system-aarch64 --version | head -1)"
  fi
  if diag_have dtc; then
    local dtc_version
    dtc_version="$(dtc --version 2>&1 | head -1)" || true
    say "  dtc: $dtc_version"
  fi
  python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)' \
    && say "  [ok]   python >= 3.11" || { say "  [miss] python >= 3.11"; issues=$((issues + 1)); }

  if FW_LINES="$(find_firmware)"; then
    FW_CODE="$(printf '%s\n' "$FW_LINES" | sed -n 1p)"
    FW_VARS="$(printf '%s\n' "$FW_LINES" | sed -n 2p)"
    say "  [ok]   AAVMF code: $FW_CODE"
    say "  [ok]   AAVMF vars: ${FW_VARS:-<none; code FD is used without a separate vars file>}"
  else
    FW_CODE=""; FW_VARS=""
    say "  [miss] AAVMF/edk2-aarch64-code.fd (Ubuntu: sudo apt-get install -y qemu-efi-aarch64)"
    issues=$((issues + 1))
  fi

  if diag_have xcrun; then
    say "  [ok]   xcrun shim: $(command -v xcrun)"
  else
    say "  [warn] xcrun 不在 PATH（Linux 侧需要 scripts/linux/setup-toolchain.py 安装的 /opt/unixnu-linux 工具链）"
  fi
  if [ -d /opt/unixnu-linux ]; then
    say "  [ok]   /opt/unixnu-linux 存在"
  else
    say "  [warn] /opt/unixnu-linux 不存在；如尚未安装: sudo python3 $UNIXNU_DIR/scripts/linux/setup-toolchain.py"
  fi

  hdr "C-preflight: 子模块（QEMU 内核入口需要 drivers/ 与 kits/，ESP 固件需要 package/Mu_Basecore）"
  local empty
  empty="$(diag_empty_submodules)"
  if [ -n "$empty" ]; then
    say "  以下子模块工作树为空（git submodule status 前缀 '-'）:"
    printf '%s\n' "$empty" | sed 's/^/    /'
    say "  修复（主仓）: cd \"$UNIXNU_DIR\" && ./unixnu fetch -D \"$DEVICE_DIR\" --os \"$OS_PROFILE\""
    say "  或:          git -C \"$UNIXNU_DIR\" submodule update --init --recursive"
    issues=$((issues + 1))
  else
    say "  [ok]   主仓子模块均已填充（或主仓不是 git checkout）"
  fi
  for dir in drivers/DarwinBoot drivers/ArmDTPlatform drivers/ArmCpu drivers/VirtioMmioBlock drivers/SoftwareAES kits/XnuPrelink package/Mu_Basecore; do
    if [ -d "$UNIXNU_DIR/$dir" ] && [ -n "$(ls -A "$UNIXNU_DIR/$dir" 2>/dev/null)" ]; then
      say "  [ok]   $dir"
    else
      say "  [miss] $dir（空或不存在；需要 ./unixnu fetch）"
    fi
  done
  if [ -d "$UNIXNU_DIR/../UniXNU-sm8250-common" ] || [ -d "$DEVICE_DIR/../UniXNU-sm8250-common" ]; then
    say "  [ok]   UniXNU-sm8250-common 相邻仓存在"
  else
    say "  [warn] 未找到 ../UniXNU-sm8250-common（feeds.toml 依赖；unixnu status/payload 会需要）"
  fi

  hdr "C-preflight: 构建产物"
  if [ -f "$KERNEL" ]; then
    say "  [ok]   kernel: $KERNEL"
  else
    say "  [miss] kernel: $KERNEL（设置 KERNEL=... 或先完成内核构建）"
  fi
  if EFI_PATH="$(find_unixnu_efi)"; then
    say "  [ok]   UniXNU.efi: $EFI_PATH"
  else
    EFI_PATH=""
    say "  [miss] UniXNU.efi（AARCH64-$TARGET）；可构建: cd \"$UNIXNU_DIR/package\" && ./build.sh -b $TARGET（需要 package/Mu_Basecore 子模块）"
    say "         或运行 package/Scripts/smoke.sh（会同时构建并跑 ESP 冒烟）"
    issues=$((issues + 1))
  fi
  if DB_PATH="$(find_darwinboot_efi)"; then
    say "  [ok]   DarwinBoot.efi: $DB_PATH"
  else
    DB_PATH=""
    say "  [miss] DarwinBoot.efi；可构建: TARGET=$TARGET JOBS=8 bash \"$UNIXNU_DIR/scripts/build-darwinboot.sh\""
    issues=$((issues + 1))
  fi
  for extra in "$OUT_DIR/payload/payload.img" "$OUT_DIR/userdata/userdata-root.img" \
               "$UNIXNU_DIR/.cache/firmware/target-volumes/os-mount/sbin/launchd" \
               "$UNIXNU_DIR/package/Build/Out/AARCH64-$TARGET/HelloPayload.efi"; do
    if [ -f "$extra" ]; then say "  [ok]   $extra"; else say "  [info] 不存在: $extra"; fi
  done
  say ""
  say "C-preflight: 未满足项计数=$issues（仅报告；不改动任何仓库文件）"
  return 0
}

cmd_esp() {
  local outpkgs=(
    "$UNIXNU_DIR/package/Build/Out/AARCH64-$TARGET"
    "$OUT_DIR/package/Build/Out/AARCH64-$TARGET"
  )
  local pkg=""
  local c
  for c in "${outpkgs[@]}"; do
    if [ -f "$c/UniXNU.efi" ] && [ -f "$c/HelloPayload.efi" ] && [ -f "$c/SampleDriver.efi" ]; then
      pkg="$c"; break
    fi
  done
  if [ -z "$pkg" ]; then
    say "error: 缺少 package 构建产物（需要 AARCH64-$TARGET 下的 UniXNU.efi / HelloPayload.efi / SampleDriver.efi）"
    say "  构建方式: cd \"$UNIXNU_DIR/package\" && ./build.sh -b $TARGET   （需要 Mu_Basecore 子模块）"
    say "  或:       JOBS=8 bash \"$UNIXNU_DIR/package/Scripts/smoke.sh\""
    return 2
  fi
  if [ -z "${FW_CODE:-}" ]; then
    if ! FW_LINES="$(find_firmware)"; then
      say "error: 未找到 AAVMF；sudo apt-get install -y qemu-system-arm qemu-efi-aarch64"
      return 2
    fi
    FW_CODE="$(printf '%s\n' "$FW_LINES" | sed -n 1p)"
    FW_VARS="$(printf '%s\n' "$FW_LINES" | sed -n 2p)"
  fi
  setup_qemu_wrapper "$FW_CODE" "$FW_VARS"
  local esp="$C_DIR/esp"
  local log="$C_DIR/esp.log"
  local shot="$C_DIR/menu.png"
  rm -rf "$esp"
  hdr "C-esp: stage ESP -> $esp"
  python3 "$UNIXNU_DIR/package/Scripts/stage-esp.py" -o "$esp" \
    "$UNIXNU_DIR/package/UniXNUPkg/Test/Qemu/esp" \
    --put "$pkg/UniXNU.efi=EFI/BOOT/BOOTAA64.EFI" \
    --put "$pkg/HelloPayload.efi=EFI/UniXNU/Payloads/HelloPayload.efi" \
    --put "$pkg/SampleDriver.efi=EFI/UniXNU/Kits/SampleDriver.kit/SampleDriver.efi" 2>&1 | tee "$C_DIR/esp-stage.log"
  hdr "C-esp: qemu-run.py（AAVMF/TCG）"
  set +e
  python3 "$UNIXNU_DIR/package/Scripts/qemu-run.py" "$esp" \
    --log "$log" --screenshot "$shot" --timeout "$QEMU_USABLE_TIMEOUT" \
    --expect 'UNIXNU: UniXNU [0-9.]+ starting as application' \
    --expect 'UNIXNU: menu: shown' \
    --expect 'UNIXNU-HELLO: RESULT PASS' 2>&1 | tee "$C_DIR/esp-run.txt"
  local rc=${PIPESTATUS[0]}
  set -e
  say ""
  say "C-esp 期望与结论（rc=$rc）:"
  say "  - 日志出现 'UNIXNU: UniXNU ... starting as application'、'UNIXNU: menu: shown'、'UNIXNU-HELLO: RESULT PASS' 且 rc=0:"
  say "    UEFI/UniXNU/DarwinBoot 加载链在 QEMU 下正常；说明固件与菜单层不是 R1–R5 的原因（排除加载器/固件层；与 R6 无关）。"
  say "  - 无输出/停在固件: AAVMF 或 ESP 的 BOOTAA64.EFI 问题（安装/路径），不是用户态根因。"
  say "  - 菜单出现但 HelloPayload 失败/缺失: payload 装载或 kit 加载问题，先修载荷再谈 launchd。"
  say "  - 注意: 这一层不执行 XNU 内核与 launchd，不能用来确认或排除 R1–R5。"
  return "$rc"
}

cmd_fixture() {
  if ! FW_LINES="$(find_firmware)"; then
    say "error: 未找到 AAVMF；sudo apt-get install -y qemu-system-arm qemu-efi-aarch64"
    return 2
  fi
  FW_CODE="$(printf '%s\n' "$FW_LINES" | sed -n 1p)"
  FW_VARS="$(printf '%s\n' "$FW_LINES" | sed -n 2p)"
  if [ ! -f "$KERNEL" ]; then
    say "error: kernel 不存在: $KERNEL（设置 KERNEL=/path/kernel.macho）"
    return 2
  fi
  if ! EFI_PATH="$(find_unixnu_efi)"; then
    say "error: 未找到 UniXNU.efi；先构建 package: cd \"$UNIXNU_DIR/package\" && ./build.sh -b $TARGET"
    return 2
  fi
  if ! DB_PATH="$(find_darwinboot_efi)"; then
    say "error: 未找到 DarwinBoot.efi；构建: TARGET=$TARGET JOBS=8 bash \"$UNIXNU_DIR/scripts/build-darwinboot.sh\""
    return 2
  fi
  setup_qemu_wrapper "$FW_CODE" "$FW_VARS"

  local fix="$C_DIR/fixture"
  local esp="$fix/esp"
  rm -rf "$fix"
  mkdir -p "$esp/EFI/BOOT" "$esp/EFI/UniXNU/Payloads"
  cp "$EFI_PATH" "$esp/EFI/BOOT/BOOTAA64.EFI"
  cp "$DB_PATH" "$esp/EFI/UniXNU/Payloads/DarwinBoot.efi"
  cp "$KERNEL" "$esp/EFI/UniXNU/Payloads/kernel.macho"
  local tc=""
  if [ -n "${TRUST_CACHE:-}" ] && [ -f "$TRUST_CACHE" ]; then
    cp "$TRUST_CACHE" "$esp/EFI/UniXNU/Payloads/kernel.macho.trustcache"
    tc="$esp/EFI/UniXNU/Payloads/kernel.macho.trustcache"
  fi

  local dt_args=(--armvirt --armcpu --qemu-vmm-present --qemu-accel tcg
                 --smp 1 --dram-size "$((QEMU_MEMORY_MIB * 1024 * 1024))"
                 --owned-memory-size "$OWNED_MEMORY_SIZE")
  local extra_args="${EXP_KERNEL_ARGS:--v serial=3 debug=0x14e kt_fixed_zones=120 native-ufs-root=1 pmgr=2 build-tag=qemu}"
  local qemu_disk_args=()
  if [ -n "${VIRTIO_BLOCK_IMAGE:-}" ]; then
    if [ ! -f "$VIRTIO_BLOCK_IMAGE" ]; then
      say "error: VIRTIO_BLOCK_IMAGE 不存在: $VIRTIO_BLOCK_IMAGE"; return 2
    fi
    local fdt="${VIRTIO_MMIO_FDT:-$fix/qemu-virt.fdt.dtb}"
    if [ ! -f "$fdt" ]; then
      say "C-fixture: 生成 QEMU virt FDT（dumpdtb）: $fdt"
      qemu-system-aarch64 -M "virt,dumpdtb=$fdt,virtualization=off,secure=off,gic-version=2" \
        -accel tcg -cpu cortex-a710 -m "$QEMU_MEMORY_MIB" -smp 1 \
        -display none -monitor none -nic none \
        -global virtio-mmio.force-legacy=false \
        -drive "if=none,id=offline-block,format=raw,readonly=on,file=$VIRTIO_BLOCK_IMAGE" \
        -device virtio-blk-device,drive=offline-block 2> "$C_DIR/fdt-dump.err" || {
          say "error: dumpdtb 失败；可自行生成并通过 VIRTIO_MMIO_FDT=... 传入（见 README）"; cat "$C_DIR/fdt-dump.err"; return 2; }
    fi
    local rm_uuid="${ROOT_MATCH_UUID:-}"
    if [ -z "$rm_uuid" ] && [ -f "$DEVICE_DIR/board.toml" ]; then
      rm_uuid="$(python3 - "$DEVICE_DIR/board.toml" <<'PY'
import sys, tomllib
try:
    board = tomllib.load(open(sys.argv[1], "rb"))
    print(board.get("payload", {}).get("adt", {}).get("root_match_volume_uuid", "") or "")
except Exception:
    print("")
PY
)"
    fi
    dt_args+=(--virtio-mmio-fdt "$fdt")
    qemu_disk_args+=(--virtio-block-image "$VIRTIO_BLOCK_IMAGE")
    if [ -n "$rm_uuid" ]; then
      dt_args+=(--root-match-volume-uuid "$rm_uuid")
    fi
  fi
  set +e
  python3 "$UNIXNU_DIR/scripts/qemu-entry/make-dt.py" "${dt_args[@]}" \
    --output "$esp/EFI/UniXNU/Payloads/kernel.macho.adt" 2>&1 | tee "$C_DIR/make-dt.log"
  local dt_rc=${PIPESTATUS[0]}
  set -e
  if [ "$dt_rc" -ne 0 ] || [ ! -s "$esp/EFI/UniXNU/Payloads/kernel.macho.adt" ]; then
    say "error: make-dt.py 失败（rc=$dt_rc）或未生成 ADT；见 $C_DIR/make-dt.log"; return 2
  fi
  cat > "$esp/EFI/UniXNU/unixnu.toml" <<EOF
version = 1
[boot]
timeout = 1
default = "qemu-4k"
[kits]
autoload = false
[[driver]]
path = "Payloads/DarwinBoot.efi"
[[entry]]
id = "qemu-4k"
title = "QEMU native 4K XNU"
type = "xnu"
path = "Payloads/kernel.macho"
args = "$extra_args"
EOF

  local nm_args=()
  if diag_have llvm-nm; then nm_args=(llvm-nm); elif diag_have xcrun; then nm_args=(xcrun nm); elif diag_have nm; then nm_args=(nm); fi
  if [ "${#nm_args[@]}" -eq 0 ]; then
    say "error: 需要 llvm-nm / xcrun nm / nm 来解析 $BREAK_SYMBOL 地址"; return 2
  fi
  local addr
  addr="$({ "${nm_args[@]}" "$KERNEL" 2>/dev/null || "${nm_args[@]}" -n "$KERNEL" 2>/dev/null || true; } | awk -v s="$BREAK_SYMBOL" '$NF==s {print $1; exit}')"
  if [ -z "$addr" ]; then
    say "error: 内核符号 $BREAK_SYMBOL 未找到（可用 BREAK_SYMBOL=_panic 指定）"; return 2
  fi
  say "C-fixture: kernel=$KERNEL"
  say "C-fixture:   sha256=$(sha256sum "$KERNEL" | awk '{print $1}')"
  say "C-fixture:   $BREAK_SYMBOL=0x$addr"
  say "C-fixture:   UniXNU.efi=$EFI_PATH"
  say "C-fixture:   DarwinBoot.efi=$DB_PATH"
  say "C-fixture:   trust_cache=${tc:-<none>}"
  say "C-fixture:   ESP=$esp"
  say "C-fixture:   args=$extra_args"
  say "C-fixture:   磁盘=${VIRTIO_BLOCK_IMAGE:-<none；只测内核启动/参数/AMFI，不测根卷挂载>}"
  set +e
  python3 "$UNIXNU_DIR/scripts/qemu-entry/gdb-stop.py" "0x$addr" \
    --fixture "$fix" --esp "$esp" --kernel "$KERNEL" \
    --firmware "$FW_CODE" --qemu-accel tcg \
    --qemu-memory-mib "$QEMU_MEMORY_MIB" --timeout "$QEMU_TIMEOUT" \
    --system-registers "${qemu_disk_args[@]}" 2>&1 | tee "$C_DIR/fixture-run.txt"
  local rc=${PIPESTATUS[0]}
  set -e
  local stop_json="$fix/gdb-stop.json"
  local fail_json="$fix/gdb-failure.json"
  [ -f "$stop_json" ] && cp "$stop_json" "$C_DIR/gdb-stop.json" || true
  [ -f "$fail_json" ] && cp "$fail_json" "$C_DIR/gdb-failure.json" || true
  [ -f "$fix/gdb-uart.log" ] && cp "$fix/gdb-uart.log" "$C_DIR/gdb-uart.log" || true
  [ -f "$fix/gdb-stderr.log" ] && cp "$fix/gdb-stderr.log" "$C_DIR/gdb-stderr.log" || true
  if [ -f "$C_DIR/gdb-stop.json" ]; then
    python3 - "$C_DIR/gdb-stop.json" <<'PY' | tee -a "$C_DIR/fixture-run.txt"
import json, sys
from pathlib import Path
report = json.loads(Path(sys.argv[1]).read_text())
print("C-fixture gdb-stop keys:", sorted(report.keys()))
for key in ("symbol", "stop_symbol", "stop_pc", "elapsed_seconds", "bounded_timeout_interrupted",
            "timeout", "interrupted", "kernel_sha256", "registers", "system_registers", "fault"):
    if key in report:
        value = report[key]
        text = json.dumps(value, ensure_ascii=False)
        print(f"C-fixture {key} = {text[:600]}")
PY
  fi
  if [ -f "$C_DIR/gdb-uart.log" ]; then
    say "C-fixture UART 关键行（完整见 $C_DIR/gdb-uart.log）:"
    grep -nE 'cache=|shared_region|AMFI|cs_debug|load_init_program|root|NativeUfs|panic|Panic|dyld|launchd|build-tag' \
      "$C_DIR/gdb-uart.log" | head -40 || true
  fi
  say ""
  say "C-fixture 期望与结论（rc=$rc）:"
  say "  - 到达 _panic 且 UART/panic 文本含 'root start failed'/'Waiting for signed UUID'/'no valid root manifest':"
  say "    根卷匹配/窗口/存储层在 QEMU 也没有通过 → R2（无磁盘模式仅表示未提供 root，不据此判 R2；有磁盘时才有意义）。"
  say "  - 到达 _panic 且文本含 AMFI/code signature/trust cache/EBADEXEC/cs_validate: 支持 R3（签名/trust cache 在 4 KiB 认证路径失败）。"
  say "  - 到达 _panic 且文本含 'load_init_program' 之前就停（如 platform provider/panic region/pmap）: 先归 R6（内存映射/平台），不是 launchd/dyld 本身。"
  say "  - 到达 _panic 且文本含 'mount[3]'/'/private/var'/Data 相关 66: 支持 R5（Data 卷/早期 launchd 任务）。"
  say "  - 超时未停且 UART 到达 'load_init_program: attempting to load' 并出现 launchd/共享缓存日志: QEMU 侧复现了用户态；"
  say "    对照同样的 kernel_args、trust cache 与磁盘卷是否在真机失败（R1/R4）。"
  say "  - 只加载到内核入口就超时/无 UART: QEMU/AAVMF/DarwinBoot 配置问题，先解决工具链，不作根因结论。"
  say "  - 注意: 没有 VIRTIO_BLOCK_IMAGE 时内核没有真实根卷，不能验证 R1/R2/R3/R5；只验证 R4/R6 的早期部分。"
  return "$rc"
}

cmd_slice_os() {
  local img="${1:-${USERDATA_ROOT_IMG:-$OUT_DIR/userdata/userdata-root.img}}"
  local json="${2:-${USERDATA_ROOT_JSON:-$OUT_DIR/userdata/userdata-root.json}}"
  local out="${3:-$C_DIR/os-window.raw}"
  if [ ! -f "$img" ]; then say "error: userdata-root.img 不存在: $img"; return 2; fi
  hdr "C-slice-os: 从 $img 切出 OS 窗口 -> $out"
  python3 - "$img" "$json" "$out" <<'PY'
import json, sys
from pathlib import Path
img, meta, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
offset = size = index = None
try:
    data = json.loads(meta.read_text())
    windows = data.get("windows", data.get("partitions", []))
    for i, item in enumerate(windows):
        name = str(item.get("name", item.get("volume", "")))
        if name.upper() == "OS" or item.get("volume_uuid", "").lower().startswith("97a3eb1a"):
            offset = int(item.get("offset", item.get("start", 0)))
            size = int(item.get("size", item.get("length", 0)))
            index = i
            break
except Exception as error:
    print(f"slice: 无法读取 {meta}: {error}")
if offset is None or not size:
    print("slice: 未在 userdata-root.json 找到 OS 窗口（设置 windows[].name=OS/offset/size），不切片")
    raise SystemExit(2)
print(f"slice: OS window index={index} offset={offset:#x} size={size} ({size >> 20} MiB)")
with img.open("rb") as src, out.open("wb") as dst:
    src.seek(offset)
    remaining = size
    while remaining > 0:
        chunk = src.read(min(1 << 20, remaining))
        if not chunk:
            raise SystemExit(f"slice: 源文件在剩余 {remaining} 字节处提前结束")
        dst.write(chunk)
        remaining -= len(chunk)
print(f"slice: 写出 {out}")
print("slice: 可作为 VIRTIO_BLOCK_IMAGE 传给 C-qemu-repro.sh fixture")
PY
}

case "$MODE" in
  preflight) qemu_preflight ;;
  esp) qemu_preflight > "$C_DIR/preflight.txt" 2>&1 || true; cmd_esp ;;
  fixture) qemu_preflight > "$C_DIR/preflight.txt" 2>&1 || true; cmd_fixture ;;
  slice-os) shift || true; cmd_slice_os "$@" ;;
  all)
    qemu_preflight | tee "$C_DIR/preflight.txt"
    cmd_esp || true
    cmd_fixture || true
    ;;
  -h|--help|help)
    sed -n '2,25p' "${BASH_SOURCE[0]}"
    ;;
  *)
    say "unknown mode: $MODE"; sed -n '2,25p' "${BASH_SOURCE[0]}"; exit 2 ;;
esac
