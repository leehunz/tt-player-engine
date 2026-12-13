"""Packs files so that the same content always gives the same archive: no dates, no owners, fixed order.

Usage: python3 archive.py <output .zip or .tar> <folder>

A zip gets the files of the folder itself, a tar gets the folder with its name.
"""

import pathlib
import sys
import tarfile
import zipfile


def main():
    output, folder = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    files = sorted(path for path in folder.rglob("*") if path.is_file() and "__pycache__" not in path.parts)
    if output.suffix == ".zip":
        with zipfile.ZipFile(output, "w") as archive:
            for path in files:
                entry = zipfile.ZipInfo(path.relative_to(folder).as_posix())
                entry.compress_type = zipfile.ZIP_DEFLATED
                entry.create_system = 3
                entry.external_attr = 0o644 << 16
                archive.writestr(entry, path.read_bytes())
        return
    with tarfile.open(output, "w") as archive:
        for path in files:
            entry = tarfile.TarInfo(path.relative_to(folder.parent).as_posix())
            entry.size = path.stat().st_size
            entry.mode = 0o755 if path.suffix == ".sh" else 0o644
            with path.open("rb") as content:
                archive.addfile(entry, content)


if __name__ == "__main__":
    main()
