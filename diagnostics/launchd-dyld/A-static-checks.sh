#!/usr/bin/env bash
# A. Static determination for the IN2020 "launchd exits 0 / dyld cache=0/0" case.
# Read-only for the repositories; every output goes under $REPORT_DIR/A-static/.
# Usage:
#   A-static-checks.sh                 # run A0..A4
#   A-static-checks.sh A0 A2           # run selected steps
# Optional overrides (environment): UNIXNU_DIR DEVICE_DIR OUT_DIR REPORT_DIR
#   KERNEL=/path/kernel.macho BOOT_IMG=/path/boot.img PAYLOAD_IMG=/path/payload.img
#   PAYLOAD_JSON=... BOOT_JSON=... KERNEL_JSON=... XNU_INPUTS_JSON=...
#   TRUST_CACHE=... DYLD_CACHE=... USERDATA_ROOT_IMG=... KERNEL_ELF=...
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
. "$HERE/env.sh"

A_DIR="$REPORT_DIR/A-static"
mkdir -p "$A_DIR"
SUMMARY="$A_DIR/summary.txt"
: > "$SUMMARY"

note() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }
strings_filter() {
  if diag_have strings; then
    strings -a "$1"
  else
    grep -aoE '[[:print:]]{4,}' "$1" || true
  fi
}
hdr() { printf '\n===== %s =====\n' "$*" | tee -a "$SUMMARY"; }
run_a() { case " ${STEPS[*]} " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

if [ "$#" -gt 0 ]; then
  STEPS=("$@")
else
  STEPS=(A0 A1 A2 A3 A4)
fi

note "A. Static determination  (NOT executed against real images in this cloud workspace)"
note "date=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
note "UNIXNU_DIR=$UNIXNU_DIR"
note "DEVICE_DIR=$DEVICE_DIR"
note "OUT_DIR=$OUT_DIR"
note "REPORT_DIR=$REPORT_DIR"

# ---------------------------------------------------------------------------
# A0: source fingerprint (branch, patches, build-pipeline signals)
# ---------------------------------------------------------------------------
if run_a A0; then
  hdr "A0 源码指纹（分支 / 补丁 / 构建管线信号）"
  {
    echo "== core git =="
    git -C "$UNIXNU_DIR" rev-parse HEAD 2>&1 || true
    git -C "$UNIXNU_DIR" branch --show-current 2>&1 || true
    git -C "$UNIXNU_DIR" status --porcelain 2>&1 | head -40 || true
    echo "== device git =="
    git -C "$DEVICE_DIR" rev-parse HEAD 2>&1 || true
    git -C "$DEVICE_DIR" branch --show-current 2>&1 || true
    git -C "$DEVICE_DIR" status --porcelain 2>&1 | head -40 || true
  } > "$A_DIR/A0-git.txt"
  note "git 状态已写入 $A_DIR/A0-git.txt"

  python3 - "$UNIXNU_DIR" "$DEVICE_DIR" "$A_DIR" <<'PY' | tee -a "$SUMMARY"
import re, sys
from pathlib import Path

unixnu, device, out = map(Path, sys.argv[1:4])

def read(p):
    try:
        return p.read_text(errors="replace")
    except OSError:
        return ""

def non_comment_lines(path):
    return [line.strip() for line in read(path).splitlines()
            if line.strip() and not line.lstrip().startswith("#")]

arch_series = read(unixnu / "profiles/arch/arm64/patches/xnu-8796/series")
arch_series_lines = non_comment_lines(unixnu / "profiles/arch/arm64/patches/xnu-8796/series")
os_profile = read(unixnu / "profiles/os/ios-16.5-20F66/profile.toml")
bindings = read(unixnu / "scripts/build-virtio-mmio-bindings.py")
baseline = read(unixnu / "scripts/build-xnu-4k-baseline.sh")
dev_series = non_comment_lines(device / "patches/xnu/series")
dev_series_text = "\n".join(dev_series)
dev_defconfig = read(device / "configs/instantnoodlep_defconfig")
ufs_cpp = device / "drivers/KonaUfs/NativeUfs.cpp"
ufs_text = read(ufs_cpp)

signals = {
    "core_arch_series_has_sheng_platform_power": any("sheng-platform-power" in l for l in arch_series_lines),
    "core_has_sheng_platform_power_patch_file": (unixnu / "patches/xnu/sheng-platform-power.patch").is_file(),
    "core_has_offline_owner_patches": sorted(p.name for p in (unixnu / "patches/xnu").glob("offline-owner-*.patch")),
    "core_owner_union_build_switch": "XNU_OWNER_UNION_SYSTEMOS" in baseline,
    "core_owner_cache_mount_build_switch": "XNU_OWNER_CACHE_MOUNT" in baseline,
    "core_has_diagnostic_patches_key": "diagnostic_patches" in os_profile,
    "core_bindings_supports_KonaUfs": "KonaUfs" in bindings,
    "core_has_audit_storage_interface_static": (unixnu / "scripts/audit-storage-interface-static.py").is_file(),
    "core_has_zzz_boot_progress_patch": (unixnu / "patches/xnu/zzz-boot-progress.patch").is_file(),
    "device_series_lines": len(dev_series),
    "device_series_entries": dev_series,
    "device_series_has_zzz": any("zzz-" in l for l in dev_series),
    "device_series_owner_union_dyld_entries": [l for l in dev_series if re.search(r"owner|union|dyld|systemos|cache", l, re.I)],
    "device_defconfig_has_SHENG_PMGR_y": bool(re.search(r"^CONFIG_XNU_SHENG_PMGR\s*=\s*y\s*$", dev_defconfig, re.M)),
    "device_defconfig_has_NATIVE_UFS_y": bool(re.search(r"^CONFIG_XNU_NATIVE_UFS\s*=\s*y\s*$", dev_defconfig, re.M)),
    "device_defconfig_has_OWNER_DATA_MOUNT": "CONFIG_XNU_OWNER_DATA_MOUNT" in dev_defconfig,
    "device_kona_ufs_nativeufs_lines": len(ufs_text.splitlines()),
    "device_kona_ufs_has_kona_publish_reverse": "kona-publish-reverse" in ufs_text,
    "device_kona_ufs_has_startRoot": "startRoot (" in ufs_text,
    "device_kona_ufs_signedVolumeUuid": "signedVolumeUuid" in ufs_text,
    "device_has_board_root_match_volume_uuid": "root_match_volume_uuid" in read(device / "board.toml"),
}

ufs_line = (
    signals["core_bindings_supports_KonaUfs"]
    or signals["device_kona_ufs_has_kona_publish_reverse"]
    or signals["device_series_has_zzz"]
    or bool(signals["device_series_owner_union_dyld_entries"])
    or signals["device_defconfig_has_OWNER_DATA_MOUNT"]
)
pmgr_line = (
    signals["core_arch_series_has_sheng_platform_power"]
    or signals["device_defconfig_has_SHENG_PMGR_y"]
)

if ufs_line and pmgr_line:
    classification = "mixed-or-merged (UFS/dyld + PMGR signals both present)"
elif ufs_line:
    classification = "ufs-dyld mainline signal"
elif pmgr_line:
    classification = "feat/pmgr-nub signal"
else:
    classification = "no UFS/dyld or PMGR pipeline signal (clean main or unrelated branch)"

for key, value in signals.items():
    print(f"A0 signal {key} = {value!r}")
print(f"A0 RESULT source-classification = {classification}")

env_lines = [
    f"SOURCE_CLASS={classification!r}",
    f"UNIXNU_DIR={str(unixnu)!r}",
    f"DEVICE_DIR={str(device)!r}",
]
(out / "A0-source.env").write_text("\n".join(env_lines) + "\n")
PY

  note ""
  note "A0 期望输出与结论："
  note "  期望: A0-source.env 与 summary.txt 记录分支、HEAD、脏状态和上述信号。"
  note "  - source-classification 以 'no UFS/dyld or PMGR pipeline signal' 开头: 本 checkout 既无 UFS/dyld 主线管线也无 PMGR 主线；"
  note "    按设备仓 docs-audit/remediation.md §12，它不能完成 build kernel+build payload，镜像不可能来自它。"
  note "    结论: 来源未确认（R7 前置）；不要用该树的产物推断 R1–R6，先取镜像的 kernel.json/payload.json 与构建分支。"
  note "  - source-classification 含 'ufs-dyld': 预期 device series/补丁含 zzz-*/owner/union，core 应有 KonaUfs bindings(69d9601)、"
  note "    offline-owner-*.patch；NativeUfs.cpp 预期含 kona-publish-reverse 解析点（>3900 行）。结论: 继续 A1–A4，重点 R1/R2/R3。"
  note "  - source-classification 含 'feat/pmgr-nub': 预期 core arch series 含 sheng-platform-power.patch、defconfig 含 CONFIG_XNU_SHENG_PMGR=y；"
  note "    设备仓 remedition §10.1 称该分支只保留 10 条补丁、诊断补丁已移除。结论: 若无 owner union/dyld 补丁，R1（SystemOS/union 组合缺失）优先级最高；用 A1/A2/A4 确认。"
  note "  - device_kona_ufs_nativeufs_lines 若约 2309 且无 kona-publish-reverse: 与 board.toml:154 注释（NativeUfs.cpp:3956）不符，"
  note "    说明本 checkout 的 KonaUfs 不是镜像用的版本（记录为来源差异，不据此下根因结论）。"
fi

# ---------------------------------------------------------------------------
# Helper: locate payload/boot JSONs
# ---------------------------------------------------------------------------
PAYLOAD_JSON="${PAYLOAD_JSON:-$OUT_DIR/payload/payload.json}"
BOOT_JSON="${BOOT_JSON:-$OUT_DIR/boot/boot.json}"
KERNEL_JSON="${KERNEL_JSON:-$OUT_DIR/kernel/kernel.json}"
XNU_INPUTS_JSON="${XNU_INPUTS_JSON:-$OUT_DIR/xnu-inputs.json}"

# ---------------------------------------------------------------------------
# A1: artifact records (payload.json / boot.json / kernel.json / xnu-inputs.json)
# ---------------------------------------------------------------------------
if run_a A1; then
  hdr "A1 产物记录指纹（payload.json / boot.json / kernel.json / xnu-inputs.json）"
  PAYLOAD_JSON="$PAYLOAD_JSON" BOOT_JSON="$BOOT_JSON" KERNEL_JSON="$KERNEL_JSON" \
  XNU_INPUTS_JSON="$XNU_INPUTS_JSON" python3 - "$DEVICE_DIR" "$UNIXNU_DIR" "$A_DIR" <<'PY' | tee -a "$SUMMARY"
import json, os, sys
from pathlib import Path

device, unixnu, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])

