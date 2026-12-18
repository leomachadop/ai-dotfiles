"""Validation tests for the ai-dotfiles installers.

Run with: python -m pytest -q
"""

from __future__ import annotations

import http.server
import itertools
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import threading
import zipfile
from contextlib import contextmanager
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parent.parent
CLAUDE_SRC = REPO_ROOT / "claude"
PS_SCRIPT = REPO_ROOT / "scripts" / "install-claude.ps1"
PS_WRAPPER = REPO_ROOT / "install.ps1"
SH_SCRIPT = REPO_ROOT / "scripts" / "install-claude.sh"
SH_WRAPPER = REPO_ROOT / "install.sh"
MANIFEST_NAME = ".ai-dotfiles-manifest.json"

EXPECTED_MANAGED = sorted(
    [
        "CLAUDE.md",
        "rules/backend-java.md",
        "rules/git-and-pr.md",
        "rules/python-aws.md",
        "rules/windows-docker.md",
        "skills/human-readme/SKILL.md",
        "skills/pr/SKILL.md",
    ]
)


# --------------------------------------------------------------------------- #
# Tool discovery
# --------------------------------------------------------------------------- #


def _ps_hosts() -> list[str]:
    hosts: list[str] = []
    if sys.platform == "win32":
        system_root = os.environ.get("SystemRoot", r"C:\Windows")
        ps5 = Path(system_root) / "System32" / "WindowsPowerShell" / "v1.0" / "powershell.exe"
        if ps5.exists():
            hosts.append(str(ps5))
        pwsh = shutil.which("pwsh")
        if pwsh:
            hosts.append(pwsh)
    else:
        pwsh = shutil.which("pwsh")
        if pwsh:
            hosts.append(pwsh)
    return hosts


def _find_bash() -> str | None:
    if sys.platform == "win32":
        program_files = os.environ.get("ProgramFiles", r"C:\Program Files")
        candidates = [
            Path(program_files) / "Git" / "bin" / "bash.exe",
            Path(program_files) / "Git" / "usr" / "bin" / "bash.exe",
        ]
        for candidate in candidates:
            if candidate.exists():
                return str(candidate)
        return None
    return shutil.which("bash")


PS_HOSTS = _ps_hosts()
BASH = _find_bash()


# --------------------------------------------------------------------------- #
# Process helpers
# --------------------------------------------------------------------------- #


def ps_quote(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def output(result: subprocess.CompletedProcess) -> str:
    return (result.stdout or "") + (result.stderr or "")


def _ps_base_command(host: str) -> list[str]:
    cmd = [host, "-NoProfile", "-NonInteractive"]
    if sys.platform == "win32":
        cmd += ["-ExecutionPolicy", "Bypass"]
    return cmd


def run_ps_file(
    host: str,
    script: Path,
    args: list[str],
    *,
    env_extra: dict[str, str] | None = None,
    timeout: int = 120,
) -> subprocess.CompletedProcess:
    env = os.environ.copy()
    if env_extra:
        env.update(env_extra)
    cmd = _ps_base_command(host) + ["-File", str(script), *args]
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        env=env,
        timeout=timeout,
        encoding="utf-8",
        errors="replace",
    )


def run_ps_command(
    host: str,
    command: str,
    *,
    cwd: Path | None = None,
    env_extra: dict[str, str] | None = None,
    timeout: int = 120,
) -> subprocess.CompletedProcess:
    env = os.environ.copy()
    if env_extra:
        env.update(env_extra)
    cmd = _ps_base_command(host) + ["-Command", command]
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        env=env,
        timeout=timeout,
        encoding="utf-8",
        errors="replace",
        cwd=str(cwd) if cwd else None,
    )


def run_sh(
    bash: str,
    script: Path,
    args: list[str],
    *,
    env_extra: dict[str, str] | None = None,
    cwd: Path | None = None,
    timeout: int = 120,
) -> subprocess.CompletedProcess:
    env = os.environ.copy()
    env.pop("CDPATH", None)
    if env_extra:
        env.update(env_extra)
    return subprocess.run(
        [bash, script.as_posix(), *args],
        capture_output=True,
        text=True,
        env=env,
        timeout=timeout,
        encoding="utf-8",
        errors="replace",
        cwd=str(cwd or REPO_ROOT),
    )


