#!/usr/bin/env python3
"""A stand-in for `sotto daemon` used by SottoKit's process tests: real stdio, real JSON-RPC framing."""
import json
import sys

PROMPT = {
    "kind": "prompt",
    "prompt": "<task>Make the hallway light reach a wall the sun never touches.</task>",
    "intent": {
        "outcome": "Bounce light into the hallway in the three.js scene.",
        "specifics": ["a wall the sun never touches"],
        "constraints": [],
        "avoid": [],
        "doneWhen": ["the far wall is lit"],
        "keep": [],
        "suggestions": [],
        "scope": "normal",
    },
    "terms": [{"term": "global illumination", "entryId": "graphics/global-illumination", "settles": "baked vs realtime"}],
    "fidelity": {"specificsPreserved": True, "untracedClaims": [], "ungroundedTerms": []},
    "profile": "claude/xml@1",
    "timings": {"totalMs": 12},
}


def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


while True:
    line = sys.stdin.readline()
    if not line:
        break
    msg = json.loads(line)
    mid, method, params = msg.get("id"), msg["method"], msg.get("params") or {}
    if method == "sotto.hello":
        send({"jsonrpc": "2.0", "id": mid, "result": {"version": "0.0.0-fake", "protocol": 1}})
    elif method == "compile.run":
        print("this line is not json-rpc", flush=True)
        for stage in ["context", "intent", "render", "done"]:
            send({"jsonrpc": "2.0", "method": "compile.progress", "params": {"requestId": params["requestId"], "stage": stage}})
        send({"jsonrpc": "2.0", "id": mid, "result": PROMPT})
    elif method == "test.echo":
        send({"jsonrpc": "2.0", "id": mid, "result": params})
    elif method == "test.crash":
        sys.stderr.write("fatal: simulated crash\n")
        sys.stderr.flush()
        sys.exit(3)
    else:
        send({"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": "Method not found: " + method}})
