#!/usr/bin/env python3
"""Build libShengPlatformPower.a: the minimal ApplePMGRNub publisher for AMFI.

The archive is built from the target tree's own IOPlatformExpert.cpo compile
record, so the object matches the kernel ABI and toolchain exactly.  It carries
only sheng_pmgr_run(); the nub class is looked up at run time, so no original
kext address or hand-written ApplePMGR vtable is baked into the archive.
"""
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/sheng-platform-power'
SRC = Path(os.environ.get('UNIXNU_DEVICE', ROOT)) / 'drivers/PMGRNub/PMGRNub.cpp'
sys.path.insert(0, str(Path(__file__).resolve().parent))
from kernel_target import kernel_config

OUT.mkdir(parents=True, exist_ok=True)
config = kernel_config()
record_path = (ROOT / 'build/xnu/ios-obj' / (config + '_ARM64_BCM2837')
               / 'iokit' / config / 'IOPlatformExpert.cpo.json')
if not record_path.is_file():
    raise SystemExit(f'missing compile record {record_path}; run the kernel bootstrap pass first')
if not SRC.is_file():
    raise SystemExit(f'missing PMGR nub source {SRC}')
record = json.loads(record_path.read_text().strip().rstrip(','))
obj = OUT / 'PMGRNub.o'
command, i = [], 0
arguments = record['arguments']
while i < len(arguments):
    arg = arguments[i]
    if arg == record['file']:
        command.append(str(SRC))
    elif arg == '-o':
        command += ['-o', str(obj)]
        i += 1
    elif arg == '-Xclang' and arguments[i + 1].startswith('-W'):
        i += 1
    elif not arg.startswith('-W'):
        command.append(arg)
    i += 1
command += ['-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter',
            '-Wno-reorder-init-list', '-Wno-unnecessary-virtual-specifier',
            '-Wno-deprecated-enum-enum-conversion', '-Wno-c99-designator',
            '-Wno-missing-designated-field-initializers']
result = subprocess.run([str(v) for v in command], cwd=record['directory'],
                        capture_output=True, text=True)
(OUT / 'compile.log').write_text(result.stdout + result.stderr)
if result.returncode:
    raise SystemExit('PMGRNub compile failed: ' + (result.stdout + result.stderr)[-3000:])
archive = OUT / 'libShengPlatformPower.a'
archive.unlink(missing_ok=True)
ar = subprocess.run(['xcrun', 'ar', 'rcs', str(archive), str(obj)], capture_output=True, text=True)
if ar.returncode:
    raise SystemExit('PMGRNub archive failed: ' + (ar.stdout + ar.stderr)[-2000:])
print(f'PMGRNub: {archive}')
