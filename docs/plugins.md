# 插件清单（59 个）

按发布批次分组，类别、默认端口与注意事项整理自各插件 `plugins/*/html/metadata.json`。通用规则：多数插件默认不自动启动，先填配置保存再启动；只绑 LAN 的管理端口不要转发到公网；服务端类插件监听所有网卡，务必改默认密码/令牌。安装源见[使用文档](README.md)。

## 第 1 批：基础工具与常用服务

| 插件 | 类别 | 默认端口 | 说明与注意事项 |
|---|---|---|---|
| ttyd（Ttyd终端） | 终端 | 7681 | 网页终端（官方静态二进制 1.7.7），浏览器打开 root ash。只绑 LAN、必须设访问密码 |
| lucky（Lucky 万吉） | 综合工具 | 16601（管理） | DDNS、端口转发、反向代理、STUN、ACME、WOL 等（3.5.0）。监听所有网卡，首次登录改默认密码，管理端口勿转发公网 |
| adguard（AdGuard Home） | DNS 过滤 | 3000（管理，只绑 LAN） | DNS 广告过滤（v1.0.3）。首次向导 DNS 端口默认 53 会与爱快自带 DNS 冲突，改 5353 等空闲端口，或先停爱快 DNS 再用 53 |
| frpc（frp 客户端） | 内网穿透 | 按配置 | frp 客户端 0.73.0，TOML 配置文本编辑；默认是占位示例，改成自己的 frps 地址和代理规则 |
| frps（frp 服务端） | 内网穿透 | 7000 | frp 服务端 0.73.0，TOML 配置。监听所有网卡，务必设 `auth.token` 并注意防火墙 |
| smartdns（SmartDNS） | DNS | 6053（LAN） | 本地 DNS 加速/分流（Release48.5），配置文本编辑；把客户端或爱快上游 DNS 指向 `LAN地址:6053` |
| clash（Clash / mihomo） | 代理 | 7890（混合）、9090（面板） | mihomo 1.19.36，YAML 配置保存自动校验，DNS 默认 1053 避开爱快 DNS。面板内置 zashboard/MetaCubeXD/yacd-meta 三选一（管理页下拉切换，默认 zashboard），访问 `http://LAN地址:9090/ui`，建议设 secret、勿转发公网 |

## 第 2 批：穿透与组网（服务端/客户端）

| 插件 | 类别 | 默认端口 | 说明与注意事项 |
|---|---|---|---|
| ddnstod（DDNSTO） | 内网穿透 | 无本地监听 | 闭源官方二进制 3.0.5，无公网 IP 时经 ddnsto.com 远程访问内网 Web；填官网令牌 Token，域名映射在 DDNSTO 控制台配 |
| linkease（易有云） | 私有云 | 8897（管理） | 私有云盘/相册备份/远程访问（闭源官方 1.7.5）。数据在插件配置目录，大容量存储在易有云里加硬盘目录；首次打开按提示绑账号 |
| npc（NPC 客户端） | 内网穿透 | 外连服务端 8024 | NPS 客户端 0.26.10，填服务端地址（IP:桥接端口）和 vkey；隧道规则在 NPS 服务端 Web 页配 |
| nps（NPS 服务端） | 内网穿透 | 18080（Web）、8024（桥接） | NPS 服务端 0.26.10。启动前务必改 Web 管理密码和 public_vkey；HTTP/HTTPS 域名代理端口默认关，避免与爱快 80/443 冲突 |
| openp2p（OpenP2P） | 内网穿透 | 无固定端口 | P2P 穿透 3.25.11，无需公网 IP；console.openp2p.cn 注册拿 Token，填唯一节点名+Token。共享带宽默认 0（不共享），改大加入共享网络 |
| vnt（VNT 客户端） | 组网 | 外连服务端 29872 | vnt2 2.0.13 虚拟局域网，需 TUN；填服务器（如 `tcp://服务器:29872`）、网络编号和加密密码，同编号在同一虚拟网段 |
| vnts（VNTS 服务端） | 组网 | 29872（服务）、29871（Web） | vnts2 2.0.9 中继/协调服务端，TOML 配置。启动前务必改 Web 管理密码，监听所有网卡注意防火墙 |

## 第 3 批：组网与透明代理

