# ikuai4-plugins-rrall

rrall 自有爱快 4（iKuaiPatch 插件框架）插件源。

软件源地址（爱快后台 → 扩展服务 → 插件市场 → 软件源管理 → 添加）：

```
https://rrall1985.github.io/ikuai4-plugins-rrall
```

## 文档

- [使用文档](docs/README.md)：安装源（GitHub Pages / jsDelivr / 飞牛镜像）、镜像与公网转发/Lucky 反代说明
- [插件清单](docs/plugins.md)：59 个插件按批次/类别、默认端口与注意事项
- [FAQ](docs/faq.md)：图标不显示、更新按钮、9090 面板、53 冲突、dae/honk 内核限制、国内访问慢
- [更新日志](CHANGELOG.md)

## 插件

| 插件 | 说明 |
|---|---|
| ttyd | 网页终端（官方静态二进制 1.7.7），只绑 LAN、必须设密码，默认端口 7681 |
| lucky | Lucky 万吉（wanji 非 Docker 版，安装时拉官方最新），管理端口 16601 |
| adguard | AdGuard Home v1.0.3，管理页 3000（只绑 LAN）；DNS 端口向导里避开 53 冲突 |
| frpc | frp 客户端 0.73.0，TOML 配置文本编辑 |
| frps | frp 服务端 0.73.0，默认 7000，TOML 配置文本编辑，务必改 token |
| smartdns | SmartDNS Release48.5，默认 LAN 6053，配置文本编辑 |
| clash | mihomo 1.19.36，7890/9090，YAML 配置文本编辑，面板 UI 三选一（zashboard/MetaCubeXD/yacd-meta） |
| openclash | mihomo 核心 + 可选 iptables TPROXY 透明代理（默认关），面板 UI 三选一 |
| tailscale | Tailscale 1.106.6，Auth Key 登录组网 |
| zerotier | ZeroTier 1.16.1（自带 glibc 库），Network ID 组网 |
| wireguard | WireGuard 服务端+客户端，peer 管理+二维码，默认关 |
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
| ikuaimcp | MCP 服务（自实现 bash+socat），LAN 18088 必须设令牌，POST /mcp JSON-RPC MCP + GET /status，只读工具 11 个（含 dhcp_leases/arp_table/iface_traffic/dns_status/firewall_rules），写操作默认关需 confirm=true |
| tailcat | Tailcat 0.8.0，暴露本地端口，地址即凭证 |
| syslog | 日志 UDP 推送（自实现） |
| pppoe_scan | PPPoE 扫描（系统 pppoe-discovery） |
| vidblock | 视频域名拦截（自实现 iptables） |
| vlmcsd | KMS 服务 svn1113，1688，仅自有设备测试 |
| ddnsgo | DDNS-GO v7.0.2，19876 只绑 LAN |
| mosdns | MosDNS v5.3.4，DNS 6054 |
| wol | 网络唤醒面板（自实现），18081 需 token；企业微信机器人 webhook + 巴法云 MQTT 远程唤醒入口默认关 |
| speedtest | 定时测速记录（自实现） |
| traffic | 流量统计（自实现，非按域名） |
| substore | Sub-Store 订阅管理（后端 2.46.2+前端 2.35.1+Node musl），3001 只绑 LAN，后端路径令牌必填 |
| passwall | PassWall 分流（自研表单版 sing-box，非 LuCI 原版），7894/9094，手动节点或 Sub-Store 订阅，透明代理/ACL 默认关，在线自定义规则 |
| shellcrash | ShellCrash 中心部署（自研表单版 mihomo），17890/19999，TPROXY/Redir/TUN 默认关，订阅经本地 substore 转换，规则预设 MetaCubeX/DustinWin/ACL4SSR/Loyalsoldier + 在线自定义规则 |
| acl4ssr | ACL4SSR 规则集：多家规则对比选型，生成 mihomo/sing-box 规则片段并校验直链，支持在线自定义规则编辑 |
| acme | 证书管理 lego 5.10.3，DNS-01/HTTP-01 |
| alist | AList v3.70.0，5244 只绑 LAN |
| dockerpanel | Docker 简易面板（自实现），18082 需 token |
| backup | 定时备份配置（自实现） |
| dae | dae 2.1.3 实验性，官方需内核 5.17+，爱快 5.10 大概率跑不了 |
| upslink | UPS 联动（自实现），18083 需 token，断电停插件/通知默认关 |
| fnoslink | 飞牛联动（自实现，只探测连通性），18084 需 token |
| notify | 通知中心（自实现，Bark/企业微信/Telegram），18085 需 token，守护默认不启动 |
| logcenter | 日志中心（自实现，只读），18086 需 token |
| wanselect | 多WAN测速选线（自实现），18087 需 token，自动切路由默认关 |
| ipv6multi | IPv6多线（自实现）：多WAN/多拨前缀探测、LAN多前缀SLAAC(内置radvd)、源前缀策略路由，负载/主备/按设备，表单选择配置，默认关 |
| singbox | sing-box 1.14.12 官方，7891/9091，面板 UI 三选一 |
| homeproxy | HomeProxy 分流面板（自实现 mihomo），7892/9092，面板 UI 三选一 |
| adguard_rules | AdGuard 规则源管理（自实现），合并去重+可选推送 AGH |
| family | 家庭上网管理（自实现 iptables/tc），默认不启动 |
| guestqr | 访客 WiFi 二维码（自实现，管理页生成） |
| honk | honk v0.1.0-beta.8 实验性，TC 需 6.12+，默认 TUN 示例 |
| bypass_sync | 分流规则同步（自实现，借 ikuai-bypass 思路未抄 AGPL 代码），IP/域名列表校验分片，默认 dry-run 只预览，apply 才写自定义运营商/域名分流且只动自有标记规则 |
| halink | Home Assistant 接入（自实现，只读上报），MQTT Discovery 自动建实体 + LAN 18089 /state JSON，默认关需令牌 |

