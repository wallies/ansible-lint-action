"""Turn a tool's JSON report into static-check findings, one per line: `path:line:col: rule message`.

    python3 -I scripts/findings.py zizmor|gitleaks < tool-output.json
    python3 -I scripts/findings.py gitleaks-config < .gitleaks.toml

Exit 0 when there are no findings, 1 when there are, 2 when the input is not the JSON the tool
should have printed (a crash or a truncated run must never read as clean).
"""

import json
import os
import re
import sys

ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))


def rel(file):
    return os.path.relpath(os.path.join(ROOT, file), ROOT) if file else "."


def one_line(text):
    return " ".join(str(text).split())


def zizmor(findings):
    """zizmor --format json-v1: [{ident, desc, ignored, locations: [{symbolic, concrete}]}]"""
    if not isinstance(findings, list):
        raise ValueError("expected an array of findings")
    lines = []
    for f in findings:
        if f.get("ignored"):
            continue
        locations = f["locations"]
        primary = next((loc for loc in locations if loc.get("symbolic", {}).get("kind") == "Primary"), locations[0])
        local = primary["symbolic"]["key"].get("Local") or {}
        file = local.get("given_path") or local.get("verbatim_path")
        start = primary["concrete"]["location"]["start_point"]
        note = primary["symbolic"].get("annotation")
        desc = f["desc"] + (f": {note}" if note else "")
        lines.append(f"{rel(file)}:{start['row'] + 1}:{start['column'] + 1}: zizmor/{f['ident']} {one_line(desc)}")
    return lines


def gitleaks(leaks):
    """gitleaks --report-format json (values redacted): [{File, StartLine, StartColumn, RuleID, Description, Commit}]"""
    if not isinstance(leaks, list):
        raise ValueError("expected an array of leaks")
    lines = []
    for leak in leaks:
        commit = f" (commit {leak['Commit'][:12]})" if leak.get("Commit") else ""
        lines.append(
            f"{rel(leak['File'])}:{leak.get('StartLine') or 1}:{leak.get('StartColumn') or 1}: "
            f"gitleaks/{leak['RuleID']} {one_line(leak.get('Description', ''))}{commit}"
        )
    return lines


ALLOWLIST_KEYS = {"description", "targetRules", "condition", "paths", "regexes", "regexTarget", "stopwords", "commits"}


def gitleaks_config(text):
    """.gitleaks.toml: only `[extend] useDefault = true` and `[[allowlists]]` entries that name their
    rules and give a reason, one value per line."""
    problems = []
    table = None
    entry = None

    def finish_entry():
        if entry and "targetRules" not in entry["keys"]:
            problems.append((entry["line"], "an [[allowlists]] entry must name its rules in targetRules"))
        if entry and "description" not in entry["keys"]:
            problems.append((entry["line"], "an [[allowlists]] entry must give its reason in description"))

    for at, raw in enumerate(text.split("\n"), start=1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line in ("[extend]", "[[allowlists]]"):
            finish_entry()
            table = line
            entry = {"line": at, "keys": set()} if line == "[[allowlists]]" else None
            continue
        if line.startswith("["):
            problems.append((at, "only [extend] and [[allowlists]] tables are allowed"))
            continue
        # `key = value` split at the first `=`; a bare key is ASCII letters only.
        key, eq, value = line.partition("=")
        key, value = key.strip(), value.strip()
        if not eq or not re.fullmatch(r"[A-Za-z]+", key) or not value:
            problems.append((at, "expected a bare key = value on one line"))
            continue
        # A ''' or """ string left open runs onto the next lines, which this line-based guard cannot read.
        if value.count("'''") % 2 or value.count('"""') % 2:
            problems.append((at, "multi-line strings are not allowed"))
            continue
        if table == "[extend]":
            if key != "useDefault" or value != "true":
                problems.append((at, "[extend] may only set useDefault = true"))
        elif table == "[[allowlists]]":
            if key not in ALLOWLIST_KEYS:
                problems.append((at, f"{key} is not allowed in an [[allowlists]] entry"))
            if key == "targetRules" and not re.match(r'^\[\s*"[a-z0-9-]+"', value):
                problems.append((at, "targetRules must name at least one rule"))
            if value.startswith("[") and not re.sub(r"\s+#.*$", "", value).endswith("]"):
                problems.append((at, "arrays must close on the same line"))
            entry["keys"].add(key)
        else:
            problems.append((at, "keys must be inside [extend] or [[allowlists]]"))
    finish_entry()
    if not re.search(r"^\s*\[extend\]\s*$", text, re.M) or not re.search(r"^\s*useDefault\s*=\s*true\s*$", text, re.M):
        problems.append((1, "[extend] useDefault = true is required"))
    return [f".gitleaks.toml:{at}:1: gitleaks/config {message}" for at, message in problems]


FORMATTERS = {"zizmor": zizmor, "gitleaks": gitleaks, "gitleaks-config": gitleaks_config}


def main():
    tool = sys.argv[1] if len(sys.argv) > 1 else ""
    if tool not in FORMATTERS:
        print(f"findings.py: unknown tool '{tool}' (expected {', '.join(FORMATTERS)})", file=sys.stderr)
        return 2
    try:
        data = sys.stdin.read()
        lines = FORMATTERS[tool](data if tool == "gitleaks-config" else json.loads(data))
    except (ValueError, KeyError, TypeError, IndexError) as error:
        print(f"findings.py: cannot read {tool} output: {error}", file=sys.stderr)
        return 2
    for line in lines:
        print(line)
    return 1 if lines else 0


if __name__ == "__main__":
    sys.exit(main())
