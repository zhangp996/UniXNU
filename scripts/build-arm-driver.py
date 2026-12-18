#!/usr/bin/env python3
"""Compile the generic platform expert against the actual source-kernel ABI."""
import argparse
import json
import tomllib
from pathlib import Path
import subprocess
import sys

from kernel_target import ARCH, TRIPLE, check_object

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
catalog = {entry['id']: entry for entry in tomllib.loads((ROOT / 'components.toml').read_text())['component']
           if entry['kind'] == 'driver' and any(name.endswith('.cpp') for name in entry.get('source_files', []))}
aliases = {entry.get('legacy_name', identifier): identifier for identifier, entry in catalog.items()}
auxiliary = ['NativeLegacyDisplay', 'NativeGOPPresenter', 'NativeOfflineGPU', 'NativeOfflineAccelerator', 'NativeIOGPUProviderProbe']
parser.add_argument('component', choices=sorted(set(catalog) | set(aliases) | set(auxiliary)))
parser.add_argument('--negative-aes-kat', action='store_true', help='Isolated own-source wrong-answer refusal control; never changes original inputs')
parser.add_argument('--verified-root', action='store_true', help='Authenticate all actual disk reads against an independently signed immutable policy')
parser.add_argument('--verified-root-bundle', action='store_true', help='Select exactly one capacity-matching policy per device, then independently authenticate it')
parser.add_argument('--negative-verified-block', action='store_true', help='Negative own-buffer control: corrupt only the completed DMA snapshot')
args = parser.parse_args()
identifier = aliases.get(args.component, args.component)
if identifier == 'ShengUfs' and ARCH == 'arm64e':
    if any((args.negative_aes_kat, args.verified_root, args.verified_root_bundle, args.negative_verified_block)):
        parser.error('The source UFS runtime always uses the authenticated policy bundle of the OS profile')
    raise SystemExit(subprocess.call([sys.executable, ROOT / 'scripts/build-sheng-source-storage.py', '--tree', ROOT]))
metadata = catalog.get(identifier, {})
runtime = metadata.get('legacy_name', identifier)
args.component = runtime
if args.verified_root_bundle and not args.verified_root:
    parser.error('A policy bundle requires verified block mode')
if args.verified_root_bundle and args.negative_verified_block:
    parser.error('Select either bundle policy qualification or the isolated DMA snapshot fault')
if (args.verified_root or args.negative_verified_block) and args.component != 'NativeVirtioBlock':
    parser.error('Verified block mode requires the concrete read-only block transport')
if args.negative_verified_block and not args.verified_root:
    parser.error('The isolated input fault requires verified block mode')
component = args.component
recipe = ROOT / 'build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json'
record = json.loads(recipe.read_text().strip().rstrip(','))
directory = 'GopFramebuffer' if runtime in ('NativeLegacyDisplay', 'NativeGOPPresenter') else 'AdrenoMetal' if runtime in ('NativeOfflineGPU', 'NativeOfflineAccelerator', 'NativeIOGPUProviderProbe') else identifier
filename = next((name for name in metadata.get('source_files', []) if name.endswith('.cpp')), runtime + '.cpp')
source = ROOT / 'drivers' / directory / filename
outputs = metadata.get('outputs', [])
archive_output = next((path for path in outputs if path.endswith('.a')), None)
aux_dirs = {'NativeLegacyDisplay':'native-legacy-display', 'NativeGOPPresenter':'native-gop-presenter',
            'NativeOfflineGPU':'native-offline-gpu', 'NativeOfflineAccelerator':'native-offline-accelerator',
            'NativeIOGPUProviderProbe':'native-original-provider'}
out = ROOT / Path(archive_output or outputs[0]).parent if outputs else ROOT / 'build' / aux_dirs[runtime]
if args.verified_root:
    out = ROOT / ('build/virtio-mmio-block-verified-fault' if args.negative_verified_block else 'build/virtio-mmio-block-verified')
    if args.verified_root_bundle:
        out = ROOT / 'build/virtio-mmio-block-verified-bundle'
out.mkdir(parents=True, exist_ok=True)
if args.negative_aes_kat:
    if component != 'NativeAES':
        parser.error('The own-source KAT control requires NativeAES')
    out = ROOT / 'build/software-aes-kat-negative'
    out.mkdir(parents=True, exist_ok=True)
    text = source.read_text()
    marker = '0x76,0x49,0xab,0xac'
    if text.count(marker) != 1:
        raise SystemExit('The exact own-source NIST answer was not uniquely identified')
    (out / 'OriginalAESABI.h').write_bytes(source.with_name('OriginalAESABI.h').read_bytes())
    source = out / 'NativeAES.cpp'
    source.write_text(text.replace(marker, '0x77,0x49,0xab,0xac'))
destination = out / (component + '.o')
arguments = record['arguments']
command = []
index = 0
while index < len(arguments):
    value = arguments[index]
    if value == record['file']:
        command.append(str(source))
    elif value == '-o':
        command.extend(['-o', str(destination)])
        index += 1
    elif value == '-Xclang' and arguments[index + 1].startswith('-W'):
        index += 1
    elif not value.startswith('-W'):
        command.append(value)
    index += 1
command.extend(['-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter',
                '-Wno-c99-designator', '-Wno-reorder-init-list', '-Wno-deprecated-enum-enum-conversion',
                '-Wno-unnecessary-virtual-specifier', '-I', str(ROOT / '.cache/xnu-work/osfmk')])
