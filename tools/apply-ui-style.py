#!/usr/bin/env python3
"""Apply the unified plugin management-page style to plugins/*/html/index.html.

All 53 pages share the host template (wrapper/box/box_block, line_edit/
input_tit, btn/btn_blue/btn_green/btn_red) and the host plugin.css /
element.css, which are not in this repo. So this injects one scoped
override block (#app ...) after the host stylesheets: card spacing,
typography, muted/warning text, form controls, buttons, tables, log
<pre>, narrow-screen anti-overflow, and dark mode following the system
(prefers-color-scheme). No markup logic, ids, Vue bindings or scripts
are touched; inline styles in pages stay, the block only restyles them.

Idempotent: re-running replaces the marked block in place.
Usage:
  python3 tools/apply-ui-style.py           # apply style only
  python3 tools/apply-ui-style.py --check   # exit 1 if any page is stale
  python3 tools/apply-ui-style.py --bump [--build YYYYMMDDHHMM]
      # apply + patch version +1, refresh build stamp, prepend release note
      # (only for plugins whose page actually changed)
"""
import argparse, json, os, re, sys
from datetime import datetime, timedelta, timezone

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
START = "<!-- rrall-ui-v1:start -->"
END = "<!-- rrall-ui-v1:end -->"
NOTE = "管理页手机适配：窄屏表单全宽堆叠、16px 输入防 iOS 缩放、表格横向滚动、按钮触控高度、日志区限高；深色模式跟随系统（无功能变更）。"