| 插件 | 类别 | 默认端口 | 说明与注意事项 |
|---|---|---|---|
| tailscale（Tailscale） | 组网 | UDP 41641 | WireGuard 组网 1.106.6，TUN 接口 tailscale0。填 Auth Key 启动自动登录（状态持久，之后可清空 Key）；不填需 SSH 手动 `tailscale up`。默认不接受路由、不做出口节点 |
| zerotier（ZeroTier） | 组网 | UDP 9993 | 虚拟局域网 1.16.1（自带 glibc 库）。填 Network ID 自动加入，节点身份持久，需在 ZeroTier Central 授权 |
| wireguard（WireGuard） | 组网 | UDP 51820 | 服务端+客户端双模式，密钥自动生成、peer 增删（二维码扫码/公钥导入）、NAT 可选、一键自测（安装时自动自检），默认关不自启；无内核模块自动 wireguard-go；2027-01-01 真机握手/NAT/二维码实测通过 |
| easytier（EasyTier） | 组网 | 11010（tcp/udp）、15888（RPC，仅本机） | 去中心化组网 2.7.2，TOML 配置；默认示例含公共节点，务必改 network_name/secret |
| openclash（OpenClash） | 代理 | 7890（混合）、9090（面板）、7893（TPROXY） | mihomo 1.19.36 + 可选透明代理。爱快无 nftables，透明代理用 iptables legacy TPROXY，**默认关**；开启后 LAN 流量进 mihomo，可能与爱快流控/DNS 冲突，先在测试机验证。面板 `http://LAN地址:9090/ui`（内置 zashboard/MetaCubeXD/yacd-meta 三选一） |

## 第 4 批：小工具（自实现/系统命令）

| 插件 | 类别 | 默认端口 | 说明与注意事项 |
|---|---|---|---|
| socks5（SK5代理） | 代理 | 1080（LAN） | SOCKS5 服务端（go-gost 3.3.3），只绑 LAN、必须设用户名密码。策略分流请配合爱快自带流控，本插件只提供 SOCKS5 服务 |
| upsnap（UpSnap唤醒） | 网络唤醒 | 8090（LAN） | 网络唤醒 Web 应用 5.7.7，首次按向导建管理员。网络扫描依赖 nmap（爱快无 nmap 时扫描不可用），手动添加设备唤醒不受影响 |
| msd_lite（组播转换） | IPTV | 4022（LAN） | 组播转 HTTP（系统 udpxy 实现）。播放地址 `http://LAN:4022/udp/组播地址:端口`；接收网卡填 IPTV/组播所在接口，填错收不到流 |
| fakesip（FakeSIP伪装） | 流量伪装 | 无 | NFQUEUE 把 UDP 伪装成 SIP（0.9.1）。需内核 NFQUEUE 支持，爱快未真机验证；开启后观察 CPU 与断流，异常立即停止。工作网卡填 WAN 接口名 |
| socat（端口转发） | 转发 | 18080（LAN，可改） | TCP 端口转发（系统 socat），只绑 LAN，目标支持 IPv6。注意默认 18080 与 nps Web 端口相同，同装时改一个 |
| extapi（扩展API） | 接口 | 18099（LAN） | 只读状态接口（自实现），`GET /status?token=令牌` 返回 JSON（运行时间/负载/内存/LAN 地址）。必须设令牌，勿转发公网 |
| tailcat（Tailcat） | 隧道 | 动态 | 无账号 WireGuard 隧道（0.8.0），暴露本地端口；启动后地址在日志里，**地址即凭证**切勿外泄。依赖公共 DERP 中继 |
| syslog（日志推送） | 日志 | 目标端口自填 | 把 `/var/log/messages` 实时 UDP 推送到接收服务器（自实现），目标填接收端地址:端口 |
| pppoe_scan（PPPoE Scan） | 诊断 | 无 | 用系统 pppoe-discovery 探测 PPPoE 接入集中器，点启动扫一次（约 10 秒），非常驻。不要在已拨号的 WAN 上频繁扫描 |
| vidblock（视频拦截） | 拦截 | 无 | 每行填一个域名，解析为 IP 后 iptables 丢弃转发流量（自实现），停止时清除。基于 IP 拦截，IP 变化需重启插件刷新；CDN 共享 IP 可能误伤 |
| vlmcsd（Win激活） | KMS | 1688 | KMS 服务 svn1113。仅供自有设备测试/学习，勿对外提供服务、勿转发公网 |

## 第 5 批：进阶服务与实验性代理

