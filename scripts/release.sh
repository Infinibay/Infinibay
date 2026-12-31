#!/usr/bin/env bash
# Infinibay Multi-Repository Release & Version Manager
# Manages per-repo SemVer tags, compatibility ranges, release-manifest.json,
# source checkout (fetch), tarball packaging (pack), and GitHub Releases (publish).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="${ROOT_DIR}/release-manifest.json"
VERSION_FILE="${ROOT_DIR}/VERSION"

if ! command -v python3 >/dev/null 2>&1; then
  echo "ERROR: python3 is required for scripts/release.sh" >&2
  exit 1
fi

usage() {
  cat <<'EOF'
Infinibay Release Manager (Infinibay/Infinibay)

Usage: ./scripts/release.sh <command> [options]

Commands:
  status                                  Show version, git tag, HEAD, and compat status of all repos
  check [--allow-dirty]                   Validate SemVer compat ranges, manifest versions, tags, and SHAs
  bump <repo> <patch|minor|major|X.Y.Z> [--compat "<range>"] [--push]
                                          Bump version file, commit, tag, and update release-manifest.json
  fetch [--jobs N]                        Clone missing component repos and checkout exact manifest tags
  pack [X.Y.Z] [--out <path>] [--allow-dirty]
                                          Validate manifest and build infinibay-v<X.Y.Z>-linux-x86_64.tar.gz
  publish <X.Y.Z> [--draft] [--prerelease]
                                          Tag platform repo v<X.Y.Z>, push, and upload assets to GitHub Releases

Examples:
  ./scripts/release.sh status
  ./scripts/release.sh check
  ./scripts/release.sh bump backend patch --push
  ./scripts/release.sh fetch
  ./scripts/release.sh pack 0.1.0
  ./scripts/release.sh publish 0.1.0 --prerelease
EOF
}

cmd="${1:-help}"
shift || true

case "$cmd" in
  -h|--help|help)
    usage
    exit 0
    ;;
  status|check|bump|fetch|pack|publish)
    exec python3 - "$ROOT_DIR" "$MANIFEST" "$VERSION_FILE" "$cmd" "$@" <<'PY'
import datetime
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys

root = pathlib.Path(sys.argv[1])
manifest_path = pathlib.Path(sys.argv[2])
version_path = pathlib.Path(sys.argv[3])
cmd = sys.argv[4]
args = sys.argv[5:]

SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$")


def parse_semver(v: str) -> tuple[int, int, int]:
    m = SEMVER_RE.match(v.strip())
    if not m:
        raise ValueError(f"Invalid SemVer: {v!r}")
    return int(m.group(1)), int(m.group(2)), int(m.group(3))


def satisfies_compat(version: str, compat: str) -> bool:
    ver = parse_semver(version)
    tokens = [t.strip() for t in compat.replace(",", " ").split() if t.strip()]
    if not tokens:
        return True
    for tok in tokens:
        m = re.match(r"^(>=|<=|>|<|==|=|\^|~)?(.+)$", tok)
        if not m:
            raise ValueError(f"Invalid compat token: {tok!r}")
        op = m.group(1) or "=="
        rhs = parse_semver(m.group(2))
        if op == ">=":
            ok = ver >= rhs
        elif op == "<=":
            ok = ver <= rhs
        elif op == ">":
            ok = ver > rhs
        elif op == "<":
            ok = ver < rhs
        elif op in ("==", "="):
            ok = ver == rhs
        elif op == "^":
            if rhs[0] > 0:
                upper = (rhs[0] + 1, 0, 0)
            elif rhs[1] > 0:
                upper = (0, rhs[1] + 1, 0)
            else:
                upper = (0, 0, rhs[2] + 1)
            ok = rhs <= ver < upper
        elif op == "~":
            upper = (rhs[0], rhs[1] + 1, 0)
            ok = rhs <= ver < upper
        else:
            raise ValueError(f"Unsupported operator: {op}")
        if not ok:
            return False
    return True


