#!/usr/bin/env python3
"""Prepare pinned GPU sources and build this repository's own iOS 16.7.16 (20H392) Metal addon.

Runs on macOS: fetches the pinned Mesa and metal2vulkan sources into .cache/,
applies the recorded Mesa patches, builds Turnip with the Darwin KMD for
arm64-apple-ios16.0, builds the AdrenoMetal plugin bundle for the same target,
and packs the owner-built plugin into an NGPUADD2 GPU addon. Nothing is copied
from another port's build artifact.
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


def run(*command, **kwargs):
    subprocess.run([str(part) for part in command], check=True, **kwargs)


def checkout(path, pin):
    if not path.exists():
        path.mkdir(parents=True)
        run('git', 'init', '-q', path)
        run('git', '-C', path, 'fetch', '--depth=1', pin.get('mirror', pin['repository']), pin['commit'])
        run('git', '-C', path, 'checkout', '--detach', 'FETCH_HEAD')
        return True
    revision = subprocess.check_output(['git', '-C', str(path), 'rev-parse', 'HEAD'], text=True).strip()
    if revision != pin['commit']:
        raise SystemExit(f'{path}: source revision differs from its pin')
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--adreno-patch', type=Path, help='our iOS 16 AdrenoMetal source patch')
    args = parser.parse_args()

    translator = json.loads((ROOT / 'scripts/data/gpu-metal-vulkan-inputs.json').read_text())['translator']
    checkout(ROOT / '.cache/gpu-reference/metal2vulkan', translator)

    pins = json.loads((ROOT / 'scripts/data/adreno-compiler-inputs.json').read_text())
    mesa = ROOT / '.cache/mesa-work'
    fresh = checkout(mesa, pins['mesa'])
    if fresh:
        for patch in pins['patches']:
            run('git', '-C', mesa, 'apply', ROOT / patch)
    sys.path.insert(0, str(ROOT / 'scripts'))
    from mesa_patch_identity import validate_recorded_patches
    validate_recorded_patches(ROOT, mesa, pins)

    if args.adreno_patch:
        patch = args.adreno_patch.resolve()
        adreno = ROOT / 'drivers/AdrenoMetal'
        check = subprocess.run(['git', '-C', str(adreno), 'apply', '--reverse', '--check', str(patch)],
                               capture_output=True, text=True)
        if check.returncode:
            run('git', '-C', adreno, 'apply', str(patch))

    venv = ROOT / '.cache/mesa-venv'
    if not (venv / 'bin/python').is_file():
        run(sys.executable, '-m', 'venv', venv)
    run(venv / 'bin/python', '-m', 'pip', 'install', '-q', '-r', ROOT / 'scripts/requirements-adreno-compiler.txt')

    run(sys.executable, ROOT / 'scripts/build-turnip-darwin.py', '--target', 'ios16')
    run(sys.executable, ROOT / 'scripts/build-adreno-metal-plugin.py', '--target', 'ios16', '--no-replay')

    plugin = ROOT / 'build/adreno-metal-plugin16'
    addon = ROOT / 'build/gpuaddon-ios16.bin'
    addon.unlink(missing_ok=True)
    env = dict(os.environ, ADRENO_PLUGIN_DIR=str(plugin))
    run(sys.executable, ROOT / 'scripts/make-gpu-addon.py', '--publish', '--no-daemon', addon, env=env)

    trust = plugin / 'trust.json'
    published_trust = ROOT / 'build/trust-ios16.json'
    shutil.copyfile(trust, published_trust)
    manifest = {
        'profile': 'ios-16.7.16-20H392',
        'target': 'arm64-apple-ios16.0',
        'mesa_commit': pins['mesa']['commit'],
        'translator_commit': translator['commit'],
        'adreno_metal_commit': subprocess.check_output(
            ['git', '-C', str(ROOT / 'drivers/AdrenoMetal'), 'rev-parse', 'HEAD'], text=True).strip(),
        'adreno740_commit': subprocess.check_output(
            ['git', '-C', str(ROOT / 'drivers/Adreno740'), 'rev-parse', 'HEAD'], text=True).strip(),
        'addon_sha256': hashlib.sha256(addon.read_bytes()).hexdigest(),
        'addon_bytes': addon.stat().st_size,
        'trust': json.loads(trust.read_text()),
        'adreno_patch_sha256': hashlib.sha256(args.adreno_patch.read_bytes()).hexdigest() if args.adreno_patch else None,
    }
    (ROOT / 'build/metal-addon-ios16.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print('PASS: own iOS 16 Metal addon', manifest['addon_sha256'], manifest['addon_bytes'], 'bytes')


if __name__ == '__main__':
    main()
