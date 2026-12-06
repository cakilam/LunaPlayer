# Luna Player

一个面向 Windows 的轻量 Flutter 视频播放器。界面使用深色工作台布局，播放内核基于
`media_kit` / libmpv，可直接播放本地视频和 HTTP/HTTPS 的 `m3u8` / `m4s` 媒体。

## 功能

- 本地视频：MP4、MKV、WEBM、MOV、AVI、M4V、TS、FLV、WMV、M3U8、M4S
- 网络播放：HTTP / HTTPS，包含 HLS 直播与点播、M4S 直链，以及 Bilibili 视频页自动解析
- 分离音视频：支持为 M4S 视频轨追加独立音频轨，Bilibili 页面会自动配对视频轨与音频轨
- 自研播放控制：播放/暂停、进度、音量、倍速、±10 秒、全屏
- 单击视频画面播放/暂停，双击进入或退出全屏
- MEMC 平滑插帧：使用 libmpv 内建插值与显示同步，适用于本地和网络视频
- 实验性运动补偿插帧：FFmpeg 预处理临时 MP4，优先 AMD AMF 编码，非 AI，耗时较长
- 实时轻超分：可选 Anime4K GPU 着色器，低延迟，适合日常视频和动画，默认关闭
- 预处理高质量超分：Real-ESRGAN NCNN Vulkan 2x 临时预处理，适合老片和低码率视频
- AI 实时字幕：本地 Whisper 增量识别播放中的语音，并在画面上实时显示
- 实时 FPS：右键画面菜单切换帧率浮层，每 0.5 秒刷新
- 网络下载：直链流式下载，HLS 自动选流并合并为 MP4
- 网络播放统计浮窗：显示实时网速、缓存大小、缓存时长、缓冲状态与帧率
- 进度条悬停缩略图预览，快速定位画面
- 右键加载 SRT / ASS / SSA / VTT 外挂字幕
- 文件关联设置：将 Luna Player 加入常用视频后缀的“打开方式”
- 浅色 / 深色双皮肤，默认浅色，可同步切换 Windows 标题栏
- 最近打开记录、原生文件选择器、自适应标题栏、拖拽式进度条
- 左侧轻量工作区与右侧播放/增强面板，可随窗口宽度自适应
- 支持命令行直接传入视频路径或网络地址

## 快捷键

| 按键 | 功能 |
| --- | --- |
| `Space` | 播放 / 暂停 |
| `Left` / `Right` | 后退 / 前进 10 秒 |
| `Up` / `Down` | 调整音量 |
| `M` | 静音切换 |
| `F` / `F11` | 进入或退出全屏 |
| `Esc` | 退出全屏 |

## 开发与构建

环境要求：

- Flutter `3.50.1` 或兼容版本
- Visual Studio 2022 Build Tools，包含 Desktop development with C++
- Windows 10/11 x64

普通 Windows 构建：

```powershell
flutter pub get
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\fetch_download_tools.ps1
flutter analyze
flutter test
flutter build windows --release
```

生成单文件便携版：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\build_portable.ps1
```

输出文件为 `dist\LunaPlayer-Single.exe`。

生成安装包版：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\build_installer.ps1 `
  -FlutterSdk "C:\path\to\flutter"
```

输出文件为 `dist\LunaPlayer-Setup.exe`。安装包使用 Inno Setup 构建，首次构建会自动下载并校验编译器。

生成解压即用的文件夹便携版：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\build_folder_portable.ps1
```

输出文件为 `dist\LunaPlayer-Portable.zip`。它是应用内更新和排查问题使用的完整目录包，
不是面向普通用户的首选下载；解压后直接运行 `LunaPlayer\luna_player.exe`。

如果 Flutter SDK 不在 `PATH` 或 `FLUTTER_ROOT` 中：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\build_portable.ps1 `
  -FlutterSdk "C:\path\to\flutter"
```