def run(cmd_list, cwd=None, check=True, capture=True):
    return subprocess.run(
        cmd_list,
        cwd=str(cwd) if cwd else None,
        check=check,
        text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
    )


def git_capture(repo_dir: pathlib.Path, *git_args) -> str:
    res = run(["git", "-C", str(repo_dir), *git_args], check=False)
    return res.stdout.strip() if res.returncode == 0 else ""


def load_manifest() -> dict:
    if not manifest_path.exists():
        sys.exit(f"ERROR: Missing {manifest_path}")
    return json.loads(manifest_path.read_text())


def save_manifest(data: dict) -> None:
    manifest_path.write_text(json.dumps(data, indent=2) + "\n")


def read_component_file_version(comp_dir: pathlib.Path, comp_cfg: dict) -> str:
    kind = comp_cfg["manifest_type"]
    rel = comp_cfg["manifest_file"]
    fpath = comp_dir / rel
    if not fpath.exists():
        return "MISSING"
    txt = fpath.read_text()
    if kind == "npm":
        return json.loads(txt).get("version", "UNKNOWN")
    if kind == "cargo-workspace":
        m = re.search(r"\[workspace\.package\][^\[]*?^version\s*=\s*\"([^\"]+)\"", txt, re.M | re.S)
        return m.group(1) if m else "UNKNOWN"
    if kind in ("cargo", "demantoid", "demantoid-workspace"):
        m = re.search(r"\[package\][^\[]*?^version\s*=\s*\"([^\"]+)\"", txt, re.M | re.S)
        return m.group(1) if m else "UNKNOWN"
    raise ValueError(f"Unknown manifest_type: {kind}")


