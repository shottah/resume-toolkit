#!/usr/bin/env python3
"""Build the files career-ops reads from your source/ YAML.

  scripts/career-ops-data.py <source-dir> <out-dir> [--profile-only]

source/ stays the single source of truth: nothing here is edited by hand, and
the output is rebuilt on every run. Writes:

  <out-dir>/cv.md                 your facts, in career-ops's CV layout
  <out-dir>/config/cv-facts.json  fact-check exceptions and forbidden phrases
  <out-dir>/config/profile.yml    your name and contact details, plus the paper
                                  size when preferences.yaml sets `page_format`
                                  (letter, a4 or auto)

With --profile-only just profile.yml is written. career-ops checks facts
whenever it finds a cv.md, so the resume builder is given a folder without one.

cv-facts.json comes from an optional `career_ops:` block in
source/preferences.yaml (keys: allow_metrics, allow_facts, allow_swaps,
forbidden_phrases, warn_phrases). The rest of preferences.* is rules, not
facts, and is left out. YAML comments are left out too: a comment can hold a
rule ("never claim X") as easily as a fact, so a fact must be a real value to
count.

Needs PyYAML. Exits 3 when it is not installed, so callers can skip quietly.
"""

import json
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    sys.exit(3)

FACT_KEYS = ("allow_metrics", "allow_facts", "allow_swaps", "forbidden_phrases", "warn_phrases")
KNOWN = {"profile", "experience", "skills", "projects", "education", "preferences"}
MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()


def load(src: Path, stem: str):
    for ext in (".yaml", ".yml"):
        path = src / f"{stem}{ext}"
        if path.is_file():
            return yaml.safe_load(path.read_text(encoding="utf-8")) or {}
    return {}


def text(value) -> str:
    return " ".join(str(value or "").split())


def as_list(value) -> list:
    if value is None or value == "":
        return []
    return value if isinstance(value, list) else [value]


def when(value) -> str:
    """'2023-01' -> '2023-01 (Jan 2023)', so either way of writing the date is backed."""
    value = text(value)
    parts = value.split("-")
    if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit() and 1 <= int(parts[1]) <= 12:
        return f"{value} ({MONTHS[int(parts[1]) - 1]} {parts[0]})"
    return value


