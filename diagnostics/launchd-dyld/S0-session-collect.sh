#!/usr/bin/env bash
# S0 session collection for the IN2020 launchd/dyld investigation.
#
# Collects one directory with:
#   device/    fastboot devices, fastboot getvar all and a parsed summary
#   repos/     branch/HEAD/status/uncommitted state of UniXNU, UniXNU-instantnoodlep and UniXNU-sm8250-common
#   artifacts/ payload.json, boot.json, kernel.json, xnu-inputs.json, key fields, hashes, config excerpts
#   A-static/  output of A-static-checks.sh (run with REPORT_DIR=<session>)
#   boot/      only with --boot: fastboot boot output, optional serial capture and checklog
#   summary.txt, TO-RETURN.txt, manifest.sha256, session.log
#
# SAFETY: by default this script only runs read-only fastboot queries. It never
# runs fastboot flash, reboot, set_active, erase, format or oem. The only state
# changing command is `fastboot boot <image>` and it requires the explicit --boot flag.
# It never copies or prints UNIXNU_UNIQUE_CHIP_ID, unixnu.local.toml or Data seed content.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=env.sh
. "$HERE/env.sh"

usage() {
  cat <<'EOF'
Usage: S0-session-collect.sh [options]

Options:
  --label NAME           session directory name (default: s0-<UTC timestamp>)
  --out DIR              session root directory (default: $REPORT_DIR/sessions)
  --device SERIAL        fastboot serial (-s SERIAL); default $FB_SERIAL or $ANDROID_SERIAL
  --no-device            skip all fastboot queries (offline collection)
  --fastboot-timeout SEC timeout for read-only fastboot queries (default 20)
  --no-a                 skip A-static-checks.sh
  --boot                 EXPLICIT: run `fastboot boot <image>` after collection (never flashes/reboots)
  --boot=IMAGE           same as --boot with an explicit boot image
  --boot-image IMAGE     boot image for --boot (default $OUT_DIR/boot/boot.img)
  --capture-seconds SEC  serial capture after --boot (default 60; 0 disables capture)
  --serial-port DEV      serial device for capture (default $SERIAL_PORT or /dev/ttyACM0)
  --copy-kernel          also copy kernel.macho into artifacts/ (large; default only hash it)
  --archive              also create <session>.tar.gz next to the session directory
  --force                replace an existing session directory with the same label
  -h, --help             show this help

Environment overrides: UNIXNU_DIR DEVICE_DIR SOC_DIR OUT_DIR UEFI_DIR REPORT_DIR BOOT_DIR SEED
  DTB IPSW KERNEL TRUST_CACHE SERIAL_PORT BOOT_TIMEOUT SERIAL_WAIT

Examples:
  # default: collect only, no boot, no flash, no reboot
  bash S0-session-collect.sh
  # explicit boot verification with serial capture
  bash S0-session-collect.sh --boot --capture-seconds 90
  # boot a specific image
  bash S0-session-collect.sh --boot-image "$PWD/launchd-dyld-report/B/R2-rootuuid/boot.img"
EOF
}

LABEL=""
SESSION_ROOT="${S0_SESSION_ROOT:-}"
DO_DEVICE=1
FB_TIMEOUT="${FASTBOOT_TIMEOUT:-20}"
BOOT_MODE=0
BOOT_IMAGE="${BOOT_IMAGE:-}"
CAPTURE_SECONDS="${CAPTURE_SECONDS:-60}"
SERIAL_PORT_OPT=""
DO_A=1
COPY_KERNEL=0
ARCHIVE=0
FORCE=0
FB_SERIAL="${FB_SERIAL:-${ANDROID_SERIAL:-}}"
BOOT_TIMEOUT="${BOOT_TIMEOUT:-180}"
SERIAL_WAIT="${SERIAL_WAIT:-15}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --label) LABEL="${2:?--label needs a value}"; shift 2 ;;
    --out) SESSION_ROOT="${2:?--out needs a value}"; shift 2 ;;
    --device) FB_SERIAL="${2:?--device needs a value}"; shift 2 ;;
    --no-device) DO_DEVICE=0; shift ;;
    --fastboot-timeout) FB_TIMEOUT="${2:?--fastboot-timeout needs a value}"; shift 2 ;;
    --no-a) DO_A=0; shift ;;
    --boot) BOOT_MODE=1; shift ;;
    --boot=*) BOOT_MODE=1; BOOT_IMAGE="${1#--boot=}"; shift ;;
    --boot-image) BOOT_IMAGE="${2:?--boot-image needs a value}"; shift 2 ;;
    --capture-seconds) CAPTURE_SECONDS="${2:?--capture-seconds needs a value}"; shift 2 ;;
    --serial-port) SERIAL_PORT_OPT="${2:?--serial-port needs a value}"; shift 2 ;;
    --copy-kernel) COPY_KERNEL=1; shift ;;
    --archive) ARCHIVE=1; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "${LABEL:-}" in
  "" ) LABEL="s0-$(date -u +%Y%m%dT%H%M%SZ)" ;;
  *[!A-Za-z0-9._-]* ) echo "error: --label may only contain A-Z a-z 0-9 . _ -" >&2; exit 2 ;;
