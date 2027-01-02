# 更新日志

本源插件与文档的变更记录。插件版本以各插件 `metadata.json` 的 version/build 为准。

## 2027-01-02

### ipv6multi 1.2.4 修关自启保存卡转圈

- rrall 反馈关闭开机自启点保存一直转圈：生产配置 WAN 列表含已禁用拨号线 adsl2_wan4（接口暂不存在），保存校验直接拒绝；且守护/odhcp6c/radvd 后台进程未关继承 fd，可能占住 Action/call 管道。已先替 rrall 把生产自启关掉（autostart=no，0.19 秒落盘验证）。
- 修复：保存校验允许暂不存在的 WAN/主线/设备接口保留在配置（接口恢复自动纳入，LAN 仍须存在）；守护及子进程改 setsid+关闭继承 fd，停止时清理孤儿守护；守护快照排除 PD 的 UPDATED 时间戳，不再每 20 秒全量清除重应用全部规则（生产日志实测每周期重应用）。

### ipv6multi 1.2.3 修保存转圈

- rrall 反馈点保存一直转圈、日志刷 `/proc/<pid>/cmdline: No such file or directory`：守护每 20 秒对每条 WAN 全量扫描 /proc（逐进程 tr+grep，8 条 WAN 上千次 fork，进程退出竞态还把报错刷进日志），与保存后的状态刷新（多次 ip6tables 调用）叠加把页面拖住。
- 修复：/proc 扫描改单次 `grep -a -l` 静默扫描；孤儿 odhcp6c 清理节流 10 分钟；自带 PD 已运行时先判 pidfile、不再扫描官方进程；ip6tables 统一 `-w 5` 锁等待上限；show 状态查询 10 秒、接口校验 3 秒超时兜底；管理页请求 30 秒超时提示（不再无限转圈），保存后静默刷新日志区。

### 全插件短说明 + 折叠详情/版本日志（59 个插件 patch+1）

- rrall 反馈市场详情弹窗说明文字太长：全部 59 个插件 `description` 改一句话短说明（≤90 字），原长文移入新字段 `detail`，`build.py` 将 detail 写入 plugins.json；固件 fix41 市场弹窗只显示短说明，「详情说明」与「版本日志」（releasenotes）默认折叠展开，右上角加关闭 X。旧固件只显示短说明，不受影响。
- 新增 tools/apply-short-desc.py（短说明表+幂等改造）；audit 长说明阈值 450→90。无功能变更。

### ikuaimcp 1.4.8 更新后自动重启 + handler/lib 全文件推送

- rrall 问能否更新完自动重启：查生产日志，MCP 自更新的延迟重启其实一直正常执行（每次更新后都有新 socat listening 记录），真因是 1.4.3-1.4.7 的 `script/handler.sh`/`script/lib.sh` 没随版本推送到 GitHub，源上 ipk 包内仍是 1.4.2/25 工具，重启后仍加载旧代码。本版全文件推送，工具恢复 28 个，`/status` 版本与包版本一致（1.4.8）。
- 自动重启做实到 install.sh：`new|upgrade` 时若旧监听运行中，以 setsid 分离调度 2 秒后重启（市场更新/一键更新/MCP 自更新都覆盖，连接关闭不影响）；未运行时不重启，boot 不调度。lib.sh 不再重复调度第二次重启。
- service.sh restart 加锁串行（手动与自动不交错），自动重启 15 秒内已重启过则跳过不重复弹跳；stop 清理同端口全部 socat 监听；handler 每请求刷新框架路径，防旧 PLUGIN_DIR 残留加载旧代码。
- 本地验证：tests/ikuaimcp-test.sh 新增 upgrade 调度/boot 不调度/停机不重启三用例 + status 版本断言。

### 密码/令牌显示改眼睛图标内嵌：16 个插件

- rrall 反馈整行「显示」按钮太大：原生密码框的显示/隐藏改为输入框内嵌眼睛图标（与 el-input 的 show-password 一致，点眼睛切换明文/星号），涉及 adguard_rules 1.0.5、backup 1.3.4、bypass_sync 1.0.2、clash 1.2.6、dockerpanel 1.0.5、extapi 1.0.6、fnoslink 1.0.6、guestqr 1.0.5（原勾选框一并改）、halink 1.0.2、ikuaimcp 1.4.7、openclash 1.2.6、shellcrash 1.2.2、singbox 1.1.7、socks5 1.0.6、tailscale 1.1.5、ttyd 1.0.6，共 19 个字段。未真机验证。