CSS = """<style>/* rrall-ui-v1: unified plugin page polish; scoped overrides, no logic change */
#app{font-size:14px;line-height:1.6;color:#2b3440}
#app *,#app *::before,#app *::after{box-sizing:border-box}
#app .box_block{padding:20px 24px 24px;background:#fff;border:1px solid #e3e8ef;border-radius:10px;box-shadow:0 1px 4px rgba(31,45,61,.06)}
#app h3{font-size:18px;line-height:1.35;margin:0 0 12px;padding-bottom:10px;border-bottom:1px solid #edf0f4}
#app h4{font-size:15px;margin:22px 0 6px}
#app p{margin:8px 0;line-height:1.7;overflow-wrap:break-word}
#app a{color:#2f7fd0;text-decoration:none}
#app a:hover{text-decoration:underline}
/* muted helper text: was inline #888/#aaa (low contrast), keep hierarchy but readable */
#app [style*="color:#888"],#app [style*="color:#aaa"]{color:#64707d!important;font-size:13px}
#app p[style*="color:#888"] b{color:#2b3440}
/* warnings become callout boxes instead of a wall of red/orange text */
#app p[style*="color:#c00"]{background:#fdf0f0;border:1px solid #f0c4c4;border-left:4px solid #d9534f;border-radius:6px;padding:10px 12px;color:#a94442!important}
#app span[style*="color:#c00"]{color:#c0392b!important}
#app p[style*="color:#b26a00"]{background:#fdf6e9;border:1px solid #ecd9ae;border-left:4px solid #d9a441;border-radius:6px;padding:10px 12px;color:#8a5a00!important}
/* form rows */
#app .line_edit{margin:12px 0;line-height:1.6}
#app .input_tit{padding-right:8px;vertical-align:middle;color:#3d4756;font-weight:500}
#app input,#app select,#app textarea,#app .el-input,#app .el-select,#app .el-switch,#app .el-radio-group,#app .el-radio{vertical-align:middle}
#app .el-input,#app .el-select{max-width:100%}
#app .inptText{min-height:34px;height:auto;padding:6px 10px;background:#fff;color:#2b3440;border:1px solid #ccd4df;border-radius:6px;max-width:100%}
#app select{min-height:34px;border-radius:6px;max-width:100%}
#app textarea{max-width:100%;padding:10px 12px;line-height:1.55;font-size:13px;color:#2b3440;background:#fff;border:1px solid #ccd4df;border-radius:8px}
#app .inptText:focus,#app select:focus,#app textarea:focus,#app .el-input__inner:focus,#app .el-textarea__inner:focus{border-color:#409eff;outline:2px solid rgba(64,158,255,.35);outline-offset:1px}
/* buttons: one size/radius/hover/focus for button and a.btn alike */
#app .btn{min-height:34px;height:auto;padding:7px 16px;border-radius:6px;line-height:1.25;cursor:pointer;vertical-align:middle;transition:filter .15s,box-shadow .15s}
#app .btn:hover{filter:brightness(1.06);box-shadow:0 1px 4px rgba(31,45,61,.18)}
#app .btn:active{filter:brightness(.96)}
#app .btn:focus-visible{outline:2px solid rgba(64,158,255,.6);outline-offset:2px}
#app a.btn{display:inline-flex;align-items:center;text-decoration:none}
/* action row (save/start/stop/...): even gaps, wrap on narrow screens, divider above */
#app div[style="margin-top:16px"]:has(> .btn){display:flex;flex-wrap:wrap;gap:10px;align-items:center;margin-top:20px!important;padding-top:16px;border-top:1px solid #edf0f4}
#app div[style="margin-top:16px"]:has(> .btn)>.margin-l-10{margin-left:0!important}
/* tables, logs, code */
#app table{max-width:100%}
#app th,#app td{padding:6px 8px!important;border-bottom:1px solid #edf0f4}
#app th{font-weight:600;color:#64707d}
#app pre{white-space:pre-wrap;word-break:break-word;background:#f6f8fa;border:1px solid #e3e8ef;border-radius:8px;padding:12px!important;line-height:1.6;color:#3d4756!important;max-height:480px;overflow:auto}
#app code{background:#eef2f7;border-radius:4px;padding:1px 5px;font-size:12.5px;word-break:break-all}
#app details{line-height:1.7}
#app summary{cursor:pointer;padding:4px 0;font-weight:500}
#app img,#app canvas{max-width:100%;height:auto}
#qrcanvas{background:#fff}/* QR must stay on white to scan, also in dark mode */
@media (max-width:640px){
  #app .box_block{padding:16px 14px 18px;border-radius:8px}
  #app h3{font-size:16px}
  #app .line_edit{margin:10px 0}
  #app .input_tit{display:block;width:auto!important;text-align:left;margin-bottom:4px;padding-right:0}
  /* 16px inputs stop iOS Safari focus auto-zoom; full-width fields stack */
  #app input,#app select,#app textarea,#app .el-input__inner{font-size:16px}
  #app textarea{width:100%!important}
  #app .el-input,#app .el-select{display:block;width:100%!important;margin:4px 0}
  #app .el-radio-group{display:flex;flex-wrap:wrap;gap:6px 14px}
  #app .el-radio,#app .el-checkbox{margin-right:0;padding:4px 0}
  /* wide data tables scroll sideways instead of crushing/overflowing */
  #app table{display:block;overflow-x:auto;-webkit-overflow-scrolling:touch}
  #app th,#app td{white-space:nowrap}
  /* touch targets */
  #app .btn{min-height:40px;padding:9px 12px}
  #app div[style="margin-top:16px"]:has(> .btn)>.btn{flex:1 1 40%}
  #app summary{min-height:32px}
  #app pre{font-size:12px;max-height:320px;padding:10px!important}
  #app img{max-width:80vw}
}
@media (prefers-color-scheme:dark){
  :root{color-scheme:dark}
  body{background:#14181f}
  #app{color:#dbe1ea}
  #app .box_block{background:#1c212b;border-color:#2c333f;box-shadow:none}
  #app h3{color:#f0f3f8;border-bottom-color:#2c333f}
  #app h4{color:#e6ebf2}
  #app a{color:#6db3f2}
  #app [style*="color:#888"],#app [style*="color:#aaa"]{color:#9aa6b5!important}
  #app p[style*="color:#888"] b{color:#e6ebf2}
  #app p[style*="color:#c00"]{background:#2b1d20;border-color:#5a2e33;border-left-color:#d9534f;color:#f0a8a8!important}
  #app span[style*="color:#c00"]{color:#f08a8a!important}
  #app p[style*="color:#b26a00"]{background:#2b2417;border-color:#5c4a26;border-left-color:#d9a441;color:#e8c37a!important}
  #app div[style*="background:#fdecea"]{background:#2b1d20!important;border-color:#a94442!important;color:#f0a8a8!important}
  #app .input_tit{color:#c3ccd8}
  #app .inptText,#app select,#app textarea,#app .el-input__inner,#app .el-textarea__inner{background:#232936;color:#e6ebf2;border-color:#39424f}
  #app ::placeholder{color:#7c8798}
  #app .el-radio,#app .el-checkbox{color:#c3ccd8}
  #app .btn:not(.btn_blue):not(.btn_green):not(.btn_red){background:#2a3140;color:#e6ebf2;border:1px solid #3c4656}
  #app div[style="margin-top:16px"]:has(> .btn){border-top-color:#2c333f}
  #app th,#app td{border-bottom-color:#2c333f}
  #app th{color:#9aa6b5}
  #app pre{background:#161b23;border-color:#2c333f;color:#c9d3df!important}
  #app code{background:#262e3b;color:#dbe7f5}
  /* Element UI poppers are appended to <body>, outside #app */
  .el-select-dropdown,.el-popper{background:#232936;border-color:#39424f}
  .el-select-dropdown__item{color:#dbe1ea}
  .el-select-dropdown__item.hover,.el-select-dropdown__item:hover{background:#2c3544}
  .el-select-dropdown__item.selected{color:#6db3f2}
}
@media print{body{background:#fff}#app .box_block{box-shadow:none;border:none}}
</style>"""
BLOCK = START + "\n" + CSS + "\n" + END


