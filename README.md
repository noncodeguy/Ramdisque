# Ramdisque

-------
A GUI-based ramdisk tool that supports all BootROM-vulnerable devices.

Supported Devices: iPhone 2G - A13 Processors. A12X/Z and A14+ will never be supported until another BootROM PoC releases.

Supported Platform: macOS x86_64. Apple silicon users please install Rosetta 2 to use it:

```softwareupdate --install-rosetta --agree-to-license```

Also Python 3 is needed for all platforms, download and install Python on macOS for Catalina and above: 

```curl -sLO --progress-bar https://www.python.org/ftp/python/3.15.2/python-3.15.2-macos11.pkg && sudo installer -allowUntrusted -verbose -pkg ./python-3.15.2-macos11.pkg -target /```

However I recommend Python 3.11 because it's my developing environment, and the choice is yours:

Update your application with this command:

```/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/noncodeguy/Ramdisque/main/update.sh)"```

This will replace the Ramdisque executable along with some scripts.

Linux & Windows will be supported but NO ETAs. arm64 Linux will never be supported due to lack of demand, and Windows version is likely IMPOSSIBLE and it will have decent amount of limitations if it’s supported.

On macOS, you have to copy the application to /Applications because I’m a lazy mfker and I hardcoded the directories lol

## Tutorial
More close-up tutorials are in MANUAL.md.  No explicit information will be written here.

p.s. MANUAL.md is also included in the app by clicking [how to use this], so you don’t need to download one from the repo.

## Structure

### Code

/

|__ main.sh (GUI wrapper command entry for ramdisk operations)

|__ sshrd32.sh (32bit ramdisk)

|__ sshrd64.sh (64bit ramdisk & After-SSH command executor)

|__ sshrd64e.sh (A12/A13 ramdisk)

|__ Ramdisque-Qt5.py (PyQt5-based GUI frontend)

|__ Ramdisque-Tkinter.py (Tkinter-based GUI frontend - deprecated)

|__ compile.sh (Shell script to compile the python script)

|__ update.sh (Update script)

|__ /icons

|    |__ (Icons included in the GUI frontend)

|__ /bin (Only binaries in macOS Application)

|    |__ /Darwin (macOS x86_64 binaries)

|    |__ /Linux (Linux x86_64 binaries)

|__ /resources

|    |__ /16.4 (Pre-made iBoot files)

|    |__ /patch_32 (Diff files to patch firmware components for 32bit ramdisk)

|    |__ /patch_64e (Python scripts to patch firmware components for usbliter8 ramdisk)

|    |__ /shsh (SHSH2 tickets to personalize IM4M signing tickets for checkm8 ramdisks)

|    |__ /sshtars (Tape archives required to be injected inside the ramdisk to provide basic CLI tools, or jailbreaking)

|    |__ sshtarlist.txt

|    |__ IM4M_0x8020 (IM4M ticket for A12)

|    |__ IM4M_0x8030 (IM4M ticket for A13)

|    |__ ivkey (IV/Key for firmware components)

|    |__ firmwares.json

|    |__ com.apple.MobileAssets.plist

|    |__ com.apple.purplebuddy.plist

### App

(One thing worth to mention is that shell scripts are existed as files with no suffix [.sh] inside the .app Application.)

/Contents

|__ Info.plist

|__ /MacOS

|__ /Frameworks

|__ /_CodeSignature

|__ /Resources

|    |__ icons

|__ /Ramdisk

|    |__ main

|    |__ sshrd32

|    |__ sshrd64

|    |__ sshrd64e

|    |__ update

|    |__ ... (the same as above)

## Compiling
Simply:

```git clone https://github.com/noncodeguy/Ramdisque && cd Ramdisque && ./compile.sh```

Make sure you’ve installed PyInstaller via pip to compile.

## Special Thanks to…
libimobiledevice — libimobiledevice, libirecovery, iproxy

DeepSeek — dedicated the most script patches and basically 100% frontend code

LukeZGD — basic 32bit ramdisk logic, jailbreak tars, some precomiled binaries

iPh0ne4s/verygenericname — enhanced version of SSHRD_Script

Pa7r0n (Official_I_C_H) — usbliter8 ramdisk (Please support him on Telegram: t.me/Official_I_C_H)

Leeksov — python arm64e patchers

xerub, tihmstar, AldazActivation …. — binaries

matthewgromov199 & enzo_lzrt - the app icon from macosicons.com

…and a bunch of people that maybe I didn’t mention. sry

