<p align="center"><img src="icon/icon_1024.png" width="128" alt="100shot"></p>

<h1 align="center">100shot 百截</h1>

<p align="center">完全免费的 Mac 截图工具：抖音、小红书风格文字一键套用，带壳截图，黑板随手画，AI 一句话改图</p>

<p align="center"><a href="https://prompt2app.cn/apps/100shot/">下载 Download</a> · <a href="https://prompt2app.cn/apps/100shot/">介绍页</a> · <a href="https://gitee.com/prompt2app/100shot">Gitee</a></p>

<p align="center">简体中文 | <a href="README.en.md">English</a></p>

---

截图软件好用的功能大多要收费，自带的长截图又常常拼不上，文字标注也不好看。100shot 把这些都做成免费的，代码全部开源。

- **完全免费**：没有会员、没有广告、不用注册，代码全部开源
- **抖音、小红书风格文字**：爆款标题、小红书贴纸、抖音字幕、国风书法、手写笔记……字体、颜色、描边一键套好，截完直接发
- **带壳截图**：一键套上 MacBook、iPhone、iPad、浏览器外壳，按真实比例摆好
- **黑板随手画**：拥有像 Excalidraw 一样的手绘画板能力，流程图、箭头、直线随手画；也能定住屏幕直接写画，讲解录屏更方便
- **AI 改图**：截完说一句话（打字或语音），AI 直接帮你换背景、做封面、变清晰

![100shot](docs/screenshots/cover.jpg)