def load_env_path(name, default):
    return Path(os.environ.get(name) or default)

payload_path = load_env_path("PAYLOAD_JSON", "")
boot_path = load_env_path("BOOT_JSON", "")
kernel_json_path = load_env_path("KERNEL_JSON", "")
xnu_inputs_path = load_env_path("XNU_INPUTS_JSON", "")

def load_json(path):
    try:
        return json.loads(path.read_text())
    except Exception as error:
        return None

payload = load_json(payload_path)
boot = load_json(boot_path)
kernel_json = load_json(kernel_json_path)
xnu_inputs = load_json(xnu_inputs_path)

KNOWN_KERNELS = {
    "6d81256f71e7fe6bff58a7fcc078997406f6cccb6d67c7a5cff5090ab911210e": "clean-main formal build 2026-12-11 (remediation §2/§7.2)",
    "bb88552f4b650bdea43c2bc0b8d63e6e925bddbbddca35c0f4bcbb0a283c9a49": "clean-main diagnostic build 2026-12-11 (remediation §7.3)",
    "7d789dd8b17695b80565bc97a3bbfcdcc26217dd2630e17c146787aa0f30baf4": "clean-main + locally injected KonaUfs bindings/storage artifact (remediation §12.3)",
}
TRUST_KNOWN = {
    "df0f60fd05b7c312ad0fddb5c85d8adf97b487e8500518337bc4cbde3ca73ea7": "StaticTrustCache (66,265 B)",
    "a05cfb08cc835ccf5111d848e5cf2137f3b366b846e695e13838f64d3e04381c": "raw trst from IMG4 096-04088-077.dmg.trustcache (66,240 B)",
    "501fa23c4620e68e48b91bd2ba8d74251d4fbe37147290650cf717bbef619616": "Cryptex1,SystemTrustCache (1,511 B)",
}
FORMAL_ARGS = ["-v", "debug=0x14e", "boot-progress=1", "-no_slto_panic", "kextlog=0xfff",
               "native-ufs-root=1", "pmgr=2", "qcom-usb-debug=1", "kona-publish-reverse=1", "build-tag=in2020"]

