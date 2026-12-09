#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Federico Battistella — A.R. AUTO Ricambi (arautoricambi.com)
#
# Idempotently injects or rolls back the LOGGING Loader inside a cluster's
# stock /etc/common/SerialNumber.qml without shipping any vendor-owned QML file.
#
# Usage:
#   ./patch_serial_number.sh apply    <path/to/SerialNumber.qml>
#   ./patch_serial_number.sh rollback <path/to/SerialNumber.qml>
set -euo pipefail

ACTION="${1:-}"
TARGET="${2:-}"

if [ -z "$ACTION" ] || [ -z "$TARGET" ]; then
    echo "Usage: $0 {apply|rollback} <path/to/SerialNumber.qml>" >&2
    exit 1
fi

if [ ! -f "$TARGET" ]; then
    echo "ERROR: Target file not found: $TARGET" >&2
    exit 1
fi

BACKUP="${TARGET}.bak-stock"

case "$ACTION" in
    apply)
        if grep -q "mLoggingBootstrapLoaderId" "$TARGET"; then
            echo "Already patched: $TARGET (no changes made)"
            exit 0
        fi
        if [ ! -f "$BACKUP" ]; then
            cp -p "$TARGET" "$BACKUP"
            echo "Created stock backup: $BACKUP"
        fi
        python3 - "$TARGET" <<'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")

# Find the closing brace of the top-level QML Item by tracking brace depth
# outside string literals and comments.
depth = 0
in_str = None
in_line_comment = False
in_block_comment = False
root_close_idx = -1
i = 0
n = len(txt)

while i < n:
    ch = txt[i]
    nxt = txt[i + 1] if i + 1 < n else ""
    if in_line_comment:
        if ch == "\n":
            in_line_comment = False
    elif in_block_comment:
        if ch == "*" and nxt == "/":
            in_block_comment = False
            i += 1
    elif in_str:
        if ch == "\\":
            i += 1
        elif ch == in_str:
            in_str = None
    else:
        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 1
        elif ch == "/" and nxt == "*":
            in_block_comment = True
            i += 1
        elif ch in ('"', "'"):
            in_str = ch
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                root_close_idx = i
                break
    i += 1

if root_close_idx == -1:
    sys.stderr.write(f"ERROR: Could not locate top-level QML closing '}}' in {p}\n")
    sys.exit(1)

snippet = """    // BEGIN JLY_LOGGING_LOADER
    // Isolated Loader for custom LOGGING telemetry style (safe fallback on error)
    Loader {
        id: mLoggingBootstrapLoaderId
        asynchronous: false
        source: "file:///etc/logging/LoggingBootstrap.qml"
        onStatusChanged: {
            if (status === Loader.Error) {
                console.log("[Logging] bootstrap load error - continuing with stock cluster UI");
            }
        }
    }
    // END JLY_LOGGING_LOADER
"""

prefix = txt[:root_close_idx].rstrip("\n")
new_txt = prefix + "\n\n" + snippet + txt[root_close_idx:]
p.write_text(new_txt, encoding="utf-8")
print(f"Patched {p} successfully.")
PYEOF
        ;;
    rollback)
        if [ -f "$BACKUP" ]; then
            cp -p "$BACKUP" "$TARGET"
            rm -f "$BACKUP"
            echo "Restored stock backup into $TARGET"
        elif grep -q "mLoggingBootstrapLoaderId" "$TARGET"; then
            python3 - "$TARGET" <<'PYEOF'
import re
import sys
from pathlib import Path

p = Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")

# Preferred removal: exact marker block
marked_re = re.compile(
    r'\n+[ \t]*// BEGIN JLY_LOGGING_LOADER\n[\s\S]*?// END JLY_LOGGING_LOADER[ \t]*\n?',
)
if marked_re.search(txt):
    new_txt = marked_re.sub("\n", txt, count=1)
    p.write_text(new_txt, encoding="utf-8")
    print(f"Removed marked Loader block from {p}")
    sys.exit(0)

# Fallback for un-marked patches: locate Loader { ... id: mLoggingBootstrapLoaderId ... }
# and strip using balanced-brace counting.
id_match = re.search(r'id\s*:\s*mLoggingBootstrapLoaderId\b', txt)
if not id_match:
    sys.stderr.write(f"ERROR: Could not find mLoggingBootstrapLoaderId in {p}\n")
    sys.exit(1)

loader_start = txt.rfind("Loader", 0, id_match.start())
if loader_start == -1:
    sys.stderr.write(f"ERROR: Could not find enclosing Loader block in {p}\n")
    sys.exit(1)

# Include optional leading comment line & indentation
line_start = txt.rfind("\n", 0, loader_start)
block_start = line_start + 1 if line_start != -1 else 0
prev_line_end = line_start
if prev_line_end > 0:
    prev_line_start = txt.rfind("\n", 0, prev_line_end) + 1
    prev_line = txt[prev_line_start:prev_line_end]
    if "Isolated Loader for custom LOGGING" in prev_line:
        block_start = prev_line_start

brace_open = txt.find("{", loader_start)
if brace_open == -1:
    sys.stderr.write(f"ERROR: Malformed Loader block in {p}\n")
    sys.exit(1)

depth = 0
in_str = None
i = brace_open
n = len(txt)
block_end = -1
while i < n:
    ch = txt[i]
    if in_str:
        if ch == "\\":
            i += 1
        elif ch == in_str:
            in_str = None
    else:
        if ch in ('"', "'"):
            in_str = ch
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                block_end = i + 1
                break
    i += 1

if block_end == -1:
    sys.stderr.write(f"ERROR: Unbalanced braces in Loader block of {p}\n")
    sys.exit(1)

while block_end < n and txt[block_end] in " \t":
    block_end += 1
if block_end < n and txt[block_end] == "\n":
    block_end += 1

new_txt = txt[:block_start].rstrip("\n") + "\n" + txt[block_end:]
p.write_text(new_txt, encoding="utf-8")
print(f"Removed Loader block from {p}")
PYEOF
        else
            echo "Already clean: $TARGET (no patch or backup present)"
        fi
        ;;
    *)
        echo "ERROR: Unknown action '$ACTION'. Use 'apply' or 'rollback'." >&2
        exit 1
        ;;
esac
