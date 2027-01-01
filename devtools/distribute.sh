#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR" || exit 1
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
clean()  { rm -rf dist build Ramdisque.spec Contents Ramdisque-PyQt6.app Ramdisque-Tkinter.app; }

log "This script will compile windowed application of Ramdisque written in PyQt6 & Tkinter."
log "After pressing Enter, all output contents including the apps you've compiled earlier, and the distribution packages will all be deleted."
input "Press Enter to continue."
read -s 
log "Checking for python3..."
if [[ -z "$(which python3)" ]]; then
  error "python3 is missing, please install it via setup.sh."
fi
rm -rf dist build Ramdisque.spec Contents Ramdisque-PyQt6.app Ramdisque-Tkinter.app Ramdisque.app Ramdisque.dmg releaselinux 

while true; do
  clear
  input "Compile the application only or create a new package for distributing? (1/2/3)"
  echo " 1) Compile only"
  echo " 2) Compile & Create Distribution Package"
  echo " 3) Just Clear Cache"
  input "Make a selection:"
  read anscomp
  if [[ $anscomp == 3 ]]; then
    log "Cleaning up caches..."
    log "Cleared."
    exit
  elif [[ $anscomp == 1 || $anscomp == 2 ]]; then
    break
  else
    error "1, 2 or 3 plz!"
    sleep 1
  fi
done

while true; do
  clear
  input "Use local environment or venv? (1/2)"
  echo " 1) venv"
  echo " 2) local"
  input "Make a selection:"
  read ansvenv
  if [[ $ansvenv == 2 ]]; then
    log "Proceed using local environment."
    sleep 1
    venv=0
    break
  elif [[ $ansvenv == 1 ]]; then
    log "Proceed using venv, make sure you've installed deps via setup.sh."
    sleep 1
    venv=1
    break
  else
    error "1 or 2 plz!"
    sleep 2
  fi
done