esac
SESSION_ROOT="${SESSION_ROOT:-$REPORT_DIR/sessions}"
mkdir -p "$SESSION_ROOT"
SESSION="$(cd "$SESSION_ROOT" && pwd)/$LABEL"
if [ -e "$SESSION" ]; then
  if [ "$FORCE" -eq 1 ]; then
    case "$SESSION" in
      "$SESSION_ROOT"/*) rm -rf -- "$SESSION" ;;
      *) echo "error: refusing to remove $SESSION" >&2; exit 2 ;;
    esac
  else
    echo "error: session exists: $SESSION (use --force to replace or choose another --label)" >&2
    exit 2
  fi
fi
mkdir -p "$SESSION/device" "$SESSION/repos" "$SESSION/artifacts/configs" "$SESSION/boot"
exec > >(tee -a "$SESSION/session.log") 2>&1

say() { printf '%s\n' "$*"; }
hdr() { printf '\n===== %s =====\n' "$*"; }
copy_if() { if [ -f "$1" ]; then cp -p "$1" "$2"; return 0; fi; return 1; }

SESSION_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
say "S0 session collection"
say "session_dir=$SESSION"
say "utc=$SESSION_UTC"
say "host=$(hostname 2>/dev/null || echo unknown)  uname=$(uname -srm)"
say "UNIXNU_DIR=$UNIXNU_DIR"
say "DEVICE_DIR=$DEVICE_DIR"
say "SOC_DIR=${SOC_DIR:-<not found>}"
say "OUT_DIR=$OUT_DIR"
say "UEFI_DIR=${UEFI_DIR:-<not found>}"
say "REPORT_DIR=$REPORT_DIR"

# ---------------------------------------------------------------------------
# 1. Device state (read-only fastboot)
# ---------------------------------------------------------------------------
hdr "1. 设备状态（fastboot devices / getvar all）"
FASTBOOT_BIN="$(command -v fastboot 2>/dev/null || true)"
FB_ARGS=()
if [ -n "$FB_SERIAL" ]; then FB_ARGS=(-s "$FB_SERIAL"); fi
FB_AVAILABLE=0
FB_ERROR=""
{
  echo "utc=$SESSION_UTC"
  echo "fastboot_bin=${FASTBOOT_BIN:-<missing>}"
  echo "fastboot_serial=${FB_SERIAL:-<auto>}"
  if [ -n "$FASTBOOT_BIN" ]; then
    echo "--- fastboot --version ---"
    timeout "$FB_TIMEOUT" fastboot --version 2>&1 || true
  fi
  echo "--- environment hints ---"
  echo "WSL 需要 Windows 侧: usbipd attach --wsl --busid <BUSID>（设备进入 fastboot/bootloader 后）"
  echo "Linux 侧权限: /etc/udev/rules.d 中 Android fastboot 规则，或 sudo"
} > "$SESSION/device/fastboot-env.txt"

if [ "$DO_DEVICE" -eq 0 ]; then
  printf 'skipped: --no-device\n' > "$SESSION/device/fastboot-devices.txt"
  printf 'skipped: --no-device\n' > "$SESSION/device/fastboot-getvar-all.txt"
  FB_ERROR="skipped by --no-device"
elif [ -z "$FASTBOOT_BIN" ]; then
  printf 'error: fastboot not installed or not in PATH\n' > "$SESSION/device/fastboot-devices.txt"
  printf 'error: fastboot not installed or not in PATH\n' > "$SESSION/device/fastboot-getvar-all.txt"
  FB_ERROR="fastboot not installed"
  say "  fastboot 不可用；已记录，不执行设备查询（安装: sudo apt-get install -y android-tools-adb android-tools-fastboot）"
else
  set +e
  timeout "$FB_TIMEOUT" fastboot "${FB_ARGS[@]}" devices > "$SESSION/device/fastboot-devices.txt" 2>&1
  rc=$?
  set -e
  echo "rc=$rc" >> "$SESSION/device/fastboot-devices.txt"
  if [ "$rc" -eq 124 ]; then
    echo "error: fastboot devices timed out after ${FB_TIMEOUT}s" >> "$SESSION/device/fastboot-devices.txt"
  fi
  if grep -qE '^[^[:space:]]+[[:space:]]+(fastboot|fastbootd)[[:space:]]*$' "$SESSION/device/fastboot-devices.txt"; then
    FB_AVAILABLE=1
    set +e
    timeout "$FB_TIMEOUT" fastboot "${FB_ARGS[@]}" getvar all > "$SESSION/device/fastboot-getvar-all.txt" 2>&1
    rc=$?
    set -e
    echo "rc=$rc" >> "$SESSION/device/fastboot-getvar-all.txt"
    if [ "$rc" -eq 124 ]; then
      echo "error: fastboot getvar all timed out after ${FB_TIMEOUT}s" >> "$SESSION/device/fastboot-getvar-all.txt"
    fi
  else
    FB_ERROR="no fastboot device detected (device not in bootloader/fastboot mode, USB not attached to WSL, or udev permission)"
    {
      echo "error: $FB_ERROR"
      echo "hints:"
      echo "  - 手机需进入 bootloader/fastboot 模式（关机后电源+音量减），不是 Android 系统内"
      echo "  - Windows: usbipd list; usbipd attach --wsl --busid <BUSID>"
      echo "  - WSL: lsusb 应显示 Qualcomm/Google USB device；fastboot devices 应出现 <serial> fastboot"
      echo "  - 脚本不会执行 reboot / flash 来切换模式；请手动进入 fastboot 后重新运行"
    } > "$SESSION/device/fastboot-getvar-all.txt"
    say "  未检测到 fastboot 设备：$FB_ERROR"
  fi
fi

SESSION_UTC="$SESSION_UTC" python3 - "$SESSION/device/fastboot-devices.txt" "$SESSION/device/fastboot-getvar-all.txt" \
  "$SESSION/device/fastboot-summary.json" "$SESSION/device/fastboot-summary.txt" \
  "$FB_AVAILABLE" "$FB_ERROR" <<'PY'
import json, os, re, sys
from pathlib import Path

dev_file, var_file, out_json, out_txt = map(Path, sys.argv[1:5])
fb_available = sys.argv[5] == '1'
fb_error = sys.argv[6]

devices_text = dev_file.read_text(errors='replace') if dev_file.is_file() else ''
var_lines_raw = var_file.read_text(errors='replace').splitlines() if var_file.is_file() else []
entries = {}
errors = []
for raw in var_lines_raw:
    line = raw.strip()
    if not line:
        continue
    if line.startswith('rc=') or line.startswith('error:') or line.startswith('hints:') or line.startswith('  - '):
        if line.startswith('error:'):
            errors.append(line)
        continue
    if line.startswith('(bootloader)'):
        line = line[len('(bootloader)'):].strip()
    if line.startswith('fastboot:') or line.lower().startswith('failed') or '< waiting for' in line.lower():
        errors.append(line)
        continue
    if ':' not in line:
        continue
    head, rest = line.split(':', 1)
    head, rest = head.strip(), rest.strip()
    if head in ('partition-size', 'partition-type', 'has-slot', 'slot-successful',
                'slot-unbootable', 'slot-retry-count') and ':' in rest:
        name, value = rest.split(':', 1)
        key, value = f'{head}:{name.strip()}', value.strip()
    else:
        key, value = head, rest
    if key == 'all':
        continue
    entries[key] = value

INTEREST = ['serialno', 'product', 'variant', 'hw-revision', 'secure', 'secure-boot', 'unlocked',
            'current-slot', 'slot-count', 'slot-successful', 'slot-unbootable', 'slot-retry-count',
            'active', 'is-userspace', 'max-download-size', 'battery-voltage', 'battery-soc-ok',
            'off-mode-charge', 'carrier', 'gen', 'anti']
interesting = {k: v for k, v in entries.items()
               if k in INTEREST or any(k.startswith(p + ':') for p in
                  ('slot-successful', 'slot-unbootable', 'slot-retry-count', 'slot-'))}
partition_sizes = {}
partition_types = {}
for key, value in entries.items():
    if key.startswith('partition-size:'):
        name = key.split(':', 1)[1]
        try:
            num = int(value, 0)
        except ValueError:
            num = None
        human = None
        if num is not None:
            if num >= 1024**3:
                human = f'{num / 1024**3:.2f} GiB'
            elif num >= 1024**2:
                human = f'{num / 1024**2:.1f} MiB'
            else:
                human = f'{num} B'
        partition_sizes[name] = {'raw': value, 'bytes': num, 'human': human}
    elif key.startswith('partition-type:'):
        partition_types[key.split(':', 1)[1]] = value

selected_sizes = {name: partition_sizes[name] for name in
                  ('boot_a', 'boot_b', 'dtbo_a', 'dtbo_b', 'vendor_boot_a', 'vbmeta_a', 'super',
                   'userdata', 'log', 'system_a', 'system_b')
                  if name in partition_sizes}

devices = [line for line in devices_text.splitlines()
           if re.match(r'^\S+\s+(fastboot|fastbootd)\s*$', line)]
summary = {
    'utc': os.environ.get('SESSION_UTC'),
    'available': bool(fb_available),
    'error': fb_error or None,
    'devices': devices,
    'fields': interesting,
    'unlocked': entries.get('unlocked'),
    'current_slot': entries.get('current-slot'),
    'slot_count': entries.get('slot-count'),
    'secure': entries.get('secure'),
    'secure_boot': entries.get('secure-boot'),
    'is_userspace': entries.get('is-userspace'),
    'serialno': entries.get('serialno'),
    'product': entries.get('product'),
    'partition_size_count': len(partition_sizes),
    'partition_sizes': partition_sizes,
    'partition_sizes_selected': selected_sizes,
    'partition_types_count': len(partition_types),
    'errors': errors,
}
out_json.write_text(json.dumps(summary, indent=2, ensure_ascii=False) + '\n')

lines = [
    f"fastboot_available={summary['available']}",
    f"error={summary['error']}",
    f"devices={devices}",
]
for key in ('serialno', 'product', 'variant', 'hw-revision', 'unlocked', 'current-slot', 'slot-count',
            'secure', 'secure-boot', 'is-userspace', 'battery-voltage', 'battery-soc-ok', 'max-download-size'):
    if key in entries:
        lines.append(f"{key}={entries[key]}")
for key in sorted(k for k in interesting if k.startswith('slot-') and k not in ('slot-count', 'slot-retry-count')):
    lines.append(f"{key}={interesting[key]}")
lines.append(f"partition_size_count={len(partition_sizes)}")
for name, info in selected_sizes.items():
    lines.append(f"partition-size:{name}={info['raw']} ({info['human']})")
if partition_sizes:
    lines.append("all_partition_sizes=" + ", ".join(
        f"{name}:{info['human'] or info['raw']}" for name, info in sorted(partition_sizes.items())))
if errors:
    lines.append("errors=" + " | ".join(errors[:10]))
out_txt.write_text("\n".join(lines) + '\n')
PY
say "  设备摘要:"
sed -n '1,30p' "$SESSION/device/fastboot-summary.txt" | sed 's/^/    /'

# ---------------------------------------------------------------------------
# 2. Three repositories: branch / HEAD / status / uncommitted changes
# ---------------------------------------------------------------------------
hdr "2. 三个仓库状态（branch / HEAD / status / 未提交改动）"
collect_repo() {
  local name="$1" dir="$2" out="$SESSION/repos/$1.txt"
  {
    echo "name=$name"
    echo "path=$dir"
    if [ -z "$dir" ] || [ ! -d "$dir" ]; then
      echo "exists=no"
      echo "git=no"
      echo "branch=missing"
      echo "head=missing"
      echo "uncommitted=unknown"
      echo "dirty=unknown"
      return 0
    fi
    echo "exists=yes"
    if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      echo "git=yes"
      local branch head describe porcelain staged unstaged untracked dirty
      branch="$(git -C "$dir" branch --show-current 2>/dev/null || true)"
      [ -n "$branch" ] || branch="(detached)"
      head="$(git -C "$dir" rev-parse HEAD 2>/dev/null || echo unknown)"
      describe="$(git -C "$dir" describe --always --dirty --tags 2>/dev/null || true)"
      porcelain="$(git -C "$dir" status --porcelain 2>/dev/null || true)"
      staged="$(git -C "$dir" diff --cached --name-only 2>/dev/null | wc -l | tr -d ' ')"
      unstaged="$(git -C "$dir" diff --name-only 2>/dev/null | wc -l | tr -d ' ')"
      untracked="$(git -C "$dir" ls-files --others --exclude-standard 2>/dev/null | wc -l | tr -d ' ')"
      if [ -n "$porcelain" ]; then dirty="yes"; else dirty="no"; fi
      echo "branch=$branch"
      echo "head=$head"
      echo "describe=$describe"
      echo "dirty=$dirty"
      echo "uncommitted=$dirty"
      echo "staged_files=$staged"
      echo "unstaged_files=$unstaged"
      echo "untracked_files=$untracked"
      echo "last_commit=$(git -C "$dir" log -1 --format='%H %ci %s' 2>/dev/null || true)"
      echo "--- git status --porcelain ---"
      printf '%s\n' "$porcelain"
    else
      echo "git=no"
      echo "branch=unknown"
      echo "head=unknown"
      echo "uncommitted=unknown"
      echo "dirty=unknown"
      echo "note=directory exists but is not a git work tree"
    fi
  } > "$out"
}
collect_repo "unixnu" "$UNIXNU_DIR"
collect_repo "instantnoodlep" "$DEVICE_DIR"
collect_repo "sm8250-common" "${SOC_DIR:-}"

if git -C "$UNIXNU_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  {
    echo "--- git submodule status ---"
    git -C "$UNIXNU_DIR" submodule status 2>&1 || true
  } > "$SESSION/repos/unixnu-submodules.txt"
fi
[ -f "$DEVICE_DIR/feeds.toml" ] && copy_if "$DEVICE_DIR/feeds.toml" "$SESSION/repos/device-feeds.toml" || true
[ -f "$DEVICE_DIR/unixnu.lock" ] && copy_if "$DEVICE_DIR/unixnu.lock" "$SESSION/repos/device-unixnu.lock" || true
python3 - "$SESSION/repos" "$SESSION/repos/repos-summary.txt" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
out = Path(sys.argv[2])
lines = []
for name in ('unixnu', 'instantnoodlep', 'sm8250-common'):
    path = root / f'{name}.txt'
    fields = {}
    for line in (path.read_text(errors='replace').splitlines() if path.is_file() else []):
        if '=' in line and not line.startswith('--- '):
            key, value = line.split('=', 1)
            fields.setdefault(key, value)
    lines.append(f"{name}: exists={fields.get('exists')} git={fields.get('git')} "
                 f"branch={fields.get('branch')} head={fields.get('head')} "
                 f"dirty={fields.get('dirty')} "
                 f"staged={fields.get('staged_files')} unstaged={fields.get('unstaged_files')} "
                 f"untracked={fields.get('untracked_files')}")
out.write_text('\n'.join(lines) + '\n')
print('\n'.join(lines))
PY
say "  仓库摘要:"
sed 's/^/    /' "$SESSION/repos/repos-summary.txt"

# ---------------------------------------------------------------------------
# 3. Artifacts: JSONs, hashes, key fields
# ---------------------------------------------------------------------------
hdr "3. out 产物（JSON / 哈希 / 关键字段）"
ART="$SESSION/artifacts"
# Small source/config snapshots (never unixnu.local.toml, never seeds)
copy_if "$DEVICE_DIR/board.toml" "$ART/configs/board.toml" || true
copy_if "$DEVICE_DIR/configs/instantnoodlep_defconfig" "$ART/configs/instantnoodlep_defconfig" || true
copy_if "$DEVICE_DIR/configs/diagnostic.toml" "$ART/configs/diagnostic.toml" || true
copy_if "$UNIXNU_DIR/profiles/os/$OS_PROFILE/profile.toml" "$ART/configs/os-profile.toml" || true
copy_if "$UNIXNU_DIR/profiles/arch/arm64/configs/common.config" "$ART/configs/arch-common.config" || true
copy_if "$UNIXNU_DIR/profiles/os/$OS_PROFILE/configs/ios.config" "$ART/configs/os-ios.config" || true

PAYLOAD_JSON_SRC="$OUT_DIR/payload/payload.json"
BOOT_JSON_SRC="$OUT_DIR/boot/boot.json"
KERNEL_JSON_SRC="$OUT_DIR/kernel/kernel.json"
XNU_INPUTS_SRC="$OUT_DIR/xnu-inputs.json"
RUNTIME_INPUTS_SRC="$OUT_DIR/runtime/inputs.json"
USERDATA_JSON_SRC="$OUT_DIR/userdata/userdata-root.json"
for pair in "payload.json:$PAYLOAD_JSON_SRC" "boot.json:$BOOT_JSON_SRC" "kernel.json:$KERNEL_JSON_SRC" \
            "xnu-inputs.json:$XNU_INPUTS_SRC" "runtime-inputs.json:$RUNTIME_INPUTS_SRC" \
            "userdata-root.json:$USERDATA_JSON_SRC"; do
  dst="${pair%%:*}"; src="${pair#*:}"
  copy_if "$src" "$ART/$dst" || true
done
for seed_json in "$OUT_DIR/payload/data.dbr.json" "$OUT_DIR/runtime/data.dbr.json" "$(dirname "$SEED")/data.dbr.json"; do
  if [ -f "$seed_json" ]; then copy_if "$seed_json" "$ART/data.dbr.json" || true; break; fi
done
if [ -f "$OUT_DIR/payload/unixnu.toml" ]; then
  copy_if "$OUT_DIR/payload/unixnu.toml" "$ART/unixnu.toml" || true
elif [ -f "$OUT_DIR/payload/payload.img" ] && diag_have mcopy; then
  mcopy -o -i "$OUT_DIR/payload/payload.img" ::/EFI/UniXNU/unixnu.toml "$ART/unixnu.toml" 2>/dev/null || true
fi
if [ -f "$OUT_DIR/.config" ]; then
  grep -E '^(# )?CONFIG_XNU_' "$OUT_DIR/.config" > "$ART/dot-config-xnu.txt" || true
else
  echo "missing $OUT_DIR/.config (build out tree not configured)" > "$ART/dot-config-xnu.txt"
fi

# Build hash manifest (explicit list; avoids hashing huge trees; no large copies and no seed content copy)
python3 - "$ART/hashes.txt" "$OUT_DIR" "$KERNEL" "$SEED" "${TRUST_CACHE:-}" "$UNIXNU_DIR" "$BOOT_DIR" <<'PY'
import hashlib, os, sys
from pathlib import Path
out_path = Path(sys.argv[1])
out_dir = Path(sys.argv[2])
kernel = Path(sys.argv[3])
seed = Path(sys.argv[4])
trust_env = sys.argv[5]
unixnu = Path(sys.argv[6])
boot_dir = Path(sys.argv[7])

def sha(path):
    h = hashlib.sha256()
    with path.open('rb') as handle:
        while True:
            chunk = handle.read(1 << 20)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()

candidates = []
def add(path):
    try:
        p = Path(path)
        if p.is_file():
            candidates.append(p)
    except OSError:
        pass

for p in (kernel, out_dir / 'kernel/kernel.macho', out_dir / 'payload/payload.img',
          out_dir / 'boot/boot.img', out_dir / 'payload/payload.json', out_dir / 'boot/boot.json',
          out_dir / 'kernel/kernel.json', out_dir / 'xnu-inputs.json', out_dir / '.config',
          out_dir / 'runtime/inputs.json', out_dir / 'userdata/userdata-root.json',
          out_dir / 'payload/data.dbr.json', out_dir / 'runtime/data.dbr.json',
          boot_dir / 'boot.img', seed):
    add(p)
if trust_env:
    add(trust_env)
for pattern in ('out/ipsw/20F66/*.trustcache', 'out/ipsw/*/*.trustcache',
                'out/instantnoodlep/ios-16.5-20F66/instantnoodlep/ipsw/*.trustcache'):
    for p in sorted(unixnu.glob(pattern)):
        add(p)

