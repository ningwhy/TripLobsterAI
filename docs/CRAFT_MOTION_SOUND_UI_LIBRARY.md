# 高阶交互动效 · 程序化微音效 · 极简高端 UI 设计资产库

> 跨项目可复用设计工程手册，覆盖 **Flutter (`lib/design_craft/`)** 与 **Web (React / Motion / CSS / Web Audio API)** 双技术栈。  
> 未来任何新项目只需复制 [`lib/design_craft/`](../lib/design_craft/)（零业务依赖、零外部音频资源文件），并将本文件作为 AI 提示词词典使用即可。

---

## 一、高阶 UI 动效词典（12 项）

前 8 项源自 `@CodeYuSheng`《给后端程序员的动效词典：8 个你见过，却叫不上名字的 UI 动效》，后 4 项为 Apple Design Award（Flighty / Tripsy）与 Rauno / Emil Kowalski / Jakub Krehel 常用高阶交互原语。

| # | 中文术语 | 英文专业名 | 物理/图形本质 | Flutter 组件 | 适用场景 | 推荐配对音效 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 01 | **液态融合** | Gooey Effect / Metaballs | 双圆距离阈值内绘制向心收缩公切线贝塞尔桥 | `GooeyActionMenu` | `+` 主悬浮按钮分裂快捷操作 | `pop` (42ms) |
| 02 | **粒子消散** | Particle Dissolve | 从右向左裁剪渐隐 + 34 颗带阻力/透明度微粒飘散 | `ParticleDissolve` | 移除站点 / 删除待办 / 归档日志 | `dissolve` (135ms) |
| 03 | **灵动岛变形** | Pill Morph / Dynamic Island | 圆角 (`999→20`) + 尺寸 + 呼吸脉冲状态点弹簧变形 | `DynamicIslandPill` | 出行态 GPS 实时感知 / 实时遥测条 | `morph` (110ms) |
| 04 | **空间折叠** | 3D Accordion | `Matrix4` 透视 `rotateX` 折纸式展开/收拢 | `SpatialAccordion` | AI 五段式流水线进度 / 详情展开 | `morph` (110ms) |
| 05 | **流光边框** | Border Beam | `1.6px` 外圈路径 `SweepGradient` 缓慢旋转追光 | `BorderBeamCard` | AI 搜索主入口 / 生成态 / 当前所在站点 | 无（视觉常驻） |
| 06 | **果冻回弹** | Squash & Stretch / Jelly Spring | 按下压扁蓄力，松手欠阻尼谐振子超调回弹 | `JellyTap` | 主按钮 / 收藏星标 / 快捷工具图标 | `tap` / `success` |
| 07 | **层叠卡片** | Card Stack Swipe | 纵深缩放堆叠 (`1.0 / 0.95 / 0.90`) + 拖拽倾角飞出 | `StackedCardDeck<T>` | 候选酒店切换 / 灵感路线抽卡 | `swipe` (70ms) |
| 08 | **径向扩散转场** | Circular Reveal | 从触发按钮全局坐标向外圆形 `ClipPath` 扩散揭示 | `CircularRevealRoute` | 主题切换 / 灵感库进入转场 | `morph` (110ms) |
| 09 | **物理滑块分段** | Sliding Segmented Pill | 选中底块平滑滑移替代生硬瞬切 | `SlidingSegmentedPill<T>` | `[规划 · 出行 · 回忆]` 三态切换 | `toggle` (28ms) |
| 10 | **等宽数字滚轮** | Rolling Tabular Number | `tabularFigures` + 旧值上滚淡出、新值下滚入场 | `RollingNumberText` | 延迟分钟 / 费用 / 倒计时跳变 | 可选 `tap` |
| 11 | **克制级联入场** | Staggered Entrance | `translateY(12px→0)` + `opacity(0→1)`，错峰 35ms | `StaggeredEntrance` | 列表首屏轻量浮现 | 无 |
| 12 | **共享几何过渡** | Shared Element Transition | 跨页面元素尺寸与位置连续插值 | `Hero` / Motion `layoutId` | 列表卡片进入详情页 | `morph` |

### AI 精准提示词模板（直接复制使用）
- **01 液态融合**：`点击加号后，用 Gooey Effect 液态融合效果展开子按钮，主按钮旋转 45° 变叉号，子圆拉丝变细断开并轻微回弹，收起时重新粘连。`
- **02 粒子消散**：`移除卡片时使用 Particle Dissolve 粒子消散，从右向左渐隐并释放带微上浮阻力的彩色微粒，随后高度平滑收拢并提供撤销按钮。`
- **03 灵动岛变形**：`顶部状态采用曜石黑 Dynamic Island Pill Morph 胶囊，带低饱和呼吸状态点；点击后按弹簧曲线连续插值圆角与尺寸展开为详情面板。`
- **04 空间折叠**：`折叠面板使用 Spatial 3D Accordion，展开时带轻微透视 rotateX 折纸翻转与内容渐显。`
- **05 流光边框**：`主卡片外围添加 1.5px 极细 Border Beam 流光边框，仅在激活/生成态缓慢环绕，非激活态零动画开销。`
- **06 果冻回弹**：`交互按钮包裹 Squash & Stretch 欠阻尼弹簧反馈，按下微缩蓄力，松手 Q 弹复位，不拖沓。`
- **07 层叠卡片**：`候选列表使用 Stacked Card Deck 层叠牌组，前 3 张纵深缩放堆叠，支持左右拖拽带倾角切换下一张，后卡弹簧补位。`
- **08 径向扩散转场**：`从点击按钮的屏幕坐标触发 Circular Reveal 径向圆形扩散裁剪转场进入目标页面。`

