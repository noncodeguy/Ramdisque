# Ramdisque

SSH Ramdisk unified in a graphical user interface form, supports all BootROM-vulnerable devices.

If you encountered any problem(s), please file me an issue on GitHub, it will be solved.

## Features

This tool contains:

Basic Ramdisk creating/booting 

SSH session after booting ramdisk in a new terminal window (only compatible with macOS by now)

DFU erase, Ramdisk erase, TrollStore installation, device data/disk management, file dumping, legacy jailbreak, OTA/Reset disabling...

..and some extra sinister stuffs such as MobileGestalt Bypass (WIP), removing Setup.app and disabling thermal monitor. 

## Supported Platforms

Supported Platform: macOS x86_64. Apple silicon users please scroll down.

Supported Devices: iPhone 2G - A13 Processors. A12X/Z and A14+ will never be supported until another BootROM PoC releases.

Linux will be supported and distributed as an .AppImage file but NO ETAs. arm64 Linux will never be supported due to lack of demand, and Windows version is likely IMPOSSIBLE and it will have decent amount of limitations if it’s supported. 

#### Linux does not support usbliter8 ramdisks (by now). ####

On macOS, you have to copy the application to /Applications because I’m a lazy mfker and I hardcoded the directories lol

## Dependencies

For apple silicon users, please install Rosetta 2 to use it:

```softwareupdate --install-rosetta --agree-to-license```

Also Python 3 is needed for all platforms, download and install Python on macOS for Catalina and above: 

```curl -sLO --progress-bar https://www.python.org/ftp/python/3.15.2/python-3.15.2-macos11.pkg && sudo installer -allowUntrusted -verbose -pkg ./python-3.15.2-macos11.pkg -target /```

However I recommend Python 3.11 because it's my developing environment, and the choice is yours:

```curl -sLO --progress-bar https://www.python.org/ftp/python/3.15.2/python-3.11.7-macos11.pkg && sudo installer -allowUntrusted -verbose -pkg ./python-3.11.7-macos11.pkg -target /```

It would be lovely if you've got Homebrew installed already:

```brew install python@3.11```

## Updating

I will only release the major updates in Releases. If you want to install minor updates/patches, use this command:

```/bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/noncodeguy/Ramdisque/main/update.sh)```

This would replace some files (for macOS)/download latest AppImage (for Linux) after updating.

## Tutorial
More close-up tutorials are in MANUAL.md.  No explicit information will be written here.

p.s. MANUAL.md is also included in the app by clicking [how to use this], so you don’t need to download one from the repo.

## Structure

### Code
```
/
|__ main.sh (GUI wrapper command entry for ramdisk operations)
|__ sshrd32.sh (32bit ramdisk)
|__ sshrd64.sh (64bit ramdisk)
|__ sshrd64e.sh (A12/A13 ramdisk)
|__ sshcommand.sh (After-SSH command executor)
|__ Ramdisque-Qt5.py (PyQt5-based GUI frontend)
|__ Ramdisque-Tkinter.py (Tkinter-based GUI frontend - deprecated)
|__ compile.sh (Shell script to compile the python script)
|__ update.sh (Update script)
|__ /icons
|   |__ (Icons included in the GUI frontend)
|__ /bin (macOS binaries only right now)
|__ /resources
|   |__ /16.4 (Pre-made iBoot files)
|   |__ /patch_32 (Diff files to patch firmware components for 32bit ramdisk)
|   |__ /patch_64e (Python scripts to patch firmware components for usbliter8 ramdisk)
|   |__ /shsh (SHSH2 tickets to personalize IM4M signing tickets for checkm8 ramdisks)
|   |__ /sshtars (Tape archives required to be injected inside the ramdisk to provide basic CLI tools, or jailbreaking)
|   |__ sshtarlist.txt
|   |__ IM4M_0x8020 (IM4M ticket for A12)
|   |__ IM4M_0x8030 (IM4M ticket for A13)
|   |__ ivkey (IV/Key for firmware components)
|   |__ firmwares.json
|   |__ com.apple.MobileAssets.plist
|   |__ com.apple.purplebuddy.plist
|   |__ gestaltpatcher (MobileGestalt Bypass patcher binary for iOS 15.0 - 18.2)
|   |__ gestaltpatcher2 (MobileGestalt Bypass patcher binary for iOS 18.2 - 26.2b1)
```

