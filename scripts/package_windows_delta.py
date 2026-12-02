"""Stage the changed files for an Inno Setup Windows differential update."""

import argparse
import hashlib
from pathlib import Path, PurePosixPath
import re
import shutil
from zipfile import ZipFile


def digest(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def installable(name):
    path = PurePosixPath(name)
    if path.suffix.lower() in {".pdb", ".lib", ".exp"}:
        return False
    if path.is_absolute() or path.as_posix() != name or not all(
        not piece.endswith((".", " "))
        and re.fullmatch(r'[^<>:"/\\|?*{}\x00-\x1f]+', piece)
        for piece in path.parts
    ):
        raise ValueError(f"Unexpected installation path: {name!r}")
    return True


def unique(mapping, name, value):
    key = name.casefold()
    if key in mapping:
        raise ValueError(f"Duplicate Windows path: {name}")
    mapping[key] = (name, value)


def pascal(text):
    return "'" + text.replace("'", "''") + "'"


def stage(base, expected, target, output):
    if digest(base) != expected:
        raise ValueError("Previous portable archive SHA-256 mismatch")
    baseline = {}
    with ZipFile(base) as archive:
        for row in archive.infolist():
            if not row.is_dir() and installable(row.filename):
                with archive.open(row) as file:
                    unique(
                        baseline, row.filename,
                        hashlib.file_digest(file, "sha256").hexdigest(),
                    )

    new = {}
    for path in sorted(target.rglob("*")):
        if path.is_file():
            name = path.relative_to(target).as_posix()
            if installable(name):
                unique(new, name, digest(path))
    required = {"nakuplayer.exe", "flutter_windows.dll", "data/app.so"}
    if not (required <= baseline.keys() and required <= new.keys()):
        raise ValueError("The base and target must both be complete Windows app trees")
    removed = sorted(baseline.keys() - new.keys())
    if removed:
        raise ValueError(f"Windows delta cannot leave obsolete runtime files: {removed}")

    payload = output / "payload"
    payload.mkdir(parents=True)
    checks = []
    count = 0
    for key, (name, current) in new.items():
        old = baseline.get(key)
        if old is not None and old[0] != name:
            raise ValueError(f"Windows delta cannot change path casing: {old[0]} -> {name}")
        original = old[1] if old else ""
        if current != original:
            destination = payload / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(target / name, destination)
            count += 1
        relative = pascal(name.replace("/", "\\"))
        checks.append(
            f"    VerifyBaseFile(AppDir, {relative}, {pascal(original)}, {pascal(current)});"
        )
    if not count:
        raise ValueError("Differential installer would have no changes")
    (output / "windows_delta_checks.iss").write_text(
        "\ufeff" + "\n".join(checks) + "\n", encoding="utf-8"
    )
    print(f"Staged {count} changed/new files out of {len(new)} runtime files")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--sha256", required=True)
    parser.add_argument("--target", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    stage(args.baseline, args.sha256, args.target, args.output)


if __name__ == "__main__":
    main()
