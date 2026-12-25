#!/usr/bin/env python3
"""Build and judge evidence-based review replies. Standard library only; Python 3.9+."""

import argparse
import json
import os
import re
import shlex
import signal
import subprocess
import sys

FULL_MODE = "Do a full review of the branch's final diff. Read every changed file, then the callers and guards the change relies on. You get exactly one review of this change. There is no second model review: the next round only runs the mechanical acceptance script. Report every blocker now, together, each with proof that can be turned into a check."

TRACE_ANCHOR = re.compile(r"(?<![A-Za-z0-9_./\\-])(?P<path>[A-Za-z0-9_./\\-][A-Za-z0-9_./\\$@%~+,;=\[\]-]*):(?P<line>[1-9][0-9]*)(?![0-9])")
TRACE_SPLIT_CHARS = ",;=[]"
JSON_BLOCK = re.compile(r"```json[ \t]*\r?\n(.*?)\r?\n```[ \t]*(?:\r?\n|$)", re.IGNORECASE | re.DOTALL)


def reject_json_constant(value):
    raise ValueError("json 含非法常數 %s" % value)


def printable_text(value):
    return str(value).encode("utf-8", "replace").decode("utf-8")


def has_lone_surrogate(value):
    return isinstance(value, str) and any(0xD800 <= ord(char) <= 0xDFFF for char in value)


def sanitize_json_value(value):
    if isinstance(value, str):
        return printable_text(value)
    if isinstance(value, list):
        return [sanitize_json_value(item) for item in value]
    if isinstance(value, dict):
        return {key: sanitize_json_value(item) for key, item in value.items()}
    return value


def git(repo, args):
    return subprocess.run(
        ["git", "-C", repo] + args,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        universal_newlines=True,
        encoding="utf-8",
        errors="surrogateescape",
    )


def head_commit(repo):
    result = git(repo, ["rev-parse", "HEAD"])
    if result.returncode != 0:
        return None
    return result.stdout.strip()


def skill_root():
    here = os.path.realpath(os.path.abspath(__file__))
    return os.path.dirname(os.path.dirname(here))


def prompt_file():
    return os.path.join(skill_root(), "references", "review-prompt.md")


def one_line(value, limit=180):
    text = re.sub(r"\s+", " ", printable_text(value)).strip()
    if len(text) > limit:
        return text[: limit - 1] + "…"
    return text


def normalize_rel_path(path):
    if not isinstance(path, str) or not path or "\x00" in path:
        return None
    if os.path.isabs(path) or re.match(r"^[A-Za-z]:[\\/]", path):
        return None
    normalized = os.path.normpath(path).replace(os.sep, "/")
    if normalized in ("", ".", "..") or normalized.startswith("../"):
        return None
    return normalized


def real_inside_repo(repo, rel_path):
    root = os.path.realpath(repo)
    full = os.path.realpath(os.path.join(root, rel_path))
    try:
        return os.path.commonpath([root, full]) == root, full
    except ValueError:
        return False, full


def deleted_since_base(repo, rel_path):
    base_file = os.path.join(repo, "task", "base")
    try:
        with open(base_file, "r", encoding="utf-8") as handle:
            base = handle.read().strip()
    except OSError:
        return False
    if not base:
        return False
    resolved = git(repo, ["rev-parse", "--verify", base + "^{commit}"])
    if resolved.returncode != 0:
        return False
    base_commit = resolved.stdout.strip()
    result = git(repo, ["-c", "core.quotePath=false", "diff", "--name-status", "--no-renames", base_commit, "HEAD", "--", rel_path])
    if result.returncode != 0:
        return False
    for line in result.stdout.splitlines():
        parts = line.split("\t")
        if len(parts) >= 2 and parts[0] == "D" and parts[1] == rel_path:
            return True
    return False


def trace_candidate_variants(candidate):
    yield candidate
    for index, char in enumerate(candidate):
        if char in TRACE_SPLIT_CHARS and index + 1 < len(candidate):
            yield candidate[index + 1 :]


def trace_anchor_candidates(detail):
    for match in TRACE_ANCHOR.finditer(detail):
        line = int(match.group("line"))
        for candidate in trace_candidate_variants(match.group("path")):
            if candidate.isdigit():
                continue
            rel_path = normalize_rel_path(candidate)
            if rel_path is None:
                continue
            yield rel_path, line