### App
```
/Contents
|__ Info.plist
|__ /MacOS
|__ /Frameworks
|__ /_CodeSignature
|__ /Resources
|   |__ icons
|__ /Ramdisk
|   |__ main.sh
|   |__ sshrd32.sh
|   |__ sshrd64.sh
|   |__ sshrd64e.sh
|   |__ sshcommand.sh
|   |__ ... (the same as above)
```

## Compiling
Simply:

```git clone https://github.com/noncodeguy/Ramdisque && cd Ramdisque && ./compile.sh```

Make sure you’ve installed PyInstaller via pip to compile.

## For Developers

I've modified the scripts to make them offers a smoother experience on a graphical interface, so the scripts' behaviors changed (A LOT) after my modifications.

Major modifications: Multiple ramdisk caching, ramdisk creation in normal mode, bootchain renamed as [ECID]-[Model]-[Version], and extra arguments.

As for all ramdisk scripts:
```
sshrdXX                    (Create the ramdisk when device is in normal mode)
sshrdXX <version>          (Create the ramdisk when device is in recovery/DFU mode - no version can be detected, must be specified)
sshrdXX boot               (Boot existing ramdisk for target device)
sshrdXX <version> boot     (Boot a ramdisk with version specified - if you created multiple ramdisks, please specify it)
```

sshrd32 Arguments:
```
--kdfu                     (Boot ramdisk in kDFU mode - default is on for A5(X), skips iBSS sending)
--c8a5                     (Enables checkm8-a5, skips kDFU branch for A5(X) ramdisks)
--force                    (Force remake ramdisk if the current suitable one exists)
--boot                     (Immediately jumps to boot ramdisk process after creating)
--proxy                    (Enable gh-proxy.org GitHub mirror for Chinese users, 更适合中国宝宝体质)
--iboot                    (Only processes iBSS/iBEC, then send them after DFU pwning - serves for DFU erases)
```

sshrd64 Arguments:

```
--force                    (Rebuild even if cached bootchain exists)
--boot                     (Immediately jumps to boot ramdisk process after creating)
--proxy                    (Enable gh-proxy.org GitHub mirror for Chinese users, 更适合中国宝宝体质)
--iboot                    (Only processes iBSS/iBEC, then send them after DFU pwning - serves for DFU erases)
```

sshrd64e Arguments:
```
--url URL                  (Specify direct IPSW URL)
--im4m PATH                (Override IM4M ticket - default is in resources/IM4M_0x80X0)
--kernel stock|patched     (Use stock/patched kernel)
--kpf-set                  (Set KPF to auto or iOS 17 - 27)
--with-fw / --no-fw        (Specify a firmware component, kpf/kernelcache/...)    
--use-ibss                 (Use iBSS as iBoot component - if the target firmware contains one) 
--dry-run                  (Simulate successful log output)
--sep / --no-sep           (Use/Not use rsepFirmware)
--boot                     (Auto boot after successful build)
--force                    (Rebuild even if cached bootchain exists)
--iboot-only               (Fetch iBoot components (iBSS, iBEC) and send them only, serves for DFU erase) 
--proxy                    (Enable gh-proxy.org GitHub mirror for Chinese users, 更适合中国宝宝体质)
```

## Special Thanks to…
libimobiledevice — libimobiledevice, libirecovery, iproxy

DeepSeek — dedicated the most script patches and basically 100% frontend code

LukeZGD — basic 32bit ramdisk logic, jailbreak tars, some precomiled binaries

iPh0ne4s/verygenericname — enhanced version of SSHRD_Script

Pa7r0n (Official_I_C_H) — usbliter8 ramdisk (Please support him on Telegram: t.me/Official_I_C_H)

Leeksov — python arm64e patchers

xerub, tihmstar, AldazActivation …. — binaries

matthewgromov199 & enzo_lzrt - the app icon from macosicons.com

hanakim3945 - MobileGestalt bypassing

…and a bunch of people that maybe I didn’t mention. sry

