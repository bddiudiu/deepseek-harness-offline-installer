# DeepSeek Harness 一键离线安装包

[English](README.md)

本项目为 DeepSeek 官方
[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)（命令名
`dsh`）制作可复现的一键离线安装包。打包方式遵循官方 npm 启动契约，把完整运行依赖、
pnpm 和便携 Node.js 一起封装；终端用户无需预装 Node.js、pnpm 或 Git，安装过程也不访问
npm、GitHub。

本安装器项目与 DeepSeek AI 独立。DeepSeek Harness 目前仍是 developer preview，官方
明确提示可能发生不兼容变更。本版本固定为：

- `@deepseek-ai/dsh@0.1.2-alpha.2`
- 上游标签 `dsh-v0.1.2-alpha.2`
- 上游提交 `0a53fb55bea101816fa226bb964ae2bed71c343b`
- Node.js `24.20.0`
- pnpm `11.7.0`

## 安装包包含什么

- 官方 `@deepseek-ai/dsh` 与 `package-lock.json` 锁定的生产依赖闭包；
- 经过 nodejs.org 官方 SHA-256 校验的便携 Node.js；
- 仅在私有运行环境 PATH 中生效的 pnpm，支持后续使用 `dsh plugin`；安装在线插件时仍然
  需要网络，但 Harness 本体的安装完全离线；
- 安装、启动、停止、修复、卸载和验证脚本；
- 与固定上游提交一致的 `LICENSE`、`SAFETY.md`、`THIRD_PARTY_NOTICES.md`。

## Windows x64 安装

解压 `deepseek-harness-offline-installer-win-x64.zip`，双击或在 CMD 中运行：

```cmd
install.cmd
```

默认安装位置：

- 运行时：`C:\Program Files\StarSoftComm\ZhanClaw\Deepseek`
- Harness 数据：`C:\ProgramData\SSC\Deepseek`

默认安装需要管理员权限。直接运行 `install.cmd` 时会请求 UAC 提权；安装器把运行时写入
`Program Files`，为本机标准 Users 组授予 Harness 数据目录的修改权限，并且只把自己的
`bin` 目录加入发起安装用户的 `Path`。安装完成会校验 `dsh --version`，并启动
`http://127.0.0.1:3080`。修复或升级已有安装时会继续使用安装状态中记录的原目录。

便携模式不会修改用户环境变量或 `Path`，运行时、启动器和 `.dsh` 数据都留在解压目录：

```cmd
install.cmd -Portable
```

常用入口：

```cmd
launch.cmd
shutdown.cmd
verify.cmd
repair.cmd
uninstall.cmd
```

普通卸载只删除安装器运行时，保留 `DSH_HOME` 中的配置、凭据、会话和日志。只有明确需要清除
用户数据时才运行：

```cmd
uninstall.cmd -RemoveHome
```

可选环境变量：

- `DSH_INSTALL_HOME`：自定义运行时目录；
- `DSH_HOME`：自定义 Harness 用户数据目录；
- `DSH_PORTABLE_MODE=1`：启用便携模式；
- `DSH_NO_START=1`：安装后不自动启动；
- `DSH_NO_PAUSE=1`：脚本结束时不等待按键；
- `DSH_UNINSTALL_REMOVE_HOME=1`：卸载时同时删除用户数据。

### 环境变量与静默安装

不需要目录选择窗口。安装器只通过环境变量接收自定义目录；两个目录必须彼此独立，不能
相同或互相嵌套：

```cmd
set "DSH_INSTALL_HOME=D:\Apps\DeepSeek Harness"
set "DSH_HOME=D:\Data\DeepSeek Harness"
install-silent.cmd -StatusFile "D:\Logs\dsh-install.json" -LogFile "D:\Logs\dsh-install.log"
```

`install-silent.cmd` 不要求输入、不暂停、不打开浏览器、不弹出 UAC，并且默认不启动
Harness。使用上述默认目录时，必须从已提升为管理员的 CMD、PowerShell 或部署系统中调用；
权限不足会写入失败状态并返回非 `0`。若两个自定义目录都可由当前用户写入，则不要求提升。
返回码为 `0` 表示安装成功，非 `0` 表示失败。可选参数：

