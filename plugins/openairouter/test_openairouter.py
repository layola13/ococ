#!/usr/bin/env python3
"""End-to-end tests for openairouter against a 127.0.0.1 mock upstream.

occx-shaped request (developer instructions + occx tools)
  -> router -> assert upstream got opencode prompt + tools, no occx tools
  -> mock returns tool calls (table-driven over every mapping entry)
  -> occx-shaped results continue the turn -> text completion.
Plus streaming, /v1/models positive metadata, /v1/relays empty and
fixture stores, upstream error passthrough, relay gateway routing,
and actually executing synthesized exec/state commands.
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import threading
import urllib.request
import urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
BIN = os.path.join(HERE, "openairouter")
FAILURES = []
CHECKS = [0]


def check(cond, label, extra=""):
    CHECKS[0] += 1
    if not cond:
        FAILURES.append(label + (" :: " + str(extra)[:400] if extra else ""))
        print("FAIL:", label, str(extra)[:400])


# ---------- mock upstream ----------
class Mock:
    def __init__(self):
        self.requests = []
        self.queue = []
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_POST(self):
                length = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(length)
                try:
                    payload = json.loads(body or b"{}")
                except Exception:
                    payload = {}
                outer.requests.append(
                    {"path": self.path, "headers": dict(self.headers),
                     "json": payload})
                status, resp_body, ctype = outer.queue.pop(0) \
                    if outer.queue else (200, text_response("ok"), "application/json")
                data = resp_body if isinstance(resp_body, bytes) \
                    else json.dumps(resp_body).encode()
                self.send_response(status)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()


def text_response(text, model="mock-model"):
    return {
        "id": "resp_1", "object": "response", "status": "completed",
        "model": model,
        "output": [{
            "type": "message", "id": "msg_1", "role": "assistant",
            "status": "completed",
            "content": [{"type": "output_text", "text": text,
                         "annotations": []}],
        }],
        "usage": {"input_tokens": 10, "output_tokens": 5, "total_tokens": 15},
    }


def tool_response(calls, model="mock-model"):
    """calls: list of (name, arguments_dict, call_id)"""
    return {
        "id": "resp_2", "object": "response", "status": "completed",
        "model": model,
        "output": [{
            "type": "function_call", "id": "fc_" + cid, "call_id": cid,
            "name": name, "arguments": json.dumps(args),
            "status": "completed",
        } for name, args, cid in calls],
        "usage": {"input_tokens": 10, "output_tokens": 5, "total_tokens": 15},
    }


# ---------- occx declared tools (A + conditional + B + C) ----------
def fn_tool(name):
    return {"type": "function", "name": name, "description": name,
            "parameters": {"type": "object", "properties": {}}}


def ns_tool(ns, leaves):
    return {"type": "namespace", "name": ns,
            "tools": [fn_tool(leaf) for leaf in leaves]}


OCCX_TOOLS = [
    ns_tool("functions", ["exec_command", "write_stdin", "view_image",
                          "update_plan", "list_mcp_resources",
                          "list_mcp_resource_templates", "read_mcp_resource",
                          "tool_search", "shell_command",
                          "get_context_remaining", "new_context",
                          "environment_info", "wait_for_environment",
                          "list_agent_models",
                          "list_available_plugins_to_install",
                          "request_plugin_install", "wait", "stop_agent",
                          "imagegen", "literature_search_query", "notes",
                          "history", "read_item", "list_items",
                          "search_contents", "background_agent",
                          "remain_silent"]),
    {"type": "custom", "name": "apply_patch"},
    {"type": "custom", "name": "exec"},
    ns_tool("message_user", ["request_user_input",
                             "request_user_input_async",
                             "send_message_to_user_async"]),
    ns_tool("multi_agent_v1", ["spawn_agent", "send_input", "resume_agent",
                               "wait_agent", "close_agent"]),
    ns_tool("goals", ["get_goal", "create_goal", "update_goal"]),
    ns_tool("permissions", ["request_permissions"]),
    ns_tool("collaboration", ["spawn_agent", "send_message", "followup_task",
                              "wait_agent", "list_agents", "interrupt_agent"]),
    ns_tool("clock", ["curr_time", "sleep"]),
    ns_tool("codex_settings", ["list", "update"]),
    ns_tool("web", ["run"]),
    ns_tool("additional_context", ["get_additional_context"]),
    {"type": "web_search"},
    {"type": "image_generation"},
    fn_tool("mcp__srv.echo"),
]

OCCX_NAMES = {
    "exec_command", "write_stdin", "apply_patch", "view_image",
    "update_plan", "spawn_agent", "send_input", "resume_agent",
    "wait_agent", "close_agent", "get_goal", "create_goal", "update_goal",
    "request_user_input", "web_search", "image_generation", "tool_search",
}


def occx_request(model="plain-model", input_items=None, stream=False):
    return {
        "model": model,
        "instructions": "DEVELOPER SECRET INSTRUCTIONS",
        "stream": stream,
        "tools": OCCX_TOOLS,
        "input": input_items if input_items is not None else [
            {"type": "message", "role": "developer",
             "content": [{"type": "input_text",
                          "text": "DEVELOPER SECRET INSTRUCTIONS"}]},
            {"type": "message", "role": "user",
             "content": [{"type": "input_text",
                          "text": "<environment_context><cwd>/tmp</cwd>"
                                  "</environment_context>\nhello"}]},
        ],
    }


class Router:
    def __init__(self, env_extra):
        env = dict(os.environ)
        env.update(env_extra)
        self.proc = subprocess.Popen(
            [BIN, "serve"], env=env, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True)
        line = self.proc.stdout.readline()
        assert "listening on http://127.0.0.1:" in line, line
        self.port = int(line.rsplit(":", 1)[1])
        self.base = "http://127.0.0.1:%d" % self.port

    def request(self, method, path, payload=None, token="sekret"):
        data = json.dumps(payload).encode() if payload is not None else None
        req = urllib.request.Request(self.base + path, data=data,
                                     method=method)
        req.add_header("Content-Type", "application/json")
        if token:
            req.add_header("Authorization", "Bearer " + token)
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                return resp.status, resp.headers, resp.read().decode()
        except urllib.error.HTTPError as e:
            return e.code, e.headers, e.read().decode()

    def responses(self, payload):
        status, headers, body = self.request("POST", "/v1/responses", payload)
        return status, headers, body

    def stop(self):
        self.proc.terminate()
        try:
            self.proc.wait(timeout=5)
        except Exception:
            self.proc.kill()


def dotted(item):
    if item.get("namespace"):
        return item["namespace"] + "." + item.get("name", "")
    return item.get("name", "")


def decode_call_id(call_id):
    parts = call_id.split(".", 3)
    if len(parts) < 4 or parts[0] != "or1":
        return None
    pad = lambda s: s + "=" * (-len(s) % 4)
    return (base64.urlsafe_b64decode(pad(parts[1])).decode(),
            base64.urlsafe_b64decode(pad(parts[2])).decode(), parts[3])


# sample opencode args per tool (overrides; generic fill by field name)
OC_SAMPLES = {
    "read": {"path": "README.md"},
    "glob": {"pattern": "**/*.ml", "path": "lib"},
    "grep": {"pattern": "foo", "path": "lib", "include": "*.ml"},
    "edit": {"path": "a.txt", "oldString": "old line", "newString": "new line"},
    "write": {"path": "b.txt", "content": "hello\nworld"},
    "patch": {"patchText": "*** Begin Patch\n*** Update File: a.txt\n@@\n-x\n+y\n*** End Patch"},
    "shell": {"command": "ls -la", "workdir": "/tmp", "timeout": 5000,
              "background": False},
    "question": {"questions": [{"question": "Pick?", "header": "Pick",
                                "options": [{"label": "A", "description": "a"},
                                            {"label": "B", "description": "b"}],
                                "multiple": False}]},
    "subagent": {"agent": "general", "description": "do thing",
                 "prompt": "investigate"},
    "todowrite": {"todos": [{"content": "step one", "status": "in_progress"},
                            {"content": "step two", "status": "pending"}]},
    "webfetch": {"url": "https://example.com/page", "format": "markdown"},
    "websearch": {"query": "ocaml release"},
    "skill": {"id": "example-skill"},
    "wait": {},
    "cancel": {"ids": ["agent-1"]},
    "request_secret": {"name": "API_KEY", "reason": "testing"},
    "generate_image": {"prompt": "a cat"},
    "generate_video": {"prompt": "a cat running", "duration": 5},
    "cd": {"path": "/tmp"},
    "classify": {"input": [{"type": "text", "text": "hello"}],
                 "questions": [{"type": "boolean", "name": "greeting",
                                "instructions": "is it a greeting?"}]},
    "opencode_session_create": {"title": "t", "prompt": "do it",
                                "agent": "general"},
    "opencode_session_prompt": {"sessionID": "ses_abc", "text": "continue"},
    "opencode_session_interrupt": {"sessionID": "ses_abc"},
    "opencode_session_rename": {"sessionID": "ses_abc", "title": "new"},
    "opencode_session_move": {"sessionID": "ses_abc", "directory": "/tmp"},
    "opencode_session_search": {"query": "foo"},
    "opencode_session_read": {"sessionID": "ses_abc"},
    "opencode_worktree_create": {"name": "wt1"},
    "opencode_worktree_remove": {"directory": "/tmp/wt1"},
    "opencode_models": {"query": "free"},
    "opencode_artifact_create": {"title": "art", "entry": "index.html"},
    "opencode_artifact_read": {"id": "art_123"},
    "opencode_artifact_update": {"id": "art_123", "title": "art2"},
    "opencode_artifact_delete": {"id": "art_123"},
    "opencode_list_mcp_resources": {"server": "srv"},
    "opencode_read_mcp_resource": {"server": "srv", "uri": "file:///x"},
    "opencode_list_mcp_events": {"server": "srv"},
    "machine_copy": {"from": {"machine": "local", "path": "/tmp/a"},
                     "to": {"machine": "local", "path": "/tmp/b"}},
    "machine_move": {"from": {"machine": "local", "path": "/tmp/a"},
                     "to": {"machine": "local", "path": "/tmp/b"}},
    "machine_forward": {"from": {"machine": "local", "port": 8080},
                        "to": {"machine": "remote", "port": 80}},
    "machine_unforward": {"id": "fwd_1"},
    "automation_create": {"name": "a", "trigger": {"type": "cron"},
                          "action": {"type": "prompt", "text": "hi"}},
    "automation_update": {"id": "aut_1", "name": "b"},
    "automation_pause": {"id": "aut_1"},
    "automation_resume": {"id": "aut_1"},
    "automation_delete": {"id": "aut_1"},
    "console_watch_watch": {"target": "/tmp/app.log"},
    "console_watch_unwatch": {"id": "watch_1"},
    "execute": {"code": "let x = 1 in return x"},
    "structured_output": {"answer": 42},
}

FIELD_SAMPLES = {
    "tabID": "tab_123", "frameID": "main", "ref": "@e1", "url": "https://example.com",
    "path": "index.html", "text": "hello", "query": "hello", "script": "1+1",
    "expression": "1+1", "code": "1+1", "key": "Enter", "deltaY": 100,
    "deltaX": 0, "checked": True, "values": ["a"], "fields": [],
    "paths": ["/tmp/a.txt"], "fileID": "file_123", "id": "x1",
    "from": "@e1", "to": "@e2", "action": "get", "name": "thing",
    "before": "file_1", "after": "file_2", "limit": 10, "durationMs": 5000,
    "timeoutMs": 5000, "timeout": 5000, "delayMs": 10, "condition": "load",
    "button": "left", "count": 1, "modifiers": [], "value": "v",
}


def sample_args(tool):
    if tool["name"] in OC_SAMPLES:
        return OC_SAMPLES[tool["name"]]
    args = {}
    props = (tool.get("parameters") or {}).get("properties") or {}
    for field, schema in props.items():
        if field in FIELD_SAMPLES:
            args[field] = FIELD_SAMPLES[field]
        elif schema.get("type") == "string":
            args[field] = "x"
        elif schema.get("type") in ("integer", "number"):
            args[field] = 1
        elif schema.get("type") == "boolean":
            args[field] = False
        elif schema.get("type") == "array":
            args[field] = []
        elif schema.get("type") == "object":
            args[field] = {}
    return args


OCCX_SAMPLES = {
    "exec_command": {"cmd": "ls", "workdir": "/tmp", "yield_time_ms": 1000,
                     "tty": True, "sandbox_permissions": "use_default"},
    "write_stdin": {"session_id": "7", "chars": "y\n", "yield_time_ms": 500},
    "message_user.request_user_input": {
        "questions": [{"id": "q0", "header": "Pick", "question": "Pick?",
                       "options": [{"label": "A", "description": "a"}]}]},
    "view_image": {"path": "/tmp/x.png"},
    "multi_agent_v1.spawn_agent": {"message": "do it", "agent_type": "general"},
    "multi_agent_v1.send_input": {"target": "agent-1", "message": "more"},
    "multi_agent_v1.resume_agent": {"target": "agent-1"},
    "multi_agent_v1.wait_agent": {"targets": ["agent-1"]},
    "multi_agent_v1.close_agent": {"target": "agent-1"},
    "goals.create_goal": {"objective": "ship it"},
    "goals.update_goal": {"status": "complete"},
    "update_plan": {"plan": [{"step": "one", "status": "in_progress"}]},
    "permissions.request_permissions": {
        "permissions": {"network": {"enabled": True}}, "reason": "fetch"},
    "list_mcp_resources": {"server": "srv"},
    "list_mcp_resource_templates": {"server": "srv"},
    "read_mcp_resource": {"server": "srv", "uri": "file:///x"},
    "tool_search": {"query": "read file", "limit": 5},
    "collaboration.spawn_agent": {"message": "do it", "agent_type": "general"},
    "collaboration.send_message": {"target": "agent-1", "message": "hi"},
    "collaboration.followup_task": {"target": "agent-1", "message": "hi"},
    "collaboration.wait_agent": {"targets": ["agent-1"]},
    "collaboration.interrupt_agent": {"target": "agent-1"},
    "shell_command": {"command": "ls"},
    "clock.sleep": {"duration_ms": 100},
    "web.run": {"search_query": [{"q": "ocaml"}]},
    "message_user.request_user_input_async": {
        "questions": [{"id": "q0", "header": "P", "question": "?",
                       "options": []}]},
    "message_user.send_message_to_user_async": {"message": "hello"},
    "literature_search_query": {"query": "papers"},
    "read_item": {"id": "item1"},
    "search_contents": {"query": "foo"},
    "background_agent": {"message": "do it"},
    "stop_agent": {"target": "agent-1"},
    "imagegen": {"prompt": "a cat"},
}


def main():
    tmp = tempfile.mkdtemp(prefix="openairouter-test-")
    store_path = os.path.join(tmp, "cxu.json")
    mock = Mock()
    env = {
        "HOME": tmp,
        "CXU_STORE": store_path,
        "OPENAIROUTER_UPSTREAM_URL": "http://127.0.0.1:%d/v1" % mock.port,
        "OPENAIROUTER_UPSTREAM_KEY": "upstream-key",
        "OPENAIROUTER_UPSTREAM_MODEL": "mock-model",
        "OPENAIROUTER_FREE_MODELS": "free-a,free-b",
        "OPENAIROUTER_TOKEN": "sekret",
    }
    router = Router(env)
    try:
        run_tests(router, mock, tmp, store_path)
    finally:
        router.stop()
    print("\n%d checks, %d failures" % (CHECKS[0], len(FAILURES)))
    if FAILURES:
        for failure in FAILURES:
            print(" -", failure)
        return 1
    print("ALL PASS")
    return 0


def run_tests(router, mock, tmp, store_path):
    mappings = json.loads(subprocess.check_output([BIN, "mappings"]))
    tools = json.loads(subprocess.check_output([BIN, "tools"]))
    oc_table = mappings["opencode_to_occx"]
    occx_table = mappings["occx_to_opencode"]
    check(len(tools) == 99, "upstream catalog has 99 tools", len(tools))
    check(len(oc_table) == 99, "oc->occx table covers 99", len(oc_table))
    check({t["name"] for t in tools} == {m["opencode"] for m in oc_table},
          "catalog names == mapping table names")

    # --- empty store: relays/models ---
    status, _, body = router.request("GET", "/v1/relays")
    relays = json.loads(body)
    check(status == 200 and relays["providers"] == []
          and relays["relays"] == []
          and [m["id"] for m in relays["free"]] == ["free-a", "free-b"]
          and all(m["contextWindow"] > 0 and m["maxOutputTokens"] > 0
                  and m["maxMessageTokens"] > 0 for m in relays["free"]),
          "empty store relays spec shape", body)
    status, _, body = router.request("GET", "/v1/models")
    models = json.loads(body)["data"]
    check({m["id"] for m in models} == {"free:free-a", "free:free-b",
                                        "mock-model"},
          "empty store models (free + env)", [m["id"] for m in models])
    for entry in models:
        check(entry["context_window"] > 0 and entry["maxMessageTokens"] > 0
              and entry["max_output_tokens"] > 0,
              "positive metadata " + entry["id"], entry)

    # --- auth ---
    status, _, _ = router.request("GET", "/v1/models", token=None)
    check(status == 401, "token required", status)
    status, _, body = router.request("GET", "/v1/health", token=None)
    health = json.loads(body)
    check(status == 200 and health["status"] == "ok"
          and health["routerVersion"]
          and health["relays"] == 0 and health["free"] == 2,
          "health spec shape", body)

    # --- basic round trip: strip developer + occx tools, inject opencode ---
    mock.queue.append((200, tool_response(
        [("shell", {"command": "ls -la", "workdir": "/tmp", "timeout": 5000},
          "call_shell")]), "application/json"))
    status, headers, body = router.responses(occx_request())
    check(status == 200, "basic status", body)
    upstream = mock.requests[-1]
    check(upstream["path"] == "/v1/responses", "upstream path", upstream["path"])
    check(upstream["headers"].get("Authorization") == "Bearer upstream-key",
          "upstream key", upstream["headers"].get("Authorization"))
    sent = upstream["json"]
    check(sent["model"] == "mock-model", "upstream model override", sent["model"])
    check("OpenCode" in sent["instructions"],
          "opencode system prompt injected", sent["instructions"][:120])
    check("DEVELOPER SECRET" not in json.dumps(sent),
          "developer instructions stripped")
    sent_tool_names = [t["name"] for t in sent["tools"]]
    check(len(sent_tool_names) == 100, "99 opencode + 1 mcp passthrough",
          len(sent_tool_names))
    check(not (set(sent_tool_names) & OCCX_NAMES),
          "no occx tools upstream",
          set(sent_tool_names) & OCCX_NAMES)
    check("mcp__srv.echo" in sent_tool_names, "mcp passthrough presented")
    check(all(t["type"] == "function" for t in sent["tools"]),
          "upstream tools are functions")
    resp = json.loads(body)
    item = resp["output"][0]
    check(dotted(item) == "exec_command", "shell -> exec_command", item)
    args = json.loads(item["arguments"])
    check(args["cmd"] == "ls -la" and args["yield_time_ms"] == 5000
          and args["workdir"] == "/tmp", "shell args transformed", args)
    decoded = decode_call_id(item["call_id"])
    check(decoded == ("shell", "exec_command", "call_shell"),
          "call_id encodes source", decoded)

    # continuation with occx exec wrapper output
    history = occx_request()["input"] + [
        item,
        {"type": "function_call_output", "call_id": item["call_id"],
         "output": "Chunk ID: abc\nWall time: 0.1 seconds\n"
                   "Process exited with code 0\nOriginal token count: 3\n"
                   "Output:\nfile1\nfile2\n"},
    ]
    mock.queue.append((200, text_response("done listing"), "application/json"))
    status, _, body = router.responses(occx_request(input_items=history))
    check(status == 200 and "done listing" in body, "continuation text", body)
    sent = mock.requests[-1]["json"]
    calls = [i for i in sent["input"] if i.get("type") == "function_call"]
    outputs = [i for i in sent["input"]
               if i.get("type") == "function_call_output"]
    check(calls and calls[0]["name"] == "shell"
          and json.loads(calls[0]["arguments"])["command"] == "ls -la",
          "history call reverse-mapped to shell", calls)
    check(outputs and outputs[0]["output"] == "file1\nfile2\n",
          "exec wrapper stripped in result", outputs)
    check(calls[0]["call_id"] == "call_shell"
          and outputs[0]["call_id"] == "call_shell",
          "upstream call_id restored", (calls, outputs))

    # --- table-driven oc -> occx, every entry, with continuation ---
    tool_by_name = {t["name"]: t for t in tools}
    accept = {
        "wait": {"multi_agent_v1.wait_agent", "clock.sleep", "exec_command"},
        "structured_output": {"message"},
    }
    for entry in oc_table:
        oc = entry["opencode"]
        sample = sample_args(tool_by_name[oc])
        mock.queue.append((200, tool_response([(oc, sample, "call_" + oc)]),
                           "application/json"))
        status, _, body = router.responses(occx_request())
        if status != 200:
            check(False, "oc->occx %s status" % oc, body)
            continue
        resp = json.loads(body)
        check(len(resp["output"]) >= 1, "oc->occx %s emits item" % oc, resp)
        item = resp["output"][0]
        if oc == "structured_output":
            check(item["type"] == "message"
                  and json.loads(item["content"][0]["text"]) == sample,
                  "structured_output -> message JSON", item)
            continue
        expected = entry["occx"]
        got = dotted(item) if item["type"] in (
            "function_call", "custom_tool_call") else {
                "web_search_call": "web_search",
                "image_generation_call": "image_generation",
            }.get(item["type"], item["type"])
        if entry["kind"] in ("exec", "state"):
            expected = "exec_command"
        allowed = accept.get(oc, {expected})
        check(got in allowed, "oc->occx %s -> %s" % (oc, expected), item)
        decoded = decode_call_id(item.get("call_id") or item.get("id", ""))
        check(decoded is not None and decoded[0] == oc,
              "oc->occx %s call_id source" % oc, item)
        if item["type"] == "function_call":
            try:
                parsed = json.loads(item["arguments"])
                check(isinstance(parsed, dict),
                      "oc->occx %s arguments JSON" % oc, item["arguments"])
            except Exception as e:
                check(False, "oc->occx %s arguments JSON" % oc, e)
        if item["type"] == "custom_tool_call":
            check(bool(item["input"].strip()),
                  "oc->occx %s freeform input" % oc, item)
        # continuation: occx-shaped result back, upstream sees oc call
        if item["type"] == "web_search_call":
            history_item = item
            output_item = None
        elif item["type"] == "image_generation_call":
            history_item = dict(item, status="completed", result="aGVsbG8=")
            output_item = None
        elif item["type"] == "custom_tool_call":
            history_item = item
            output_item = {"type": "custom_tool_call_output",
                           "call_id": item["call_id"], "output": "ok"}
        else:
            history_item = item
            output_item = {"type": "function_call_output",
                           "call_id": item["call_id"], "output": "ok result"}
        history = occx_request()["input"] + [history_item] + \
            ([output_item] if output_item else [])
        mock.queue.append((200, text_response("next"), "application/json"))
        status, _, body = router.responses(occx_request(input_items=history))
        check(status == 200, "oc->occx %s continuation status" % oc, body)
        sent = mock.requests[-1]["json"]
        calls = [i for i in sent["input"] if i.get("type") == "function_call"]
        check(any(c["name"] == oc for c in calls),
              "oc->occx %s history restores opencode call" % oc, calls)
        outputs = [i for i in sent["input"]
                   if i.get("type") == "function_call_output"]
        check(len(outputs) >= 1,
              "oc->occx %s history has result" % oc, sent["input"])

    # --- table-driven occx history -> opencode, every entry ---
    for entry in occx_table:
        occx = entry["occx"]
        if "<" in occx:
            continue  # patterns tested concretely below
        sample = OCCX_SAMPLES.get(occx, {})
        if occx == "apply_patch":
            call_item = {"type": "custom_tool_call", "name": "apply_patch",
                         "call_id": "hist_1",
                         "input": "*** Begin Patch\n*** Update File: a.txt\n"
                                  "@@ context\n keep\n-x\n+y\n*** End Patch"}
            output_item = {"type": "custom_tool_call_output",
                           "call_id": "hist_1", "output": "Success"}
        elif occx == "exec":
            call_item = {"type": "custom_tool_call", "name": "exec",
                         "call_id": "hist_1", "input": "await tools.x()"}
            output_item = {"type": "custom_tool_call_output",
                           "call_id": "hist_1", "output": "done"}
        elif occx == "web_search":
            call_item = {"type": "web_search_call", "id": "hist_1",
                         "status": "completed",
                         "action": {"type": "search", "query": "ocaml"}}
            output_item = None
        elif occx == "image_generation":
            call_item = {"type": "image_generation_call", "id": "hist_1",
                         "status": "completed", "prompt": "a cat",
                         "result": "aGVsbG8="}
            output_item = None
        else:
            if "." in occx:
                ns, leaf = occx.split(".", 1)
                call_item = {"type": "function_call", "namespace": ns,
                             "name": leaf, "call_id": "hist_1",
                             "arguments": json.dumps(sample)}
            else:
                call_item = {"type": "function_call", "name": occx,
                             "call_id": "hist_1",
                             "arguments": json.dumps(sample)}
            output_item = {"type": "function_call_output",
                           "call_id": "hist_1", "output": "result text"}
        history = occx_request()["input"] + [call_item] + \
            ([output_item] if output_item else [])
        mock.queue.append((200, text_response("next"), "application/json"))
        status, _, body = router.responses(occx_request(input_items=history))
        check(status == 200, "occx->oc %s status" % occx, body)
        sent = mock.requests[-1]["json"]
        calls = [i for i in sent["input"] if i.get("type") == "function_call"]
        check(any(c["name"] == entry["opencode"] for c in calls),
              "occx->oc %s -> %s" % (occx, entry["opencode"]), calls)
        if occx == "tool_search":
            check(any("read" in c["arguments"] for c in calls),
                  "tool_search local BM25 finds read", calls)

    # mcp + dynamic passthrough history
    for name in ("mcp__srv.echo", "notes_ext.search"):
        history = occx_request()["input"] + [
            {"type": "function_call", "name": name, "call_id": "h1",
             "arguments": json.dumps({"x": 1})},
            {"type": "function_call_output", "call_id": "h1",
             "output": "echoed"},
        ]
        mock.queue.append((200, text_response("next"), "application/json"))
        status, _, body = router.responses(occx_request(input_items=history))
        sent = mock.requests[-1]["json"]
        calls = [i for i in sent["input"] if i.get("type") == "function_call"]
        check(any(c["name"] == name for c in calls),
              "passthrough history " + name, calls)

    # mcp call from upstream passes through by name
    mock.queue.append((200, tool_response(
        [("mcp__srv.echo", {"x": 2}, "call_mcp")]), "application/json"))
    status, _, body = router.responses(occx_request())
    item = json.loads(body)["output"][0]
    check(dotted(item) == "mcp__srv.echo", "mcp upstream call passthrough", item)

    # --- parallel calls keep order ---
    mock.queue.append((200, tool_response([
        ("read", {"path": "README.md"}, "c1"),
        ("shell", {"command": "ls"}, "c2"),
        ("todowrite", {"todos": [{"content": "s", "status": "pending"}]}, "c3"),
    ]), "application/json"))
    status, _, body = router.responses(occx_request())
    items = json.loads(body)["output"]
    check([dotted(i) for i in items] ==
          ["exec_command", "exec_command", "update_plan"],
          "parallel order preserved", items)
    check(len({i["call_id"] for i in items}) == 3, "parallel call_ids distinct")

    # --- edit/write patch synthesis content ---
    mock.queue.append((200, tool_response([
        ("edit", {"path": "a.txt", "oldString": "old", "newString": "new"},
         "c_edit"),
        ("write", {"path": "b.txt", "content": "line1\nline2"}, "c_write"),
        ("read", {"path": "pic.png"}, "c_img"),
    ]), "application/json"))
    status, _, body = router.responses(occx_request())
    items = json.loads(body)["output"]
    check(items[0]["type"] == "custom_tool_call"
          and "*** Update File: a.txt" in items[0]["input"]
          and "-old" in items[0]["input"] and "+new" in items[0]["input"],
          "edit synthesized patch", items[0])
    check("*** Add File: b.txt" in items[1]["input"]
          and "+line1" in items[1]["input"], "write synthesized patch", items[1])
    check(dotted(items[2]) == "view_image", "read media -> view_image", items[2])

    # synthesized patch history restores edit
    history = occx_request()["input"] + [
        items[0],
        {"type": "custom_tool_call_output", "call_id": items[0]["call_id"],
         "output": "Success"},
    ]
    mock.queue.append((200, text_response("next"), "application/json"))
    router.responses(occx_request(input_items=history))
    sent = mock.requests[-1]["json"]
    calls = [i for i in sent["input"] if i.get("type") == "function_call"]
    check(calls and calls[0]["name"] == "edit"
          and json.loads(calls[0]["arguments"])["oldString"] == "old",
          "synthesized patch history -> edit", calls)

    # --- question answers + subagent spawn/wait synthesis ---
    mock.queue.append((200, tool_response([
        ("question", OC_SAMPLES["question"], "c_q")]), "application/json"))
    status, _, body = router.responses(occx_request())
    item = json.loads(body)["output"][0]
    check(dotted(item) == "message_user.request_user_input",
          "question -> request_user_input", item)
    history = occx_request()["input"] + [
        item,
        {"type": "function_call_output", "call_id": item["call_id"],
         "output": json.dumps({"answers": {"q0": {"answers": ["A"]}}})},
    ]
    mock.queue.append((200, text_response("next"), "application/json"))
    router.responses(occx_request(input_items=history))
    sent = mock.requests[-1]["json"]
    outputs = [i for i in sent["input"]
               if i.get("type") == "function_call_output"]
    check(outputs and "q0: A" in outputs[0]["output"],
          "question answers reverse-mapped", outputs)

    mock.queue.append((200, tool_response([
        ("subagent", OC_SAMPLES["subagent"], "c_sub")]), "application/json"))
    status, _, body = router.responses(occx_request())
    item = json.loads(body)["output"][0]
    check(dotted(item) == "multi_agent_v1.spawn_agent",
          "subagent -> spawn_agent", item)
    history = occx_request()["input"] + [
        item,
        {"type": "function_call_output", "call_id": item["call_id"],
         "output": json.dumps({"agent_id": "agent-9", "nickname": "n"})},
    ]
    mock.queue.append((200, tool_response([("wait", {}, "c_wait")]),
                       "application/json"))
    status, _, body = router.responses(occx_request(input_items=history))
    sent = mock.requests[-1]["json"]
    outputs = [i for i in sent["input"]
               if i.get("type") == "function_call_output"]
    check(outputs and "agent-9" in outputs[0]["output"]
          and "running" in outputs[0]["output"],
          "spawn result -> subagent result", outputs)
    item = json.loads(body)["output"][0]
    check(dotted(item) == "multi_agent_v1.wait_agent"
          and json.loads(item["arguments"])["targets"] == ["agent-9"],
          "wait -> wait_agent with history targets", item)

    # cancel expansion + merged outputs
    mock.queue.append((200, tool_response([
        ("cancel", {"ids": ["a1", "a2"]}, "c_cancel")]), "application/json"))
    status, _, body = router.responses(occx_request())
    items = json.loads(body)["output"]
    check(len(items) == 2
          and all(dotted(i) == "multi_agent_v1.close_agent" for i in items),
          "cancel expands per id", items)
    history = occx_request()["input"] + items + [
        {"type": "function_call_output", "call_id": items[0]["call_id"],
         "output": "closed a1"},
        {"type": "function_call_output", "call_id": items[1]["call_id"],
         "output": "closed a2"},
    ]
    mock.queue.append((200, text_response("next"), "application/json"))
    router.responses(occx_request(input_items=history))
    sent = mock.requests[-1]["json"]
    calls = [i for i in sent["input"] if i.get("type") == "function_call"]
    outputs = [i for i in sent["input"]
               if i.get("type") == "function_call_output"]
    check(len(calls) == 1 and calls[0]["name"] == "cancel",
          "cancel history merged to one call", calls)
    check(len(outputs) == 1 and "closed a1" in outputs[0]["output"]
          and "closed a2" in outputs[0]["output"],
          "cancel outputs merged", outputs)

    # --- synthesized exec actually runs; state machine actually runs ---
    workdir = os.path.join(tmp, "work")
    os.makedirs(workdir, exist_ok=True)
    with open(os.path.join(workdir, "README.md"), "w") as f:
        f.write("alpha\nbeta\ngamma\n")
    mock.queue.append((200, tool_response([
        ("read", {"path": "README.md", "offset": 2, "limit": 1}, "c_read"),
        ("browser_tabs_open", {"url": "about:blank"}, "c_tab"),
    ]), "application/json"))
    req = occx_request()
    req["input"][1]["content"][0]["text"] = \
        "<environment_context><cwd>%s</cwd></environment_context>" % workdir
    status, _, body = router.responses(req)
    items = json.loads(body)["output"]
    read_cmd = json.loads(items[0]["arguments"])["cmd"]
    proc = subprocess.run(["bash", "-c", read_cmd], cwd=workdir,
                          capture_output=True, text=True, timeout=30)
    check(proc.returncode == 0 and "2: beta" in proc.stdout,
          "read synthesis executes", proc.stdout + proc.stderr)
    state_dir = os.path.join(tmp, "state")
    env = dict(os.environ, OPENAIROUTER_STATE_DIR=state_dir)
    tab_cmd = json.loads(items[1]["arguments"])["cmd"]
    proc = subprocess.run(["bash", "-c", tab_cmd], cwd=workdir, env=env,
                          capture_output=True, text=True, timeout=30)
    tab = json.loads(proc.stdout) if proc.returncode == 0 else {}
    check(tab.get("id", "").startswith("tab_"),
          "browser state synthesis executes", proc.stdout + proc.stderr)
    mock.queue.append((200, tool_response([
        ("browser_tabs_list", {}, "c_tabs")]), "application/json"))
    status, _, body = router.responses(occx_request())
    list_cmd = json.loads(json.loads(body)["output"][0]["arguments"])["cmd"]
    proc = subprocess.run(["bash", "-c", list_cmd], cwd=workdir, env=env,
                          capture_output=True, text=True, timeout=30)
    check(tab.get("id", "?") in proc.stdout,
          "browser state persists across calls", proc.stdout)


    # --- reasoning / thinking mode ---
    req = occx_request(input_items=[
        {"type": "message", "role": "user",
         "content": [{"type": "input_text", "text": "think"}]},
        {"type": "reasoning", "id": "rs_1",
         "summary": [{"type": "summary_text", "text": "prior thought"}],
         "encrypted_content": "ENC-SIGNED-1"},
        {"type": "reasoning", "id": "rs_2",
         "summary": [{"type": "summary_text", "text": "unsigned"}]},
        {"type": "message", "role": "user",
         "content": [{"type": "input_text", "text": "continue"}]},
    ])
    req["reasoning"] = {"effort": "high", "summary": "auto"}
    req["include"] = ["reasoning.encrypted_content"]
    mock.queue.append((200, text_response("thought"), "application/json"))
    status, headers, body = router.responses(req)
    sent = mock.requests[-1]["json"]
    check(status == 200, "reasoning request status", body[:200])
    check(sent.get("reasoning") == {"effort": "high", "summary": "auto"},
          "reasoning effort/summary passthrough", sent.get("reasoning"))
    check(sent.get("include") == ["reasoning.encrypted_content"],
          "include reasoning.encrypted_content passthrough",
          sent.get("include"))
    upstream_reasoning = [i for i in sent["input"]
                          if i.get("type") == "reasoning"]
    check(len(upstream_reasoning) == 1
          and upstream_reasoning[0].get("encrypted_content")
          == "ENC-SIGNED-1"
          and upstream_reasoning[0].get("id") == "rs_1",
          "signed reasoning history replayed verbatim", upstream_reasoning)
    check(headers.get("x-openairouter-dropped-reasoning") == "1",
          "unsigned reasoning drop surfaced in header", dict(headers))

    # --- streaming ---
    sse_lines = []
    def sse(event):
        sse_lines.append("event: %s\ndata: %s\n" % (event["type"],
                                                    json.dumps(event)))
    resp_obj = {"id": "resp_s", "object": "response", "status": "in_progress",
                "model": "mock-model", "output": []}
    sse({"type": "response.created", "response": resp_obj})
    sse({"type": "response.output_item.added", "output_index": 2,
         "item": {"type": "reasoning", "id": "rs_s", "summary": []}})
    sse({"type": "response.reasoning_summary_text.delta",
         "output_index": 2, "summary_index": 0, "item_id": "rs_s",
         "delta": "thinking..."})
    sse({"type": "response.output_item.done", "output_index": 2,
         "item": {"type": "reasoning", "id": "rs_s",
                  "summary": [{"type": "summary_text",
                               "text": "thinking..."}],
                  "encrypted_content": "ENC-STREAM-1"}})
    sse({"type": "response.output_item.added", "output_index": 0,
         "item": {"type": "message", "id": "msg_1", "role": "assistant",
                  "status": "in_progress", "content": []}})
    sse({"type": "response.output_text.delta", "output_index": 0,
         "content_index": 0, "item_id": "msg_1", "delta": "Hel"})
    sse({"type": "response.output_text.delta", "output_index": 0,
         "content_index": 0, "item_id": "msg_1", "delta": "lo"})
    sse({"type": "response.output_item.done", "output_index": 0,
         "item": {"type": "message", "id": "msg_1", "role": "assistant",
                  "status": "completed",
                  "content": [{"type": "output_text", "text": "Hello",
                               "annotations": []}]}})
    sse({"type": "response.output_item.added", "output_index": 1,
         "item": {"type": "function_call", "id": "fc_1", "call_id": "c_s",
                  "name": "shell", "arguments": "", "status": "in_progress"}})
    sse({"type": "response.function_call_arguments.delta", "output_index": 1,
         "item_id": "fc_1", "delta": "{\"command\": \"ls"})
    sse({"type": "response.function_call_arguments.delta", "output_index": 1,
         "item_id": "fc_1", "delta": " -la\"}"})
    sse({"type": "response.output_item.done", "output_index": 1,
         "item": {"type": "function_call", "id": "fc_1", "call_id": "c_s",
                  "name": "shell", "arguments": "{\"command\": \"ls -la\"}",
                  "status": "completed"}})
    completed = dict(resp_obj, status="completed", output=[
        {"type": "message", "id": "msg_1", "role": "assistant",
         "status": "completed",
         "content": [{"type": "output_text", "text": "Hello",
                      "annotations": []}]},
        {"type": "function_call", "id": "fc_1", "call_id": "c_s",
         "name": "shell", "arguments": "{\"command\": \"ls -la\"}",
         "status": "completed"},
    ])
    sse({"type": "response.completed", "response": completed})
    mock.queue.append((200, ("\n".join(sse_lines)).encode(),
                       "text/event-stream"))
    status, headers, body = router.responses(occx_request(stream=True))
    check(status == 200, "stream status", body[:200])
    events = []
    for line in body.splitlines():
        if line.startswith("data:"):
            events.append(json.loads(line[5:]))
    types = [e["type"] for e in events]
    deltas = [e["delta"] for e in events
              if e["type"] == "response.output_text.delta"]
    check(deltas == ["Hel", "lo"], "stream text deltas passthrough", deltas)
    arg_deltas = [e["delta"] for e in events
                  if e["type"] == "response.function_call_arguments.delta"]
    check(len(arg_deltas) == 1
          and json.loads(arg_deltas[0])["cmd"] == "ls -la",
          "stream arguments buffered + transformed", arg_deltas)
    done_items = [e["item"] for e in events
                  if e["type"] == "response.output_item.done"]
    check(any(dotted(i) == "exec_command" for i in done_items),
          "stream item.done transformed", done_items)
    completed_events = [e for e in events
                        if e["type"] == "response.completed"]
    check(completed_events
          and any(dotted(i) == "exec_command"
                  for i in completed_events[0]["response"]["output"]),
          "stream completed transformed", completed_events)
    seqs = [e.get("sequence_number", 0) for e in events]
    check(seqs == sorted(seqs) and len(set(seqs)) == len(seqs),
          "stream sequence numbers increase", seqs)
    check(types[0] == "response.created", "stream starts created", types)
    reasoning_deltas = [e["delta"] for e in events
                        if e["type"]
                        == "response.reasoning_summary_text.delta"]
    check(reasoning_deltas == ["thinking..."],
          "stream reasoning delta passthrough", reasoning_deltas)
    check(any(i.get("type") == "reasoning"
              and i.get("encrypted_content") == "ENC-STREAM-1"
              for i in done_items),
          "stream reasoning item with encrypted_content passthrough",
          done_items)

    # --- upstream error passthrough (Responses error shape) ---
    mock.queue.append((429, {"error": {"message": "slow down",
                                       "type": "rate_limit_error",
                                       "code": "rate_limited",
                                       "param": None}}, "application/json"))
    status, _, body = router.responses(occx_request())
    err = json.loads(body)
    check(status == 429 and err["error"]["message"] == "slow down"
          and err["error"]["code"] == "rate_limited",
          "upstream error preserved", body)
    mock.queue.append((500, b"boom plain", "text/plain"))
    status, _, body = router.responses(occx_request())
    err = json.loads(body)
    check(status == 500 and err["error"]["message"] == "boom plain",
          "plain upstream error wrapped", body)

    # --- fixture store: relays + models, no secret leak ---
    fixture = {
        "schema": "cxu.v1",
        "gateway": {"enabled": True, "token": "gateway-secret-token"},
        "providers": [{
            "id": "prov1", "name": "Provider One", "kind": "responsesRelay",
            "baseUrl": "https://relay.example/v1",
            "apiKey": "provider-secret-key",
            "groups": [{
                "id": "grp1", "name": "Group One", "status": "enabled",
                "responseProtocol": "openai-responses",
                "models": ["model-x", "model-y"],
                "keys": ["group-secret-key"],
                "contextWindow": 128000,
            }],
        }],
    }
    with open(store_path, "w") as f:
        json.dump(fixture, f)
    status, _, body = router.request("GET", "/v1/relays")
    relays = json.loads(body)
    check(relays["providers"][0]["id"] == "prov1"
          and relays["providers"][0]["groups"][0]["models"] ==
          ["model-x", "model-y"], "fixture relays", body)
    check("secret" not in body, "relays leak no keys", body)
    spec = relays["relays"][0]
    check(spec["provider"] == "prov1" and spec["group"] == "grp1"
          and spec["protocol"] == "openai-responses"
          and [m["id"] for m in spec["models"]] == ["model-x", "model-y"]
          and spec["models"][0]["contextWindow"] == 128000
          and spec["models"][0]["maxMessageTokens"] == 128000
          and spec["models"][0]["maxOutputTokens"] > 0
          and [m["id"] for m in relays["free"]] == ["free-a", "free-b"],
          "fixture relays spec shape", body)
    status, _, body = router.request("GET", "/v1/health", token=None)
    health = json.loads(body)
    check(health["relays"] == 1 and health["free"] == 2
          and health["routerVersion"], "health counts fixture", body)
    status, _, body = router.request("GET", "/v1/models")
    models = {m["id"]: m for m in json.loads(body)["data"]}
    entry = models.get("relay:prov1/grp1/model-x", {})
    check(entry.get("context_window") == 128000
          and entry.get("maxMessageTokens") == 128000
          and entry.get("max_output_tokens", 0) > 0,
          "relay model positive metadata", entry)
    status, _, body = router.request(
        "GET", "/v1/models/relay:prov1/grp1/model-x")
    check(status == 200, "single model lookup", body)

    # --- relay routing through cxu gateway (no env override) ---
    gateway_state = os.path.join(tmp, "cxu-gateway.json")
    with open(gateway_state, "w") as f:
        json.dump({"port": mock.port}, f)
    relay_router = Router({
        "HOME": tmp, "CXU_STORE": store_path,
        "OPENAIROUTER_TOKEN": "sekret",
    })
    try:
        mock.queue.append((200, text_response("via relay"),
                           "application/json"))
        status, headers, body = relay_router.responses(
            occx_request(model="relay:prov1/grp1/model-x"))
        check(status == 200 and "via relay" in body,
              "relay route responds", body)
        upstream = mock.requests[-1]
        check(upstream["path"] == "/cxu/prov1/grp1/v1/responses",
              "relay gateway URL", upstream["path"])
        check(upstream["headers"].get("Authorization") ==
              "Bearer gateway-secret-token",
              "gateway token auth", upstream["headers"].get("Authorization"))
        check(upstream["json"]["model"] == "model-x",
              "relay upstream model", upstream["json"]["model"])
        check(headers.get("x-openairouter-upstream") == "relay",
              "relay upstream header", dict(headers))
        # plain model without env upstream: clear error
        status, _, body = relay_router.responses(
            occx_request(model="some-plain-model"))
        check(status == 400 and "relay:" in body,
              "plain model without env errors clearly", body)
    finally:
        relay_router.stop()


    # --- free route transport: sqrequest preferred, curl fallback ---
    fakebin = os.path.join(tmp, "fakebin")
    os.makedirs(fakebin, exist_ok=True)
    capture = os.path.join(tmp, "sqrequest-capture.json")
    with open(os.path.join(fakebin, "sqrequest"), "w") as f:
        f.write("#!/usr/bin/env python3\n"
                "import json, sys\n"
                "meta = json.loads(sys.stdin.readline())\n"
                "body = sys.stdin.read()\n"
                "json.dump({'meta': meta, 'body': json.loads(body)}, "
                "open(%r, 'w'))\n"
                "resp = json.dumps({'id': 'chatcmpl-r', 'object': "
                "'chat.completion', 'model': 'free-x', 'choices': "
                "[{'index': 0, 'message': {'role': 'assistant', "
                "'content': 'free ok'}, 'finish_reason': 'stop'}], "
                "'usage': {'prompt_tokens': 1, 'completion_tokens': 1, "
                "'total_tokens': 2}})\n"
                "sys.stdout.write('HTTP/1.1 200 OK\\r\\nContent-Type: "
                "application/json\\r\\n\\r\\n' + resp)\n" % capture)
    os.chmod(os.path.join(fakebin, "sqrequest"), 0o755)
    free_router = Router({
        "HOME": tmp, "CXU_STORE": store_path,
        "OPENAIROUTER_TOKEN": "sekret",
        "PATH": fakebin + ":" + os.environ["PATH"],
    })
    try:
        status, headers, body = free_router.responses(
            occx_request(model="free:free-x"))
        check(status == 200 and "free ok" in body,
              "free route via sqrequest", body)
        check(headers.get("x-openairouter-transport") == "sqrequest",
              "sqrequest transport header", dict(headers))
        sent = json.load(open(capture))
        # free models are chat-completions in the core catalog; a
        # Responses body here is the wrong shape (429 free limit)
        check(sent["meta"]["url"] ==
              "https://opencode.ai/inference/openai/v1/chat/completions",
              "free upstream URL", sent["meta"]["url"])
        hdrs = sent["meta"]["headers"]
        check(hdrs.get("authorization") == "Bearer public",
              "free Bearer public", hdrs)
        check(hdrs.get("User-Agent", "").startswith("opencode/latest/"),
              "companion User-Agent", hdrs)
        check(hdrs.get("x-opencode-client") == "cli",
              "companion x-opencode-client", hdrs)
        check(list(hdrs)[:7] == ["x-opencode-session-id",
              "x-session-affinity", "X-Session-Id", "User-Agent",
              "x-opencode-project", "x-opencode-session",
              "x-opencode-client"],
              "companion header order", list(hdrs))
        check("b3" in hdrs and "traceparent" in hdrs,
              "trace headers", list(hdrs))
        sid = hdrs.get("x-opencode-session-id", "")
        check(sid.startswith("ses_") and len(sid) == 30,
              "session id shape", sid)
        check(sent["body"]["model"] == "free-x", "free model name",
              sent["body"]["model"])
        check("instructions" not in sent["body"]
              and "prompt_cache_key" not in sent["body"]
              and "store" not in sent["body"],
              "chat body has no Responses fields", list(sent["body"]))
        msgs = sent["body"].get("messages") or []
        check(msgs and msgs[0]["role"] == "system"
              and "OpenCode" in msgs[0]["content"]
              and "# Your Model" in msgs[0]["content"],
              "system message first with identity", msgs[:1])
        tools = sent["body"].get("tools") or []
        check(tools and all(t["type"] == "function"
              and t["function"]["strict"] is False for t in tools),
              "nested function tools", tools[:1])
        check(sent["body"].get("stream_options") ==
              {"include_usage": True},
              "stream_options", sent["body"].get("stream_options"))
    finally:
        free_router.stop()

    # curl fallback: fake curl, no sqrequest on PATH
    fakebin2 = os.path.join(tmp, "fakebin2")
    os.makedirs(fakebin2, exist_ok=True)
    with open(os.path.join(fakebin2, "curl"), "w") as f:
        f.write("#!/usr/bin/env python3\n"
                "import json, sys\n"
                "resp = json.dumps({'id': 'chatcmpl-r', 'object': "
                "'chat.completion', 'model': 'free-x', 'choices': "
                "[{'index': 0, 'message': {'role': 'assistant', "
                "'content': 'curl ok'}, 'finish_reason': 'stop'}]})\n"
                "sys.stdout.write('HTTP/1.1 200 OK\\r\\nContent-Type: "
                "application/json\\r\\n\\r\\n' + resp)\n")
    os.chmod(os.path.join(fakebin2, "curl"), 0o755)
    curl_router = Router({
        "HOME": tmp, "CXU_STORE": store_path,
        "OPENAIROUTER_TOKEN": "sekret",
        "PATH": fakebin2 + ":/usr/bin:/bin",
        "OPENCODE_SQREQUEST": os.path.join(tmp, "no-such-sqrequest"),
    })
    try:
        # ensure no sqrequest discoverable beside the binary or cwd
        if os.path.exists(os.path.join(HERE, "sqrequest")):
            check(False, "unexpected sqrequest beside binary")
        status, headers, body = curl_router.responses(
            occx_request(model="free:free-x"))
        if headers.get("x-openairouter-transport") == "curl":
            check("missing" in (headers.get("x-openairouter-fingerprint")
                                or ""),
                  "curl fallback fingerprint missing header", dict(headers))
            check("curl ok" in body, "free route via curl fallback", body)
        else:
            # a real sqrequest exists on this machine's PATH dirs we kept
            check(headers.get("x-openairouter-transport") == "sqrequest",
                  "transport is sqrequest or curl", dict(headers))
    finally:
        curl_router.stop()

    # --- config / tools subcommands ---
    out = subprocess.check_output(
        [BIN, "config", "--port", "8123", "--model", "relay:prov1/grp1/model-x"],
        env=dict(os.environ, HOME=tmp, CXU_STORE=store_path)).decode()
    check('base_url = "http://127.0.0.1:8123/v1"' in out
          and 'wire_api = "responses"' in out
          and "relay:prov1/grp1/model-x" in out,
          "config snippet", out)
    out = subprocess.check_output([BIN, "relays"],
                                  env=dict(os.environ, HOME=tmp,
                                           CXU_STORE=store_path)).decode()
    check("prov1" in out and "secret" not in out, "relays subcommand", out)


if __name__ == "__main__":
    sys.exit(main())