# --------------------------------------------------------------------------- #
# Installer adapters (PowerShell per host + Bash)
# --------------------------------------------------------------------------- #


class PsInstaller:
    kind = "powershell"

    def __init__(self, host: str):
        self.host = host
        self.label = f"ps-{Path(host).name}"

    def format_path(self, path: Path) -> str:
        return str(path)

    def home_env(self, home: Path) -> dict[str, str]:
        return {"HOME": str(home), "USERPROFILE": str(home)}

    def flags(self, *, target=None, mode=None, dry_run=False, uninstall=False) -> list[str]:
        args: list[str] = []
        if target is not None:
            args += ["-Target", self.format_path(target)]
        if mode is not None:
            args += ["-Mode", mode]
        if dry_run:
            args += ["-DryRun"]
        if uninstall:
            args += ["-Uninstall"]
        return args

    def run(self, args: list[str], *, script: str = "inner", env_extra=None) -> subprocess.CompletedProcess:
        path = PS_SCRIPT if script == "inner" else PS_WRAPPER
        return run_ps_file(self.host, path, args, env_extra=env_extra)


class ShInstaller:
    kind = "bash"

    def __init__(self, bash: str):
        self.bash = bash
        self.label = "bash"

    def format_path(self, path: Path) -> str:
        return path.as_posix()

    def home_env(self, home: Path) -> dict[str, str]:
        return {"HOME": home.as_posix()}

    def flags(self, *, target=None, mode=None, dry_run=False, uninstall=False) -> list[str]:
        args: list[str] = []
        if target is not None:
            args += ["--target", self.format_path(target)]
        if mode is not None:
            args += ["--mode", mode]
        if dry_run:
            args += ["--dry-run"]
        if uninstall:
            args += ["--uninstall"]
        return args

    def run(self, args: list[str], *, script: str = "inner", env_extra=None) -> subprocess.CompletedProcess:
        path = SH_SCRIPT if script == "inner" else SH_WRAPPER
        return run_sh(self.bash, path, args, env_extra=env_extra)


INSTALLERS = [PsInstaller(host) for host in PS_HOSTS]
if BASH:
    INSTALLERS.append(ShInstaller(BASH))


@pytest.fixture(
    params=INSTALLERS or ["<none>"],
    ids=lambda item: item if isinstance(item, str) else item.label,
)
def installer(request):
    if request.param == "<none>":
        pytest.skip("Neither PowerShell nor bash is available")
    return request.param


@pytest.fixture(params=PS_HOSTS or ["<none>"], ids=lambda item: Path(item).name if item != "<none>" else item)
def ps(request):
    if request.param == "<none>":
        pytest.skip("PowerShell is not available")
    return request.param


@pytest.fixture
def bash_bin():
    if not BASH:
        pytest.skip("bash is not available")
    return BASH


# --------------------------------------------------------------------------- #
# Filesystem helpers
# --------------------------------------------------------------------------- #


def read_manifest(claude_dir: Path) -> dict:
    return json.loads((claude_dir / MANIFEST_NAME).read_text(encoding="utf-8"))


def seed_unrelated(claude_dir: Path) -> dict[str, bytes]:
    files = {
        "settings.json": b'{"model": "opus"}\n',
        "settings.local.json": b'{"permissions": {}}\n',
        ".credentials.json": b'{"secret": "do-not-touch"}\n',
        "history.jsonl": b'{"cmd": "ls"}\n',
        "projects/abc/session.jsonl": b"{}\n",
        "rules/custom-rule.md": b"# Custom user rule\n",
        "skills/my-skill/SKILL.md": b"---\nname: my-skill\ndescription: custom\n---\n# Mine\n",
    }
    for rel, content in files.items():
        path = claude_dir / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
    return files


def assert_unrelated_intact(claude_dir: Path, files: dict[str, bytes]) -> None:
    for rel, content in files.items():
        path = claude_dir / rel
        assert path.is_file(), f"unrelated file was removed: {rel}"
        assert path.read_bytes() == content, f"unrelated file was modified: {rel}"