seen = set()
lines = []
for p in candidates:
    try:
        key = str(p.resolve())
    except OSError:
        key = str(p)
    if key in seen:
        continue
    seen.add(key)
    try:
        lines.append(f"{sha(p)}  {p.stat().st_size}  {p}")
    except OSError as error:
        lines.append(f"error  {error}  {p}")
out_path.write_text('\n'.join(lines) + ('\n' if lines else ''))
PY
say "  哈希（完整见 artifacts/hashes.txt）:"
sed -n '1,25p' "$ART/hashes.txt" | awk '{printf "    %s  %10s  %s\n", substr($1,1,16), $2, $3}' || true

python3 - "$SESSION" "$UNIXNU_DIR" "$DEVICE_DIR" "$OUT_DIR" "$KERNEL" "$SEED" "${TRUST_CACHE:-}" <<'PY' | tee "$ART/artifacts-summary.txt"
import json, re, sys
from pathlib import Path
session, unixnu, device, out_dir, kernel, seed, trust_env = sys.argv[1:8]
session, unixnu, device, out_dir, kernel, seed = map(Path, (session, unixnu, device, out_dir, kernel, seed))

def load_json(path):
    try:
        return json.loads(path.read_text())
    except Exception:
        return None

payload = load_json(session / 'artifacts/payload.json')
boot = load_json(session / 'artifacts/boot.json')
kernel_json = load_json(session / 'artifacts/kernel.json')
xnu_inputs = load_json(session / 'artifacts/xnu-inputs.json')
runtime_inputs = load_json(session / 'artifacts/runtime-inputs.json')
userdata = load_json(session / 'artifacts/userdata-root.json')

