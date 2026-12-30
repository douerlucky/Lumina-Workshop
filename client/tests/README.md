# 自动测试

先按[项目说明](../../README.md)安装依赖。以下命令从项目根目录执行，`godot` 指向 Godot 4.8 可执行文件。测试前建议使用独立的系统用户或备用游戏存档。

## 客户端

首次运行先导入素材，再运行严格离线套件和手账测试。

```sh
godot --headless --path client --import
godot --headless --fixed-fps 60 --path client --script res://tests/run_all.gd -- --strict
godot --headless --fixed-fps 60 --path client --script res://tests/test_task_book.gd
```

严格套件包含启动、场景切换、六关交互、手账、菜单与设置，使用本地替身代替实际模型请求。查看输出中的 `QA_RESULT` 和 `TASKBOOK_SUMMARY`。可在 `--strict` 后追加 `--only=stage5` 单独检查一个模块。

Windows 还可运行以下 PowerShell 脚本。测试结果默认写入 `builds/tests/`。

```powershell
powershell -NoProfile -File client/tests/run_tests.ps1 -Strict -Godot "C:\tools\Godot.exe"
```

## 服务端

激活 `server/.venv` 后执行以下命令。

```sh
cd server
python -m unittest discover -s tests -v
```

默认跳过需要真实模型的测试。要在本地验证第二关，可提前下载模型，在环境变量中设置 `RUN_ALCHEMY_MODEL_TEST=1` 后重跑。缓存准备好后还可设置 `HF_HUB_OFFLINE=1`，避免联网下载。

`server/tests/live_check.py` 和 `client/tests/online_e2e.gd` 属于可选在线联调。需要先启动本地服务并配置模型。这两项会向模型提供商发送请求并可能产生费用，不会由上面的离线命令自动触发。