def polish(html):
    out = html
    out = out.replace("<html>", '<html lang="zh-CN">', 1)
    if 'name="viewport"' not in out:
        out = out.replace('<meta charset="utf-8">',
                          '<meta charset="utf-8">\n<meta name="viewport" content="width=device-width, initial-scale=1">', 1)
    if START in out:
        out = re.sub(re.escape(START) + r".*?" + re.escape(END), BLOCK, out, flags=re.S)
    else:
        anchor = '<link rel="stylesheet" href="../../static/css/element.css">'
        assert anchor in out, "host element.css link not found"
        out = out.replace(anchor, anchor + "\n" + BLOCK, 1)
    return out


def bump(meta_path, build):
    meta = json.load(open(meta_path, encoding="utf-8"))
    parts = meta["version"].split(".")
    parts[-1] = str(int(parts[-1]) + 1)
    old = meta["version"]
    meta["version"] = ".".join(parts)
    meta["build"] = build
    if not meta["releasenotes"].startswith(NOTE):
        meta["releasenotes"] = NOTE + meta["releasenotes"]
    with open(meta_path, "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=4)
        f.write("\n")
    return old, meta["version"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--bump", action="store_true")
    ap.add_argument("--build", default=None, help="YYYYMMDDHHMM, default now (UTC+8)")
    ap.add_argument("--exclude", default="", help="comma-separated plugin names to skip")
    args = ap.parse_args()
    build = args.build or datetime.now(timezone(timedelta(hours=8))).strftime("%Y%m%d%H%M")
    assert re.fullmatch(r"\d{12}", build), build
    exclude = {x for x in args.exclude.split(",") if x}
    plugins = [n for n in sorted(os.listdir(os.path.join(REPO, "plugins")))
               if n not in exclude]
    changed, stale = [], []
    for name in plugins:
        page = os.path.join(REPO, "plugins", name, "html", "index.html")
        html = open(page, encoding="utf-8").read()
        new = polish(html)
        if new == html:
            continue
        stale.append(name)
        if args.check:
            continue
        open(page, "w", encoding="utf-8").write(new)
        ver = ""
        if args.bump:
            old, newv = bump(os.path.join(REPO, "plugins", name, "html", "metadata.json"), build)
            ver = f" {old} -> {newv} build {build}"
        changed.append(name + ver)
    if args.check:
        print(f"stale: {len(stale)}/{len(plugins)} {stale}")
        sys.exit(1 if stale else 0)
    print(f"changed {len(changed)}/{len(plugins)}")
    for c in changed:
        print(" ", c)


if __name__ == "__main__":
    main()