## 结构

- `plugins/<name>/html/metadata.json` 插件元数据（name/alias/version/build/compatibility 等）
- `plugins/<name>/html/index.html` 管理页，`logo.png` 图标
- `plugins/<name>/install.sh` 框架以 `new|upgrade|boot` 调用；`uninstall.sh` 删除时调用
- `plugins/<name>/script/service.sh` 后端，install 时注册为 `plugin_<name>`（Action/call）
- `plugins/<name>/binary.json` 可选：下载并校验 sha256 的上游二进制（不入库）；条目加 `"install_time": true` 表示大二进制不打包、安装时下载（见下节）
- `shared/fetch-binary.sh` 安装时下载器（build.py 复制进大包插件的 ipk，并按 binary.json 生成 `script/download-manifest.sh`）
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

## 大包拆分（安装时下载）

ipk 超过约 20MB 时 jsDelivr CDN 镜像无法分发（Cloudflare Pages 单文件上限
25MB）。实测超限的 7 个插件（alist、tailscale、honk、clash、openclash、
singbox、homeproxy）已拆分：核心二进制不进 ipk（ipk 本体降到 7.3MB 以下，
带三套面板 UI 的 clash/openclash/singbox/homeproxy 约 7.28MB），
安装/升级时由 `script/fetch-binary.sh` 按
binary.json 里钉死的版本下载并校验 sha256，全部校验+解压成功后才落盘；
任一步失败安装报错回滚、不留残文件、不注册插件。开机（boot）不下载：
二进制缺失时只记日志、不自启，联网后重新安装/升级即可。

下载顺序：

1. **局域网镜像缓存**：`http://192.168.2.3:18080/mirror/<sha256>/<上游文件名>`
   （192.168.2.3 是 rrall 的飞牛镜像机；路径以文件 sha256 分目录，内容寻址、
   不怕同名不同版，clash/openclash/homeproxy 共用同一份 mihomo 缓存）。
   别的环境可用环境变量 `IKUAI_PLUGIN_MIRROR` 指向自己的镜像根
   （如 `IKUAI_PLUGIN_MIRROR=http://你的镜像机:18080/mirror`），
   设为空字符串则跳过镜像、直连上游。
2. **上游官方 URL**（binary.json 的 `url`）兜底。国内直连 GitHub 等上游
   可能较慢甚至超时，失败后检查网络重新安装即可；镜像文件 sha256
   对不上时会自动改走上游，不会用坏文件。

给镜像机填充缓存（在能访问上游的机器上构建时加 `--mirror`，产物里会多出
`mirror/<sha256>/<文件名>`，把整个产物目录同步到镜像机即可，镜像根与软件源
根同目录、互不冲突）：

```bash
python3 build.py --out build --mirror
```

### 离线完整包

没有网络、或不想安装时下载时，本地构建完整包（大二进制打包进 ipk，
安装时凭包内戳记自动跳过下载；包体回到 20MB 以上，只能走主源/镜像/本地
安装，不能靠 jsDelivr）：

```bash
python3 build.py --out build-offline --offline            # 全部插件
python3 build.py --out build-offline --offline --only alist,clash   # 只打指定插件
```

`--only` 只用于本地验证/离线打包，生成的 plugins.json 只含所选插件，
不要拿去发布软件源。下载器逻辑的本地模拟测试：`bash tests/fetch-binary-test.sh`。

## 图标来源

以下插件图标取自上游官方 GitHub 组织/项目头像（商标归各自项目所有，仅作插件识别）：
adguard（AdguardTeam）、clash/openclash（MetaCubeX，openclash 加橙色角标区分）、
easytier（EasyTier）、lucky（gdy666）、smartdns（smartdns）、socks5（go-gost）、
tailscale（tailscale）、zerotier（zerotier）。
其余插件（ddnstod、extapi、fakesip、frpc、frps、linkease、msd_lite、npc、nps、
openp2p、pppoe_scan、socat、syslog、tailcat、ttyd、upsnap、vidblock、vlmcsd、
vnt、vnts）无合适官方图标，为本源自绘同风格图标。

## 免责声明

本项目为个人学习研究用途，与爱快（iKuai）官方无关，未获官方授权或背书。所有插件基于公开上游开源项目打包，版权归原作者。使用者自行承担安装、使用风险，包括但不限于设备故障、数据丢失、网络中断；作者不对任何直接或间接损失负责。请勿用于商业用途，遵守当地法律法规及相关软件许可协议。商标归其权利人所有。
