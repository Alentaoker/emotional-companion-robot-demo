"""Interact with only the installed Xiaohe HAP via HDC's UI test service."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

BUNDLE = "com.alentaoker.xiaohe"
DEVICE_LAYOUT = "/data/local/tmp/xiaohe-acceptance.json"


def run(target, *args):
    hdc = Path(os.environ["DEVECO_SDK_HOME"]) / "default/openharmony/toolchains/hdc.exe"
    result = subprocess.run(
        [str(hdc), "-t", target, *args],
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
        timeout=15,
    )
    if "[Fail]" in result.stdout or "Error Code:" in result.stdout:
        raise RuntimeError(result.stdout.strip())
    return result.stdout


def widgets(node):
    if isinstance(node, list):
        for child in node:
            yield from widgets(child)
    elif isinstance(node, dict):
        if "attributes" in node:
            yield node["attributes"]
        yield from widgets(node.get("children", []))


def layout(target):
    with tempfile.TemporaryDirectory(prefix="xiaohe-ui-") as temp:
        output = Path(temp) / "layout.json"
        run(target, "shell", "uitest", "dumpLayout", "-b", BUNDLE, "-p", DEVICE_LAYOUT)
        run(target, "file", "recv", DEVICE_LAYOUT, str(output))
        return list(widgets(json.loads(output.read_text(encoding="utf-8-sig"))))


def coordinates(node):
    x1, y1, x2, y2 = map(int, re.findall(r"-?\d+", node.get("bounds", "")))
    if x1 >= x2 or y1 >= y2:
        raise ValueError(f"UI element is not visible: {node.get('bounds')}")
    return str((x1 + x2) // 2), str((y1 + y2) // 2)


def find(target, value):
    for _ in range(4):
        candidates = [
            node for node in layout(target)
            if value in (node.get("id"), node.get("key"), node.get("text"))
            and node.get("bounds") not in (None, "", "[0,0][0,0]")
        ]
        if len(candidates) == 1:
            return candidates[0]
        time.sleep(0.3)
    raise ValueError(f"Expected one visible {value!r}, found {len(candidates)}")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--target", required=True)
    cmd = cli.add_subparsers(dest="action", required=True)
    cmd.add_parser("list")
    for action in ["tap", "expect"]:
        cmd.add_parser(action).add_argument("value")
    typing = cmd.add_parser("type")
    typing.add_argument("field")
    typing.add_argument("text")
    shot = cmd.add_parser("shot")
    shot.add_argument("destination")
    args = cli.parse_args()
    if args.action == "list":
        for node in layout(args.target):
            identifier = node.get("key") or node.get("id")
            content = node.get("text", "")
            if identifier or content:
                print(f"{identifier or '-':30s} {node.get('bounds', ''):25s} {content}")
        return
    if args.action == "shot":
        remote = "/data/local/tmp/xiaohe-acceptance.png"
        output = Path(args.destination).resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        run(args.target, "shell", "uitest", "screenCap", "-p", remote)
        run(args.target, "file", "recv", remote, str(output))
        print(output)
        return
    if args.action == "type":
        point = coordinates(find(args.target, args.field))
        run(args.target, "shell", "uitest", "uiInput", "inputText", *point, args.text)
        return
    node = find(args.target, args.value)
    if args.action == "tap":
        run(args.target, "shell", "uitest", "uiInput", "click", *coordinates(node))
    else:
        print(f"PASS {args.value}")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