print(f"A1 files payload={payload_path} exists={payload_path.is_file()}")
print(f"A1 files boot={boot_path} exists={boot_path.is_file()}")
print(f"A1 files kernel={kernel_json_path} exists={kernel_json_path.is_file()}")
print(f"A1 files xnu-inputs={xnu_inputs_path} exists={xnu_inputs_path.is_file()}")

def show(name, obj):
    if obj is None:
        print(f"A1 {name}: missing or unreadable JSON")
        return
    print(f"A1 {name} keys: {sorted(obj.keys())}")

for name, obj in (("payload", payload), ("boot", boot), ("kernel", kernel_json), ("xnu-inputs", xnu_inputs)):
    show(name, obj)

def kernel_args_of(payload, boot):
    for src in (payload, boot):
        if isinstance(src, dict) and src.get("kernel_args"):
            args = src["kernel_args"]
            return args.split() if isinstance(args, str) else list(args)
    return []

def report_args(args):
    if not args:
        print("A1 kernel_args: not present in payload.json/boot.json")
        return
    print(f"A1 kernel_args ({len(args)}): {' '.join(args)}")
    diag = [a for a in args if a.split("=", 1)[0] in
            ("amfi_get_out_of_my_way", "kona-allow-unverified", "kona-cs-attach-nocheck", "cs_debug")]
    print(f"A1 kernel_args diagnostic_switches: {diag}")
    for key in ("launchd_unsecure_cache", "kona-cryptex-mount", "kona-publish-reverse", "native-ufs-root", "pmgr"):
        hit = [a for a in args if a.split("=", 1)[0] == key]
        if hit:
            print(f"A1 kernel_args {key}: {hit}")
    if args == FORMAL_ARGS:
        print("A1 kernel_args equals clean-main formal set (10 items)")

report_args(kernel_args_of(payload, boot))

if isinstance(payload, dict):
    for key in ("kernel_sha256", "payload_kernel_sha256", "adt_sha256", "trust_cache_sha256",
                "trust_cache_fileset_sha256", "trust_cache_format", "data_ramdisk_sha256",
                "payload_sha256", "size_mib", "panic_screen", "hardware_tested"):
        if key in payload:
            print(f"A1 payload.{key} = {payload.get(key)}")
    ks = payload.get("kernel_sha256") or payload.get("payload_kernel_sha256")
    if ks:
        print(f"A1 kernel-hash-match: {KNOWN_KERNELS.get(str(ks).lower(), 'not a clean-main recorded hash (other branch/image, or rebuilt)')}")
    for key in ("trust_cache_sha256", "trust_cache_fileset_sha256"):
        value = payload.get(key)
        if value and value in TRUST_KNOWN:
            print(f"A1 trust_cache match {key}: {TRUST_KNOWN[value]}")
    allowed = []
    try:
        import tomllib
        board = tomllib.loads((device / "board.toml").read_text())
        allowed = board.get("payload", {}).get("trust_cache_sha256", [])
    except Exception:
        pass
    if allowed:
        print(f"A1 board.toml allowed trust_cache_sha256 ({len(allowed)}): {allowed}")
    if payload.get("trust_cache_sha256") and "501fa23c4620e68e48b91bd2ba8d74251d4fbe37147290650cf717bbef619616" not in allowed:
        print("A1 trust_cache warning: board allow-list lacks the Cryptex1,SystemTrustCache hash 501fa23c...")

if isinstance(boot, dict):
    for key in ("header_version", "size_mib", "ramdisk_address", "dtb_address", "reproducible",
                "reproducible_reason", "shim_bytes", "hardware_tested"):
        if key in boot:
            print(f"A1 boot.{key} = {boot.get(key)}")
    for key in ("kernel_sha256", "dtb_sha256", "fd_sha256", "sha256"):
        if key in boot and key not in ("kernel_sha256",):
            print(f"A1 boot.{key} = {boot.get(key)}")

if isinstance(kernel_json, dict):
    for key in ("diagnostic_amfi", "prelink_inputs", "prelink_key", "sha256", "candidate_sha256"):
        if key in kernel_json:
            value = kernel_json.get(key)
            if key == "prelink_key" and isinstance(value, dict):
                value = {k: value[k] for k in sorted(value) if "sha" in k or k in ("diagnostic_amfi", "tool")}
            print(f"A1 kernel.json.{key} = {json.dumps(value, ensure_ascii=False)[:1200]}")

