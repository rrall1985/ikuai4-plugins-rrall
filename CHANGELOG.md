# 更新日志

本源插件与文档的变更记录。插件版本以各插件 `metadata.json` 的 version/build 为准。

## 2026-12-31

### 监控告警+异地备份+B云文档+安全审计（notify 1.2.0 / backup 1.1.0，build 202612312315）

- notify 1.2.0：双外网探测目标 PING_EXT2（任一通即通，防单 IP 误报断线）、FAIL_COUNT 连续确认防抖（默认 2）、流量阈值告警 TRAFFIC_IFACE/TRAFFIC_MBPS（/proc/net/dev 差值，默认关）、告警/恢复标题区分；表单与后端校验同步，旧配置兼容。
- backup 1.1.0：NFS 异地备份——填 NFS_SRC 自动挂载到 MOUNT_POINT（飞牛实测路径 `192.168.2.3:/fs/1000/nfs/data1/ikuai-backup`，导出根只读、data1 可写，目录已建并写读探针通过），挂不上/目标不在挂载点下拒绝写本地，原子落盘+写探针+tar 校验+sha256 旁文件+上次结果状态；旧两行配置兼容。
- 文档：新增《监控告警与备份》《B云绑定》（cloudtoggle 绑定准备，账号操作留 rrall）《使用手册》《安全审计-20261231》（只读：生产仅 80/443/2222/7681/16601/18088 开放；nps 固定 auth_crypt_key+共享证书、clash/openclash 9090 全网卡、NFS 导出范围过宽列为待办）。
- 本地验证：bash tests/notify-backup-test.sh ALL PASS（流量基线/阈值、双目标、NFS 目标守卫、不可达 fail-closed）；真机装 notify/backup 并点立即备份落飞牛待 rrall/生产验证，未动固件。

### WireGuard 插件（第 54 个，1.0.0，build 202612312210）

- 新增 wireguard：服务端+客户端双模式表单、密钥自动生成/重生成、peer 增删（自动分配隧道 IP）、客户端配置二维码扫码导入（qrcode-generator MIT 内嵌）、NAT 转发可选、默认关闭不自启。优先内核 wireguard 模块，无模块自动 wireguard-go 用户态；wg/wireguard-go/musl loader 取 Alpine 官方 apk，sha256 构建校验，包体约 1.9MB。
- 本地验证：build.py 打包成功、dash 语法、wg genkey/pubkey 经 musl loader 可执行、二维码编码 269 字节配置成功。未装生产，等 rrall 选择后真机验证握手/NAT/二维码扫码。

### ikuaimcp firmware_upgrade 写工具（1.2.0，build 202612311212）

- 新增写工具 firmware_upgrade（工具总数 15）：confirm=true + 写开关门控，审计日志、并发锁。从镜像下载固件 BIN（默认飞牛 http://192.168.2.3:18080/firmware/，variant 必填 nocloud/cloudtoggle，fix 缺省读镜像 version.json，也可给 url/mirror 覆盖），MD5 校验（参数或 <url>.md5 旁文件，缺失/不符拒绝）后走官方升级路径 /usr/ikuai/script/upgrade.sh autoupgrade（__parse_file 头/MD5/SHA256/firmwareid 校验 + sysupgrade 写盘），成功 5 秒后延迟重启（reboot=false 可只升级不重启，dry_run=true 只下载校验不升级）。
- 飞牛镜像 www/firmware/ 已发布 fix27 两版 BIN + .md5，sync.sh 增加 --exclude=firmware/ 防同步删除；以后每版固件传飞牛时同步更新 firmware/ 与 version.json。
- 本地 mock 验证：bash tests/ikuaimcp-test.sh ALL PASS（含 mock 镜像下载、version.json 取 fix、MD5 不符拒绝、dry_run、mock autoupgrade+重启调用、审计日志）。真机升级重启未验证，待测试机更新 ikuaimcp 1.2.0 后先 dry_run 再实升 fix27。

### 插件批量测试修复（43 个插件 patch +1，build 202612311024，未推送）