try:
    import tomllib
    board = tomllib.loads((device / 'board.toml').read_text())
except Exception as error:
    board = {}
    print(f"WARN board.toml unreadable: {error}")
try:
    import tomllib
    profile = tomllib.loads((unixnu / f'profiles/os/ios-16.5-20F66/profile.toml').read_text())
except Exception as error:
    profile = {}
    print(f"WARN core OS profile unreadable: {error}")

KNOWN_KERNEL = {
    '6d81256f71e7fe6bff58a7fcc078997406f6cccb6d67c7a5cff5090ab911210e': 'clean-main formal 2026-12-11 (remediation §7.2)',
    'bb88552f4b650bdea43c2bc0b8d63e6e925bddbbddca35c0f4bcbb0a283c9a49': 'clean-main diagnostic 2026-12-11 (remediation §7.3)',
    '7d789dd8b17695b80565bc97a3bbfcdcc26217dd2630e17c146787aa0f30baf4': 'clean-main + local KonaUfs bindings/storage artifact (remediation §12.3)',
}
KNOWN_TRUST = {
    'df0f60fd05b7c312ad0fddb5c85d8adf97b487e8500518337bc4cbde3ca73ea7': 'StaticTrustCache (66,265 B)',
    'a05cfb08cc835ccf5111d848e5cf2137f3b366b846e695e13838f64d3e04381c': 'raw trst from 096-04088-077.dmg.trustcache (66,240 B / OS)',
    '501fa23c4620e68e48b91bd2ba8d74251d4fbe37147290650cf717bbef619616': 'Cryptex1,SystemTrustCache (1,511 B / SystemOS)',
}

