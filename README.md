<!-- SPDX-License-Identifier: BSD-2-Clause-Patent -->
# Unias NU

为小米平板 6S Pro 的 [UniXNU-sheng](https://github.com/UniXNU/UniXNU-sheng) 移植环境开发的社区配套工具，由 YF-97 独立维护。读数依赖 ShengBattery 和对应的内核接口。

小米平板 6S Pro（sheng）运行 macOS 时使用的菜单栏监控工具。基于 [ErhaiStatus](https://github.com/yzddmr6/ErhaiStatus)，由 [@yf-97](https://github.com/YF-97) 适配。

[English](README.en.md) · [发布说明](RELEASE.md) · [使用与构建](使用说明.md) · [0.1.0 历史实测](docs/PERFORMANCE.md)

## 0.2.3 应用占用与功率分配

选择「展开全部参数」，点击机型左侧的小米 mi 图标查看 CPU 和常驻内存排行。再次点击返回硬件详情。绿色和亮蓝色分别表示充入电池和整机估算（含转换损耗）。

点菜单栏直接进入统一面板。处理器卡按超大核、性能核、能效核显示各核负载、簇频率和温度。下方 GPU 与内存并排，刷新率与实际合成帧率（基于 `kern.unixnu_disp_diag` 的刷新间隔平均值，静止按需合成为 `0`，菜单栏 FPS 列默认关闭；诊断格式可能随内核变化）在硬件与系统中。电源卡合并输入、电池净功率、整机估算和最近一分钟均值及峰值，收起详情仍留在同一面板。

参考 [PhotonTray](https://github.com/Wlenk/PhotonTray) 的信息组织方式。界面和统计使用本项目的 AppKit 实现，不链接 PhotonCore 或 PhotonTrayUI。详见[采样说明](docs/OVERVIEW.md)。

## 一眼看懂菜单栏

![浅色菜单栏示例](docs/preview/light.png) ![深色菜单栏示例](docs/preview/dark.png)

上图由应用渲染器使用示例数据绘制。五列全开占 148 pt，隐藏 GPU 后为 118 pt。点按查看详细数据，右键进入「自定义」。

| 从左到右 | 读数 |
| --- | --- |
| CPU、GPU、内存 | 图标下方为占用率。灰色低于 40%，绿色为 40% 至 79%，红色从 80% 开始。数字可单独开启跟色。 |
| 网络 | 上排上传，下排下载。12K 表示 12 KB/s，1.6M 表示 1.6 MB/s。紫色表示系统代理已配置或检测到 TUN 路由。 |
| 电源 | 闪电填充高度表示电量，也可切换为百分比。绿色接电，蓝色用电池。下排显示输入功率或电池供电时的功耗估算。 |

展开可看三簇频率和温度、GPU 忙碌比例、内存压力、Wi-Fi 接口和代理地址、电池循环与健康度，以及屏幕、存储和运行时间。

<details>
<summary>查看自定义选项</summary>

<img src="docs/preview/settings.png" width="360" alt="菜单栏显示与刷新间隔设置">

</details>

## 安装

1. 从 [GitHub Releases](https://github.com/YF-97/UniasNU/releases) 下载  `UniasNU-v0.2.3-sheng-arm64.zip` 及 `SHA256SUMS.txt`。在下载目录执行 `shasum -a 256 -c SHA256SUMS.txt`。
2. 先退出并保留旧版，将本版解压到单独文件夹，打开 `UniasNU.app`。首次运行可能受到系统安全策略限制。本包为本地临时签名，未经 Apple 公证，可自行审阅源码后构建。
3. 从菜单栏打开。默认每 5 秒刷新，面板展开后每秒刷新。登录启动默认关闭。卸载时先右键退出，再移除应用。

本版面向小米平板 6S Pro 的 ARM64 macOS 移植环境，已在平板验证接电状态与界面布局。完整读数需要 ShengBattery 驱动和 `kern.unixnu_*` 接口。原生 Android 无法运行。macOS 14 是编译目标下限，未对其他设备或系统版本做兼容性承诺。

## 如何理解读数

- 拔电后，电量计有时仍保留上一次充电数据。等待新样本期间显示 `--`。缺少有效 SystemLoad 时，以电池电压乘放电电流估算整机耗电，更新速度取决于驱动。接电时显示输入，适配器标称值另列。
- 代理标记只反映系统设置。仅在网络详情展开时对已配置的 127.0.0.1 代理端口检查本机 TCP 可达性，不向外网发送测试请求。应用专属代理、TUN 和实际流量路径无法据此判断。
- 默认配置内置于应用。反馈问题时请遮挡局域网 IP、代理地址等信息。

## 开发

在装有 Command Line Tools、Python 3 的 macOS 上运行以下命令。应用用 Objective-C 和 C 编写。

```sh
bash build.sh
bash tests/run
open build/UniasNU.app
```

`bash release.sh` 在本地构建、测试并生成 ZIP 与校验文件，输出目录为 `build/release/`。版本取自 [VERSION](VERSION)。GitHub 工作流仅支持手动构建和测试。

## 来源与许可

原项目为 [@yzddmr6](https://github.com/yzddmr6) 与贡献者开发的 [ErhaiStatus](https://github.com/yzddmr6/ErhaiStatus/tree/b8a3c32764d9d31fba7af49bc3b1b5272b029298)。本分支沿用原项目图标、界面和采集框架。[@yf-97](https://github.com/YF-97) 负责 sheng 适配、菜单栏、代理显示和功耗处理。采用 [BSD-2-Clause-Patent](LICENSE) 许可。
