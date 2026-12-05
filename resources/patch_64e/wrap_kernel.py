#!/usr/bin/env python3
"""Wrap a raw kernelcache into a signed IMG4 using the stock IM4P as template."""
import sys
from pathlib import Path

from pyimg4 import Compression, IMG4, IM4M, IM4P, PayloadProperty


def main() -> int:
    if len(sys.argv) != 5:
        sys.stderr.write(
            "usage: wrap_kernel.py <raw> <stock.im4p> <out.img4> <im4m>\n"
        )
        return 64

    raw_path, original_path, output_path, im4m_path = map(Path, sys.argv[1:])
    original = IM4P(original_path.read_bytes())
    image = IM4P(fourcc="rkrn", description=original.description,
                 payload=raw_path.read_bytes())
    for prop in original.properties or []:
        image.add_property(PayloadProperty(fourcc=prop.fourcc, value=prop.value))
    image.payload.compress(Compression.LZFSE)
    output_path.write_bytes(
        IMG4(im4p=image, im4m=IM4M(im4m_path.read_bytes())).output()
    )
    print(f"wrote {output_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())