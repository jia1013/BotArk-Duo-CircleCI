# BotArk Duo ｜个人自签构建

基于 https://github.com/qybaihe/botark/tree/5ec242295647dd5c4a758a223992a8b589ae8ae3/ios 的原生 iOS 客户端，保留 MIT 许可。不是 Electron 桌面版的完整移植。部分功能需桌面端配对，第三方网页登录受服务商限制。只扫描自己电脑生成的配对码，使用可信网络，远程服务优先 HTTPS。

## 构建
1. 解压，在包含本 README 的目录初始化 Git，推送到自己的空仓库。确保根目录有 `.circleci/config.yml`（隐藏文件，网页拖放可能遗漏），不是套在 Duo 子目录里。
2. CircleCI 连接仓库，选择使用已有配置。需有 macOS m4pro.medium 额度。默认 Xcode 27.2.0，目标是 arm64 真机 Release，最低版本沿用 17.0；系统版本不要求与 SDK 小版本相同。若镜像下线，按 https://circleci.com/docs/guides/test/testing-ios 选择可用的 27.x 稳定镜像。无需上传证书、密码或 Apple ID。可选项目环境变量 BUNDLE_ID，默认 com.personal.botark.duo。
3. 打开 ios → unsigned → Artifacts → BotArk，下载 BotArk-Duo-unsigned.ipa 和 SHA256 文件。用自己的签名工具重签 IPA 后安装；签名描述文件需匹配最终标识符和设备。后续更新保持同一团队和标识符以免丢失本地数据。未签名包不能直接安装。
4. 在 Mac 上也可以执行 `bash build.sh`。使用随附的共享 scheme 和工程，不需要 XcodeGen。`python3 -m unittest checks` 是静态回归和错误包检查，不是 UI 测试。打包后 verify.py 检查真机平台、SDK、资源和包标识符。

## Duo 验收（需要实机）
- 外屏进入聊天，输入未发送文本后展开、半折、合上，确认同一聊天和草稿；换另一个聊天确认不串稿。房间重复测试。草稿仅保留在当前进程内，不含附件和第三方网页输入。
- 内屏侧栏选择聊天／房间；横竖屏、书本姿态、桌面半折、分屏左右两侧检查返回键、输入框、发送和系统标签栏。采用系统 NavigationSplitView 和 TabView 自动布局，未实现自定义铰链角度检测。
- 键盘弹出时旋转，检查输入区；打开扫码、拒绝相机再改手动配对，测试本地网络权限、后台重连、审批、深色模式与大字号。
- 如需排错，请提供第一次 error: 前后日志和姿态截图，遮盖配对码、令牌和个人消息。