### 密码/令牌显示按钮：14 个插件

- 原生密码框补「显示/隐藏」按钮（此前只有 el-input 字段有眼睛图标）：adguard_rules 1.0.4、backup 1.3.3、bypass_sync 1.0.1、clash 1.2.5、extapi 1.0.5、fnoslink 1.0.5、halink 1.0.1、ikuaimcp 1.4.6、openclash 1.2.5、shellcrash 1.2.1、singbox 1.1.6、socks5 1.0.5、tailscale 1.1.4、ttyd 1.0.5，共 17 个字段。忘记已保存的密码/令牌时点「显示」即可查看，不必重置（ttyd 密码不回填，显示的是新输入值）。
- 本地验证：14 个 ipk 构建通过；无原生 type=password 残留。未真机验证。

### Lucky 1.1.7 切换万吉非 Docker 版

- rrall 决定不要 Docker 管理模块：插件安装从 wanji_docker 改为 wanji（非 Docker 版），
  安装时自动探测官方最新 wanji 版下载（当前最新仍为 3.10.0 beta），失败回退固定
  3.10.0 beta wanji 包（sha256 校验、镜像缓存优先）；开机不下载不变。
- 万吉与万吉 Docker 只差 Docker 管理模块，官方说明同版本配置通用，升级不丢配置；
  其余模块（DDNS/反代/STUN/ACME/WAF/FileBrowser/Rclone/消息中心等）不变。
- 安装/升级每次抓官方最新 wanji 版（含 beta）：版本目录按数值从高到低逐个试
  （同版本号正式版优先于 beta，最高版缺 wanji 包时试次高版，不低于固定版 3.10.0），
  全部失败才回退固定版；开机不下载。插件页新增当前版本显示与
  「检查并更新到最新版（含 beta）」按钮（备份旧二进制、启动失败自动回滚）。
- 本地验证：官方 wanji 3.10.0 tarball 下载校验通过（ELF 静态二进制）；mock 发布站
  实测版本排序/跳过缺包版本/下载落盘；插件构建通过。未真机验证，待 rrall 更新
  插件后确认 Lucky 版本显示 wanji 且规则/DDNS/证书都在。

### 在线自定义规则编辑：acl4ssr 1.1.0 / shellcrash 1.2.0 / passwall 1.2.0

- 三插件管理页新增「自定义规则（在线编辑）」textarea：一行一条 `DOMAIN/DOMAIN-SUFFIX/DOMAIN-KEYWORD/IP-CIDR/IP-CIDR6,值,PROXY|DIRECT|REJECT[,no-resolve]`，`#` 注释、最多 500 条；base64 传输、后端逐行校验（非法行报错不落盘）、存配置目录 `custom-rules.txt`（600），清空即删除注入。
- acl4ssr 1.1.0：生成片段时自定义规则排预设之前（mihomo rules 头部；sing-box 片段新增 custom_rules，DOMAIN-SUFFIX 拆 domain+domain_suffix 与 Clash 语义一致）。
- shellcrash 1.2.0：注入订阅 rules 头部（PROXY 自动换首个代理组，行尾 `# rrall-custom` 标记幂等删除）；规则预设选「不注入」时自定义规则仍生效。
- passwall 1.2.0：手动模式注入 route.rules 头部（sniff 之后、预设之前）；订阅模式保留原始订阅副本 `.sub-base.json`，保存/启动时重新生成并注入 route.rules（PROXY/DIRECT 对应出站 tag proxy/direct，订阅里须有同名出站否则校验失败不落盘；改规则/清空不重复注入）。
- 顺带修复：shellcrash/passwall set_config 缺 ruleset/ads 参数（旧缓存页面）时沿用当前配置，不再报「规则预设不合法」。
- 本地验证：tests/ruleset-test.sh ALL-OK（新增自定义规则片段/注入幂等/清空/非法拒绝/订阅注入与替换，mihomo -t、YAML/JSON 合法）；tests/shellcrash-test.sh、tests/passwall-test.sh ALL-OK。未真机验证，待 rrall 更新后在三页填规则保存确认。


### 新增 acl4ssr 规则集（59 个插件）+ shellcrash/passwall 1.1.0 规则集成