- 背景：爱快 4 测试机 SSH 2222 未监听、插件市场需 Web 会话、MCP 无安装工具，真机仅完成已装 openclash/singbox 经 MCP 启停（端口开/关验证、已恢复停止）与三源（飞牛镜像/GitHub/Cloudflare）53 个 plugins.json 一致、镜像 53 个 ipk 与 9 个安装时下载缓存全部可达；其余 47 个未装插件改用本地框架模拟（mock /etc/ikcommon 与插件目录、iptables/tc/ip 写操作 stub）逐个装/show/启/停/卸，危险插件 dae/honk/fakesip/vidblock/family/ipv6multi 只装/show/停/卸不启流量规则。
- 结果：模拟安装 53/53、卸载无残留 53/53；启动成功 32 个 + 一次性/无守护 2 个（guestqr/pppoe_scan），填测试配置后 adguard_rules/backup/ddnstod/npc/nps/openp2p/syslog/msd_lite（假 udpxy）启停通过；acme 需真实域名/邮箱/Token 未启（默认配置正确拒绝）；tailscale 本地无 TUN、tailcat 本地缺二进制（镜像 ipk 内二进制在飞牛上验证可执行）未启。
- 修复 zerotier 无法启动：守护模式 home 改位置参数（`-D` 仅 CLI 模式可用，原 `zt -d -D<home>` 打印 help 直接退出），且 exec 启动使 PID 为 zerotier-one 本身（原函数后台运行 PID 为 bash 子 shell，is_running/stop 失效留孤儿占端口）；修复后本地 start/show(info)/stop 全通。
- 修复 vnt 误报启动失败：启动子 shell 加 exec（原 PID cmdline 不含 vnt2_cli，start 误报、stop 杀不掉留孤儿）。
- 修复 42 个插件 show 在配置文件未保存时往 stderr 报错（`base64 < file 2>/dev/null` 重定向顺序，14 个插件全新安装即触发）。
- family 清链循环加 20 次上限；msd_lite 启动前检测系统 udpxy 并明确报错；syslog 默认推送目标清空（原写死个人局域网 IP）。
- 未真机验证：以上修复与 47 个插件的真机装/启/停/卸，待测试机开启 SSH 2222 或提供后台会话后逐个补测；dae 默认配置本地 validate 通过，honk/fakesip 二进制 --help 可执行。

### 53 个插件管理页 UI 统一美化（全部 patch +1，build 202612310636）

- 抽查 wol/ipv6multi/openclash/lucky/adguard/guestqr/family/notify/traffic/ikuaimcp/acme/backup/dockerpanel/singbox/tailscale/wanselect/upslink 等代表页并全量统计：53 页同宿主模板（wrapper/box_block/line_edit/btn_*），此前无自有样式表、说明/提示全靠内联 `color:#888`（116 处，对比度低）、警告为整段红/橙字、按钮与间距靠 `margin-l-10`/`margin-top:16px` 内联、固定宽度文本框（680px 等 17 页 ≥520px）窄屏易溢出、无深色模式、无 viewport/lang。
- 新增 `tools/apply-ui-style.py`（幂等，`--check` 可查过期页）：给每页在宿主 element.css 后注入同一段作用域在 `#app` 的覆盖样式——卡片内边距/边框/圆角/阴影、标题分隔线、说明文字提对比度、红/橙警告改提示框、表单行间距与标签对齐、输入框/文本域圆角与焦点环、按钮统一高度/圆角/hover/focus（a.btn 与 button 一致）、操作行 flex 等距可换行、表格/日志 pre/code 统一、固定宽度加 `max-width:100%` 防溢出、≤640px 标签上置；深色模式跟随系统 `prefers-color-scheme`（含 Element 下拉浮层，访客二维码保持白底可扫）。另补 `lang="zh-CN"` 与 viewport。
- 不改功能逻辑：剥离注入块后 53 页与改前逐字一致（脚本/Vue 绑定/文案未动）；metadata 仅 version patch+1、build、releasenotes 前置本条说明（旧说明保留，wol 1.2.1/ikuaimcp 1.1.1 含此前未推送的 1.2.0/1.1.0 内容；ikuaimcp metadata 缩进顺带与全源统一为 4 空格）。
- 本地验证：脚本 `--check` 0/53 过期、重复运行 0 改动；抽 wol/guestqr/ipv6multi/openclash 实际打包 ipk，包内 index.html 含新样式、版本/build 正确。宿主 plugin.css/element.css 不在本仓库，深色与卡片效果未真机验证，待测试机升级后看浅/深两态与窄屏；若爱快宿主界面本身浅色而系统深色，管理页会呈深色卡片，不合意可改手动开关。