def assert_managed_installed(claude_dir: Path) -> None:
    for rel in EXPECTED_MANAGED:
        dest = claude_dir / rel
        assert dest.is_file(), f"missing installed file: {rel}"
        assert not dest.is_symlink(), f"expected regular copy: {rel}"
        assert dest.read_bytes() == (CLAUDE_SRC / rel).read_bytes(), f"content mismatch: {rel}"
    manifest = read_manifest(claude_dir)
    assert manifest["tool"] == "ai-dotfiles"
    assert manifest["mode"] == "copy"
    assert sorted(manifest["managedFiles"]) == EXPECTED_MANAGED


# --------------------------------------------------------------------------- #
# Syntax & content tests
# --------------------------------------------------------------------------- #


def test_powershell_syntax():
    if not PS_HOSTS:
        pytest.skip("PowerShell is not available")
    for host, script in itertools.product(PS_HOSTS, [PS_SCRIPT, PS_WRAPPER]):
        command = (
            "$errs = $null; $toks = $null; "
            f"[void][System.Management.Automation.Language.Parser]::ParseFile({ps_quote(str(script))}, [ref]$toks, [ref]$errs); "
            "if (@($errs).Count -gt 0) { $errs | ForEach-Object { Write-Output $_.Message }; exit 1 }"
        )
        result = run_ps_command(host, command)
        assert result.returncode == 0, f"{script} has PowerShell syntax errors:\n{output(result)}"


