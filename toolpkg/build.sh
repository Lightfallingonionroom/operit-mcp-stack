#!/bin/sh
# 从 toolpkg/src 打出一个可直接导入 Operit 的 .toolpkg
#
# 用法：
#   sh toolpkg/build.sh              # 输出 toolpkg/service_hub.toolpkg
#   sh toolpkg/build.sh /tmp/x.toolpkg
#
# 为什么不用 zip 命令：Android 上的 busybox zip 会把条目顺序和权限写得五花八门，
# 同一个源码打两次体积都不一样。这里固定用 python3 的 zipfile：条目按路径排序、
# 统一 0644、逐条目显式设 DEFLATE，结果可重现。

set -e

HERE=$(cd "$(dirname "$0")" && pwd)
SRC="$HERE/src"
OUT="${1:-$HERE/service_hub.toolpkg}"

[ -d "$SRC" ] || { echo "ERR: 找不到 $SRC"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "ERR: 需要 python3"; exit 1; }

python3 - "$SRC" "$OUT" <<'PY'
import os, sys, zipfile, hashlib

src, out = sys.argv[1], sys.argv[2]
if os.path.exists(out):
    os.remove(out)

# 必须打进去的文件，缺一个都算失败
REQUIRED = ["main.js", "manifest.json",
            "packages/hub_ctl.js", "ui/panel/index.ui.js"]

entries = []
for root, dirs, files in os.walk(src):
    dirs.sort()
    for f in sorted(files):
        p = os.path.join(root, f)
        rel = os.path.relpath(p, src).replace(os.sep, "/")
        entries.append((rel, p))
entries.sort()

found = [e[0] for e in entries]
for r in REQUIRED:
    if r not in found:
        sys.exit("ERR: 缺少必需文件 %s" % r)

# 注意：zipfile.ZipInfo 的 compress_type 默认是 ZIP_STORED，
# 它会盖掉 ZipFile(compression=...) 的设置，导致打出来是不压缩的大包。
# 所以每个条目都要自己设一次。
z = zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED)
for rel, p in entries:
    zi = zipfile.ZipInfo(rel, date_time=(2026, 1, 1, 0, 0, 0))
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = 0o644 << 16
    with open(p, "rb") as fh:
        z.writestr(zi, fh.read(), compress_type=zipfile.ZIP_DEFLATED)
z.close()

raw = open(out, "rb").read()
print("打包完成: %s" % out)
print("  条目 %d 个: %s" % (len(entries), ", ".join(found)))
print("  体积 %d B" % len(raw))
print("  sha256 %s" % hashlib.sha256(raw).hexdigest())

# 自检：读回来验证一遍，别把坏包交给用户
z = zipfile.ZipFile(out)
bad = z.testzip()
if bad:
    sys.exit("ERR: 压缩包损坏于 %s" % bad)
for rel, _ in entries:
    info = z.getinfo(rel)
    if info.compress_type != zipfile.ZIP_DEFLATED:
        sys.exit("ERR: %s 没走 DEFLATE" % rel)
print("  自检通过（条目齐全、可解压、全部 DEFLATE）")
PY
