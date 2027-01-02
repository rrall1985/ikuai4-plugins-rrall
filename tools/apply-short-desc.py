#!/usr/bin/env python3
"""Short market description + folded detail for all plugins.

metadata.json: description -> one-line short (market card/popup),
detail -> full original text (firmware folds it under 详情说明),
releasenotes -> version log (firmware folds it under 版本日志).
Idempotent: if detail already present, only re-assert short text.
Bumps patch version + build stamp for changed plugins.
"""
import json, os, sys
from datetime import datetime, timedelta, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHORT = {
 "acl4ssr": "分流规则集管理：多家规则对比选型，生成 mihomo/sing-box 规则片段，支持在线自定义规则。默认不自启。",
 "acme": "ACME 证书签发/续期（lego）：DNS-01/HTTP-01，点启动执行一次。默认不自动启动。",
 "adguard": "AdGuard Home：DNS 广告过滤，管理页 3000 只绑 LAN。注意 DNS 端口避开爱快 53。",
 "adguard_rules": "AdGuard 规则源管理：合并去重生成 hosts/adguard 规则，可推送 AGH。默认不启动。",
 "alist": "AList 网盘聚合：5244 只绑 LAN，数据持久保存。安装需联网下载核心约 45MB。",
 "backup": "定时备份插件与爱快配置，支持飞牛异地备份。开机自启默认关，验证后再开。",
 "bypass_sync": "分流规则同步：下载 IP/域名列表生成预览，默认 dry-run 不写路由器。",
 "clash": "mihomo 核心：混合 7890、面板 9090/ui，YAML 配置保存自动校验。安装需联网。",
 "dae": "⚠实验性：dae eBPF 透明代理，内核要求高于爱快 5.10，大概率启动失败。默认关。",
 "ddnsgo": "DDNS-GO 动态域名：自动更新域名解析，19876 只绑 LAN。",
 "ddnstod": "DDNSTO 内网穿透：填令牌后经官方域名远程访问内网 Web。默认不启动。",
 "dockerpanel": "Docker 面板（危险）：18082 只绑 LAN 必须设令牌，可启停容器。勿转发公网。",
 "easytier": "EasyTier 去中心化组网：TOML 配置，监听 11010。务必改 network_name/secret。",
 "extapi": "扩展 API：18099 只绑 LAN 的只读状态接口，必须设令牌。默认不启动。",
 "fakesip": "FakeSIP：NFQUEUE 把 UDP 伪装成 SIP，内核支持未真机验证。默认不启动。",
 "family": "家庭上网管理：按 MAC/IP 时段封禁与限速，可能与爱快流控冲突。默认不启动。",
 "fnoslink": "飞牛联动：探测 fnOS 是否在线并显示，18084 只绑 LAN 必须设令牌。默认不启动。",
 "frpc": "frp 客户端：内网穿透，TOML 配置在插件页编辑保存后启动。",
 "frps": "frp 服务端：默认监听 7000，TOML 配置。务必设置 auth.token。",
 "guestqr": "访客 WiFi 二维码：填 SSID/密码生成二维码，客人扫码免输密码。无守护进程。",
 "halink": "Home Assistant 接入：爱快状态经 MQTT/JSON 上报 HA，只读。默认不启动。",
 "homeproxy": "HomeProxy 分流面板（mihomo）：订阅/手动节点，混合 7892、面板 9092/ui。安装需联网。",
 "honk": "⚠实验性：honk 透明代理，TC 需内核 6.12+，爱快不满足，可能断网。默认关。",
 "ikuaimcp": "MCP 服务：18088 只绑 LAN 必须设令牌，28 个工具，写操作默认关需 confirm。默认不启动。",
 "ipv6multi": "IPv6 多线：多 WAN 前缀探测、LAN 多前缀分发、源前缀选出口，含 IPv6 防火墙。默认关。",
 "linkease": "易有云 LinkEase：私有云盘/相册备份/远程访问，管理页 8897。",
 "logcenter": "日志中心（只读）：统一查看各插件日志尾部，18086 只绑 LAN 必须设令牌。默认不启动。",
 "lucky": "Lucky 万吉版：DDNS/反代/端口转发/STUN/ACME 等，安装时拉官方最新，管理 16601。",
 "mosdns": "MosDNS：可编程 DNS 转发/分流，监听 LAN 6054，配置在插件页编辑。",
 "msd_lite": "组播转 HTTP（udpxy）：4022 只绑 LAN，播放地址 http://LAN:4022/udp/组播地址:端口。",
 "notify": "通知中心：Bark/企业微信/Telegram 推送，WAN 与插件异常告警。守护默认不启动。",
 "npc": "NPS 客户端：连接 NPS 服务端做内网穿透，填服务端地址与 vkey 后启动。",
 "nps": "NPS 服务端：Web 管理 18080、桥接 8024。启动前务必改管理密码与 public_vkey。",
 "openclash": "OpenClash 形态（mihomo）：混合 7890、面板 9090/ui，透明代理 TPROXY 默认关。安装需联网。",
 "openp2p": "OpenP2P：P2P 内网穿透，填节点名与 Token 后启动，共享带宽默认 0。",
 "passwall": "PassWall 分流（sing-box 表单版）：手动节点或 Sub-Store 订阅，混合 7894、面板 9094/ui。默认关。",
 "pppoe_scan": "PPPoE 扫描：探测接入集中器，点启动扫描一次约 10 秒，非常驻服务。",
 "shellcrash": "ShellCrash 中心部署（mihomo）：全屋透明代理网关，混合 17890、面板 19999/ui。默认关。",
 "singbox": "sing-box 核心：混合 7891、面板 9091/ui，config.json 保存自动校验。安装需联网。",
 "smartdns": "SmartDNS：本地 DNS 加速/分流，监听 LAN 6053，配置在插件页编辑。",
 "socat": "TCP 端口转发：监听 LAN 端口转发到目标，支持 IPv6 目标。默认不启动。",
 "socks5": "SOCKS5 代理服务：1080 只绑 LAN，必须设用户名密码。默认不启动。",
 "speedtest": "定时测速记录：下载测速 + ping，结果记 CSV。注意测速消耗流量。",
 "substore": "Sub-Store 订阅管理：多订阅合并/过滤/转换，支持新协议，3001 只绑 LAN。默认关。",
 "syslog": "日志推送：系统日志实时以 UDP 推送到接收服务器。默认不启动。",
 "tailcat": "Tailcat：无账号 WireGuard 隧道，暴露本地端口，地址即凭证。默认不启动。",
 "tailscale": "Tailscale 组网：填 Auth Key 启动自动登录，UDP 41641。安装需联网下载核心。",
 "traffic": "流量统计：接口流量与在线 IP 采样记 CSV，无监听端口。默认不启动。",
 "ttyd": "网页终端：浏览器打开 root ash，7681 只绑 LAN，必须设访问密码。",
 "upslink": "UPS 联动：探测 UPS 状态并显示，断电动作默认全关。18083 只绑 LAN 必须设令牌。",
 "upsnap": "UpSnap 网络唤醒：8090 只绑 LAN，数据持久保存。勿转发公网。",
 "vidblock": "视频域名拦截：每行一个域名，启动时解析 IP 并丢弃转发流量。默认不启动。",
 "vlmcsd": "KMS 服务：监听 1688，仅供自有设备测试/学习。默认不启动。",
 "vnt": "VNT 客户端：虚拟局域网组网，需 TUN，填服务器/网络编号/密码后启动。",
 "vnts": "VNTS 服务端：组网中继/协调，服务 29872、Web 管理 29871。务必改管理密码。",
 "wanselect": "多WAN测速选线：逐线测速记 CSV，自动切换默认路由默认关。18087 必须设令牌。",
 "wireguard": "WireGuard 服务端+客户端：表单配置、peer 二维码/公钥导入、一键自测。默认关不自启。",
 "wol": "网络唤醒：18081 只绑 LAN 必须设令牌，逐台/全部唤醒，远程入口默认关。",
 "zerotier": "ZeroTier 组网：填 Network ID 启动自动加入，UDP 9993，需在 Central 授权。",
}
NOTE = "说明改短：市场只显示一句话短说明，长文移入详情说明折叠展开，版本日志折叠展开（无功能变更）。"

def main():
    build = datetime.now(timezone(timedelta(hours=8))).strftime("%Y%m%d%H%M")
    changed = []
    for name in sorted(SHORT):
        p = os.path.join(ROOT, "plugins", name, "html", "metadata.json")
        m = json.load(open(p, encoding="utf-8"))
        if m.get("description") == SHORT[name] and m.get("detail"):
            continue
        if not m.get("detail"):
            m["detail"] = m["description"]
        m["description"] = SHORT[name]
        parts = m["version"].split("."); parts[-1] = str(int(parts[-1]) + 1)
        old, m["version"] = m["version"], ".".join(parts)
        m["build"] = build
        note = f"{m['version']}：{NOTE}"
        if not m["releasenotes"].startswith(note):
            m["releasenotes"] = note + m["releasenotes"]
        # keep key order readable: detail right after description
        out = {}
        for k, v in m.items():
            if k == "detail":
                continue
            out[k] = v
            if k == "description":
                out["detail"] = m["detail"]
        with open(p, "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=2); f.write("\n")
        changed.append(f"{name} {old}->{m['version']}")
    print("\n".join(changed)); print(f"changed={len(changed)} build={build}")

if __name__ == "__main__":
    main()
