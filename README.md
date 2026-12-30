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
| clash | mihomo 1.19.36，7890/9090，YAML 配置文本编辑 |
| openclash | mihomo 核心 + 可选 iptables TPROXY 透明代理（默认关） |
| tailscale | Tailscale 1.106.6，Auth Key 登录组网 |
| zerotier | ZeroTier 1.16.1（自带 glibc 库），Network ID 组网 |
| easytier | EasyTier 2.7.2，TOML 配置文本编辑 |
| ddnstod | DDNSTO 3.0.5（闭源官方二进制），令牌 Token 远程访问 |
| linkease | 易有云 1.7.5（闭源官方二进制），管理页 8897 |
| npc | NPS 客户端 0.26.10，服务端地址+vkey |
| nps | NPS 服务端 0.26.10，Web 18080/桥接 8024，务必改密码 |
| vnt | VNT 客户端 vnt2 2.0.13，服务器+网络编号组网 |
| vnts | VNTS 服务端 vnts2 2.0.9，服务 29872/Web 29871，TOML 配置 |
| openp2p | OpenP2P 3.25.11，节点名+Token，共享带宽默认 0 |

| socks5 | SK5代理（gost 3.3.3 实现 SOCKS5 服务端），LAN 1080，必须设用户名密码 |
| upsnap | UpSnap 5.7.7 网络唤醒，LAN 8090 |
| msd_lite | 组播转 HTTP（系统 udpxy 实现），LAN 4022 |
| fakesip | FakeSIP 0.9.1，NFQUEUE 伪装（内核支持未真机验证） |
| socat | TCP 端口转发（系统 socat），目标支持 IPv6 |
| extapi | 扩展 API（自实现只读状态接口），LAN 18099，必须设令牌 |
| tailcat | Tailcat 0.8.0，暴露本地端口，地址即凭证 |
| syslog | 日志 UDP 推送（自实现） |
| pppoe_scan | PPPoE 扫描（系统 pppoe-discovery） |
| vidblock | 视频域名拦截（自实现 iptables） |
| vlmcsd | KMS 服务 svn1113，1688，仅自有设备测试 |
| ddnsgo | DDNS-GO v7.0.2，19876 只绑 LAN |
| mosdns | MosDNS v5.3.4，DNS 6054 |
| wol | 网络唤醒面板（自实现），18081 需 token |
| speedtest | 定时测速记录（自实现） |
| traffic | 流量统计（自实现，非按域名） |
| subconverter | 订阅转换 v0.9.0，25500 只绑 LAN |
| acme | 证书管理 lego 5.10.3，DNS-01/HTTP-01 |
| alist | AList v3.70.0，5244 只绑 LAN |
| dockerpanel | Docker 简易面板（自实现），18082 需 token |
| backup | 定时备份配置（自实现） |
| dae | dae 2.1.3 实验性，官方需内核 5.17+，爱快 5.10 大概率跑不了 |
| honk | honk v0.1.0-beta.8 实验性，TC 需 6.12+，默认 TUN 示例 |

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

## 图标来源

以下插件图标取自上游官方 GitHub 组织/项目头像（商标归各自项目所有，仅作插件识别）：
adguard（AdguardTeam）、clash/openclash（MetaCubeX，openclash 加橙色角标区分）、
easytier（EasyTier）、lucky（gdy666）、smartdns（smartdns）、socks5（go-gost）、
tailscale（tailscale）、zerotier（zerotier）。
其余插件（ddnstod、extapi、fakesip、frpc、frps、linkease、msd_lite、npc、nps、
openp2p、pppoe_scan、socat、syslog、tailcat、ttyd、upsnap、vidblock、vlmcsd、
vnt、vnts）无合适官方图标，为本源自绘同风格图标。