def write_component_file_version(comp_dir: pathlib.Path, comp_cfg: dict, new_ver: str) -> None:
    kind = comp_cfg["manifest_type"]
    fpath = comp_dir / comp_cfg["manifest_file"]
    txt = fpath.read_text()
    if kind == "npm":
        new_txt, n = re.subn(r'("version"\s*:\s*")[^"]+(")', rf"\g<1>{new_ver}\2", txt, count=1)
        if n != 1:
            sys.exit(f"ERROR: Could not update version in {fpath}")
        fpath.write_text(new_txt)
        lock = comp_dir / "package-lock.json"
        if lock.exists():
            ldata = json.loads(lock.read_text())
            ldata["version"] = new_ver
            if isinstance(ldata.get("packages"), dict) and "" in ldata["packages"]:
                ldata["packages"][""]["version"] = new_ver
            lock.write_text(json.dumps(ldata, indent=2) + "\n")
    elif kind == "cargo-workspace":
        new_txt, n = re.subn(
            r'(\[workspace\.package\][^\[]*?^version\s*=\s*")[^"]+(")',
            rf"\g<1>{new_ver}\2",
            txt,
            count=1,
            flags=re.M | re.S,
        )
        if n != 1:
            sys.exit(f"ERROR: Could not update [workspace.package] version in {fpath}")
        fpath.write_text(new_txt)
        lock = comp_dir / "Cargo.lock"
        if lock.exists():
            if shutil.which("cargo"):
                run(["cargo", "update", "--workspace", "--offline"], cwd=comp_dir, capture=False)
                run(["cargo", "metadata", "--locked", "--format-version", "1"], cwd=comp_dir, capture=True)
            else:
                # Fallback when cargo is unavailable: update every workspace member's version in Cargo.lock
                ltxt = lock.read_text()
                for member_toml in comp_dir.glob("crates/*/Cargo.toml"):
                    m_txt = member_toml.read_text()
                    pkg_m = re.search(r'\[package\][^\[]*?^name\s*=\s*"([^"]+)"', m_txt, re.M | re.S)
                    if pkg_m:
                        pkg_name = pkg_m.group(1)
                        ltxt, _ = re.subn(
                            rf'(name = "{re.escape(pkg_name)}"\nversion = ")[^"]+(")',
                            rf"\g<1>{new_ver}\2",
                            ltxt,
                            count=1,
                        )
                lock.write_text(ltxt)
        # Also sync companion Demantoid packages (e.g. infinigpu/dm/*/demantoid.toml) if present
        for dm_toml in sorted(comp_dir.glob("dm/*/demantoid.toml")):
            dm_txt = dm_toml.read_text()
            new_dm_txt, dm_n = re.subn(
                r'(\[package\][^\[]*?^version\s*=\s*")[^"]+(")',
                rf"\g<1>{new_ver}\2",
                dm_txt,
                count=1,
                flags=re.M | re.S,
            )
            if dm_n == 1:
                dm_toml.write_text(new_dm_txt)
    elif kind in ("cargo", "demantoid", "demantoid-workspace"):
        new_txt, n = re.subn(
            r'(\[package\][^\[]*?^version\s*=\s*")[^"]+(")',
            rf"\g<1>{new_ver}\2",
            txt,
            count=1,
            flags=re.M | re.S,
        )
        if n != 1:
            sys.exit(f"ERROR: Could not update [package] version in {fpath}")
        fpath.write_text(new_txt)
        if kind == "demantoid-workspace":
            for dm_toml in sorted(comp_dir.glob("dm/*/demantoid.toml")):
                if dm_toml.resolve() == fpath.resolve():
                    continue
                dm_txt = dm_toml.read_text()
                new_dm_txt, dm_n = re.subn(
                    r'(\[package\][^\[]*?^version\s*=\s*")[^"]+(")',
                    rf"\g<1>{new_ver}\2",
                    dm_txt,
                    count=1,
                    flags=re.M | re.S,
                )
                if dm_n == 1:
                    dm_toml.write_text(new_dm_txt)
        if kind == "cargo":
            pkg_m = re.search(r'\[package\][^\[]*?^name\s*=\s*"([^"]+)"', txt, re.M | re.S)
            lock = comp_dir / "Cargo.lock"
            if pkg_m and lock.exists():
                pkg_name = pkg_m.group(1)
                ltxt = lock.read_text()
                new_ltxt, _ = re.subn(
                    rf'(name = "{re.escape(pkg_name)}"\nversion = ")[^"]+(")',
                    rf"\g<1>{new_ver}\2",
                    ltxt,
                    count=1,
                )
                lock.write_text(new_ltxt)
    else:
        sys.exit(f"ERROR: Unknown manifest_type {kind}")


def evaluate_components(manifest: dict, allow_dirty: bool = False):
    rows = []
    errors = []
    for name, cfg in manifest["components"].items():
        cdir = root / cfg.get("path", name)
        expected_tag = cfg["tag"]
        expected_ver = expected_tag.lstrip("v")
        expected_sha = cfg.get("commit", "")
        compat = cfg["compat"]

        if not cdir.is_dir():
            rows.append((name, compat, expected_tag, "-", "-", "MISSING"))
            errors.append(f"{name}: directory {cdir} is missing (run './scripts/release.sh fetch')")
            continue

        file_ver = read_component_file_version(cdir, cfg)
        has_git = (cdir / ".git").exists()
        head_sha = git_capture(cdir, "rev-parse", "--short=7", "HEAD") if has_git else "no-git"
        full_head = git_capture(cdir, "rev-parse", "HEAD") if has_git else ""
        dirty = bool(git_capture(cdir, "status", "--porcelain")) if has_git else False
        tag_commit = git_capture(cdir, "rev-list", "-n", "1", expected_tag) if has_git else ""

        issues = []
        if not satisfies_compat(expected_ver, compat):
            issues.append(f"tag {expected_tag} violates compat '{compat}'")
        if file_ver != expected_ver:
            issues.append(f"file version {file_ver} != manifest tag {expected_tag}")
        if has_git:
            if dirty and not allow_dirty:
                issues.append("uncommitted changes")
            if not tag_commit:
                issues.append(f"git tag {expected_tag} not found")
            elif expected_sha and not tag_commit.startswith(expected_sha):
                issues.append(f"tag {expected_tag} points to {tag_commit[:7]}, manifest expects {expected_sha}")
            elif tag_commit != full_head:
                issues.append(f"HEAD ({head_sha}) != tag {expected_tag} ({tag_commit[:7]})")
        if cfg["manifest_type"] in ("cargo", "cargo-workspace") and (cdir / "Cargo.lock").exists() and shutil.which("cargo"):
            chk = run(["cargo", "metadata", "--locked", "--format-version", "1"], cwd=cdir, check=False)
            if chk.returncode != 0:
                issues.append("Cargo.lock is out of sync with Cargo.toml (cargo --locked failed)")

        state = "OK" if not issues else ("DIRTY" if issues == ["uncommitted changes"] else "ERR")
        if dirty and allow_dirty and state == "OK":
            state = "OK (dirty)"
        rows.append((name, compat, expected_tag, file_ver, head_sha, state))
        for msg in issues:
            errors.append(f"{name}: {msg}")
    return rows, errors