filtered = []
if isinstance(xnu_inputs, dict):
    patches = xnu_inputs.get("patches", [])
    print(f"A1 xnu-inputs commit = {xnu_inputs.get('commit')}")
    print(f"A1 xnu-inputs patch_count = {len(patches)}")
    import re
    for item in patches:
        text = item.get("path", "") if isinstance(item, dict) else str(item)
        if re.search(r"(owner|union|dyld|systemos|cache|boot-progress|sheng-platform|zzz|rootauth|map-track)", text, re.I):
            filtered.append(text)
    print(f"A1 xnu-inputs notable_patches ({len(filtered)}):")
    for line in filtered:
        print(f"  {line}")
PY

  note ""
  note "A1 期望输出与结论："
  note "  期望: payload.json/boot.json/kernel.json/xnu-inputs.json 存在并打印 kernel_sha256、kernel_args、trust cache、xnu-inputs 补丁集。"
  note "  - 四个 JSON 都缺失: 结论=资料不足（需向镜像构建者索取 payload.json/boot.json/kernel.json 或提供 KERNEL/BOOT_IMG）；不能判定 R1–R6。"
  note "  - kernel_sha256 命中 6d81256f…/bb88552f…/7d789dd8…: 镜像来自 clean-main（或 main 局部注入）而非 UFS/dyld 主线；"
  note "    按 remediation §12 该线不带 owner union/dyld 组合；若仍观察到 launchd 退出，先将其视为来源/参数问题（R4/R7），再取真实分支产物。"
  note "  - kernel_args 含 amfi_get_out_of_my_way/kona-allow-unverified/kona-cs-attach-nocheck/cs_debug: 诊断镜像（R3/R4 相关，记录基线不同）。"
  note "  - kernel_args 含 launchd_unsecure_cache=1 或 kona-cryptex-mount=1: 两仓当前源码都无解析点（remediation C3 把 kona-cryptex-mount 列为无效），"
  note "    说明镜像来自别的分支/补丁集（R4/R7），需用 A2 确认内核字符串是否存在解析点。"
  note "  - trust_cache_sha256 是 df0f60fd/a05cfb08 而不是 501fa23c: SystemOS/Cryptex1 trust cache 未随 payload 进入，支持 R3（或需 --owner-trust-cache bundle 才能带上）。"
  note "  - xnu-inputs.json notable_patches 含 offline-owner-*/zzz-*: 支持 UFS/dyld（或 bring-up）来源；不含则倾向 clean-main/pmgr-nub 或未带 dyld 组合。"
fi

# ---------------------------------------------------------------------------
# A2: locate the emitter of "cache=..." and inspect kernel symbols/strings
# ---------------------------------------------------------------------------
extract_kernel_from_boot() {
  # Inputs: BOOT_IMG, BOOT_JSON, OUT dir. Writes extracted payload + kernel.macho under A_DIR.
  [ -f "$BOOT_IMG" ] || return 1
  diag_have python3 || return 1
  python3 - "$BOOT_IMG" "$BOOT_JSON" "$DEVICE_DIR" "$A_DIR" <<'PY'
import json, sys
from pathlib import Path
boot_img, boot_json, device, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4])
offset, size = None, None
try:
    boot = json.loads(boot_json.read_text())
    ra = boot.get("ramdisk_address")
    if isinstance(ra, str) and ra:
        offset = int(ra, 0)
    sm = boot.get("size_mib")
    if sm:
        size = int(sm) * 1024 * 1024
except Exception:
    pass
if offset is None or size is None:
    try:
        import tomllib
        board = tomllib.loads((device / "board.toml").read_text())
        size = size or int(board.get("payload", {}).get("size_mib", 128)) * 1024 * 1024
        offset = offset if offset is not None else int(board.get("bootimg", {}).get("image", {}).get("ramdisk_offset", 0x2400000))
    except Exception:
        pass
if offset is None or size is None:
    raise SystemExit("boot.json has no ramdisk_address/size_mib; pass PAYLOAD_IMG instead")
with boot_img.open("rb") as src, (out / "payload-from-boot.img").open("wb") as dst:
    src.seek(offset)
    remaining = size
    while remaining > 0:
        chunk = src.read(min(1 << 20, remaining))
        if not chunk:
            break
        dst.write(chunk)
        remaining -= len(chunk)
print(f"extracted payload image: offset={offset:#x} bytes={size}")
PY
}

