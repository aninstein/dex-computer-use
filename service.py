"""One connection per command to the user's resident Dex.app. Never replay a sent action."""
import contextlib
import fcntl
import json
import os
import socket
import subprocess
import time

import teaching


def directory():
    root = teaching.home() / "service"
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = root.lstat()
    if root.is_symlink() or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("Dex 服务目录必须为当前用户私有目录")
    return root


def connect(root):
    # macOS limits sockaddr_un paths to 103 bytes. The CLI is single-threaded.
    sock = socket.socket(socket.AF_UNIX)
    previous = os.getcwd()
    try:
        os.chdir(root)
        sock.connect("dex.sock")
        return sock
    except (FileNotFoundError, ConnectionRefusedError):
        sock.close()
        return None
    finally:
        os.chdir(previous)


def ensure(build):
    root = directory()
    sock = connect(root)
    if sock is not None or build is None:
        return sock
    with (root / "start.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if (sock := connect(root)) is not None:
            return sock
        executable = build()
        # The server never inherits a host's pipes or its current workspace.
        env = {k: v for k, v in os.environ.items()
               if k in ("HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG", "DEX_OPENAI_API_KEY")
               or k.startswith("LC_")}
        env["DEX_CONFIG_DIR"] = str(root.parent)
        proc = subprocess.Popen([executable, "serve"], cwd=root, env=env, start_new_session=True,
                                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(300):
            if (sock := connect(root)) is not None:
                return sock
            if proc.poll() is not None:
                break
            time.sleep(.05)
        raise ValueError("Dex 服务启动失败，请检查应用签名、配置与当前登录会话")


@contextlib.contextmanager
def connection(build, *args):
    sock = ensure(build)
    if sock is None:
        yield {"running": False}
        return
    with sock:
        payload = json.dumps({"version": 1, "args": args}, ensure_ascii=False).encode() + b"\n"
        if len(payload) > 65536:
            raise ValueError("Dex 请求超过 64 KiB")
        sock.sendall(payload)
        with sock.makefile("rb") as stream:
            line = stream.readline()
        if not line:
            raise ValueError("Dex 服务断开，操作结果未确认，请勿自动重放")
        response = json.loads(line)
        if "error" in response:
            raise ValueError(response["error"])
        yield response["result"]


def call(build, *args):
    with connection(build, *args) as result:
        return result