def cmd_status():
    manifest = load_manifest()
    rows, errors = evaluate_components(manifest, allow_dirty=False)
    print(f"Infinibay Release: v{manifest['release']} ({manifest.get('channel', 'stable')})")
    print(f"Min Client:        v{manifest.get('min_client_version', '0.1.0')}")
    print("")
    header = f"{'COMPONENT':<12} {'COMPAT RANGE':<20} {'TAG':<10} {'FILE VER':<10} {'HEAD':<9} {'STATUS'}"
    print(header)
    print("-" * len(header))
    for r in rows:
        print(f"{r[0]:<12} {r[1]:<20} {r[2]:<10} {r[3]:<10} {r[4]:<9} {r[5]}")
    if errors:
        print("\nIssues:")
        for e in errors:
            print(f"  - {e}")


def cmd_check():
    allow_dirty = "--allow-dirty" in args
    manifest = load_manifest()
    rows, errors = evaluate_components(manifest, allow_dirty=allow_dirty)
    if version_path.exists():
        vfile = version_path.read_text().strip()
        if vfile != manifest["release"]:
            errors.append(f"VERSION file ({vfile}) != release-manifest.json release ({manifest['release']})")
    if errors:
        print("Release check FAILED:", file=sys.stderr)
        for e in errors:
            print(f"  [ERR] {e}", file=sys.stderr)
        sys.exit(1)
    print(f"[OK] Infinibay v{manifest['release']} verified across all {len(rows)} components.")


