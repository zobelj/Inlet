#!/usr/bin/env python3
"""Prints one version's section of CHANGELOG.md, as Markdown or (--html) HTML.

    scripts/release-notes.py 0.1.0 [--html]
"""
import html
import re
import sys
from pathlib import Path

def section(version: str) -> list[str]:
    lines = (Path(__file__).parent.parent / "CHANGELOG.md").read_text().splitlines()
    out, inside = [], False
    for line in lines:
        if line.startswith("## "):
            if inside:
                break
            inside = line[3:].strip() == version
            continue
        if inside:
            out.append(line)
    if not inside and not out:
        sys.exit(f"CHANGELOG.md has no section for {version}")
    return [l for l in out if l.strip()] or ["Bug fixes and improvements."]

def inline(text: str) -> str:
    text = html.escape(text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    return re.sub(r"`(.+?)`", r"<code>\1</code>", text)

def to_html(lines: list[str]) -> str:
    parts, in_list = [], False
    for line in lines:
        if line.startswith(("- ", "* ")):
            if not in_list:
                parts.append("<ul>"); in_list = True
            parts.append(f"<li>{inline(line[2:])}</li>")
            continue
        if in_list:
            parts.append("</ul>"); in_list = False
        if line.startswith("### "):
            parts.append(f"<h3>{inline(line[4:])}</h3>")
        else:
            parts.append(f"<p>{inline(line)}</p>")
    if in_list:
        parts.append("</ul>")
    return "\n".join(parts)

if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    lines = section(sys.argv[1])
    print(to_html(lines) if "--html" in sys.argv else "\n".join(lines))
