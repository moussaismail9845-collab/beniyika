"""Give each deployed entrypoint a commit-specific URL and release manifest."""
import json
from pathlib import Path
import re
import shutil
import sys

def prepare(build_dir: Path, revision: str) -> None:
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("expected a full Git commit SHA")
    main = build_dir / "main.dart.js"
    original = build_dir / "flutter_bootstrap.js"
    if not main.is_file() or not original.is_file():
        raise FileNotFoundError("Flutter web build is missing its JS entrypoint")
    main_name = f"main.{revision}.dart.js"
    boot_name = f"flutter_bootstrap.{revision}.js"
    text = original.read_text(encoding="utf-8")
    revised, count = re.subn(r'("mainJsPath"\s*:\s*")main\.dart\.js(")', rf'\g<1>{main_name}\2', text)
    if count != 1:
        raise ValueError("unexpected Flutter bootstrap configuration")
    shutil.copyfile(main, build_dir / main_name)
    # Retain stable files as an older-browser or development fallback.
    original.write_text(revised, encoding="utf-8")
    (build_dir / boot_name).write_text(revised, encoding="utf-8")
    (build_dir / "release.json").write_text(
        json.dumps({"version": revision, "bootstrap": boot_name}) + "\n", encoding="utf-8"
    )

if __name__ == "__main__":
    prepare(Path(sys.argv[1]), sys.argv[2])