### singbox / homeproxy 大包拆分（1.1.2）

- singbox（原 ipk 约 38MB）、homeproxy（原 ipk 约 32MB）核心二进制改安装时下载，与 alist/tailscale/honk/clash/openclash 同机制：binary.json 核心条目加 `install_time`，安装/升级时 `fetch-binary.sh` 优先局域网镜像缓存、上游官方兜底，sha256 校验、失败回滚不留残；开机不下载，核心缺失只记日志不自启。homeproxy 的 mihomo 与 clash/openclash 同版本同 sha256，共用镜像缓存。管理页与插件描述注明【安装需联网】（sing-box 约 31MB、mihomo 约 25MB）。
- 拆分后 ipk：singbox 7,279,377 字节、homeproxy 7,280,094 字节（余量主要为三套面板 UI）；全源 53 个插件本地构建核查（tailcat 本地下载被上游 403 挡、由 CI 构建验证，未计入），其余全部 <25MB，可上 Cloudflare Pages；最大为 dae 18,964,239 字节（约 19MB，未拆、核心+geo 数据仍随包）。
- 本地验证：`python3 build.py` 全量构建大小清单、ipk 内无核心二进制且含 fetch-binary/下载清单、`bash -n`、`bash tests/fetch-binary-test.sh`（23 pass）。真机安装下载未验证，待推送后测试机升级确认。

## 2026-12-30

### wol 远程唤醒入口（1.2.0）+ ikuaimcp 只读工具扩充（1.1.0）

- wol 新增两个远程入口（表单配置、默认关，借鉴 Sieeam 式远程唤醒思路，未抄代码）：①企业微信机器人——接收端 `POST /webhook?token=`（或 Bearer）收 `{"content":"唤醒 设备名"}`/`{"device":…}`/纯文本，唤醒结果经群机器人 webhook 推回群（群机器人本身只能发不能收），带测试消息按钮与唤醒后推送开关；②巴法云 MQTT——自实现 MQTT 3.1.1 守护（socat+shell，无新依赖），私钥作 ClientID 连 bemfa.com:9501（明文，服务器/端口可改），主题收到 `on` 唤醒默认设备（可表单选，留空全部）、设备名/`唤醒 设备名` 唤醒该台、`off` 忽略，唤醒后 publish `<主题>/up`=`off` 复位开关，保留消息不重复唤醒，断线退避重连。配置含私钥/webhook，持久 600；旧配置缺字段自动默认关，旧缓存管理页保存不丢新字段。
- ikuaimcp 新增 5 个只读工具（总数 14）：dhcp_leases（租约明细+limit）、arp_table（ARP+邻居表，可按接口过滤）、iface_traffic（接口 bytes/packets/errors/dropped，可选 sample_seconds 1-5 测速率）、dns_status（resolv.conf 名称服务器/53 监听/DNS 进程/hosts 条数）、firewall_rules（iptables/ip6tables 按表 `-S` 读取，family/table/limit 参数、截断标记，命令缺失/无权限时结构化返回 available=false）。
- 本地 mock 验证：`bash tests/wol-test.sh`（UDP 魔包捕获+企微 HTTP mock+巴法 MQTT broker mock，含默认关门控/保留消息/set_config 校验）、`bash tests/ikuaimcp-test.sh`（14 工具）。真机/真实巴法云账号/真实企业微信群未验证。


### ikuaimcp MCP 服务（首版 1.0.0）

- 新增 ikuaimcp：原生 MCP/HTTP API（自实现 bash+socat，无需 Python；工具目录借鉴 gxxHuang/ikuai-mcp-server MIT，未抄代码）。只绑 LAN 18088（避开现有插件端口），`POST /mcp` JSON-RPC MCP（initialize/ping/tools/list/tools/call）+ `GET /status`，令牌必填（至少 12 位），默认不启动、配置持久权限 600。
- 只读工具：system_status、online_devices（ARP/DHCP 租约）、log_tail、wan_status、plugin_list、route_table。写工具 plugin_restart/plugin_stop/clear_arp_cache 默认关，开启后仍须 `confirm=true`、令牌至少 16 位，并记审计日志；不提供 iptables 清规则类工具，避免误伤爱快转发/NAT。
- 本地 mock 验证：`bash tests/ikuaimcp-test.sh`（socat 起服务打真实 HTTP，含鉴权/写门控/set_config 校验）。

