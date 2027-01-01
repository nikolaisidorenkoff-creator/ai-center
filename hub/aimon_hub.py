#!/usr/bin/env python3
"""AI-Center Hub: real task queue, worker registry, Ollama model router.

Pure Python 3.8+ stdlib. No pip dependencies. Runs on Windows, Kali/Linux, Termux.
Compatible with AI-Monitor dashboard (/health, /metrics, Bearer token auth).
"""
import argparse
import hmac
import json
import os
import shutil
import socket
import ssl
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HUB_VERSION = "3.0.0"
REMOTE_SLOTS = ("laptop-kali", "tablet", "phone-extra")
START_TIME = time.time()
PREV_CPU = {"total": 0, "idle": 0, "at": 0.0}
MODEL_CACHE = {"at": 0.0, "models": []}

ssl_ctx = ssl.create_default_context()


def read_token_file(path):
    try:
        with open(path, "r", encoding="utf-8-sig") as f:
            return f.read().strip()
    except OSError:
        return ""


def atomic_write_json(path, obj):
    d = os.path.dirname(os.path.abspath(path))
    os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".tmp-", suffix=".json")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(obj, f, ensure_ascii=False, separators=(",", ":"))
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def http_json(url, payload=None, token=None, timeout=10):
    headers = {"Accept": "application/json"}
    data = None
    if payload is not None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        headers["Content-Type"] = "application/json; charset=utf-8"
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(url, data=data, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout, context=ssl_ctx) as resp:
        raw = resp.read()
        return json.loads(raw.decode("utf-8", errors="replace")) if raw else {}


def system_cpu_percent():
    now = time.time()
    if sys.platform.startswith("win"):
        try:
            import ctypes
            from ctypes import wintypes

            class FILETIME(ctypes.Structure):
                _fields_ = [("dwLowDateTime", wintypes.DWORD), ("dwHighDateTime", wintypes.DWORD)]

            idle, kern, user = FILETIME(), FILETIME(), FILETIME()
            if ctypes.windll.kernel32.GetSystemTimes(ctypes.byref(idle), ctypes.byref(kern), ctypes.byref(user)):
                def u64(ft):
                    return (int(ft.dwHighDateTime) << 32) | int(ft.dwLowDateTime)
                tot = u64(kern) + u64(user)
                idl = u64(idle)
                ptot, pidl = PREV_CPU["total"], PREV_CPU["idle"]
                PREV_CPU.update({"total": tot, "idle": idl, "at": now})
                if ptot and tot > ptot:
                    return round(max(0.0, min(100.0, (1.0 - (idl - pidl) / float(tot - ptot)) * 100.0)), 1)
                return 0.0
        except Exception:
            pass
    try:
        vals = None
        with open("/proc/stat", "r", encoding="ascii") as f:
            line = f.readline().split()
        if line and line[0] == "cpu":
            vals = [int(x) for x in line[1:]]
        if vals:
            idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
            tot = sum(vals)
            ptot, pidl = PREV_CPU["total"], PREV_CPU["idle"]
            PREV_CPU.update({"total": tot, "idle": idle, "at": now})
            if ptot and tot > ptot:
                return round(max(0.0, min(100.0, (1.0 - (idle - pidl) / float(tot - ptot)) * 100.0)), 1)
            time.sleep(0.1)
            with open("/proc/stat", "r", encoding="ascii") as f:
                vals2 = [int(x) for x in f.readline().split()[1:]]
            idle2 = vals2[3] + (vals2[4] if len(vals2) > 4 else 0)
            tot2 = sum(vals2)
            PREV_CPU.update({"total": tot2, "idle": idle2, "at": time.time()})
            return round(max(0.0, min(100.0, (1.0 - (idle2 - idle) / float(max(1, tot2 - tot))) * 100.0)), 1)
    except Exception:
        pass
    try:
        load = os.getloadavg()[0]
        return round(min(100.0, load / max(1, os.cpu_count() or 1) * 100.0), 1)
    except Exception:
        return 0.0


