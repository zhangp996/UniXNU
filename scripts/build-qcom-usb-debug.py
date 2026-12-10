#!/usr/bin/env python3
"""Build libQcomXnuUsbDebug.a from the module sources against this tree's own compile records.

The six XNU units the module patches are compiled by the kernel build itself;
this script only builds the module archive:

  usb/Dwc3.c, soc/QcomUsbQualify.c, soc/QcomUsbDmaDomain.c,
  kernel/QcomXnuUsbDebug.c, kernel/QcomUsbScreenshot.c

The command line is replayed from the target tree's own pe_kprintf.o.json record,
so the objects match the kernel ABI and toolchain exactly.  The SoC profile is
selected explicitly with -DQUD_SOC_HEADER and is never guessed.  Writes
build/qcom-usb-debug/{*.o,libQcomXnuUsbDebug.a,build-report.json,compile.log}.

Run after the kernel bootstrap pass has left its compile records behind.
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / 'drivers/QcomXnuUsbDebug'
OUT = ROOT / 'build/qcom-usb-debug'
from kernel_target import kernel_config

RECORD = (ROOT / 'build/xnu/ios-obj' / (kernel_config() + '_ARM64_BCM2837')
          / 'pexpert' / kernel_config() / 'pe_kprintf.o.json')
SOURCES = (
    'usb/Dwc3.c',
    'soc/QcomUsbQualify.c',
    'soc/QcomUsbDmaDomain.c',
    'kernel/QcomXnuUsbDebug.c',
    'kernel/QcomUsbScreenshot.c',
)
DEFAULT_PROFILE = 'soc/Sm8250.h'

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--output', type=Path, default=OUT)
parser.add_argument('--soc', default=DEFAULT_PROFILE,
                    help='profile path relative to the module root (default: soc/Sm8250.h)')
parser.add_argument('--ar', default=None, help='archiver (default: the toolchain ar, then llvm-ar)')
parser.add_argument('--nm', default=None, help='nm for the import audit (default: llvm-nm)')
args = parser.parse_args()

profile = args.soc
if not (MODULE / profile).is_file():
    sys.exit('missing SoC profile: ' + str(MODULE / profile))
if not RECORD.is_file():
    sys.exit('missing compile record ' + str(RECORD) + '; run the kernel bootstrap pass first')

# QcomUsbSoc.h requires this macro; the profile is included through it.
# XNU_QCOM_USB_DEBUG_BOOT_PROGRESS follows the kernel's XNU_BOOT_PROGRESS selection: the module's
# panel rows and IMEM reset path are weak imports of the consumer BootProgress/BootReset components
# and must stay out of the archive when that layer is not linked.
boot_progress = os.environ.get('XNU_BOOT_PROGRESS', '0')
flags = ['-DQUD_SOC_HEADER="' + profile + '"', '-I', str(MODULE), '-I', str(MODULE / 'include'),
         '-I', str(MODULE / 'soc'), '-DXNU_QCOM_USB_DEBUG_BOOT_PROGRESS=' + ('1' if boot_progress == '1' else '0'),
         '-Wall', '-Wextra', '-Wno-unused-parameter']

record = json.loads(RECORD.read_text().strip().rstrip(','))
out = args.output if args.output.is_absolute() else ROOT / args.output
out.mkdir(parents=True, exist_ok=True)

prefix = os.environ.get('CLT_PREFIX', '')
toolchain_ar = Path(prefix, 'bin/ar') if prefix else None
# Prefer llvm-ar: it reads Mach-O objects and supports -D.  The Apple ar shim works too but not with -D.
ar = args.ar or shutil.which('llvm-ar') or (str(toolchain_ar) if toolchain_ar and toolchain_ar.is_file()
                                            else shutil.which('ar'))
nm = args.nm or shutil.which('llvm-nm') or shutil.which('nm')
if not ar or not nm:
    sys.exit('no archiver or nm found; pass --ar and --nm')

objects, log = [], []
report = {'module': str(MODULE), 'profile': profile, 'record': str(RECORD),
          'record_file': record['file'], 'sources': {}}


def replay(source, destination):
    command, index, arguments = [], 0, record['arguments']
    while index < len(arguments):
        value = arguments[index]
        if value == record['file']:
            command.append(str(source))
        elif value in ('-MF', '-MT', '-MQ'):
            index += 2
            continue
        elif value == '-o':
            command.extend(['-o', str(destination)])
            index += 1
        else:
            command.append(value)
        index += 1
    return command + flags


failures = 0
for unit in SOURCES:
    source = MODULE / unit
    destination = out / (Path(unit).stem + '.o')
    command = replay(source, destination)
    result = subprocess.run(command, cwd=record['directory'], capture_output=True, text=True)
    log.append('== ' + unit + ' rc=' + str(result.returncode) + '\n'
               + command[0] + ' ...\n' + result.stdout + result.stderr)
    if result.returncode:
        failures += 1
        continue
    objects.append(destination)
    report['sources'][unit] = {'sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
                               'object_bytes': destination.stat().st_size}

(out / 'compile.log').write_text('\n'.join(log) + '\n')
if failures or len(objects) != len(SOURCES):
    print('\n'.join(log)[-6000:])
    sys.exit(str(failures) + ' module unit(s) failed to compile; see ' + str(out / 'compile.log'))

archive = out / 'libQcomXnuUsbDebug.a'
archive.unlink(missing_ok=True)
# llvm-ar takes -D for a deterministic archive; the Apple ar shim of the Linux toolchain does not, so fall back.
environment = dict(os.environ, ZERO_AR_DATE='1')
for flags in ('rcsD', 'rcs'):
    result = subprocess.run([ar, flags, str(archive), *[str(path) for path in objects]],
                            capture_output=True, text=True, env=environment)
    if result.returncode == 0:
        break
else:
    sys.exit('archiver failed:\n' + result.stdout + result.stderr)

imports, exports = set(), set()
for path in objects:
    undefined = subprocess.run([nm, '-u', str(path)], capture_output=True, text=True)
    for line in undefined.stdout.splitlines():
        fields = line.split()
        if fields and len(fields) <= 2:
            name = fields[-1]
            if name.startswith('_') and not name.startswith('___'):
                imports.add(name)
    defined = subprocess.run([nm, '-g', str(path)], capture_output=True, text=True)
    for line in defined.stdout.splitlines():
        fields = line.split()
        if len(fields) >= 3 and fields[-2] not in ('U', 'u'):
            exports.add(fields[-1])

report.update({'archive': str(archive),
               'archive_sha256': hashlib.sha256(archive.read_bytes()).hexdigest(),
               'archive_bytes': archive.stat().st_size,
               'objects': [path.name for path in objects],
               'external_imports': sorted(imports),
               'exports': sorted(exports),
               'import_audit': 'every import must be an XNU kernel symbol or an archive-internal definition',
               'hardware_verified': False})
(out / 'build-report.json').write_text(json.dumps(report, indent=2) + '\n')
print('QcomXnuUsbDebug: ' + str(len(objects)) + ' units, ' + str(archive.stat().st_size)
      + ' B archive, sha256 ' + report['archive_sha256'])
