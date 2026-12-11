#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 1

# pre-compile stage, get dependencies
chmod +x .
echo "Cleaning up caches.."
rm -rf dist build Ramdisque.spec Contents Ramdisque-PyQt5.app Ramdisque-Tkinter.app
echo "This script will compile windowed application of Ramdisque written in PyQt5 & Tkinter. Press Enter to continue."
read -s 
echo "Checking for PyInstaller..."
while true; do
  if [[ -z "$(which PyInstaller)" ]]; then
    echo "Didn't find PyInstaller. Installing..."
    python3.11 -m pip install PyInstaller
  else
    echo "Found existing PyInstaller in directory: "$(which PyInstaller)", continuing..."
    break
  fi
done
echo "Installing PyQt5..."
python3.11 -m pip install PyQt5
echo "Compiling PyQt5 version..."

mkdir -p ~/Desktop/Ramdisque/Contents
cp ./sshrd32.sh ~/Desktop/Ramdisque/Contents/sshrd32.sh
cp ./sshrd64.sh ~/Desktop/Ramdisque/Contents/sshrd64.sh
cp ./sshrd64e.sh ~/Desktop/Ramdisque/Contents/sshrd64e.sh
cp ./main.sh ~/Desktop/Ramdisque/Contents/main.sh
cp ./sshcommand.sh ~/Desktop/Ramdisque/Contents/sshcommand.sh
cp ./update.sh ~/Desktop/Ramdisque/Contents/update.sh

python3.11 -m PyInstaller --noconfirm --windowed --name "Ramdisque" \
  --add-data "Contents:Contents" \
  --add-binary "Contents/sshrd64.sh:Contents" \
  --add-binary "Contents/main.sh:Contents" \
  ./Ramdisque-Qt5.py && echo "Compile success! Moving essential assets and scripts..." || echo "Compile failed. Read the log if there's any errors."

RDSQUE="Ramdisque.app/Contents/Ramdisk"

# move files to target directories
mkdir -p "./dist/$RDSQUE"
mkdir -p "./dist/Ramdisque,app/Contents/Resources/icons"
cp -R bin "./dist/$RDSQUE/bin"
cp -R resources "./dist/$RDSQUE/resources"
cp sshrd32.sh "./dist/$RDSQUE/sshrd32.sh"
cp sshrd32.sh "./dist/$RDSQUE/sshrd32.sh"
cp sshrd64.sh "./dist/$RDSQUE/sshrd64.sh"
cp sshrd64e.sh "./dist/$RDSQUE/sshrd64e.sh"
cp sshcommand.sh "./dist/$RDSQUE/sshcommand.sh"
cp main.sh "./dist/$RDSQUE/main.sh"
cp update.sh "./dist/$RDSQUE/update.sh"
cp MANUAL.md "./dist/$RDSQUE/MANUAL.md"
cp -R ./icons ./dist/Ramdisque.app/Contents/Resources/icons
rm ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns
cp ./icons/icon-windowed.icns ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns
mv ./dist/Ramdisque.app ./Ramdisque-PyQt5.app

echo "Success! About to compile the Tkinter version. Press Enter to continue."
read -s
echo "Installing dependencies via pip..."
python3.11 -m pip install pyte pexpect ptyprocess tkmacosx || echo "Install failed, Read the log if there's any errors."
echo "Compiling Tkinter version..." 

python3.11 -m PyInstaller --clean --noconfirm --windowed \
  --target-arch universal2 \
  --name Ramdisque \
  --add-data "Contents:Contents" \
  --collect-all pyte \
  --collect-all pexpect \
  --collect-all ptyprocess \
  --collect-all tkmacosx \
  ./Ramdisque-Tkinter.py && echo "Compile success! Moving essential assets and scripts..." || echo "Compile failed. Read the log if there'a any errors."

# move file for tkinter
mkdir -p "./dist/$RDSQUE"
mkdir -p "./dist/Ramdisque,app/Contents/Resources/icons"
cp -R bin "./dist/$RDSQUE/bin"
cp -R resources "./dist/$RDSQUE/resources"
cp sshrd32.sh "./dist/$RDSQUE/sshrd32.sh"
cp sshrd32.sh "./dist/$RDSQUE/sshrd32.sh"
cp sshrd64.sh "./dist/$RDSQUE/sshrd64.sh"
cp sshrd64e.sh "./dist/$RDSQUE/sshrd64e.sh"
cp sshcommand.sh "./dist/$RDSQUE/sshcommand.sh"
cp main.sh "./dist/$RDSQUE/main.sh"
cp -R ./icons ./dist/Ramdisque.app/Contents/Resources/icons
rm ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns
cp ./icons/icon-windowed.icns ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns

mv ./dist/Ramdisque.app ./Ramdisque-Tkinter.app
rm -rf ~/Desktop/Ramdisque/Contents
echo "Since the directories are hardcoded, you'll have to move those applications to /Applications to make it work. Press Enter to move."
read -s
mv ./Ramdisque-PyQt5.app /Applications/Ramdisque.app
mv ./Ramdisque-Tkinter.app /Applications/Ramdisque-Tkinter.app
echo "Compile success! You may now test your application."