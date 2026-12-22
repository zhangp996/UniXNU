#!/usr/bin/env bash
# B. Device bisect helpers for the IN2020 launchd/dyld case.
# Does not edit repository files. Payload/bootimg outputs go under $REPORT_DIR/B/.
#
# Usage:
#   B-bisect.sh args
#   B-bisect.sh snapshot LABEL
#   B-bisect.sh build LABEL [--execute] [--diagnostic] [--config FILE] [--diag-amfi]
#                           [--rebuild-kernel] [--kernel-arg NAME[=VALUE]]...
#                           [--kernel FILE] [--trust-cache FILE] [--owner-trust-cache FILE]
#                           [--data-ramdisk FILE] [--uefi DIR] [--dtb FILE] [--fd FILE]
#                           [--ipsw FILE] [--label-note TEXT]
#   B-bisect.sh capture [LOG_FILE] [SECONDS]
#   B-bisect.sh checklog LOG_FILE
#
# Environment: SERIAL_PORT=/dev/ttyACM0, UNIXNU_UNIQUE_CHIP_ID (never printed),
#              TRUST_CACHE, OWNER_TRUST_CACHE, SEED, DTB, UEFI_DIR, IPSW
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
. "$HERE/env.sh"

B_DIR="$REPORT_DIR/B"
mkdir -p "$B_DIR"
INDEX="$B_DIR/index.tsv"
[ -f "$INDEX" ] || printf 'label\tutc\tboot_sha256\tkernel_sha256\tkernel_args\tnote\n' > "$INDEX"

say() { printf '%s\n' "$*"; }
hdr() { printf '\n===== %s =====\n' "$*"; }