if run_a A2; then
  hdr "A2 定位 'cache=' 发射者（kernel.macho / dyld cache 字符串 + 符号）"
  BOOT_IMG="${BOOT_IMG:-$OUT_DIR/boot/boot.img}"
  PAYLOAD_IMG="${PAYLOAD_IMG:-$OUT_DIR/payload/payload.img}"
  if [ -z "${KERNEL:-}" ] || [ ! -f "${KERNEL:-}" ]; then
    KERNEL="$OUT_DIR/kernel/kernel.macho"
  fi
  if [ ! -f "$KERNEL" ]; then
    note "kernel.macho 不在 $KERNEL；尝试从 payload.img 或 boot.img 解出（mtools 需要已安装）"
    if [ ! -f "$PAYLOAD_IMG" ] && [ -f "$BOOT_IMG" ]; then
      extract_kernel_from_boot > "$A_DIR/A2-extract.txt" 2>&1 || true
      cat "$A_DIR/A2-extract.txt" | tee -a "$SUMMARY" || true
      if [ -f "$A_DIR/payload-from-boot.img" ]; then PAYLOAD_IMG="$A_DIR/payload-from-boot.img"; fi
    fi
    if [ -f "$PAYLOAD_IMG" ] && diag_have mcopy; then
      mcopy -o -i "$PAYLOAD_IMG" ::/EFI/UniXNU/Payloads/kernel.macho "$A_DIR/kernel-from-payload.macho" 2> "$A_DIR/A2-mcopy.txt" || true
      mcopy -o -i "$PAYLOAD_IMG" ::/EFI/UniXNU/Payloads/kernel.macho.adt "$A_DIR/kernel.macho.adt" 2>> "$A_DIR/A2-mcopy.txt" || true
      mcopy -o -i "$PAYLOAD_IMG" ::/EFI/UniXNU/unixnu.toml "$A_DIR/unixnu.from-payload.toml" 2>> "$A_DIR/A2-mcopy.txt" || true
      cat "$A_DIR/A2-mcopy.txt" | tee -a "$SUMMARY" || true
      if [ -f "$A_DIR/kernel-from-payload.macho" ]; then KERNEL="$A_DIR/kernel-from-payload.macho"; fi
    else
      note "无法解包: PAYLOAD_IMG 不存在或缺少 mcopy（mtools）。可显式传 KERNEL=/path/kernel.macho 或 PAYLOAD_IMG=/path/payload.img。"
    fi
  fi

  if [ -f "$KERNEL" ]; then
    note "使用内核: $KERNEL (sha256=$(sha256sum "$KERNEL" | awk '{print $1}'))"
    if diag_have strings || diag_have grep; then
      strings_filter "$KERNEL" | grep -nE 'cache=|cache=%|cache=[0-9]' > "$A_DIR/A2-kernel-cache-strings.txt" 2>/dev/null || true
      grep -nE 'shared_region|DYLD_SHARED_CACHE|dyld_shared_cache|skipIgnition|launchd_unsecure_cache|kona-publish-reverse|kona-cryptex-mount|boot-progress' \
        <(strings_filter "$KERNEL") > "$A_DIR/A2-kernel-related-strings.txt" 2>/dev/null || true
      strings_filter "$KERNEL" | grep -nE 'AMFI: No PMGR|load_init_program|not attaching without policy|offline owner SystemOS mount failed|root preparation failed' \
        > "$A_DIR/A2-kernel-markers.txt" 2>/dev/null || true
      strings_filter "$KERNEL" | grep -E '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}' \
        | sort -u > "$A_DIR/A2-kernel-uuids.txt" 2>/dev/null || true
      note "kernel 内 'cache=' 行数: $(wc -l < "$A_DIR/A2-kernel-cache-strings.txt" | tr -d ' ')"
      [ -s "$A_DIR/A2-kernel-cache-strings.txt" ] && head -20 "$A_DIR/A2-kernel-cache-strings.txt" | tee -a "$SUMMARY"
      note "kernel 内相关字符串（前 25 行，完整见 A2-kernel-related-strings.txt）:"
      head -25 "$A_DIR/A2-kernel-related-strings.txt" | tee -a "$SUMMARY" || true
      note "kernel 内关键标记（完整见 A2-kernel-markers.txt）:"
      head -20 "$A_DIR/A2-kernel-markers.txt" | tee -a "$SUMMARY" || true
      note "kernel 内 UUID 字符串（完整见 A2-kernel-uuids.txt）:"
      cat "$A_DIR/A2-kernel-uuids.txt" | tee -a "$SUMMARY" || true
    else
      note "缺少 strings 与 grep，跳过 kernel 字符串扫描。"
    fi

    NM=()
    if diag_have llvm-nm; then NM=(llvm-nm); elif diag_have xcrun; then NM=(xcrun nm); elif diag_have nm; then NM=(nm); fi
    if [ "${#NM[@]}" -gt 0 ]; then
      { "${NM[@]}" -n "$KERNEL" 2>/dev/null || "${NM[@]}" "$KERNEL" 2>/dev/null || true; } \
        | grep -E '_native_owner_cache_|_native_owner_data_|_native_owner_root_|_sheng_pmgr_run|_cs_native4k_|_dyld_flags|_shared_region_map|_kona_' \
        > "$A_DIR/A2-kernel-symbols.txt" || true
      note "符号命中（${NM[*]}；完整见 A2-kernel-symbols.txt）:"
      cat "$A_DIR/A2-kernel-symbols.txt" | tee -a "$SUMMARY" || true
      for pat in _native_owner_cache_stage _native_owner_cache_status _native_owner_cache_dyld_flags _sheng_pmgr_run _cs_native4k_full_blocks _dyld_flags; do
        if grep -q " ${pat}\$" "$A_DIR/A2-kernel-symbols.txt" 2>/dev/null || grep -q " ${pat}\b" "$A_DIR/A2-kernel-symbols.txt" 2>/dev/null; then
          note "  符号存在: $pat"
        else
          note "  符号不存在: $pat"
        fi
      done
    else
      note "没有 nm/llvm-nm/xcrun，跳过符号检查。"
    fi

    DYLD_CACHE="${DYLD_CACHE:-}"
    if [ -z "$DYLD_CACHE" ]; then
      for cand in "$UNIXNU_DIR/.cache/firmware/target-volumes/os-mount/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e" \
                  "$UNIXNU_DIR/.cache/firmware/target-volumes/systemos-mount/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e"; do
        [ -f "$cand" ] && { DYLD_CACHE="$cand"; break; }
      done
    fi
    if [ -n "$DYLD_CACHE" ] && [ -f "$DYLD_CACHE" ] && { diag_have strings || diag_have grep; }; then
      note "dyld cache: $DYLD_CACHE (sha256=$(sha256sum "$DYLD_CACHE" | awk '{print $1}'))"
      strings_filter "$DYLD_CACHE" | grep -nE 'cache=' > "$A_DIR/A2-dyldcache-cache-strings.txt" 2>/dev/null || true
      note "dyld cache 内 'cache=' 行数: $(wc -l < "$A_DIR/A2-dyldcache-cache-strings.txt" | tr -d ' ')"
      head -20 "$A_DIR/A2-dyldcache-cache-strings.txt" | tee -a "$SUMMARY" || true
    else
      note "未提供/未找到 DYLD_CACHE（可用 DYLD_CACHE=/path/dyld_shared_cache_arm64e 指定），跳过 dyld cache 字符串扫描。"
    fi
  else
    note "仍未找到 kernel.macho；A2 无法执行。"
  fi

  note ""
  note "A2 期望输出与结论："
  note "  - A2-kernel-cache-strings.txt 非空: 'cache=' 发射者在 kernel 内（很可能是分支上的诊断 print）；用命中字符串/地址结合日志上下文继续，"
  note "    结论先记 R7（发射者已定位到内核），再按该 print 的计数含义归入 R1/R3。"
  note "  - kernel 无命中但 dyld cache 或 launchd/dyld 有命中: 发射者在用户态 dyld/launchd；支持 R1/R3（dyld 找不到或拒绝共享缓存）。"
  note "  - 两处都无命中: 该字符串不来自本镜像的 kernel/dyld 缓存；不要猜测，需提供原始日志行和来源，结论 R7/资料不足。"
  note "  - kernel 符号 _native_owner_cache_stage/_status/_dyld_flags 存在: owner SystemOS 挂载/dyld flags(bit3 skipIgnition) 已编入，重点 R1/R2；"
  note "    不存在则 owner cache/union 链不在该内核，R1（未组合 SystemOS）或 R4（旧参数/旧路径）优先。"
  note "  - _sheng_pmgr_run 存在: PMGR 主线已链接（pmgr-nub 或 UFS 主线含 PMGR）；不存在且 kernel_args 有 native-ufs-root=1: 与 payload 守卫矛盾，说明产物非本树。"
  note "  - A2-kernel-uuids.txt 中的 UUID: 若只有 95B5AC16…（stale）而没有 97A3EB1A…/556915A0…，结合 A3 判定 R2；"
  note "    若出现编译期 owner UUID，记录用于和 A3 对照。"
  note "  - A2-kernel-markers.txt 出现 'offline owner SystemOS mount failed' 等字符串: owner 挂载代码在；AMFI/cs 标记用于 R3。"