def find_key(obj, key):
    if not isinstance(obj, dict):
        return None
    if key in obj:
        return obj[key]
    for value in obj.values():
        if isinstance(value, dict):
            found = find_key(value, key)
            if found is not None:
                return found
    return None

args = None
for src in (payload, boot):
    if isinstance(src, dict) and src.get('kernel_args'):
        args = src['kernel_args']
        break
if isinstance(args, list):
    args_line = ' '.join(args)
    args_list = args
elif isinstance(args, str):
    args_line = args
    args_list = args.split()
else:
    args_line = ''
    args_list = []

artifact_hashes = {}
hashes_path = session / 'artifacts/hashes.txt'
if hashes_path.is_file():
    for line in hashes_path.read_text().splitlines():
        parts = line.split(None, 2)
        if len(parts) == 3:
            artifact_hashes[parts[2]] = {'sha256': parts[0], 'size': parts[1]}

def hash_of(path):
    p = Path(path)
    for key, value in artifact_hashes.items():
        try:
            if Path(key).resolve() == p.resolve():
                return value
        except OSError:
            pass
    return None

kernel_sha = (payload or {}).get('kernel_sha256') or (boot or {}).get('kernel_sha256') or (hash_of(kernel) or {}).get('sha256')
ramdisk_bytes = (boot or {}).get('ramdisk_bytes')
root_match = (board.get('payload', {}).get('adt', {}) or {}).get('root_match_volume_uuid')
board_root = board.get('root', {}) if isinstance(board.get('root'), dict) else {}
profile_root = profile.get('root', {}) if isinstance(profile.get('root'), dict) else {}
profile_adt = profile.get('payload', {}).get('adt', {}) if isinstance(profile.get('payload'), dict) else {}
allowed_tc = (board.get('payload', {}) or {}).get('trust_cache_sha256') or \
             (profile.get('payload', {}) or {}).get('trust_cache_sha256') or []
actual_tc = (payload or {}).get('trust_cache_sha256')
actual_tc_fs = (payload or {}).get('trust_cache_fileset_sha256')

selected_config = {}
cfg_path = session / 'artifacts/dot-config-xnu.txt'
if cfg_path.is_file():
    for line in cfg_path.read_text().splitlines():
        m = re.match(r'(?:# )?(CONFIG_XNU_[A-Z0-9_]+)(?:=(.*)| is not set)', line.strip())
        if m:
            selected_config[m.group(1)] = m.group(2) if m.group(2) is not None else 'not set'

notable_patches = []
if isinstance(xnu_inputs, dict):
    for item in xnu_inputs.get('patches', []):
        path = item.get('path', '') if isinstance(item, dict) else str(item)
        if re.search(r'(owner|union|dyld|systemos|cache|boot-progress|sheng-platform|zzz|rootauth|map-track)', path, re.I):
            notable_patches.append(path)

warnings = []
if str(root_match or '').lower() == '95b5ac16-83b3-4a89-8368-6f44a0bd86d2':
    warnings.append('board.toml [payload.adt].root_match_volume_uuid is the stale 95b5ac16 fragment (evidence OS UUID is 97a3eb1a-...)')
if str(profile_adt.get('root_match_volume_uuid', '')).lower() == '95b5ac16-83b3-4a89-8368-6f44a0bd86d2':
    warnings.append('core OS profile [payload.adt].root_match_volume_uuid is stale 95b5ac16 (board.toml normally overrides it)')
if str(profile_root.get('os_volume_uuid', '')).lower() == '95b5ac16-83b3-4a89-8368-6f44a0bd86d2':
    warnings.append('core OS profile [root].os_volume_uuid is stale 95b5ac16; owner kernel root UUID would be wrong unless board.toml [root] overrides it')
if not board_root.get('systemos_volume_uuid') and not profile_root.get('systemos_volume_uuid'):
    warnings.append('no systemos_volume_uuid in board.toml [root] or OS profile [root]: owner cache UUID falls back to the sheng default 8846FE78-...')
