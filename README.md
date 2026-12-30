# 搜剧影视（SouJuHarmony）

由安卓版原版客户端（`com.baipiaozhe`，原 v0.1.30 / versionCode 31）移植而来的 HarmonyOS NEXT **纯原生 ArkUI** 应用（全链路无 ArkWeb），视觉与动效参考**华为视频鸿蒙版**，主题色与深色规范取自安卓原版 `.dark` 主题（主色 `#67E8F9` 青色）。

> 当前版本：`1.59.3`（未签名 HAP，可直接装入 DevEco Studio 模拟器）。
>
> 最新安装包见 GitHub Releases：`SouJuYingshi-v1.59.3-unsigned.hap`（未签名，需使用自己的华为开发者账号重新签名后安装）。

## 核心特性

- **纯原生播放**：所有播放均由系统原生 `AVPlayer` 渲染（`AvPlayerSurface.ets` 严格按 `idle→设 url→initialized→设 surfaceId+prepare→prepared→play` 状态机实现），不内嵌网页浏览器。
- **5 个底部 Tab**：首页、AI搜剧、短剧、我的（短剧位于 AI搜剧之后）。
- **安卓同款主题色**：`BG=#050708`、`CARD=#0B1114`、主色 `ACCENT=#67E8F9`、深青文字 `#031114`，胶囊与选中态均为青底深青字。
- **官方沉浸光感**：
  - 底部悬浮光感导航：系统 `Tabs` + `barFloatingStyle`（`barHeight 56`、`barBottomMargin 20`、`barSideMargin 22`）+ `uiMaterial.ImmersiveMaterial`（`ULTRA_THIN` 玻璃材质、深青黑半透明叠加色与青色点按光效），精准悬停于系统手势白条上方。
  - 顶部玻璃圆钮：`GlassCircleBtn` + `uiMaterial` 材质。
  - 沉浸式页头：`HdsNavigation` + `ScrollEffectType.GRADIENT_BLUR` 渐变模糊（封装于 `HdsGlassScaffold`）。
- **参考华为视频动效（详情一体页 `DetailView`）**：
  1. 点击首页轮播大图或海报 → 海报平滑放大过渡至详情页**顶部内嵌播放器**（非独立全屏播放器跳转）；
  2. 下方先展示骨架屏（标题条、圆点、方块占位）并渐隐，详情信息分块错峰淡入浮入；
  3. 顶部原生 AVPlayer 自动解析并起播第 1 集（封面 → 青色 Loading 圈 → 真实画面 → 自动浮现控制条），支持自动换源队列（12 秒未起播或报错自动切下一线路）、选集切集、页内换源、页内全屏。
- **华为视频同款播放手势（1.59 / 1.59.3）**：竖屏/横屏全屏播放画面均支持双击暂停/播放（中央圆形反馈）、长按倍速快进（默认 3x，可在四点评播设置中选 1.5x/2.0x/3.0x，松开恢复原倍速）、左右滑屏调进度（中央时间胶囊 + 进度条，松手生效）；全屏横屏下右半屏上下滑调音量、左半屏上下滑调亮度（调节时中央显示百分比 HUD）。
- **原生短剧流**：`ShortDramaView` 纵向 `Swiper` + 原生 AVPlayer 竖屏刷剧，支持预取下一条、上下滑切换、点画面暂停/继续、观看完整短剧。

## 页面与数据实现

| 模块 | 实现 |
| --- | --- |
| 首页 | 通顶大图轮播（预置兜底快照首屏即显，接口返回平滑替换）+ 精选/最近更新/电视剧/电影/动漫/综艺胶囊 + 原生海报网格；数据 `/v1/feed/home`、`/v1/browse/catalog`（HMAC-SHA256 签名直连） |
| AI搜剧（Tab 1） | 原生搜索框 + 快捷剧情提问胶囊 + `/v1/suggest` 联想 + 语义检索结果流，页头 HDS 渐变模糊 |
| 短剧（Tab 2） | 原生短剧流接口 + `PlaybackApi.resolveAuto` 解析免登录直链 + 原生 AVPlayer 播放，点击可进入详情选集 |
| 镜界（Tab 3） | 对应华为视频「镜界」：模糊海报背景 + 露边轮播 + 居中标签 + 主题筛选胶囊 + 本周热议原生列表 |
| 我的（Tab 4） | 青色主题个人卡片、AI 找剧助手、四格快捷入口、常用服务、Preferences 持久化最近在看 |
| 网络与签名 | `core/net/SouJuHttp.ets` 原生 HTTP 签名请求（`/v1/*`），`PlaybackApi.ets` 负责剧集会话与线路解析 |
## 接口签名说明

网页端（bundle 中 `route-transport-*.js`）为每个 `/v1/` 请求附带如下请求头：

- `x-ai-movie-client-name: movie-search-frontend`
- `x-ai-movie-client-version: 1.0.0`
- `x-ai-movie-build-version`、`x-ai-movie-protocol-version`
- `X-AI-Movie-Site-Host: bpz3.app`
- `x-ai-movie-timestamp`（毫秒时间戳）、`x-ai-movie-nonce`（16 字节随机 hex）
- `x-ai-movie-signature = HMAC_SHA256(key, "GET\n<path+query>\n<timestamp>\n<nonce>")` 的小写 hex

