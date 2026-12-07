# Ramdisque Full Guide

### Basic Usage:

1 Create a ramdisk via [Create New Ramdisk] button first. 
  Once you’ve created a ramdisk for your device, there's no need to create another!
  BUT, ramdisks are not universal. e.g. You canNOT boot an iPhone 7 ramdisk on another iPhone 7.
  
2 After creating, click [Boot Ramdisk], wait for it to boot the ramdisk

3 Noob Method   -> Click [Ramdisk Utility Menu ->] to select operations
  Pro Method       -> Click [SSH Into Device] to connect to SSH, and operate in the terminal window.
  Hacker Method -> iproxy 2222 22 + ssh root@localhost -p 2222

### Bootloop Warning & DISCLAIMER

SSH ramdisks are powerful tools but doing these are rather dangerous acts, because one wrong step may BOOTLOOP your device!
[DFU Erase (pwnDFU)] might fix the issue WITHOUT keeping your data, if it can't, that requires a restore. And you have to say goodbye to your precious legacy version and embrace the latest buggy version.
Other devs and I (noncodeguy) (or DeepSeek if you want bc he wrote most of the patches) will NOT be responsible for kernel panics, bootlooping, burning batteries, angry moms and burnt turkey in the kitchen.
Chances to bootloops are low, but BACKUP YOUR DATA if can. It doesn't come with no reason why everyone recommend before doing these geeky stuff. I'M SERIOUS.
Acts that might/will trigger bootloops are:

1 Booting a 16.3.1- ramdisk on 16.4+ devices

2 Mounting data partition on iOS 11 and earlier (/private/var, /dev/disk0s1s2 on /mnt2), and POTENTIALLY bootlooping on iOS 9.0.x if you read the Legacy-iOS-Kit Wiki

3 Using [Erase Setup.app] on unsupported system versions

4 Messing around the filesystem after partitions are mounted, after connecting to SSH

5 ...and many more. But the 4 listed above are the most happened occasions.

### After Booting Usage:

( The phrase 'After Booting' means after the ramdisk components is sent and ready, i.e. Code waterfall stops after appearing)

{ Selections with * has a chance to BOOTLOOP your device! Continue with caution }

[Reboot Device]           
Who wants to reboot it manually when it could be done with a simple click?

[Dump SHSH Blobs]         
Dump SHSH Blobs for untethered downgrading (If TSSSaver server does not have one of those)

[Dump All Disk Data] *    
Packs your whole device's disk data (disk0s1s1 & disk0s1s2 to be precise) into a single .gz file. Same as the System/User Data partition. (Which also had a chance of bootlooping!)

[Restore All Disk Data] * 
Restore that .gz file to target device. Could only be used on the same device you extracted earlier. Same as the System/User Data partition.

[Backup Activation]       
Extract activation files from your device, if you're downgrading to a legacy version that's too old that it cannot be activated, this is your choice.

[Restore Activation]      
Simply restore the activation file extracted earlier. Activation files are NOT universal! One set of activation files can only be used on the same device you extracted earlier.

[Bruteforce Passcode]     
Brute force unlimited attempts on retrying passcode without being locked. It CANNOT erase the passcode!!! 

[Install TrollStore via Helper]
Installs the TrollStore itself onto your device. This one is recommended.

[Install TrollStore via Installer]      
Install TrollStore Helper by replacing a System app, supports every device on 14.0 - 16.7 RC and 17.0 It installs TrollStore using the helper, NOT the TrollStore itself!

[Erase Device]            
Just do the stuff as the button say, erase device while keeping the firmware version. Supports iOS 9+, and THINK TWICE BEFORE DOING IT.
 
[Jailbreak (Legacy)]      
Jailbreak using the Legacy-iOS-Kit ramdisk method. 

[Erase Setup.app] *       
After mounting the partitions, remove Setup.app on /mnt1/Applications/Setup.app. DO NOT USE IT ON VERSIONS BESIDES 6.0 - 12.4.4, 13.0 - 13.2.3 , OR IT WILL CAUSE BOOTLOOP! 

### Troubleshooting:

0 How to enter kDFU mode on A5 devices, and why can't I enter pwnDFU mode?
    Jailbreak it with any method, Open Cydia/Zebra, add source URL 'repo.tihmstar.net'
    Search and Install 'kDFUApp', if your screen didn't turn black, look for 'kDFUApp' on your home screen
    Open it, press these buttons in order:
    Find Bundle -> Download iBSS -> Find iBSS -> Pwn iBSS -> Enter kDFU
    Wait for it to show 'Entering kDFU mode, bye bye system'
    And until you see a black screen, wait for a couple of secs you may enter kDFU mode!
    Press Enter after entering kDFU mode, and KEEP YOUR TERMINAL WINDOW THERE!

    You do can enter pwnDFU on A5(X) though it's hard as fuck. You need an Arduino board with USB host shield, compiled checkm8-a5 binary, solder iron...boy if you want that, I won't stop you.
    (CAUTION: Press power button for a few times just to make sure your device is not just fallen asleep)

1 Encountered kex_change_identification failed when connecting to SSH
  It means that the device was not recognized correctly, maybe the ramdisk components weren't sent properly. Try reconnecting the device, and make sure the components (iBSS, iBEC, DeviceTree, Ramdisk, Kernelcache) are properly sent, If you saw even one component was mistakenly aborted while sending, make sure to connect your device properly when re-sending the components. If it didn't happen, try remaking the ramdisk one more time.

2 Device connected and trusted properly, but still can't be detected
  On macOS, try running this command in Terminal.app:
  /Applications/Ramdisque.app/Contents/Ramdisk/bin/ideviceinfo -k ProductType
  If it's showing something like dyld errors, try installing libusbmuxd & libusb via Homebrew (A package manager dedicated for macOS). 
  If not, it's potentially a bug. Please file me an issue on my GitHub repo. It will be solved.

3 Where is my ramdisk datas/caches? I wanna clean'em
  In /Applications/Ramdisque.app/Contents/Ramdisk (yes im too lazy to write a 'Application Support' path in my app lol)

4 Encountered this below while connecting to SSH:
 @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
 @    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
 @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
 Try this command:
 ```rm -f ~/.ssh/known_hosts```
or explicitly:
```rm -f /Users/$(whoami)/.ssh/known_hosts```


