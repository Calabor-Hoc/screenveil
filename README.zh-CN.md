# DeskShade

这个分支构建成 **DeskShade**（`com.calaborhoc.deskshade`），可以和原来的 ScreenVeil 一起安装。菜单栏图标是一块带卷帘的屏幕，旁边写着 DeskShade。

# ScreenVeil

[English](README.md) | **简体中文**

**当你离开屏幕、转头或摘下耳机时，自动隐藏 Mac 屏幕内容。**

Privacy protection for macOS using AirPods motion or on-device camera analysis.

ScreenVeil 是一款 macOS 菜单栏隐私工具。它可以使用兼容 AirPods 的头部运动数据，也可以使用 Mac 摄像头在本机检测面部状态。当你不再正对屏幕、离开工位或出现其他人时，ScreenVeil 会模糊屏幕，减少工作内容被旁人看到的机会。

> ScreenVeil 只能降低意外暴露的概率，不能替代锁屏、FileVault 或组织的信息安全策略。

## 功能

- **AirPods 保护**：抬头或左右转头时模糊屏幕；低头查看键盘或笔记不会触发。
- **摘耳机保护**：AirPods 停止提供运动数据后立即隐藏屏幕。
- **摄像头保护**：连接外接显示器时，人在键盘前转头或抬头会模糊屏幕；没有足够近的脸也会模糊。低头不会触发。远处的脸会被忽略。
- **稳定恢复**：重新正对屏幕并保持稳定后，自动解除模糊。
- **四点定位**：重新定位 AirPods 时，依次查看屏幕四角并按空格记录。
- **演示模式**：临时暂停自动保护 5、15 或 30 分钟，适合向同事展示内容。
- **手动保护**：默认快捷键为 `Control–Option–P`，可立即隐藏屏幕。
- **超时切换应用**：持续模糊达到指定时间后，切换到预先选择的应用。
- **大张嘴**：两步校准之后，故意大张嘴会立刻切换到你选择的应用，或展示你选择的图片文件。不会截屏，也没有黑屏过渡。
- **多显示器支持**：在所有连接的显示器上显示隐私遮罩。
- **锁屏状态保持**：如果保护已经关闭，Mac 解锁后不会自行重新启动。

## 工作方式

### AirPods 模式

ScreenVeil 使用 Core Motion 提供的耳机姿态数据。首次使用或手动重新定位时，会显示四个校准点；每次重新戴入耳机后，会先等待头部稳定，再采集临时的正前方基准。头部保持静止且尚未确认转头时，yaw 基准会跟随 Core Motion 的缓慢漂移；一旦确认真实转头，基准立即冻结。pitch 修正仍限制在小范围内，短暂越过阈值也必须持续一段时间才会改变模糊状态。

支持头部运动数据的 AirPods 包括 AirPods Pro、AirPods Max、AirPods 3，以及带主动降噪的 AirPods 4。AirPods 模式需要 macOS 14 或更高版本，并需要“运动与健身”权限。

### 摄像头模式

ScreenVeil 使用 Apple Vision 在本机分析低分辨率画面中的人脸矩形、头部角度和外唇轮廓。只有连接了外接显示器才会运行。只有内置屏幕时，不会为此打开摄像头。

摄像头以 640×480 采集。人脸识别开启后，在摄像头允许时大约按 12 帧每秒采集，并在本机分析这些帧。

以下情况会模糊屏幕：

- 没有一张足够大的脸可以当作坐在键盘前的人（用脸在画面中的宽度判断；完成张嘴校准后，会以当时测到的脸宽作为近处基准）；
- 这张近处的脸向左右转头，或抬头，超过姿态阈值；
- 正对屏幕的基准尚未建立。

低头不会模糊屏幕。第二张脸不会单独触发。足够近的脸里最大的一张当作用户，更小、更远的脸会被忽略。这张近处的脸重新正对屏幕后，模糊会很快解除。

大张嘴可以立刻切换到你选择的应用，或在画面前景展示你选择的图片文件。这次切换不使用“模糊超时切换应用”的黑屏过渡。图片不会盖住菜单栏。按 Escape 一定会撤掉图片。设置里还可以允许点击图片撤掉；菜单命令 **撤掉假图片** 同样有效。默认是按 Escape 或点击图片。图片是你自己选的文件，ScreenVeil 不会截屏。

