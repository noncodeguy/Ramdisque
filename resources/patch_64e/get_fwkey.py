#!/usr/bin/env python3.11
"""Read IV/key for a firmware image.

Supports two JSON structures:
  1. LIK index.html:     {"keys": [{"image": "iBEC", "iv": "...", "key": "..."}, ...]}
  2. LIK firmwares.json: {"devices": {product: {build: {image: {iv, key}}}}}

Usage:
    get_fwkey.py <json> <product> <build> <image> [--check]
Output:
    "<iv> <key>" on stdout (unless --check)
Exit:
    0 found, 1 file, 2 build/image not found, 3 missing iv/key
"""

import json
import sys
from pathlib import Path

IMAGE_ALIASES = {
    "iBSS":           ["iBSS", "iBss", "ibss"],
    "iBEC":           ["iBEC", "iBec", "ibec"],
    "KernelCache":    ["KernelCache", "Kernelcache", "kernelcache", "krnl"],
    "SPTM":           ["SPTM", "Sptm", "sptm"],
    "TXM":            ["TXM", "Txm", "txm"],
    "DeviceTree":     ["DeviceTree", "Devicetree", "devicetree"],
    "RestoreRamDisk": ["RestoreRamDisk", "RestoreRamdisk", "restoreramdisk"],
}


def die(msg, code):
    print(f"get_fwkey: {msg}", file=sys.stderr)
    sys.exit(code)


def lookup_lik_keys(data, image):
    """Structure 1: {"keys": [{"image": "...", "iv": "...", "key": "..."}]}"""
    keys = data.get("keys")
    if not isinstance(keys, list):
        return None, "no 'keys' list"

    aliases = set(IMAGE_ALIASES.get(image, [image]))
    for entry in keys:
        if not isinstance(entry, dict):
            continue
        img_name = entry.get("image", "")
        if img_name in aliases:
            iv = entry.get("iv")
            key = entry.get("key")
            if iv and key:
                return (iv, key), None
            return None, f"'{img_name}' found but missing iv/key"

    have = [e.get("image") for e in keys if isinstance(e, dict)]
    return None, f"image '{image}' not in keys list (have: {have})"


def lookup_nested(data, product, build, image):
    """Structure 2: {"devices": {product: {build: {image: {iv, key}}}}}"""
    devices = data.get("devices")
    if not isinstance(devices, dict):
        return None, "no 'devices' dict"

    dev = devices.get(product)
    if not isinstance(dev, dict):
        return None, f"product '{product}' not in json (have: {sorted(devices.keys())[:10]}...)"

    entry = dev.get(build)
    if not isinstance(entry, dict):
        return None, f"build '{build}' not in '{product}' (have: {sorted(dev.keys())[:10]}...)"

    aliases = IMAGE_ALIASES.get(image, [image])
    for cand in aliases:
        v = entry.get(cand)
        if isinstance(v, dict) and v.get("iv") and v.get("key"):
            return (v["iv"], v["key"]), None

    return None, f"image '{image}' not in '{product}/{build}' (have: {sorted(entry.keys())})"


def main():
    args = [a for a in sys.argv[1:] if a != "--check"]
    check_only = "--check" in sys.argv[1:]

    if len(args) != 4:
        die("usage: get_fwkey.py <json> <product> <build> <image> [--check]", 1)

    json_path, product, build, image = args

    path = Path(json_path)
    if not path.is_file():
        die(f"file not found: {json_path}", 1)

    try:
        data = json.loads(path.read_bytes())
    except json.JSONDecodeError as e:
        die(f"invalid json: {e}", 1)

    # 先试 LIK index.html 结构
    result, err_lik = lookup_lik_keys(data, image)
    if result is None:
        # 再试嵌套结构
        result, err_nested = lookup_nested(data, product, build, image)
        if result is None:
            die(f"lookup failed: {err_lik} / {err_nested}", 2)

    iv, key = result

    if check_only:
        print(f"{image}: ok (iv={iv[:8]}... key={key[:8]}...)", file=sys.stderr)
        return 0

    print(f"{iv} {key}")
    return 0


if __name__ == "__main__":
    sys.exit(main())