- 多家规则对比（MetaCubeX/DustinWin/Loyalsoldier/ACL4SSR/blackmatrix7/SagerNet/v2fly）：主源选 MetaCubeX/meta-rules-dat（每日更新、mihomo .mrs 与 sing-box .srs 同分类、二进制小）；DustinWin 国内精选、ACL4SSR 经典碎片、Loyalsoldier 极简为可选预设；blackmatrix7 疑似停更不作主源。对比表在 acl4ssr 插件页。
- 新增 acl4ssr 1.0.0（第 59 个插件）：预设/镜像（jsDelivr 默认/raw）/去广告开关表单，生成 mihomo-rules.yaml 与 singbox-rules.json 片段，一键校验全部规则直链。默认不自启，规则只远程引用不打包。
- shellcrash 1.1.0：分流规则预设下拉（meta 默认/dustin/acl4ssr/loyalsoldier/none）+去广告开关（默认关）；apply 时幂等注入 rule-providers 与头部规则（AI/Telegram/流媒体走首个代理组，国内/Apple/MS 直连），其余落回订阅规则。老用户升级后默认 meta 注入，可选 none 关闭。
- passwall 1.1.0：规则预设下拉（meta srs 默认/sagernet 官方/none）+去广告开关；手动节点模式注入 route.rule_set，订阅模式不注入（用 Sub-Store 自带规则）。
- 本地验证：tests/ruleset-test.sh ALL-OK（四预设片段、注入幂等/none 清除、YAML 合法、mihomo -t、sing-box JSON 合法）。未真机验证，规则直链待 rrall 在 acl4ssr 页点校验或更新后启动确认。


### substore 1.0.2 真修复 Node 启动 + passwall 1.0.1 启动修复

- substore 根因更正：bin/node 文件其实存在（fetch 显示 already present、-x 通过），真因是爱快 uClibc 无 musl 解释器 `/lib/ld-musl-x86_64.so.1`，musl 版 Node（动态链接，DT_NEEDED libstdc++/libgcc/libc.musl）执行报 No such file or directory。ipk 内置 Alpine musl loader+libstdc++/libgcc（构建时下载 sha256 校验），改用 loader --library-path 启动 Node；飞牛实测 loader 跑 node v22.14.0、本地模拟路由器布局 Sub-Store 后端启动成功。另修合并模式端口误监听 3000，改为表单端口 3001。
- passwall 1.0.1：sing-box 为静态链接、配置真机同款二进制校验通过；启动加核心缺失自动下载/修复、失败原因写日志（含校验输出）、启动轮询判定。未填节点时日志明确提示先填节点/订阅保存。
- 本地验证：build --only substore,passwall 两 ipk 正常（substore 3.9MB 含 musl 库）；tests/passwall-test.sh ALL-OK。未真机验证，待 rrall 更新后点启动确认。


### substore 1.0.1 修复 Node 缺失 + 新增 passwall（58 个插件）

- substore 升 1.0.1：根因是飞牛镜像缓存未预热 Node/后端包，安装时直连上游失败导致 bin/node 缺失。管理页显示组件状态并新增「一键下载/修复组件」，启动时缺组件自动下载（镜像优先、sha256 校验）；镜像缓存预热 Node+后端包。
- 新增 passwall 1.0.0（第 58 个插件）：OpenWrt 原版 PassWall 依赖 LuCI/UCI，爱快无法直装；自研表单版 sing-box 1.14.12，手动节点（SS/VMess/VLESS/Trojan/Hysteria2/TUIC）或 Sub-Store sing-box 订阅，规则/全局/直连、国内域名直连、DNS 分流、TPROXY/Redirect 透明代理与 ACL 访问控制默认关，混合 7894、面板 9094/ui，默认关不自启。
- 本地验证：tests/passwall-test.sh（六协议手动节点生成/ACL 拒绝/订阅拉取注入）ALL-OK；substore 启动自动修复 mock 测试通过。未真机验证。

### 删除 subconverter（57 个插件）

- 从源删除 subconverter 插件（正式版停 2024-04 v0.9.0、不支持 VLESS/Hysteria2/TUIC），由 substore（Sub-Store）替代；homeproxy 文案改指 Sub-Store 并升 1.1.6。已装设备上的 subconverter 不受影响，可自行卸载。

### ShellCrash 中心部署 1.0.0 + substore 1.0.4 集成