if component in ('NativeVirtioBlock', 'NativeRamBlock', 'NativeUfs'):
    command += ['-I', str(ROOT / 'build/storage-abi/include')]
    if args.verified_root:
        command += ['-I', str(ROOT / 'kits/VerifiedRoot/include'), '-DNATIVE_VERIFIED_BLOCK=1']
    if args.negative_verified_block:
        command += ['-DNATIVE_VERIFIED_BLOCK_INJECT_FAULT=1']
    if args.verified_root_bundle:
        command += ['-DNATIVE_VERIFIED_BLOCK_MULTI_POLICY=1']
if component == 'NativeUfs':
    # Bring-up build without the VerifiedRoot policy closure (unverified root is gated by
    # the native-ufs-allow-unverified=1 boot argument in the device driver source).
    command += ['-mgeneral-regs-only', '-Wno-error']
if component=='NativeOfflineGPU':
    command += ['-I',str(ROOT/'drivers/VirtioMmioConsole')]
if component in ('NativeLegacyDisplay','NativeHidInput'):
    command += ['-I', str(out)]
if component == 'NativeAdreno':
    command += ['-I', str(ROOT / 'kits/ArmSmmu4K'), '-I', str(ROOT / 'kits/AdrenoPM4'),
                '-I', str(ROOT / 'kits/sheng'), '-I', str(ROOT / 'kits/Sm8550Platform'), '-I', str(ROOT / 'kits/AdrenoFirmware'),
                '-I', str(ROOT / 'build/sheng-gmu'), '-I', str(ROOT / 'build/adreno740/include')]
(out / 'compile-command.json').write_text(json.dumps(command, indent=2) + '\n')
result = subprocess.run(command, cwd=record['directory'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
(out / 'compile.log').write_text(result.stdout)
if result.returncode:
    raise SystemExit(result.stdout[-3500:])
check_object(destination.read_bytes(), component)
if identifier == 'ShengUfs':
    import struct
    source_dir = source.parent
    extra_units = [name for name in ('IOBlockStorageDevice.cpp', 'TargetStorageRuntime.cpp')
                   if (source_dir / name).is_file()]
    late_members = []
    def compile_extra(unit):
        raw = out / (Path(unit).stem + '.o')
        extra = list(command)
        for index, value in enumerate(extra):
            if value == str(source):
                extra[index] = str(source_dir / unit)
            elif value == str(destination):
                extra[index] = str(raw)
        result = subprocess.run(extra, cwd=record['directory'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        (out / (Path(unit).stem + '.compile.log')).write_text(result.stdout)
        if result.returncode:
            raise SystemExit(result.stdout[-5000:])
        return raw
    def globalize_symbol(path, symbol):
        blob = bytearray(path.read_bytes())
        if struct.unpack_from('<I', blob, 0)[0] != 0xfeedfacf:
            raise SystemExit(f'{path}: not MH_MAGIC_64')
        ncmds = struct.unpack_from('<I', blob, 16)[0]
        at = 32
        symtab = None
        for _ in range(ncmds):
            cmd, size = struct.unpack_from('<II', blob, at)
            if cmd == 2:
                symtab = struct.unpack_from('<IIII', blob, at + 8)
            at += size
        if symtab is None:
            raise SystemExit(f'{path}: no symtab')
        symoff, nsyms, stroff, strsize = symtab
        exposed = 0
        for k in range(nsyms):
            off = symoff + k * 16
            strx, typ = struct.unpack_from('<IB', blob, off)
            if strx >= strsize:
                continue
            end = blob.index(0, stroff + strx)
            name = bytes(blob[stroff + strx:end]).decode()
            if name == symbol and not (typ & 0xe0) and not (typ & 1):
                blob[off + 4] = typ | 1
                exposed += 1
        if exposed != 1:
            raise SystemExit(f'{path}: initializer {symbol} not uniquely found ({exposed})')
        path.write_bytes(blob)
    def late_object(raw, symbol):
        late = raw.with_name(raw.stem + '.late.o')
        llvm_objcopy = '/usr/bin/llvm-objcopy' if Path('/usr/bin/llvm-objcopy').exists() else 'llvm-objcopy'
        subprocess.run([llvm_objcopy, '--remove-section=__DATA,__mod_init_func', str(raw), str(late)], check=True)
        globalize_symbol(late, symbol)
        return late
    if 'IOBlockStorageDevice.cpp' in extra_units:
        raw = compile_extra('IOBlockStorageDevice.cpp')
        late_members.append(late_object(raw, '__GLOBAL__sub_I_IOBlockStorageDevice.cpp'))
    late_members.append(late_object(destination, '__GLOBAL__sub_I_NativeUfs.cpp'))
    if 'TargetStorageRuntime.cpp' in extra_units:
        late_members.append(compile_extra('TargetStorageRuntime.cpp'))
    archive = out / ('lib' + identifier + '.a')
    archive.unlink(missing_ok=True)
    llvm_ar = '/usr/bin/llvm-ar' if Path('/usr/bin/llvm-ar').exists() else 'llvm-ar'
    subprocess.run([llvm_ar, 'rcs', archive, *[str(member) for member in late_members]], check=True)
else:
    archive = out / ('lib' + identifier + '.a')
    archive.unlink(missing_ok=True)
    subprocess.run(['xcrun', 'ar', 'rcs', archive, destination], check=True)
print(f'{identifier}: -Werror build and {TRIPLE} object audit passed')