| 插件 | 类别 | 默认端口 | 说明与注意事项 |
|---|---|---|---|
| ddnsgo（DDNS-GO） | DDNS | 19876（LAN） | 动态域名 7.0.2，首次打开 Web 页设用户名密码并配 DNS 服务商；勿转发公网 |
| mosdns（MosDNS） | DNS | 6054（LAN） | 可编程 DNS 转发/分流 5.3.4，config.yaml 在插件页编辑；把客户端或上游 DNS 指向 `LAN地址:6054` |
| wol（网络唤醒） | 网络唤醒 | 18081（LAN） | 自实现唤醒面板，必须设令牌；设备列表每行「名称 MAC 广播地址」，可逐台/全部唤醒。远程入口默认关：企业微信机器人（`POST /webhook?token=` 收 `{"content":"唤醒 设备名"}`，结果经群机器人 webhook 推回群；群机器人本身只能发不能收，公网调用须自行反代防护）+ 巴法云 MQTT（私钥作 ClientID 连 bemfa.com:9501 明文，主题 on/设备名唤醒、off 忽略、唤醒后 `/up` 置回 off，保留消息不重复唤醒）。勿直接转发端口到公网 |
| speedtest（定时测速） | 监控 | 无 | 按间隔下载测速文件+ping，结果记 CSV。每次消耗与测速文件等量流量（默认 10MB/次），计费宽带慎开或调大间隔 |
| traffic（流量统计） | 监控 | 无 | 采样接口流量/在线 IP/连接数记 CSV。局限：只有接口级总量，不是按域名/应用统计；重启后计数器清零 |
| substore（Sub-Store订阅管理） | 代理辅助 | 3001（LAN） | 官方后端 2.46.2+前端 2.35.1，替代 SubConverter，支持新协议多订阅合并/过滤；后端路径令牌必填，默认关不自启，勿转发公网 |
| shellcrash（ShellCrash 中心部署） | 代理 | 17890（混合）、19999（面板）、17893（透明） | 自研表单版中心部署：TPROXY/Redir/TUN 默认关，订阅填 Sub-Store 下载链接或 clash 订阅直拉，规则预设下拉（MetaCubeX 默认）+ 在线自定义规则，默认不自启 |
| passwall（PassWall分流） | 代理 | 7894（混合）、9094（面板）、7895（透明） | 自研表单版 sing-box（非 LuCI 原版）：手动节点（SS/VMess/VLESS/Trojan/Hysteria2/TUIC）或 Sub-Store sing-box 订阅，国内域名直连、规则预设 srs（MetaCubeX 默认）+ 在线自定义规则（手动/订阅）、TPROXY/Redirect 与 ACL 默认关，默认不自启 |
| acl4ssr（ACL4SSR规则集） | 代理辅助 | 无 | 多家规则对比（MetaCubeX/DustinWin/ACL4SSR/Loyalsoldier/SagerNet/blackmatrix7），预设生成 mihomo rule-providers / sing-box rule_set 片段并校验直链，在线自定义规则编辑，默认不自启 |
| acme（ACME证书） | 证书 | 无常驻端口 | lego 5.10.3 签发/续期：DNS-01（支持泛域名，需 DNS 服务商 Token）或 HTTP-01（需公网 80 可达）。点启动执行一次，非守护进程；证书存持久目录，**卸载会删证书，先备份** |
| alist（AList网盘） | 网盘 | 5244（LAN） | 网盘聚合 3.70.0，包体约 45MB（jsDelivr 源可能拉不动，换主源/镜像）。首次启动 admin 初始密码在插件日志，登录后立即改，勿转发公网 |
| dockerpanel（Docker面板） | 容器 | 18082（LAN） | 自实现简易面板，必须设令牌；可启停/重启容器，拿到令牌≈可控制宿主机服务，切勿转发公网、令牌勿外泄 |
| backup（定时备份） | 备份 | 无 | 按间隔把插件配置与探测到的爱快配置 tar 打包到目标目录（建议 NFS 挂载），保留最近 N 份；启动立即备份一次，恢复需手动解包 |
| dae（dae透明代理）⚠实验 | 代理 | 按配置 | eBPF 透明代理 2.1.3。官方最低内核 5.17，爱快内核 5.10.194 低于要求且无 nftables，**大概率启动失败，未真机验证**。默认关、fallback direct，仅测试机/有带外管理时尝试，失败立即停止，必要时重启恢复 |
| honk（honk透明代理）⚠实验 | 代理 | 按配置 | 透明代理 v0.1.0-beta.8 预发布版。TC 后端需内核 6.12+，爱快 5.10.194 不满足；默认示例用 TUN 后端，仍未真机验证、可能断网。默认关、fallback direct，仅测试机尝试 |