def trace_anchor_valid(detail, repo):
    for rel_path, _line in trace_anchor_candidates(detail):
        inside, full_path = real_inside_repo(repo, rel_path)
        if inside and os.path.isfile(full_path):
            return True
        if deleted_since_base(repo, rel_path):
            return True
    return False


def line_count(path):
    try:
        with open(path, "rb") as handle:
            return len(handle.read().splitlines())
    except OSError:
        return 0


def reproduced_check(raw, repo):
    """退件附的檢查要現在就會失敗，才算機器重現過；回傳指令或 None。"""
    check = raw.get("check") or raw["proof"].get("check")
    if not isinstance(check, str) or not check.strip() or has_lone_surrogate(check):
        return None
    check = check.strip()
    if "\x00" in check:
        return None
    proc = subprocess.Popen(
        ["bash", "-c", check],
        cwd=repo,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        start_new_session=True,
    )
    try:
        err = proc.communicate(timeout=60)[1].decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        proc.communicate()
        return None
    # 檢查自己寫壞（語法錯、找不到指令）不算重現
    if proc.returncode in (0, 126, 127) or re.search(r"^bash: .*(syntax error|unexpected EOF)", err, re.M):
        return None
    return check


def validate_blocker(raw, repo):
    if not isinstance(raw, dict):
        return None, {"path": "<missing>", "line": "<missing>", "harm": "<missing>", "problems": ["blocker 不是物件"]}

    display_path = one_line(raw.get("path", "<missing>"), 120)
    display_line = one_line(raw.get("line", "<missing>"), 40)
    display_harm = one_line(raw.get("harm", "<missing>"), 160) or "<missing>"
    problems = []

    if has_lone_surrogate(raw.get("path")):
        rel_path = None
        problems.append("path 含孤立 surrogate")
    else:
        rel_path = normalize_rel_path(raw.get("path"))
        if rel_path is None:
            problems.append("path 無效或跳出 repo")
    exists = False
    full_path = None
    deleted = False
    if rel_path is not None:
        inside, full_path = real_inside_repo(repo, rel_path)
        exists = inside and os.path.isfile(full_path)
        deleted = (not exists) and deleted_since_base(repo, rel_path)
        if not exists and not deleted:
            problems.append("檔案不存在")

    line = raw.get("line")
    line_ok = isinstance(line, int) and not isinstance(line, bool) and line >= 1
    if not line_ok:
        problems.append("line 無效")
    elif exists and line > line_count(full_path):
        problems.append("line 超出範圍")

    harm = raw.get("harm")
    if not isinstance(harm, str) or not harm.strip():
        problems.append("harm 空白")
    elif has_lone_surrogate(harm):
        problems.append("harm 含孤立 surrogate")

    proof = raw.get("proof")
    kind = None
    detail = None
    if not isinstance(proof, dict):
        problems.append("proof 不是物件")
    else:
        kind = proof.get("kind")
        detail = proof.get("detail")
        if kind not in ("test", "repro", "trace"):
            problems.append("proof.kind 無效")
        if not isinstance(detail, str) or not detail.strip():
            problems.append("proof.detail 空白")
        elif has_lone_surrogate(detail):
            problems.append("proof.detail 含孤立 surrogate")
        elif kind == "trace" and not trace_anchor_valid(detail, repo):
            problems.append("trace 缺 repo 內 file:line")

    if problems:
        return None, {
            "path": display_path,
            "line": display_line,
            "harm": display_harm,
            "problems": problems,
        }
    return {
        "path": rel_path,
        "line": line,
        "harm": harm.strip(),
        "proof": {"kind": kind, "detail": detail.strip()},
    }, None


def extract_reply_json(text):
    matches = list(JSON_BLOCK.finditer(text))
    if not matches:
        raise ValueError("沒有 fenced json")
    match = matches[-1]
    if text[match.end() :].strip():
        raise ValueError("json 後面還有文字")
    try:
        value = json.loads(match.group(1), parse_constant=reject_json_constant)
    except ValueError as exc:
        raise ValueError("json 壞掉: %s" % exc)
    if not isinstance(value, dict):
        raise ValueError("json 不是物件")
    return value


