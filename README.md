# autoclicker

连点器：支持 macOS（CLI + GUI）和 Windows（便携 GUI，单个 exe）。默认间隔 `0.1s`、随机波动 `±0.02s`，倒计时 3 秒后跟随鼠标点击，支持暂停/继续、点击次数限制和鼠标移动停止。

只模拟鼠标点击，不修改任何软件或数据。

## Windows 便携版

从 [Releases](https://github.com/huangxiulun/autoclicker/releases/latest) 下载 `AutoClicker-Windows-x64.zip`（或直接下载 `AutoClicker.exe`），解压后直接运行 `AutoClicker.exe`。支持 Windows 10/11 x64，不需要安装 .NET、Python 或 VC++ 运行库。

窗口功能与 macOS 窗口版一致：开始、暂停/继续/取消、停止，调整间隔/波动/按压/持续/次数，显示点击次数、进度和已用时间；支持「窗口置顶」和「鼠标移动超过约 30 像素时停止」。鼠标落在本窗口上时会跳过点击。关闭窗口即退出程序。

快捷键全局生效：

- `F8`：暂停 / 继续；倒计时期间取消启动
- `ESC`：停止

参数和选项保存在 `%APPDATA%\AutoClickerGUI\settings.ini`。

注意：

- Windows 只允许同等或更低权限的进程向目标窗口发送输入。目标程序以管理员身份运行时，需要右键以管理员身份运行 `AutoClicker.exe`。
- 独占全屏游戏或带反作弊保护的程序可能忽略模拟点击，浏览器和普通桌面软件不受影响。
- exe 未做代码签名，首次运行 SmartScreen 可能提示未知发布者，选择「更多信息 → 仍要运行」即可。

从源码构建（需要 Visual Studio 2022 和 CMake）：

```powershell
cmake -S windows -B windows/build -A x64
cmake --build windows/build --config Release
# 产物：windows/build/Release/AutoClicker.exe
```

## macOS 环境要求

- macOS
- Xcode Command Line Tools（`xcode-select --install`），只有自己编译时才需要
- 运行终端需要有「辅助功能」权限

## macOS 签名与授权

GUI 的辅助功能授权跟 App 身份绑定。

如果使用 ad-hoc 签名，每次重新构建都会改变签名身份，macOS 可能要求重新授权。要避免每次重新授权，需要使用稳定的代码签名身份：

```bash
SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build-gui.sh
```

本地自用也可以使用固定名称的自签代码签名证书，但 Developer ID 最稳定。

CI 中可以通过 `MACOS_SIGNING_IDENTITY` 配合 P12 secret 使用稳定签名，见 `.github/workflows/ci.yml`。

如果重新签名或重新构建后仍提示无权限，需要删除系统设置里的旧 `AutoClickerGUI` 条目，重新授权当前 App，并完全退出重开一次。

## macOS 编译

```bash
chmod +x build.sh
./build.sh
```

会在当前目录生成可执行文件 `autoclicker`。

## macOS CLI 使用

```bash
./autoclicker            # 每 0.1 秒左右点一次，一直点到按 ESC 或 Ctrl+C
./autoclicker 0.1 60     # 每 0.1 秒左右点一次，持续 60 秒后自动停止
./autoclicker 0.3 60     # 每 0.3 秒左右点一次，持续 60 秒后自动停止
./autoclicker 0.5 300    # 每 0.5 秒点一次，持续 5 分钟
./autoclicker 0.1 60 --jitter 0.01 --hold 0.02 --hold-jitter 0.005
./autoclicker --clicks 1000   # 点击 1000 次后自动停止
./autoclicker --stop-on-move  # 鼠标移动超过约 30 像素时自动停止
./autoclicker --help     # 查看用法
```

## macOS GUI 窗口版

从 [Releases](https://github.com/huangxiulun/autoclicker/releases/latest) 下载 `AutoClickerGUI.zip`，解压后打开 `AutoClickerGUI.app`。首次打开如被系统拦截，在 Finder 中右键 App 选择「打开」。命令行版对应下载 `autoclicker-cli.zip`，解压后在终端运行 `./autoclicker`。

编译窗口版：

```bash
chmod +x build-gui.sh
./build-gui.sh
open AutoClickerGUI.app
```

窗口版提供开始、暂停/继续、停止按钮，并显示点击次数、运行状态、间隔范围和按压范围。
窗口版支持「窗口置顶」开关，开启后窗口会一直显示在其他窗口前面；选择会保存在本地。
权限区提供「请求权限」「去设置」和「刷新」，GUI 也会每秒自动检测权限变化，并在窗口重新获得焦点时刷新。
GUI 首次运行需要在「系统设置 → 隐私与安全性 → 辅助功能」里授权 `AutoClickerGUI`。

GUI 会跳过落在 AutoClickerGUI 窗口上的点击，避免连点器点中自己的按钮导致界面卡住。开始后请把鼠标移到真正目标位置。

GUI 的 `F8` / `ESC` 使用 Carbon 全局热键：窗口未聚焦时也生效，点击其他应用时也能暂停或停止。
如果系统或别的软件占用了 F8，界面会显示热键注册失败提示；此时请使用窗口按钮，或释放占用 F8 的软件。

注意：每次重新执行 `./build-gui.sh` 都会重新生成 App 签名，macOS 可能把它视为新的授权对象。授权后如果重新构建，需要在系统设置里删除旧的 `AutoClickerGUI` 条目，再重新授权当前 App，并完全退出重开一次。

GUI 使用 ad-hoc 签名即可自用，不需要 Apple Developer 证书，也不需要安装器。

CLI 与 GUI 现在共用 `AutoClickerCore.swift` 里的 `ClickerEngine`，参数、随机波动、点击次数、暂停/继续和鼠标移动停止行为保持一致。

运行后倒计时 3 秒，期间把鼠标移到目标位置（如直播点赞按钮）上。开始后程序会跟随当前鼠标位置点击，可以继续挪动鼠标。

快捷键：

- `F8`：暂停 / 继续，终端会打印状态
- `ESC`：停止，终端会打印点击次数
- `Ctrl+C`：强制停止

倒计时期间可以点 GUI 的「取消」按钮，或按 `F8` 取消启动。

参数：

- 第一个参数：点击间隔，单位秒，最小 `0.05`，默认 `0.1`
- 第二个参数：持续秒数，省略或 `0` 表示一直点到手动停止
- `--jitter`：点击间隔波动 ±秒数，默认 `0.02`
- `--hold`：鼠标按下基准秒数，默认 `0.02`
- `--hold-jitter`：按压时长波动 ±秒数，默认 `0.005`
- `--clicks`：点击次数上限，`0` 表示不限，默认 `0`
- `--stop-on-move`：鼠标移动超过约 30 像素时自动停止；GUI 中有同名开关

点击次数上限和持续时间可以同时设置，先到哪个条件就按哪个停止。

默认点击间隔和按压时长都有随机波动，不是机械固定频率。

## macOS 首次运行授权

如果提示没有辅助功能权限，请到：

**系统设置 → 隐私与安全性 → 辅助功能**

打开「终端」（或 iTerm）的开关，然后回到终端重新运行。

## 注意

高频机械点击可能被直播平台风控判定为异常，导致点赞不计入、限流或账号受限。建议间隔不要低于 `0.3` 秒，不要长时间连续刷；使用风险自行承担。
