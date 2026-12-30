# 素材与资源授权记录 (CREDITS)

> 所有进入正式工程的图像、字体、音效与音乐，均在此登记来源、作者与许可证条款。全局 UI 字体、主菜单背景、关卡 BGM 与交互音效均见下表。

| 类别 | 资源名称 / 文件路径 | 来源 / 作者 | 授权协议 | 是否允许课程/后续参赛使用 | 备注 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| 角色 | `client/assets/characters/lumina/` | 项目自有露米娜设定，使用 Codex ImageGen 生成 | AI 生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 四向行走图集为 64×96 px 每帧，另有 128×160 px 对话立绘 |
| 分层地形 | `client/assets/tilesets/shared/outdoor/shrine_grass_16.png`、`shrine_soil_16.png` | 使用 Codex ImageGen 生成地表纹理，按边角规则生成透明遮罩并排成图集 | AI 生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 16×16 px 每格，草地和土路各含 47 种边角组合和 5 个变体 |
| 场景道具 | `client/assets/props/outdoor_shrine/` | 项目野外石阵效果图，使用 Codex ImageGen 生成 | AI 生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 石阵、晶石、灯灵和自然装饰均为独立透明 PNG |
| 药草图集 | `client/assets/props/flower_garden/herb_growth.png` | 参考项目药草园概念图和星蓝花素材，使用 Codex ImageGen 生成并整理为原生像素 | AI 生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 3 列 × 5 行，16×24 px 每格，含四种药草的三个生长状态和三种杂草 |
| 药草园地形 | `client/assets/tilesets/flower_garden/flower_garden_16.png`、`flower_garden_terrain.tres` | 参考项目药草园概念，使用 Codex ImageGen 生成材质样块并按连接规则绘制、组装 | AI 辅助生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 44 个 16×16 px 瓦片，含干湿耕地、石砌水渠、花坛石边和地面变体 |
| 药草园道具 | `client/assets/props/flower_garden/garden_props.png` | 参考项目药草园概念，使用 Codex ImageGen 生成道具并整理为原生像素，按 16 px 网格绘制围栏 | AI 辅助生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 25 件道具和围栏部件，裁切区域和锚点见同目录 `garden_props.atlas.json` |
| 月光天鹅湖道具与生物 | `client/assets/props/moonlit_swan_lake/swan_lake_props.png` | 参考项目月光天鹅湖概念图，使用 Codex ImageGen 生成并整理为原生像素 | AI 辅助生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 15 帧，裁切区域和锚点见同目录 `swan_lake_props.atlas.json` |
| 月光天鹅湖水面 | `client/assets/tilesets/swan_lake/swan_lake_water_16.png`、`swan_lake_water_16.tres` | 从项目月光天鹅湖概念图取色，按原生像素网格绘制 | AI 辅助绘制，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 4 块 16×16 px 瓦片可在横纵方向混拼 |
| 室内瓦片 | `client/assets/tilesets/shared/indoor/workshop_interior.png` | 根据项目室内工坊提示词使用 Codex ImageGen 生成 | AI 生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 木地板、石地、墙、门、地毯及装饰，16×16 px 每格 |
| 微光炼金台道具 | `client/assets/props/alchemy_table/glimmer_alchemy_props.png`、`glimmer_alchemy_props.atlas.json` | 参考项目炼金台效果图，使用 Codex ImageGen 生成并整理为原生像素 | AI 辅助生成，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 19 件道具（坩埚、药柜、书架、工作台、烛台、药瓶等），裁切区域与锚点见 atlas；`tilesets/glimmer_alchemy_16.png` 为同批生成的室内砖墙/地毯 TileSet |
| 天鹅湖小鸟图集 | `client/assets/props/moonlit_swan_lake/swan_sheet*.png`、`goose_sheet*.png`、`process_bird_sheets.py` | 在项目天鹅湖素材基础上整理、重采样与动画帧切分 | AI 辅助整理，按课程或活动规则披露 | 课程提交与后续参赛按对应规则复核 | 供 `AnimatedSprite2D` 使用的游动/振翅/追人帧；原 `swan_lake_props.png` 行保持有效 |
| 星灯藏书阁新增道具 | `client/assets/props/context_archive/`（`page_*.png`、`star_furnace.png`、`ritual_circle.png`、`rune_pad.png`、`glow_soft.png`） | 项目自绘，使用 `generate_assets.py`（Pillow）按原生像素网格生成 | 项目自有，随工程分发 | 课程提交与后续参赛可用 | 5 卷卷页、星炉、记忆阵与柔光；其余书架/烛台/药柜等复用炼金台图集与花园灯笼素材 |
| 星灯节庆典广场新增素材 | `client/assets/props/starlight_festival/`（`lamp_elder.png`、`goose_captain.png`、`note_*.png`、`bubble_talk.png`、`mark_done.png`、`sparkle.png`、`make_props.py`、`README.md`） | 项目自绘/改色：灯灵长老由 `outdoor_shrine/lamp_spirit.png` 暖金换色改造，大鹅船长由 `moonlit_swan_lake/sliced/goose_honk.png` 加帽与领巾，其余为 Pillow 绘制 | 项目自有（部分基于项目既有 AI 素材改色），随工程分发 | 课程提交与后续参赛按对应规则复核 | 详见该目录 README；拱门、栅栏、石灯、花盆、喷泉、长椅、木箱、星旗与烛台等复用既有素材 |
| 全局 UI 字体 | `client/assets/fonts/fusion-pixel-12px-proportional-zh_hans.ttf` | Fusion Pixel 12px 简体中文比例字体（TakWolf）；上游：<https://github.com/TakWolf/fusion-pixel-font> | **SIL Open Font License 1.1**（<https://openfontlicense.org>；OFL 全文：`client/assets/fonts/OFL.txt`） | 可随工程与课程/参赛作品使用、嵌入与再分发；保留版权与许可声明，不单独出售字体 | 通过 `client/project.godot` 的 `gui/theme/custom_font` 设为全局 UI 字体；标题、按钮、手账、关卡面板与主菜单/设置/制作人共用 |
| 界面与手账 | `client/scenes/ui/main_menu.*`、`menu_backdrop.gd`、`menu_style.gd`、`settings_panel.gd`、`credits_panel.gd`、`task_book.*`、`lamp_panel` / `stele_panel` / `word_tile_panel`；`client/scripts/task_book.gd`、`game_settings.gd` | 项目自写 Godot 主题、UI 与程序化绘制代码（不使用外部 UI 贴图） | 项目自有 | 课程提交与后续参赛可用 | 深色半透明圆角玻璃 + 暖金描边；字体使用 Fusion Pixel 12px（见上）；主菜单背景为程序化绘制并复用既有贴图，无新增图片素材 |
| 主菜单背景 | `client/scenes/ui/menu_backdrop.gd` | 项目自写程序化绘制（480×270 逻辑画布）；复用既有素材：露米娜立绘、灯灵、天鹅、芦苇与睡莲共 7 张贴图 | 项目自有 + 复用上表既有授权素材 | 课程提交与后续参赛按对应规则复核 | 无新增图片素材；固定 seed 可复现；月亮/星空/河灯/栈道/流萤等均为自绘代码 |
| 关卡背景音乐 | `client/assets/audio/bgm/`（`lvl_0_the_tutorial.ogg`、`lvl_2_the_village.ogg`、`lvl_3_the_grassland.ogg`） | Indie Meditations — **YannZ (Yanni Ziangos)**（<https://opengameart.org/content/indie-meditations-free-music-pack>） | **CC BY 4.0**（<https://creativecommons.org/licenses/by/4.0/>） | 可随工程与课程/参赛作品使用与再分发；需保留作者署名与协议说明 | 已在 `client/assets/audio/bgm/ATTRIBUTION.txt`、`license_cc_by_4.0.txt` 及游戏内「制作人团队」页署名 |
| RPG 交互音效 | `client/assets/audio/sfx/`（`book_*.ogg`、`creature_slime_*.ogg`、`item_*.ogg`、`lock_*.ogg`、`metal_*.ogg`、`spell_*.ogg`、`stones_01.ogg`、`wood_*.ogg` 共 26 个） | 80 CC0 RPG SFX — **rubberduck**（OpenGameArt） | **CC0 1.0 Public Domain** | 完全免费商用/课程/参赛使用 | 精选自原包并剔除暗黑风格文件；详见 `client/assets/audio/SOURCES.txt` |
| 药瓶交互音效 | `client/assets/audio/sfx/`（`bottle-open-01..03.wav`、`bottle-shake-02/05/06.wav` 共 6 个） | Bottle and Drink Sounds — **qubodup**（OpenGameArt） | **CC0 1.0 Public Domain** | 完全免费商用/课程/参赛使用 | 用于第 1 关浇水、第 2 关拔塞摇瓶、第 4 关洒水；详见 `client/assets/audio/SOURCES.txt` |

Godot 农场课程素材用于核对瓦片尺寸、图集排布、地形邻接规则和角色帧框尺寸。工程贴图使用项目生成的原图。

**字体授权说明**：`client/assets/fonts/fusion-pixel-12px-proportional-zh_hans.ttf` 为开源像素字体 Fusion Pixel 12px（简体中文比例字形），作者 TakWolf，采用 SIL Open Font License 1.1 授权（保留字体名 “Fusion Pixel”）。工程随仓库分发字体文件与 Godot `.import` 元数据，不单独售卖字体；主菜单「制作人团队」页面已列出字体与授权，完整素材清单以本文件为准。其余图像素材的授权与使用范围见上表对应行。