find_trust_cache_default() {
  if [ -n "${TRUST_CACHE:-}" ] && [ -f "$TRUST_CACHE" ]; then printf '%s\n' "$TRUST_CACHE"; return 0; fi
  local c
  for c in "$UNIXNU_DIR"/out/ipsw/20F66/*.trustcache "$UNIXNU_DIR"/out/ipsw/*/*.trustcache \
           /opt/UniXNU/out/ipsw/20F66/*.trustcache; do
    [ -f "$c" ] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}

cmd_args() {
  hdr "B-args: 当前 board.toml 与 diagnostic overlay 的 kernel_args"
  python3 - "$DEVICE_DIR" <<'PY'
import sys
from pathlib import Path
try:
    import tomllib
except ImportError:
    print("python < 3.11: tomllib missing"); raise SystemExit(1)
device = Path(sys.argv[1])
for label, path in (("board.toml", device / "board.toml"),
                    ("configs/diagnostic.toml", device / "configs/diagnostic.toml")):
    try:
        data = tomllib.loads(path.read_text())
    except Exception as error:
        print(f"{label}: unreadable ({error})")
        continue
    args = data.get("build", {}).get("kernel_args") or data.get("payload", {}).get("kernel_args") or []
    print(f"{label}: {' '.join(args) if isinstance(args, list) else args}")
PY
  say "提示: --kernel-arg NAME[=VALUE] 会替换同名参数（payload.py 行为）；每次只改一个参数。"
}

copy_if() { [ -f "$1" ] && cp "$1" "$2" || true; }

cmd_snapshot() {
  local label="${1:?usage: snapshot LABEL}"
  local dir="$B_DIR/$label"
  mkdir -p "$dir"
  copy_if "$OUT_DIR/payload/payload.json" "$dir/payload.json"
  copy_if "$OUT_DIR/boot/boot.json" "$dir/boot.json"
  copy_if "$OUT_DIR/kernel/kernel.json" "$dir/kernel.json"
  copy_if "$OUT_DIR/xnu-inputs.json" "$dir/xnu-inputs.json"
  copy_if "$OUT_DIR/payload/payload.img" "$dir/payload.img"
  copy_if "$OUT_DIR/userdata/userdata-root.json" "$dir/userdata-root.json"
  {
    echo "utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "unixnu_head=$(git -C "$UNIXNU_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "unixnu_branch=$(git -C "$UNIXNU_DIR" branch --show-current 2>/dev/null || echo unknown)"
    echo "unixnu_dirty_count=$(git -C "$UNIXNU_DIR" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
    echo "device_head=$(git -C "$DEVICE_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "device_branch=$(git -C "$DEVICE_DIR" branch --show-current 2>/dev/null || echo unknown)"
    echo "device_dirty_count=$(git -C "$DEVICE_DIR" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
    for f in "$OUT_DIR/kernel/kernel.macho" "$OUT_DIR/payload/payload.img" "$OUT_DIR/boot/boot.img" "$OUT_DIR/payload/payload.json" "$OUT_DIR/boot/boot.json" "$OUT_DIR/kernel/kernel.json" "$OUT_DIR/xnu-inputs.json" "$SEED"; do
      if [ -f "$f" ]; then echo "sha256  $(sha256sum "$f" | awk '{print $1}')  $f"; else echo "missing $f"; fi
    done
  } > "$dir/manifest.txt"
  say "snapshot -> $dir"
  say "manifest -> $dir/manifest.txt"
  say "期望: 记录当前 boot.img/kernel/payload.json/boot.json 的 sha256 与仓库 HEAD/脏状态；之后每次改动都从该基线对比。"
}

cmd_build() {
  local label="" note_text="" execute=0 diagnostic=0 diag_amfi=0 rebuild=0
  local cfg_file="" kernel_file="$KERNEL" trust_file="" owner_tc="" seed_file="$SEED"
  local uefi="$UEFI_DIR" dtb="$DTB" fd="" ipsw="$IPSW" boot_label=""
  local -a extra_args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --execute) execute=1; shift ;;
      --diagnostic) diagnostic=1; shift ;;
      --config) cfg_file="$2"; shift 2 ;;
      --diag-amfi) diag_amfi=1; shift ;;
      --rebuild-kernel) rebuild=1; shift ;;
      --kernel-arg) extra_args+=("--kernel-arg" "$2"); shift 2 ;;
      --kernel) kernel_file="$2"; shift 2 ;;
      --trust-cache) trust_file="$2"; shift 2 ;;
      --owner-trust-cache) owner_tc="$2"; shift 2 ;;
      --data-ramdisk) seed_file="$2"; shift 2 ;;
      --uefi) uefi="$2"; shift 2 ;;
      --dtb) dtb="$2"; shift 2 ;;
      --fd) fd="$2"; shift 2 ;;
      --ipsw) ipsw="$2"; shift 2 ;;
      --label-note) note_text="$2"; shift 2 ;;
      -*) say "unknown option: $1"; return 2 ;;
      *) [ -z "$label" ] && label="$1" || { say "unexpected argument: $1"; return 2; }; shift ;;
    esac
  done
  [ -n "$label" ] || { say "usage: build LABEL [options] (see header)"; return 2; }
  local run_dir="$B_DIR/$label"
  mkdir -p "$run_dir"

  local cfg_args=()
  if [ "$diagnostic" -eq 1 ]; then
    cfg_file="$DEVICE_DIR/configs/diagnostic.toml"
  fi
  if [ -n "$cfg_file" ]; then
    [ -f "$cfg_file" ] || { say "error: config 不存在: $cfg_file"; return 2; }
    cfg_args+=(--config "$cfg_file")
  fi
  if [ -z "$trust_file" ]; then trust_file="$(find_trust_cache_default || true)"; fi
  if [ "$diagnostic" -eq 1 ]; then
    say "注意: diagnostic overlay 的 [build].kernel_args 含 amfi_get_out_of_my_way/kona-allow-unverified/kona-cs-attach-nocheck/cs_debug/boot-progress=2/build-tag=diag；"
    say "      其中 kona-allow-unverified/kona-cs-attach-nocheck 只存在于 UFS bring-up 分支（diagnostic.toml:19-21），在 clean main/pmgr-nub 镜像上可能无解析点。"
  fi
  if [ "$diag_amfi" -eq 1 ]; then rebuild=1; fi
  if [ "$rebuild" -eq 1 ] && [ -z "$kernel_file" ]; then kernel_file="$OUT_DIR/kernel/kernel.macho"; fi

  local -a uefi_args=(); [ -n "$uefi" ] && uefi_args+=(--uefi "$uefi")
  local -a common=(-D "$DEVICE_DIR" --os "$OS_PROFILE" "${cfg_args[@]}" "${uefi_args[@]}")
  [ -n "$ipsw" ] && common+=(--ipsw "$ipsw")
  local -a job_args=(); [ -n "${JOBS:-}" ] && job_args+=(--jobs "$JOBS")
  local -a boot_extra=()
  [ -n "$dtb" ] && boot_extra+=(--dtb "$dtb")
  [ -n "$fd" ] && boot_extra+=(--fd "$fd")

  local -a kernel_extra=()
  if [ -n "$seed_file" ] && [ -f "$seed_file" ]; then
    kernel_extra+=(--data-ramdisk "$seed_file")
  fi
  local payload_extra=("${extra_args[@]}")
  [ -n "$owner_tc" ] && payload_extra+=(--owner-trust-cache "$owner_tc")
  [ -n "$trust_file" ] && [ -z "$owner_tc" ] && payload_extra+=(--trust-cache "$trust_file")
  [ -n "$seed_file" ] && payload_extra+=(--data-ramdisk "$seed_file")
  [ -n "$kernel_file" ] && payload_extra+=(--kernel "$kernel_file")

  local env_prefix=""
  [ "$diag_amfi" -eq 1 ] && env_prefix="UNIXNU_DIAGNOSTIC_AMFI=1 "

  hdr "B-build $label"
  say "report dir: $run_dir"
  say "inputs: kernel=$kernel_file"
  if [ -n "$owner_tc" ]; then say "        trust_cache=owner-trust-cache:$owner_tc"; else say "        trust_cache=${trust_file:-<none>}"; fi
  say "        data_ramdisk=$seed_file"
  say "        dtb=${dtb:-<empty>}  uefi=${uefi:-<empty>}  fd=${fd:-<default>}"
  say "        config=${cfg_file:-<none>}  UNIXNU_DIAGNOSTIC_AMFI=$([ "$diag_amfi" -eq 1 ] && echo 1 || echo 'not set')"
  say "        extra kernel args: ${extra_args[*]:-<none>}"
  say "        UNIXNU_UNIQUE_CHIP_ID=$([ -n "${UNIXNU_UNIQUE_CHIP_ID:-}" ] && echo set || echo 'NOT SET (payload may refuse if board.toml requires it)')"
  say "计划执行的命令:"
  if [ "$rebuild" -eq 1 ]; then
    say "  ${env_prefix}\"$UNIXNU_DIR/unixnu\" kernel ${common[*]} ${job_args[*]} ${kernel_extra[*]}"
  fi
  say "  ${env_prefix}\"$UNIXNU_DIR/unixnu\" payload ${common[*]} ${job_args[*]} ${payload_extra[*]}"
  say "  \"$UNIXNU_DIR/unixnu\" bootimg ${common[*]} ${job_args[*]} --ramdisk $OUT_DIR/payload/payload.img -o $run_dir/boot.img ${boot_extra[*]}"

  if [ "$execute" -ne 1 ]; then
    say ""
    say "dry-run only; 追加 --execute 才会重建（会覆盖 $OUT_DIR/kernel、$OUT_DIR/payload 与 $OUT_DIR/boot；boot.img 另存到 $run_dir/boot.img）。"
    return 0
  fi

  cmd_snapshot "$label-pre" >/dev/null 2>&1 || true
  local rc=0
  if [ "$rebuild" -eq 1 ]; then
    if [ "$diag_amfi" -eq 1 ]; then
      UNIXNU_DIAGNOSTIC_AMFI=1 "$UNIXNU_DIR/unixnu" kernel "${common[@]}" "${job_args[@]}" "${kernel_extra[@]}" 2>&1 | tee "$run_dir/kernel.log" || rc=${PIPESTATUS[0]}
    else
      "$UNIXNU_DIR/unixnu" kernel "${common[@]}" "${job_args[@]}" "${kernel_extra[@]}" 2>&1 | tee "$run_dir/kernel.log" || rc=${PIPESTATUS[0]}
    fi
    if [ "$rc" -ne 0 ]; then say "kernel step failed (rc=$rc); 见 $run_dir/kernel.log"; return "$rc"; fi
  fi
  if [ "$diag_amfi" -eq 1 ]; then
    UNIXNU_DIAGNOSTIC_AMFI=1 "$UNIXNU_DIR/unixnu" payload "${common[@]}" "${job_args[@]}" "${payload_extra[@]}" 2>&1 | tee "$run_dir/payload.log" || rc=${PIPESTATUS[0]}
  else
    "$UNIXNU_DIR/unixnu" payload "${common[@]}" "${job_args[@]}" "${payload_extra[@]}" 2>&1 | tee "$run_dir/payload.log" || rc=${PIPESTATUS[0]}
  fi
  if [ "$rc" -ne 0 ]; then say "payload step failed (rc=$rc); 见 $run_dir/payload.log"; return "$rc"; fi
  "$UNIXNU_DIR/unixnu" bootimg "${common[@]}" "${job_args[@]}" --ramdisk "$OUT_DIR/payload/payload.img" \
    -o "$run_dir/boot.img" "${boot_extra[@]}" 2>&1 | tee "$run_dir/bootimg.log" || rc=${PIPESTATUS[0]}
  if [ "$rc" -ne 0 ]; then say "bootimg step failed (rc=$rc); 见 $run_dir/bootimg.log"; return "$rc"; fi

  copy_if "$OUT_DIR/payload/payload.json" "$run_dir/payload.json"
  copy_if "$OUT_DIR/kernel/kernel.json" "$run_dir/kernel.json"
  copy_if "$OUT_DIR/xnu-inputs.json" "$run_dir/xnu-inputs.json"
  [ -f "$OUT_DIR/boot/boot.json" ] && cp "$OUT_DIR/boot/boot.json" "$run_dir/boot-default.json" || true
  local boot_sha kernel_sha kargs
  boot_sha="$(sha256sum "$run_dir/boot.img" | awk '{print $1}')"
  kernel_sha="$( [ -f "$OUT_DIR/kernel/kernel.macho" ] && sha256sum "$OUT_DIR/kernel/kernel.macho" | awk '{print $1}' || echo missing)"
  kargs="$(python3 - "$run_dir/payload.json" <<'PY'
import json, sys
from pathlib import Path
try:
    data = json.loads(Path(sys.argv[1]).read_text())
    value = data.get("kernel_args", "")
    print(" ".join(value) if isinstance(value, list) else value)
except Exception:
    print("")
PY
)"
  {
    echo "utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "label=$label"
    echo "note=$note_text"
    echo "boot_img=$run_dir/boot.img sha256=$boot_sha"
    echo "kernel_sha256=$kernel_sha"
    echo "kernel_args=$kargs"
    echo "config=${cfg_file:-none} diag_amfi=$diag_amfi owner_tc=${owner_tc:-none} trust_cache=${trust_file:-none}"
    echo "unixnu_head=$(git -C "$UNIXNU_DIR" rev-parse HEAD 2>/dev/null || echo unknown) device_head=$(git -C "$DEVICE_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
  } > "$run_dir/manifest.txt"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$label" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$boot_sha" "$kernel_sha" "$kargs" "$note_text" >> "$INDEX"
  say ""
  say "B-build 完成: $run_dir/boot.img sha256=$boot_sha"
  say "记录: $run_dir/manifest.txt（并已追加 $INDEX）"
  say "下一步: fastboot boot \"$run_dir/boot.img\" 后按步骤表抓日志，并把观察写入记录模板。"
}

cmd_capture() {
  local log="${1:-$B_DIR/log-$(date -u +%Y%m%d-%H%M%S).log}"
  local secs="${2:-120}"
  local port="${SERIAL_PORT:-/dev/ttyACM0}"
  mkdir -p "$(dirname "$log")"
  hdr "B-capture: $port -> $log (${secs}s)"
  if [ ! -e "$port" ]; then
    say "error: 串口设备不存在: $port"
    say "WSL 前置: Windows 侧 usbipd attach --wsl --busid <BUSID>；Linux 侧 sudo usermod -aG dialout \$USER 后重登。"
    say "替代: 用真机 panic/绿条界面拍照，或 Windows 串口工具保存日志；然后运行 B-bisect.sh checklog <log>"
    return 2
  fi
  if python3 -c 'import serial' 2>/dev/null; then
    python3 - "$port" "$log" "$secs" <<'PY'
import serial, sys, time
port, log, secs = sys.argv[1], sys.argv[2], float(sys.argv[3])
deadline = time.monotonic() + secs
with serial.Serial(port, 115200, timeout=0.5) as stream, open(log, "wb") as out:
    while time.monotonic() < deadline:
        data = stream.read(4096)
        if data:
            out.write(data)
            out.flush()
print(f"captured -> {log}")
PY
  else
    stty -F "$port" 115200 cs8 -cstopb -parenb raw -echo 2>/dev/null || { say "stty 失败: 检查权限(dialout) 与端口"; return 2; }
    timeout "$secs" cat "$port" > "$log" 2>/dev/null || true
    say "captured -> $log"
  fi
  if [ ! -s "$log" ]; then
    say "error: 没有抓到字节（端口无输出/未连接真机）"
    return 2
  fi
  say "bytes=$(wc -c < "$log") lines=$(wc -l < "$log")"
  cmd_checklog "$log"
}

cmd_checklog() {
  local log="${1:?usage: checklog LOG_FILE}"
  [ -f "$log" ] || { say "error: log 不存在: $log"; return 2; }
  hdr "B-checklog: $log"
  python3 - "$log" <<'PY'
import re, sys
from pathlib import Path
path = Path(sys.argv[1])
text = path.read_text(errors="replace")
lines = text.splitlines()
print(f"lines={len(lines)} bytes={len(text.encode('utf-8', 'replace'))}")
CATEGORIES = {
    "R1_systemos_cryptex_dyld": r"shared_region|SharedCache|DYLD_SHARED_CACHE|dyld_shared_cache|not on process|scdir|preboot|SystemOS|cryptex|Cryptex|skipIgnition|skipping.*cache|cache=0/0|cache=\d+/\d+",
    "R2_root_uuid_window": r"Waiting for signed UUID|NativeUfs|published .*OS|root start failed|root preparation failed|APFS.*uuid|root-matching|95B5AC16|97A3EB1A|556915A0|no valid root manifest|IOService.*root|media report",
    "R3_codesign_trustcache_amfi": r"AMFI|cs_debug|CS_VALIDATE|cs_validate|EBADEXEC|code signature|trust cache|trustcache|TrustCache|bad hash|_cs_native4k|native4k|Kernel is not signed|cs_blob|amfi",
    "R4_bootargs": r"build-tag=|kernel_args|boot-arg|unsecure_cache|launchd_unsecure_cache|boot-progress|kona-publish-reverse|kona-allow-unverified|kona-cs-attach-nocheck|amfi_get_out_of_my_way",
    "R5_data_launchd": r"mount\[|mount -P|boot-manifest-hash|/private/var|launchd.*(exit|crash|died|kill)|exited: 0|pid 1|watchdogd|Data volume|data volume",
    "R6_memory_sharedregion": r"memory snapshot|vm_page_free|jetsam|out of memory|panic.*alloc|shared region|shared_region_map|pmap|bootstrap.*page",
    "R7_emitter": r"cache=0/0|exit 0|exited: 0|exited with status 0",
}
MARKERS = r"unixnu|DARWINBOOT:|load_init_program|attempting to load|AppleACPIPlatform|IOAPFS|panic\(|Panic\(|Kernel panic|boot-progress|offline owner|native_owner_cache"
for label, pattern in CATEGORIES.items():
    hits = [(i + 1, line) for i, line in enumerate(lines) if re.search(pattern, line, re.I)]
    print(f"\n[{label}] hits={len(hits)}")
    for lineno, line in hits[:20]:
        print(f"  {lineno:6d}: {line[:240]}")
print("\n[markers] 关键行（前 40）")
markers = [(i + 1, line) for i, line in enumerate(lines) if re.search(MARKERS, line)]
for lineno, line in markers[:40]:
    print(f"  {lineno:6d}: {line[:240]}")
print("\n结论提示:")
print("  - R1 hits 且出现 shared_region/not on process/cache=0/0: dyld 未命中共享缓存；需要确认 SystemOS/cryptex 是否挂载且路径/ignition 标志正确。")
print("  - R2 hits 且 Waiting for signed UUID/root start failed/no valid root manifest: 根卷匹配/窗口/UUID 失败，先修 R2 再看 R1。")
print("  - R3 hits 且 AMFI/CS_VALIDATE/EBADEXEC/bad hash: 签名/trust cache/AMFI 拒绝，支持 R3。")
print("  - R4 hits: 记录实际 kernel_args 和 build-tag，用于区分基线与分支（单行不单独定根因）。")
print("  - R5 hits 且 mount[3] 66/boot-manifest-hash/launchd exited 0: Data 卷/早期 launchd 任务或 launchd 自身退出，支持 R5（与 R1/R3 不同症状）。")
print("  - R6 hits: 内存/页表/shared region 失败，支持 R6。")
print("  - 无任何 hits: 日志不完整或串口未启用（qcom-usb-debug=1）；需要完整串口日志或 panic 照片，结论=资料不足。")
PY
}

case "${1:-}" in
  args) shift; cmd_args "$@" ;;
  snapshot) shift; cmd_snapshot "$@" ;;
  build) shift; cmd_build "$@" ;;
  capture) shift; cmd_capture "$@" ;;
  checklog) shift; cmd_checklog "$@" ;;
  -h|--help|help|"")
    sed -n '2,22p' "${BASH_SOURCE[0]}" ;;
  *)
    say "unknown mode: $1"; sed -n '2,22p' "${BASH_SOURCE[0]}"; exit 2 ;;
esac
