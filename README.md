# 拾光相册整理

用于自己和少数朋友使用的原生 iPhone 相册整理 App，使用 SwiftUI、PhotoKit、AVKit 和 PhotosUI。当前版本 **0.2.5**，内部构建号 **25**；手机设置页只显示对外版本号。

## 功能

- 从未整理的照片、截图或视频中随机分组；组内不重复，新分组排除已整理及待删除项目。
- 首页每十秒自动轮换预览；未完成的原分组保持不变，可继续上次整理。
- 左右浏览，上滑加入待删除；回看不会撤销待删，最终删除需要用户和系统确认。
- 待删大图复核支持左右滑动、照片缩放，以及底部返回和保留操作。
- 普通视频、Live Photo 默认静音；打开实况声音会让画面和声音从头完整重播。
- 支持同日照片浏览、拍摄日期与位置、收藏和系统分享。
- iCloud 预览按有界窗口提前加载；默认允许 Wi-Fi 与移动网络，可在设置关闭。
- 本机保存浏览断点、待删列表和整理统计，支持系统照片的有限授权。

## 开发环境

- macOS、完整 Xcode 和 iOS SDK；当前已验证的工具链为 Xcode 27.2。
- 当前构建产物最低支持 iOS 17.0。
- 真机运行需要在 Xcode 中登录自己的 Apple 开发账号，并选择自己的签名团队。

打开 `Shiguang.xcodeproj`，选择 `Shiguang` scheme 和目标设备。模拟器构建：

```sh
sh build-ios.sh
```

核心逻辑测试：

```sh
sh test-core.sh
```

界面测试需要已安装的 iPhone 17 Pro 模拟器及足够的测试照片、至少两条视频和两组带音轨的 Live Photo。`Tests/Make*Fixture.swift` 提供媒体测试素材生成工具。界面测试会重置测试 App 的整理记录，部分用例会在系统确认后删除测试媒体；只在模拟器示例照片库运行。

```sh
xcodebuild -project Shiguang.xcodeproj -scheme Shiguang \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

## 代码结构

- `Shiguang/Core/`：整理记录、断点和滑动轨迹。
- `Shiguang/Services/`：照片库读取、授权及系统照片变更。
- `Shiguang/Views/`：首页、浏览、待删复核、媒体播放、设置与统计。
- `Shiguang/Assets.xcassets/`：App 图标及资源。
- `Tests/`：核心测试、界面测试和测试媒体生成工具。
- `docs/DEVELOPMENT.md`：同步范围、版本规则和开发说明。

## 验证与边界

0.2.5 / build 25 的核心功能已在 iPhone 17 Pro 使用验证。核心逻辑有 31 项检查；近期照片/视频滑动、断点、实况开声重播等有针对性模拟器验证，并非所有媒体、网络或设备组合均已覆盖。

本项目不是系统相册的完整替代品。整理记录只保存在当前 App 的本机数据中，不会通过 GitHub 或 iCloud 同步；卸载前需自行考虑记录保留。动图连续播放、精确释放空间统计等仍未实现。Live Photo 分享当前导出静态照片。

仓库保存源代码和构建所需的图标，不包含用户照片、整理记录、签名证书、描述文件、安装包、Xcode 缓存或本机开发过程截图。GitHub 同步代码不会自动更新手机 App。
