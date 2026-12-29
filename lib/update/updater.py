from __future__ import annotations

import argparse
import http.client
import json
import os
import re
import signal
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Callable

SRI_RE = re.compile(r"^sha256-[A-Za-z0-9+/]{43}=$")
HEX64_RE = re.compile(r"^[0-9a-fA-F]{64}$")
TRANSIENT_HTTP = {429, 500, 502, 503, 504}
NIX_EXP = ["--extra-experimental-features", "nix-command flakes"]


class UpdateError(RuntimeError):
    """Raised when an update, validation, or verification step fails."""


def log(level: str, message: str) -> None:
    print(f"[{level}] {message}", file=sys.stderr, flush=True)


def require_str(label: str, value: Any) -> str:
    if not isinstance(value, str) or not value or value == "null":
        raise UpdateError(f"missing or empty value for {label}")
    return value


def validate_sri(label: str, digest: str) -> str:
    if not SRI_RE.match(digest):
        raise UpdateError(f"invalid SRI sha256 for {label}: {digest!r}")
    return digest


def github_token() -> str:
    return os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or ""


def http_get(
    url: str,
    headers: dict[str, str] | None = None,
    retries: int = 3,
    timeout: int = 60,
) -> str:
    req_headers = {"User-Agent": "zenix-updater/1.0"}
    if headers:
        req_headers.update(headers)

    last_err = ""
    for attempt in range(1, retries + 1):
        req = urllib.request.Request(url, headers=req_headers)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read().decode("utf-8")
        except urllib.error.HTTPError as err:
            raw = err.read().decode("utf-8", errors="replace")
            detail = raw[:180].strip()
            try:
                msg = json.loads(raw).get("message")
                if msg:
                    detail = str(msg)
            except json.JSONDecodeError:
                pass
            last_err = f"HTTP {err.code} for {url}: {detail}"
            if err.code not in TRANSIENT_HTTP or attempt == retries:
                raise UpdateError(last_err) from err
        except (
            urllib.error.URLError,
            TimeoutError,
            http.client.HTTPException,
            ssl.SSLError,
            UnicodeDecodeError,
        ) as err:
            last_err = f"network error for {url}: {err}"
            if attempt == retries:
                raise UpdateError(last_err) from err
        time.sleep(2 * attempt)
    raise UpdateError(last_err)


def gh_api(endpoint: str) -> Any:
    url = (
        endpoint
        if endpoint.startswith(("http://", "https://"))
        else f"https://api.github.com/{endpoint.lstrip('/')}"
    )
    headers = {
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    token = github_token()
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return json.loads(http_get(url, headers=headers))


def run_cmd(
    args: list[str],
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    check: bool = True,
) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        args,
        cwd=cwd,
        env=env,
        text=True,
        capture_output=True,
        check=False,
    )
    if check and proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise UpdateError(f"command failed ({' '.join(args)}): {detail}")
    return proc


def hex_to_sri(label: str, hex_digest: str) -> str:
    if not HEX64_RE.match(hex_digest):
        raise UpdateError(f"invalid sha256 hex for {label}: {hex_digest!r}")
    out = run_cmd(["nix-hash", "--to-sri", "--type", "sha256", hex_digest]).stdout.strip()
    return validate_sri(label, out)


def prefetch_sri(label: str, url: str, unpack: bool = False) -> str:
    cmd = ["nix", "store", "prefetch-file", *NIX_EXP, "--json"]
    if unpack:
        cmd.append("--unpack")
    cmd.append(url)
    proc = run_cmd(cmd)
    try:
        digest = require_str(f"{label}.hash", json.loads(proc.stdout)["hash"])
    except (json.JSONDecodeError, KeyError) as err:
        raise UpdateError(f"invalid prefetch JSON for {label}: {proc.stdout[:180]}") from err
    return validate_sri(label, digest)


def load_json(path: Path, default: Any = None) -> Any:
    if not path.exists():
        if default is not None:
            return default
        raise UpdateError(f"required JSON file missing: {path}")
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as err:
        raise UpdateError(f"invalid JSON in {path}: {err}") from err


