<!-- SPDX-License-Identifier: BSD-2-Clause-Patent -->
# Unias NU

Community companion for [UniXNU-sheng](https://github.com/UniXNU/UniXNU-sheng) on Xiaomi Pad 6S Pro. Independently maintained. Requires ShengBattery and the corresponding kernel metrics.

A compact menu bar monitor for the Xiaomi Pad 6S Pro (sheng) running the ARM64 macOS port. Adapted by [@yf-97](https://github.com/YF-97) from [ErhaiStatus](https://github.com/yzddmr6/ErhaiStatus) by yzddmr6 and contributors.

[中文](README.md) · [License](LICENSE)

![Light appearance](docs/preview/light.png) ![Dark appearance](docs/preview/dark.png)

These examples use synthetic data. From left to right, the five columns show CPU, GPU, memory, network rates and power. Upload is above download. Purple indicates a configured proxy or detected TUN route. The panel can check a configured IPv4 loopback listener locally. This does not prove that traffic goes through the proxy.

The lightning bolt fills with battery level. Green means external power and blue means battery power. Watts show input when plugged in. On battery, the monitor uses SystemLoad if available, otherwise it estimates draw from battery voltage and discharge current. A fresh gauge reading may take around a minute after unplugging.

## 0.2.3

Expand the details and click the Mi icon to toggle CPU and resident memory rankings.

One panel combines per-core utilization, cluster clocks and temperatures, GPU, memory and power, alongside display refresh rate and actual compositor frame rate (averaged over the refresh interval from `kern.unixnu_disp_diag`; reads `0` when static due to on-demand compositing, optional menu bar FPS column off by default, and diagnostic format may change with kernel updates). When plugged in, estimated system draw includes conversion losses. Inspired by the information layout of [PhotonTray](https://github.com/Wlenk/PhotonTray), independently implemented with the existing native collectors and AppKit. Previous performance numbers apply to 0.1.0 only.

## Install

Download the sheng arm64 ZIP and SHA256SUMS.txt from [GitHub Releases](https://github.com/YF-97/UniasNU/releases). This preview has passed automated tests on the development Mac. The plugged-in panel was tested on sheng. Verify with `shasum -a 256 -c SHA256SUMS.txt`, quit the previous version, then unzip into a separate folder and open UniasNU.app. The build is ad-hoc signed and has no Apple notarization. You can build locally from source. The app requires the device port's ShengBattery and kern.unixnu_* diagnostics for hardware-specific readings. Android is unsupported.

Click for details or right-click to customize. The default refresh interval is five seconds with the panel closed and one second with it open. The GPU column is optional. Value tinting is off by default.

## Build on macOS

Install Command Line Tools and Python 3, then run `bash build.sh` and `bash tests/run`. Run `bash release.sh` to generate the ARM64 ZIP and checksums locally. The workflow in this repository only runs on manual dispatch.

Distributed under [BSD-2-Clause-Patent](LICENSE). The original copyright and licensing terms are included in the app bundle.