### 面板 UI 三选一（clash/openclash 1.2.0、singbox/homeproxy 1.1.0）

- clash、openclash、singbox、homeproxy 新增 MetaCubeXD（中文友好）与 yacd-meta（轻量中文）两个官方 UI，与原 zashboard 并列打包；管理页下拉选择，保存后重启生效，选择持久保存，默认仍 zashboard。


### 文档

- 新增使用文档（`docs/`）：安装源（GitHub Pages / jsDelivr / 飞牛镜像及公网转发、Lucky 反代说明）、41 个插件清单（按批次/类别、端口与注意事项）、固件 A 全关版（nocloud）/ B 开关版（cloudtoggle）区别、FAQ。
- README 增加文档链接。

### clash / openclash UI 修复（1.0.1）

- 修复 9090 面板打不开：内置 zashboard，`external-ui` 指向插件 ui 目录，管理页加打开面板链接；已有配置自动补 `external-ui`。面板地址 `http://LAN地址:9090/ui`。

### 图标

- 插件图标统一：adguard、clash/openclash（openclash 加橙色角标区分）、easytier、lucky、smartdns、socks5、tailscale、zerotier 取上游官方头像；其余插件为本源自绘同风格图标。图标包 `img.tar.gz` 随构建发布，显示旧图标时强制刷新页面（见 FAQ）。

### 第 5 批插件（首版 1.0.0）

- ddnsgo（DDNS-GO 7.0.2，19876 只绑 LAN）、mosdns（5.3.4，DNS 6054）、subconverter（0.9.0，25500 只绑 LAN）、alist（3.70.0，5244 只绑 LAN，包体约 45MB）、acme（lego 5.10.3，DNS-01/HTTP-01 一次性签发）。
- 自实现：wol（18081 需令牌）、speedtest（定时测速记 CSV）、traffic（接口流量统计记 CSV）、dockerpanel（18082 需令牌）、backup（定时打包插件/爱快配置）。
- 实验性：dae（2.1.3，官方需内核 5.17+，爱快 5.10 大概率跑不了）、honk（v0.1.0-beta.8，TC 需内核 6.12+，默认 TUN 示例）。均默认关、未真机验证。

### 第 4 批插件（首版 1.0.0）

- socks5（go-gost 3.3.3，LAN 1080 必须设账密）、upsnap（5.7.7，LAN 8090）、msd_lite（系统 udpxy 组播转 HTTP，LAN 4022）、fakesip（0.9.1，NFQUEUE 伪装，内核支持未真机验证）、socat（系统 socat TCP 转发，目标支持 IPv6）、tailcat（0.8.0，暴露本地端口，地址即凭证）、vlmcsd（KMS svn1113，1688）。
- 自实现：extapi（只读状态接口，LAN 18099 需令牌）、syslog（日志 UDP 推送）、pppoe_scan（系统 pppoe-discovery 扫描）、vidblock（iptables 视频域名拦截）。

### 第 3 批插件（首版 1.0.0）

- tailscale（1.106.6，Auth Key 登录组网）、zerotier（1.16.1 自带 glibc 库，Network ID 组网）、easytier（2.7.2，TOML 配置）。
- openclash（mihomo 核心 + 可选 iptables TPROXY 透明代理，默认关）。

### 第 2 批插件（首版 1.0.0）

- ddnstod（DDNSTO 3.0.5 闭源官方二进制，令牌远程访问）、linkease（易有云 1.7.5 闭源官方二进制，管理页 8897）、npc / nps（NPS 0.26.10，服务端 Web 18080/桥接 8024）、openp2p（3.25.11，共享带宽默认 0）、vnt / vnts（vnt2 2.0.13 / vnts2 2.0.9，服务 29872/Web 29871）。

### 第 1 批插件（首版 1.0.0）

- ttyd（网页终端 1.7.7，只绑 LAN 必须设密码，默认 7681）为本源第一个插件。
- lucky（万吉 3.5.0，管理 16601）、adguard（AdGuard Home v1.0.3，管理页 3000 只绑 LAN，DNS 避开 53 冲突）、frpc / frps（frp 0.73.0，服务端默认 7000 务必改 token）、smartdns（Release48.5，默认 LAN 6053）、clash（mihomo 1.19.36，7890/9090）。