def atomic_write_json(path: Path, data: Any) -> None:
    payload = json.dumps(data, indent=2) + "\n"
    json.loads(payload)
    mode = (path.stat().st_mode & 0o777) if path.exists() else 0o644
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(payload)
        os.chmod(tmp_name, mode)
        os.replace(tmp_name, path)
    except Exception:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)
        raise


def normalize_entries(pkg: str, data: Any) -> dict[str, tuple[str, dict[str, str]]]:
    if not isinstance(data, dict):
        return {}
    if isinstance(data.get("version"), str):
        digest = f"{data.get('hash') or ''}:{data.get('rev') or ''}"
        return {pkg: (data["version"], {"src": digest})}
    out: dict[str, tuple[str, dict[str, str]]] = {}
    for key, val in data.items():
        if isinstance(val, dict) and isinstance(val.get("version"), str):
            digest = f"{val.get('hash') or ''}:{val.get('rev') or ''}"
            out[key] = (val["version"], {"src": digest})
        elif isinstance(val, dict):
            arches = {
                arch: entry
                for arch, entry in sorted(val.items())
                if isinstance(entry, dict) and isinstance(entry.get("version"), str)
            }
            if arches:
                vers = {a: e["version"] for a, e in arches.items()}
                unique = set(vers.values())
                ver_str = next(iter(unique)) if len(unique) == 1 else ",".join(f"{a}={v}" for a, v in vers.items())
                hashes = {a: str(e.get("hash") or "") for a, e in arches.items()}
                out[key] = (ver_str, hashes)
    return out


def diff_versions(pkg: str, old: Any, new: Any) -> list[str]:
    old_map = normalize_entries(pkg, old)
    new_map = normalize_entries(pkg, new)
    lines: list[str] = []
    for key, (new_ver, new_hashes) in new_map.items():
        old_ver, old_hashes = old_map.get(key, ("<none>", {}))
        if old_ver != new_ver:
            lines.append(f"{key}: {old_ver} -> {new_ver}")
        elif old_hashes != new_hashes:
            changed = [
                arch
                for arch in sorted(set(old_hashes) | set(new_hashes))
                if old_hashes.get(arch) != new_hashes.get(arch)
            ]
            scope = ",".join(changed) if changed and changed != ["src"] else ""
            suffix = f" ({scope} hash refreshed)" if scope else " (hash refreshed)"
            lines.append(f"{key}: {new_ver}{suffix}")
    for key in sorted(set(old_map) - set(new_map)):
        lines.append(f"{key}: {old_map[key][0]} -> <removed>")
    return lines


def is_valid_cached(entry: Any, url: str, version: str | None = None) -> bool:
    if not isinstance(entry, dict):
        return False
    if entry.get("url") != url:
        return False
    if version is not None and entry.get("version") != version:
        return False
    digest = entry.get("hash")
    return isinstance(digest, str) and bool(SRI_RE.match(digest))


