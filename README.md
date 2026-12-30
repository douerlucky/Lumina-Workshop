# The Prompt Game

[下载 Windows 与 macOS 版](https://github.com/douerlucky/Lumina-Workshop/releases/) · [观看 B 站实机演示](https://www.bilibili.com/video/BV1Mv2mzmEMs/)

见习点灯魔女露米娜想叫一只白天鹅过湖，灯灵却把「白天鹅」读成了「白天」和「鹅」。天亮了，一只大白鹅追着她跑了起来。

在这款俯视角像素解谜 RPG 中，玩家用中文指挥灯灵，从天鹅湖一路走到星灯节。灯灵最初只能按字典分词，后来学会理解药瓶的描述、规划花圃里的动作，最后能自己查手册、调用工具、解决点灯故障。

**Lumina's Workshop 制作组** · Lancang-hzau、douer_lucky 共同完成设计、程序、美术与测试。

## 六关与技术

| 关卡 | 玩法 | 实现 |
| --- | --- | --- |
| 月光天鹅湖 | 拼出渡湖咒语，辨别同音词 | 正向最大匹配分词、Bigram 消歧 |
| 微光炼金台 | 描述药瓶，控制火候和投药时机 | FastEmbed、BGE 中文向量、余弦相似度、指数衰减模拟记忆遗忘 |
| 野外晶石阵 | 指挥灯灵按不同条件排列晶石 | 自然语言转结构化排序规则 |
| 魔药对称花园 | 管理 6×6 花圃，保护已经开花的药草 | 范围、状态筛选与多步坐标计划 |
| 星灯藏书阁 | 在有限的记忆槽中选择可靠卷页 | 上下文工程、提示词注入防护 |
| 星灯节庆典广场 | 委托灯灵筹办庆典 | ReAct 智能体、9 个工具、执行反馈与重试 |

## 从源码启动

使用 Godot 4.8 和 Python 3.12 或 3.13。保持 `client/` 与 `server/` 在同一目录。下面的命令从项目根目录执行。

**macOS / Linux**

```sh
python3 -m venv server/.venv
server/.venv/bin/python -m pip install -r server/requirements.txt
```

**Windows PowerShell**

```powershell
py -3.13 -m venv server\.venv
server\.venv\Scripts\python.exe -m pip install -r server\requirements.txt
```

用 Godot 项目管理器导入 [client/project.godot](client/project.godot)，等待资源导入后按 F5 运行。游戏会自动查找虚拟环境并启动本地 Python 服务。主菜单出现「灯灵已就绪」后即可开始。首次导入若提示找不到像素字体，等导入完成后重新打开项目。

前两关在本地运行。第二关首次加载时会下载约 90 MB 的 `BAAI/bge-small-zh-v1.5` 模型。需要完全离线运行或打包 Windows 版本时，可先在有网络的环境下预热。激活上述虚拟环境，进入 `server/` 运行以下命令。

```sh
python -c "from stages.alchemy_table.parser import get_matcher; print(get_matcher().match('冰凉的蓝瓶')['best_id'])"
```

模型默认保存在 `server/.cache/fastembed/`。如需指定下载地址或缓存目录，可参考 [server/.env.example](server/.env.example) 中的 `HF_ENDPOINT` 和 `FASTEMBED_CACHE_DIR`。

## 操作与模型设置

- WASD 或方向键移动，按住 Shift 加速。
- E 交互或召唤灯灵，空格阅读，F 打开手账，Esc 返回或暂停。
- Q 和 R 在炼金台调节炉温，Q 在藏书阁放入卷页。输入指令后按 Enter 提交。

第 3～6 关可用离线规则体验，部分行为会简化。想启用大模型，在「设置 → 在线模型」填写兼容 Chat Completions 的地址、模型名和自己的 API Key。默认服务为 DeepSeek Flash。在线模式会向所选服务商发送指令和关卡上下文，可能产生费用。

源码不含 API Key。自填密钥以明文保存在本机游戏数据目录下的 `model_settings.json` 中，请勿分享。选择「清除并离线」并确认即可停用。开发时也可将示例复制为 `server/.env`，该文件仅供本机使用。游戏设置的显式离线选项优先于环境变量。

## 测试与打包

常用命令见 [测试说明](client/tests/README.md)。构建前准备好相应平台的工具，命令均从项目根目录执行。

- **macOS arm64**。在 Apple Silicon Mac 安装 Xcode 命令行工具，运行 `python3 tools/build_macos.py`。脚本会获取 Godot、导出模板、Python 运行时和依赖，并进行本地启动检查。输出的应用使用本机临时签名。
- **Windows x64**。先预热第二关模型，再准备 64 位 Python 3.13、Go 1.25 或以上、Godot 4.8 及匹配的 Windows 导出模板、VC 14 x64 运行库目录。在 PowerShell 中替换下例中的路径。

```powershell
py -3.13 tools/build_windows.py --godot "C:\tools\Godot.exe" --redist "C:\tools\Microsoft.VC143.CRT"
```

如有完整可信的 Windows x64 便携运行时，在 Apple Silicon Mac 上也可运行 `python3 tools/build_windows.py --runtime "/path/to/server/runtime"`。构建产物默认位于 `builds/`，不随源码分发。

## 署名与许可

本项目的原创代码由 Lancang-hzau 与 douer_lucky 共同开发，采用 [MIT 许可证](LICENSE)。分发代码时请保留版权与许可声明。美术、音乐、字体、模型等资源的来源及许可见下方清单。

第三方组件、模型和素材各自遵循原许可。游戏美术含自绘及使用 Codex ImageGen 辅助生成的作品。详细出处见 [素材清单](docs/CREDITS.md)、[Fusion Pixel 字体许可](client/assets/fonts/OFL.txt)、[音效与音乐来源](client/assets/audio/SOURCES.txt) 和 [音乐署名](client/assets/audio/bgm/ATTRIBUTION.txt)。

打包使用的组件与素材许可见 [第三方声明](docs/THIRD-PARTY-NOTICES.txt)。