if actual_tc and actual_tc in KNOWN_TRUST and actual_tc != '501fa23c4620e68e48b91bd2ba8d74251d4fbe37147290650cf717bbef619616':
    warnings.append(f'payload trust_cache_sha256 is {KNOWN_TRUST[actual_tc]} (not the Cryptex1/SystemOS cache); SystemOS trust entries may be missing')
if not actual_tc:
    warnings.append('payload.json has no trust_cache_sha256 (no trust cache embedded, or payload step not run)')
if args_list and any(a.split('=', 1)[0] == 'kona-publish-reverse' for a in args_list):
    warnings.append('kernel_args includes kona-publish-reverse=1 (inert if the kernel has no parser; check A-static A2 strings)')
if args_list and any(a.split('=', 1)[0] == 'launchd_unsecure_cache' for a in args_list):
    warnings.append('kernel_args includes launchd_unsecure_cache=1 (not parsed by current repo sources; check A2)')
if kernel_sha in KNOWN_KERNEL:
    warnings.append(f'kernel sha256 matches {KNOWN_KERNEL[kernel_sha]}')
if not (session / 'artifacts/payload.json').is_file():
    warnings.append('payload.json missing under artifacts/')

summary = {
    'utc': session.name,
    'paths': {
        'unixnu': str(unixnu), 'device': str(device), 'out_dir': str(out_dir),
        'kernel': str(kernel), 'seed': str(seed), 'sessions_root': str(session.parent),
    },
    'kernel_args': args_line,
    'kernel_sha256': kernel_sha,
    'payload_kernel_sha256': (payload or {}).get('payload_kernel_sha256'),
    'quick_fields': {
        'kernel_sha256': kernel_sha,
        'payload_kernel_sha256': (payload or {}).get('payload_kernel_sha256'),
        'adt_sha256': (payload or {}).get('adt_sha256'),
        'ramdisk_bytes': ramdisk_bytes,
        'ramdisk_address': (boot or {}).get('ramdisk_address'),
        'dtb_address': (boot or {}).get('dtb_address'),
        'dtb_bytes': (boot or {}).get('dtb_bytes'),
        'header_version': (boot or {}).get('header_version'),
        'payload_bytes': (payload or {}).get('payload_bytes'),
        'size_mib': (payload or {}).get('size_mib'),
        'trust_cache_sha256': actual_tc,
        'trust_cache_fileset_sha256': actual_tc_fs,
        'trust_cache_format': (payload or {}).get('trust_cache_format'),
        'data_ramdisk_sha256': (payload or {}).get('data_ramdisk_sha256'),
        'root_match_volume_uuid': root_match,
    },
    'root_uuids': {
        'board_toml_root_match_volume_uuid': root_match,
        'core_profile_root_match_volume_uuid': profile_adt.get('root_match_volume_uuid'),
        'board_toml_root': board_root,
        'core_profile_root': profile_root,
        'expected_from_evidence': {'os': '97A3EB1A-5218-4936-BC85-9574EC2C8CC9',
                                   'systemos': '556915A0-5005-4DE5-B3E4-6B489DBB4C1A'},
    },
    'trust_cache': {
        'board_allowed_sha256': allowed_tc,
        'payload_sha256': actual_tc,
        'payload_fileset_sha256': actual_tc_fs,
        'payload_format': (payload or {}).get('trust_cache_format'),
        'known_labels': {h: KNOWN_TRUST.get(h, 'unknown') for h in allowed_tc + ([actual_tc] if actual_tc else [])},
    },
    'xnu_inputs': {
        'commit': (xnu_inputs or {}).get('commit') if isinstance(xnu_inputs, dict) else None,
        'patch_count': len(xnu_inputs.get('patches', [])) if isinstance(xnu_inputs, dict) else None,
        'notable_patches': notable_patches,
    },
    'kernel_json': {
        'keys': sorted(kernel_json.keys()) if isinstance(kernel_json, dict) else None,
        'diagnostic_amfi': (kernel_json or {}).get('diagnostic_amfi'),
        'prelink_inputs': (kernel_json or {}).get('prelink_inputs'),
    },
    'runtime_inputs': {
        'keys': sorted(runtime_inputs.keys()) if isinstance(runtime_inputs, dict) else None,
        'data_volume_uuid': (runtime_inputs or {}).get('data_volume_uuid') or find_key(runtime_inputs, 'data_volume_uuid'),
        'inputs_keys': sorted(runtime_inputs.get('inputs', {}).keys())
                       if isinstance(runtime_inputs, dict) and isinstance(runtime_inputs.get('inputs'), dict) else None,
    },
    'userdata_root_windows': (userdata or {}).get('windows') if isinstance(userdata, dict) else None,
    'config_xnu': selected_config,
    'hashes': artifact_hashes,
    'warnings': warnings,
}
(session / 'artifacts/artifacts-summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False) + '\n')

print("== artifacts summary ==")
print(f"payload.json present={ (session / 'artifacts/payload.json').is_file() }  boot.json present={ (session / 'artifacts/boot.json').is_file() }")
print(f"kernel.json present={ (session / 'artifacts/kernel.json').is_file() }  xnu-inputs.json present={ (session / 'artifacts/xnu-inputs.json').is_file() }")
print(f"kernel_args={args_line or '<missing>'}")
print(f"kernel_sha256={kernel_sha or '<missing>'}")
print(f"payload_kernel_sha256={summary['payload_kernel_sha256'] or '<missing>'}")
print(f"ramdisk_bytes={ramdisk_bytes}")
print(f"ramdisk_address={(boot or {}).get('ramdisk_address')}  dtb_address={(boot or {}).get('dtb_address')}  header_version={(boot or {}).get('header_version')}")
print(f"root_match_volume_uuid(board.toml)={root_match}")
print(f"core profile: root_match={profile_adt.get('root_match_volume_uuid')} root.os_volume_uuid={profile_root.get('os_volume_uuid')} root.systemos_volume_uuid={profile_root.get('systemos_volume_uuid')}")
print(f"trust_cache payload={actual_tc} ({(KNOWN_TRUST.get(actual_tc) if actual_tc else None) or 'unknown'})")
print(f"trust_cache fileset={actual_tc_fs}")
print(f"trust_cache board allowed ({len(allowed_tc)}):")
for h in allowed_tc:
    print(f"  {h}  {KNOWN_TRUST.get(h, 'unknown')}")
print(f"dot-config XNU keys ({len(selected_config)}):")
for key in sorted(selected_config):
    if re.search(r'OWNER|SHENG|NATIVE_UFS|NATIVE_RAM|CS_HASH|BOOT_PROGRESS|CRYPTO_BOOTSTRAP|CORE_CRYPTO|QCOM_USB', key):
        print(f"  {key}={selected_config[key]}")
print(f"xnu-inputs commit={(summary['xnu_inputs']['commit'])} patch_count={(summary['xnu_inputs']['patch_count'])}")
for p in notable_patches:
    print(f"  notable patch: {p}")
print(f"runtime data_volume_uuid={summary['runtime_inputs']['data_volume_uuid']}")
if warnings:
    print("WARNINGS:")
    for w in warnings:
        print(f"  - {w}")
PY

# ---------------------------------------------------------------------------
# 4. Optional explicit boot verification (ONLY with --boot)
# ---------------------------------------------------------------------------
BOOT_RC=0
if [ "$BOOT_MODE" -eq 1 ]; then
  hdr "4. 显式 --boot 启动验证（不 flash、不 reboot）"
  if [ -z "$BOOT_IMAGE" ]; then
    if [ -f "$OUT_DIR/boot/boot.img" ]; then BOOT_IMAGE="$OUT_DIR/boot/boot.img"; fi
  fi
  if [ -z "$BOOT_IMAGE" ] && [ -f "$BOOT_DIR/boot.img" ]; then BOOT_IMAGE="$BOOT_DIR/boot.img"; fi
  {
    echo "utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "mode=fastboot boot (explicit --boot)"
    echo "boot_image=${BOOT_IMAGE:-<missing>}"
    echo "note=no fastboot flash/reboot/set_active/erase/format/oem commands are executed by this script"
  } > "$SESSION/boot/boot-cmd.txt"
  if [ "$FB_AVAILABLE" -ne 1 ]; then
    BOOT_RC=3
    echo "error: --boot requested but no fastboot device is available ($FB_ERROR)" >> "$SESSION/boot/boot-cmd.txt"
    say "  --boot 未执行：没有可用的 fastboot 设备。"
  elif [ -z "$BOOT_IMAGE" ] || [ ! -f "$BOOT_IMAGE" ]; then
    BOOT_RC=3
    echo "error: boot image not found; pass --boot-image FILE or build $OUT_DIR/boot/boot.img" >> "$SESSION/boot/boot-cmd.txt"
    say "  --boot 未执行：找不到 boot.img。"
  else
    BOOT_SHA="$(sha256sum "$BOOT_IMAGE" | awk '{print $1}')"
    {
      echo "boot_image_sha256=$BOOT_SHA"
      echo "boot_image_size=$(stat -c %s "$BOOT_IMAGE" 2>/dev/null || echo unknown)"
      echo "command=fastboot ${FB_ARGS[*]} boot $BOOT_IMAGE"
    } >> "$SESSION/boot/boot-cmd.txt"
    say "  执行: timeout $BOOT_TIMEOUT fastboot ${FB_ARGS[*]} boot $BOOT_IMAGE"
    say "  boot.img sha256=$BOOT_SHA"
    set +e
    timeout "$BOOT_TIMEOUT" fastboot "${FB_ARGS[@]}" boot "$BOOT_IMAGE" >> "$SESSION/boot/boot-cmd.txt" 2>&1
    BOOT_RC=$?
    set -e
    echo "rc=$BOOT_RC" >> "$SESSION/boot/boot-cmd.txt"
    say "  fastboot boot rc=$BOOT_RC"
    if [ "$CAPTURE_SECONDS" -gt 0 ]; then
      PORT="${SERIAL_PORT_OPT:-${SERIAL_PORT:-/dev/ttyACM0}}"
      waited=0
      while [ ! -e "$PORT" ] && [ "$waited" -lt "$SERIAL_WAIT" ]; do
        sleep 1
        waited=$((waited + 1))
      done
      if [ -e "$PORT" ]; then
        say "  串口 $PORT 可用，抓取 ${CAPTURE_SECONDS}s -> boot/serial.log"
        set +e
        SERIAL_PORT="$PORT" bash "$HERE/B-bisect.sh" capture "$SESSION/boot/serial.log" "$CAPTURE_SECONDS" \
          > "$SESSION/boot/capture-output.txt" 2>&1
        cap_rc=$?
        set -e
        echo "capture_rc=$cap_rc" >> "$SESSION/boot/boot-cmd.txt"
        if [ -f "$SESSION/boot/serial.log" ]; then
          bash "$HERE/B-bisect.sh" checklog "$SESSION/boot/serial.log" > "$SESSION/boot/checklog.txt" 2>&1 || true
          say "  日志归类: boot/checklog.txt"
        fi
      else
        say "  串口 $PORT 在 ${SERIAL_WAIT}s 内未出现；未抓取日志（可用 B-bisect.sh capture 手动抓或拍照）"
        echo "serial_port=$PORT not present after ${SERIAL_WAIT}s" > "$SESSION/boot/serial-unavailable.txt"
      fi
    fi
  fi
else
  {
    echo "default mode: no boot performed"
    echo "no fastboot flash / reboot / set_active / erase / format / oem was executed"
    echo "to run boot verification explicitly:"
    echo "  bash $HERE/S0-session-collect.sh --boot [--boot-image /path/boot.img] [--capture-seconds 90]"
  } > "$SESSION/boot/NOT-RUN.txt"
fi

# ---------------------------------------------------------------------------
# 5. A-static-checks.sh
# ---------------------------------------------------------------------------
hdr "5. A-static-checks.sh"
ASTATIC_RC=0
if [ "$DO_A" -eq 1 ]; then
  if [ -f "$HERE/A-static-checks.sh" ]; then
    set +e
    REPORT_DIR="$SESSION" KERNEL="$KERNEL" bash "$HERE/A-static-checks.sh" \
      > "$SESSION/A-static-run.txt" 2>&1
    ASTATIC_RC=$?
    set -e
    echo "$ASTATIC_RC" > "$SESSION/A-static-run.rc"
    say "  A-static-checks.sh rc=$ASTATIC_RC；输出: A-static/summary.txt"
  else
    say "  未找到 $HERE/A-static-checks.sh"
  fi
else
  echo "skipped by --no-a" > "$SESSION/A-static-run.txt"
fi

# ---------------------------------------------------------------------------
# 6. session summary, TO-RETURN, manifest
# ---------------------------------------------------------------------------
{
  echo "S0 session summary"
  echo "session_dir=$SESSION"
  echo "utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "started_utc=$SESSION_UTC"
  echo "unixnu_dir=$UNIXNU_DIR"
  echo "device_dir=$DEVICE_DIR"
  echo "soc_dir=${SOC_DIR:-<not found>}"
  echo "out_dir=$OUT_DIR"
  echo "boot_mode=$([ "$BOOT_MODE" -eq 1 ] && echo explicit-boot || echo collect-only)"
  echo "boot_rc=$BOOT_RC  A_static_rc=$ASTATIC_RC"
  echo
  echo "== repos =="
  cat "$SESSION/repos/repos-summary.txt" 2>/dev/null || true
  echo
  echo "== device =="
  sed -n '1,30p' "$SESSION/device/fastboot-summary.txt" 2>/dev/null || true
  echo
  echo "== artifacts =="
  sed -n '1,80p' "$SESSION/artifacts/artifacts-summary.txt" 2>/dev/null || true
  echo
  echo "== A-static =="
  if [ -f "$SESSION/A-static/A0-source.env" ]; then
    cat "$SESSION/A-static/A0-source.env"
  fi
  if [ -f "$SESSION/A-static/summary.txt" ]; then
    grep -nE 'A[0-4] |source-classification|kernel-hash-match|trust_cache|WARNING|root_match|RESULT|结论|检查|A 总结' \
      "$SESSION/A-static/summary.txt" | head -60 || true
  fi
  echo
  echo "== boot =="
  if [ -f "$SESSION/boot/boot-cmd.txt" ]; then
    cat "$SESSION/boot/boot-cmd.txt"
  else
    cat "$SESSION/boot/NOT-RUN.txt" 2>/dev/null || true
  fi
  echo
  echo "next: open S0-decision-tree.md and follow the branch matching the warnings above."
  echo "return: see TO-RETURN.txt"
} > "$SESSION/summary.txt"

python3 - "$SESSION" "$KERNEL" "$OUT_DIR" "$SEED" <<'PY'
import sys
from pathlib import Path
session, kernel, out_dir, seed = Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
files = sorted(str(p.relative_to(session)) for p in session.rglob('*') if p.is_file())
priority = [
    'summary.txt',
    'artifacts/artifacts-summary.json',
    'artifacts/artifacts-summary.txt',
    'artifacts/hashes.txt',
    'artifacts/configs/board.toml',
    'artifacts/configs/os-profile.toml',
    'artifacts/configs/instantnoodlep_defconfig',
    'artifacts/configs/diagnostic.toml',
    'artifacts/payload.json',
    'artifacts/boot.json',
    'artifacts/kernel.json',
    'artifacts/xnu-inputs.json',
    'artifacts/runtime-inputs.json',
    'artifacts/userdata-root.json',
    'artifacts/dot-config-xnu.txt',
    'artifacts/unixnu.toml',
    'artifacts/data.dbr.json',
    'device/fastboot-summary.json',
    'device/fastboot-summary.txt',
    'device/fastboot-getvar-all.txt',
    'device/fastboot-devices.txt',
    'device/fastboot-env.txt',
    'repos/repos-summary.txt',
    'repos/unixnu.txt',
    'repos/instantnoodlep.txt',
    'repos/sm8250-common.txt',
    'repos/unixnu-submodules.txt',
    'repos/device-feeds.toml',
    'A-static/summary.txt',
    'A-static/A0-source.env',
    'A-static/A0-git.txt',
    'A-static/A1-summary.json',
    'A-static/A2-kernel-cache-strings.txt',
    'A-static/A2-kernel-related-strings.txt',
    'A-static/A2-kernel-markers.txt',
    'A-static/A2-kernel-uuids.txt',
    'A-static/A2-kernel-symbols.txt',
    'A-static/A3-adt-chosen.txt',
    'A-static/A4-status.json',
    'A-static/A4-trustcache-files.txt',
    'A-static-run.txt',
    'session.log',
    'boot/NOT-RUN.txt',
    'boot/boot-cmd.txt',
    'boot/serial.log',
    'boot/checklog.txt',
    'boot/capture-output.txt',
]
lines = ['S0_TO_RETURN', 'session_dir=' + str(session), '']
lines.append('== 必须回传（默认按此清单打包；文件都很小） ==')
present = set(files)
for item in priority:
    if item in present:
        lines.append(item)
lines.append('')
lines.append('== A-static 其它小文件（存在则一并回传） ==')
for item in files:
    if item.startswith('A-static/') and item not in priority and not item.endswith('.adt'):
        lines.append(item)
lines.append('')
lines.append('== 可选/大文件（本目录未默认复制，按需另发；哈希已在 artifacts/hashes.txt） ==')
lines.append(f'kernel.macho: {kernel} (sha256 in artifacts/hashes.txt)')
lines.append(f'payload.img: {out_dir}/payload/payload.img')
lines.append(f'boot.img: {out_dir}/boot/boot.img')
lines.append(f'Data seed: {seed} (仅哈希已记录；请勿回传内容)')
lines.append('')
lines.append('== 隐私提示 ==')
lines.append('- device/fastboot-getvar-all.txt 含设备序列号 serialno 等；如需脱敏请先替换再回传。')
lines.append('- 本目录不包含 UNIXNU_UNIQUE_CHIP_ID、unixnu.local.toml、Data seed 内容、IPSW/DMG。')
lines.append('- session.log 含本次命令输出；manifest.sha256 含本目录所有文件哈希（不含 session.log 与 manifest 自身）。')
(session / 'TO-RETURN.txt').write_text('\n'.join(lines) + '\n')
PY

if [ "$ARCHIVE" -eq 1 ]; then
  ARCHIVE_PATH="$SESSION_ROOT/$LABEL.tar.gz"
  ( cd "$SESSION_ROOT" && tar -czf "$ARCHIVE_PATH" "$LABEL" )
  say "archive=$ARCHIVE_PATH"
fi

(
  cd "$SESSION"
  find . -type f ! -name 'manifest.sha256' ! -name 'manifest.sha256.tmp' ! -name 'session.log' -print0 \
    | sort -z | xargs -0 sha256sum > manifest.sha256.tmp
  mv manifest.sha256.tmp manifest.sha256
)

say ""
say "S0 session complete: $SESSION"
say "summary:   $SESSION/summary.txt"
say "to return: $SESSION/TO-RETURN.txt"
say "manifest:  $SESSION/manifest.sha256"
sed -n '1,120p' "$SESSION/TO-RETURN.txt"

if [ "$BOOT_MODE" -eq 1 ] && [ "$BOOT_RC" -ne 0 ]; then
  exit 3
fi
exit 0
