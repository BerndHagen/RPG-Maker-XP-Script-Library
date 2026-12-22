"""Creates the GitHub releases of the script library.

  release.py                  publishes the script changes since the last release
  release.py --dry-run        only prints the version, files and notes
  release.py --render v1.0.1  prints the notes of an existing release

The text of a release is read from .github/release-notes/<version>.md. If that
file does not exist, it is generated from the README and the commit messages.
Installation and download details are always added from the README.
"""
import os
import re
import subprocess
import sys
import tempfile

TITLE = "RPG Maker XP Script Library"
URL = "https://github.com/BerndHagen/RPG-Maker-XP-Script-Library"
SUFFIX = "-scripts"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def git(*args):
    return subprocess.run(("git", "-c", "core.quotepath=off") + args, cwd=ROOT, check=True,
                          capture_output=True, encoding="utf-8").stdout


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as file:
        return file.read()


def version_key(version):
    return [int(part) for part in version[1:].split(".")]


def released_versions():
    """Returns all released versions, oldest first."""
    tags = git("tag", "-l", "v*" + SUFFIX).split()
    versions = [tag[:-len(SUFFIX)] for tag in tags]
    return sorted((v for v in versions if re.fullmatch(r"v\d+\.\d+\.\d+", v)), key=version_key)


def scripts_at(ref):
    return [p for p in git("ls-tree", "-r", "--name-only", ref).splitlines() if p.endswith(".rb")]


def script_changes(base, head):
    """Returns {path: "added", "updated" or "removed"}; without base, all scripts are new."""
    new = scripts_at(head)
    if base is None:
        return {path: "added" for path in new}
    changes = {}
    for line in git("diff", "--no-renames", "--name-status", base, head, "--", "*.rb").splitlines():
        status, path = line.split("\t")
        changes[path] = {"A": "added", "D": "removed"}.get(status, "updated")
    return changes


def next_version(last, changes):
    """A new script folder raises the minor version, any other change the patch version."""
    if last is None:
        return "v1.0.0"
    major, minor, patch = version_key(last)
    known = {path.split("/")[0] for path in scripts_at(last + SUFFIX)}
    if any(s == "added" and p.split("/")[0] not in known for p, s in changes.items()):
        return f"v{major}.{minor + 1}.0"
    return f"v{major}.{minor}.{patch + 1}"


def normalize(name):
    return re.sub(r"[^a-z0-9]", "", name.lower())


def system_info(folder, readme):
    """Returns the name and the first sentence of the README section of a script folder."""
    name = re.sub(r"^\d+-", "", folder)
    for heading, text in re.findall(r"^## (.+)\n+(.+)", readme, re.M):
        heading = heading.strip("* ")
        if normalize(heading) == normalize(name):
            return heading, re.split(r"(?<=\.)\s", text.strip())[0]
    return name.replace("-", " "), ""


def generated_notes(changes, base, head, readme):
    folders = {}
    for path, status in changes.items():
        folders.setdefault(path.split("/")[0], []).append(status)
    known = {path.split("/")[0] for path in scripts_at(base)} if base else set()
    remaining = {path.split("/")[0] for path in scripts_at(head)}
    sections = {"New scripts": [], "Improvements": [], "Removed": []}
    names = []
    for folder in folders:
        name, description = system_info(folder, readme)
        names.append(name)
        if folder not in remaining:
            sections["Removed"].append(f"- **{name}**")
        elif folder not in known:
            sections["New scripts"].append(f"- **{name}:** {description}" if description else f"- **{name}**")
        else:
            subjects = git("log", "--no-merges", "--reverse", "--format=%s", f"{base}..{head}",
                           "--", folder + "/*.rb").splitlines()
            texts = [s[:1].upper() + s[1:].rstrip(".") + "." for s in dict.fromkeys(subjects)]
            sections["Improvements"].append(f"- **{name}:** {' '.join(texts)}")
    listed = names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]
    verb = "adds" if sections["New scripts"] and not sections["Improvements"] + sections["Removed"] \
        else "covers"
    parts = [f"This release {verb} the {listed}."]
    for title, lines in sections.items():
        if lines:
            parts.append(f"## {title}\n\n" + "\n".join(lines))
    return "\n\n".join(parts)


def installation(path, readme):
    """Reads from the script tables of the README how a script is installed."""
    name, folder = os.path.basename(path), path.split("/")[0]
    kind = None
    for line in readme.splitlines():
        if line.startswith("| Script |"):
            kind = "replace" if "Replaces" in line else "insert"
        elif line.startswith(f"| `{name}` |") and f"`{folder}`" in line:
            entry = line.split("|")[2].strip()
            if kind == "replace":
                return f"Replaces the default script `{entry}`"
            return f"New entry `{entry}` above `Main`"
    return f"See the [README]({URL}#readme)"


def release_notes(version, base, head):
    readme = read("README.md")
    changes = script_changes(base, head)
    notes = f".github/release-notes/{version}.md"
    if os.path.isfile(os.path.join(ROOT, notes)):
        text = read(notes).strip()
    else:
        text = generated_notes(changes, base, head, readme)
    rows = [f"| `{os.path.basename(p)}` | {system_info(p.split('/')[0], readme)[0]} | {installation(p, readme)} |"
            for p, s in changes.items() if s != "removed"]
    return f"""{text}

## Download and install

| File | System | Installation |
| --- | --- | --- |
{chr(10).join(rows)}

Open the Script Editor of RPG Maker XP with **F11** and copy the content of each file as described in the table. The [installation guide]({URL}#adding-scripts-to-your-project) explains every step. The files above are the scripts that are new or changed in this release; **Source code (zip)** contains the complete library.

[Documentation]({URL}#readme) · [Report a problem]({URL}/issues) · [Discussions]({URL}/discussions) · [MIT License]({URL}/blob/main/LICENSE)
"""


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    versions = released_versions()
    if "--render" in sys.argv:
        version = sys.argv[sys.argv.index("--render") + 1]
        index = versions.index(version)
        base = versions[index - 1] + SUFFIX if index > 0 else None
        print(release_notes(version, base, version + SUFFIX), end="")
        return
    last = versions[-1] if versions else None
    base = last + SUFFIX if last else None
    changes = script_changes(base, "HEAD")
    files = [path for path, status in changes.items() if status != "removed"]
    if not files:
        print("No new or changed scripts. Skipping release.")
        return
    version = next_version(last, changes)
    notes = release_notes(version, base, "HEAD")
    print(f"{TITLE} {version[1:]}\n\n" + "\n".join(files) + "\n\n" + notes, flush=True)
    if "--dry-run" in sys.argv:
        return
    with tempfile.NamedTemporaryFile("w", suffix=".md", encoding="utf-8", delete=False) as file:
        file.write(notes)
    subprocess.run(["gh", "release", "create", version + SUFFIX, *files, "--target", git("rev-parse", "HEAD").strip(),
                    "--title", f"{TITLE} {version[1:]}", "--notes-file", file.name, "--latest"], cwd=ROOT, check=True)


if __name__ == "__main__":
    main()
