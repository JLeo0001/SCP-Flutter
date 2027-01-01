# SCP 基金会

一个用 Flutter 写的 [SCP 基金会中国分部](http://scp-wiki-cn.wikidot.com) 移动端阅读器，支持 Android 5.0+（API 21）。

[![CI](https://img.shields.io/github/actions/workflow/status/JLeo0001/SCP-Flutter/build.yml?branch=main&label=CI&logo=github&style=flat-square)](https://github.com/JLeo0001/SCP-Flutter/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/JLeo0001/SCP-Flutter?label=version&logo=flutter&style=flat-square)](https://github.com/JLeo0001/SCP-Flutter/releases/latest)

> [!NOTE]
> **AI 参与开发声明**
>
> 本项目从功能编写、界面重构到排查修 Bug，均由以下 AI 模型深度参与协作完成：
>
> ![ChatGPT](https://img.shields.io/badge/ChatGPT-10A37F?style=flat-square&logo=openai&logoColor=white)
> ![Gemini](https://img.shields.io/badge/Gemini-4285F4?style=flat-square&logo=googlegemini&logoColor=white)
> ![Claude](https://img.shields.io/badge/Claude-D97757?style=flat-square&logo=anthropic&logoColor=white)
> ![DeepSeek](https://img.shields.io/badge/DeepSeek-4D6BFE?style=flat-square)
> ![GLM](https://img.shields.io/badge/GLM-3B5BFF?style=flat-square)

## 下载安装

直接去 [Releases](https://github.com/JLeo0001/SCP-Flutter/releases/latest) 下最新的正式版 APK 就行（均已 Release 签名）：

- `*-arm64-v8a.apk`：绝大多数 64 位安卓手机选这个，体积最小
- `*-armeabi-v7a.apk`：比较老的 32 位机型
- `*-universal.apk`：不确定架构就下这个通用包

想尝鲜最新提交的话，也可以在 [GitHub Actions](https://github.com/JLeo0001/SCP-Flutter/actions/workflows/build.yml) 找最新构建的 Artifact。

## 有什么功能

- **离线目录与全文库**：内置 25,000+ 条目目录，没网也能逛分类、看列表；如果需要完全离线看正文，可以在 App 里一键下载每周自动构建的离线全文包（约 1GB，支持 FTS5 全文搜索）。
- **贴合原站的阅读排版**：基于 WebView 还原 Wikidot 常见组件（脚注弹窗、折叠块、表格、代码复制等），配合目录抽屉、长按划词菜单、进度记忆和自动滚动；支持浅色 / 护眼 / 深色 / 纯黑主题与液态玻璃外观，支持 `/sdcard/Fonts/` 自定义字体和简繁切换。
- **自带 Key 的 AI 助手**：纯 BYOK 模式，不内置任何默认服务或密钥，所有配置只存本机。支持 OpenAI 兼容接口、Claude 和 Gemini，带流式输出、模型列表拉取、自定义提示词以及正文划词直达。
- **书架与本地备份**：包含收藏、已读、待读、浏览历史、自由收藏和草稿箱，支持 JSON 一键导出与按类目恢复。

## 自己编译

本地装好 Flutter 环境后直接跑：

```bash
git clone https://github.com/JLeo0001/SCP-Flutter.git
cd SCP-Flutter
flutter pub get
flutter run
```

打分架构正式包：

```bash
flutter build apk --release --split-per-abi
```

## 致谢与协议

- 内容来源于 [SCP 基金会中国分部](http://scp-wiki-cn.wikidot.com)，遵循 **CC BY-SA 3.0** 协议。
- 早期思路受 [zhufree/SCP-Android](https://github.com/zhufree/SCP-Android) 启发。
- 简繁转换词典来自 [OpenCC](https://github.com/BYVoid/OpenCC)（[Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0)）。
- 本仓库代码采用 [GPL-3.0-or-later](LICENSE) 开源。遇到问题欢迎直接提 [Issue](https://github.com/JLeo0001/SCP-Flutter/issues)。
