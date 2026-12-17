"""Collect one host's work evidence as JSON. Standard library only: it also runs remotely."""
import json
import os
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path
from typing import Any, Callable, Iterator

HOME = Path.home()
STATE = Path(os.getenv("XDG_STATE_HOME") or HOME / ".local/state") / "rex-daily"
CACHE = Path(os.getenv("XDG_CACHE_HOME") or HOME / ".cache")
HIDDEN = "[redacted]"
KEYWORD = r"(?:password|passwd|passphrase|secret|token|api[_-]?key|authorization|cookie)"
VALUE = r"""(?:\\?"[^"\n]*"?|\\?'[^'\n]*'?|[^\s"']+)"""
READS_PASSWORD = r"(?:\bsudo\b.*\s-\w*S\b|--password-stdin|\bchpasswd\b)"
# Short password options by tool. Elsewhere the same letters mean a port, a path or a user.
PASSWORD_OPTIONS = {
    r"mysql\w*|mariadb\w*|mongo\w*|sshpass|7z\w*|login": "p",
    r"zip|unzip|ssh-keygen": "NP",
    r"redis-cli": "a",
    r"ldap\w+": "w",
    r"curl": "bu",
}


def hide_options(letters: str) -> Callable[[re.Match[str]], str]:
    option = re.compile(rf"(\s-\w*?[{letters}]\s*){VALUE}")
    return lambda command: option.sub(r"\1" + HIDDEN, command[0])


SECRETS = [
    (re.compile(r"""(?i)(\b(?:authorization|cookie)\b[\\"']*\s*[=:]\s*[\\"']*)[^"'\n]+"""), r"\1" + HIDDEN),
    (re.compile(rf"""(?i)((?<![\w-])[\w-]*{KEYWORD}[\w-]*[\\"']*\s*[=:]\s*)(?:bearer\s+|basic\s+)?{VALUE}"""), r"\1" + HIDDEN),
    (re.compile(rf"(?i)(\b\w*(?:pass|_pwd)\w*=|\bpass:){VALUE}"), r"\1" + HIDDEN),
    (re.compile(rf"(?i)(--?(?:{KEYWORD}|pass)\s+|\bpassword\s+(?:is\s+)?){VALUE}"), r"\1" + HIDDEN),
    (re.compile(rf"\b(echo|printf)\b.*(?=\|[^|\n]*{READS_PASSWORD})"), r"\1 " + HIDDEN + " "),
    *((re.compile(rf"\b(?:{tools})\b.*"), hide_options(letters)) for tools, letters in PASSWORD_OPTIONS.items()),
    (re.compile(r"(?i)(\bbearer\s+)[\w.~+/=-]{8,}"), r"\1" + HIDDEN),
    (re.compile(r"(://[^/\s:@]*:)[^/\s@]+@"), r"\1" + HIDDEN + "@"),
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|\Z)", re.S), HIDDEN),
    (re.compile(r"\b(?:sk-[\w-]{12,}|gh[pousr]_\w{16,}|github_pat_\w+|xox[a-z]-[\w-]+|AKIA[A-Z0-9]{12,}|eyJ[\w-]+\.[\w-]+\.[\w-]*)"), HIDDEN),
    (re.compile(r"\b(?=[A-Za-z0-9_+=-]*\d)(?=[A-Za-z0-9_+=-]*[A-Z])(?=[A-Za-z0-9_+=-]*[a-z])[A-Za-z0-9_+=-]{40,}"), HIDDEN),
]


def clean(text: str, limit: int) -> str:
    for pattern, replacement in SECRETS:
        text = pattern.sub(replacement, text)
    text = text.strip()
    return text if len(text) <= limit else text[:limit] + " ...(truncated)"


def records(path: Path) -> Iterator[dict[str, Any]]:
    with path.open(encoding="utf8", errors="replace") as lines:
        for line in lines:
            try:
                record = json.loads(line)
            except ValueError:
                continue
            if isinstance(record, dict):
                yield record


def epoch(record: dict[str, Any]) -> float:
    try:
        return datetime.fromisoformat(record["timestamp"].replace("Z", "+00:00")).timestamp()
    except (KeyError, ValueError, AttributeError):
        return 0.0


def text_of(content: Any) -> str:
    if isinstance(content, str):
        return content
    parts = [part for part in content or [] if isinstance(part, dict)]
    return "\n".join(part["text"] for part in parts if isinstance(part.get("text"), str))


def new_turn(record: dict[str, Any], ask: str) -> dict[str, Any]:
    return {"time": epoch(record), "ask": clean(ask, 2000), "reply": "", "files": [], "interrupted": False}


def claude_session(path: Path) -> dict[str, Any]:
    session: dict[str, Any] = {"tool": "claude", "dir": "", "branch": "", "turns": []}
    for record in records(path):
        kind = record.get("type")
        if kind not in ("user", "assistant") or record.get("isSidechain"):
            continue
        content = (record.get("message") or {}).get("content")
        text = text_of(content)
        turns = session["turns"]
        if kind == "user":
            origin = record.get("origin")
            if isinstance(origin, dict) and origin.get("kind") == "human":
                session["dir"] = session["dir"] or record.get("cwd", "")
                session["branch"] = record.get("gitBranch") or session["branch"]
                turns.append(new_turn(record, text))
            elif turns and text.startswith("[Request interrupted"):
                turns[-1]["interrupted"] = True
        elif turns:
            turns[-1]["reply"] = clean(text, 1500) or turns[-1]["reply"]
            for part in content if isinstance(content, list) else []:
                name = (part.get("input") or {}).get("file_path") if part.get("name") in ("Edit", "Write") else None
                if name and name not in turns[-1]["files"]:
                    turns[-1]["files"].append(name)
    return session


