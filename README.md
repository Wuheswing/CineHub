# CineHub — iPadOS 原生海报墙播放器（类 VidHub）

**CineHub** 是一款专为 **iPadOS 17+** 打造的纯原生 SwiftUI 媒体库与海报墙播放器，内置 **KSPlayer（FFmpeg + AVPlayer 双核）**，支持 **WebDAV（AList / OpenList / NAS）** 与 **百度网盘直连**，并自动通过 **TMDB** 刮削精美海报墙、剧情简介与分季分集信息。

---

## 核心功能

- **iPadOS 液态玻璃（Liquid Glass）影院界面**：极光漫反射动态背景、多光学层半透明毛玻璃卡片与镜面高光描边（在 iPadOS 26 上自动启用原生 `.glassEffect`），搭配 `NavigationSplitView` 侧边栏、全幅 Hero 轮播、悬浮液态玻璃控制舱与自适应海报墙。
- **同系列电影与多季剧集单主目录聚合**：
  - 结合 TMDB 官方 `belongs_to_collection` 系列合集与中英文片名智能词干识别，将同系列多部电影（2 部及以上）自动合并为一个带层叠玻璃效果的「合集主目录」，点进详情页可按部顺序选择播放与单独管理
  - 自动将分季/分部存放的多季电视剧合并为同一主剧集（兼容旧库无损迁移并保留单集观看进度），详情页提供横向液态玻璃季切换胶囊栏
  - 支持在「设置」中随时开关「合并同系列电影与多季剧集」
- **WebDAV 完整挂载（RFC 4918）**：支持 Basic 认证、递归目录扫描、直接浏览播放以及同目录外挂字幕（`.srt` / `.ass` / `.vtt` / `.ssa`）自动发现，完美适配 **AList / OpenList / 群晖 / 飞牛 NAS**。
- **百度网盘官方直连（xpan API）**：
  - 支持直接填入 `Access Token`（可选填 `Refresh Token` 自动续期）
  - 支持在 App 内通过 `ASWebAuthenticationSession` 拉起百度账号 OAuth 2.0 授权登录
  - 自动获取直链（`dlink`）并注入 `User-Agent: pan.baidu.com` 播放请求头
- **智能文件名解析 + TMDB 刮削**：
  - 自动识别中英文片名、年份、`S01E02` / `第05集` / `EP03`、`4K` / `HDR` / `Dolby Vision` / `REMUX` 标签
  - 同时兼容 TMDB v3 API Key 与 v4 Bearer Token，并支持自定义国内反代域名
- **双核播放器 + 外部播放器联动**：
  - 默认集成 **KSPlayer**（FFmpeg `KSMEPlayer` + 原生 `KSAVPlayer` 双核），原生硬解 MKV / HDR / 多音轨 / ASS 字幕
  - 同时提供 **Lite 轻量版**（纯原生 `AVPlayer`，打包速度极快）
  - 播放界面右上角支持一键唤起 iPad 上的 **Infuse / VLC / SenPlayer / Fileball**
- **配置自动保留与一键迁移**：
  - 同签名证书卸载重装或覆盖升级时，TMDB API Key、百度网盘默认凭据及媒体源配置自动从 iPadOS Keychain 保险箱无感恢复
  - 更换签名证书、重签工具或设备时，可在「设置 → 配置备份与跨版本迁移」一键导出/导入备份文件或剪贴板备份码
  - 支持在 GitHub Actions 中配置可选 Repository Secrets 预置私有凭据（打包时自动注入）
- **系统级安全存储**：WebDAV 密码、百度网盘 Token 及 SecretKey 均加密存储在 iPadOS Keychain 钥匙串中。

---

## 如何编译安装到 iPad

本项目采用 **XcodeGen** 管理工程配置，支持 **云端 GitHub Actions 打包（无需 Mac）** 和 **Mac 本地 Xcode 运行** 两种方式。

### 方式一：无需 Mac，使用 GitHub Actions 云端一键打包 `.ipa`

1. 在 GitHub 上新建一个仓库（公开或私有均可），将整个 `CineHub/` 目录下的所有文件上传到仓库根目录（确保 `.github/workflows/build-ipa.yml` 位于仓库根目录的 `.github/workflows/` 下）。
2. 打开仓库页面的 **Actions** 标签页，选择 **Build iPadOS Unsigned IPA**，点击 **Run workflow**：
   - `player_core`：
     - 选 **`ksplayer`**（推荐）：内置 FFmpeg 全能解码内核（支持 MKV / ASS / 多音轨），首次编译耗时约 8~15 分钟。
     - 选 **`lite`**：仅用苹果原生 AVPlayer，2 分钟极速出包，配合 Infuse/VLC 外部播放器同样好用。
   - `bundle_id`：可保持默认 `com.cinehub.ipad`，或改为你自己的 Bundle ID。
3. 构建完成后，在底部 **Artifacts** 下载 `CineHub-ksplayer-unsigned-ipa.zip`，解压得到 `.ipa` 文件。
4. 使用 **巨魔商店（TrollStore）**、**SideStore**、**AltStore**、**全能签 / 轻松签** 或 **Sideloadly** 签名安装到你的 iPad。

> **免重填更新提示（可选 GitHub Secrets）**：如果你使用自己的 **Private（私有）GitHub 仓库** 自动打包，可在仓库 **Settings → Secrets and variables → Actions** 中按需添加以下 Secrets，打包时会自动注入 App 作为默认值：
> - `TMDB_API_KEY`、`TMDB_API_BASE_URL`、`TMDB_IMAGE_BASE_URL`
> - `BAIDU_APP_KEY`、`BAIDU_SECRET_KEY`、`BAIDU_ACCESS_TOKEN`、`BAIDU_REFRESH_TOKEN`、`BAIDU_ROOT_PATH`
>
> **安全提醒**：若配置了上述 Secrets，请务必保持仓库为 **Private 私有仓库**，避免公开仓库的 Actions 构建产物被他人下载获取个人凭据。同时每次打包构建号 `CFBundleVersion` 会按运行次数自动递增，支持同签名直接覆盖升级。

