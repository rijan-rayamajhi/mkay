#!/usr/bin/env python3
"""Keeps the changelog in one place: CHANGELOG.md.

Tools/changelog.py          makes docs/changelog.html from it
Tools/changelog.py 1.2.0    prints the notes for one version, for a GitHub release
Tools/changelog.py --check  fails unless the newest entry is the version being built, and the page is up to date
"""
import datetime, html, pathlib, re, sys

root = pathlib.Path(__file__).resolve().parent.parent
text = (root / "CHANGELOG.md").read_text()
page = root / "docs/changelog.html"

# [(version, date or None, notes)], newest first
parts = re.split(r"^## (.+)$", text, flags=re.M)[1:]
entries = []
for heading, notes in zip(parts[::2], parts[1::2]):
    found = re.fullmatch(r"(\d+\.\d+\.\d+) \((\d{4}-\d\d-\d\d)\)", heading.strip())
    if not found and heading.strip() != "Unreleased":
        sys.exit(f"CHANGELOG.md: “## {heading}” should look like “## 1.2.0 (2026-12-29)” or “## Unreleased”")
    entries.append((found[1], found[2], notes.strip()) if found else ("Unreleased", None, notes.strip()))


def inline(line):
    line = html.escape(line, quote=False)
    line = re.sub(r"`(.+?)`", r"<code>\1</code>", line)
    line = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", line)
    return re.sub(r"\[(.+?)\]\((https://[^)\s\"]+)\)", r'<a href="\2">\1</a>', line)


def body(notes):
    out, items = [], []
    def close():
        if items:
            out.append("<ul>\n" + "\n".join(f"          <li>{inline(item)}</li>" for item in items) + "\n        </ul>")
            items.clear()
    for line in notes.splitlines():
        if line.startswith("- "): items.append(line[2:]); continue
        close()
        if line.startswith("### "): out.append(f"<h3>{inline(line[4:])}</h3>")
        elif line.strip(): out.append(f"<p>{inline(line)}</p>")
    close()
    return "\n        ".join(out)


def render():
    sections = []
    for version, date, notes in entries:
        if not date: continue  # not out yet
        day = datetime.date.fromisoformat(date)
        sections.append(f"""    <article id="v{version}">
      <div class="when"><h2><a href="#v{version}">{version}</a></h2><time datetime="{date}">{day:%B} {day.day}, {day.year}</time></div>
      <div class="notes">
        {body(notes)}
      </div>
    </article>""")
    return (root / "Tools/changelog.html").read_text().replace("<!-- entries -->", "\n".join(sections))


if len(sys.argv) < 2:
    page.write_text(render())
    print(f"docs/changelog.html: {sum(1 for e in entries if e[1])} versions")
elif sys.argv[1] == "--check":
    project = (root / "Mkay.xcodeproj/project.pbxproj").read_text()
    building = set(re.findall(r"MARKETING_VERSION = ([\d.]+);", project))
    if building != {entries[0][0]} or not entries[0][2]:
        sys.exit(f"CHANGELOG.md starts with {entries[0][0]}, but the project is version {', '.join(sorted(building))}. Write the entry first.")
    if not page.exists() or page.read_text() != render():
        sys.exit("docs/changelog.html is out of date. Run Tools/changelog.py.")
else:
    notes = [e[2] for e in entries if e[0] == sys.argv[1]]
    print(notes[0] if notes else sys.exit(f"No entry for {sys.argv[1]}"))
