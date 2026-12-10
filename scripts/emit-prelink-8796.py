#!/usr/bin/env python3
"""Emit the xnu-8796 prelink with the A11 Libm coefficient tables treated as inline data.

The published xnu-8796 kernelcache keeps float/double coefficient tables inside
com.apple.kec.Libm's __TEXT_EXEC between a `ret` and the next `stp x29,x30,[sp,#-N]!`
prologue.  emit_prelink's instruction inventory decodes those words as code and
rejects the first PC-relative word whose target leaves the component extents.
Instead of hardcoding a byte range, this wrapper derives each offending pool from
the kernelcache, checks that it still sits between a function epilogue and the next
prologue, adds its exact content (prefix/size/SHA-256) to the emitter's known
inline data, and retries.  No kernel bytes are rewritten.
"""
import argparse
import hashlib
import json
import struct
import sys
from pathlib import Path

KIT = Path(__file__).resolve().parents[1] / 'kits/XnuPrelink'
sys.path.insert(0, str(KIT))
import emit_prelink  # noqa: E402
from native_prelink import macho, backed_offset, unserialize_xml  # noqa: E402

RET = 0xd65f03c0
STP_FP_LR_MASK = 0xffc07fff
STP_FP_LR = 0xa9807bfd


def module_text_exec(original_data, parent, address):
    info = next(s for s in parent if s['name'] == '__PRELINK_INFO')
    at = backed_offset(parent, info['va'], info['filesize'], len(original_data))
    metadata = unserialize_xml(original_data[at:at + info['filesize']])
    for entry in metadata['_PrelinkInfoDictionary']:
        load = entry.get('_PrelinkExecutableLoadAddr')
        if not load or not entry.get('_PrelinkExecutableSize'):
            continue
        try:
            header = backed_offset(parent, load, 32, len(original_data))
            module = macho(original_data, header)
        except ValueError:
            continue
        for segment in module['segments']:
            if segment['name'] == '__TEXT_EXEC' and segment['va'] <= address < segment['va'] + segment['filesize']:
                return segment
    return None


def derive_pool(original_data, parent, address):
    segment = module_text_exec(original_data, parent, address)
    if segment is None:
        raise SystemExit(f'{address:#x}: no owning __TEXT_EXEC component')
    base, size = segment['va'], segment['filesize']
    at = backed_offset(parent, base, size, len(original_data))
    blob = original_data[at:at + size]

    def word(va):
        return struct.unpack_from('<I', blob, va - base)[0]

    start = None
    for va in range(address - 4, base - 1, -4):
        if word(va) == RET:
            start = va + 4
            break
    if start is None:
        raise SystemExit(f'{address:#x}: no function epilogue before the encoding')
    end = None
    for va in range(address, base + size - 3, 4):
        if word(va) & STP_FP_LR_MASK == STP_FP_LR:
            end = va
            break
    if end is None or end <= start:
        raise SystemExit(f'{address:#x}: no next prologue after the encoding')
    content = blob[start - base:end - base]
    if len(content) < 16 or len(content) % 4:
        raise SystemExit(f'{address:#x}: derived pool has an invalid extent')
    prefix = content[:16].hex()
    digest = hashlib.sha256(content).hexdigest()
    print(f'prelink: {address:#x}: inline data 0x{start:x}..0x{end:x} '
          f'({len(content)} bytes) after {RET:#x} before {STP_FP_LR:#x}', file=sys.stderr)
    return prefix, len(content), digest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--kernel', required=True, type=Path)
    parser.add_argument('--prelinked', required=True, type=Path)
    parser.add_argument('--root', required=True, action='append')
    parser.add_argument('--slide', required=True, type=lambda value: int(value, 0))
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--early-security-init', action='append', default=[])
    parser.add_argument('--exclude', action='append', default=[])
    args = parser.parse_args()
    if args.output.exists():
        raise SystemExit('Refuse to overwrite an existing candidate')
    initializers = {}
    for request in args.early_security_init:
        identifier, separator, address = request.partition('=')
        if not separator or not identifier or identifier in initializers:
            parser.error('Use one BUNDLE=ORIGINAL_VA initializer per module')
        initializers[identifier] = int(address, 0)
    native_data, original_data = args.kernel.read_bytes(), args.prelinked.read_bytes()
    if struct.unpack_from('<I', original_data, 12)[0] == 12:
        raise SystemExit('This wrapper handles the static MH_EXECUTE prelink only')
    parent = macho(original_data)['segments']
    for _ in range(32):
        try:
            image, report = emit_prelink.emit(native_data, original_data, args.root,
                                              args.slide, initializers or None, args.exclude)
            break
        except ValueError as error:
            message = str(error)
            marker = 'External PC-relative encoding at 0x'
            if marker not in message:
                raise
            address = int(message.split(marker, 1)[1].split(';', 1)[0], 16)
            emit_prelink.MATH_LITERAL_POOLS += (derive_pool(original_data, parent, address),)
    else:
        raise SystemExit('Too many inline-data ranges; refusing to continue')
    args.output.parent.mkdir(parents=True, exist_ok=True)
    # The prelink ran; only --skip-prelink staging sets this true.  Record it
    # explicitly so the candidate report is self-describing.
    report['prelink_skipped'] = False
    args.output.write_bytes(image)
    args.output.with_suffix('.json').write_text(json.dumps(report, indent=2) + '\n')
    print(f'Experimental candidate: {len(image)} bytes; executable bytes unchanged; runtime unqualified')


if __name__ == '__main__':
    main()