def handle_github_deb_releases(pkg: str, pkg_dir: Path, spec: dict[str, Any]) -> tuple[Path, Any, Any]:
    repo = require_str(f"{pkg}.spec.repo", spec.get("repo"))
    max_pages = max(1, int(spec.get("maxPages", 3)))
    allow_prerelease = bool(spec.get("allowPrerelease", True))
    variants: dict[str, str] = spec["variants"]
    platforms: dict[str, str] = spec["platforms"]
    lock_file = pkg_dir / spec.get("lockFile", "versions.json")
    existing = load_json(lock_file, default={})

    prefixes = list(variants.values())
    suffixes = {arch: f"_{arch}.deb" for arch in platforms.values()}
    needed = {(p, a) for p in prefixes for a in platforms.values()}
    found: dict[tuple[str, str], dict[str, str]] = {}

    log("fetch", f"{pkg}: polling {repo} releases (up to {max_pages} page(s))")
    for page in range(1, max_pages + 1):
        releases = gh_api(f"repos/{repo}/releases?per_page=100&page={page}")
        if not releases:
            break
        for release in releases:
            if release.get("draft"):
                continue
            if not allow_prerelease and release.get("prerelease"):
                continue
            for asset in release.get("assets") or []:
                name = asset.get("name") or ""
                dl_url = asset.get("browser_download_url") or ""
                for prefix in prefixes:
                    if not name.startswith(prefix):
                        continue
                    for deb_arch, suffix in suffixes.items():
                        key = (prefix, deb_arch)
                        if key not in found and name.endswith(suffix):
                            found[key] = {"name": name, "url": dl_url}
        if needed.issubset(found):
            log("info", f"{pkg}: resolved all {len(needed)} assets on page {page}")
            break

    missing = needed - set(found)
    if missing:
        raise UpdateError(f"{pkg}: missing release assets: {sorted(missing)}")

    result: dict[str, dict[str, dict[str, str]]] = {}
    for variant, prefix in variants.items():
        per_sys: dict[str, dict[str, str]] = {}
        for nix_sys, deb_arch in platforms.items():
            asset = found[(prefix, deb_arch)]
            match = re.search(rf"_([0-9][0-9A-Za-z.+~-]*?)_{re.escape(deb_arch)}\.deb$", asset["name"])
            if not match:
                raise UpdateError(f"{pkg}: cannot extract version from asset {asset['name']!r}")
            ver = match.group(1)
            url = require_str(f"{variant}.{nix_sys}.url", asset["url"])
            cur = existing.get(variant, {}).get(nix_sys) if isinstance(existing.get(variant), dict) else None
            if is_valid_cached(cur, url, ver):
                digest = cur["hash"]
            else:
                log("hash", f"{pkg}: {variant} {ver} ({nix_sys})")
                digest = None
                try:
                    sidecar = http_get(f"{url}.sha256", retries=2, timeout=30)
                    first_tok = sidecar.split()[0] if sidecar.split() else ""
                    if HEX64_RE.match(first_tok):
                        digest = hex_to_sri(f"{variant}.{nix_sys}", first_tok)
                except UpdateError:
                    log("info", f"{pkg}: no .sha256 sidecar for {variant} ({nix_sys}), prefetching archive")
                if digest is None:
                    digest = prefetch_sri(f"{variant}.{nix_sys}", url, unpack=False)
            per_sys[nix_sys] = {"version": ver, "url": url, "hash": digest}
        result[variant] = per_sys

    return lock_file, existing, result


def _release_assets_by_name(release: dict[str, Any]) -> dict[str, dict[str, str]]:
    return {
        a["name"]: {
            "url": a["browser_download_url"],
            "digest": str(a.get("digest") or a.get("updated_at") or ""),
        }
        for a in (release.get("assets") or [])
        if a.get("name") and a.get("browser_download_url")
    }


