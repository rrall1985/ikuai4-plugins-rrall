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
import argparse, base64, gzip, hashlib, io, json, lzma, os, re, sys, tarfile, urllib.request, zipfile

def _write_dest(pdir, dest, data):
    full = os.path.join(pdir, dest)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    open(full, "wb").write(data)
    os.chmod(full, 0o755)

def _fetch_one(pdir, spec):
    members = spec.get("members")
    if spec.get("extract_all"):
        # whole archive -> dest dir (e.g. web UI static files), strip_prefix removed
        if os.path.exists(os.path.join(pdir, spec["dest"], "index.html")):
            return
    elif not members:
        dest = os.path.join(pdir, spec["dest"])
        if os.path.exists(dest) and spec.get("gzip"):
            return
        if os.path.exists(dest):
            data = open(dest, "rb").read()
            if hashlib.sha256(data).hexdigest() == spec["sha256"]:
                return
    elif all(os.path.exists(os.path.join(pdir, m["dest"])) for m in members):
        return
    print(f"downloading {spec['url']}")
    req = urllib.request.Request(spec["url"], headers={"User-Agent": "Mozilla/5.0 (X11; Linux x86_64) ikuai4-plugins-build"})
    data = urllib.request.urlopen(req, timeout=180).read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != spec["sha256"]:
        sys.exit(f"sha256 mismatch for {spec['url']}: {digest} != {spec['sha256']}")
    if spec.get("gzip"):
        _write_dest(pdir, spec["dest"], gzip.decompress(data)); return
    if not members and not spec.get("extract_all"):
        _write_dest(pdir, spec["dest"], data); return
    kind = spec.get("archive", "tar.gz")
    files = {}
    if kind == "zip":
        with zipfile.ZipFile(io.BytesIO(data)) as zf:
            files = {n.lstrip("./"): zf.read(n) for n in zf.namelist() if not n.endswith("/")}
    elif kind == "deb":
        # ar archive containing data.tar.xz|gz|zst-less variants
        assert data[:8] == b"!<arch>\n", "not a deb"
        off, payload = 8, None
        while off < len(data):
            hdr = data[off:off+60]
            if len(hdr) < 60: break
            name = hdr[0:16].decode().strip().rstrip("/")
            size = int(hdr[48:58].decode().strip())
            body = data[off+60:off+60+size]
            if name.startswith("data.tar"):
                payload = (name, body)
            off += 60 + size + (size % 2)
        name, body = payload
        if name.endswith(".xz"): body = lzma.decompress(body)
        elif name.endswith(".gz"): body = gzip.decompress(body)
        with tarfile.open(fileobj=io.BytesIO(body), mode="r:") as tf:
            for m in tf.getmembers():
                if m.isfile():
                    files[m.name.lstrip("./")] = tf.extractfile(m).read()
                elif m.issym() or m.islnk():
                    files[m.name.lstrip("./")] = ("symlink", m.linkname)
    else:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tf:
            for m in tf.getmembers():
                if m.isfile():
                    files[m.name.lstrip("./")] = tf.extractfile(m).read()
                elif m.issym() or m.islnk():
                    files[m.name.lstrip("./")] = ("symlink", m.linkname)
    if spec.get("extract_all"):
        strip = spec.get("strip_prefix", "")
        for key in sorted(files):
            if strip and not key.startswith(strip):
                continue
            rel = key[len(strip):] if strip else key
            if not rel or ".." in rel.split("/"):
                continue
            val = files[key]
            if isinstance(val, tuple):
                continue
            _write_dest(pdir, os.path.join(spec["dest"], rel), val)
        return
    for m in members:
        key = m["member"].lstrip("./")
        if key not in files:
            # fallback: unique file with same basename (goreleaser layout variance)
            base = os.path.basename(key)
            cands = [k for k in files if os.path.basename(k) == base]
            if len(cands) == 1:
                key = cands[0]
            else:
                sys.exit(f"{spec['url']}: member {m['member']} not in archive")
        val = files[key]
        hops = 0
        while isinstance(val, tuple) and hops < 5:  # resolve symlink inside archive
            target = os.path.normpath(os.path.join(os.path.dirname(key), val[1]))
            val = files[target]; key = target; hops += 1
        _write_dest(pdir, m["dest"], val)

def fetch_binary(pdir):
    spec_path = os.path.join(pdir, "binary.json")
    if not os.path.exists(spec_path):
        return
    spec = json.load(open(spec_path, encoding="utf-8"))
    for item in spec.get("downloads", [spec]):
        _fetch_one(pdir, item)

def add_tree(tf, pdir):
    for base, dirs, files in os.walk(pdir):
        dirs.sort()
        for fn in sorted(files):
            if fn == "binary.json" or fn.endswith((".pyc", "~", ".b64")):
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