`HmacSha256.ets` 用纯 ArkTS 位运算实现 SHA-256 与 HMAC，不依赖 cryptoFramework 的版本差异；测试向量 `sha256("abc") = ba7816bf…15ad` 与 PowerShell/Node 结果一致。

使用的接口：

- `GET /v1/feed/home?scope=public&mode=preview&sections=3&cards=10`（首页推荐流）
- `GET /v1/browse/catalog?kind=…&sort=heat_desc|updated_desc&page=…&limit=…`（片库 / 频道）
- `GET /v1/browse/catalog?q=…&intent=catalog_search&scenario=search_discovery&semantic=true&…`（AI 语义找剧）
- `GET /v1/suggest?q=…&limit=8`（输入联想）
- `GET /v1/catalog/{variant_id}`（作品详情）

## 构建未签名 HAP

Windows 下直接双击 `build-unsigned.bat`（也可通过环境变量 `DEVECO_HOME` 指定 DevEco Studio 安装目录），产物输出到 `entry/build/default/outputs/default/entry-default-unsigned.hap` 并复制一份到 `dist/SouJuYingshi-v1.59.3-unsigned.hap`。

当前仓库保持无签名配置（根 `build-profile.json5` 的 `signingConfigs` 为空），不包含任何私钥、证书或签名配置；分发后需使用自己的华为开发者账号签名安装。

## 已知说明

- 本机当前没有在线鸿蒙设备（`hdc list targets` 为空），HAP 只做了编译与打包校验，界面与播放需在真机/模拟器上验证。
- 播放由网页播放器承载，播放清晰度、线路切换与登录态都由 `bpz3.app` 网页自身管理；若 ArkWeb 对某条视频流兼容性不佳，可在详情页点「网页播放」。
- 图片海报来自接口返回的 `poster_url / carousel_url / backdrop_url`（百度图床 webp），需要联网加载。


## 本轮更新（华为视频首页与菜单对齐 · 4 Tab 纯净版）
- **底部 Tab（4 个）**：首页 / AI搜剧 / 短剧 / 我的。已彻底删除「镜界」Tab、镜界页源码与「我的」页镜界入口（「我的」快捷入口替换为「分类片库」）。
- **底栏短剧图标**：改为华为视频同款圆角方块镂空右向播放三角（`ic_drama.svg`，单 path `evenodd` 支持 fillColor 染色），保留官方 `Tabs` `barFloatingStyle` + `uiMaterial` 沉浸光感悬浮底栏。
- **首页红框菜单「图1 展开态 → 图2 吸顶态」形变**：
  - 展开态：通顶轮播大图（aspectRatio 自适应，无密度换算误差）+ 左「首页」+ 右上 AI / 搜索玻璃圆钮 + 居中斜体艺术字片名 + 题材标签与看点文案 + 通栏均分分段进度条 + 带小图标深灰实色胶囊（选中白底）。
  - 上滑吸顶：「首页」与 AI 圆钮渐隐，原位胶囊行滚动到吸顶线（屏幕白胶囊顶 y≈207px）时原地切换为「细描边深色玻璃轨道（uiMaterial 深色材质）+ 柔和白选中胶囊 + 微透明细描边未选胶囊 + 右侧同行搜索玻璃圆钮」，白色胶囊屏幕坐标与原位完全一致，零跳动无缝交接。
- **频道与楼层（纯原生 ArkUI 数据驱动）**：
  - 精选：欢迎你回来续看（横版进度条大卡）→ 你的今日热播（3 列海报）→ 题材标签大卡（全部/古装/悬疑…）→ 全网影视排行榜（横滑 TOP LIST 榜卡）→ 臻选专题大卡 → 你可能还想看（2 列深底大卡）→ 重磅即将上线（预约大卡）→ 触底无限流更多好片。
  - 会员免费 / 电视剧 / 电影 / 少儿（genre=儿童）/ 综艺 / 动漫 / 短剧 / 纪录片：各自独立实时拉取对应 kind/genre 数据，含频道专属热播海报、题材大卡、本频道+子题材 TOP LIST 榜、抢先看横卡、即将上线预约等（电影另配光影专题横幅）；切换时带白圈 Loading 与骨架屏，吸顶态切频道自动定位回新频道首屏顶部，切回精选回到大轮播。
  - 排行榜：完整原生金 1/银 2/铜 3 榜单列表 + 综合/电视剧/电影/动漫/综艺二级榜签切换。
  - 菜单跳转：楼层「更多」与题材大卡点击跳原生 `CatalogView` 分类片库页（支持精确 kind/genre 筛选与冷门标签语义检索 `q` 双模式，带返回钮与最热/最新排序），返回后保留首页原频道与滚动位置。
- **双模式详情转场保持不变**：首页顶部大轮播走 `'fly'`（海报飞行收进详情顶部播放器）；其它海报与卡片统一走 `'stretch'`（整张详情骨架卡片从被点卡片真实矩形撑开，返回缩回原卡片原位）。
