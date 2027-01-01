#!/usr/bin/env python3
"""AI-Center Worker: runs on Windows, Kali Linux, and Android Termux.

Pure Python 3.8+ stdlib. Push heartbeats + metrics to hub, claim matching tasks.
Safe by default: shell.run is refused unless --allow-shell is explicitly passed,
and even then only read-only allowlisted commands without shell metacharacters.
"""
import argparse
import io
import json
import os
import re
import shutil
import socket
import ssl
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from aimon_hub import collect_metrics, read_token_file, http_json  # noqa: E402

WORKER_VERSION = "3.0.0"
LOCAL_OLLAMA_CACHE = {"at": 0.0, "ok": False, "models": []}
ALLOWED_SHELL_BINS = {"hostname", "uptime", "df", "free", "uname", "whoami", "ollama"}
FORBIDDEN_SHELL_CHARS = re.compile(r"[;&|<>`$\\]")

SECRET_PATTERNS = [
    ("github_token", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{30,}\b")),
    ("openai_like_key", re.compile(r"\bsk-[A-Za-z0-9]{32,}\b")),
    ("private_key", re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----")),
]


def local_ollama(base_url):
    now = time.time()
    if now - LOCAL_OLLAMA_CACHE["at"] < 60:
        return LOCAL_OLLAMA_CACHE["ok"], LOCAL_OLLAMA_CACHE["models"]
    models = []
    ok = False
    try:
        req = urllib.request.Request(base_url.rstrip("/") + "/api/tags")
        with urllib.request.urlopen(req, timeout=1.5) as r:
            data = json.loads(r.read().decode("utf-8", errors="replace"))
        models = [m.get("name") for m in data.get("models", []) if m.get("name")]
        ok = bool(models)
    except Exception:
        pass
    LOCAL_OLLAMA_CACHE.update({"at": now, "ok": ok, "models": models})
    return ok, models


def audit_text_file(rel_path, text):
    findings = []
    is_auditor_self = rel_path in ("hub/aimon_worker.py", "tools/repo_audit.py")
    ext = os.path.splitext(rel_path)[1].lower()
    lines = text.splitlines()
    if ext in (".ps1", ".sh", ".py", ".bat", ".cmd"):
        for i, ln in enumerate(lines, 1):
            if (not is_auditor_self) and re.search(r"https?://[^\s'\"]*catbox\.moe", ln):
                findings.append({"severity": "high", "file": rel_path, "line": i, "issue": "untrusted external file host URL (catbox)"})
            if "sign-obj" in ln and ".Replace(" not in ln:
                findings.append({"severity": "low", "file": rel_path, "line": i, "issue": "external storage sign-obj dependency (prefer git-hosted file)"})
            if (not is_auditor_self) and (".Replace(" not in ln) and re.search(r"ReuseAddress[^\n]*\$true", ln):
                findings.append({"severity": "high", "file": rel_path, "line": i, "issue": "ReuseAddress=$true enables duplicate port bind on Windows"})
            if (not is_auditor_self) and ("Read-Host" in ln) and (not ln.strip().startswith("#")):
                findings.append({"severity": "medium", "file": rel_path, "line": i, "issue": "Read-Host blocks unattended / irm|iex execution"})
            if ext == ".ps1" and re.search(r"\$args\s*\)", ln) and "param" in ln:
                findings.append({"severity": "medium", "file": rel_path, "line": i, "issue": "parameter named $args breaks PowerShell automatic $args"})
            for name, pat in SECRET_PATTERNS:
                if pat.search(ln):
                    findings.append({"severity": "critical", "file": rel_path, "line": i, "issue": "possible secret leak (" + name + ") - value redacted"})
                    break
    if ext == ".ps1":
        raw_bom = text.startswith("\ufeff")
        non_ascii = sum(1 for ch in text if ord(ch) > 127)
        if non_ascii and not raw_bom:
            findings.append({"severity": "medium", "file": rel_path, "line": 1, "issue": "%d non-ASCII chars without UTF-8 BOM (PS 5.1 mojibake risk)" % non_ascii})
    return findings


def audit_directory(root):
    findings = []
    files_count = 0
    scanned = 0
    for dirpath, dirnames, filenames in os.walk(root):
        if ".git" in dirnames:
            dirnames.remove(".git")
        for fn in filenames:
            p = os.path.join(dirpath, fn)
            rel = os.path.relpath(p, root).replace(os.sep, "/")
            files_count += 1
            try:
                if os.path.getsize(p) > 2 * 1024 * 1024:
                    continue
                with open(p, "rb") as f:
                    raw = f.read()
                if b"\x00" in raw[:512]:
                    continue
                text = raw.decode("utf-8", errors="replace")
                scanned += 1
                findings.extend(audit_text_file(rel, text))
            except OSError:
                continue
    order = {"critical": 0, "high": 1, "medium": 2, "low": 3}
    findings.sort(key=lambda x: (order.get(x["severity"], 9), x["file"], x["line"]))
    counts = {}
    for f in findings:
        counts[f["severity"]] = counts.get(f["severity"], 0) + 1
    return {"ok": True, "files_total": files_count, "text_files_scanned": scanned, "counts": counts, "findings": findings[:300]}


def audit_github_zip(repo, ref="main"):
    if not re.match(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", repo or ""):
        raise ValueError("invalid repo format (expected owner/name)")
    url = "https://codeload.github.com/%s/zip/%s" % (repo, urllib.parse.quote(str(ref), safe=""))
    req = urllib.request.Request(url, headers={"User-Agent": "ai-center-worker/3.0"})
    tmp_dir = os.path.join(os.path.expanduser("~"), ".cache", "aimon-audit")
    os.makedirs(tmp_dir, exist_ok=True)
    import tempfile
    fd, tmp_zip = tempfile.mkstemp(dir=tmp_dir, suffix=".zip")
    os.close(fd)
    try:
        with urllib.request.urlopen(req, timeout=60) as r, open(tmp_zip, "wb") as out:
            shutil.copyfileobj(r, out)
        findings = []
        files_count = 0
        scanned = 0
        with zipfile.ZipFile(tmp_zip) as zf:
            names = zf.namelist()
            prefix = names[0].split("/")[0] + "/" if names else ""
            for name in names:
                if name.endswith("/") or (prefix and not name.startswith(prefix)):
                    continue
                if "/.git/" in name:
                    continue
                rel = name[len(prefix):]
                if not rel:
                    continue
                files_count += 1
                info = zf.getinfo(name)
                if info.file_size > 2 * 1024 * 1024:
                    continue
                raw = zf.read(name)
                if b"\x00" in raw[:512]:
                    continue
                text = raw.decode("utf-8", errors="replace")
                scanned += 1
                findings.extend(audit_text_file(rel, text))
        order = {"critical": 0, "high": 1, "medium": 2, "low": 3}
        findings.sort(key=lambda x: (order.get(x["severity"], 9), x["file"], x["line"]))
        counts = {}
        for f in findings:
            counts[f["severity"]] = counts.get(f["severity"], 0) + 1
        return {"ok": True, "repo": repo, "ref": ref, "files_total": files_count, "text_files_scanned": scanned, "counts": counts, "findings": findings[:300]}
    finally:
        try:
            os.unlink(tmp_zip)
        except OSError:
            pass


def run_shell_safe(payload):
    cmd = str(payload.get("cmd") or "").strip()
    if not cmd:
        return False, {"error": "cmd required"}
    if FORBIDDEN_SHELL_CHARS.search(cmd):
        return False, {"error": "shell metacharacters forbidden"}
    import shlex
    argv = shlex.split(cmd)
    if not argv or os.path.basename(argv[0]).lower() not in ALLOWED_SHELL_BINS:
        return False, {"error": "command not in read-only allowlist", "allowed": sorted(ALLOWED_SHELL_BINS)}
    if argv[0] == "ollama" and (len(argv) < 2 or argv[1] != "list"):
        return False, {"error": "only 'ollama list' is allowed"}
    try:
        r = subprocess.run(argv, shell=False, capture_output=True, text=True, timeout=10)
        return r.returncode == 0, {"returncode": r.returncode, "stdout": r.stdout[:4000], "stderr": r.stderr[:1000]}
    except Exception as e:
        return False, {"error": str(e)[:300]}


def handle_task(task, device_id, hub_url, hub_token, allow_shell, ollama_base):
    ttype = task.get("type")
    payload = task.get("payload") or {}
    if ttype in ("ping", "device.info"):
        m = collect_metrics(device_id, "phone" if device_id.startswith("phone") or device_id == "tablet" else "laptop")
        m["worker_version"] = WORKER_VERSION
        m["capabilities"] = True
        return True, m
    if ttype == "ai.chat":
        prompt = payload.get("prompt")
        messages = payload.get("messages")
        model = payload.get("model") or ""
        if not prompt and not messages:
            return False, {"error": "prompt required"}
        lok, lmodels = local_ollama(ollama_base)
        chosen_model = model
        if not chosen_model and lok and lmodels:
            chosen_model = lmodels[0]
        if lok and chosen_model:
            try:
                msgs = messages if isinstance(messages, list) and messages else [{"role": "user", "content": str(prompt)}]
                res = http_json(
                    ollama_base.rstrip("/") + "/api/chat",
                    payload={"model": chosen_model, "messages": msgs, "stream": False, "options": {"num_predict": int(payload.get("max_tokens", 512))}},
                    timeout=min(300, max(15, int(payload.get("timeout_sec", 120)))),
                )
                txt = (res.get("message") or {}).get("content") or res.get("response") or ""
                if txt:
                    return True, {"response": txt, "model": chosen_model, "executed_on": device_id}
            except Exception:
                pass
        res = http_json(
            hub_url.rstrip("/") + "/api/chat",
            payload={
                "prompt": prompt,
                "messages": messages,
                "model": model or None,
                "system": payload.get("system"),
                "max_tokens": payload.get("max_tokens", 512),
                "timeout_sec": payload.get("timeout_sec", 120),
            },
            token=hub_token,
            timeout=min(300, max(30, int(payload.get("timeout_sec", 120))) + 15),
        )
        res["executed_on"] = res.get("executed_on") or ("hub:" + device_id + "-delegated")
        return bool(res.get("ok")), res
    if ttype == "repo.audit":
        if payload.get("repo"):
            return True, audit_github_zip(str(payload["repo"]), str(payload.get("ref") or "main"))
        rp = payload.get("repo_path")
        if rp and os.path.isdir(str(rp)):
            return True, audit_directory(str(rp))
        return False, {"error": "repo or valid repo_path required"}
    if ttype == "shell.run":
        if not allow_shell:
            return False, {"error": "shell.run disabled by policy (worker started without --allow-shell)"}
        return run_shell_safe(payload)
    return False, {"error": "unsupported task type: %s" % ttype}


def main():
    ap = argparse.ArgumentParser(description="AI-Center Worker")
    ap.add_argument("--hub", default="http://127.0.0.1:8765")
    ap.add_argument("--token", default="")
    ap.add_argument("--token-file", default="")
    ap.add_argument("--device-id", default="laptop-kali")
    ap.add_argument("--worker-id", default="")
    ap.add_argument("--capabilities", default="ping,device.info,ai.chat,repo.audit")
    ap.add_argument("--poll-interval", type=float, default=4.0)
    ap.add_argument("--state-dir", default=os.path.join(os.path.expanduser("~"), ".local", "share", "ai-center-worker"))
    ap.add_argument("--ollama", default="http://127.0.0.1:11434")
    ap.add_argument("--allow-shell", action="store_true")
    ap.add_argument("--once", action="store_true")
    args = ap.parse_args()

    token = args.token.strip() or read_token_file(args.token_file)
    if not token:
        sys.stderr.write("worker: token required via --token-file or --token\n")
        sys.exit(2)
    hub_url = args.hub.rstrip("/")
    caps = [c.strip() for c in args.capabilities.split(",") if c.strip()]
    did = args.device_id.strip() or "node"
    wid = args.worker_id.strip() or (did + "-" + socket.gethostname())
    dtype = "phone" if (did.startswith("phone") or did == "tablet") else "laptop"
    os.makedirs(args.state_dir, exist_ok=True)

    lock_path = os.path.join(args.state_dir, "worker-%s.lock" % re.sub(r"[^A-Za-z0-9_.-]", "_", wid))
    if not args.once:
        try:
            lf = open(lock_path, "w")
            if os.name != "nt":
                import fcntl
                fcntl.flock(lf.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            else:
                import msvcrt
                msvcrt.locking(lf.fileno(), msvcrt.LK_NBLCK, 1)
        except Exception:
            sys.stderr.write("worker: another instance is already running for %s\n" % wid)
            sys.exit(0)

    sys.stdout.write("AI-Center Worker v%s device=%s worker=%s hub=%s caps=%s\n" % (WORKER_VERSION, did, wid, hub_url, ",".join(caps)))
    sys.stdout.flush()

    active = set()
    active_lock = threading.Lock()
    stop_at = time.time() + (25.0 if args.once else 1e12)

    def run_one(task):
        tid = task["id"]
        try:
            ok, res = handle_task(task, did, hub_url, token, args.allow_shell, args.ollama)
        except Exception as e:
            ok, res = False, {"error": str(e)[:400]}
        body = {"worker_id": wid, "task_id": tid, "ok": ok, "result": res if ok else None, "error": None if ok else (res.get("error") or json.dumps(res, ensure_ascii=False)[:400])}
        for attempt in range(3):
            try:
                http_json(hub_url + "/api/tasks/result", body, token=token, timeout=20)
                break
            except Exception:
                time.sleep(2)
        with active_lock:
            active.discard(tid)

    while time.time() < stop_at:
        try:
            metrics = collect_metrics(did, dtype)
            http_json(
                hub_url + "/api/workers/heartbeat",
                {"worker_id": wid, "device_id": did, "capabilities": caps, "metrics": metrics, "pid": os.getpid(), "version": WORKER_VERSION},
                token=token,
                timeout=8,
            )
            while True:
                with active_lock:
                    if len(active) >= 2:
                        break
                c = http_json(hub_url + "/api/tasks/claim", {"worker_id": wid, "device_id": did, "capabilities": caps}, token=token, timeout=8)
                t = c.get("task")
                if not t:
                    break
                with active_lock:
                    active.add(t["id"])
                if args.once:
                    run_one(t)
                else:
                    threading.Thread(target=run_one, args=(t,), daemon=True).start()
        except Exception as e:
            sys.stderr.write("worker loop warning: %s\n" % str(e)[:200])
            sys.stderr.flush()
        if args.once:
            break
        time.sleep(max(1.5, args.poll_interval))


if __name__ == "__main__":
    main()