- 新增 substore（第 58 个插件）：官方后端 2.46.2+前端 2.35.1+Node musl，替代 SubConverter（正式版停 2024、不支持新协议），默认 3001 只绑 LAN、后端路径令牌必填、默认关不自启；ShellCrash 订阅改填 Sub-Store 下载链接。
- 新增 shellcrash（第 57 个插件）：rrall 自研表单版中心部署（非 juewuy/ShellCrash 脚本移植，mihomo 1.19.36 核心 + zashboard），混合 17890、面板 19999/ui、DNS 11053；透明代理 TPROXY/Redir/TUN 下拉默认关，默认不自启。
- substore 集成：订阅默认经本地 substore 插件 25500（tindy2013/substore 0.9.0）`/sub?target=clash` 转全配置，ACL 模板下拉、令牌星号；也可关转换直拉 clash 订阅。更新订阅 mihomo 校验后才落盘。
- 本地验证：tests/shellcrash-test.sh（表单校验/模板拒绝/假 substore 拉取+apply_form+mihomo -t）ALL-OK；build ipk shellcrash 2.9MB、substore 3.6MB。

## 2027-01-01

### WireGuard 真机实测 + ikuaimcp plugin_call 1.4.5 / wireguard 1.0.5

- ikuaimcp 1.4.5：新增写工具 plugin_start、plugin_call（工具总数 28）。plugin_call 调插件后端动作（与管理页 /Action/call 同函数），param 扁平对象键值白名单校验、env+stdin+$2 三路传参、审计只记 name+action、拒绝 ikuaimcp 自身与启停类动作。此前 MCP 无法调 wireguard show/add_peer，实测被卡。
- wireguard 1.0.2→1.0.5：一键自测（临时 peer+wg1 握手/隧道 ping/NAT，自动清理恢复原状态；安装/升级自动自检一次写日志）、peer 公钥导入（私钥不离开客户端）；1.0.4 自测探针 timeout 硬限时（wget 无界重试曾阻塞安装自检约 7 分钟，已移除）、同机出网 rp_filter 误报时 NAT 规则校验兜底（nat=rules_only）；1.0.5 修删除最后一个 peer 时 peers.conf 未更新（grep -v 无输出返回 1）、删 peer 同步清理其二维码配置。
- 生产实测（fix33，192.168.2.11）：内核 wireguard 模块可用（wg0 10.66.66.1/24、UDP 51820、NAT MASQUERADE+FORWARD 规则，无 wireguard-go 回退）；飞牛隔离 netns+slirp+wireguard-go 客户端经 LAN endpoint 握手成功、ping 隧道网关 3/3 约 1.4ms、NAT 出网 HTTP 1.1.1.1 301 与 DNS 223.5.5.5 应答均经隧道；二维码配置（add_peer 生成）字段正确、插件内嵌 qrcode 库编码后 jsQR 解码与原配置逐字一致、该配置真机握手成功。测完删测试 peer、停服务端恢复默认关不自启，51820/wg0/规则无残留。镜像已同步 ikuaimcp 1.4.5 + wireguard 1.0.5 并装生产；GitHub 推送待 rrall 批准。
- 已知小问题：plugin_list 以 pid 文件判 running，内核模式 wireguard 无进程会误报 running=false（show 接口为准）。

### 插件长跑监控：ikuaimcp plugin_health 1.4.4 + 飞牛侧巡检脚本（build 202701010820）