def memory_info():
    if sys.platform.startswith("win"):
        try:
            import ctypes

            class MEMSTAT(ctypes.Structure):
                _fields_ = [
                    ("dwLength", ctypes.c_ulong), ("dwMemoryLoad", ctypes.c_ulong),
                    ("ullTotalPhys", ctypes.c_ulonglong), ("ullAvailPhys", ctypes.c_ulonglong),
                    ("ullTotalPageFile", ctypes.c_ulonglong), ("ullAvailPageFile", ctypes.c_ulonglong),
                    ("ullTotalVirtual", ctypes.c_ulonglong), ("ullAvailVirtual", ctypes.c_ulonglong),
                    ("sullAvailExtendedVirtual", ctypes.c_ulonglong),
                ]
            m = MEMSTAT()
            m.dwLength = ctypes.sizeof(MEMSTAT)
            if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(m)):
                tot_gb = round(m.ullTotalPhys / (1024 ** 3), 2)
                used_gb = round((m.ullTotalPhys - m.ullAvailPhys) / (1024 ** 3), 2)
                return float(m.dwMemoryLoad), used_gb, tot_gb
        except Exception:
            pass
    total_b = avail_b = 0
    try:
        with open("/proc/meminfo", "r", encoding="ascii") as f:
            txt = f.read()
        for ln in txt.splitlines():
            if ln.startswith("MemTotal:"):
                total_b = int(ln.split()[1]) * 1024
            elif ln.startswith("MemAvailable:"):
                avail_b = int(ln.split()[1]) * 1024
    except OSError:
        pass
    if total_b > 0:
        used_b = max(0, total_b - avail_b)
        return round(used_b / total_b * 100.0, 1), round(used_b / (1024 ** 3), 2), round(total_b / (1024 ** 3), 2)
    return 0.0, 0.0, 0.0


def lan_ip(hint_host=""):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        target = hint_host if hint_host and not hint_host.startswith("127.") else "8.8.8.8"
        s.connect((target, 80))
        return s.getsockname()[0]
    except OSError:
        try:
            return socket.gethostbyname(socket.gethostname())
        except OSError:
            return "127.0.0.1"
    finally:
        s.close()


def battery_info():
    for p in (
        "/sys/class/power_supply/BAT0/capacity",
        "/sys/class/power_supply/BAT1/capacity",
        "/sys/class/power_supply/battery/capacity",
    ):
        try:
            with open(p, "r", encoding="ascii") as f:
                pct = int(f.read().strip())
            charging = False
            st_path = os.path.join(os.path.dirname(p), "status")
            if os.path.exists(st_path):
                with open(st_path, "r", encoding="utf-8") as f:
                    charging = "Charging" in f.read()
            return {"percent": pct, "charging": charging}
        except Exception:
            continue
    return None


def collect_metrics(device_id="ai-center", device_type="ai", hub_stats=None):
    cpu_pct = system_cpu_percent()
    mem_pct, used_gb, tot_gb = memory_info()
    try:
        du = shutil.disk_usage(os.path.abspath(os.sep))
        disk_pct = round(du.used / du.total * 100.0, 1)
        disk_free = round(du.free / (1024 ** 3), 2)
    except OSError:
        disk_pct, disk_free = 0.0, 0.0
    st = "warning" if (cpu_pct >= 95.0 or mem_pct >= 95.0) else "healthy"
    import datetime
    obj = {
        "id": device_id,
        "name": "AI-Center Hub" if device_id == "ai-center" else device_id,
        "type": device_type,
        "hostname": socket.gethostname(),
        "os": "Windows" if sys.platform.startswith("win") else ("Android" if os.environ.get("ANDROID_ROOT") else "Linux"),
        "os_version": sys.platform,
        "status": st,
        "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "cpu": {"percent": cpu_pct, "cores": os.cpu_count() or 1},
        "memory": {"percent": mem_pct, "used_gb": used_gb, "total_gb": tot_gb},
        "disk": {"percent": disk_pct, "free_gb": disk_free},
        "battery": battery_info(),
        "gpu": None,
        "network": {"ip": lan_ip()},
        "uptime_seconds": int(time.time() - START_TIME),
        "hub_version": HUB_VERSION,
    }
    if hub_stats is not None:
        obj["ai_hub"] = hub_stats
    return obj