def build_cv(src: Path) -> str:
    profile, experience = load(src, "profile"), load(src, "experience")
    skills, projects, education = load(src, "skills"), load(src, "projects"), load(src, "education")

    name = profile.get("name") or {}
    full_name = text(f"{name.get('first', '')} {name.get('last', '')}") if isinstance(name, dict) else text(name)
    out = [f"# CV -- {full_name}", ""]
    for label, key, prefix in (
        ("Location", "location", ""), ("Email", "email", ""), ("Phone", "phone", ""),
        ("LinkedIn", "linkedin", "linkedin.com/"), ("Portfolio", "website", ""),
        ("GitHub", "github", "github.com/"),
    ):
        if text(profile.get(key)):
            out.append(f"**{label}:** {prefix}{text(profile[key])}")
    for move in as_list(profile.get("relocation")):
        if isinstance(move, dict) and text(move.get("place")):
            extra = "; ".join(text(move.get(k)) for k in ("when", "work_authorization") if text(move.get(k)))
            out.append(f"**Relocation:** {text(move['place'])}" + (f" ({extra})" if extra else ""))

    if text(profile.get("summary")):
        out += ["", "## Professional Summary", "", text(profile["summary"])]

    out += ["", "## Work Experience", ""]
    for role in as_list(experience.get("roles")):
        place = f" -- {text(role.get('location'))}" if text(role.get("location")) else ""
        out += [f"### {text(role.get('company'))}{place}", "", f"**{text(role.get('title'))}**",
                f"{when(role.get('start'))} - {when(role.get('end'))}", ""]
        if text(role.get("blurb")):
            out += [f"_{text(role['blurb'])}_", ""]
        out += [f"- {text(h)}" for h in as_list(role.get("highlights"))]
        if as_list(role.get("tags")):
            out += ["", "Tags: " + ", ".join(text(t) for t in as_list(role["tags"]))]
        out.append("")

    if as_list(projects.get("projects")):
        out += ["## Projects", ""]
        for project in as_list(projects["projects"]):
            head = f"- **{text(project.get('name'))}**"
            detail = ", ".join(text(project.get(k)) for k in ("role", "date") if text(project.get(k)))
            head += f" ({detail})" if detail else ""
            if text(project.get("description")):
                head += f" -- {text(project['description'])}"
            out.append(head)
            out += [f"  - {text(h)}" for h in as_list(project.get("highlights"))]
            if as_list(project.get("tags")):
                out.append("  - Tags: " + ", ".join(text(t) for t in as_list(project["tags"])))
        out.append("")

    if as_list(education.get("degrees")):
        out += ["## Education", ""]
        for degree in as_list(education["degrees"]):
            line = f"- {text(degree.get('degree'))}, {text(degree.get('institution'))}"
            years = " - ".join(text(degree.get(k)) for k in ("start", "end") if text(degree.get(k)))
            line += f" ({years})" if years else ""
            for label, key in (("GPA", "gpa"), ("Honors", "honors"), ("Coursework", "coursework")):
                items = ", ".join(text(i) for i in as_list(degree.get(key)))
                line += f"; {label}: {items}" if items else ""
            out.append(line)
        out.append("")

    if as_list(skills.get("categories")):
        out += ["## Skills", ""]
        for category in as_list(skills["categories"]):
            items = ", ".join(text(i) for i in as_list(category.get("items")))
            out.append(f"- **{text(category.get('name'))}:** {items}")
        out.append("")

    # Any other file in source/ (for example certifications.yaml) is more facts.
    others = sorted(p for p in src.iterdir()
                    if p.is_file() and p.suffix in (".yaml", ".yml") and p.stem not in KNOWN)
    for path in others:
        data = yaml.safe_load(path.read_text(encoding="utf-8"))
        if data:
            out += [f"## {path.stem.replace('-', ' ').replace('_', ' ').title()}", "",
                    yaml.safe_dump(data, allow_unicode=True, sort_keys=False, width=1000).strip(), ""]
    return "\n".join(out).rstrip() + "\n"


def build_facts(src: Path) -> dict:
    block = load(src, "preferences").get("career_ops") or {}
    block = block if isinstance(block, dict) else {}
    return {key: [text(v) for v in as_list(block.get(key))] for key in FACT_KEYS}


def build_profile(src: Path) -> dict:
    profile = load(src, "profile")
    name = profile.get("name") or {}
    full_name = text(f"{name.get('first', '')} {name.get('last', '')}") if isinstance(name, dict) else text(name)
    candidate = {"full_name": full_name}
    for key, source_key, prefix in (
        ("email", "email", ""), ("phone", "phone", ""), ("location", "location", ""),
        ("linkedin", "linkedin", "linkedin.com/"), ("portfolio_url", "website", ""),
        ("github", "github", "github.com/"),
    ):
        if text(profile.get(source_key)):
            candidate[key] = prefix + text(profile[source_key])
    out = {"candidate": candidate, "cv": {"output_format": "latex"}}
    page_format = text(load(src, "preferences").get("page_format")).lower()
    if page_format in ("letter", "a4", "auto"):
        out["page_format"] = page_format
    return out


def main() -> int:
    profile_only = "--profile-only" in sys.argv
    sys.argv = [a for a in sys.argv if a != "--profile-only"]
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    src, out = Path(sys.argv[1]), Path(sys.argv[2])
    if not src.is_dir():
        print(f"error: source folder not found: {src}", file=sys.stderr)
        return 2
    (out / "config").mkdir(parents=True, exist_ok=True)
    (out / "config" / "profile.yml").write_text(
        yaml.safe_dump(build_profile(src), allow_unicode=True, sort_keys=False), encoding="utf-8")
    if profile_only:
        return 0
    (out / "cv.md").write_text(build_cv(src), encoding="utf-8")
    (out / "config" / "cv-facts.json").write_text(json.dumps(build_facts(src), indent=2) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