def test_bash_syntax():
    if not BASH:
        pytest.skip("bash is not available")
    for script in (SH_SCRIPT, SH_WRAPPER):
        result = subprocess.run(
            [BASH, "-n", script.as_posix()],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        assert result.returncode == 0, f"{script} has bash syntax errors:\n{output(result)}"


def test_content_files_are_valid():
    claude_md = (CLAUDE_SRC / "CLAUDE.md").read_text(encoding="utf-8")
    assert len(claude_md.splitlines()) < 100

    for scoped in ("windows-docker.md", "backend-java.md", "python-aws.md"):
        text = (CLAUDE_SRC / "rules" / scoped).read_text(encoding="utf-8")
        assert text.startswith("---\n"), f"{scoped} must start with YAML frontmatter"
        front = text.split("---\n", 2)[1]
        assert "paths:" in front, f"{scoped} must define paths:"

    git_rule = (CLAUDE_SRC / "rules" / "git-and-pr.md").read_text(encoding="utf-8")
    assert not git_rule.startswith("---"), "git-and-pr.md is global and must not be path-scoped"

    for skill_dir in sorted((CLAUDE_SRC / "skills").iterdir()):
        skill = (skill_dir / "SKILL.md").read_text(encoding="utf-8")
        assert skill.startswith("---\n"), f"{skill_dir.name}/SKILL.md must start with YAML frontmatter"
        front = skill.split("---\n", 2)[1]
        assert f"name: {skill_dir.name}" in front
        assert "description:" in front


# --------------------------------------------------------------------------- #
# Installer lifecycle tests (run for every PowerShell host and for Bash)
# --------------------------------------------------------------------------- #


def test_install_copy_creates_managed_files(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    claude_dir.mkdir()
    unrelated = seed_unrelated(claude_dir)

    result = installer.run(installer.flags(target=claude_dir, mode="copy"))
    assert result.returncode == 0, output(result)

    assert_managed_installed(claude_dir)
    assert_unrelated_intact(claude_dir, unrelated)


def test_install_is_idempotent(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    first = installer.run(installer.flags(target=claude_dir))
    assert first.returncode == 0, output(first)
    manifest_before = (claude_dir / MANIFEST_NAME).read_bytes()

    second = installer.run(installer.flags(target=claude_dir))
    assert second.returncode == 0, output(second)
    assert "[create]" not in second.stdout
    assert "[update]" not in second.stdout
    assert "[backup]" not in second.stdout
    assert second.stdout.count("[unchanged]") == len(EXPECTED_MANAGED)
    assert (claude_dir / MANIFEST_NAME).read_bytes() == manifest_before
    assert_managed_installed(claude_dir)


def test_dry_run_writes_nothing(installer, tmp_path):
    claude_dir = tmp_path / ".claude"

    result = installer.run(installer.flags(target=claude_dir, dry_run=True))
    assert result.returncode == 0, output(result)
    assert not claude_dir.exists(), "dry-run must not create the target directory"
    assert "[dry-run]" in result.stdout

    claude_dir.mkdir()
    existing = claude_dir / "CLAUDE.md"
    existing.write_text("my personal notes\n", encoding="utf-8")

    result = installer.run(installer.flags(target=claude_dir, dry_run=True))
    assert result.returncode == 0, output(result)
    assert sorted(p.name for p in claude_dir.iterdir()) == ["CLAUDE.md"]
    assert existing.read_text(encoding="utf-8") == "my personal notes\n"
    assert "backup" in result.stdout
    assert "create" in result.stdout
    assert not (claude_dir / MANIFEST_NAME).exists()
    assert not (claude_dir / "rules").exists()
    assert not (claude_dir / "skills").exists()


def test_backup_pre_existing_claude_md(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    claude_dir.mkdir()
    original = "my old custom instructions\n"
    (claude_dir / "CLAUDE.md").write_text(original, encoding="utf-8")

    result = installer.run(installer.flags(target=claude_dir))
    assert result.returncode == 0, output(result)
    assert (claude_dir / "CLAUDE.md").read_bytes() == (CLAUDE_SRC / "CLAUDE.md").read_bytes()

    backups = list(claude_dir.glob("CLAUDE.md.bak.*"))
    assert len(backups) == 1
    assert backups[0].read_text(encoding="utf-8") == original
    assert re.fullmatch(r"CLAUDE\.md\.bak\.\d{8}-\d{6}(?:-\d+)?", backups[0].name)

    second = installer.run(installer.flags(target=claude_dir))
    assert second.returncode == 0, output(second)
    assert len(list(claude_dir.glob("CLAUDE.md.bak.*"))) == 1
    assert "[backup]" not in second.stdout


def test_preserves_unrelated_files_through_lifecycle(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    claude_dir.mkdir()
    unrelated = seed_unrelated(claude_dir)

    for args in (
        installer.flags(target=claude_dir),
        installer.flags(target=claude_dir),
        installer.flags(target=claude_dir, uninstall=True),
    ):
        result = installer.run(args)
        assert result.returncode == 0, output(result)
        assert_unrelated_intact(claude_dir, unrelated)


def test_uninstall_removes_only_managed_files(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    claude_dir.mkdir()
    unrelated = seed_unrelated(claude_dir)

    install = installer.run(installer.flags(target=claude_dir))
    assert install.returncode == 0, output(install)

    result = installer.run(installer.flags(target=claude_dir, uninstall=True))
    assert result.returncode == 0, output(result)
    for rel in EXPECTED_MANAGED:
        assert not (claude_dir / rel).exists(), f"not removed: {rel}"
    assert not (claude_dir / MANIFEST_NAME).exists()
    assert not (claude_dir / "skills" / "pr").exists(), "empty managed skill directory should be pruned"
    assert not (claude_dir / "skills" / "human-readme").exists()
    assert_unrelated_intact(claude_dir, unrelated)

    second = installer.run(installer.flags(target=claude_dir, uninstall=True))
    assert second.returncode == 0, output(second)
    assert "nothing to uninstall" in second.stdout.lower()
    assert_unrelated_intact(claude_dir, unrelated)


def test_uninstall_dry_run_changes_nothing(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    install = installer.run(installer.flags(target=claude_dir))
    assert install.returncode == 0, output(install)

    before = sorted(p.relative_to(claude_dir).as_posix() for p in claude_dir.rglob("*") if p.is_file())
    result = installer.run(installer.flags(target=claude_dir, uninstall=True, dry_run=True))
    assert result.returncode == 0, output(result)
    after = sorted(p.relative_to(claude_dir).as_posix() for p in claude_dir.rglob("*") if p.is_file())

    assert before == after
    assert "[dry-run]" in result.stdout
    assert (claude_dir / MANIFEST_NAME).exists()


def test_syncs_manifest_and_backs_up_unmanaged_conflicts(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    rules_dir = claude_dir / "rules"
    rules_dir.mkdir(parents=True)
    (rules_dir / "obsolete.md").write_text("old rule\n", encoding="utf-8")
    (rules_dir / "git-and-pr.md").write_text("my custom git rule\n", encoding="utf-8")
    manifest = {
        "tool": "ai-dotfiles",
        "schemaVersion": 1,
        "mode": "copy",
        "managedFiles": ["rules/obsolete.md"],
    }
    (claude_dir / MANIFEST_NAME).write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    result = installer.run(installer.flags(target=claude_dir))
    assert result.returncode == 0, output(result)

    assert not (rules_dir / "obsolete.md").exists(), "stale managed file should be removed"
    assert "remove" in result.stdout.lower()

    backups = list(rules_dir.glob("git-and-pr.md.bak.*"))
    assert len(backups) == 1
    assert backups[0].read_text(encoding="utf-8") == "my custom git rule\n"
    assert (rules_dir / "git-and-pr.md").read_bytes() == (CLAUDE_SRC / "rules" / "git-and-pr.md").read_bytes()
    assert "[backup]" in result.stdout
    assert sorted(read_manifest(claude_dir)["managedFiles"]) == EXPECTED_MANAGED


def test_root_wrapper_delegates_to_local_installer(installer, tmp_path):
    claude_dir = tmp_path / ".claude"

    dry = installer.run(installer.flags(target=claude_dir, dry_run=True), script="wrapper")
    assert dry.returncode == 0, output(dry)
    assert not claude_dir.exists()
    assert "[dry-run]" in dry.stdout

    real = installer.run(installer.flags(target=claude_dir), script="wrapper")
    assert real.returncode == 0, output(real)
    assert_managed_installed(claude_dir)


def test_default_target_uses_home(installer, tmp_path):
    home = tmp_path / "home"
    home.mkdir()

    result = installer.run([], env_extra=installer.home_env(home))
    assert result.returncode == 0, output(result)
    assert_managed_installed(home / ".claude")


def test_symlink_mode(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    claude_dir.mkdir()

    result = installer.run(installer.flags(target=claude_dir, mode="symlink"))
    if result.returncode != 0:
        text = output(result)
        assert "symlink" in text.lower(), text
        assert list(claude_dir.iterdir()) == [], "failed symlink preflight must not modify the target"
        pytest.skip("symlinks are not permitted in this environment")

    for rel in EXPECTED_MANAGED:
        dest = claude_dir / rel
        src = CLAUDE_SRC / rel
        assert dest.is_symlink(), f"expected symlink: {rel}"
        assert dest.resolve() == src.resolve(), f"symlink points to wrong target: {rel}"
        assert dest.read_bytes() == src.read_bytes(), f"symlink target content mismatch: {rel}"
    manifest = read_manifest(claude_dir)
    assert manifest["mode"] == "symlink"
    assert sorted(manifest["managedFiles"]) == EXPECTED_MANAGED

    again = installer.run(installer.flags(target=claude_dir, mode="symlink"))
    assert again.returncode == 0, output(again)
    assert again.stdout.count("[unchanged]") == len(EXPECTED_MANAGED)

    switched = installer.run(installer.flags(target=claude_dir, mode="copy"))
    assert switched.returncode == 0, output(switched)
    assert_managed_installed(claude_dir)

    back = installer.run(installer.flags(target=claude_dir, mode="symlink"))
    assert back.returncode == 0, output(back)
    assert (claude_dir / "CLAUDE.md").is_symlink()

    uninstalled = installer.run(installer.flags(target=claude_dir, uninstall=True))
    assert uninstalled.returncode == 0, output(uninstalled)
    for rel in EXPECTED_MANAGED:
        dest = claude_dir / rel
        assert not dest.exists() and not dest.is_symlink(), f"not removed: {rel}"
        assert (CLAUDE_SRC / rel).is_file(), "uninstall must never delete repository sources"


def test_rejects_invalid_mode(installer, tmp_path):
    claude_dir = tmp_path / ".claude"
    result = installer.run(installer.flags(target=claude_dir, mode="bogus"))
    assert result.returncode != 0
    assert not claude_dir.exists()


# --------------------------------------------------------------------------- #
# Remote one-liner bootstrap tests (local HTTP server, no external network)
# --------------------------------------------------------------------------- #


@contextmanager
def _serve_directory(directory: Path):
    class QuietHandler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(directory), **kwargs)

        def log_message(self, format, *args):  # noqa: A002
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{server.server_address[1]}"
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=5)


@pytest.fixture(scope="module")
def remote_archives(tmp_path_factory):
    base = tmp_path_factory.mktemp("archives")
    zip_path = base / "ai-dotfiles-main.zip"
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as zf:
        for pkg_dir in ("claude", "scripts"):
            for path in sorted((REPO_ROOT / pkg_dir).rglob("*")):
                if path.is_file():
                    rel = path.relative_to(REPO_ROOT).as_posix()
                    zf.writestr(f"ai-dotfiles-main/{rel}", path.read_bytes())
    tar_path = base / "ai-dotfiles-main.tar.gz"
    with tarfile.open(tar_path, "w:gz") as tf:
        for pkg_dir in ("claude", "scripts"):
            tf.add(str(REPO_ROOT / pkg_dir), arcname=f"ai-dotfiles-main/{pkg_dir}")

    with _serve_directory(base) as url:
        yield {"zip": f"{url}/{zip_path.name}", "tar": f"{url}/{tar_path.name}"}


def test_ps_remote_bootstrap_via_iex(ps, tmp_path, remote_archives):
    home = tmp_path / "home"
    home.mkdir()
    work = tmp_path / "work"
    work.mkdir()
    env = {
        "HOME": str(home),
        "USERPROFILE": str(home),
        "AI_DOTFILES_ARCHIVE_URL": remote_archives["zip"],
    }
    command = f"Invoke-Expression (Get-Content -Raw -LiteralPath {ps_quote(str(PS_WRAPPER))})"
    result = run_ps_command(ps, command, cwd=work, env_extra=env)

    assert result.returncode == 0, output(result)
    assert "Downloading" in result.stdout
    assert_managed_installed(home / ".claude")


def test_ps_remote_rejects_symlink_mode(ps, tmp_path):
    home = tmp_path / "home"
    home.mkdir()
    work = tmp_path / "work"
    work.mkdir()
    env = {
        "HOME": str(home),
        "USERPROFILE": str(home),
        "AI_DOTFILES_ARCHIVE_URL": "http://127.0.0.1:9/unreachable.zip",
    }
    command = (
        f"$sb = [scriptblock]::Create((Get-Content -Raw -LiteralPath {ps_quote(str(PS_WRAPPER))})); "
        "& $sb -Mode Symlink"
    )
    result = run_ps_command(ps, command, cwd=work, env_extra=env)

    assert result.returncode != 0
    assert "symlink" in output(result).lower()
    assert not (home / ".claude").exists()


def test_sh_remote_bootstrap_via_stdin(bash_bin, tmp_path, remote_archives):
    home = tmp_path / "home"
    home.mkdir()
    work = tmp_path / "work"
    work.mkdir()
    env = os.environ.copy()
    env.pop("CDPATH", None)
    env.update({"HOME": home.as_posix(), "AI_DOTFILES_ARCHIVE_URL": remote_archives["tar"]})

    result = subprocess.run(
        [bash_bin],
        input=SH_WRAPPER.read_text(encoding="utf-8"),
        cwd=str(work),
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
        encoding="utf-8",
        errors="replace",
    )

    assert result.returncode == 0, output(result)
    assert "Downloading" in result.stdout
    assert_managed_installed(home / ".claude")


def test_sh_remote_rejects_symlink_mode(bash_bin, tmp_path):
    home = tmp_path / "home"
    home.mkdir()
    work = tmp_path / "work"
    work.mkdir()
    env = os.environ.copy()
    env.pop("CDPATH", None)
    env.update({"HOME": home.as_posix(), "AI_DOTFILES_ARCHIVE_URL": "http://127.0.0.1:9/unreachable.tar.gz"})

    result = subprocess.run(
        [bash_bin, "-s", "--", "--mode", "symlink"],
        input=SH_WRAPPER.read_text(encoding="utf-8"),
        cwd=str(work),
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
        encoding="utf-8",
        errors="replace",
    )

    assert result.returncode != 0
    assert "symlink" in output(result).lower()
    assert not (home / ".claude").exists()