def build_prompt(args):
    commit = head_commit(args.repo)
    if not commit:
        print("ds-review prompt: cannot read HEAD", file=sys.stderr)
        return 2
    try:
        with open(prompt_file(), "r", encoding="utf-8") as handle:
            template = handle.read()
    except OSError as exc:
        print("ds-review prompt: cannot read review-prompt.md: %s" % exc, file=sys.stderr)
        return 2

    spec_files = " ".join(args.spec)
    output = template
    output = output.replace("{{COMMIT}}", commit)
    output = output.replace("{{SCHEMA_COMMIT}}", commit)
    output = output.replace("{{SPEC_FILES}}", spec_files)
    output = output.replace("{{MODE_INSTRUCTIONS}}", FULL_MODE)
    sys.stdout.write(output)
    if not output.endswith("\n"):
        sys.stdout.write("\n")
    return 0


def invalid(message):
    print("INVALID: %s" % one_line(message))
    return 4


def judge(args):
    commit = head_commit(args.repo)
    if not commit:
        return invalid("cannot read HEAD")
    try:
        with open(args.reply, "rb") as handle:
            data = handle.read()
    except OSError as exc:
        return invalid("cannot read reply: %s" % exc)
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as exc:
        return invalid("reply is not valid UTF-8: %s" % exc)
    if not text.strip():
        return invalid("空白回覆")
    try:
        reply = extract_reply_json(text)
    except ValueError as exc:
        return invalid(str(exc))

    if reply.get("commit") != commit:
        return invalid("commit 不等於 HEAD")
    if not isinstance(reply.get("blockers"), list):
        return invalid("blockers 不是陣列")
    if not isinstance(reply.get("checked"), list):
        return invalid("checked 不是陣列")
    if not reply.get("checked"):
        return invalid("checked 是空的")

    reply["checked"] = sanitize_json_value(reply["checked"])
    if isinstance(reply.get("notes"), list):
        reply["notes"] = sanitize_json_value(reply["notes"])

    valid_new = []
    unproven = []
    minor = []
    for raw in reply["blockers"]:
        valid, bad = validate_blocker(raw, args.repo)
        if valid is None:
            unproven.append(bad)
        elif isinstance(raw, dict) and raw.get("reach") == "rare":
            minor.append(valid)
        else:
            valid["check"] = reproduced_check(raw, args.repo) if args.run_checks else None
            valid_new.append(valid)

    next_id = 1
    for item in valid_new:
        item["id"] = "B%d" % next_id
        next_id += 1

    open_now = valid_new
    for bad in unproven:
        print(
            "UNPROVEN %s:%s %s（%s）"
            % (bad["path"], bad["line"], bad["harm"], "；".join(bad["problems"]))
        )
    for item in minor:
        print("MINOR %s:%s %s" % (item["path"], item["line"], one_line(item["harm"])))

    notes = reply.get("notes") if isinstance(reply.get("notes"), list) else []
    if open_now:
        first = one_line(open_now[0].get("harm", "proven blocker"))
        if len(open_now) > 1:
            reason = "%s（另有 %d 條未關閉）" % (first, len(open_now) - 1)
        else:
            reason = first
        verdict = "REJECT"
        code = 5
    else:
        note_reason = ""
        for note in notes:
            if isinstance(note, str) and note.strip():
                note_reason = one_line(note)
                break
        if note_reason:
            reason = note_reason
        elif unproven:
            reason = "no proven blockers"
        else:
            reason = "no blockers"
        verdict = "APPROVE"
        code = 0

    for item in open_now:
        print(
            "BLOCK %s:%s %s（%s）"
            % (
                item["path"],
                item["line"],
                one_line(item["harm"], 600),
                one_line(item["proof"]["detail"], 600),
            )
        )
        if item["check"]:
            # 輸出一項一行；換行改用 bash 的 ANSI-C 引號
            print("CHECK %s" % shlex.quote(item["check"]).replace("\n", "'$'\\n''"))
    print("REASON: %s" % one_line(reason, 200))
    print("VERDICT: %s" % verdict)
    return code


def main(argv=None):
    parser = argparse.ArgumentParser(prog="ds-review.py")
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("prompt", "judge"):
        item = sub.add_parser(name)
        item.add_argument("--repo", required=True)
        if name == "prompt":
            item.add_argument("--spec", action="append", required=True)
        else:
            item.add_argument("--reply", required=True)
            item.add_argument("--run-checks", action="store_true")
    args = parser.parse_args(argv)
    if args.command == "prompt":
        return build_prompt(args)
    return judge(args)


if __name__ == "__main__":
    sys.exit(main())