张嘴校准分两步。第一步在显示器前保持正常神态：看屏幕、抬头、低头，视线在屏幕范围内移动。第二步保持大张嘴。触发阈值落在这两组之间。如果两组分不开，会要求重新校准，并且不会保存阈值。本机只保存统计结果，不保存画面。

打开 ScreenVeil 菜单时会暂时解除模糊，方便关闭保护或进入演示模式。这不会撤掉已经展示的假图片。

### 无可用传感器

摄像头无法启动且没有 AirPods 运动数据时，ScreenVeil 会关闭自动保护并保持屏幕可见。此时仍可通过菜单或 `Control–Option–P` 手动隐藏屏幕。

## 隐私

- 摄像头帧只在本机内存中处理，不保存、不录制、不上传。
- AirPods 运动数据只在本机计算，不保存、不上传。
- 应用不包含遥测、用户分析或账户系统。
- 默认发布构建不启用自动更新网络请求；配置独立 Sparkle 签名密钥后可显式启用。

完整说明见 [PRIVACY.md](PRIVACY.md)。

## 系统要求

- macOS 13 Ventura 或更高版本；
- 摄像头模式需要“摄像头”权限；
- AirPods 模式需要 macOS 14 或更高版本及“运动与健身”权限；
- Apple Silicon Mac（`arm64`）。

## 安装

1. 从 [Releases](../../releases) 下载 `ScreenVeil-vX.Y.Z.dmg`。
2. 打开 DMG，将 `ScreenVeil.app` 拖入 Applications。
3. 启动 ScreenVeil，并按所选模式授予系统权限。

本地审核包使用 ad-hoc 签名，其他 Mac 可能要求在 Finder 中右键应用并选择“打开”。公开分发前建议使用 Apple Developer ID 签名并完成公证。

## 使用

ScreenVeil 启动后常驻菜单栏。菜单提供：

- 立即模糊或解除手动锁定；
- 开启或关闭 AirPods 保护；
- 重新定位 AirPods；
- 开启或关闭摄像头保护；
- 开始或结束演示模式；
- 打开设置；
- 退出应用。

菜单中的「支持 ScreenVeil」同时提供[爱发电](https://afdian.com/a/Leo_xiyuan)和 [Ko-fi（PayPal）](https://ko-fi.com/leo_xiyuan)。赞助完全自愿，不影响任何应用功能。

如果摄像头保护已经使屏幕模糊，默认快捷键 `Control–Option–P` 会停止摄像头并解除模糊。macOS 显示的绿色摄像头图标属于系统隐私指示器。

## 从源码构建

### 要求

- Xcode Command Line Tools；
- Swift 5.9 或更高版本。

```bash
git clone https://github.com/jzymessi/screenveil.git
cd screenveil

# 运行测试
swift test --disable-sandbox

# 本机调试构建
./build.sh --dev

# Apple Silicon Release 构建
./build.sh

# 生成本地审核用 ZIP、DMG 和 SHA-256 校验文件
./release.sh 1.0.0
```

应用构建在 `build/ScreenVeil.app`，发布文件生成在 `dist/1.0.0/`。`release.sh` 只创建本地文件，不会创建 Git 标签、推送代码或上传 GitHub Release。

### 自动更新

默认构建关闭 Sparkle 自动更新。将来配置 ScreenVeil 自己的 Sparkle EdDSA 公钥后，可以显式构建：

```bash
SPARKLE_PUBLIC_ED_KEY="你的公钥" ./build.sh --with-updater
```

## 项目结构

```text
Sources/
├── App/             # 应用入口
├── AppDelegate/     # 生命周期、隐私模式和校准流程
├── Core/            # 状态与隐私判断逻辑
├── Detectors/       # AirPods 与摄像头检测器
├── Settings/        # 设置和迁移
├── System/          # 系统事件监听
└── UI/              # 菜单栏、设置、校准和遮罩界面
```

## 已知限制

- 摄像头检测受光线、遮挡和摄像头位置影响，触发前仍可能存在短暂可见窗口。
- AirPods 是否可用取决于具体型号、macOS 版本和 Core Motion 是否持续提供数据。
- 默认模糊效果使用 macOS 私有 CoreGraphics API；兼容性模式使用公开的 `NSVisualEffectView`。
- 未经 Developer ID 签名和 Apple 公证的审核包不适合直接面向普通用户分发。

## License

[MIT License](LICENSE)