- `-NoPath`：不修改当前用户 `Path`；
- `-Portable`：启用便携模式；
- `-StatusFile <路径>`：原子写入机器可读的 `running`、`succeeded` 或 `failed` 状态 JSON；
- `-LogFile <路径>`：保存完整安装日志；若只指定状态文件，日志默认使用同名 `.log`。

静默安装完成后，如需启动服务但仍不打开浏览器，可运行 `launch.cmd -NoOpen`。非便携安装
成功后会把最终的 `DSH_INSTALL_HOME` 和 `DSH_HOME` 写入当前用户环境变量；修复或升级时，
显式设置的进程环境变量优先于上一次安装状态。

## macOS / Linux 安装

解压对应平台包后运行：

```sh
./install.sh
```

默认运行时目录为 `${XDG_DATA_HOME:-$HOME/.local/share}/deepseek-harness`，用户数据仍为
`${DSH_HOME:-$HOME/.dsh}`。若 `$HOME/.local/bin/dsh` 没有被普通文件占用，安装器会创建
指向私有运行时的软链接，但不会编辑 `.zshrc`、`.bashrc` 等启动文件。

```sh
./install.sh --portable
./launch.sh
./shutdown.sh
./verify.sh
./repair.sh
./uninstall.sh
```

## 配置模型

打开 Web UI，进入 **Settings → Models** 配置 DeepSeek 或其他模型。安装器不会索取、读取、
打印或保存 API Key。通过 UI 保存的密钥由 Harness 写入 `$DSH_HOME/.credentials.yaml`，
设置文件只保留凭据引用。

部署环境也可以设置：

```text
DEEPSEEK_API_KEY=sk-...
DEEPSEEK_BASE_URL=https://api.deepseek.com
```

参考 `templates/dsh.env.example`。不要把真实密钥写进安装包或提交到 Git。

## 构建

依赖锁文件已提交。由于运行依赖包含原生模块，必须在与目标一致的操作系统和 CPU 架构上
准备 npm 依赖：

```sh
python3 packaging/build_bundle.py \
  --platform mac-arm64 \
  --upstream-source /path/to/deepseek-harness \
  --output dist
```

支持 `win-x64`、`linux-x64`、`mac-x64`、`mac-arm64`。当前 GitHub Actions 首先发布
Windows x64；其余目标共用同一套原生 runner 构建约束。

手动运行 `Build DeepSeek Harness Offline Installer` workflow 会在构建和烟测通过后自动：

1. 创建 `v<DeepSeek Harness 版本>-<Actions 运行编号>` GitHub Release，并附加 ZIP 与 SHA-256；
2. 上传同一组文件到
   `${ALIYUN_OSS_PREFIX:-deepseek-harness}/<版本>-<运行编号>/`；
3. 更新 `${ALIYUN_OSS_PREFIX:-deepseek-harness}/latest.json`，其中包含最新 Windows ZIP 和
   SHA-256 的公网地址。

OSS 发布需要仓库 Secrets：`ALIYUN_OSS_BUCKET`、`ALIYUN_OSS_ENDPOINT`、
`ALIYUN_OSS_ACCESS_KEY_ID`、`ALIYUN_OSS_ACCESS_KEY_SECRET`、
`ALIYUN_OSS_PUBLIC_BASE_URL`。可选仓库变量 `ALIYUN_OSS_PREFIX` 用于覆盖默认前缀。

升级上游版本时必须一起复核 Harness release、安全说明、许可证、Node 引擎、原生依赖和
迁移说明，然后同步修改 `packaging/manifest.py` 与
`runtime-package/package.json`，再运行：

```sh
python3 packaging/update_runtime_lock.py
```

## 安全边界

DeepSeek Harness 可以执行模型生成的代码和命令、加载插件，并访问进程可见的文件、网络、
凭据和其他进程。沙箱、审批和权限控制只能降低风险，不能提供绝对隔离。对不可信任务应当
使用最小权限、备份、虚拟机或一次性环境，并在执行前检查插件与命令。安装包内会携带官方
完整 `SAFETY.md`。

Web UI 默认只监听本机回环地址。安装器不会开放局域网/公网访问，不创建系统服务或开机
启动项，也不修改防火墙。
