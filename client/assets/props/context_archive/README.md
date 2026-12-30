# 第 5 关「星灯藏书阁」专属像素素材

本目录只放**小尺寸新增素材**；房间家具全部复用仓库存量素材，不新造大图：

| 素材 | 用途 |
| --- | --- |
| `glimmer_alchemy_props.png` 图集（`../alchemy_table/`） | `ivy_bookshelf`×2、`distillation_bench`（茶记角）、`crystal_drawers`、`recipe_lectern`、`scroll_barrel`×2、`brass_candles`、`lavender_pot`、`spellbooks`、`star_banner`×2、`wall_sconce`×2 |
| `workshop_interior.tres` 地板 | `Floor` TileMapLayer（`(2,0)/(3,0)` 石砖，`modulate` 压暗成靛紫书房） |
| `flower_garden/sliced/lantern_lit.png` | 星炉两侧落地灯笼（`Props/LanternLeft/Right`，暖光由 `archive_room.gd` 叠加） |
| `flower_garden/sliced/pot_flowering.png` | 茶记角小盆栽 |
| `outdoor_shrine/lamp_spirit.png` | 灯灵本体（`Objects/LampSpirit`，用 `self_modulate`/`modulate` 做青白、金、紫、红等状态染色） |
| `outdoor_shrine/star_gate_*.png` | 北侧星门（复用 `star_gate.tscn`） |

## 本目录生成物（`generate_assets.py`）

| 文件 | 尺寸 | 说明 |
| --- | --- | --- |
| `page_graph.png` | 28×28 | 星炉知识图谱：靛蓝书签 + 三元组节点图标 |
| `page_sensor.png` | 28×28 | 实时星象传感器：青色书签 + 眼睛/观测弧 |
| `page_tea.png` | 28×28 | 馆长下午茶日记：琥珀书签 + 茶杯与热气 |
| `page_old.png` | 28×28 | 百年前作废旧规：灰粉书签 + 裂开的旧石板 |
| `page_imp.png` | 28×28 | 捣蛋小妖书签：粉紫书签 + 小恶魔角与脸 |
| `star_furnace.png` | 84×86 | 星炉本体（底部锚点 `(42,86)`）；6 格能量槽的凹槽烘焙在贴图内，`archive_room.gd` 在 `(220,164)` 起每 7px 叠加发光格 |
| `ritual_circle.png` | 156×96 | 记忆阵法阵（椭圆中心即贴图中心，对应世界坐标 `(240,196)`）；5 个记忆槽位由 `archive_room.gd` 动态绘制 |
| `rune_pad.png` | 36×18 | 在架卷页下方的记忆符文垫（茶记角在茶台上，不画垫） |
| `glow_soft.png` | 64×64 | 通用柔光晕（星炉核心、卷页、灯笼、灯灵、手账光效） |

重新生成（仓库根目录，需 Python 3；若未安装 Pillow 先执行 `python -m pip install pillow`）：

```powershell
python client/assets/props/context_archive/generate_assets.py
```

脚本只依赖 Pillow，全部素材透明底 RGBA、无抗锯齿手绘像素，颜色与 `archive_memory.gd` 中 `PAGES[key]["color"]` 一致。
生成后由 Godot 自动产生 `.import`（已随仓库保留）。

## 卷页 / 记忆槽坐标（单一事实源：`client/scenes/stages/context_archive/archive_memory.gd`）

- `PAGES[key]["stand"]` / `["stand_visual"]`：书架/茶台/观测台上的交互点与悬浮显示中心。
- `PAGES[key]["slot"]` / `["slot_visual"]`：围绕记忆阵的 5 个固定记忆槽交互点与挂载后的悬浮显示中心。
- `RUNE = (240,196)`：施法阵交互点；`RUNE_RADIUS = 28`、`SLOT_RADIUS = 24`、`PAGE_RADIUS = 28`。
- 设计保证：任意记忆槽到 `RUNE` 的距离 > `RUNE_RADIUS + SLOT_RADIUS`（实际 ≥54.2），
  所以「E 取回卷页」与「E 召唤灯灵」的判定区不重叠；`validate_layout()` 会在无头测试里自检。