fi

# ---------------------------------------------------------------------------
# A3: root volume UUID / ADT root-matching / userdata APSB
# ---------------------------------------------------------------------------
if run_a A3; then
  hdr "A3 根卷 UUID、ADT root-matching 与 userdata APSB"
  python3 - "$UNIXNU_DIR" "$DEVICE_DIR" "$A_DIR" <<'PY' | tee -a "$SUMMARY"
import sys
from pathlib import Path
unixnu, device, out = map(Path, sys.argv[1:4])
try:
    import tomllib
except ImportError:
    print("A3 python < 3.11 (tomllib missing)"); raise SystemExit(0)

def load_toml(path):
    try:
        return tomllib.loads(path.read_text())
    except Exception as error:
        return {"__error__": str(error)}

STALE_OS = "95b5ac16-83b3-4a89-8368-6f44a0bd86d2"
EVIDENCE_OS = "97a3eb1a-5218-4936-bc85-9574ec2c8cc9"
EVIDENCE_SYSTEMOS = "556915a0-5005-4de5-b3e4-6b489dbb4c1a"

def norm(uuid_text):
    return str(uuid_text).lower() if uuid_text else ""

def show(label, root_match, root_section):
    print(f"A3 {label}.root_match_volume_uuid = {root_match}")
    for key in ("os_volume_uuid", "systemos_volume_uuid", "app_volume_uuid"):
        if isinstance(root_section, dict) and root_section.get(key):
            print(f"A3 {label}.root.{key} = {root_section[key]}")
    rm = norm(root_match)
    if rm == STALE_OS:
        print(f"A3 {label} WARNING: root_match_volume_uuid is the stale APSB fragment 95b5ac16... (evidence says real 20F66 OS is {EVIDENCE_OS})")
    elif rm == EVIDENCE_OS:
        print(f"A3 {label}: root_match_volume_uuid matches the recorded 20F66 OS UUID")
    elif rm:
        print(f"A3 {label}: root_match_volume_uuid is neither the stale nor the recorded 20F66 OS UUID")
    osu = norm((root_section or {}).get("os_volume_uuid"))
    sysu = norm((root_section or {}).get("systemos_volume_uuid"))
    if osu == STALE_OS:
        print(f"A3 {label}.root.os_volume_uuid WARNING: stale 95b5ac16...")
    if osu == EVIDENCE_OS:
        print(f"A3 {label}.root.os_volume_uuid matches recorded OS UUID")
    if sysu:
        print(f"A3 {label}.root.systemos_volume_uuid: {sysu} (recorded SystemOS = {EVIDENCE_SYSTEMOS})")

board = load_toml(device / "board.toml")
if "__error__" not in board:
    adt = board.get("payload", {}).get("adt", {})
    show("board.toml", adt.get("root_match_volume_uuid"), board.get("root", {}))
else:
    print("A3 board.toml read error:", board["__error__"])

main_profile = load_toml(unixnu / "profiles/os/ios-16.5-20F66/profile.toml")
if "__error__" not in main_profile:
    show("core profile", main_profile.get("payload", {}).get("adt", {}).get("root_match_volume_uuid"), main_profile.get("root", {}))
else:
    print("A3 core profile read error:", main_profile["__error__"])

dev_profile = load_toml(device / "os-profiles/ios-16.5-20F66/profile.toml")
if "__error__" not in dev_profile:
    show("device snapshot profile", dev_profile.get("payload", {}).get("adt", {}).get("root_match_volume_uuid"), dev_profile.get("root", {}))
