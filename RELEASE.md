# Unias NU 0.2.0 · 小米平板 6S Pro 预览版

适用于搭载 UniXNU macOS 且有 ShengBattery 的小米平板 6S Pro。普通 Mac 沿用原面板。无需刷机或更改双系统引导。

## 这次更新了什么

- 八核按 3 + 4 + 1 分组，集中显示 CPU 负载、频率、温度、GPU 忙碌率、调频挡位、内存和网络。
- 功率曲线可切换最近 1 分钟和 5 分钟，显示均值和峰值。接电时显示输入功率，电池供电时显示整机功耗或估算值。切换数据来源后重新记录。
- 沿用原有采样定时器，保留详细参数和自定义设置。监控数据只在内存里保留，应用不改充电策略和驱动。

[查看深浅色预览](https://github.com/YF-97/UniasNU/blob/v0.2.0/docs/preview/overview.png) · [读数说明及复测建议](https://github.com/YF-97/UniasNU/blob/v0.2.0/docs/OVERVIEW.md) · [上一版 v0.1.0](https://github.com/YF-97/UniasNU/releases/tag/v0.1.0)

## 如何试用

1. 将 ZIP 和 SHA256SUMS.txt 放在同一目录，在该目录运行 `shasum -a 256 -c SHA256SUMS.txt` 核对。
2. 保留旧版并先退出，解压到单独文件夹打开 UniasNU.app。此版本为本地临时签名，未经 Apple 公证。
3. 左键看总览，点功率标题展开，点时间范围可在最近 1 分钟和 5 分钟之间切换。右下角进入详细参数，右上角四格图标回总览。右键可自定义。
4. 想回旧版，退出试用版并重新打开旧版即可。

预览图使用示例数据。本版已通过开发机编译和自动测试，尚待平板实测。0.1.0 的 CPU 和内存数字不能直接用于本版。

基于 yzddmr6 和贡献者的 [ErhaiStatus](https://github.com/yzddmr6/ErhaiStatus)，由 [YF-97](https://github.com/YF-97/UniasNU) 适配。沿用 BSD-2-Clause-Patent。信息展示参考 [PhotonTray](https://github.com/Wlenk/PhotonTray)。
