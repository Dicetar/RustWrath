#!/usr/bin/env python3
"""Select the test targets for the workspace crates changed in a CI run.

CI checks every workspace target on every push. A path under `crates/<dir>/` selects that
crate for library tests, or default tests if it has no library. Changes outside crate
directories do not select tests. Unchanged dependent crates do not have their tests selected.

Pushes use the latest successful CI commit on the same branch that is an ancestor of HEAD.
Without one, BASE is the push's before commit or the pull request's base. Empty or all-zero
BASE uses origin/main. Writes lib_args and bin_args to GITHUB_OUTPUT, or stdout without it.
"""

import json
import os
import subprocess
import sys
import tomllib
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen


ROOT = Path(__file__).resolve().parent.parent


def git(*args: str) -> str:
    return subprocess.run(
        ["git", *args], cwd=ROOT, check=True, capture_output=True, text=True
    ).stdout


def successful_push_base() -> str | None:
    if os.environ.get("GITHUB_EVENT_NAME") != "push":
        return None

    api_root = os.environ["GITHUB_API_URL"]
    repo = os.environ["GITHUB_REPOSITORY"]
    query = urlencode(
        {
            "branch": os.environ["GITHUB_REF_NAME"],
            "event": "push",
            "status": "success",
            "per_page": 100,
        }
    )
    url = f"{api_root}/repos/{repo}/actions/workflows/ci.yml/runs?{query}"
    headers = {
        "Accept": "application/vnd.github+json",
        "Authorization": f"Bearer {os.environ['GH_TOKEN']}",
    }
    head = git("rev-parse", "HEAD").strip()
    ancestors = None
    while url:
        with urlopen(Request(url, headers=headers), timeout=20) as response:
            runs = json.load(response)["workflow_runs"]
            links = response.headers.get("Link", "")
        if not runs:
            return None
        if ancestors is None:
            if git("rev-parse", "--is-shallow-repository").strip() == "true":
                git("fetch", "--no-tags", "--unshallow", "origin", head)
            ancestors = set(git("rev-list", "HEAD").splitlines())
            ancestors.discard(head)
        for run in runs:
            if run["head_sha"] in ancestors:
                print(f"Using successful push run {run['id']} at {run['head_sha']} as the test base")
                return run["head_sha"]
        url = next(
            (link.split(">;", 1)[0].strip()[1:] for link in links.split(",") if 'rel="next"' in link),
            "",
        )
    return None


def changed_paths(base: str) -> list[str]:
    if not base or set(base) == {"0"}:
        git("fetch", "--no-tags", "--depth=1", "origin", "+refs/heads/main:refs/remotes/origin/main")
        base = "origin/main"
    else:
        try:
            git("cat-file", "-e", f"{base}^{{commit}}")
        except subprocess.CalledProcessError:
            git("fetch", "--no-tags", "--depth=1", "origin", base)
    return git("diff", "--name-only", base, "HEAD").splitlines()


def changed_packages(paths: list[str]) -> tuple[list[str], list[str]]:
    directories = set()
    for path in paths:
        parts = path.split("/")
        if len(parts) > 2 and parts[0] == "crates":
            directories.add(ROOT / "crates" / parts[1])

    libs, bins = [], []
    for crate in sorted(directories):
        manifest = crate / "Cargo.toml"
        if not manifest.is_file():
            continue
        data = tomllib.loads(manifest.read_text(encoding="utf-8"))
        package = data["package"]
        has_lib = "lib" in data or (package.get("autolib", True) and (crate / "src/lib.rs").is_file())
        (libs if has_lib else bins).append(package["name"])
    return libs, bins


def main() -> int:
    base = successful_push_base() or os.environ.get("BASE", "").strip()
    libs, bins = changed_packages(changed_paths(base))
    print("library test packages:", ", ".join(libs) or "none")
    print("binary-only test packages:", ", ".join(bins) or "none")
    lines = [
        "lib_args=" + " ".join(f"-p {name}" for name in libs),
        "bin_args=" + " ".join(f"-p {name}" for name in bins),
    ]
    out = os.environ.get("GITHUB_OUTPUT")
    if out:
        with open(out, "a", encoding="utf-8") as handle:
            handle.write("\n".join(lines) + "\n")
    else:
        print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