else:
    print("A3 device snapshot profile read error:", dev_profile["__error__"])
PY

  ADT_FILE="${ADT_FILE:-}"
  PAYLOAD_IMG="${PAYLOAD_IMG:-$OUT_DIR/payload/payload.img}"
  if [ -z "$ADT_FILE" ]; then
    for cand in "$OUT_DIR/payload/kernel.macho.adt" "$A_DIR/kernel.macho.adt"; do
      [ -f "$cand" ] && { ADT_FILE="$cand"; break; }
    done
  fi
  if [ -z "$ADT_FILE" ] && [ -f "$PAYLOAD_IMG" ] && diag_have mcopy; then
    mcopy -o -i "$PAYLOAD_IMG" ::/EFI/UniXNU/Payloads/kernel.macho.adt "$A_DIR/kernel.macho.adt" 2>> "$A_DIR/A2-mcopy.txt" || true
    [ -f "$A_DIR/kernel.macho.adt" ] && ADT_FILE="$A_DIR/kernel.macho.adt"
  fi
  if [ -n "$ADT_FILE" ] && [ -f "$ADT_FILE" ]; then
    note "ADT 文件: $ADT_FILE (sha256=$(sha256sum "$ADT_FILE" | awk '{print $1}'))"
    python3 "$UNIXNU_DIR/local-tools/adt-chosen.py" "$ADT_FILE" > "$A_DIR/A3-adt-chosen.txt" 2>&1 || true
    grep -nE 'root-matching|darwinboot-memory-size|boot-manifest-hash|osenvironment|mix-n-match' "$A_DIR/A3-adt-chosen.txt" | tee -a "$SUMMARY" || true
    python3 - "$ADT_FILE" <<'PY' | tee -a "$SUMMARY"