def handle_github_release_assets(pkg: str, pkg_dir: Path, spec: dict[str, Any]) -> tuple[Path, Any, Any]:
    repo = require_str(f"{pkg}.spec.repo", spec.get("repo"))
    variants: dict[str, dict[str, Any]] = spec["variants"]
    assets_map: dict[str, str] = spec["assets"]
    lock_file = pkg_dir / spec.get("lockFile", "versions.json")
    existing = load_json(lock_file, default={})
    required_assets = set(assets_map.values())

    result: dict[str, dict[str, dict[str, str]]] = {}
    for variant, cfg in variants.items():
        mode = require_str(f"{pkg}.{variant}.mode", cfg.get("mode"))
        rolling = bool(cfg.get("rolling", mode == "tag"))
        release = None
        if mode == "releases":
            per_page = int(cfg.get("perPage", 15))
            max_pages = max(1, int(cfg.get("maxPages", 3)))
            allow_pre = bool(cfg.get("allowPrerelease", True))
            tag_re = re.compile(require_str(f"{pkg}.{variant}.tagRegex", cfg.get("tagRegex")))
            log("fetch", f"{pkg}: polling {repo} releases ({variant})")
            for page in range(1, max_pages + 1):
                releases = gh_api(f"repos/{repo}/releases?per_page={per_page}&page={page}")
                if not releases:
                    break
                release = next(
                    (
                        r
                        for r in releases
                        if not r.get("draft")
                        and (allow_pre or not r.get("prerelease"))
                        and tag_re.search(r.get("tag_name") or "")
                        and required_assets.issubset(_release_assets_by_name(r))
                    ),
                    None,
                )
                if release is not None:
                    break
            if release is None:
                raise UpdateError(f"{pkg}: no matching release with required assets for variant {variant!r}")
            ver = require_str(f"{pkg}.{variant}.version", release.get("tag_name"))
        elif mode == "tag":
            tag = require_str(f"{pkg}.{variant}.tag", cfg.get("tag"))
            ver_re = re.compile(require_str(f"{pkg}.{variant}.versionRegex", cfg.get("versionRegex")))
            log("fetch", f"{pkg}: polling {repo} tag {tag!r} ({variant})")
            release = gh_api(f"repos/{repo}/releases/tags/{urllib.parse.quote(tag, safe='')}")
            title = str(release.get("name") or release.get("tag_name") or "")
            match = ver_re.search(title)
            if not match:
                raise UpdateError(f"{pkg}: version regex {ver_re.pattern!r} did not match {title!r}")
            ver = match.group(1) if match.lastindex else match.group(0)
        else:
            raise UpdateError(f"{pkg}: unsupported release mode {mode!r} for variant {variant!r}")

        by_name = _release_assets_by_name(release)
        per_sys: dict[str, dict[str, str]] = {}
        for nix_sys, asset_name in assets_map.items():
            asset = by_name.get(asset_name)
            url = require_str(f"{variant}.{nix_sys}.asset({asset_name})", asset["url"] if asset else None)
            asset_stamp = asset["digest"] if asset else ""
            cur = existing.get(variant, {}).get(nix_sys) if isinstance(existing.get(variant), dict) else None
            stamp_match = bool(asset_stamp) and isinstance(cur, dict) and cur.get("assetDigest") == asset_stamp
            if is_valid_cached(cur, url, ver) and (not rolling or stamp_match):
                digest = cur["hash"]
            else:
                log("hash", f"{pkg}: prefetching {variant} {ver} ({nix_sys})")
                digest = prefetch_sri(f"{variant}.{nix_sys}", url, unpack=True)
            entry = {"version": ver, "url": url, "hash": digest}
            if rolling and asset_stamp:
                entry["assetDigest"] = asset_stamp
            per_sys[nix_sys] = entry
        result[variant] = per_sys

    return lock_file, existing, result


