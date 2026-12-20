# Ramdisque Full Guide

### Basic Usage:

1 Create a ramdisk via [Create New Ramdisk] button first. 
  Once you’ve created a ramdisk for your device, there's no need to create another!
  BUT, ramdisks are not universal. e.g. You canNOT boot an iPhone 7 ramdisk on another iPhone 7.
  
2 After creating, click [Boot Ramdisk], wait for it to boot the ramdisk

3 Noob Method   -> Click [Ramdisk Utility Menu ->] to select operations
  Pro Method    -> Click [SSH Into Device] to connect to SSH, and operate in the terminal window.
  Hacker Method -> iproxy 2222 22 + ssh root@localhost -p 2222

### Bootloop Warning & DISCLAIMER

SSH ramdisks are powerful tools but doing these are rather dangerous acts, because one wrong step may BOOTLOOP your device!
[Bootloop Rescue] might fix the issue WITHOUT keeping your data, if it can't, that requires a restore. And you have to say goodbye to your precious legacy version and update to the latest buggy version.
Other devs and I (noncodeguy) (or DeepSeek if you want bc he wrote most of the patches) will NOT be responsible for kernel panics, bootlooping, burning batteries, angry moms and burnt turkey in the kitchen.
Chances to bootloops are low, but BACKUP YOUR DATA if can. It doesn't come with no reason why everyone recommend before doing these geeky stuff. I'M SERIOUS.
Acts that might/will trigger bootloops are:

1 Booting a 16.3.1- ramdisk on 16.4+ devices

2 Mounting data partition on iOS 11 and earlier (/private/var, /dev/disk0s1s2 on /mnt2), and POTENTIALLY bootlooping on iOS 9.0.x if you read the Legacy-iOS-Kit Wiki

3 Using [Erase Setup.app] on unsupported system versions

4 Messing around the filesystem after partitions are mounted, after connecting to SSH 

6 ...and many more. But the 5 listed above are the most happened occasions.

## About [Erase Setup.app {EXPERIMENTAL}]

This tool was created because LIBRE-HACTIVATOR (a repo) uses this as iCloud bypass, HOWEVER, many research docs, even facts proves that removing setup.app will cause bootloop on versions on 12.4.5+, 13.2.3+, 14+ ~ 14.8.1, so the fact is that it does NOT erase setup,app, it renames it to "setup.app.bak".
Still, a fair chance of bootloop will occur, PLEASE BACK UP YOUR DATA, I'M SERIOUS. Once it occurs, please use [Bootloop Rescue] to save your device, then restore your backed up data onto it.

#### It will be a huge pleasure of me if you offer the test results. Please file me an issue about your experience, logs and final result. THANKS! ####

### Troubleshooting:

#### On macOS, try running this in terminal to see full logs:
```/Applications/Ramdisque.app/Contents/MacOS/Ramdisque```

0 How to enter kDFU mode on A5 devices, and why can't I enter pwnDFU mode?
    Jailbreak it with any method, Open Cydia/Zebra, add source URL 'repo.tihmstar.net'
    Search and Install 'kDFUApp', if your screen didn't turn black, look for 'kDFUApp' on your home screen
    Open it, press these buttons in order:
    Find Bundle -> Download iBSS -> Find iBSS -> Pwn iBSS -> Enter kDFU
    Wait for it to show 'Entering kDFU mode, bye bye system'
    And until you see a black screen, wait for a couple of secs you may enter kDFU mode!
    Press Enter after entering kDFU mode, and KEEP YOUR TERMINAL WINDOW THERE!

    You do can enter pwnDFU on A5(X) though it's hard as fuck. You need an Arduino board with USB host shield, solder iron...boy if you want that, I won't stop you.
    (CAUTION: Press power button for a few times just to make sure your device is not just fallen asleep)

1 Encountered kex_change_identification failed when connecting to SSH
  It means that the device was not recognized correctly, maybe the ramdisk components weren't sent properly. Try reconnecting the device, and make sure the components (iBSS, iBEC, DeviceTree, Ramdisk, Kernelcache) are properly sent, If you saw even one component was mistakenly aborted while sending, make sure to connect your device properly when re-sending the components. If it didn't happen, try remaking the ramdisk one more time.

2 Device connected and trusted properly, but still can't be detected
  On macOS, try running this command in Terminal.app:
  /Applications/Ramdisque.app/Contents/Ramdisk/bin/ideviceinfo -k ProductType
  If it's showing something like dyld errors, try installing libusbmuxd & libusb via Homebrew (A package manager dedicated for macOS). 
  If not, it's potentially a bug. Please file me an issue on my GitHub repo. It will be solved.

3 Where are my ramdisk datas/caches? I wanna clean'em
  In /Applications/Ramdisque.app/Contents/Ramdisk (yes im too lazy to write a 'Application Support' path in my app lol)

4 Encountered this below while connecting to SSH:
 @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
 @    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
 @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
 Click [Fix SSH Connection], or try this command:
 ```rm -f ~/.ssh/known_hosts```
or explicitly:
```rm -f /Users/$(whoami)/.ssh/known_hosts```

5 "No such file or directory"
  Uhhhh, you're not moving that app to /Applications, or tampered ramdisquedata folder right? Or maybe it's my fault.
