#!/usr/bin/env python3
"""o-tend.py <o-run pid> <o-run.log> <repo>：盯住一張工單，結束、消失或卡住都會出聲。

由 o-run 啟動後脫離，所以 session 關掉或 o-run 被 kill -9 時它還在。
- 每種結局都留話給派工的 session（deferred-notes.sh 會在下一則訊息交給模型），帶真正的 rc。
- 失敗、消失、卡住另外用 hpush 推播，並叫醒閒置的 session：delegate-guard 的 asyncRewake hook 跑 `o-tend.py wake`，
  等到這種留話就 exit 2（官方機制，https://code.claude.com/docs/en/hooks）。
- 重開機會連它一起停；下一次派工時，新的 o-tend 會補報上次沒收尾的工單。
"""
import json
import os
import re
import subprocess
import sys
import time

HOME = os.path.expanduser("~")
ACTIVE = os.path.join(HOME, ".local/share/o/active")
POLL = float(os.environ.get("O_TEND_POLL", "10"))
# 單一階段最長 1200 秒，超過 1800 秒沒寫 log 就不正常
SILENT = float(os.environ.get("O_TEND_SILENT", "1800"))


def alive(pid):
    r = subprocess.run(["ps", "-ww", "-o", "command=", "-p", str(pid)], capture_output=True, text=True)
    return "o-run" in r.stdout


def tell(job, text, push):
    line = "[o-run 監控] %s：%s\nlog：%s" % (job["ticket"], text, job["log"])
    if job["sid"]:
        d = os.path.join(HOME, ".cache/claude-deferred", job["sid"])
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "o-%s%s-%d.txt" % ("fail-" if push else "", job["ticket"], time.time_ns())), "w", encoding="utf-8") as f:
            f.write(line)
    hpush = os.path.join(HOME, ".local/bin/hpush")
    if push and os.path.exists(hpush):
        try:
            subprocess.run([hpush, line], timeout=90, capture_output=True)
        except (OSError, subprocess.TimeoutExpired):
            pass  # 推播失敗不能讓監控停掉


def close(path):
    """工單的 o-run 已不在：報結局。先改名搶佔，多個 o-tend 同時看到也只報一次。"""
    mine = "%s.%d" % (path, os.getpid())
    try:
        os.rename(path, mine)
    except FileNotFoundError:
        return
    with open(mine, encoding="utf-8") as f:
        job = json.load(f)
    try:
        with open(job["log"], "rb") as f:
            f.seek(job["offset"])
            ends = re.findall(r"^o-run：結束 rc=(\d+) ?(.*)$", f.read().decode("utf-8", "replace"), re.M)
    except OSError:
        ends = []
    if ends:
        rc, why = ends[-1]
        tell(job, "rc=%s %s" % (rc, why), rc != "0")
    else:
        tell(job, "o-run 沒有收尾就消失了，沒有結束碼；用同一條指令重跑會接著做", True)
    os.remove(mine)


def sweep():
    for name in os.listdir(ACTIVE):
        path = os.path.join(ACTIVE, name)
        if name.endswith(".json"):
            try:
                with open(path, encoding="utf-8") as f:
                    pid = json.load(f)["pid"]
            except (OSError, ValueError, KeyError):
                continue
            if not alive(pid):
                close(path)


def wake():
    """hook 端：這個 session 還有工單在跑就等；出現失敗留話就印到 stderr 並回 2。"""
    sid = re.sub(r"[^A-Za-z0-9_-]", "", str(json.load(sys.stdin).get("session_id") or ""))
    notes = os.path.join(HOME, ".cache/claude-deferred", sid)
    grace = time.time() + float(os.environ.get("O_TEND_GRACE", "60"))  # 等 o-run 登記
    while sid:
        busy = False  # 先看工單再看留話：close() 留完話才刪登記，這個順序不會漏
        for name in os.listdir(ACTIVE) if os.path.isdir(ACTIVE) else []:
            try:
                with open(os.path.join(ACTIVE, name), encoding="utf-8") as f:
                    busy = busy or json.load(f)["sid"] == sid
            except (OSError, ValueError, KeyError):
                continue
        for name in sorted(os.listdir(notes)) if os.path.isdir(notes) else []:
            if not re.fullmatch(r"o-fail-.*\.txt", name):
                continue
            mine = os.path.join(notes, "%s.%d" % (name, os.getpid()))
            try:
                os.rename(os.path.join(notes, name), mine)  # 下一則訊息的 hook 也會收，先搶到的才報
            except OSError:
                continue
            with open(mine, encoding="utf-8") as f:
                text = f.read()
            todo = "照上面的規則問使用者並重跑，不要自己選 Luna。" if "問使用者" in text else "現在就讀這份 log 找原因並處理，不用先問使用者。"
            print(text + "\n" + todo, file=sys.stderr)
            os.remove(mine)
            return 2
        if not busy and time.time() > grace:
            return 0
        time.sleep(POLL)
    return 0


def main():
    pid, log, repo = int(sys.argv[1]), sys.argv[2], sys.argv[3]
    ticket = os.path.basename(os.path.dirname(log))
    os.makedirs(ACTIVE, exist_ok=True)
    path = os.path.join(ACTIVE, "%s-%d.json" % (ticket, pid))
    sid = re.sub(r"[^A-Za-z0-9_-]", "", os.environ.get("CLAUDE_CODE_SESSION_ID", ""))
    job = {"pid": pid, "ticket": ticket, "log": log, "repo": repo, "offset": os.path.getsize(log), "sid": sid}
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(job, f, ensure_ascii=False)
    os.rename(path + ".tmp", path)
    if os.fork():  # 登記好才放 o-run 往下走
        return
    os.setsid()
    null = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(null, fd)
    sweep()
    warned = False
    while alive(pid):
        try:
            quiet = time.time() - os.path.getmtime(log)
        except OSError:
            quiet = 0
        if quiet < SILENT:
            warned = False
        elif not warned:
            warned = True
            tell(job, "還在跑，但 %d 分鐘沒有任何輸出，可能卡住" % (quiet // 60), True)
        time.sleep(POLL)
    close(path)


sys.exit(wake() if sys.argv[1:] == ["wake"] else main())
