#!/usr/bin/env python3
"""Build iKuai plugin source: plugins/*/ -> ipk/*.ipk + plugins.json + img.tar.gz
Pure stdlib. Usage: python3 build.py [--out DIR] [--plugins DIR]
                     [--offline] [--mirror] [--only name1,name2]
Plugin layout: plugins/<name>/html/metadata.json (+index.html,logo.png),
install.sh, uninstall.sh, script/, bin/...
Optional plugins/<name>/binary.json {url,sha256,dest}: downloaded+verified at build.
For upstream .tar.gz releases use {url,sha256,members:[{member,dest},...]}:
the archive sha256 is verified, then each member is extracted to dest.

Large binaries: a binary.json item with "install_time": true is NOT packed
into the ipk (keeps ipk <20MB so the jsDelivr CDN mirror can serve it).
Instead build.py generates script/download-manifest.sh from binary.json and
copies shared/fetch-binary.sh into the ipk; install.sh runs it at install
time to download the pinned upstream file (LAN mirror cache first, upstream
fallback), verify sha256, and only then move it into place.
  --offline  pack install_time binaries into the ipk anyway (full offline
             package, >20MB, install needs no network)
  --mirror   also emit mirror/<sha256>/<basename> copies of install_time
             downloads under --out, to populate the LAN mirror cache
             (http://192.168.2.3:18080/mirror/<sha256>/<basename>)
  --only     build only these plugins (plugins.json then lists only them;
             for local verification, not for publishing a source)
ipk naming (framework plugin_pgstore.sh): compatibility contains "all" ->
  ipk/plugin-<name>-v<version>-Build<build>.ipk
else per arch -> ipk/plugin-<name>-<arch>-v<version>-Build<build>.ipk
"""
import argparse, base64, gzip, hashlib, io, json, lzma, os, re, shlex, sys, tarfile, time, urllib.error, urllib.request, zipfile

REPO_DIR = os.path.dirname(os.path.abspath(__file__))
IPK_WARN_BYTES = 20_000_000  # jsDelivr single-file limit is ~20MB
INSTALL_TIME_KINDS = ("tar.gz", "gzip", "raw", "zip")

def _download_verified(url, sha256):
    print(f"downloading {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (X11; Linux x86_64) ikuai4-plugins-build"})
    # Upstream release downloads intermittently 403/timeout from CI runners;
    # retry with backoff instead of failing the whole source publish.
    for attempt in range(6):
        try:
            data = urllib.request.urlopen(req, timeout=180).read()
            break
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            if attempt == 5:
                raise
            wait = 5 * (attempt + 1)
            print(f"download failed ({e}), retry {attempt + 1}/5 in {wait}s: {url}")
            time.sleep(wait)
    digest = hashlib.sha256(data).hexdigest()
    if digest != sha256:
        sys.exit(f"sha256 mismatch for {url}: {digest} != {sha256}")
    return data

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
    data = _download_verified(spec["url"], spec["sha256"])
    if spec.get("gzip"):
        _write_dest(pdir, spec["dest"], gzip.decompress(data)); return
    if not members and not spec.get("extract_all"):
        _write_dest(pdir, spec["dest"], data); return
    kind = spec.get("archive", "tar.gz")
    files = {}
    if kind == "zip":
        with zipfile.ZipFile(io.BytesIO(data)) as zf:
            files = {n.lstrip("./"): zf.read(n) for n in zf.namelist() if not n.endswith("/")}
    elif kind == "ipk":
        # OpenWrt ipk: outer tar.gz containing data.tar.gz
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tf:
            inner = None
            for m in tf.getmembers():
                if os.path.basename(m.name) == "data.tar.gz" and m.isfile():
                    inner = tf.extractfile(m).read()
            assert inner, "ipk: data.tar.gz not found"
        with tarfile.open(fileobj=io.BytesIO(inner), mode="r:gz") as tf:
            for m in tf.getmembers():
                if m.isfile():
                    files[m.name.lstrip("./")] = tf.extractfile(m).read()
                elif m.issym() or m.islnk():
                    files[m.name.lstrip("./")] = ("symlink", m.linkname)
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

def binary_items(pdir):
    spec_path = os.path.join(pdir, "binary.json")
    if not os.path.exists(spec_path):
        return []
    spec = json.load(open(spec_path, encoding="utf-8"))
    return spec.get("downloads", [spec])

def item_kind(item):
    if item.get("gzip"):
        return "gzip"
    if item.get("extract_all"):
        return "extract_all"
    if item.get("archive"):
        return item["archive"]
    return "tar.gz" if item.get("members") else "raw"

def item_dests(item):
    if item.get("members"):
        return [m["dest"] for m in item["members"]]
    return [item["dest"]]

def install_time_items(pdir, name):
    items = [it for it in binary_items(pdir) if it.get("install_time")]
    for it in items:
        kind = item_kind(it)
        if kind not in INSTALL_TIME_KINDS:
            sys.exit(f"{name}: install_time kind {kind!r} unsupported "
                     f"(supported: {', '.join(INSTALL_TIME_KINDS)}); "
                     "pack it at build time or extend shared/fetch-binary.sh")
        if not re.fullmatch(r"[0-9a-f]{64}", it.get("sha256", "")):
            sys.exit(f"{name}: install_time item bad sha256: {it.get('url')}")
        if not it.get("url", "").startswith("https://"):
            sys.exit(f"{name}: install_time url must be https: {it.get('url')}")
        for dest in item_dests(it):
            if dest.startswith("/") or ".." in dest.split("/"):
                sys.exit(f"{name}: install_time bad dest {dest}")
    return items

