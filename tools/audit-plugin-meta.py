#!/usr/bin/env python3
"""Audit plugin icons/descriptions/docs coverage. Read-only, stdlib only.

Usage: python3 tools/audit-plugin-meta.py [--check]
  default: print report, exit 0
  --check: exit 1 if any ERROR (missing/invalid icon, b64 mismatch,
           duplicate icon, missing metadata fields, plugin absent
           from README.md or docs/plugins.md, stale plugin count)
Warnings (short/long description, no port/default-state hint) never fail:
some plugins legitimately have no listening port.
"""
import base64, glob, hashlib, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def png_size(data):
    if len(data) > 24 and data[:8] == b"\x89PNG\r\n\x1a\n":
        return int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")
    return None

def main():
    check = "--check" in sys.argv
    errors, warnings = [], []
    metas = {}
    for p in sorted(glob.glob(os.path.join(ROOT, "plugins/*/html/metadata.json"))):
        try:
            m = json.load(open(p, encoding="utf-8"))
        except Exception as e:
            errors.append(f"{p}: invalid JSON {e}"); continue
        metas[m.get("name", p)] = m
        for field in ("name", "alias", "version", "build", "description", "releasenotes"):
            if not m.get(field):
                errors.append(f"{m.get('name')}: metadata missing {field}")
    readme = open(os.path.join(ROOT, "README.md"), encoding="utf-8").read()
    plist = open(os.path.join(ROOT, "docs/plugins.md"), encoding="utf-8").read()
    icon_hashes = {}
    for name, m in sorted(metas.items()):
        logo = os.path.join(ROOT, "plugins", name, "html/logo.png")
        if not os.path.exists(logo):
            errors.append(f"{name}: logo.png missing"); continue
        data = open(logo, "rb").read()
        size = png_size(data)
        if not size:
            errors.append(f"{name}: logo.png is not a PNG")
        elif size[0] != size[1] or size[0] < 128:
            errors.append(f"{name}: logo {size[0]}x{size[1]}, want square >=128")
        h = hashlib.md5(data).hexdigest()
        if h in icon_hashes:
            errors.append(f"{name}: logo duplicates {icon_hashes[h]}")
        icon_hashes[h] = name
        b64p = logo + ".b64"
        if not os.path.exists(b64p):
            errors.append(f"{name}: logo.png.b64 missing")
        else:
            try:
                if base64.b64decode(open(b64p).read().strip()) != data:
                    errors.append(f"{name}: logo.png.b64 out of sync with logo.png")
            except Exception:
                errors.append(f"{name}: logo.png.b64 undecodable")
        if name not in readme:
            errors.append(f"{name}: absent from README.md")
        if name not in plist:
            errors.append(f"{name}: absent from docs/plugins.md")
        d = m.get("description", "")
        if len(d) < 20:
            warnings.append(f"{name}: description short ({len(d)} chars)")
        if len(d) > 90:
            warnings.append(f"{name}: description long ({len(d)} chars), market shows short only, move long text to detail")
        if not re.search(r"\d{4,5}", d):
            warnings.append(f"{name}: description has no port number (ok if no listener)")
        if "默认" not in d:
            warnings.append(f"{name}: description does not state default on/off")
    n = len(metas)
    for label, text in (("README.md", readme), ("docs/plugins.md", plist),
                        ("docs/README.md", open(os.path.join(ROOT, "docs/README.md"), encoding="utf-8").read())):
        for claimed in re.findall(r"：(\d+) 个插件|插件共 (\d+) 个|插件清单（(\d+) 个）", text):
            claimed = next(g for g in claimed if g)
            if int(claimed) != n:
                errors.append(f"{label}: claims {claimed} plugins, actual {n}")
    print(f"plugins: {n}, icons: {len(icon_hashes)} unique")
    for e in errors: print("ERROR", e)
    for w in warnings: print("WARN ", w)
    print(f"errors={len(errors)} warnings={len(warnings)}")
    return 1 if (check and errors) else 0

if __name__ == "__main__":
    sys.exit(main())
