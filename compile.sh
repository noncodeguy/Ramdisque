#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 1

echo "Cleaning up caches.."
rm -rf dist build Ramdisque.spec
echo "Checking for PyInstaller..."
while true; do
  if [[ -z "$(which PyInstaller)" ]]; then
    echo "Didn't find PyInstaller. Installing..."
    python3 -m pip install PyInstaller
  else
    echo "Found existing PyInstaller in directory: "$(which PyInstaller)", continuing..."
    break
  fi
done

echo "Compiling PyQt5 version..."

mkdir -p ~/Desktop/Ramdisque/Contents
cp ./sshrd32.sh ~/Desktop/Ramdisque/Contents/sshrd32
cp ./sshrd64.sh ~/Desktop/Ramdisque/Contents/sshrd64
cp ./sshrd64e.sh ~/Desktop/Ramdisque/Contents/sshrd64e
cp ./main.sh ~/Desktop/Ramdisque/Contents/main

python3.11 -m PyInstaller --noconfirm --windowed --name "Ramdisque" \
  --add-data "Contents:Contents" \
  --add-binary "Contents/sshrd64:Contents" \
  --add-binary "Contents/main:Contents" \
  ./Ramdisque-Qt5.py && echo "Compile success! Grab your application and check it out." || echo "Compile failed. Read the log if there's any errors."

echo "About to compile the Tkinter version. Press Enter to continue."
read -s

mv ./dist/Ramdisque.app ./Ramdisque-Qt5.app
echo "Installing dependencies via pip..."
python3 -m pip install pyte pexpect ptyprocess tkmacosx || echo "Install failed, Read the log if there's any errors."
echo "Compiling Tkinter version..." 

python3 -m PyInstaller --clean --noconfirm --windowed \
  --target-arch universal2 \
  --name Ramdisque \
  --add-data "Contents:Contents" \
  --collect-all pyte \
  --collect-all pexpect \
  --collect-all ptyprocess \
  --collect-all tkmacosx \
  ./Ramdisque-Tkinter.py || echo "Compile failed. Read the log if there'a any errors."
mv ./dist/Ramdisque.app ./Ramdisque-Tkinter.app
rm -rf ~/Desktop/Ramdisqu
echo "Compile success! Grab your application and check it out."