def codex_session(path: Path) -> dict[str, Any]:
    session: dict[str, Any] = {"tool": "codex", "dir": "", "branch": "", "turns": []}
    for record in records(path):
        payload = record.get("payload") or {}
        if record.get("type") == "session_meta":
            if isinstance(payload.get("source"), dict):
                return session
            session["dir"] = payload.get("cwd", "")
            session["branch"] = (payload.get("git") or {}).get("branch", "")
        item = payload.get("item") or {}
        if payload.get("type") != "item_completed":
            continue
        text = text_of(item.get("content"))
        if item.get("type") == "UserMessage":
            session["turns"].append(new_turn(record, text))
        elif item.get("type") == "AgentMessage" and session["turns"]:
            session["turns"][-1]["reply"] = clean(text, 1500)
    return session


def conversations(start: float, end: float) -> list[dict[str, Any]]:
    sources = [
        (claude_session, (HOME / ".claude/projects").glob("*/*.jsonl")),
        (codex_session, (HOME / ".codex/sessions").rglob("*.jsonl")),
    ]
    found = []
    for parse, paths in sources:
        for path in paths:
            if path.stat().st_mtime < start:
                continue
            session = parse(path)
            session["turns"] = [turn for turn in session["turns"] if start <= turn["time"] < end and turn["ask"]]
            if session["turns"]:
                found.append(session)
    return sorted(found, key=lambda session: session["turns"][0]["time"])


def logged_commands() -> list[dict[str, Any]]:
    path = STATE / "commands.tsv"
    if not path.exists():
        return []
    rows = []
    for line in path.read_text("utf8", "replace").splitlines():
        fields = line.split("\t", 5)
        try:
            began, seconds, code = float(fields[0]), float(fields[1]), int(fields[2])
            rows.append({"time": began, "seconds": round(seconds), "exit": code,
                         "block": fields[3], "dir": fields[4], "command": fields[5]})
        except (IndexError, ValueError):
            continue
    return rows


def history_commands() -> list[dict[str, Any]]:
    path = CACHE / "zsh/history"
    if not path.exists():
        return []
    # zsh stores some non-ASCII bytes as 0x83 followed by the byte XOR 0x20.
    raw = re.sub(rb"\x83(.)", lambda match: bytes([match[1][0] ^ 0x20]), path.read_bytes(), flags=re.S)
    found = re.findall(r"^: (\d+):\d+;(.*(?:\\\n.*)*)", raw.decode("utf8", "replace"), re.M)
    return [{"time": float(began), "command": command} for began, command in found]


def commands(start: float, end: float) -> list[dict[str, Any]]:
    logged = logged_commands()
    # The plain history only covers the time before the shell hook was installed.
    since = logged[0]["time"] if logged else float("inf")
    rows = [row for row in history_commands() if row["time"] < since] + logged
    rows = [row for row in rows if start <= row["time"] < end]
    for row in rows:
        row["command"] = clean(row["command"], 300)
    return sorted(rows, key=lambda row: row["time"])


def git(directory: str, *args: str) -> str:
    result = subprocess.run(["git", "-C", directory, *args], capture_output=True, text=True, errors="replace", timeout=30)
    # A bare strip() would also eat the record separators of the log format.
    return result.stdout.strip("\n") if result.returncode == 0 else ""


def repositories(directories: set[str], start: float, end: float) -> list[dict[str, Any]]:
    roots = {git(path, "rev-parse", "--show-toplevel") for path in directories if path and Path(path).is_dir()}
    found = []
    for root in sorted(roots - {""}):
        log = git(root, "log", "--all", "--no-merges", f"--since=@{int(start)}", f"--until=@{int(end)}",
                  "--author=" + git(root, "config", "user.email"), "--shortstat", "--format=%x1e%h%x1f%ct%x1f%s%x1f")
        commits = []
        for entry in log.split("\x1e")[1:]:
            commit, when, subject, stat = entry.split("\x1f")
            commits.append({"hash": commit, "time": int(when), "subject": clean(subject, 200), "stat": stat.strip()})
        uncommitted = len(git(root, "status", "--porcelain").splitlines())
        if commits or uncommitted:
            found.append({"root": root, "branch": git(root, "branch", "--show-current"),
                          "commits": commits, "uncommitted": uncommitted})
    return found


def collect(start: float, end: float) -> dict[str, Any]:
    talks = conversations(start, end)
    shell = commands(start, end)
    directories = {row.get("dir", "") for row in [*talks, *shell]}
    return {"conversations": talks, "commands": shell, "repositories": repositories(directories, start, end)}


if __name__ == "__main__":
    os.umask(0o077)
    result = json.dumps(collect(float(sys.argv[1]), float(sys.argv[2])), ensure_ascii=False)
    if len(sys.argv) > 3:
        target = Path(sys.argv[3]).expanduser()
        target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        target.write_text(result, "utf8")
    else:
        print(result)
