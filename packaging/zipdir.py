#!/usr/bin/env python3
"""Zip a staged release folder the same way every time.

    python3 packaging/zipdir.py OUT.zip PARENT NAME EPOCH

Writes PARENT/NAME into OUT.zip as NAME/...: entries sorted by name, every timestamp set to
EPOCH (the commit time), Unix modes with no owner (folders 0755; files 0755 when executable
in the stage, else 0644), deflate level 9. unzip restores those modes on Linux, so bin/ and
the scripts stay executable. Links and other special files are refused.
"""
import os
import stat
import sys
import time
import zipfile


def main():
    out, parent, name, epoch = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
    stamp = time.gmtime(max(epoch, 315532800))[:6]
    root = os.path.join(parent, name)
    if not os.path.isdir(root):
        sys.exit(f"zipdir.py: no folder {root}")
    entries = []
    for folder, subfolders, files in os.walk(root):
        subfolders.sort()
        rel = os.path.relpath(folder, parent)
        entries.append((rel + "/", folder))
        entries.extend((os.path.join(rel, f), os.path.join(folder, f)) for f in files)
    entries.sort()
    with zipfile.ZipFile(out, "w") as z:
        for arc, path in entries:
            st = os.lstat(path)
            info = zipfile.ZipInfo(arc, date_time=stamp)
            info.create_system = 3
            if stat.S_ISDIR(st.st_mode):
                info.external_attr = ((stat.S_IFDIR | 0o755) << 16) | 0x10
                z.writestr(info, b"")
            elif stat.S_ISREG(st.st_mode):
                info.external_attr = (stat.S_IFREG | (0o755 if st.st_mode & 0o100 else 0o644)) << 16
                info.compress_type = zipfile.ZIP_DEFLATED
                with open(path, "rb") as fh:
                    z.writestr(info, fh.read(), compresslevel=9)
            else:
                sys.exit(f"zipdir.py: {path} is neither a file nor a folder")


if __name__ == "__main__":
    main()
