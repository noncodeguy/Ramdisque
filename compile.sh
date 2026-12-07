#!/usr/bin/env bash
python3.11 -m PyInstaller --clean --noconfirm --windowed \
  --target-arch universal2 \
  --name Ramdisque \
  --add-data "Contents:Contents" \
  --collect-all pyte \
  --collect-all pexpect \
  --collect-all ptyprocess \
  --collect-all tkmacosx \
  ~/Desktop/Ramdisque.py