### Web 生态对照库（前端项目首选）
- **Motion (原 Framer Motion)** (`motion.dev`)：React 弹簧物理、`layoutId` 共享布局与手势核心引擎。
- **Magic UI / Aceternity UI / React Bits (`reactbits.dev`)**：现成的 `Border Beam`、`Circular Reveal`、卡片堆叠与文字微动效参考。
- **DesignBookmark Motion (`designbookmark.com/motion`)**：可一键复制原生 HTML/CSS/JS 微交互与 AI 提示词。
- **Rive**：需要复杂矢量状态机动画且跨 Web / iOS / Android 一致渲染时的首选。

---

## 二、UI 微音效资源库与合成配方

### 2.1 开源与精选音效库清单
| 库名 | 特点 | 授权 | 地址 / 仓库 |
| :--- | :--- | :--- | :--- |
| **uisfx** | 78 个语义化 UI 提示音、13 类交互、多种音色主题、约 12kB 零依赖运行时 | MIT (代码) / CC0 (音频) | `github.com/romainsimon/uisfx` |
| **soundcn** | 面向现代 React / Tailwind 组件生态的轻量 UI 微音效注册表 | Open Source | `github.com/kapishdima/soundcn` |
| **TypeUI Sounds** | 精选网页/App 点击、开关、轻拍微音效，附 AI 接线提示词 | Curated | `typeui.sh` |
| **Bencho UI Sounds** | 专为产品界面合成的短促触觉系音效（操作/反馈/导航/通知/进度） | Curated | `bencho.dev` |
| **JDSherbert UI SFX** | 独立开发者常用高质感 `.wav/.mp3` UI 音效包 | Free / CC | Itch.io |

### 2.2 零资源文件程序化合成配方（Flutter & Web Audio API 通用）
本项目在 `lib/design_craft/craft_sfx.dart` 中使用纯 Dart 生成 44.1kHz 16-bit 单声道 WAV 内存流，经由原生极简通道播放（iOS `AVAudioSession.ambient` 遵守静音键且不打断音乐；Android `AudioTrack MODE_STATIC` 零磁盘 I/O）。

| 语义 ID | 时长 | 波形 / 频率参数 | 听感定位 | 配对触觉反馈 |
| :--- | :--- | :--- | :--- | :--- |
| `tap` | 12ms | 920→460Hz 正弦 + `exp(-480t)` | 温润哑光微击 | `selectionClick` |
| `toggle` | 36ms | 双段 660Hz → 990Hz 正弦 | 清脆拨片切换 | `selectionClick` |
| `pop` | 48ms | 420→115Hz 指数扫频正弦 | 水滴分离气泡 | `lightImpact` |
| `morph` | 118ms | 260→540Hz 正弦 + 低通柔和空气噪声 | 胶囊/空间膨胀 | `lightImpact` |
| `swipe` | 75ms | 扫频带通滤波白噪声 + `sin(πu)` 包络 | 丝滑卡片掠过 | `selectionClick` |
| `dissolve` | 140ms | 四高频泛音簇 (1180/1520/1980/2460Hz) + 微气声 | 晶尘飘散 | `mediumImpact` |
| `success` | 280ms | C5-E5-A5 五声玻璃马林巴三和弦 | 优雅达成反馈 | `mediumImpact` |
| `warning` | 180ms | G4(392) → D4(293.66) 双低音脉冲 | 克制风险提醒 | `heavyImpact` |

### 2.3 听觉克制三原则
1. **高频静默原则**：一天点击 50+ 次的键盘输入、滚动列表、普通导航**禁止发声**。
2. **指数衰减防爆音**：人耳响度呈对数感知，所有包络必须用指数衰减且尾端做 24~128 采样点归零淡出，杜绝硬件爆音。
3. **尊重系统静音**：移动端必须使用 `.ambient` / `USAGE_ASSISTANCE_SONIFICATION`，绝不抢占用户音乐焦点，并始终提供全局一键静音开关。

---

## 三、简洁大方高端 UI 设计准则（Flighty / Tripsy / Linear 范式）

1. **温润留白 + 极细层级**：
   - 背景使用微冷白瓷 `#F7F8FB`，卡片纯白 `#FFFFFF` 配 `1px` 发丝描边 `#EAECEF` 与双层极淡环境光阴影（避免重黑阴影与粗糙灰框）。
2. **瑞士钟表级等宽数字对齐**：
   - 所有时刻（`09:45`）、时长（`45m`）、距离（`120m`）、金额（`¥520`）、评分（`4.9`）强制开启 `FontFeature.tabularFigures()`（Web: `font-variant-numeric: tabular-nums`），避免刷新时文字左右抖动。
3. **智能状态语境化（Smart States）**：
   - 学习 Flighty 的 15 个语境状态：不同阶段只暴露当前最关键信息（**规划态**看预计与重算；**出行态**突出曜石黑灵动岛 GPS 感知与当前站流光边框；**回忆态**展示双轨复盘与相册反推）。
4. **高频门控与无障碍降级（Frequency Gate & Reduced Motion）**：
   - 所有高频操作保持 `< 200ms` 利落响应；低频高价值时刻（AI 完成、切换酒店、移除撤销、打开灵感库）才释放仪式感动效。
   - 所有组件内置检测 `MediaQuery.disableAnimations`（Web: `prefers-reduced-motion: reduce`），开启时自动降级为 instant / 纯淡入淡出。
