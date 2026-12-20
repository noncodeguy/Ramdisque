#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR" || exit 1
cd ..

color_R=$(tput setaf 9)
color_G=$(tput setaf 10)
color_B=$(tput setaf 12)
color_Y=$(tput setaf 208)
color_N=$(tput sgr0)

log()    { echo "${color_G}[*] ${*:-}${color_N}"; }
warn()   { echo "${color_Y}[WARNING] ${*:-}${color_N}"; }
error()  { echo "${color_R}[ERROR] ${*:-}${color_N}"; }
input()  { echo "${color_B}${1}${color_N}"; }
mvvenv() {
  if [[ "$(uname -s)" == "Darwin" ]]; then
    mv venv venv-macos
  elif [[ "$(uname -s)" == "Linux" ]]; then
    mv venv venv-linux
  else
    error "error"
  fi
}
clean()  { error "Compile failed. Read the log if there's any errors." && rm -rf dist build Ramdisque.spec Contents Ramdisque-PyQt5.app Ramdisque-Tkinter.app && mvvenv; }

trap clean EXIT
clear

if [[ "$(uname -s)" == "Darwin" ]]; then
  # pre-compile stage, get dependencies
  chmod +x .
  log "Cleaning up caches.."
  rm -rf dist build Ramdisque.spec Contents Ramdisque-PyQt5.app Ramdisque-Tkinter.app
  log "This script will compile windowed application of Ramdisque written in PyQt5 & Tkinter."
  input "Press Enter to continue."
  read -s 
  log "Checking for python3..."
  if [[ -z "$(which python3)" ]]; then
    error "python3 is missing, please install it."
  fi
  input "Press Enter to use local environment, type anything and press Enter to use venv"
  read ansvenv
  if [[ -z "$ansvenv" ]]; then
    :
  else
    log "Activating venv for macOS..."
    mv venv-macos venv
    source venv/bin/activate
  fi

  warn
  input "Compile it just for your own host arch or dual archs? Press Enter for dual archs, type anything and press enter for host arch."
  read archans
  log "Compiling PyQt5 version..."

  mkdir -p ~/Desktop/Ramdisque/Contents
  cp ./sshrd32.sh ~/Desktop/Ramdisque/Contents/sshrd32.sh
  cp ./sshrd64.sh ~/Desktop/Ramdisque/Contents/sshrd64.sh
  cp ./sshrd64e.sh ~/Desktop/Ramdisque/Contents/sshrd64e.sh
  cp ./main.sh ~/Desktop/Ramdisque/Contents/main.sh
  cp ./sshcommand.sh ~/Desktop/Ramdisque/Contents/sshcommand.sh
  cp ./update.sh ~/Desktop/Ramdisque/Contents/update.sh
  RDSQUE="Ramdisque.app/Contents/Ramdisk"
  if [[ -z "$archans" ]]; then
    python3 -m PyInstaller --noconfirm --windowed --name "Ramdisque" \
    --target-arch universal2 \
    --add-data "Contents:Contents" \
    --add-binary "Contents/sshrd64.sh:Contents" \
    --add-binary "Contents/main.sh:Contents" \
    ./Ramdisque-Qt5.py && log "Compile success! Moving essential assets and scripts..."
  else
    python3 -m PyInstaller --noconfirm --windowed --name "Ramdisque" \
    --target-arch "$(uname -m)" \
    --add-data "Contents:Contents" \
    --add-binary "Contents/sshrd64.sh:Contents" \
    --add-binary "Contents/main.sh:Contents" \
    ./Ramdisque-Qt5.py && log "Compile success! Moving essential assets and scripts..." 
  fi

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
  mkdir -p "./dist/$RDSQUE/.appconfig"
  touch "./dist/$RDSQUE/version"
  {
    echo "1.0"
  } > "./dist/$RDSQUE/version"
  cp -R ./icons ./dist/Ramdisque.app/Contents/Resources/icons
  rm ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns
  cp ./icons/icon-windowed.icns ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns
  mv ./dist/Ramdisque.app ./Ramdisque.app

  log "Success! About to compile the Tkinter version."
  warn "Tkinter version is a deprecated project, since the file names/directories changed over several commits,"
  warn "The file structure that Tkinter recongizes is different from present."
  warn "The file aligning issue is a great problem. However, if you liked Tkinter's UI far more than PyQt5's, Maybe take some time to debug isn't a bad thing."
  input "Press Enter to stop compiling Tkinter version. type anything and press Enter to continue."
  read ans1
  if [[ -z "$ans1" ]]; then
    log "Before you test it out, unless you fixed the hardcoded directories' problem, Moving to /Applications is a crucial step."
    log "Press Enter to move, or type sth and Enter to exit."
    read ans2
    if [[ -z "$ans2" ]]; then
      log "Exiting..." && exit
    fi
    mv ./Ramdisque.app /Applications/Ramdisque.app
    log "Success! You may now launch your application in Launchpad/Apps to test it out."
    exit
  fi

  log "Compiling Tkinter version..." 
  python3 -m PyInstaller --clean --noconfirm --windowed \
    "$arch" \
    --name Ramdisque \
    --add-data "Contents:Contents" \
    --collect-all pyte \
    --collect-all pexpect \
    --collect-all ptyprocess \
    --collect-all tkmacosx \
    ./Ramdisque-Tkinter.py && log "Compile success! Moving essential assets and scripts..." || log "Compile failed. Read the log if there'a any errors."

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
  log "Since the directories are hardcoded, you'll have to move those applications to /Applications to make it work. Press Enter to move."
  read -s
  mv ./Ramdisque-PyQt5.app /Applications/Ramdisque.app
  mv ./Ramdisque-Tkinter.app /Applications/Ramdisque-Tkinter.app
  log "Compile success! You may now test your application."
elif [[ "$(uname -s)" == "Linux" ]]; then
  chmod +x .
  log "Cleaning up caches.."
  rm -rf dist build Ramdisque.spec Contents Ramdisque-PyQt5.app Ramdisque-Tkinter.app
  log "This script will compile windowed application of Ramdisque written in PyQt5 & Tkinter. Press Enter to continue."
  read -s 

  log "Checking for python3..."
  if [[ -z "$(which python3)" ]]; then
    err
  fi

fi