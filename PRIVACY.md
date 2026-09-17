# ScreenVeil 隐私说明

**更新日期：2026 年 9 月 17 日**

ScreenVeil 是一款在 Mac 本机运行的屏幕隐私工具，不需要账户，也不包含遥测或用户行为分析。

## 摄像头

- 摄像头只用于实时检测人脸位置、数量和头部角度。
- 图像由 Apple Vision 在本机内存中处理。
- ScreenVeil 不保存、录制或上传照片与视频。
- 停止摄像头保护后，应用会停止摄像头采集。

## AirPods 运动数据

- 兼容 AirPods 的姿态数据通过 Apple Core Motion 读取。
- 数据只用于判断抬头、转头以及耳机是否仍在提供运动数据。
- 原始运动数据不会保存或上传。
- 用户主动完成的校准结果会保存在本机应用设置中。

## 本地设置

ScreenVeil 会在 macOS 的应用偏好设置中保存功能开关、快捷键、摄像头选择、校准结果和超时切换应用的配置。应用不保存姿势统计、摄像头画面或使用分析。

## 网络访问

默认发布构建关闭自动更新，因此核心保护功能不需要网络连接。将来若启用 Sparkle 自动更新，应用只会访问 ScreenVeil 自己的 GitHub 发布源来检查新版本；摄像头和运动数据不会随更新请求发送。

## 第三方代码

ScreenVeil 使用 Apple 系统框架和 MIT 许可的开源组件。可选自动更新功能使用 Sparkle；默认构建不启用该功能。

## 删除数据

删除 ScreenVeil 应用不会自动删除 macOS 保存的应用偏好设置。若要一并清除，可删除 Bundle ID `com.jzymessi.screenveil` 对应的用户偏好设置。

## 联系

项目公开后，可通过以下仓库提交隐私问题：

https://github.com/jzymessi/screenveil/issues