## 第 6 批：AI / MCP 接口

| 插件 | 类别 | 默认端口 | 说明与注意事项 |
|---|---|---|---|
| ikuaimcp（MCP服务） | 接口 | 18088（LAN） | 原生 MCP/HTTP API（自实现 bash+socat，无需 Python；工具目录借鉴 gxxHuang/ikuai-mcp-server MIT，未抄代码）。`POST /mcp` JSON-RPC MCP（initialize/tools/list/tools/call）+ `GET /status`，必须设令牌（Bearer/X-API-Token/?token=，至少 12 位），默认不启动、勿转发公网。只读工具 11 个：system_status/online_devices（ARP+DHCP租约）/log_tail/wan_status/plugin_list/route_table/dhcp_leases/arp_table（可按接口过滤）/iface_traffic（计数+可选采样速率）/dns_status/firewall_rules（iptables 按表读取截断）；写工具 plugin_restart/plugin_stop/clear_arp_cache/firmware_upgrade（镜像下载 BIN 校验 MD5 后官方升级重启）默认关，管理页开启后仍须 `confirm=true` 并记审计日志，开启写操作要求令牌至少 16 位。无 SSE 流（GET /mcp 返回 405），客户端用 Streamable HTTP 无状态模式连接 |

## 第 7 批：组网/面板补齐与新项目批1（清单此前漏记，本批补齐）

| 插件 | 类别 | 默认端口 | 说明与注意事项 |
|---|---|---|---|
| singbox（sing-box） | 代理 | 7891（混合）、9091（面板） | sing-box 1.14.12 官方核心，面板 UI 三选一；核心安装时下载（约 31MB，需联网，镜像缓存优先）。与 clash/openclash/homeproxy 同装注意端口 |
| homeproxy（HomeProxy） | 代理 | 7892（混合）、9092（面板） | 自实现分流面板 + mihomo 核心（安装时下载约 25MB），填订阅/节点生成配置；面板 UI 三选一 |
| ipv6multi（IPv6多线） | IPv6 | 无 | 多 WAN/多拨逐线 DHCPv6-PD、LAN 多前缀 SLAAC、源前缀策略路由（负载/主备/按设备），表单配置，默认关；改动 LAN 前缀/路由，首次先备份配置 |
| adguard_rules（AdGuard规则源） | DNS 过滤 | 无 | 规则源 URL 列表合并去重生成 hosts/adguard 规则，可选推送 AdGuard Home；无监听端口 |
| family（家庭上网管理） | 管控 | 无 | 按 MAC/IP 时段封禁（iptables+IPv6 同步）与 tc 限速；与爱快流控可能冲突，默认不启动，停止自动清规则 |
| guestqr（访客二维码） | 工具 | 无 | 管理页生成 WiFi 二维码（可打印/下载 PNG），无守护；二维码含 WiFi 密码勿外传 |
| upslink（UPS联动） | 联动 | 18083（LAN） | 探测 UPSMonitor/NUT 状态显示，断电停插件/通知默认关；必须设令牌 |
| fnoslink（飞牛联动） | 联动 | 18084（LAN） | 只探测飞牛 fnOS 连通性（不登录、不读数据）；必须设令牌 |
| notify（通知中心） | 告警 | 18085（LAN） | Bark/企业微信/Telegram 推送，WAN 双目标探测+防抖+可选流量阈值；必须设令牌，守护默认不启动 |
| logcenter（日志中心） | 日志 | 18086（LAN） | 只读查看各插件日志尾部；日志可能含敏感信息，必须设令牌 |
| wanselect（多WAN选线） | 选线 | 18087（LAN） | 逐线 ping+下载测速记 CSV 显示最优线；自动切默认路由默认关，必须设令牌 |
| bypass_sync（分流规则同步） | 分流 | 无 | IP/域名列表校验分片，默认 dry-run 只生成预览不写路由器；apply 才写自定义运营商/域名分流且只动自有标记规则，未真机验证，先测试机 |
| halink（Home Assistant接入） | 联动 | 18089（LAN） | 只读上报：MQTT Discovery 自动建 11 个实体 + /state JSON；默认关、必须设令牌，不提供控制 |