> ✨ 本项目通过 **[Prompt2App](https://prompt2app.cn)** 在线生成：一句话描述想要的软件，AI 自动写出完整工程并打包。想要类似的软件？[一句话生成一个 →](https://prompt2app.cn/create)
> <br/>
> Generated online with **[Prompt2App](https://prompt2app.dev)** — describe the app you want in one sentence and AI builds it.

## 下载

到官网下载：**[prompt2app.cn/apps/100shot](https://prompt2app.cn/apps/100shot/)**（[直接下载 100shot-0.1.4.zip](https://prompt2app.cn/downloads/100shot-0.1.4.zip)），解压后把「100shot」拖进「应用程序」。也可以在 [GitHub Releases](https://github.com/prompt2app/100shot/releases) 下载。

- 支持 macOS 14 及以上，Apple 芯片和 Intel 都能用
- 第一次截图时按提示打开「屏幕录制」权限（系统设置 → 隐私与安全性 → 屏幕与系统录音）

## 看看效果

### 抖音、小红书风格文字
**做配图，不用再调半天字。** 截完直接发抖音、小红书。 爆款标题、小红书、抖音字幕、科技蓝标签、国风书法、手写笔记……点一下就套好字体、颜色和样式。

![文字主题](docs/screenshots/text-themes.png)

### 带壳截图
**一键穿上设备外壳。** MacBook、iPhone、iPad、Mac 窗口、浏览器，手机自动按真实比例放，背景默认透明。

![带壳截图](docs/screenshots/shells.jpg)

### 黑板随手画
**讲解录屏，边说边画。** 按 ⌥B 定住屏幕直接在上面写画，或者打开一块空白黑板、白板。

![屏幕画板](docs/screenshots/blackboard.png)

### AI 改图
**说一句话，图就改好了。** 截图后点「AI 美化」，打字或用语音说需求：换成精美背景、做成封面、变清晰、放进设备里展示，都可以。需要自己的 API Key（在「设置」里填），支持 Gemini、阿里云百炼（通义千问图像）、豆包 Seedream、OpenAI 兼容接口。

![AI 改图](docs/screenshots/ai.jpg)

![AI 接口设置](docs/screenshots/ai-config.jpg)

### 长截图
**长一点，再长一点。** 框住要截的地方，点「自动滚动」或自己往下翻，边滚边拼，整页一张图，接缝看不出来。竖着横着都能截。

![长截图](docs/screenshots/long.jpg)

### 序号标注
**一步一步，标得清清楚楚。** 点一下放一个序号，后面直接打字写说明，写教程、提需求最顺手。

![序号标注](docs/screenshots/steps.jpg)

### 打码
**该藏的，一抹就藏好。** 手机号、金额、账号这些敏感信息，拖一下就打上马赛克。

![打码](docs/screenshots/mosaic.jpg)

### 手绘风格：像 Excalidraw 一样的画板
**像在纸上随手画出来的。** 方框、菱形、椭圆、直线、箭头、画笔都能切成手绘风；箭头有粗箭头、开口、三角、圆点、双向、无 6 种；形状能填底色、调透明度。空白白板上画流程图、示意图，跟 Excalidraw 一个味道。

![手绘画板](docs/screenshots/sketch-board.jpg)

在截图上用，圈重点也像在纸上随手圈出来的：

![手绘风格标注](docs/screenshots/sketch-web.jpg)

### 截图识别文字
**看得到的字，都能复制。** 按 ⌥O 框一下，文字自动复制到剪贴板，中英日韩都认，全程在本机离线识别。

![截图识别文字](docs/screenshots/ocr.jpg)

## 功能

**截图**
- 区域截图、窗口截图（单击选中窗口）、全屏截图，自带放大镜和取色（按 C 复制颜色）
- 长截图（滚动截图）：可以自己滚，也可以点「自动滚动」
- 录屏（⌥V）：录选定区域，可录电脑声音和麦克风，鼠标点击有光圈；录完可以剪掉头尾、导出 GIF、复制后直接粘贴到微信
- 多窗口截图：开始截图后按住 Shift 依次点选多个窗口，拼成一张（窗口带圆角和阴影，背景透明）；Shift 点一下桌面，就用桌面壁纸做底板
- 截图上次区域、预设尺寸截图、延时截图、截图光标下的窗口
- 截图识别文字（OCR，支持中英日韩）
- 截图翻译（⌥T）：用 macOS 自带翻译，离线、免费、不用 Key（需要 macOS 15 或更新）
- 贴图：把截图钉在屏幕最上层

**标注**
- 矩形、椭圆、菱形、箭头、直线、画笔、马赛克、序号、文字、橡皮擦
- 手绘风格：线条像手画的，箭头有开口、三角、圆点、双向等样式，形状可填充底色、调透明度
- 文字主题：爆款标题、小红书、抖音字幕、科技蓝标签、重点标记、可爱手账、国风书法、手写笔记等，一键套用字体、样式、颜色和字号
- 撤销 / 重做，圆角和阴影

**画板**
- 屏幕画板（⌥B）：定住当前屏幕直接在上面写画，讲解、录屏时标重点
- 空白黑板、空白白板（菜单栏里打开）

**美化和导出**
- 带壳截图：Mac 窗口、浏览器、MacBook、iPhone、iPad 外壳，背景默认透明
- AI 美化：截图后说一句需求（可以语音输入），交给 AI 图片模型直接改好。支持 Gemini、阿里云百炼（通义千问图像）、豆包 Seedream、OpenAI 兼容接口（含中转站），API Key 在「设置 → AI 美化」里自己填（AI 美化窗口里点齿轮也能填）
- 导出 PNG / JPG / HEIC / TIFF，截图时双击 ⌥ 保存并用指定软件打开

## 快捷键

| 功能 | 默认快捷键 |
|---|---|
| 截图 | ⌥A |
| 截图上次区域 | ⌥X |
| 预设尺寸截图 | ⌥G |
| 截图光标下的窗口 | ⌥Z |
| 延时截图 | ⌥D |
| 带壳截图 | ⌥R |
| 长截图 | ⌥L |
| 录屏（再按一次停止） | ⌥V |
| 截图识别文字 | ⌥O |
| 截图翻译 | ⌥T |
| 屏幕画板 | ⌥B |

所有快捷键都能在「设置」里改。截图时：回车完成并复制，Esc 退出，⌘Z 撤销，⌘S 保存。

## 从源码编译

只需要 Xcode 命令行工具（`xcode-select --install`）：

```bash
git clone https://github.com/prompt2app/100shot.git
cd 100shot
./build.sh            # 编译到 build/100shot.app
./build.sh install    # 编译并安装到「应用程序」后启动
```

长截图拼接算法有单元测试：

```bash
swiftc -O -swift-version 5 Sources/Stitcher.swift tests/main.swift -o /tmp/stitch_test && /tmp/stitch_test
```

## 开源协议

代码使用 [MIT](LICENSE) 协议。内置字体（站酷快乐体、站酷庆科黄油体、马善政毛笔楷书、思源黑体、得意黑）均为 SIL Open Font License，见 [Fonts/OFL.txt](Fonts/OFL.txt)。

100shot 是 [Prompt2App](https://github.com/prompt2app) 出品的开源软件之一。
