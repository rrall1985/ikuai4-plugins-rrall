#!/usr/bin/env python3
"""Build iKuai plugin source: plugins/*/ -> ipk/*.ipk + plugins.json + img.tar.gz
Pure stdlib. Usage: python3 build.py [--out DIR] [--plugins DIR]
Plugin layout: plugins/<name>/html/metadata.json (+index.html,logo.png),
install.sh, uninstall.sh, script/, bin/...
Optional plugins/<name>/binary.json {url,sha256,dest}: downloaded+verified at build.
For upstream .tar.gz releases use {url,sha256,members:[{member,dest},...]}:
the archive sha256 is verified, then each member is extracted to dest.
ipk naming (framework plugin_pgstore.sh): compatibility contains "all" ->
  ipk/plugin-<name>-v<version>-Build<build>.ipk
else per arch -> ipk/plugin-<name>-<arch>-v<version>-Build<build>.ipk
"""
import argparse, base64, gzip, hashlib, io, json, os, re, sys, tarfile, urllib.request

def fetch_binary(pdir):
    spec_path = os.path.join(pdir, "binary.json")
    if not os.path.exists(spec_path):
        return
    spec = json.load(open(spec_path, encoding="utf-8"))
    members = spec.get("members")
    if not members:
        dest = os.path.join(pdir, spec["dest"])
        if os.path.exists(dest):
            data = open(dest, "rb").read()
            if hashlib.sha256(data).hexdigest() == spec["sha256"]:
                return
            print(f"binary hash mismatch, refetching {dest}")
    elif all(os.path.exists(os.path.join(pdir, m["dest"])) for m in members):
        return
    print(f"downloading {spec['url']}")
    data = urllib.request.urlopen(spec["url"], timeout=120).read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != spec["sha256"]:
        sys.exit(f"sha256 mismatch for {spec['url']}: {digest} != {spec['sha256']}")
    if not members:
        dest = os.path.join(pdir, spec["dest"])
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        open(dest, "wb").write(data)
        os.chmod(dest, 0o755)
        return
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tf:
        names = {n.lstrip("./"): n for n in tf.getnames()}
        for m in members:
            key = m["member"].lstrip("./")
            if key not in names:
                sys.exit(f"{spec['url']}: member {m['member']} not in archive")
            src = tf.extractfile(names[key])
            if src is None:
                sys.exit(f"{spec['url']}: member {m['member']} is not a file")
            dest = os.path.join(pdir, m["dest"])
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            open(dest, "wb").write(src.read())
            os.chmod(dest, 0o755)

def add_tree(tf, pdir):
    for base, dirs, files in os.walk(pdir):
        dirs.sort()
        for fn in sorted(files):
            if fn == "binary.json" or fn.endswith((".pyc", "~")):
                continue
            full = os.path.join(base, fn)
            arc = "./" + os.path.relpath(full, pdir).replace(os.sep, "/")
            ti = tf.gettarinfo(full, arc)
            ti.mtime = 0; ti.uid = ti.gid = 0; ti.uname = ti.gname = "root"
            if fn.endswith(".sh") or "/bin/" in arc:
                ti.mode = 0o755
            with open(full, "rb") as fh:
                tf.addfile(ti, fh)

def write_targz(path, fill):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w") as tf:
        fill(tf)
    with open(path, "wb") as out:
        with gzip.GzipFile(filename="", mode="wb", fileobj=out, mtime=0) as gz:
            gz.write(buf.getvalue())

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="build")
    ap.add_argument("--plugins", default="plugins")
    args = ap.parse_args()
    os.makedirs(os.path.join(args.out, "ipk"), exist_ok=True)
    entries, icons = [], {}
    for name in sorted(os.listdir(args.plugins)):
        pdir = os.path.join(args.plugins, name)
        meta_path = os.path.join(pdir, "html", "metadata.json")
        if not os.path.isdir(pdir) or not os.path.exists(meta_path):
            continue
        meta = json.load(open(meta_path, encoding="utf-8"))
        for k in ("name","alias","manufacturer","version","type","description",
                  "releasenotes","build","compatibility"):
            if k not in meta:
                sys.exit(f"{name}: metadata missing {k}")
        if meta["name"] != name:
            sys.exit(f"{name}: metadata name {meta['name']} != dir name")
        if not re.fullmatch(r"\d+(\.\d+){1,3}", meta["version"]):
            sys.exit(f"{name}: bad version {meta['version']}")
        if not re.fullmatch(r"\d{12}", str(meta["build"])):
            sys.exit(f"{name}: build must be 12 digits YYYYMMDDHHMM")
        fetch_binary(pdir)
        logo = os.path.join(pdir, "html", "logo.png")
        if not os.path.exists(logo) and os.path.exists(logo + ".b64"):
            # icons are stored base64 in git (binary not pushed), restore at build
            data = base64.b64decode(open(logo + ".b64", encoding="utf-8").read())
            open(logo, "wb").write(data)
        if os.path.exists(logo):
            icons[name + ".png"] = open(logo, "rb").read()
        compat = meta["compatibility"]
        targets = [None] if "all" in compat else compat
        for arch in targets:
            fn = (f"plugin-{name}-v{meta['version']}-Build{meta['build']}.ipk" if arch is None
                  else f"plugin-{name}-{arch}-v{meta['version']}-Build{meta['build']}.ipk")
            write_targz(os.path.join(args.out, "ipk", fn), lambda tf, p=pdir: add_tree(tf, p))
            print("built", fn)
        entry = {k: meta[k] for k in ("name","alias","manufacturer","version","type",
                 "description","releasenotes","build","compatibility")}
        if "upgradetype" in meta:
            entry["upgradetype"] = meta["upgradetype"]
        entries.append(entry)
    with open(os.path.join(args.out, "plugins.json"), "w", encoding="utf-8") as fh:
        json.dump(entries, fh, ensure_ascii=False, indent=4)
        fh.write("\n")
    def fill_icons(tf):
        for arc in sorted(icons):
            data = icons[arc]
            ti = tarfile.TarInfo(arc)
            ti.size = len(data); ti.mtime = 0; ti.mode = 0o644
            ti.uid = ti.gid = 0; ti.uname = ti.gname = "root"
            tf.addfile(ti, io.BytesIO(data))
    write_targz(os.path.join(args.out, "img.tar.gz"), fill_icons)
    open(os.path.join(args.out, ".nojekyll"), "w").close()
    print(f"done: {len(entries)} plugin(s) -> {args.out}/")

if __name__ == "__main__":
    main()
