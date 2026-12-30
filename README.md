# ikuai4-plugins-rrall

rrall 自有爱快 4（iKuaiPatch 插件框架）插件源。

软件源地址（爱快后台 → 扩展服务 → 插件市场 → 软件源管理 → 添加）：

```
https://rrall1985.github.io/ikuai4-plugins-rrall
```

## 插件

| 插件 | 说明 |
|---|---|
| ttyd | 网页终端（官方静态二进制 1.7.7），只绑 LAN、必须设密码，默认端口 7681 |
| lucky | Lucky 万吉 3.5.0，管理端口 16601 |
| adguard | AdGuard Home v1.0.3，管理页 3000（只绑 LAN）；DNS 端口向导里避开 53 冲突 |
| frpc | frp 客户端 0.73.0，TOML 配置文本编辑 |
| frps | frp 服务端 0.73.0，默认 7000，TOML 配置文本编辑，务必改 token |
| smartdns | SmartDNS Release48.5，默认 LAN 6053，配置文本编辑 |

## 结构

- `plugins/<name>/html/metadata.json` 插件元数据（name/alias/version/build/compatibility 等）
- `plugins/<name>/html/index.html` 管理页，`logo.png` 图标
- `plugins/<name>/install.sh` 框架以 `new|upgrade|boot` 调用；`uninstall.sh` 删除时调用
- `plugins/<name>/script/service.sh` 后端，install 时注册为 `plugin_<name>`（Action/call）
- `plugins/<name>/binary.json` 可选：构建时下载并校验 sha256 的上游二进制（不入库）
- `build.py` 纯标准库打包：生成 `ipk/*.ipk`、`plugins.json`、`img.tar.gz`

ipk 命名与框架 `plugin_pgstore.sh` 约定一致：
`plugin-<name>-<arch>-v<version>-Build<build>.ipk`（compatibility 含 `all` 时无 arch 段）。
图标包 `img.tar.gz` 内为 `<name>.png`（框架解到 `img/<repo_id>/`）。

## 构建与发布

本地：`python3 build.py --out build`

发布到 GitHub Pages（二选一）：

1. **CI（推荐）**：把 `.github/workflows/build.yml` 通过 GitHub 网页加进仓库，
   之后每次 push main 自动构建并发布 gh-pages 分支；
   仓库 Settings → Pages 选 Deploy from a branch → `gh-pages` / `(root)`。
2. **手动**：本地构建后把产物推到 gh-pages 分支：
   `python3 build.py --out /tmp/ghpages`，在该目录 `git init -b gh-pages` 后强推。

注意：插件 install.sh 以 root 执行，本源只放自己审计过的插件，不放敏感信息。
