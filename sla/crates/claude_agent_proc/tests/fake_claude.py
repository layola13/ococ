#!/usr/bin/env python3
"""Fake `claude` child for the claude_agent_proc differential
oracle. argv: mode, received-log path, then spawn args.
Records every stdin line, emits scripted NDJSON frames."""
import json
import os
import signal
import sys
import time

MODE = sys.argv[1]
RECEIVED = sys.argv[2] if len(sys.argv) > 2 else "/dev/null"


def emit(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def record(line):
    with open(RECEIVED, "a") as f:
        f.write(line + "\n")


def lines():
    for raw in sys.stdin:
        line = raw.rstrip("\n")
        record(line)
        yield line


def control_response(request_id, response):
    emit({
        "type": "control_response",
        "response": {
            "subtype": "success",
            "request_id": request_id,
            "response": response,
        },
    })


def record_loop():
    for line in lines():
        try:
            frame = json.loads(line)
        except ValueError:
            continue
        if frame.get("type") == "control_request":
            request = frame.get("request", {})
            if request.get("subtype") == "get_context_usage":
                control_response(frame["request_id"],
                                 {"totalTokens": 123, "got": request})
            else:
                control_response(frame["request_id"], {"got": request})
        elif frame.get("type") == "user":
            emit({"type": "assistant", "echo": frame})


def main():
    if MODE == "record":
        record_loop()
    elif MODE == "queue":
        for line in lines():
            frame = json.loads(line)
            if frame.get("type") == "control_request":
                emit({"type": "assistant", "n": 1})
                emit({
                    "type": "control_request",
                    "request_id": "rev1",
                    "request": {
                        "subtype": "hook_callback",
                        "callback_id": "hook_0",
                        "input": {"tool_name": "read"},
                    },
                })
                control_response(frame["request_id"], {"ok": True})
            elif frame.get("type") == "control_response":
                emit({"type": "ack", "got": frame})
    elif MODE == "reverse-first":
        emit({
            "type": "control_request",
            "request_id": "rev1",
            "request": {
                "subtype": "mcp_message",
                "server_name": "opencode",
                "message": {"method": "tools/call"},
            },
        })
        for line in lines():
            frame = json.loads(line)
            if frame.get("type") == "control_response":
                emit({"type": "ack", "got": frame})
                emit({"type": "assistant", "n": 2})
    elif MODE == "reverse-defer":
        emit({
            "type": "control_request",
            "request_id": "rev1",
            "request": {
                "subtype": "hook_callback",
                "callback_id": "hook_1",
                "input": {},
            },
        })
        time.sleep(0.4)
        emit({"type": "assistant", "n": 2})
        record_loop()
    elif MODE in ("error", "error-no-msg", "success-noresp",
                  "success-nullresp"):
        for line in lines():
            frame = json.loads(line)
            if frame.get("type") != "control_request":
                continue
            if MODE == "error":
                emit({"type": "control_response", "response": {
                    "subtype": "error",
                    "request_id": frame["request_id"],
                    "error": "nope"}})
            elif MODE == "error-no-msg":
                emit({"type": "control_response", "response": {
                    "subtype": "error",
                    "request_id": frame["request_id"]}})
            elif MODE == "success-noresp":
                emit({"type": "control_response", "response": {
                    "subtype": "success",
                    "request_id": frame["request_id"]}})
            else:
                control_response(frame["request_id"], None)
    elif MODE == "frames":
        sys.stdout.write("not json\n\n  \n")
        emit({"type": "first"})
        emit({"type": "second"})
        record_loop()
    elif MODE == "split":
        sys.stdout.write('{"type":"spl')
        sys.stdout.flush()
        time.sleep(0.05)
        sys.stdout.write('it","n":1}\n')
        sys.stdout.flush()
        record_loop()
    elif MODE == "exit-stderr":
        sys.stderr.write("  boom tail \n")
        sys.stderr.flush()
        sys.exit(3)
    elif MODE == "exit-big-stderr":
        sys.stderr.write("a" * 5000 + "END")
        sys.stderr.flush()
        sys.exit(1)
    elif MODE == "partial-exit":
        sys.stdout.write('{"type":"x"')
        sys.stdout.flush()
        sys.exit(0)
    elif MODE == "exit-clean":
        sys.exit(0)
    elif MODE == "sleep":
        # Record stdin lines, never reply, ignore stdin EOF:
        # read_frame/control time out, close() must SIGTERM.
        import select
        buf = b""
        while True:
            ready, _, _ = select.select([0], [], [], 0.05)
            if not ready:
                continue
            chunk = os.read(0, 65536)
            if not chunk:
                time.sleep(30)
                continue
            buf += chunk
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                record(line.decode())
    elif MODE == "ignore-term":
        def handler(signum, frame):
            path = os.path.join(os.getcwd(), "signals-ignore-term.log")
            with open(path, "a") as f:
                f.write(str(signum) + "\n")
        signal.signal(signal.SIGTERM, handler)
        while True:
            time.sleep(0.05)
    elif MODE == "envprint":
        keys = [
            "ANTHROPIC_API_KEY", "CLAUDE_CONFIG_DIR",
            "CLAUDE_CODE_SIMPLE", "CLAUDE_CODE_ENTRYPOINT",
            "MCP_TOOL_TIMEOUT", "CLAUDE_CODE_MAX_OUTPUT_TOKENS",
            "MAX_MCP_OUTPUT_TOKENS", "CAP_MARKER",
            "CLAUDE_CODE_DISABLE_CLAUDE_MDS", "ENABLE_TOOL_SEARCH",
        ]
        emit({
            "type": "env",
            "argv": sys.argv,
            "cwd": os.getcwd(),
            "env": {k: os.environ.get(k) for k in keys},
        })
        record_loop()
    else:
        sys.stderr.write("unknown mode " + MODE + "\n")
        sys.exit(2)


if __name__ == "__main__":
    main()