def fetch_binary(pdir, offline=False):
    for item in binary_items(pdir):
        if item.get("install_time") and not offline:
            continue  # downloaded at install time, not packed (see docstring)
        _fetch_one(pdir, item)

def download_manifest(items):
    lines = ["# generated by build.py from binary.json - do not edit",
             "# fetch_one '<url>' '<sha256>' '<kind>' '<member=dest;...>'"]
    for it in items:
        if it.get("members"):
            mapping = ";".join(f"{m['member']}={m['dest']}" for m in it["members"])
        else:
            mapping = f"={it['dest']}"
        lines.append("fetch_one {} {} {} {}".format(
            shlex.quote(it["url"]), shlex.quote(it["sha256"]),
            shlex.quote(item_kind(it)), shlex.quote(mapping)))
    return ("\n".join(lines) + "\n").encode()

def emit_mirror(items, out_dir):
    for it in items:
        base = os.path.basename(it["url"].split("?")[0])
        dest = os.path.join(out_dir, "mirror", it["sha256"], base)
        if os.path.exists(dest) and \
                hashlib.sha256(open(dest, "rb").read()).hexdigest() == it["sha256"]:
            print("mirror cache ok", dest)
            continue
        data = _download_verified(it["url"], it["sha256"])
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        open(dest, "wb").write(data)
        print("mirror cache wrote", dest, len(data))

def add_tree(tf, pdir, exclude=(), virtual=None):
    exclude = set(exclude)
    for base, dirs, files in os.walk(pdir):
        dirs.sort()
        # never pack install-time staging/stamps left in the source tree
        dirs[:] = [d for d in dirs if d != ".downloaded" and not d.startswith(".fetch.")]
        for fn in sorted(files):
            if fn == "binary.json" or fn.endswith((".pyc", "~", ".b64")):
                continue
            full = os.path.join(base, fn)
            rel = os.path.relpath(full, pdir).replace(os.sep, "/")
            if rel in exclude:
                continue
            arc = "./" + rel
            ti = tf.gettarinfo(full, arc)
            ti.mtime = 0; ti.uid = ti.gid = 0; ti.uname = ti.gname = "root"
            if fn.endswith(".sh") or "/bin/" in arc:
                ti.mode = 0o755
            with open(full, "rb") as fh:
                tf.addfile(ti, fh)
    for rel, data in sorted((virtual or {}).items()):
        ti = tarfile.TarInfo("./" + rel)
        ti.size = len(data); ti.mtime = 0
        ti.uid = ti.gid = 0; ti.uname = ti.gname = "root"
        ti.mode = 0o755 if rel.endswith(".sh") else 0o644
        tf.addfile(ti, io.BytesIO(data))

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
    ap.add_argument("--offline", action="store_true",
                    help="pack install_time binaries into ipk (full offline package)")
    ap.add_argument("--mirror", action="store_true",
                    help="emit mirror/<sha256>/<file> cache copies under --out")
    ap.add_argument("--only", default="",
                    help="comma-separated plugin names to build (verification only)")
    args = ap.parse_args()
    only = {s.strip() for s in args.only.split(",") if s.strip()}
    os.makedirs(os.path.join(args.out, "ipk"), exist_ok=True)
    entries, icons = [], {}
    for name in sorted(os.listdir(args.plugins)):
        if only and name not in only:
            continue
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
        it_items = install_time_items(pdir, name)
        fetch_binary(pdir, offline=args.offline)
        if args.mirror and it_items:
            emit_mirror(it_items, args.out)
        # install_time dests are excluded from the ipk unless --offline;
        # either way the ipk carries the downloader + manifest, and offline
        # packages also carry stamps so install skips the download.
        exclude, virtual = [], {}
        if it_items:
            fetcher = os.path.join(REPO_DIR, "shared", "fetch-binary.sh")
            if not os.path.exists(fetcher):
                sys.exit(f"{name}: {fetcher} missing (needed for install_time)")
            virtual["script/fetch-binary.sh"] = open(fetcher, "rb").read()
            virtual["script/download-manifest.sh"] = download_manifest(it_items)
            if args.offline:
                for it in it_items:
                    virtual[f".downloaded/{it['sha256']}"] = (it["url"] + "\noffline\n").encode()
            else:
                exclude = [d for it in it_items for d in item_dests(it)]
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
            path = os.path.join(args.out, "ipk", fn)
            write_targz(path, lambda tf, p=pdir, e=exclude, v=virtual: add_tree(tf, p, e, v))
            size = os.path.getsize(path)
            print("built", fn, size)
            if size > IPK_WARN_BYTES:
                print(f"WARNING: {fn} is {size} bytes (>20MB): jsDelivr mirror "
                      "cannot serve it; consider install_time split or --offline only")
        entry = {k: meta[k] for k in ("name","alias","manufacturer","version","type",
                 "description","releasenotes","build","compatibility")}
        if meta.get("detail"):
            entry["detail"] = meta["detail"]  # long text, market folds it (fix41+)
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