class HubState:
    def __init__(self, state_dir, token, ollama_base, model_chain, port, conn_file=None):
        self.state_dir = os.path.abspath(state_dir)
        os.makedirs(self.state_dir, exist_ok=True)
        self.token = token
        self.ollama_base = ollama_base.rstrip("/")
        self.model_chain = [m.strip() for m in model_chain.split(",") if m.strip()]
        self.port = port
        self.conn_file = os.path.abspath(conn_file) if conn_file else ""
        self.state_path = os.path.join(self.state_dir, "hub-state.json")
        self.lock = threading.RLock()
        self.tasks = {}
        self.workers = {}
        self.device_latest = {}
        self.last_conn_write = 0.0
        self.last_save = 0.0
        self.load()

    def load(self):
        try:
            with open(self.state_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            for tid, t in (data.get("tasks") or {}).items():
                if t.get("status") == "running":
                    t["status"] = "queued"
                    t["claimed_by"] = None
                self.tasks[tid] = t
        except Exception:
            pass

    def save_locked(self, force=False):
        now = time.time()
        if not force and now - self.last_save < 3.0:
            return
        self.last_save = now
        keys = list(self.tasks.keys())
        if len(keys) > 500:
            for k in keys[:-500]:
                self.tasks.pop(k, None)
        try:
            atomic_write_json(self.state_path, {"tasks": self.tasks})
        except Exception as e:
            sys.stderr.write("state save error: %s\n" % e)

    def stats_locked(self):
        now = time.time()
        online = [w for w in self.workers.values() if now - w.get("last_seen", 0) < 20]
        q = sum(1 for t in self.tasks.values() if t.get("status") == "queued")
        r = sum(1 for t in self.tasks.values() if t.get("status") == "running")
        d = sum(1 for t in self.tasks.values() if t.get("status") == "done")
        e = sum(1 for t in self.tasks.values() if t.get("status") == "error")
        return {"workers_online": len(online), "tasks_queued": q, "tasks_running": r, "tasks_done": d, "tasks_error": e}

    def sync_conn_file(self):
        if not self.conn_file or time.time() - self.last_conn_write < 8.0:
            return
        now = time.time()
        updates = {}
        for did, info in self.device_latest.items():
            if did in REMOTE_SLOTS and now - info.get("last_seen", 0) < 60:
                updates[did] = "http://127.0.0.1:%d/node/%s" % (self.port, did)
        if not updates:
            return
        self.last_conn_write = now
        try:
            cfg = {}
            if os.path.exists(self.conn_file):
                with open(self.conn_file, "r", encoding="utf-8-sig") as f:
                    cfg = json.load(f) or {}
            cfg.setdefault("version", 1)
            urls = cfg.setdefault("urls", {})
            toks = cfg.setdefault("tokens", {})
            changed = False
            for did, u in updates.items():
                if urls.get(did) != u:
                    urls[did] = u
                    changed = True
                if toks.get(did) != self.token:
                    toks[did] = self.token
                    changed = True
            if changed:
                atomic_write_json(self.conn_file, cfg)
        except Exception as e:
            sys.stderr.write("conn file update error: %s\n" % e)

    def heartbeat(self, body):
        wid = str(body.get("worker_id") or "").strip()
        did = str(body.get("device_id") or wid).strip()
        if not wid or not did:
            raise ValueError("worker_id and device_id required")
        now = time.time()
        caps = body.get("capabilities") or []
        if isinstance(caps, str):
            caps = [c.strip() for c in caps.split(",") if c.strip()]
        with self.lock:
            self.workers[wid] = {
                "worker_id": wid,
                "device_id": did,
                "capabilities": caps,
                "pid": body.get("pid"),
                "last_seen": now,
                "version": body.get("version", ""),
            }
            m = body.get("metrics")
            if isinstance(m, dict):
                m["id"] = did
                self.device_latest[did] = {"metrics": m, "last_seen": now}
            self.save_locked(False)
            self.sync_conn_file()
        return {"ok": True, "ts": now, "server": "ai-center"}

    def create_task(self, body):
        ttype = str(body.get("type") or ("ai.chat" if (body.get("prompt") or body.get("messages")) else "")).strip()
        if not ttype:
            raise ValueError("task type required")
        payload = body.get("payload") if isinstance(body.get("payload"), dict) else {}
        for k in ("prompt", "messages", "model", "system", "repo", "repo_path", "cmd", "ref"):
            if k in body and k not in payload:
                payload[k] = body[k]
        now = time.time()
        import uuid
        tid = uuid.uuid4().hex[:16]
        target = str(body.get("target") or "*").strip() or "*"
        task = {
            "id": tid,
            "type": ttype,
            "target": target,
            "payload": payload,
            "priority": int(body.get("priority", 5)),
            "status": "queued",
            "created_at": now,
            "started_at": None,
            "finished_at": None,
            "claimed_by": None,
            "attempts": 0,
            "max_attempts": int(body.get("max_attempts", 2)),
            "timeout_sec": min(600, max(30, int(body.get("timeout_sec", 300)))),
            "result": None,
            "error": None,
        }
        with self.lock:
            self.tasks[tid] = task
            self.save_locked(True)
        return task

    def claim(self, body):
        wid = str(body.get("worker_id") or "").strip()
        did = str(body.get("device_id") or wid).strip()
        caps = body.get("capabilities") or []
        if isinstance(caps, str):
            caps = [c.strip() for c in caps.split(",") if c.strip()]
        now = time.time()
        with self.lock:
            for t in list(self.tasks.values()):
                if t.get("status") == "running" and now - float(t.get("started_at") or now) > float(t.get("timeout_sec", 300)):
                    t["attempts"] = int(t.get("attempts", 0)) + 1
                    if t["attempts"] < int(t.get("max_attempts", 2)):
                        t["status"] = "queued"
                        t["claimed_by"] = None
                    else:
                        t["status"] = "error"
                        t["error"] = "task timeout"
                        t["finished_at"] = now
            queued = [t for t in self.tasks.values() if t.get("status") == "queued"]
            queued.sort(key=lambda t: (-int(t.get("priority", 5)), float(t.get("created_at", 0))))
            chosen = None
            for t in queued:
                target = t.get("target", "*")
                if target in ("", "*"):
                    if t["type"] not in caps and "*" not in caps:
                        continue
                elif target not in (wid, did):
                    continue
                chosen = t
                break
            if not chosen:
                return None
            chosen["status"] = "running"
            chosen["started_at"] = now
            chosen["claimed_by"] = wid
            self.save_locked(True)
            return dict(chosen)

    def finish(self, body):
        tid = str(body.get("task_id") or "").strip()
        wid = str(body.get("worker_id") or "").strip()
        with self.lock:
            t = self.tasks.get(tid)
            if not t:
                raise ValueError("task not found")
            if t.get("claimed_by") and wid and t.get("claimed_by") != wid:
                raise ValueError("task claimed by another worker")
            ok = bool(body.get("ok", False))
            t["status"] = "done" if ok else "error"
            t["result"] = body.get("result")
            t["error"] = body.get("error") if not ok else None
            t["finished_at"] = time.time()
            self.save_locked(True)
            return t

    def node_metrics(self, node_id):
        with self.lock:
            info = self.device_latest.get(node_id)
            if not info:
                return None, None
            age = time.time() - info.get("last_seen", 0)
            if age > 90:
                return None, age
            return info["metrics"], age

    def status(self):
        with self.lock:
            now = time.time()
            ws = []
            for w in self.workers.values():
                d = dict(w)
                d["online"] = (now - w.get("last_seen", 0)) < 20
                d["last_seen_age"] = round(now - w.get("last_seen", 0), 1)
                ws.append(d)
            ws.sort(key=lambda x: x["worker_id"])
            tasks = sorted(self.tasks.values(), key=lambda t: float(t.get("created_at", 0)), reverse=True)[:50]
            st = self.stats_locked()
        models = self.discover_models()
        return {
            "ok": True,
            "version": HUB_VERSION,
            "uptime_sec": int(now - START_TIME),
            "stats": st,
            "workers": ws,
            "recent_tasks": tasks,
            "models": models,
            "model_chain": self.model_chain,
        }

    def discover_models(self, force=False):
        now = time.time()
        if not force and now - MODEL_CACHE["at"] < 30 and MODEL_CACHE["models"]:
            return MODEL_CACHE["models"]
        try:
            data = http_json(self.ollama_base + "/api/tags", timeout=3)
            models = [m.get("name") or m.get("model") for m in data.get("models", []) if (m.get("name") or m.get("model"))]
            models = [m for m in models if m]
            MODEL_CACHE["models"] = models
            MODEL_CACHE["at"] = now
            return models
        except Exception:
            return MODEL_CACHE["models"] or list(self.model_chain)

    def chat(self, body):
        prompt = body.get("prompt")
        messages = body.get("messages")
        if not isinstance(messages, list) or not messages:
            if not prompt or not str(prompt).strip():
                raise ValueError("prompt or messages required")
            messages = []
            if body.get("system"):
                messages.append({"role": "system", "content": str(body["system"])})
            messages.append({"role": "user", "content": str(prompt)})
        discovered = self.discover_models()
        chain = []
        req_model = str(body.get("model") or "").strip()
        if req_model:
            chain.append(req_model)
        for m in self.model_chain + discovered:
            if m and m not in chain and "embed" not in m.lower():
                chain.append(m)
        timeout = min(600, max(10, int(body.get("timeout_sec", 120))))
        max_tokens = min(4096, max(16, int(body.get("max_tokens", 512))))
        attempts = []
        t0 = time.time()
        for model in chain[:4]:
            try:
                tm = time.time()
                resp = http_json(
                    self.ollama_base + "/api/chat",
                    payload={
                        "model": model,
                        "messages": messages,
                        "stream": False,
                        "options": {"num_predict": max_tokens, "temperature": float(body.get("temperature", 0.3))},
                    },
                    timeout=timeout,
                )
                msg = (resp.get("message") or {}).get("content") or resp.get("response") or ""
                if msg:
                    return {
                        "ok": True,
                        "response": msg,
                        "model": model,
                        "latency_ms": int((time.time() - tm) * 1000),
                        "total_ms": int((time.time() - t0) * 1000),
                        "attempts": attempts,
                    }
                attempts.append({"model": model, "error": "empty response"})
            except Exception as e:
                attempts.append({"model": model, "error": str(e)[:200]})
        return {"ok": False, "error": "all candidate models failed", "attempts": attempts, "total_ms": int((time.time() - t0) * 1000)}


class ExclusiveHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64
    allow_reuse_address = (os.name != "nt")

    def server_bind(self):
        if os.name == "nt":
            try:
                self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            except Exception:
                pass
        super().server_bind()


def make_handler(state):
    class Handler(BaseHTTPRequestHandler):
        server_version = "AICenterHub/" + HUB_VERSION
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            pass

        def send_body(self, code, body, ctype="application/json; charset=utf-8"):
            data = body if isinstance(body, bytes) else (json.dumps(body, ensure_ascii=False).encode("utf-8") if not isinstance(body, str) else body.encode("utf-8"))
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
            self.send_header("Access-Control-Allow-Private-Network", "true")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(data)

        def auth_ok(self):
            if not state.token:
                return True
            h = self.headers.get("Authorization", "")
            return hmac.compare_digest(h.encode("utf-8"), ("Bearer " + state.token).encode("utf-8"))

        def read_json(self):
            length = int(self.headers.get("Content-Length") or 0)
            if length <= 0:
                return {}
            if length > 1024 * 1024:
                raise ValueError("body too large (max 1 MiB)")
            raw = self.rfile.read(length)
            return json.loads(raw.decode("utf-8"))

        def do_OPTIONS(self):
            self.send_body(204, b"")

        def do_HEAD(self):
            self.do_GET()

        def do_GET(self):
            path = self.path.split("?")[0].rstrip("/").lower()
            if path in ("", "/health"):
                st = None
                with state.lock:
                    st = state.stats_locked()
                self.send_body(200, {"status": "ok", "id": "ai-center", "role": "ai-hub", "version": HUB_VERSION, "hub": st})
                return
            if not self.auth_ok():
                self.send_body(401, {"error": "unauthorized"})
                return
            try:
                if path == "/metrics":
                    with state.lock:
                        st = state.stats_locked()
                    self.send_body(200, collect_metrics("ai-center", "ai", st))
                elif path == "/api/status":
                    self.send_body(200, state.status())
                elif path == "/api/models":
                    self.send_body(200, {"ok": True, "models": state.discover_models(True), "chain": state.model_chain})
                elif path == "/api/tasks":
                    with state.lock:
                        tasks = sorted(state.tasks.values(), key=lambda t: float(t.get("created_at", 0)), reverse=True)[:100]
                    self.send_body(200, {"ok": True, "tasks": tasks})
                elif path.startswith("/api/tasks/"):
                    tid = path.rsplit("/", 1)[-1]
                    with state.lock:
                        t = state.tasks.get(tid)
                    self.send_body(200, {"ok": True, "task": t}) if t else self.send_body(404, {"ok": False, "error": "task not found"})
                elif path.startswith("/node/") and path.endswith("/metrics"):
                    node_id = path.split("/")[2]
                    m, age = state.node_metrics(node_id)
                    if m is not None:
                        self.send_body(200, m)
                    else:
                        self.send_body(503, {"error": "node offline", "node": node_id, "last_seen_age": age})
                else:
                    self.send_body(404, {"error": "not found"})
            except Exception as e:
                self.send_body(500, {"error": str(e)[:300]})

        def do_POST(self):
            path = self.path.split("?")[0].rstrip("/").lower()
            if not self.auth_ok():
                self.send_body(401, {"error": "unauthorized"})
                return
            try:
                body = self.read_json()
                if path == "/api/workers/heartbeat":
                    self.send_body(200, state.heartbeat(body))
                elif path == "/api/tasks":
                    self.send_body(201, {"ok": True, "task": state.create_task(body)})
                elif path == "/api/tasks/claim":
                    t = state.claim(body)
                    self.send_body(200, {"ok": True, "task": t})
                elif path == "/api/tasks/result":
                    self.send_body(200, {"ok": True, "task": state.finish(body)})
                elif path == "/api/chat":
                    res = state.chat(body)
                    self.send_body(200 if res.get("ok") else 502, res)
                else:
                    self.send_body(404, {"error": "not found"})
            except ValueError as e:
                self.send_body(400, {"ok": False, "error": str(e)})
            except Exception as e:
                self.send_body(500, {"ok": False, "error": str(e)[:300]})

    return Handler


def main():
    ap = argparse.ArgumentParser(description="AI-Center Hub")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--token", default="")
    ap.add_argument("--token-file", default="")
    ap.add_argument("--state-dir", default=os.path.join(os.path.expanduser("~"), ".local", "share", "ai-center-hub"))
    ap.add_argument("--ollama", default="http://127.0.0.1:11434")
    ap.add_argument("--models", default="qwen3:4b,gemma3:4b")
    ap.add_argument("--conn-file", default="")
    args = ap.parse_args()

    token = args.token.strip()
    if args.token_file:
        token = read_token_file(args.token_file) or token
    if not token:
        import secrets
        token = secrets.token_hex(20)
        tf = args.token_file or os.path.join(args.state_dir, "hub-token.txt")
        os.makedirs(os.path.dirname(os.path.abspath(tf)), exist_ok=True)
        with open(tf, "w", encoding="ascii") as f:
            f.write(token)
        try:
            os.chmod(tf, 0o600)
        except OSError:
            pass

    state = HubState(args.state_dir, token, args.ollama, args.models, args.port, args.conn_file)
    httpd = ExclusiveHTTPServer((args.host, args.port), make_handler(state))
    sys.stdout.write("AI-Center Hub v%s listening on http://%s:%d (ollama=%s)\n" % (HUB_VERSION, args.host, args.port, args.ollama))
    sys.stdout.flush()
    try:
        httpd.serve_forever(poll_interval=0.5)
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()


if __name__ == "__main__":
    main()
