# RawCam

<img src="Resources/AppIcon.png" alt="RawCam logo" width="120">

RawCam is an iPhone camera app for shooting true Bayer RAW photos as DNG files.

- Tap to focus and set ISO, shutter speed, and white balance manually.
- Switch between available lenses or frame a tighter shot with the 2× software crop.
- Compose shots with a framing grid and horizon level.
- Review and share your latest DNG from the camera screen.

Available lenses and Bayer RAW resolutions depend on your iPhone.

## Install on iPhone from source

You need an iPhone with iOS 17 or later and a Bayer RAW-capable camera, a USB data cable, and an Apple Account. These steps build RawCam and sign it for your iPhone.

Set up [macOS](#macos) or [Windows with WSL](#windows), then [build and run](#build-and-run) RawCam.

### macOS

1. Install Xcode with iOS platform support, open it once and complete its setup prompts. Install xtool with Homebrew, or use the manual app installation in the [xtool macOS guide](https://github.com/xtool-org/xtool/blob/1.24.0/Documentation/xtool.docc/Installation-macOS.md).

   ```sh
   brew install xtool-org/tap/xtool
   ```

2. Run `xtool setup` and follow the sign-in prompts.

### Windows

Use Windows 11 with Ubuntu on Windows Subsystem for Linux (WSL 2). Run the PowerShell blocks in Windows and the other commands in the Ubuntu terminal.

1. Open **PowerShell as administrator** and install Ubuntu. Restart if prompted, then open Ubuntu and finish creating your Linux account. See [Microsoft's WSL guide](https://learn.microsoft.com/en-us/windows/wsl/install).

   ```powershell
   wsl --install -d Ubuntu
   ```

2. In Ubuntu, install the USB tools, Git and curl.

   ```sh
   sudo apt update
   sudo apt install curl git usbmuxd libimobiledevice-utils
   ```

   Install Swiftly using the [official Swift Linux instructions](https://www.swift.org/install/linux/). Then install and select the stable Swift 6.4.2 toolchain for xtool 1.24.

   ```sh
   swiftly install 6.4.2 --use
   swift --version
   ```

3. In a browser, sign in to Apple and download the Xcode 27.2 `.xip` from [Apple's downloads](https://developer.apple.com/download/all/?q=Xcode). Note its path as seen from Ubuntu, for example `/mnt/c/Users/YourName/Downloads/Xcode_27.2.xip`.

4. In Ubuntu, install the xtool 1.24.0 AppImage with the following commands.

   ```sh
   curl -fL "https://github.com/xtool-org/xtool/releases/download/1.24.0/xtool-$(uname -m).AppImage" -o xtool
   chmod +x xtool
   sudo mv xtool /usr/local/bin/
   ```

   If FUSE is unavailable, run `export APPIMAGE_EXTRACT_AND_RUN=1` in the Ubuntu terminal before using xtool. Repeat this in new terminals. Run `xtool setup`, sign in, and supply the `.xip` path when prompted. xtool extracts and installs the iOS SDK. See the [xtool Linux and Windows guide](https://github.com/xtool-org/xtool/blob/1.24.0/Documentation/xtool.docc/Installation-Linux.md).

5. Install usbipd-win in Windows following [Microsoft's USB guide](https://learn.microsoft.com/en-us/windows/wsl/connect-usb). Connect and unlock the iPhone, keep Ubuntu open, and in **PowerShell as administrator** list devices and bind the phone using its actual bus ID in place of `4-4`.

   ```powershell
   usbipd list
   usbipd bind --busid 4-4
   usbipd attach --wsl --busid 4-4
   ```

   Accept the iPhone's Trust prompt. In Ubuntu, `idevice_id -l` can optionally confirm that the device is visible. Reattach it after reconnecting if needed.

### Build and run

Connect and unlock the iPhone and tap **Trust** if prompted. Run the commands below in macOS Terminal or Ubuntu.

```sh
git clone https://github.com/lakshinkhurana/rawcam.git
cd rawcam
xtool dev run --usb
```

1. If asked to enable Developer Mode, go to **Settings → Privacy & Security → Developer Mode** on your iPhone. Turn it on, restart, and confirm when you unlock the phone. Then run `xtool dev run --usb` again. [Apple’s Developer Mode guide](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
2. Open **RawCam** from the Home Screen or App Library. If you see **Untrusted Developer**, go to **Settings → General → VPN & Device Management** and trust the account you used to sign the app. [xtool’s first-app guide](https://github.com/xtool-org/xtool/blob/1.24.0/Documentation/xtool.docc/First-app.tutorial)

If you use a free Apple Account, the installation expires after seven days. Run `xtool dev run --usb` again to renew it. [Apple’s account guide](https://developer.apple.com/help/account/basics/about-your-developer-account/)

## Report a problem

Include your iPhone model, iOS version, and the steps to reproduce the problem. For camera issues, include the lens and resolution you selected. Review diagnostics and remove personal information before sharing anything in a public issue. [RawCam issues](https://github.com/lakshinkhurana/rawcam/issues)