### 方式二：在 Mac 上用 Xcode 直接编译安装到 iPad

```bash
# 1. 安装 XcodeGen（如尚未安装）
brew install xcodegen

# 2. 进入项目目录并生成 Xcode 工程
cd CineHub
xcodegen generate

# 3. 用 Xcode 打开工程
open CineHub.xcodeproj
```

在 Xcode 中：
1. 选中顶部 Target `CineHub` -> **Signing & Capabilities** -> 选择你的 Apple ID Team，并将 `Bundle Identifier` 改为唯一值（例如 `com.yourname.cinehub`）。
2. 用数据线连接 iPad，顶部设备选择你的 iPad，按下 **`Cmd + R`** 直接编译安装！

---

## 首次使用配置指南

1. **体验演示海报墙**：首次打开 App 会自动加载 3 部开源测试影视流，可直接点击测试播放与进度续播。
2. **配置 TMDB 刮削**：进入左侧 **设置 -> TMDB 海报墙刮削设置**，填入你在 [themoviedb.org](https://www.themoviedb.org/settings/api) 免费申请的 API Key（v3）或 Read Access Token（v4）；如果国内网络直连不稳定，可在下方填入你自己的 TMDB API / 图片反代域名。
3. **挂载 WebDAV（推荐配合 AList / OpenList）**：
   - 进入 **文件源 -> 右上角 `+`** -> 选择 **WebDAV**。
   - 填写服务器地址（例如 `http://192.168.1.10:5244/dav`）、用户名和密码，点「测试连接」通过后保存。
   - 点击「浏览文件并选目录刮削」，进入电影或剧集目录，点击右上角 **「加入海报墙并刮削」**。
4. **直连百度网盘**：
   - 进入 **文件源 -> 右上角 `+`** -> 选择 **百度网盘**。
   - 可选择直接填入已有 `Access Token`，或在 [百度网盘开放平台](https://pan.baidu.com/union) 创建应用（回调地址填写 `cinehub://baidu-oauth`），在 App 内填入 `AppKey` 与 `SecretKey` 一键网页授权登录（已保存的默认凭据会自动预填，后续也可在片源卡片右上角点击「编辑 / 重新授权」）。
   - 注：百度网盘原画流畅度受账号 SVIP 限速策略影响。

5. **跨版本更新保留配置（无需每次重填 API Key）**：
   - **同证书覆盖升级 / 重装**：App 会自动在 iPadOS Keychain 保险箱中同步加密备份 TMDB、百度网盘和 WebDAV 配置，重装启动后自动恢复。
   - **跨证书 / 跨设备迁移**：进入 **设置 → 配置备份与跨版本迁移**，可一键导出 `CineHub-Config-Backup.json` 到 iCloud / 文件，或复制 `cinehub-backup://` 备份码，在新装 App 中一键导入恢复。

---

## 项目目录结构

```text
CineHub/
├── .github/workflows/build-ipa.yml   # 云端 macOS 自动编译未签名 IPA
├── project.yml                       # XcodeGen 完整版配置（含 KSPlayer）
├── project-lite.yml                  # XcodeGen 轻量版配置（纯 AVPlayer）
├── Resources/
│   └── Assets.xcassets/              # 主题色、启动背景色与 AppIcon 占位
└── Sources/
    ├── App/CineHubApp.swift          # App 入口与全屏播放器托管
    ├── Models/MediaModels.swift      # 媒体源、海报墙、剧集、进度、设置模型
    ├── Store/LibraryStore.swift      # 本地持久化、刮削调度、续播与外部播放器唤起
    ├── Services/
    │   ├── KeychainHelper.swift      # iPadOS Keychain 凭据加密存储
    │   ├── MediaProvider.swift       # 统一片源协议与递归目录扫描
    │   ├── WebDAVClient.swift        # RFC 4918 WebDAV 客户端与 XML 解析器
    │   ├── BaiduNetdiskClient.swift  # 百度网盘 xpan API + OAuth 2.0 客户端
    │   ├── MediaFilenameParser.swift # 中英文影视文件名/季集/画质标签解析器
    │   ├── MediaSeriesGrouping.swift # 同系列多部电影/多季剧集智能聚合引擎
    │   └── TMDBService.swift         # TMDB v3/v4 元数据与分集刮削服务
    ├── Player/
    │   └── PlayerContainerView.swift # KSPlayer 双核 + AVKit 降级 + 外部播放器联动
    └── Views/
        ├── Theme.swift               # 暗黑影院配色与海报/继续观看卡片组件
        ├── RootNavigationView.swift  # iPadOS NavigationSplitView 侧边栏框架
        ├── HomeView.swift            # Hero 轮播 + 继续观看 + 分类货架
        ├── MediaGridView.swift       # 自适应海报墙、搜索、类型筛选与排序
        ├── MediaDetailView.swift     # 电影/剧集详情页与分季选集列表
        ├── SourcesView.swift         # 媒体源管理页
        ├── AddSourceSheet.swift      # 添加 WebDAV / 百度网盘向导
        ├── FileBrowserView.swift     # 远程目录浏览器与一键目录刮削
        ├── HistoryView.swift         # 观看记录页
        └── SettingsView.swift        # TMDB、解码器与媒体库设置页
```