if [[ "$(uname -s)" == "Darwin" ]]; then
  # pre-compile stage, get dependencies
  clean
  chmod +x .

  sleep 2
  warn
  while true; do
    clear
    input "Compile it just for your own host arch or dual archs? (1/2)"
    echo " 1) Host arch ($(uname -m))"
    echo " 2) Dual archs (x86_64 + arm64)"
    input "Make a selection:"
    read archans
    if [[ $archans == 1 ]]; then
      log "Will compile just for your host arch."
      fat=0
      break
    elif [[ $archans == 2 ]]; then
      pyt="$(which python3)"
      if [[ "$(lipo -archs "$pyt")" != "x86_64 arm64" ]]; then
        error "Sorry bud, but your python does not support compiling fat binaries!"
        sleep 2
      else
        log "Will compile for dual archs (fat binary)."
        fat=1
        break
      fi
    else
      error "1 or 2 plz!"
      sleep 2
    fi
  done
  sleep 2
  
  while true; do
    clear
    input "Do you want to compile the Tkinter version? Before selecting, read the following:"
    warn "Tkinter version is a deprecated project, since the file names/directories changed over several commits,"
    warn "The file structure that Tkinter recongizes is different from present."
    warn "The file aligning issue is a great problem. However, if you liked Tkinter's UI far more than PyQt6's, Maybe take some time to debug isn't a bad thing."
    echo " 1) nope"
    echo " 2) yep i like tk"
    input "Make a selection:"
    read anstk
    if [[ $anstk == 1 ]]; then
      log "Will not compile tkinter version, smart choice."
      break
    elif [[ $anstk == 2 ]]; then
      warn "Lemme warn you again. Debugging this version is NOT a piece of cake. Press Enter to make sure you can handle this."
      read -s
      log "OK. Will compile tkinter version."
      break
    else
      error "1 or 2 plz!"
      sleep 2
    fi
  done
  sleep 2
  if [[ $venv == 1 ]]; then
    if [[ -z "$(ls | grep venv)" ]]; then
      error "No venv found. Please set up venv using setup.sh." && exit
    fi
    echo "Activating venv..."
    source venv/bin/activate
  fi
  if [[ -z "$(python3 -m pip list | grep PyQt6)" || -z "$(python3 -m pip list | grep pyinstaller)" ]]; then
    error "1 or more deps are missing. Install it via setup.sh." && exit
  fi
  if [[ $anstk == 2 ]]; then
    if [[ -z "$(python3 -m pip list | grep pyte)" || -z "$(python3 -m pip list | grep pexpect)" || -z "$(python3 -m pip list | grep ptyprocess)" || -z "$(python3 -m pip list | grep tkmacosx)" ]]; then
      error "1 or more deps for tkinter are missing. Install it via setup.sh." && exit
    fi
  fi

  log "Compiling PyQt6 version..."

  mkdir -p ./Contents
  cp ./sshrd32.sh ./Contents/sshrd32.sh
  cp ./sshrd64.sh ./Contents/sshrd64.sh
  cp ./sshrd64e.sh ./Contents/sshrd64e.sh
  cp ./main.sh ./Contents/main.sh
  cp ./sshcommand.sh ./Contents/sshcommand.sh
  cp ./update.sh ./Contents/update.sh
  RDSQUE="Ramdisque.app/Contents/Ramdisk"
  if [[ $fat == 1 ]]; then
    python3 -m PyInstaller --noconfirm --windowed --name "Ramdisque" \
    --target-arch universal2 \
    --add-data "Contents:Contents" \
    --add-binary "Contents/sshrd64.sh:Contents" \
    --add-binary "Contents/main.sh:Contents" \
    ./Ramdisque-Qt6.py && log "Compile success! Moving essential assets and scripts..."
  else
    python3 -m PyInstaller --noconfirm --windowed --name "Ramdisque" \
    --target-arch "$(uname -m)" \
    --add-data "Contents:Contents" \
    --add-binary "Contents/sshrd64.sh:Contents" \
    --add-binary "Contents/main.sh:Contents" \
    ./Ramdisque-Qt6.py && log "Compile success! Moving essential assets and scripts..." 
  fi

  # move files to target directories
  mkdir -p "./dist/$RDSQUE"
  mkdir -p "./dist/Ramdisque.app/Contents/Resources/icons"
  mkdir -p "./dist/Ramdisque.app/Contents/Ramdisk/bin/Darwin"
  cp -R ./bin/Darwin "./dist/$RDSQUE/bin"
  cp -R ./resources "./dist/$RDSQUE/resources"
  cp sshrd32.sh "./dist/$RDSQUE/sshrd32.sh"
  cp sshrd32.sh "./dist/$RDSQUE/sshrd32.sh"
  cp sshrd64.sh "./dist/$RDSQUE/sshrd64.sh"
  cp sshrd64e.sh "./dist/$RDSQUE/sshrd64e.sh"
  cp sshcommand.sh "./dist/$RDSQUE/sshcommand.sh"
  cp main.sh "./dist/$RDSQUE/main.sh"
  cp update.sh "./dist/$RDSQUE/update.sh"
  cp MANUAL.md "./dist/$RDSQUE/MANUAL.md"
  mkdir -p "./dist/$RDSQUE/.appconfig"
  cp -R ./icons ./dist/Ramdisque.app/Contents/Resources/icons
  rm ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns
  cp ./icons/icon-windowed.icns ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns
  mv ./dist/Ramdisque.app ./Ramdisque.app

  while true; do
    if [[ $anscomp == 2 ]]; then
      log "Proceeding to create distribution package..."
      rm "$RDSQUE/resources/sshtars/jelbrek.tar.xz" "$RDSQUE/resources/sshtars/TrollStore.tar"
      APP_PATH="$DIR/../Ramdisque.app"
      BG_PATH="$DIR/../icons/bg.png"
      if [[ -z "$(python3 -m pip list | grep dmgbuild)" ]]; then
        error "No dmgbuild installed. Install it via setup.sh." && exit
      fi
      dmgbuild -s "$DIR/dmgsetting.py" \
        -D app="$APP_PATH" \
        -D background="$BG_PATH" \
        "Ramdisque" \
        "Ramdisque.dmg"

      log "Success!"
      break
    elif [[ $anscomp == 1 ]]; then
      log "Will not create distribution package."
      break
    else
      error "Use lowercase y or n plz!"
      sleep 2
    fi
  done

  if [[ $anstk != 1 ]]; then
    sleep 2
    log "Compiling Tkinter version..." 
    if [[ $fat == 1 ]]; then
      warn "Tkinter version only supports x86_64! For arm64 users please install Rosetta 2 to run."
      warn "Continue with an Enter"
      read -s
    fi
    python3 -m PyInstaller --clean --noconfirm --windowed \
    --target-arch x86_64 \
    --name Ramdisque \
    --add-data "Contents:Contents" \
    --collect-all pyte \
    --collect-all pexpect \
    --collect-all ptyprocess \
    --collect-all tkmacosx \
    ./Ramdisque-Tkinter.py && log "Compile success! Moving essential assets and scripts..." || error "Compile failed. Read the log if there'a any errors."
    # move file for tkinter
    mkdir -p "./dist/$RDSQUE"
    mkdir -p "./dist/Ramdisque,app/Contents/Resources/icons"
    mkdir -p "./dist/Ramdisque.app/Contents/Ramdisk/bin/Darwin"
    cp -R ./bin/Darwin "./dist/$RDSQUE/bin"
    cp -R resources "./dist/$RDSQUE/resources"
    cp sshrd32.sh "./dist/$RDSQUE/sshrd32"
    cp sshrd32.sh "./dist/$RDSQUE/sshrd32"
    cp sshrd64.sh "./dist/$RDSQUE/sshrd64"
    cp sshrd64e.sh "./dist/$RDSQUE/sshrd64e"
    cp sshcommand.sh "./dist/$RDSQUE/sshcommand"
    cp main.sh "./dist/$RDSQUE/helper"
    cp -R ./icons ./dist/Ramdisque.app/Contents/Resources/icons
    rm ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns
    cp ./icons/icon-windowed.icns ./dist/Ramdisque.app/Contents/Resources/icon-windowed.icns

    mv ./dist/Ramdisque.app ./Ramdisque-Tkinter.app
    rm -rf ./Contents
  fi
  log "Compile success! You may now test your application."
