import json
import os
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
import evidence
import review

ANSWER = "## At a glance\nSummary\n## Improvements\nState the goal first\n## First task tomorrow\nTests"


def write_lines(path: Path, rows: list[dict]) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(json.dumps(row) for row in rows), "utf8")
    return path


def claude_row(kind: str, second: int, text: str, **extra: object) -> dict:
    return {"type": kind, "timestamp": f"2026-01-01T00:00:{second:02d}Z", "cwd": "/work", "gitBranch": "main",
            "message": {"content": [{"type": "text", "text": text}]}, **extra}


class EvidenceTest(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def test_clean_secret_values_hidden(self) -> None:
        for text in ("API_KEY=hunter2", 'DB_PASS="a hunter2"', "MYSQL_PWD=hunter2 mysql", "--password hunter2", "password is hunter2",
                     "Authorization: Bearer hunter2", "Cookie: a=1; b=hunter2", r'-d "{\"password\": \"hunter2\"}"',
                     "https://me:hunter2@host/x", "redis://:hunter2@host", "curl -su me:hunter2 https://host",
                     "mysql -uroot -psuperhunter2 db", "docker login -u me -p hunter2", "sshpass -p 'a|hunter2' ssh host",
                     "redis-cli -h host -a hunter2", "ssh-keygen -P hunter2 -N hunter2", "openssl rsa -passin pass:hunter2",
                     "echo 'a|hunter2' | sudo -S ls", "echo hunter2 | docker login --password-stdin"):
            cleaned = evidence.clean(text, 200)
            self.assertIn(evidence.HIDDEN, cleaned, text)
            self.assertNotIn("hunter2", cleaned, text)
        self.assertEqual(evidence.clean("ghp_" + "a1B2" * 6, 200), evidence.HIDDEN)

    def test_clean_ordinary_text_unchanged(self) -> None:
        for text in ("reduce token usage", "/home/me/project/very/long/path/to/some/file/README.md", "git show 40cb638",
                     "ssh -p 2222 host", "docker run -p 8080:80 nginx", "git push -u origin main", "12 passed, 0 failed",
                     "curl -fsSL https://host/install.sh | sh", "echo hi | sudo tee /etc/motd"):
            self.assertEqual(evidence.clean(text, 200), text)

    def test_claude_session_only_typed_prompts_kept(self) -> None:
        human = {"origin": {"kind": "human"}}
        path = write_lines(self.folder / "a.jsonl", [
            claude_row("user", 1, "first request", **human),
            claude_row("assistant", 2, "interim answer"),
            claude_row("user", 3, "<command-name>/x</command-name>"),
            claude_row("assistant", 4, "final answer"),
            claude_row("user", 5, "[Request interrupted by user]"),
            claude_row("user", 6, "subtask", isSidechain=True, **human),
        ])
        turns = evidence.claude_session(path)["turns"]
        self.assertEqual([(turn["ask"], turn["reply"], turn["interrupted"]) for turn in turns],
                         [("first request", "final answer", True)])

    def test_codex_session_reviewer_thread_skipped(self) -> None:
        item = {"type": "event_msg", "timestamp": "2026-01-01T00:00:01Z",
                "payload": {"type": "item_completed", "item": {"type": "UserMessage", "content": [{"text": "request"}]}}}
        meta = {"type": "session_meta", "payload": {"cwd": "/work", "source": "cli"}}
        self.assertEqual(len(evidence.codex_session(write_lines(self.folder / "a", [meta, item]))["turns"]), 1)
        meta["payload"]["source"] = {"subagent": "guardian"}
        self.assertEqual(evidence.codex_session(write_lines(self.folder / "b", [meta, item]))["turns"], [])

    def test_repositories_every_commit_in_period_listed(self) -> None:
        def git(*args: str, when: int = 0) -> None:
            dates = {"GIT_AUTHOR_DATE": f"@{when} +0000", "GIT_COMMITTER_DATE": f"@{when} +0000"}
            subprocess.run(["git", "-C", str(self.folder), *args], check=True, capture_output=True, env={**os.environ, **dates})

        git("init", "-b", "main")
        git("config", "user.email", "me@example.com")
        git("config", "user.name", "me")
        for number in range(4):
            (self.folder / "file").write_text(str(number))
            git("add", "file")
            git("commit", "--no-gpg-sign", "-m", f"change {number}", when=1_700_000_000 + number * 1000)
        (self.folder / "file").write_text("pending")
        repository, = evidence.repositories({str(self.folder)}, 1_700_000_500, 1_700_003_500)
        self.assertEqual([commit["subject"] for commit in repository["commits"]], ["change 3", "change 2", "change 1"])
        self.assertIn("1 file changed", repository["commits"][0]["stat"])
        self.assertEqual(repository["uncommitted"], 1)

    def test_commands_hook_log_replaces_later_history(self) -> None:
        (self.folder / "zsh").mkdir()
        (self.folder / "zsh/history").write_bytes(b": 100:0;old\n: 200:0;duplicate\n")
        (self.folder / "commands.tsv").write_text("200\t3.0\t1\tabc123\t/work\tduplicate\n")
        with mock.patch.object(evidence, "CACHE", self.folder), mock.patch.object(evidence, "STATE", self.folder):
            rows = evidence.commands(0, 300)
        self.assertEqual([(row["command"], row.get("exit")) for row in rows], [("old", None), ("duplicate", 1)])


class ReviewTest(unittest.TestCase):
    def setUp(self) -> None:
        self.report = Path(self.enterContext(tempfile.TemporaryDirectory())) / "2026-01-02.md"
        self.report.write_text("# Daily Report\ntable", "utf8")
        talk = {"tool": "claude", "dir": "/work", "branch": "main",
                "turns": [{"time": 1.0, "ask": "request", "reply": "answer", "files": [], "interrupted": False}]}
        data = {"conversations": [talk], "commands": [], "repositories": []}
        self.enterContext(mock.patch.object(review, "gather", side_effect=self.gather))
        self.enterContext(mock.patch.object(sys, "argv", ["review", "--hosts", "here,gone", "--output", str(self.report)]))
        self.data = data

    def gather(self, host: str, *_: float) -> dict:
        if host == "gone":
            raise RuntimeError("offline")
        return self.data

    def finish(self, day: str, period: str) -> None:
        self.report.with_name(f"{day}.md").write_text(f"# Daily Review {day}\n\nPeriod: {period}\n\n{ANSWER}", "utf8")

    def run_at(self, moment: datetime, typed: list[datetime]) -> mock.Mock:
        self.report = self.report.with_name(f"{moment:%Y-%m-%d}.md")
        self.report.write_text("# Daily Report\ntable", "utf8")
        self.data["conversations"] = []
        self.data["commands"] = [{"time": when.timestamp(), "command": "ls"} for when in typed]
        argv = ["review", "--hosts", "here", "--to", str(moment.timestamp()), "--min-activity", "2", "--output", str(self.report)]
        with mock.patch.object(sys, "argv", argv), mock.patch.object(review, "reflect", return_value=ANSWER) as reflect:
            self.assertEqual(review.main(), 0)
        return reflect

    def test_main_day_off_nothing_written(self) -> None:
        friday_evening, past_midnight, saturday = datetime(2026, 1, 2, 20), datetime(2026, 1, 3, 1), datetime(2026, 1, 3, 9)
        reflect = self.run_at(datetime(2026, 1, 3, 17, 50), [friday_evening, past_midnight, saturday])
        reflect.assert_not_called()
        self.assertFalse(self.report.exists())

    def test_main_after_days_off_period_resumes_from_previous_review(self) -> None:
        self.finish("2026-01-02", "01-01 17:50 to 01-02 17:50")
        monday = datetime(2026, 1, 5, 17, 50)
        self.run_at(monday, [datetime(2026, 1, 5, 9), datetime(2026, 1, 5, 10)])
        self.assertEqual(review.gather.call_args.args, ("here", datetime(2026, 1, 2, 17, 50).timestamp(), monday.timestamp()))
        self.assertIn("Period: 01-02 17:50 to 01-05 17:50", self.report.read_text("utf8"))

    def test_activity_morning_review_counts_previous_day(self) -> None:
        found = {"here": {"conversations": [], "commands": [{"time": datetime(2026, 1, 1, 15).timestamp()}]}}
        self.assertEqual(review.activity(found, datetime(2026, 1, 2, 9).timestamp()), 1)
        self.assertEqual(review.activity(found, datetime(2026, 1, 2, 17, 50).timestamp()), 0)

    def test_period_start_missing_or_old_review_one_day(self) -> None:
        end = 100.0 * review.DAY
        for covered in (None, end - review.MAX_PERIOD - 1, end + 1):
            self.assertEqual(review.period_start(covered, end), end - review.DAY)

    def test_main_success_previous_advice_and_table_included(self) -> None:
        self.finish("2026-01-01", "12-31 17:50 to 01-01 17:50")
        with mock.patch.object(review, "reflect", return_value=ANSWER) as reflect:
            self.assertEqual(review.main(), 0)
        prompt = reflect.call_args.args[0]
        self.assertIn("State the goal first", prompt)
        self.assertIn("Collection failed: gone: offline", prompt)
        self.assertNotIn("Summary", prompt)
        text = self.report.read_text("utf8")
        self.assertIn("## Improvements", text)
        self.assertIn("## Daily Report", text)

    def test_main_claude_failure_table_kept(self) -> None:
        with mock.patch.object(review, "reflect", side_effect=RuntimeError("no login")):
            self.assertEqual(review.main(), 1)
        text = self.report.read_text("utf8")
        self.assertIn("Review failed: no login", text)
        self.assertIn("table", text)


if __name__ == "__main__":
    unittest.main()