def _resolve_git_branch(pkg: str, spec: dict[str, Any]) -> tuple[str, str, str, dict[str, str]]:
    forge = spec.get("forge", "github")
    owner = require_str(f"{pkg}.spec.owner", spec.get("owner"))
    repo = require_str(f"{pkg}.spec.repo", spec.get("repo"))
    branch = require_str(f"{pkg}.spec.branch", spec.get("branch"))

    log("fetch", f"{pkg}: polling {forge} {owner}/{repo}@{branch}")
    if forge == "github":
        commit = gh_api(f"repos/{owner}/{repo}/commits/{urllib.parse.quote(branch, safe='')}")
        rev = require_str(f"{pkg}.rev", commit.get("sha"))
        date = require_str(f"{pkg}.date", (commit.get("commit", {}).get("committer", {}).get("date") or "")[:10])
        tags = gh_api(f"repos/{owner}/{repo}/tags?per_page=30")
        tag_ver = next((t.get("name") for t in tags if t.get("commit", {}).get("sha") == rev), None)
        version = tag_ver or f"unstable-{date}-{rev[:8]}"
        tar_url = f"https://github.com/{owner}/{repo}/archive/{rev}.tar.gz"
        meta = {"owner": owner, "repo": repo}
    elif forge == "gitlab":
        host = spec.get("host", "gitlab.com")
        proj = urllib.parse.quote(f"{owner}/{repo}", safe="")
        commit = json.loads(http_get(f"https://{host}/api/v4/projects/{proj}/repository/commits/{urllib.parse.quote(branch, safe='')}"))
        rev = require_str(f"{pkg}.rev", commit.get("id"))
        date = require_str(f"{pkg}.date", (commit.get("committed_date") or "")[:10])
        tags = json.loads(http_get(f"https://{host}/api/v4/projects/{proj}/repository/tags?per_page=10"))
        tag_ver = next((t.get("name") for t in tags if t.get("commit", {}).get("id") == rev), None)
        version = tag_ver or f"unstable-{date}-{rev[:8]}"
        tar_url = f"https://{host}/{owner}/{repo}/-/archive/{rev}/{repo}-{rev}.tar.gz"
        meta = {"owner": owner, "repo": repo}
    elif forge == "bitbucket":
        commit = json.loads(http_get(f"https://api.bitbucket.org/2.0/repositories/{owner}/{repo}/commit/{urllib.parse.quote(branch, safe='')}"))
        rev = require_str(f"{pkg}.rev", commit.get("hash"))
        date = require_str(f"{pkg}.date", (commit.get("date") or "")[:10])
        version = f"unstable-{date}-{rev[:8]}"
        tar_url = f"https://bitbucket.org/{owner}/{repo}/get/{rev}.tar.gz"
        meta = {"owner": owner, "repo": repo}
    elif forge == "git":
        git_url = require_str(f"{pkg}.spec.url", spec.get("url"))
        out = run_cmd(["git", "ls-remote", git_url, f"refs/heads/{branch}"]).stdout.strip()
        if not out:
            raise UpdateError(f"{pkg}: branch {branch!r} not found at {git_url}")
        rev = out.split()[0]
        version = f"unstable-{rev[:8]}"
        tar_url = ""
        meta = {"url": git_url}
    else:
        raise UpdateError(f"{pkg}: unsupported git forge {forge!r}")

    return rev, version, tar_url, meta


def handle_git_branch(pkg: str, pkg_dir: Path, spec: dict[str, Any]) -> tuple[Path, Any, Any]:
    lock_file = pkg_dir / spec.get("lockFile", "sources.json")
    existing = load_json(lock_file, default={})
    rev, version, tar_url, meta = _resolve_git_branch(pkg, spec)

    cur_rev = existing.get("rev")
    cur_hash = existing.get("hash")
    cur_ver = existing.get("version")
    hash_ok = isinstance(cur_hash, str) and bool(SRI_RE.match(cur_hash))
    same_meta = all(existing.get(k) == v for k, v in meta.items())

    if same_meta and cur_rev == rev and cur_ver == version and hash_ok:
        return lock_file, existing, existing

    if same_meta and cur_rev == rev and hash_ok:
        digest = cur_hash
    elif tar_url:
        log("hash", f"{pkg}: prefetching {version} ({rev[:8]})")
        digest = prefetch_sri(pkg, tar_url, unpack=True)
    else:
        raise UpdateError(f"{pkg}: generic 'git' forge requires a custom update.nix for prefetching")

    result = {**meta, "version": version, "rev": rev, "hash": digest}
    return lock_file, existing, result


HANDLERS: dict[str, Callable[[str, Path, dict[str, Any]], tuple[Path, Any, Any]]] = {
    "github-deb-releases": handle_github_deb_releases,
    "github-release-assets": handle_github_release_assets,
    "git-branch": handle_git_branch,
}


def mark_pkg_intent(repo_root: Path, pkg: str) -> list[str]:
    proc = run_cmd(
        ["git", "ls-files", "--others", "--exclude-standard", "--", f"pkgs/{pkg}"],
        cwd=repo_root,
        check=False,
    )
    untracked = [line for line in proc.stdout.splitlines() if line]
    if untracked:
        run_cmd(["git", "add", "-N", "--", *untracked], cwd=repo_root, check=False)
    return untracked


def clear_pkg_intent(repo_root: Path, paths: list[str]) -> None:
    if paths:
        run_cmd(["git", "reset", "-q", "HEAD", "--", *paths], cwd=repo_root, check=False)


