"""Exercise an unresolved transitive import with the LSP pipe kept open."""

import json
import os
from pathlib import Path
import subprocess
import tempfile


def send(method, params, request_id=None):
    message = {"jsonrpc": "2.0", "method": method, "params": params}
    if request_id is not None:
        message["id"] = request_id
    data = json.dumps(message).encode()
    server.stdin.write(f"Content-Length: {len(data)}\r\n\r\n".encode() + data)
    server.stdin.flush()


def receive():
    headers = {}
    while True:
        line = server.stdout.readline()
        if not line:
            raise RuntimeError("clangd closed the LSP stream")
        if line == b"\r\n":
            break
        name, value = line.decode().split(":", 1)
        headers[name.lower()] = value.strip()
    return json.loads(server.stdout.read(int(headers["content-length"])))


def check_file(name, expected):
    path = root / name
    doc = {"uri": path.as_uri()}
    send("textDocument/didOpen", {
        "textDocument": dict(doc, languageId="cpp", version=1, text=path.read_text())
    })
    while True:
        message = receive()
        if message.get("method") != "textDocument/publishDiagnostics":
            continue
        params = message["params"]
        if params["uri"] != doc["uri"]:
            continue
        codes = {d.get("code") for d in params["diagnostics"]}
        if expected in codes:
            print(name, expected, flush=True)
            return
        if codes:
            raise AssertionError((name, params["diagnostics"]))


if __name__ == "__main__":
    import threading

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve() / "project"
        root.mkdir()
        # Like Nix-provided std.cppm, this source has no parent database.
        external = str(root.parent / "external.cppm")
        sources = {
            external: "export module external;\nexport int value() { return 1; }\n",
            "consumer.cpp": "import external;\nint answer() { return value(); }\n",
            "leaf.cppm": 'module;\n#pragma clang diagnostic ignored "-Wshadow"\nexport module leaf;\n',
            "middle.cppm": "export module middle;\nexport import leaf;\n",
            "main.cpp": "import middle;\nint main() {}\n",
            "probe.cpp": "struct Probe { int value; };\n",
        }
        commands = []
        for name, source in sources.items():
            (root / name).write_text(source)
            commands.append({
                "directory": str(root), "file": name,
                "arguments": ["clang++", "-std=c++23", "-fsafe-cxx", "-c", name],
            })
        (root / "compile_commands.json").write_text(json.dumps(commands))

        subprocess.run(
            [os.environ["CXX_LSP"], "--enable-config=false", "--check=consumer.cpp"],
            cwd=root, check=True, timeout=30,
        )

        with subprocess.Popen(
            [os.environ["CXX_LSP"], "--enable-config=false", "--background-index=false"],
            cwd=root, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        ) as server:
            watchdog = threading.Timer(30, server.kill)
            watchdog.start()
            try:
                send("initialize", {"rootUri": root.as_uri(), "capabilities": {}}, 1)
                while receive().get("id") != 1:
                    pass
                send("initialized", {})
                check_file("main.cpp", "module_not_found")
                check_file("leaf.cppm", "safe_cxx_pragma_diagnostic")
                check_file("probe.cpp", "safe_cxx_banned")
            finally:
                watchdog.cancel()
                server.terminate()
