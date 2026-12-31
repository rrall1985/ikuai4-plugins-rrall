# 新项目批1：bypass 分流同步 / Home Assistant 接入 / hy2scale 评估

日期：2026-12-31（插件 build 202612312359）。固件未动；两新插件默认关、默认不自启。

## 1. bypass_sync（分流规则同步，自研）

参考对象 joyanhui/ikuai-bypass 为 AGPL-3.0，本插件只借「远程 IP/域名列表 → 爱快分流规则、备注标记只清理自有规则、定时同步」的思路，未抄其代码，全部 shell 自实现。

与原版的取舍（面向生产机 192.168.2.11 的安全默认）：

- 默认不启动守护、默认 `MODE=dryrun`：只下载、校验、去重、分片，生成
  `out/<tag>.txt`、`out/<tag>.payload.jsonl`（将要发给爱快 API 的完整请求体预览）和
  `out/manifest.tsv` / `status.txt`，不写路由器。
- `MODE=apply` 才写：填爱快管理员账号后经本机 `/Action/login` + `/Action/call`
  同步 `custom_isp`（自定义运营商，IP/CIDR 列表）与 `stream_domain`（域名分流到 wan 接口）。
  只删除备注 `rrall_bypass_<tag>_*` 的自有规则，手动规则不动；写前把现有规则
  `show` 结果备份到配置目录 `backup/show-<时间>.json`（保留 3 份）；写后回读校验片数。
- fail-closed：任一规则源下载失败/有效条目为 0，整轮中止，旧规则与旧预览都不动。
- isp 源写完后仍需在爱快「多线负载」里选该自定义运营商绑定线路（分片时名称带 `-1/-2…`，
  需逐个选；片数 = 条目/CHUNK，CHUNK 默认 500 可调大减少片数）。
- 管理员密码明文存插件配置目录（权限 600），介意就只用 dry-run 手动导入预览。

未验证：apply 写路径只过了本地 mock 爱快 API（登录校验、标记清理、手动规则保留、
回读、失败保留），未在真机写过规则。首次使用顺序：装插件（默认关）→ 填源保存 →
立即同步看 dry-run 预览 → 测试机切 apply 验证后台规则与实际分流 → 再考虑生产 apply。
爱快 4 的 `/Action/call` 字段若与 3.x 不同，apply 会报错中止并留备份，不会静默乱写，
但删除后添加失败时旧标记规则已删，需按备份/预览恢复——所以不要在生产首试。

## 2. halink（Home Assistant 接入，自研）

定位：只读上报，不做控制。HA 侧已有社区集成（如 PraxiGEN/ha_ikuai_connect，
基于爱快 OpenAPI 令牌；dscao/ikuai 等）能做传感器+开关+按钮，但需要 HA 里装
custom component 并给路由器凭据/令牌；本插件走零 HA 侧安装路线：

- MQTT Discovery（推荐）：填 HA 的 MQTT broker（如 Mosquitto add-on）地址/账号，
  HA 启用 MQTT 集成后自动出现 11 个实体：CPU、内存、负载、运行时长、在线终端数、
  连接数、WAN 下载/上传速率与累计流量、WAN 在线 binary_sensor。
  保留消息 + Last-Will 离线，HA 重启/插件停机都能正确显示。
- REST 兜底：只绑 LAN 18089，`GET /state?token=<令牌>` 返回同一份 JSON，
  管理页里有 HA restful sensor 示例；`/health` 无数据探活。
- 默认不启动、MQTT 默认关、必须设令牌（≥8 位）；明文 MQTT（1883），暂不支持 TLS broker。
- WAN 流量按配置的接口名统计（默认 wan1，多拨填主线路）；在线终端数来自 ARP 表，
  是近似值，不等于爱快后台终端列表。

未验证：MQTT 发布过了本地 mock broker（CONNECT 标志/账号/遗嘱、13 条保留消息、
Discovery JSON 合法），未连真实 HA/Mosquitto 验证实体出现；REST /state 本地模拟通过。

## 3. hy2scale 评估（不打包、不装生产）

FrankoonG/hy2scale：Go 写的 Hysteria2 mesh 中继 + Web UI（多跳出口、策略路由、
用户态 VPN 服务端、打洞），GPL-3.0，2026-03 建仓、约 83 star、迭代很快（v1.4.x）。
上游已提供 iKuai v4 的 `.ipkg` 安装包与 OpenWrt LuCI 包。

结论：**不进 rrall 插件源、不装生产**，理由：

- 功能与现有源大面积重叠：WireGuard/SOCKS5/Shadowsocks/Trojan/IKEv2/L2TP/OpenVPN、
  策略路由、终端工具——本源已有 wireguard/socks5/clash/openclash/singbox/tailscale 等
  单功能插件，引入一个全家桶会多一层不可控的路由接管（透明捕获需 NET_ADMIN +
  mangle/TPROXY 改本机与转发流量，生产主路由上风险最高）。
- 安全面大：默认账号 admin/admin、自签证书 Web UI 5565、内置终端、签名自升级
  （绕过本源的版本钉死+sha256 校验）、公网服务清单自动更新。GPL-3.0 再分发二进制
  还要履行源码提供义务，自行打包维护成本高，而上游已有现成 ipkg，重复打包无收益。
- 项目年轻、单人维护、版本 churn 大，生产主路由不适合先行。

若 rrall 想试：只在测试机用上游 Release 的 `.ipkg` 安装（先做快照），装后立即改
admin 密码、只绑 LAN、不开透明捕获，先验证与现有插件/多拨共存，再决定是否需要它
独有的多跳 mesh 出口能力；需要的话再评估以「上游二进制+sha256 钉死+默认关」方式
收进本源（届时处理 GPL 源码提供与自升级禁用）。

## 本批验证汇总

- `bash tests/bypass-halink-test.sh`：20/20（bypass dry-run/apply mock/失败保留/
  配置校验；halink 状态 JSON/Discovery 11 实体/REST 鉴权/MQTT mock broker）。
- 本地框架模拟：两插件 install/show/set_config/start/stop/uninstall；
  bypass 默认无源拒绝启动、halink /state 与 /health 正常、停后端口关闭。
- `build.py --only bypass_sync,halink` 打包成功，ipk 约 18KB/17KB，图标包含两新图标。
- 未做：真机（生产/测试机）安装、真实 HA、真实爱快 apply 写规则——见上文顺序。