def run_custom_update_nix(repo_root: Path, pkg: str, pkg_dir: Path) -> None:
    root_nix = json.dumps(str(repo_root))
    pkg_nix = json.dumps(pkg)
    expr = (
        f"let zenix = builtins.getFlake {root_nix}; "
        f"pkgs = zenix.inputs.nixpkgs.legacyPackages.${{builtins.currentSystem}}; "
        f"updateLib = import \"${{zenix}}/lib/update\" {{ inherit zenix pkgs; }}; "
        f"pkgName = {pkg_nix}; "
        f"fn = import \"${{zenix}}/pkgs/${{pkgName}}/update.nix\"; "
        f"args = builtins.functionArgs fn; "
        f"all = {{ inherit zenix pkgs updateLib; inherit (pkgs) lib; pkgDir = \"${{zenix}}/pkgs/${{pkgName}}\"; }}; "
        f"in fn (pkgs.lib.intersectAttrs args all)"
    )
    out = run_cmd(
        ["nix", "build", *NIX_EXP, "--accept-flake-config", "--impure", "--no-link", "--print-out-paths", "--expr", expr],
        cwd=repo_root,
    ).stdout.strip()
    if not out:
        raise UpdateError(f"{pkg}: update.nix produced no build output")
    bin_path = Path(out.splitlines()[0])
    if bin_path.is_dir():
        candidates = sorted((bin_path / "bin").iterdir()) if (bin_path / "bin").is_dir() else []
        if not candidates:
            raise UpdateError(f"{pkg}: update.nix output {bin_path} has no executable under bin/")
        bin_path = candidates[0]
    env = {**os.environ, "ZENIX_REPO_ROOT": str(repo_root), "ZENIX_PKG_NAME": pkg, "ZENIX_PKG_DIR": str(pkg_dir)}
    run_cmd([str(bin_path)], cwd=pkg_dir, env=env)


def rollback_pkg(repo_root: Path, pkg: str) -> None:
    run_cmd(["git", "reset", "-q", "HEAD", "--", f"pkgs/{pkg}"], cwd=repo_root, check=False)
    run_cmd(["git", "checkout", "--", f"pkgs/{pkg}"], cwd=repo_root, check=False)
    run_cmd(["git", "clean", "-fd", f"pkgs/{pkg}"], cwd=repo_root, check=False)


def verify_pkg(repo_root: Path, pkg: str, keep_intent: bool = False) -> None:
    added_intent = mark_pkg_intent(repo_root, pkg)
    try:
        log("info", f"{pkg}: running flake check across all systems")
        run_cmd(
            [
                "nix",
                "flake",
                "check",
                *NIX_EXP,
                "--no-build",
                "--all-systems",
                "--accept-flake-config",
                "--option",
                "allow-import-from-derivation",
                "false",
            ],
            cwd=repo_root,
        )

        env = {**os.environ, "CI_PKG": pkg}
        raw = run_cmd(
            [
                "nix",
                "eval",
                *NIX_EXP,
                "--json",
                "--accept-flake-config",
                "--impure",
                "--file",
                str(repo_root / ".github" / "ci.nix"),
            ],
            cwd=repo_root,
            env=env,
        ).stdout
        targets = json.loads(raw)
        if targets:
            log("info", f"{pkg}: building {len(targets)} native target(s): {', '.join(targets)}")
            run_cmd(
                ["nix", "build", *NIX_EXP, "--accept-flake-config", "--no-link", *[f".#{t}" for t in targets]],
                cwd=repo_root,
            )
    finally:
        if not keep_intent:
            clear_pkg_intent(repo_root, added_intent)


def compute_pkg_diffs(repo_root: Path, pkg: str, pkg_dir: Path, lock_names: tuple[str, ...] = ("versions.json", "sources.json")) -> list[str]:
    for lock_name in lock_names:
        lock_path = pkg_dir / lock_name
        if lock_path.exists():
            old_proc = run_cmd(["git", "show", f"HEAD:pkgs/{pkg}/{lock_name}"], cwd=repo_root, check=False)
            old_data = json.loads(old_proc.stdout) if old_proc.returncode == 0 else {}
            return diff_versions(pkg, old_data, load_json(lock_path))
    return []