- ikuaimcp 1.4.3/1.4.4：新增只读工具 plugin_health（工具总数 26）——已装插件逐个报 pid 文件进程及子进程存活、RSS/CPU ticks/fd/线程、主进程年龄、按 pid 归属监听端口、日志大小/年龄/尾部错误行计数与末条错误（截断脱敏）、观测重启计数（两次巡检间 pid 集变化计数，boot_id 变化自动重置基线，状态存自身配置目录 plugin-health.state 600）、异常标记 autostart_not_running/pidfile_dead/stale_pidfile/log_errors/high_rss/high_fds/log_huge/restarted_observed/young_pid；参数 plugin/log_lines/err_warn/rss_warn_mb。1.4.4 修真机发现的 netstat PID/program 端口归属解析与瞬时子进程误报 young_pid。
- 新增 tools/plugin-longrun-check.py：飞牛/LAN 侧定时巡检（MCP token 只读 env IKUAIMCP_TOKEN，不落盘不打印），优先 plugin_health、旧版 ikuaimcp 自动回退 plugin_list+log_tail；告警接口 ALERT_WEBHOOK（JSON）/BARK_URL/WECOM_WEBHOOK（env 配置），状态文件去重（只推新增异常/恢复，重启增量一次性告警），另报 running_not_autostart；退出码 0 无异常/1 有异常/2 不可达，--self-test 覆盖去重逻辑。
- 生产落地（fix33，未重启路由器/其他插件）：镜像注入 ikuaimcp 1.4.4 ipk 并只更新其 plugins.json 条目（version.json 保持 fix33，旧 plugins.json 备份 plugins.json.bak-longrun），plugin_update dry_run 校验后自更新 1.4.2→1.4.4 成功，tools/list=26、plugin_health 真机返回端口归属正确（ikuaimcp 18088/lucky 28081/ttyd 7681）；巡检脚本已放飞牛 ~/ikuai-longrun/ 并实跑两轮（状态文件 600，去重生效）。cron 定时与告警渠道待 rrall 把 token/渠道写进飞牛 600 env 文件后启用（脚本头有 cron 示例），或等 notify 填渠道后由 notify 守护关注常驻插件。
- 首轮巡检异常（2027-01-01 08:0x）：ipv6multi log_errors（尾 200 行错误类 93 行，radvd 与 fe80::20c:29ff:fe7d:11bb 双 RA 参数不一致持续刷日志，日志已 1.37MB；观测重启计数 2、主进程年龄曾只有数秒，守护在反复重启）；lucky log_errors（防火墙状态同步失败 iptables INPUT jump verification failed，07:50 仍在重试；RSS 约 286MB/21 线程/fd 65 偏高需观察增长）；backup 运行中但未开自启（重启即丢）且日志有 NFS 挂载失败 1 条。系统本身健康：load 约 0.48、内存 7.2%、uptime 约 50 分钟。
- 本地验证：tests/ikuaimcp-test.sh ALL PASS（工具数断言更新 24→26，新增 plugin_health 三项检查）；plugin-longrun-check.py --self-test OK。

### notify 1.3.0 / backup 1.3.2 完善（build 202701010758/0813）

- notify 1.3.0：推送/测试发送按 HTTP 状态码+响应体 errcode/ok/code 判定真成功（key 错不再假报，日志带 http 码不落响应体）；未填渠道时管理页待配置引导（Bark/企微/TG 各填什么）+状态文件提示+拒绝启动并说明；未保存修改时测试/启动先拦；校验收紧（企微官方 qyapi 地址、Bark 无 ? 参数、TG token ≥20 位、双探测目标不能相同、WATCH_PLUGINS 无空项、PING_GW yes/no）。
- backup 1.2.0：新装默认种子即飞牛 NFS 异地（/mnt/ikuai-backup + 192.168.2.3:/fs/1000/nfs/data1/ikuai-backup、保留 14 份、校验开，自启默认关待首次验证）；飞牛预设一键填、未配目标预填、测试目标按钮（daemon check：挂载+写探针+已有份数+剩余空间不打包）、恢复说明（sha256 校验/先另备份/解包覆盖/重启确认）、保留策略说明；立即备份/测试/启动前校验配置与并发锁；备份包+sha256 权限 600；尾斜杠归一、挂载点禁系统目录、保留钳制 1-365。
- 本地验证：tests/notify-backup-test.sh ALL PASS（新增 mock curl HTTP400/errcode 不假报、channel_count、backup check 不打包/尾斜杠）；set_config/validate_list 校验矩阵全过；两页 JS node --check 通过。
- 生产实测修正：backup 1.2.0/1.2.1 装生产后 NFS 首挂失败，日志确诊爱快内核无 NFS 客户端（/proc/filesystems 无 nfs、mount No such device）；1.3.0 改 HTTP PUT 上传为默认（飞牛接收端 tools/ikuai-backup-receiver.py 只收路由器 IP/只 PUT/白名单/600/保留14），旧 NFS 默认种子自动迁移。接收端本地实测：探针 200、PUT 201 落盘 600、坏文件名 400、GET 405。
- 生产验证：notify 1.3.0/backup 1.3.2 经 MCP 直推装生产（镜像合并两条目，version.json 保持 fix33）；backup 守护运行中，2027-01-01 08:08 首次异地备份成功落飞牛 /vol1/ikuai-backup/（15.7MB、492 条目、600、sha256 OK；接收目录特意放在 NFS 导出外）。途中修复残留备份锁挡后续备份（1.3.1/1.3.2）。notify 未填渠道/令牌拒绝启动已实测，待 rrall 填渠道+令牌→测试→启动+自启；backup 自启待 rrall 打开。镜像每小时从 GitHub gh-pages 同步，未推送前本地合并会被覆盖，须尽快推送本批。