def cmd_bump():
    if len(args) < 2:
        sys.exit("Usage: ./scripts/release.sh bump <repo> <patch|minor|major|X.Y.Z> [--compat '<range>'] [--push]")
    comp = args[0]
    bump_arg = args[1]
    push = "--push" in args
    new_compat = None
    if "--compat" in args:
        idx = args.index("--compat")
        if idx + 1 >= len(args):
            sys.exit("ERROR: --compat requires a value")
        new_compat = args[idx + 1]

    manifest = load_manifest()
    if comp not in manifest["components"]:
        sys.exit(f"ERROR: Unknown component '{comp}'. Valid: {', '.join(manifest['components'])}")

    cfg = manifest["components"][comp]
    cdir = root / cfg.get("path", comp)
    if not (cdir / ".git").exists():
        sys.exit(f"ERROR: {cdir} is not a git repository")
    if git_capture(cdir, "status", "--porcelain"):
        sys.exit(f"ERROR: {comp} has uncommitted changes. Commit or stash them first.")

    cur_ver = read_component_file_version(cdir, cfg)
    maj, mino, pat = parse_semver(cur_ver)
    if bump_arg == "patch":
        new_ver = f"{maj}.{mino}.{pat + 1}"
    elif bump_arg == "minor":
        new_ver = f"{maj}.{mino + 1}.0"
    elif bump_arg == "major":
        new_ver = f"{maj + 1}.0.0"
    else:
        bmaj, bmino, bpat = parse_semver(bump_arg)
        new_ver = f"{bmaj}.{bmino}.{bpat}"

    new_tag = f"v{new_ver}"
    if git_capture(cdir, "rev-parse", "-q", "--verify", f"refs/tags/{new_tag}"):
        sys.exit(f"ERROR: Tag {new_tag} already exists in {comp}")

    write_component_file_version(cdir, cfg, new_ver)
    run(["git", "-C", str(cdir), "add", "-A"], capture=False)
    run(["git", "-C", str(cdir), "commit", "-m", f"chore(release): {new_tag}"], capture=False)
    run(
        ["git", "-C", str(cdir), "tag", "-a", new_tag, "-m", f"Release {comp} {new_tag}"],
        capture=False,
    )
    new_sha = git_capture(cdir, "rev-parse", "--short=7", "HEAD")

    cfg["tag"] = new_tag
    cfg["commit"] = new_sha
    if new_compat is not None:
        cfg["compat"] = new_compat
    elif not satisfies_compat(new_ver, cfg["compat"]):
        nmaj, nmino, _ = parse_semver(new_ver)
        cfg["compat"] = f">={new_ver} <{nmaj}.{nmino + 1}.0" if nmaj == 0 else f">={new_ver} <{nmaj + 1}.0.0"
        print(f"  [INFO] Updated compat range for {comp} -> '{cfg['compat']}'")

    save_manifest(manifest)
    print(f"[OK] {comp} bumped: {cur_ver} -> {new_ver} ({new_tag} @ {new_sha})")
    print(f"     Updated {manifest_path}")

    if push:
        branch = git_capture(cdir, "branch", "--show-current") or "main"
        run(["git", "-C", str(cdir), "push", "origin", branch], capture=False)
        run(["git", "-C", str(cdir), "push", "origin", new_tag], capture=False)
        print(f"[OK] Pushed {comp} {branch} and tag {new_tag}")


def cmd_fetch():
    manifest = load_manifest()
    for name, cfg in manifest["components"].items():
        cdir = root / cfg.get("path", name)
        repo_url = cfg["repo"]
        tag = cfg["tag"]
        recurse = cfg.get("submodules", False)
        if not (cdir / ".git").exists():
            print(f"==> Cloning {name} ({tag})...")
            clone_cmd = ["git", "clone"]
            if recurse:
                clone_cmd.append("--recurse-submodules")
            clone_cmd += [repo_url, str(cdir)]
            run(clone_cmd, capture=False)
        else:
            if git_capture(cdir, "status", "--porcelain"):
                print(f"  [WARN] {name} has local uncommitted changes — skipping checkout.")
                continue
            print(f"==> Fetching {name} ({tag})...")
            run(["git", "-C", str(cdir), "fetch", "origin", "--tags", "--quiet"], capture=False)

        run(["git", "-C", str(cdir), "checkout", tag, "--quiet"], capture=False)
        if recurse:
            run(
                ["git", "-C", str(cdir), "submodule", "update", "--init", "--recursive", "--quiet"],
                capture=False,
            )
        actual_sha = git_capture(cdir, "rev-parse", "--short=7", "HEAD")
        expected_sha = cfg.get("commit", "")
        if expected_sha and actual_sha != expected_sha:
            print(f"  [WARN] {name}: tag {tag} resolved to {actual_sha}, manifest locked {expected_sha}")
        else:
            print(f"  [OK] {name} @ {tag} ({actual_sha})")

    # Fetch prebuilt runtime artifacts (Agent binaries/scripts, Hyperion VMM,
    # Helios Linux/Windows guest GPU ICDs, InfiniGPU headless diag) for git-clone installs if any are missing.
    required_runtime_files = [
        root / "agent" / "prebuilt" / "binaries" / "linux" / "infinibay-agent",
        root / "agent" / "prebuilt" / "install" / "install-linux.sh",
        root / "hyperion" / "build" / "hyperion",
        root / "helios" / "target" / "windows-guest-bundle" / "linux" / "helios-guest-linux.tar.gz",
        root / "infinigpu" / "prebuilt" / "infinigpu-diag",
    ]
    if os.environ.get("INFINIBAY_SKIP_PREBUILT_FETCH") != "1" and any(not p.is_file() for p in required_runtime_files):
        rel_tag = f"v{manifest['release']}"
        arch = os.uname().machine
        bundle_name = f"infinibay-{rel_tag}-prebuilt-linux-{arch}.tar.gz"
        bundle_url = f"https://github.com/Infinibay/Infinibay/releases/download/{rel_tag}/{bundle_name}"
        print(f"==> Fetching prebuilt runtime bundle ({bundle_name})...")
        tmp_bundle = root / ".infinibay-prebuilt.tar.gz.tmp"
        dl = subprocess.run(
            ["curl", "-fsSL", "--connect-timeout", "15", "--retry", "2", "-o", str(tmp_bundle), bundle_url],
            check=False,
        )
        if dl.returncode == 0 and tmp_bundle.is_file():
            subprocess.run(["tar", "-xzf", str(tmp_bundle), "-C", str(root)], check=True)
            tmp_bundle.unlink(missing_ok=True)
            for exe_bin in (
                root / "hyperion" / "build" / "hyperion",
                root / "infinigpu" / "prebuilt" / "infinigpu-diag",
            ):
                if exe_bin.is_file():
                    exe_bin.chmod(0o755)
            (root / ".prebuilt-version").write_text(f"{manifest['release']}\n")
            print("  [OK] Prebuilt runtime artifacts extracted (agent, hyperion, helios guest drivers, infinigpu-diag)")
        else:
            tmp_bundle.unlink(missing_ok=True)
            print(f"  [WARN] Could not download {bundle_url} — run from release tarball or build locally")


