# CineHub — iPadOS 原生海报墙播放器（VidHub 级体验）

**CineHub** 是一款专为 **iPadOS 17+** 打造的纯原生 SwiftUI 媒体库与海报墙播放器，内置 **MobileVLCKit（FFmpeg / VLC 全能硬解）+ AVPlayer 双构建形态**，支持 **WebDAV（AList / OpenList / NAS）** 与 **百度网盘直连**，并配备 **TMDB 智能并发刮削 + 手动纠偏匹配**、**双级海报图片缓存** 与 **全手势影院播放器**。

---

## 核心功能

- **iPadOS 液态玻璃（Liquid Glass）影院界面 & 双级海报缓存**：
  - 极光漫反射动态背景、多光学层毛玻璃卡片与镜面高光描边（在 iPadOS 26+ 自动启用原生 `.glassEffect`），首页配备自动轮播全幅 Hero 横幅、「高分佳作 (8.0+)」与「4K / HDR 臻彩专区」智能货架以及类型速选栏
  - 内置 `ArtworkCache` 双级图片缓存（内存 `NSCache` + 磁盘 SHA-256 缩略图下采样缓存），消除滚动闪烁并大幅降低内存占用，支持在设置中查看缓存体积与一键清理
- **VidHub 级全手势播放器、侧滑选集抽屉与音画同步**：
  - 默认集成 **MobileVLCKit** 硬解 MKV / HDR / ASS 特效字幕 / 多音轨，同时支持 **Lite 纯原生 AVPlayer** 构建
  - 全手势操控：左半屏上下滑调屏幕亮度、右半屏上下滑调系统音量、水平滑动精细微调进度、左/中/右分区双击快退/暂停/快进、长按倍速推进（默认 2.0x，可自定义）、防误触锁屏与一键「跳过片头」悬浮胶囊
  - 播放内右侧滑「选集 / 系列 / 同目录文件」液态玻璃抽屉，支持剧集分季切集、系列电影换部及未刮削目录视频无缝原地连播
  - 内置字幕延迟与音频延迟微调（`-10s ~ +10s`）、画面比例预设（自适应 / 铺满 / `16:9` / `4:3` / `21:9`）、VLC 音量增强（最高 `200%`）、睡眠定时器与系统控制中心 / 锁屏 `MPNowPlayingInfoCenter` 联动
  - 详情页与播放页均支持一键唤起 iPad 外部播放器：**Infuse / VLC / nPlayer / SenPlayer / Fileball**
- **4 路有界并发刮削 + 手动匹配 TMDB 纠偏**：
  - 升级文件名解析器，兼容动漫字幕组命名（`[SubGroup] Title - 05 [1080p]`）、`S00` / `OVA` / `SP` 特别篇、国产综艺日期期数及中英双语点分片名
  - 扫描目录时对剧集主信息与分季元数据自动预去重，并以 **4 路有界并发** 极速刮削入库
  - 支持在海报长按菜单或详情页打开 `TMDBMatchSheet` **手动匹配 TMDB**，可视化浏览候选海报、评分与简介，一键纠偏并永久锁定匹配结果（重扫目录不覆盖）
- **全局搜索中心（`⌘F`）与多维海报墙 + `A–Z` 拼音索引**：
  - 侧边栏独立「搜索」中心（支持外接键盘 **`⌘F`** 秒切），全字段检索片名、原名、导演、演员、类型、画质与简介，内置 `全部 / 电影 / 剧集 / 4K·HDR / 未看` 瞬时胶囊与热门标签速选
  - 海报墙支持观看状态（`全部 / 未看 / 在看 / 已看`）、画质（`4K / HDR / 1080P`）、多片源与类型组合筛选，5 种排序（最近添加 / 评分 / 年份 / 名称 / 文件大小 + 升降序）、`紧凑 / 标准 / 大海报` 三档密度秒切，以及右侧中英文拼音首字母 **`A–Z / #`** 触摸滑动快速定位条
  - 详情页支持点击导演、演员、类型胶囊联动跳转作品墙，剧集支持 `已看 X / Y 集` 统计、`横向剧照列表 / 紧凑数字选集` 双视图切换、正序/倒序及整季一键标为已看
- **交互式面包屑文件浏览器、智能外挂字幕与百度网盘容量条**：
  - 远程目录浏览器提供可点击跳转的交互式路径面包屑（`根目录 > 电影 > 科幻`）、文件排序、`仅看视频` 过滤与原始视频播放进度标识
  - WebDAV 与百度网盘均支持多语言后缀外挂字幕（`.chs.srt` / `.zh-CN.ass` / `.sc.ass` 等）智能匹配并优先挂载中文字幕
  - 文件源卡片实时展示百度网盘存储空间配额进度条、已入库影片统计，并支持单独点击或移除已刮削目录标签
- **配置钥匙串自动保留与跨证书一键迁移**：
  - 同签名证书卸载重装时，自动从 iPadOS Keychain 保险箱无感恢复 TMDB、百度网盘及 WebDAV 凭据
  - 跨证书或跨设备可在「设置 → 配置备份与跨版本迁移」一键导出/导入 JSON 备份文件或 `cinehub-backup://` 剪贴板备份码

---

## 如何编译安装到 iPad

本项目采用 **XcodeGen** 管理工程配置，支持 **云端 GitHub Actions 打包（无需 Mac）** 和 **Mac 本地 Xcode 运行** 两种方式。

### 方式一：无需 Mac，使用 GitHub Actions 云端一键打包 `.ipa`