elif [[ "$(uname -s)" == "Linux" ]]; then

  if [[ $venv == 1 ]]; then
    if [[ -z "$(ls | grep venv)" ]]; then
      error "No venv found. Please set up venv using setup.sh." && exit
    fi
    echo "Activating venv..."
    source venv/bin/activate
  fi
  if [[ -z "$(python3 -m pip list | grep PyQt6)" || -z "$(python3 -m pip list | grep pyinstaller)" ]]; then
    error "1 or more deps are missing. Install it via setup.sh." && exit
  fi
  log "Moving components..."
  mkdir -p ./Contents
  cp ./sshrd32.sh ./Contents/sshrd32.sh
  cp ./sshrd64.sh ./Contents/sshrd64.sh
  cp ./sshrd64e.sh ./Contents/sshrd64e.sh
  cp ./main.sh ./Contents/main.sh
  cp ./sshcommand.sh ./Contents/sshcommand.sh
  cp ./update.sh ./Contents/update.sh

  log "Creating application..."
  python3 -m PyInstaller --noconfirm --windowed --onefile --name "Ramdisque" \
  --target-arch "$(uname -m)" \
  --add-data "Contents:Contents" \
  --add-binary "Contents/sshrd64.sh:Contents" \
  --add-binary "Contents/main.sh:Contents" \
  ./Ramdisque-Qt6_Linux.py
  movebin=$(uname -m)
  if [[ $anscomp == 1 ]]; then
    log "Success!"
    mv ./dist/Ramdisque ./Ramdisque
  else
    log "Creating distribution package..."
    mkdir releaselinux
    mkdir releaselinux/.appconfig
    mkdir releaselinux/ramdisquedata
    mkdir releaselinux/ramdisquedata/Ramdisk
    mkdir -p "releaselinux/ramdisquedata/Ramdisk/bin/Linux/$(uname -m)"
    mv dist/Ramdisque releaselinux/Ramdisque
    log "Copying essential files..."
    cp -R icons releaselinux/ramdisquedata/icons
    cp ./sshrd32.sh releaselinux/ramdisquedata/Ramdisk/sshrd32.sh
    cp ./sshrd64.sh releaselinux/ramdisquedata/Ramdisk/sshrd64.sh
    cp ./sshrd64e.sh releaselinux/ramdisquedata/Ramdisk/sshrd64e.sh
    cp ./main.sh releaselinux/ramdisquedata/Ramdisk/main.sh
    cp ./sshcommand.sh releaselinux/ramdisquedata/Ramdisk/sshcommand.sh 
    cp ./MANUAL.md releaselinux/ramdisquedata/Ramdisk/MANUAL.md
    cp -R "bin/Linux/$movebin" "releaselinux/ramdisquedata/Ramdisk/bin/Linux"
    cp -R resources releaselinux/ramdisquedata/Ramdisk/resources
    rm releaselinux/ramdisquedata/Ramdisk/resources/sshtars/jelbrek.tar.xz releaselinux/ramdisquedata/Ramdisk/resources/sshtars/TrollStore.tar releaselinux/ramdisquedata/icons/bg.png releaselinux/ramdisquedata/icons/icon-windowed.icns
    log "Pack completed. Press Enter to compress it to a .tar.xz file"
    read -s
    tar -Jcvf Ramdisque-Linux.tar.xz releaselinux
  fi
else
  error "This OS does not support this tool!" && exit
fi

while true; do
  log "Completed! Remove cached files? (y/n)"
  read cleanit
  if [[ "$cleanit" == "y" ]]; then
    log "Cleaning up,,,"
    rm -rf dist build Ramdisque.spec Contents && log "Completed."
    break
  elif [[ "$cleanit" == "n" ]]; then
    log "Not cleaning up."
    break
  else
    error "Use lowercase 'y' or 'n' plz!"
    sleep 2
  fi
done