def format_commit_msg(pkg: str, diffs: list[str]) -> str:
    if len(diffs) == 1:
        line = diffs[0]
        prefix = f"{pkg}: "
        return f"chore({pkg}): {line.removeprefix(prefix)}"
    if len(diffs) > 1:
        body = "\n".join(f"- {line}" for line in diffs)
        return f"chore({pkg}): update {len(diffs)} variants\n\n{body}"
    return f"chore({pkg}): update package sources"


def append_summary(summary_path: Path | None, lines: list[str]) -> None:
    if summary_path is None:
        return
    summary_path.parent.mkdir(parents=True, exist_ok=True)
    with summary_path.open("a", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")


def resolve_repo_root(repo_arg: str | None) -> Path:
    explicit = repo_arg or os.environ.get("ZENIX_REPO_ROOT") or ""
    if explicit:
        root = Path(explicit).expanduser().resolve()
    else:
        proc = run_cmd(["git", "rev-parse", "--show-toplevel"], check=False)
        if proc.returncode != 0 or not proc.stdout.strip():
            raise UpdateError("not inside a git repository; pass --repo <path-to-zenix>")
        root = Path(proc.stdout.strip()).resolve()
    if not (root / "pkgs").is_dir() or not (root / "lib" / "update" / "updater.py").is_file():
        raise UpdateError(f"{root} is not a zenix checkout (pass --repo <path-to-zenix> or cd into zenix)")
    return root


def main() -> int:
    parser = argparse.ArgumentParser(description="Declarative zero-bash package updater for zenix")
    parser.add_argument("target", nargs="?", default="all", help="Package name under pkgs/ or 'all'")
    parser.add_argument("--repo", default="", help="Path to local zenix checkout (defaults to current repo)")
    parser.add_argument("--dry-run", action="store_true", help="Check updates without writing/committing")
    parser.add_argument("--verify", action="store_true", help="Run flake check + native build per changed pkg")
    parser.add_argument("--commit", action="store_true", help="Commit each verified updated pkg individually")
    parser.add_argument("--allow-partial", action="store_true", help="Exit 0 after recording failed packages in GITHUB_OUTPUT")
    parser.add_argument("--summary-file", default=os.environ.get("GITHUB_STEP_SUMMARY", ""), help="Markdown summary path")
    args = parser.parse_args()

    try:
        repo_root = resolve_repo_root(args.repo)
    except UpdateError as err:
        log("error", str(err))
        return 1
    pkgs_dir = repo_root / "pkgs"
    summary_path = Path(args.summary_file) if args.summary_file else None
    is_gha = bool(os.environ.get("GITHUB_ACTIONS"))

    candidates = sorted(p for p in pkgs_dir.iterdir() if p.is_dir())
    if args.target != "all":
        candidates = [p for p in candidates if p.name == args.target]
        if not candidates:
            log("error", f"unknown package directory: pkgs/{args.target}")
            return 1

    append_summary(summary_path, ["## Package Update Report", ""])
    updated: list[str] = []
    failed: list[str] = []
    active_ctx: dict[str, Any] = {"pkg": None, "pre_dirty": False}

    def handle_signal(signum: int, _frame: Any) -> None:
        pkg_name = active_ctx.get("pkg")
        if pkg_name and not args.dry_run and not active_ctx.get("pre_dirty"):
            rollback_pkg(repo_root, pkg_name)
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGINT, handle_signal)
    signal.signal(signal.SIGTERM, handle_signal)

    for pkg_dir in candidates:
        pkg = pkg_dir.name
        update_nix = pkg_dir / "update.nix"
        spec_json = pkg_dir / "spec.json"
        if not update_nix.exists() and not spec_json.exists():
            log("skip", f"{pkg}: no spec.json or update.nix")
            append_summary(summary_path, [f"- :heavy_minus_sign: `{pkg}`: no updater configured"])
            continue

        pre_dirty = bool(run_cmd(["git", "status", "--porcelain", "--", f"pkgs/{pkg}"], cwd=repo_root).stdout.strip())
        active_ctx["pkg"] = pkg
        active_ctx["pre_dirty"] = pre_dirty
        added_intent: list[str] = []
        try:
            if update_nix.exists():
                log("info", f"{pkg}: running custom update.nix")
                if args.dry_run:
                    log("info", f"{pkg}: [dry-run] skipping custom update.nix execution")
                    append_summary(summary_path, [f"- :mag: `{pkg}` (custom update.nix skipped in dry-run)"])
                    continue
                added_intent = mark_pkg_intent(repo_root, pkg)
                run_custom_update_nix(repo_root, pkg, pkg_dir)
                diffs = compute_pkg_diffs(repo_root, pkg, pkg_dir)
            else:
                spec = load_json(spec_json)
                handler_type = require_str(f"{pkg}.spec.type", spec.get("type"))
                if handler_type not in HANDLERS:
                    raise UpdateError(f"{pkg}: unknown spec type {handler_type!r} (expected: {', '.join(HANDLERS)})")
                lock_file, existing, new_data = HANDLERS[handler_type](pkg, pkg_dir, spec)
                diffs = diff_versions(pkg, existing, new_data)
                if new_data != existing:
                    if args.dry_run:
                        log("diff", f"{pkg}: [dry-run] would update {lock_file.name}:")
                        for line in diffs:
                            log("diff", f"  {line}")
                        append_summary(summary_path, [f"- :mag: `{pkg}` (dry-run update): {', '.join(diffs)}"])
                        updated.append(pkg)
                        continue
                    atomic_write_json(lock_file, new_data)
                else:
                    log("ok", f"{pkg}: already up-to-date")
                    append_summary(summary_path, [f"- :heavy_minus_sign: `{pkg}`: already up-to-date"])
                    continue

            dirty = run_cmd(["git", "status", "--porcelain", "--", f"pkgs/{pkg}"], cwd=repo_root).stdout.strip()
            if not dirty:
                log("ok", f"{pkg}: already up-to-date")
                append_summary(summary_path, [f"- :heavy_minus_sign: `{pkg}`: already up-to-date"])
                continue

            for line in diffs:
                log("diff", f"{pkg}: {line}")

            if args.verify:
                verify_pkg(repo_root, pkg, keep_intent=args.commit)

            if args.commit:
                msg = format_commit_msg(pkg, diffs)
                run_cmd(["git", "add", "--", f"pkgs/{pkg}"], cwd=repo_root)
                run_cmd(["git", "commit", "-m", msg], cwd=repo_root)
                log("ok", f"{pkg}: committed ({msg.splitlines()[0]})")
                append_summary(summary_path, [f"- :white_check_mark: `{pkg}`: `{msg.splitlines()[0]}`"])
            else:
                clear_pkg_intent(repo_root, added_intent)
                log("ok", f"{pkg}: updated locally")
                append_summary(summary_path, [f"- :white_check_mark: `{pkg}`: updated"])
            updated.append(pkg)
        except Exception as err:
            log("error", f"{pkg}: {err}")
            if is_gha:
                print(f"::error title={pkg} update failed::Rolled back pkgs/{pkg} cleanly", flush=True)
            append_summary(summary_path, [f"### :x: `{pkg}` (failed, rolled back)", "```", str(err)[-2500:], "```", ""])
            if not args.dry_run and not pre_dirty:
                rollback_pkg(repo_root, pkg)
            failed.append(pkg)
        finally:
            active_ctx["pkg"] = None

    gh_out = os.environ.get("GITHUB_OUTPUT")
    if gh_out:
        did_commit = bool(updated) and args.commit and not args.dry_run
        sha = run_cmd(["git", "rev-parse", "HEAD"], cwd=repo_root).stdout.strip() if did_commit else ""
        with open(gh_out, "a", encoding="utf-8") as handle:
            handle.write(f"updated={'true' if did_commit else 'false'}\nsha={sha}\nfailed={','.join(failed)}\n")

    if failed:
        log("error", f"failed and rolled back: {', '.join(failed)}")
        return 0 if args.allow_partial else 1
    log("ok", f"done ({len(updated)} updated, 0 failed)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