import re, sys
from pathlib import Path
data = Path(sys.argv[1]).read_bytes()
text = data.decode("latin-1")
uuids = sorted(set(m.upper() for m in re.findall(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", text)))
print("A3 ADT 内 UUID 字符串:", uuids)
xml = re.findall(r"<key>UUID</key><string>[^<]+</string>", text)
print("A3 ADT root-matching XML:", xml[:4])
PY
  else
    note "未找到 kernel.macho.adt（提供 ADT_FILE 或 PAYLOAD_IMG）；跳过 ADT 检查。"
  fi

  USERDATA_ROOT_IMG="${USERDATA_ROOT_IMG:-$OUT_DIR/userdata/userdata-root.img}"
  if [ -f "$USERDATA_ROOT_IMG" ]; then
    note "扫描 userdata-root.img 的 APSB 卷 UUID: $USERDATA_ROOT_IMG"
    python3 - "$USERDATA_ROOT_IMG" <<'PY' | tee -a "$SUMMARY"
import mmap, sys, uuid
from pathlib import Path
path = Path(sys.argv[1])
if path.stat().st_size > 32 * 1024**3:
    print("A3 userdata image >32 GiB; skip mmap scan"); raise SystemExit(0)
seen = {}
with path.open("rb") as handle:
    with mmap.mmap(handle.fileno(), 0, access=mmap.ACCESS_READ) as mm:
        pos = 0
        while True:
            index = mm.find(b"APSB", pos)
            if index < 0:
                break
            pos = index + 4
            block = index - 32
            if block >= 0 and block % 4096 == 0 and block + 4096 <= len(mm):
                ident = str(uuid.UUID(bytes=bytes(mm[block + 240:block + 256]))).upper()
                seen.setdefault(ident, block)
for ident, block in sorted(seen.items(), key=lambda item: item[1]):
    print(f"A3 APSB uuid={ident} first_block_offset={block:#x}")
if not seen:
    print("A3 no APSB block found")
PY
  else
    note "未找到 userdata-root.img（$USERDATA_ROOT_IMG），跳过真实卷 UUID 扫描。"
  fi

  note ""
  note "A3 期望输出与结论："
  note "  期望: board.toml / core profile / device snapshot 的 root_match_volume_uuid 与 [root] 键；ADT /chosen/root-matching；"
  note "        userdata-root.img 中 APSB 给出的 OS/SystemOS 卷 UUID（文档记录 OS=97A3EB1A-…、SystemOS=556915A0-…）。"
  note "  - 任一生效配置或 ADT root-matching 仍为 95b5ac16-…: 与记录的真实 20F66 OS UUID 97a3eb1a-… 不一致，"
  note "    且 95b5ac16 被 remediation §6 B3 记为同容器内 checksum 无效的 APSB 片段 → 支持 R2（根卷/UUID 匹配错误）。"
  note "  - 生效配置/ADT 为 97a3eb1a-…: 静态层面 R2 不成立；仍需上机 native-ufs-probe=11/12 核对实际 media UUID。"
  note "  - userdata APSB 的 OS UUID 不是 97a3eb1a-… 或 SystemOS 不是 556915a0-…: 刷入的 root 镜像与 profile 期望不一致（R2）。"
  note "  - ADT 里只有 root-matching/占位 boot-manifest-hash、没有 SystemOS/union/cryptex 节点: 与 devicetree.py 生成器一致；"
  note "    owner SystemOS 挂载是内核运行时行为（R1），不是 ADT 节点。"
fi

# ---------------------------------------------------------------------------
# A4: effective patch series / build switches / trust cache
# ---------------------------------------------------------------------------
if run_a A4; then
  hdr "A4 生效补丁序列、构建开关（.config/defconfig）与 trust cache"
  if [ -x "$UNIXNU_DIR/unixnu" ]; then
    if "$UNIXNU_DIR/unixnu" status --json -D "$DEVICE_DIR" --os "$OS_PROFILE" > "$A_DIR/A4-status.json" 2> "$A_DIR/A4-status.err"; then
      python3 - "$A_DIR/A4-status.json" <<'PY' | tee -a "$SUMMARY"
import json, re, sys
from pathlib import Path
data = json.loads(Path(sys.argv[1]).read_text())
print(f"A4 status output = {data.get('output')}")
print(f"A4 status configuration = {data.get('configuration')}")
patch_order = data.get("patch_order", [])
print(f"A4 status patch_order count = {len(patch_order)}")
for index, path in enumerate(patch_order, 1):
    if re.search(r"(owner|union|dyld|systemos|cache|boot-progress|sheng-platform|zzz|rootauth|map-track|qcom-usb)", path, re.I):
        print(f"  patch {index:02d} {path}")
board = data.get("board", {})
print("A4 status board.payload.kernel_args =", " ".join(board.get("payload", {}).get("kernel_args", [])))
PY
    else
      note "unixnu status --json 失败（见 $A_DIR/A4-status.err）:"
      head -10 "$A_DIR/A4-status.err" | tee -a "$SUMMARY" || true
      note "  (常见原因: 缺少 ../UniXNU-sm8250-common 或子模块未 fetch；这不影响 A0/A1/A2/A3 的结论)"
    fi
  else
    note "unixnu 不可执行: $UNIXNU_DIR/unixnu"
  fi

  CFG="$OUT_DIR/.config"
  if [ -f "$CFG" ]; then
    note ".config: $CFG (sha256=$(sha256sum "$CFG" | awk '{print $1}'))"
    for key in CONFIG_XNU_NATIVE_UFS CONFIG_XNU_QCOM_USB_DEBUG CONFIG_XNU_SHENG_PMGR CONFIG_XNU_SOURCE_CORECRYPTO14 \
               CONFIG_XNU_DT_PANIC_REGION CONFIG_XNU_NATIVE_AES CONFIG_XNU_NATIVE_CS_HASH_CACHE \
               CONFIG_XNU_OWNER_ROOT_AUDIT CONFIG_XNU_OWNER_ROOT_TRUST CONFIG_XNU_OWNER_CACHE_MOUNT \
               CONFIG_XNU_OWNER_CACHE_STARTUP CONFIG_XNU_OWNER_BOOT_MANIFEST CONFIG_XNU_OWNER_DATA_MOUNT \
               CONFIG_XNU_OWNER_UNION_SYSTEMOS CONFIG_XNU_OWNER_CRYPTEX_FILES CONFIG_XNU_OWNER_CACHE_CARRIER \
               CONFIG_XNU_OWNER_DATA_VOLUME_UUID; do
      line=$(grep -E "^${key}=" "$CFG" || true)
      [ -n "$line" ] && note "  .config $line" || note "  .config ${key}: (absent; XNU var default 0/empty)"
    done
  else
    note ".config 不存在: $CFG（out 树未构建或 OUT_DIR 不对；仅能参考 defconfig）"
    grep -vE '^\s*(#|$)' "$DEVICE_DIR/configs/instantnoodlep_defconfig" | tee -a "$SUMMARY" || true
  fi

  note "trust cache 候选文件 sha256（已知: df0f60fd=Static, a05cfb08=raw trst/OS, 501fa23c=Cryptex1 SystemOS）:"
  {
    [ -n "${TRUST_CACHE:-}" ] && [ -f "$TRUST_CACHE" ] && echo "$TRUST_CACHE"
    for cand in "$UNIXNU_DIR"/out/ipsw/20F66/*.trustcache "$UNIXNU_DIR"/out/ipsw/*/*.trustcache; do
      [ -f "$cand" ] && echo "$cand"
    done
  } | sort -u > "$A_DIR/A4-trustcache-files.txt" || true
  if [ -s "$A_DIR/A4-trustcache-files.txt" ]; then
    while IFS= read -r f; do
      note "  $(sha256sum "$f" | awk '{print $1}')  $f"
    done < "$A_DIR/A4-trustcache-files.txt"
  else
    note "  未找到 trustcache 文件（设置 TRUST_CACHE=/path/file）"
  fi

  note ""
  note "A4 期望输出与结论："
  note "  期望: status 的 patch_order（含 owner/union/zzz/sheng-platform 的条目）、.config 的 XNU_OWNER_* 与 XNU_SHENG_PMGR、"
  note "        trustcache 文件 sha256。"
  note "  - patch_order 含 offline-owner-* / zzz-* / native-union-*: 支持 UFS/dyld 或 bring-up 来源；检查 .config 的 OWNER_CACHE_MOUNT/STARTUP/UNION_SYSTEMOS 是否=1（注意 .config 需由脚本生成，缺失时不要猜）。"
  note "  - patch_order 不含任何 owner/union 且 .config 的 XNU_OWNER_* 缺失/为 0: 该内核没有 SystemOS owner 挂载/dyld flags 路径 → 支持 R1（首要嫌疑）"
  note "    （iOS 16.5 共享缓存在 SystemOS/cryptex；未组合时 dyld 找不到 cache 或落到 ignition 失败）。"
  note "  - XNU_SHENG_PMGR=y/链接 _sheng_pmgr_run: 支持 pmgr-nub/PMGR 主线；无则与 native-ufs-root=1 的 payload 守卫冲突（产物非本树）。"
  note "  - board.toml allowed=3 个 hash，但 payload 只嵌入 1 个（payload.json 的 trust_cache_sha256）：若嵌入的不是 501fa23c…（Cryptex1），"
  note "    则 SystemOS 内代码/缓存可能缺少 trust cache 条目 → R3（需 bundle/--owner-trust-cache）。"
fi

hdr "A 总结"
note "完整输出: $SUMMARY"
note "证据目录: $A_DIR"
note "注意: 本脚本只做只读静态检查；在工作区编写时未对真实镜像/真机执行，结论以你 WSL 上的实际输出为准。"
