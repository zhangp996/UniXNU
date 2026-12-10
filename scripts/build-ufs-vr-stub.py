#!/usr/bin/env python3
"""Build the bring-up VerifiedRoot stub archive for KonaUfs (no signed owner-root policy here)."""
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build/ufs-vr-stub"
OUT.mkdir(parents=True, exist_ok=True)
source = ROOT / "drivers/KonaUfs/UfsVrStub.c"
object_ = OUT / "UfsVrStub.o"
archive = OUT / "libUfsVrStub.a"
command = ["xcrun", "clang", "-c", "-o", str(object_), "-target", "arm64-apple-ios17.0",
           "-mkernel", "-nostdinc", "-std=gnu11", "-O2", "-fno-builtin", str(source)]
result = subprocess.run(command, capture_output=True, text=True)
(OUT / "compile.log").write_text(result.stdout + result.stderr)
if result.returncode:
    raise SystemExit("UfsVrStub compile failed: " + (result.stdout + result.stderr)[-2000:])
archive.unlink(missing_ok=True)
subprocess.run(["xcrun", "ar", "rcs", archive, object_], check=True)
print(f"UfsVrStub: {archive}")
