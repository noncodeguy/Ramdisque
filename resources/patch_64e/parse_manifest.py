#!/usr/bin/env python3
"""Parse BuildManifest.plist and emit KEY=VALUE lines for the given board."""
import plistlib
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) != 3:
        sys.stderr.write("usage: parse_manifest.py <BuildManifest.plist> <board>\n")
        return 64

    manifest = plistlib.loads(Path(sys.argv[1]).read_bytes())
    board = sys.argv[2]

    identity = next(
        (item for item in manifest["BuildIdentities"]
         if item.get("Info", {}).get("DeviceClass") == board),
        None,
    )
    if identity is None:
        sys.stderr.write(f"BuildManifest has no identity for {board}\n")
        return 1

    required = {
        "iBEC": "iBEC",
        "DeviceTree": "DeviceTree",
        "KernelCache": "KernelCache",
        "RestoreRamDisk": "RestoreRamDisk",
        "RestoreTrustCache": "RestoreTrustCache",
    }
    optional = {
        "iBSS": ("iBSS",),
        "RestoreSEP": ("RestoreSEP",),
        "SPTM": ("SPTM", "Ap,SPTM", "SecurePageTableMonitor", "RestoreSPTM"),
        "TXM": ("TXM", "Ap,TXM", "TrustedExecutionMonitor", "Ap,TrustedExecutionMonitor"),
        "AOP": ("AOP",),
        "ANE": ("ANE",),
        "AVE": ("AVE",),
        "ISP": ("ISP",),
        "GFX": ("GFX",),
        "SIO": ("SIO",),
        "PMP": ("PMP", "Ap,PMP"),
    }

    images = identity["Manifest"]
    for output_name, manifest_name in required.items():
        path = images.get(manifest_name, {}).get("Info", {}).get("Path")
        if path is None:
            sys.stderr.write(
                f"BuildManifest identity {board} has no {manifest_name} path\n"
            )
            return 1
        print(f"{output_name}={path}")

    for output_name, candidates in optional.items():
        path = None
        for manifest_name in candidates:
            path = images.get(manifest_name, {}).get("Info", {}).get("Path")
            if path:
                break
        if path:
            print(f"{output_name}={path}")

    print(f"ManifestBuild={identity['Info'].get('BuildNumber', '')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())