### 新项目批1：bypass_sync / halink（首版 1.0.0，build 202612312359）+ hy2scale 评估

- 新增 bypass_sync（第 55 个）：分流规则同步自实现（思路参考 joyanhui/ikuai-bypass，未抄其 AGPL 代码）。IP(CIDR)/域名双源表单配置，下载校验去重分片；默认不启动、默认 dry-run 只生成预览 payload 不写路由器；MODE=apply 填管理员账号后经本机 /Action/login+/Action/call 同步 custom_isp/stream_domain，只删改备注 rrall_bypass_ 标记的自有规则，写前备份、写后回读，任一源失败整轮中止保留旧规则。
- 新增 halink（第 56 个）：Home Assistant 接入自实现（只读）。MQTT Discovery 自动建 11 个实体（CPU/内存/负载/运行时长/在线终端/连接数/WAN 速率与累计/WAN 在线，保留消息+遗嘱离线）+ 只绑 LAN 18089 的 /state JSON 供 HA RESTful sensor；默认不启动、MQTT 默认关、必须设令牌，明文 MQTT 暂不支持 TLS。
- hy2scale 评估结论：不打包进本源、不装生产（上游已有 iKuai v4 ipkg；GPL-3.0、默认 admin/admin、自升级、透明捕获改路由，与现有 wireguard/socks5/clash/singbox/tailscale 重叠；要试只在测试机用上游 ipkg）。详见 docs/新项目批1-bypass-HA-hy2scale.md。
- 本地验证：bash tests/bypass-halink-test.sh 20/20（mock 爱快 API dry-run/apply/失败保留、mock MQTT broker、REST 鉴权）；框架模拟装/启/停/卸通过；build.py 打包 ipk 约 18KB/17KB。未真机验证：生产/测试机安装、真实 HA 实体、真实爱快 apply 写规则（首次先 dry-run、测试机 apply）。

### 新项目批3：awesun 评估 / 图标描述完善 / patch 同步审计 / 生产巡检（build 202701010800）

- awesun 向日葵评估：不打包、不装生产。图形版依赖桌面爱快无桌面直接排除；命令行版 sunloginclientshell 虽可按 ddnstod 模式打包，但等于把 root shell 交给贝锐云（闭源不可审计），与已有 SSH/ttyd/Tailscale/ikuaimcp 四条可控通道重叠；要试只在测试机手动验证绑定持久化。详见 docs/新项目批3-awesun-图标描述-patch审计-巡检.md。
- 图标/描述：新增 tools/audit-plugin-meta.py（56 图标齐全/方形≥128/无重复/b64 同步，--check errors=0）；13 个插件描述补默认端口/默认不启动/安全提示（extapi 1.0.4/socks5 1.0.4/socat 1.0.4/syslog 1.0.4/vlmcsd 1.0.4/guestqr 1.0.4/ddnstod 1.0.4/fakesip 1.0.5/tailcat 1.0.5/traffic 1.0.4/vidblock 1.0.4/fnoslink 1.0.4/logcenter 1.0.4，无功能变更）；docs/plugins.md 补漏记 13 个、计数统一 56（README 原 41/docs 原 54）。
- 固件 patch 同步审计：新增 tools/audit-firmware-sync.py（只读，--mirror 对照 version.json/plugins.json 漂移；本地口径镜像已到 fix32，未连镜像实测）；docs/firmware.md 由空文件补齐两变体+五步同步链+当前口径。未打包新固件、未升生产。
- 生产巡检：新增 tools/prod-health-check.py（只读端口+未授权 401+可选镜像检查，基线=2026-12-31 安全审计，退出码 0/1/2）；本地 mock 验证通过，未对生产实际运行。
- 验证：audit-plugin-meta --check errors=0（WARN 23，含 ikuaimcp 描述 791 字待下次精简）；改动插件 12/13 本地打包成功（tailcat 上游 403 已知，CI 构建）；巡检脚本 mock 开/关/镜像/漂移判定正确。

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

- ddnsgo（DDNS-GO 7.0.2，19876 只绑 LAN）、mosdns（5.3.4，DNS 6054）、substore（0.9.0，25500 只绑 LAN）、alist（3.70.0，5244 只绑 LAN，包体约 45MB）、acme（lego 5.10.3，DNS-01/HTTP-01 一次性签发）。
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
