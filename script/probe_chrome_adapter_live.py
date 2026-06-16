#!/usr/bin/env python3
import argparse
import json
import socket
import struct
import subprocess
import sys
import time


def frame(payload):
    body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
    return struct.pack("<I", len(body)) + body


def read_exact(connection, length):
    chunks = []
    remaining = length
    while remaining > 0:
        chunk = connection.recv(remaining)
        if not chunk:
            raise RuntimeError("connection closed while reading native frame")
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


def read_frame(connection):
    length_data = read_exact(connection, 4)
    length = struct.unpack("<I", length_data)[0]
    if length <= 0:
        raise RuntimeError("invalid native frame length")
    return json.loads(read_exact(connection, length).decode("utf-8"))


def send_frame(connection, payload):
    connection.sendall(frame(payload))


def port_busy(port):
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        probe.settimeout(0.25)
        return probe.connect_ex(("127.0.0.1", port)) == 0


def quit_whisperbubble():
    subprocess.run(
        ["osascript", "-e", 'tell application "WhisperBubble" to quit'],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=5,
        check=False,
    )


def wait_for_free_port(port, timeout):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if not port_busy(port):
            return True
        time.sleep(0.25)
    return False


def wait_until_bindable(port, timeout):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
                probe.bind(("127.0.0.1", port))
            if socket.has_ipv6:
                with socket.socket(socket.AF_INET6, socket.SOCK_STREAM) as probe6:
                    probe6.bind(("::", port))
            return True
        except OSError:
            time.sleep(0.25)
    return False


def start_whisperbubble():
    subprocess.run(
        ["open", "-a", "WhisperBubble"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )


def request(connection, payload, timeout):
    connection.settimeout(timeout)
    send_frame(connection, payload)
    while True:
        response = read_frame(connection)
        if response.get("id") == payload["id"]:
            return response


def node_text(node):
    return " ".join(
        str(node.get(key, "")).strip()
        for key in ("aria_label", "label_text", "placeholder", "title", "text", "value", "stable_key")
        if str(node.get(key, "")).strip()
    ).lower()


def find_node(nodes, label):
    needle = label.strip().lower()
    for node in nodes:
        if needle in node_text(node):
            return node
    return None


def action_for_set_value(node, value):
    return {
        "action": "set_value",
        "text": value,
        "value": value,
        "stable_key": node.get("stable_key", ""),
        "dom_path": node.get("dom_path", ""),
        "iframe_path": node.get("iframe_path", ""),
        "frame_id": node.get("frame_id", 0),
    }


def summarize_nodes(nodes, limit=8):
    rows = []
    for node in nodes[:limit]:
        name = next(
            (
                str(node.get(key, "")).strip()
                for key in ("aria_label", "label_text", "placeholder", "text", "stable_key")
                if str(node.get(key, "")).strip()
            ),
            "(unnamed)",
        )
        frame_name = node.get("iframe_path") or "top"
        rows.append(f"- {node.get('role', '')}/{node.get('tag', '')}: {name} [{frame_name}]")
    return "\n".join(rows)


def main():
    parser = argparse.ArgumentParser(
        description="Temporarily stand in for the WhisperBubble app bridge and smoke-test the installed Chrome adapter."
    )
    parser.add_argument("--port", type=int, default=17654)
    parser.add_argument("--timeout", type=float, default=20)
    parser.add_argument("--take-over-port", action="store_true", help="Quit WhisperBubble if it is occupying the bridge port.")
    parser.add_argument("--no-restart-app", action="store_true", help="Leave WhisperBubble stopped after the probe.")
    parser.add_argument("--expect-url-contains", default="")
    parser.add_argument("--set-value", action="append", default=[], metavar="LABEL=VALUE")
    args = parser.parse_args()

    stopped_app = False
    if port_busy(args.port):
        if not args.take_over_port:
            print(
                f"Bridge port {args.port} is busy. Re-run with --take-over-port to temporarily quit WhisperBubble.",
                file=sys.stderr,
            )
            return 2
        quit_whisperbubble()
        stopped_app = True
        if not wait_for_free_port(args.port, args.timeout):
            print(f"Bridge port {args.port} stayed busy after asking WhisperBubble to quit.", file=sys.stderr)
            return 2

    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as server:
            server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            server.bind(("127.0.0.1", args.port))
            server.listen(1)
            server.settimeout(args.timeout)
            print(f"Waiting for Chrome native host on 127.0.0.1:{args.port}...")
            connection, address = server.accept()
            with connection:
                print(f"Connected from {address[0]}:{address[1]}")
                active = request(connection, {"id": "probe-active", "type": "active_tab"}, args.timeout)
                tabs = active.get("tabs") or []
                if not tabs:
                    print("No active Chrome tab returned.", file=sys.stderr)
                    return 1
                tab = tabs[0]
                print(f"Active tab: {tab.get('title', '')} {tab.get('url', '')}")
                if args.expect_url_contains and args.expect_url_contains not in tab.get("url", ""):
                    print(f"Active tab URL did not contain {args.expect_url_contains!r}.", file=sys.stderr)
                    return 1

                observed = request(connection, {"id": "probe-observe-1", "type": "observe_tab"}, args.timeout)
                snapshot = observed.get("snapshot") or {}
                nodes = snapshot.get("nodes") or []
                print(f"Observed {len(nodes)} DOM nodes")
                if nodes:
                    print(summarize_nodes(nodes))

                for index, assignment in enumerate(args.set_value, start=1):
                    if "=" not in assignment:
                        print(f"Invalid --set-value assignment: {assignment}", file=sys.stderr)
                        return 2
                    label, value = assignment.split("=", 1)
                    node = find_node(nodes, label)
                    if not node:
                        print(f"No DOM node matched label {label!r}.", file=sys.stderr)
                        return 1
                    response = request(
                        connection,
                        {
                            "id": f"probe-action-{index}",
                            "type": "execute_actions",
                            "actions": [action_for_set_value(node, value)],
                        },
                        args.timeout,
                    )
                    results = (response.get("result") or {}).get("results") or []
                    if not results or not results[0].get("succeeded"):
                        print(f"DOM action failed for {label!r}: {results}", file=sys.stderr)
                        return 1
                    print(f"Set {label!r} through DOM action")

                if args.set_value:
                    observed = request(connection, {"id": "probe-observe-2", "type": "observe_tab"}, args.timeout)
                    nodes = (observed.get("snapshot") or {}).get("nodes") or []
                    for assignment in args.set_value:
                        label, value = assignment.split("=", 1)
                        node = find_node(nodes, label)
                        if not node or value not in str(node.get("value", "")):
                            print(f"Value verification failed for {label!r}.", file=sys.stderr)
                            return 1
                    print("Verified DOM values after actions")
    finally:
        if stopped_app and not args.no_restart_app:
            wait_until_bindable(args.port, 8)
            start_whisperbubble()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
