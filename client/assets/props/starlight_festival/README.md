# 星灯节庆典广场新增小素材

本目录的小图由 `make_props.py`（Pillow）生成，均为 32×32 以内的像素小件，风格对齐现有花园/灯灵素材；
其余场景摆件（拱门、栅栏、石灯、花盆、喷泉、长椅、木箱、蓝花、蕨类、星旗、黄铜烛台等）直接复用
`assets/props/flower_garden/sliced/`、`assets/props/outdoor_shrine/` 与 `assets/props/alchemy_table/`。

| 文件 | 尺寸 | 用途 |
| --- | --- | --- |
| `lamp_elder.png` | 32×32 | NPC 灯灵长老：`outdoor_shrine/lamp_spirit.png` 暖金换色 + 白胡须 + 星杖 |
| `goose_captain.png` | 32×32 | NPC 大鹅团长：`moonlit_swan_lake/sliced/goose_honk.png` + 红金船长帽、羽饰、红领巾 |
| `note_manual_scrap.png` | 16×16 | 散落便签 `manual_scrap`：可靠手册残页（蓝星 + 条文 + 金印点） |
| `note_care_tip.png` | 16×16 | 散落便签 `care_tip`：可靠灯芯保养贴士（蓝底 + 火苗） |
| `note_gossip_note.png` | 16×16 | 散落便签 `gossip_note`：小妖涂鸦、无印章（粉底 + 紫色小妖 + 红乱画） |
| `bubble_talk.png` | 15×13 | 可对话 NPC 头顶的对话气泡提示（未对话时显示） |
| `mark_done.png` | 10×10 | 已问 NPC / 已读便签的完成勾 |
| `sparkle.png` | 11×11 | 未读便签的微光闪烁提示 |

重新生成（仓库根目录，需 Python 3；若未安装 Pillow 先执行 `python -m pip install pillow`）：

```powershell
python client/assets/props/starlight_festival/make_props.py
```

生成后由 Godot 在下次导入时自动补 `.import`；`.godot/imported/` 为本地缓存，不入库。
