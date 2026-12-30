The Prompt Game  ·  Windows x64 单文件版

双击 EXE，等待主菜单左下角显示「灯灵已就绪」。游戏会把运行文件解压到临时目录，启动本机服务并选择空闲端口。退出后会关闭服务并清理临时文件。无需安装 Godot、Python 或另行下载第二关模型。

前两关在本地运行。后四关支持在线模型，也可以用离线规则游玩。主菜单和暂停菜单均可打开「设置 → 在线模型」。默认接口 https://api.deepseek.com，模型 DeepSeek Flash。保存后，下一条指令将使用新配置。在线模式会把游戏指令和关卡上下文发给所选服务商，可能产生费用。

游戏不含密钥。自填的 API Key 以明文保存在当前用户的 Godot 游戏数据目录中。请勿分享 model_settings.json 文件。选择「清除并离线」并确认后将停用在线模型。

第三方组件
Godot 及第三方组件见 Godot-LICENSE.txt，Python 见 server/runtime/LICENSE.txt。
Python 依赖的发行信息保存在 server/runtime/packages。
第二关使用 BAAI/bge-small-zh-v1.5 的 Qdrant ONNX 版本。
https://huggingface.co/Qdrant/bge-small-zh-v1.5