1. 在 GitHub 上新建一个仓库（公开或私有均可），将整个 `CineHub/` 目录下的所有文件上传到仓库根目录（确保 `.github/workflows/build-ipa.yml` 位于 `.github/workflows/` 下）。
2. 打开仓库页面的 **Actions** 标签页，选择 **Build iPadOS Unsigned IPA**，点击 **Run workflow**：
   - `player_core`：
     - 选 **`vlc`** / 默认完整版（推荐）：内置 `MobileVLCKit` 全能解码内核（支持 MKV / ASS / 多音轨）。
     - 选 **`lite`**：仅用苹果原生 `AVPlayer`，极速出包，配合 Infuse / VLC / nPlayer 外部播放器同样顺手。
   - `bundle_id`：可保持默认 `com.cinehub.ipad`，或改为你自己的 Bundle ID。
3. 构建完成后，在底部 **Artifacts** 下载产物压缩包，解压得到 `.ipa` 文件。
4. 使用 **TrollStore（巨魔商店）**、**SideStore**、**AltStore**、**全能签 / 轻松签** 或 **Sideloadly** 签名安装到你的 iPad。

> **免重填更新提示（可选 GitHub Secrets）**：若使用 **Private（私有）GitHub 仓库** 自动打包，可在仓库 **Settings → Secrets and variables → Actions** 中按需配置：
> - `TMDB_API_KEY`、`TMDB_API_BASE_URL`、`TMDB_IMAGE_BASE_URL`
> - `BAIDU_APP_KEY`、`BAIDU_SECRET_KEY`、`BAIDU_ACCESS_TOKEN`、`BAIDU_REFRESH_TOKEN`、`BAIDU_ROOT_PATH`
>
> 配置了个人凭据时请务必保持仓库为 **Private 私有仓库**。

### 方式二：在 Mac 上用 Xcode 直接编译安装到 iPad

```bash
brew install xcodegen
cd CineHub
xcodegen generate
open CineHub.xcodeproj
```

选中 Target `CineHub` -> **Signing & Capabilities** 配置签名团队与唯一 `Bundle Identifier`，连接 iPad 按下 **`Cmd + R`** 即可运行。

---

## 项目目录结构

```text
CineHub/
├── .github/workflows/build-ipa.yml   # 云端 macOS 自动编译未签名 IPA
├── project.yml                       # XcodeGen 完整版配置（含 MobileVLCKit）
├── project-lite.yml                  # XcodeGen 轻量版配置（纯 AVPlayer）
├── Resources/
│   └── Assets.xcassets/              # 主题色、启动背景色与 AppIcon
└── Sources/
    ├── App/CineHubApp.swift          # App 入口与全屏播放器托管
    ├── Models/MediaModels.swift      # 媒体源、海报墙、候选匹配、配额与设置模型
    ├── Store/LibraryStore.swift      # 持久化、4路并发刮削、手动匹配与进度管理
    ├── Services/
    │   ├── ArtworkCache.swift        # 内存 NSCache + 磁盘 SHA-256 双级下采样图片缓存
    │   ├── KeychainHelper.swift      # iPadOS Keychain 凭据与配置保险箱存储
    │   ├── MediaProvider.swift       # 统一片源协议与容错递归目录扫描
    │   ├── WebDAVClient.swift        # RFC 4918 WebDAV 客户端与多语言字幕发现
    │   ├── BaiduNetdiskClient.swift  # 百度网盘 xpan API、OAuth 2.0 与容量配额客户端
    │   ├── MediaFilenameParser.swift # 动漫/影视/综艺文件名、特别篇与画质标签解析器
    │   ├── MediaSeriesGrouping.swift # 同系列电影/多季剧集智能聚合引擎
    │   └── TMDBService.swift         # TMDB v3/v4 智能评分匹配、手动搜索与分集刮削
    ├── Player/
    │   ├── PlayerContainerView.swift # MobileVLCKit + AVPlayer 双核无缝切集、锁屏与控制中心联动
    │   ├── PlayerGestureView.swift   # UIKit 分区双击、亮度/音量/进度滑动与长按倍速手势层
    │   └── PlayerOverlays.swift      # 侧滑选集/系列/目录抽屉与音画同步/比例/睡眠设置面板
    └── Views/
        ├── Theme.swift               # 液态玻璃材质修饰器、缓存图片组件与已看徽标海报卡片
        ├── RootNavigationView.swift  # iPadOS NavigationSplitView 侧边栏与 ⌘F 全局快捷键
        ├── SearchHubView.swift       # 全局全字段搜索中心、分类胶囊与热门标签速选
        ├── HomeView.swift            # 自动轮播 Hero、智能专区货架与继续观看菜单
        ├── MediaGridView.swift       # 多维筛选海报墙、海报密度切换与 A–Z 拼音快速索引条
        ├── MediaDetailView.swift     # 详情页、演职员跳转、外部播放器菜单与双模式选集
        ├── TMDBMatchSheet.swift      # 手动搜索匹配 TMDB 可视化候选卡片弹窗
        ├── SourcesView.swift         # 媒体源管理、百度网盘容量条与已刮削目录标签
        ├── AddSourceSheet.swift      # 添加/编辑 WebDAV 与百度网盘向导
        ├── FileBrowserView.swift     # 交互式面包屑远程目录浏览器与目录连播
        ├── HistoryView.swift         # 分段筛选观看记录页、滑动标记已看与一键清空
        └── SettingsView.swift        # 手势操控、海报密度、图片缓存清理与备份迁移设置页
```