def cmd_pack():
    allow_dirty = "--allow-dirty" in args
    out_path = None
    explicit_ver = None
    i = 0
    while i < len(args):
        if args[i] == "--allow-dirty":
            i += 1
        elif args[i] == "--out":
            out_path = args[i + 1]
            i += 2
        elif not args[i].startswith("-"):
            explicit_ver = args[i].lstrip("v")
            i += 1
        else:
            sys.exit(f"Unknown option: {args[i]}")

    manifest = load_manifest()
    if explicit_ver:
        parse_semver(explicit_ver)
        manifest["release"] = explicit_ver
        manifest["released_at"] = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        save_manifest(manifest)
        version_path.write_text(f"{explicit_ver}\n")

    _, errors = evaluate_components(manifest, allow_dirty=allow_dirty)
    if errors:
        print("Cannot pack — release check failed:", file=sys.stderr)
        for e in errors:
            print(f"  [ERR] {e}", file=sys.stderr)
        sys.exit(1)

    tarball_cmd = [str(root / "scripts" / "create-release-tarball.sh"), "--version", manifest["release"]]
    if out_path:
        tarball_cmd.append(out_path)
    run(tarball_cmd, cwd=root, capture=False)


def cmd_publish():
    if not args or args[0].startswith("-"):
        sys.exit("Usage: ./scripts/release.sh publish <X.Y.Z> [--draft] [--prerelease]")
    ver = args[0].lstrip("v")
    parse_semver(ver)
    draft = "--draft" in args
    prerelease = "--prerelease" in args

    if not shutil.which("gh"):
        sys.exit("ERROR: GitHub CLI 'gh' is required for publish.")

    manifest = load_manifest()
    if manifest["release"] != ver:
        sys.exit(f"ERROR: release-manifest.json has release '{manifest['release']}', expected '{ver}'. Run pack {ver} first.")

    _, errors = evaluate_components(manifest, allow_dirty=False)
    if errors:
        print("Cannot publish — release check failed:", file=sys.stderr)
        for e in errors:
            print(f"  [ERR] {e}", file=sys.stderr)
        sys.exit(1)

    if git_capture(root, "status", "--porcelain", "--untracked-files=no"):
        sys.exit("ERROR: Root repository has uncommitted changes. Commit release-manifest.json and VERSION first.")

    tag = f"v{ver}"
    if not git_capture(root, "rev-parse", "-q", "--verify", f"refs/tags/{tag}"):
        run(["git", "-C", str(root), "tag", "-a", tag, "-m", f"Infinibay {tag}"], capture=False)

    branch = git_capture(root, "branch", "--show-current") or "main"
    run(["git", "-C", str(root), "push", "origin", branch], capture=False)
    run(["git", "-C", str(root), "push", "origin", tag], capture=False)

    tarball = root / f"infinibay-{tag}-linux-x86_64.tar.gz"
    sha_file = root / f"infinibay-{tag}-linux-x86_64.tar.gz.sha256"
    if not tarball.exists() or not sha_file.exists():
        run([str(root / "scripts" / "create-release-tarball.sh"), "--version", ver], cwd=root, capture=False)

    # Also build unified prebuilt runtime bundle (Agent + Hyperion VMM + Helios guest ICDs)
    # so git-clone installs (`./scripts/release.sh fetch` / `./infinibay-init.sh`) have
    # 100% parity with the self-contained release tarball.
    prebuilt_tar = pathlib.Path("/tmp") / f"infinibay-{tag}-prebuilt-linux-x86_64.tar.gz"
    assets = [str(tarball), str(sha_file), str(manifest_path)]
    tar_paths = []
    if (root / "agent" / "prebuilt" / "binaries").is_dir():
        tar_paths.append("agent/prebuilt")
    if (root / "hyperion" / "build" / "hyperion").is_file():
        tar_paths.append("hyperion/build/hyperion")
    if (root / "helios" / "target" / "windows-guest-bundle" / "linux" / "helios-guest-linux.tar.gz").is_file():
        tar_paths.append("helios/target/windows-guest-bundle")
    if (root / "infinigpu" / "prebuilt" / "infinigpu-diag").is_file():
        tar_paths.append("infinigpu/prebuilt/infinigpu-diag")
    if tar_paths:
        print(f"==> Packing {prebuilt_tar.name} ({', '.join(tar_paths)})...")
        run(
            [
                "tar", "-czf", str(prebuilt_tar),
                "--exclude=bin/helios-gpu-suite*",
                "--exclude=*.log",
                "-C", str(root),
                *tar_paths,
            ],
            cwd=root,
            capture=False,
        )
        assets.append(str(prebuilt_tar))

    lines = [
        f"## Infinibay {tag}",
        "",
        "### Component Versions",
        "",
        "| Component | Tag | Commit | Compatibility Range |",
        "| :--- | :--- | :--- | :--- |",
    ]
    for name, cfg in manifest["components"].items():
        lines.append(f"| `{name}` | `{cfg['tag']}` | `{cfg['commit']}` | `{cfg['compat']}` |")
    lines += [
        "",
        "### Quick Install",
        "```bash",
        f"sha256sum -c {sha_file.name}",
        f"tar -xzf {tarball.name}",
        f"cd infinibay-{tag}",
        "./infinibay-init.sh --prod --gpu",
        "```",
    ]
    notes = "\n".join(lines)

    gh_cmd = [
        "gh", "release", "create", tag,
        *assets,
        "--title", f"Infinibay {tag}",
        "--notes", notes,
    ]
    if draft:
        gh_cmd.append("--draft")
    if prerelease:
        gh_cmd.append("--prerelease")
    try:
        run(gh_cmd, cwd=root, capture=False)
    finally:
        prebuilt_tar.unlink(missing_ok=True)


dispatch = {
    "status": cmd_status,
    "check": cmd_check,
    "bump": cmd_bump,
    "fetch": cmd_fetch,
    "pack": cmd_pack,
    "publish": cmd_publish,
}
dispatch[cmd]()
PY
    ;;
  *)
    echo "ERROR: Unknown command: $cmd" >&2
    usage >&2
    exit 1
    ;;
esac
