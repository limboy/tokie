#!/usr/bin/env python3
"""Appcast, build-number, and release-notes generator for Tokie Sparkle updates."""

from __future__ import annotations

import argparse
import email.utils
import html
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from xml.sax.saxutils import escape as xml_escape
from xml.sax.saxutils import quoteattr

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"

SEMVER_RE = re.compile(
    r"^v?(?P<major>0|[1-9]\d*)\.(?P<minor>0|[1-9]\d*)\.(?P<patch>0|[1-9]\d*)"
    r"(?:-(?P<pre>[0-9A-Za-z.-]+))?$"
)
PRERELEASE_NUM_RE = re.compile(r"^(alpha|beta|rc)\.?(\d+)?$", re.IGNORECASE)
RELEASE_SECTION_RE = re.compile(
    r'<section\s+class="release"\s+data-sparkle-version="([^"]+)"[^>]*>.*?</section>',
    re.DOTALL,
)


def strip_v(version: str) -> str:
    return version[1:] if version.startswith("v") else version


def compute_build_number(version: str) -> int:
    """Map semver (with optional leading 'v') to a strictly monotonic integer > 1."""
    m = SEMVER_RE.match(version.strip())
    if not m:
        raise ValueError(f"Invalid semantic version: {version!r}")

    major = int(m.group("major"))
    minor = int(m.group("minor"))
    patch = int(m.group("patch"))
    if minor >= 1000 or patch >= 1000:
        raise ValueError(f"Minor and patch versions must be < 1000: {version!r}")

    base = (major * 1_000_000 + minor * 1_000 + patch) * 100
    pre = m.group("pre")
    if not pre:
        return base + 99

    first = pre.split(".")[0]
    num = 0
    for part in pre.split("."):
        if part.isdigit():
            num = int(part)
            break

    pm = PRERELEASE_NUM_RE.match(pre)
    if pm:
        tag = pm.group(1).lower()
        if pm.group(2) is not None:
            num = int(pm.group(2))
        offsets = {"alpha": 10, "beta": 30, "rc": 60}
        offset = offsets[tag] + min(num, 19)
    else:
        lowered = first.lower()
        if lowered == "alpha":
            offset = 10 + min(num, 19)
        elif lowered == "beta":
            offset = 30 + min(num, 19)
        elif lowered == "rc":
            offset = 60 + min(num, 19)
        else:
            offset = 1 + min(num, 8)

    offset = max(2 if base == 0 else 1, min(98, offset))
    return base + offset


def extract_changelog_section(changelog_text: str, version: str) -> str | None:
    """Extract the section matching `version` from a CHANGELOG.md file."""
    clean_ver = strip_v(version.strip())
    heading_re = re.compile(
        r"^##\s+\[?v?" + re.escape(clean_ver) + r"\]?(?:\s*[-–—(\s].*)?$"
    )
    lines = changelog_text.splitlines()
    start_idx: int | None = None
    for idx, line in enumerate(lines):
        if heading_re.match(line.strip()):
            start_idx = idx + 1
            break
    if start_idx is None:
        return None

    collected: list[str] = []
    for line in lines[start_idx:]:
        if re.match(r"^##\s+", line):
            break
        collected.append(line)

    body = "\n".join(collected).strip()
    return body or None


def collect_git_notes(prev_tag: str | None, repo_root: Path | None = None) -> str:
    """Return bulleted commit subjects since `prev_tag`, or all reachable commits if empty."""
    rev_range = f"{prev_tag}..HEAD" if prev_tag else "HEAD"
    cmd = ["git", "log", rev_range, "--no-merges", "--pretty=format:%s"]
    res = subprocess.run(
        cmd,
        cwd=str(repo_root) if repo_root else None,
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        return "- Maintenance and stability improvements."
    subjects = [line.strip() for line in res.stdout.splitlines() if line.strip()]
    if not subjects:
        return "- Maintenance and stability improvements."
    return "\n".join(f"- {s}" for s in subjects)


def resolve_release_notes(
    version: str,
    notes_file: Path | None = None,
    changelog_path: Path | None = None,
    prev_tag: str | None = None,
    repo_root: Path | None = None,
) -> str:
    if notes_file and notes_file.is_file():
        content = notes_file.read_text(encoding="utf-8").strip()
        if content:
            return content

    if changelog_path and changelog_path.is_file():
        section = extract_changelog_section(
            changelog_path.read_text(encoding="utf-8"), version
        )
        if section:
            return section

    return collect_git_notes(prev_tag, repo_root=repo_root)


def _format_inline_markdown(text: str) -> str:
    """Escape HTML and format inline code, links, bold, and italic spans."""
    placeholders: dict[str, str] = {}

    def stash(html_fragment: str) -> str:
        token = f"\x00TOK{len(placeholders)}\x00"
        placeholders[token] = html_fragment
        return token

    def replace_code(match: re.Match[str]) -> str:
        code = html.escape(match.group(1), quote=True)
        return stash(f"<code>{code}</code>")

    def replace_link(match: re.Match[str]) -> str:
        label = _format_emphasis(html.escape(match.group(1), quote=True))
        url = match.group(2).strip()
        if not re.match(r"^https?://", url, re.IGNORECASE):
            return label
        safe_url = html.escape(url, quote=True)
        return stash(f'<a href="{safe_url}">{label}</a>')

    working = re.sub(r"`([^`]+)`", replace_code, text)
    working = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", replace_link, working)
    escaped = html.escape(working, quote=True)
    formatted = _format_emphasis(escaped)

    for token, fragment in reversed(list(placeholders.items())):
        formatted = formatted.replace(token, fragment)
    return formatted


def _format_emphasis(escaped_text: str) -> str:
    out = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", escaped_text)
    out = re.sub(r"__([^_]+)__", r"<strong>\1</strong>", out)
    out = re.sub(r"(?<!\*)\*([^*]+)\*(?!\*)", r"<em>\1</em>", out)
    return out


def markdown_to_html(markdown_text: str) -> str:
    """Convert common release-note Markdown into clean, escaped semantic HTML."""
    lines = markdown_text.splitlines()
    blocks: list[str] = []
    paragraph_lines: list[str] = []
    list_type: str | None = None
    list_items: list[str] = []

    def flush_paragraph() -> None:
        if paragraph_lines:
            joined = " ".join(line.strip() for line in paragraph_lines)
            blocks.append(f"<p>{_format_inline_markdown(joined)}</p>")
            paragraph_lines.clear()

    def flush_list() -> None:
        nonlocal list_type
        if list_items and list_type:
            items_html = "".join(f"<li>{item}</li>" for item in list_items)
            blocks.append(f"<{list_type}>{items_html}</{list_type}>")
            list_items.clear()
        list_type = None

    for raw_line in lines:
        line = raw_line.rstrip()
        stripped = line.strip()

        if not stripped:
            flush_paragraph()
            flush_list()
            continue

        heading_match = re.match(r"^(#{1,4})\s+(.+)$", stripped)
        if heading_match:
            flush_paragraph()
            flush_list()
            level = min(len(heading_match.group(1)) + 1, 5)
            blocks.append(
                f"<h{level}>{_format_inline_markdown(heading_match.group(2).strip())}</h{level}>"
            )
            continue

        ul_match = re.match(r"^[-*+]\s+(.+)$", stripped)
        if ul_match:
            flush_paragraph()
            if list_type not in (None, "ul"):
                flush_list()
            list_type = "ul"
            list_items.append(_format_inline_markdown(ul_match.group(1).strip()))
            continue

        ol_match = re.match(r"^\d+\.\s+(.+)$", stripped)
        if ol_match:
            flush_paragraph()
            if list_type not in (None, "ol"):
                flush_list()
            list_type = "ol"
            list_items.append(_format_inline_markdown(ol_match.group(1).strip()))
            continue

        flush_list()
        paragraph_lines.append(stripped)

    flush_paragraph()
    flush_list()

    if not blocks:
        return "<p>Maintenance and stability improvements.</p>"
    return "\n".join(blocks)


def build_release_section(version: str, build: str, notes_markdown: str) -> str:
    clean_ver = html.escape(strip_v(version.strip()), quote=True)
    safe_build = html.escape(str(build).strip(), quote=True)
    body_html = markdown_to_html(notes_markdown)
    return (
        f'<section class="release" data-sparkle-version="{safe_build}">\n'
        f'<h2 class="release-version">Version {clean_ver}</h2>\n'
        f"{body_html}\n"
        f"</section>"
    )


def wrap_release_notes_document(sections: list[str]) -> str:
    joined_sections = "\n".join(sections)
    return (
        "<!DOCTYPE html>\n"
        "<html>\n"
        "<head>\n"
        '<meta charset="utf-8">\n'
        "<style>\n"
        ":root { color-scheme: light dark; }\n"
        "body {\n"
        "  font-family: -apple-system, BlinkMacSystemFont, sans-serif;\n"
        "  font-size: 13px;\n"
        "  line-height: 1.5;\n"
        "  margin: 12px 16px;\n"
        "  color: #1d1d1f;\n"
        "}\n"
        ".release + .release { margin-top: 16px; padding-top: 12px; border-top: 1px solid #e5e5ea; }\n"
        ".release-version { font-size: 14px; font-weight: 600; margin: 0 0 8px 0; }\n"
        "h3, h4, h5 { font-size: 13px; font-weight: 600; margin: 10px 0 4px 0; }\n"
        "ul, ol { margin: 4px 0 8px 0; padding-left: 18px; }\n"
        "li { margin: 3px 0; }\n"
        "p { margin: 4px 0 8px 0; }\n"
        "code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; "
        "background: rgba(127,127,127,0.14); padding: 1px 4px; border-radius: 4px; }\n"
        "a { color: #0969da; text-decoration: none; }\n"
        ".sparkle-installed-version, .sparkle-installed-version ~ .release { display: none; }\n"
        "@media (prefers-color-scheme: dark) {\n"
        "  body { color: #f2f2f4; }\n"
        "  .release + .release { border-top-color: #34343a; }\n"
        "  a { color: #7ea6ff; }\n"
        "}\n"
        "</style>\n"
        "</head>\n"
        "<body>\n"
        f"{joined_sections}\n"
        "</body>\n"
        "</html>"
    )


def extract_release_sections(description_html: str) -> list[tuple[str, str]]:
    """Return list of (build_version, full_section_html) pairs from an HTML description."""
    results: list[tuple[str, str]] = []
    for match in RELEASE_SECTION_RE.finditer(description_html or ""):
        results.append((match.group(1), match.group(0)))
    return results


@dataclass
class AppcastItem:
    title: str
    short_version: str
    build_version: str
    pub_date: str
    download_url: str
    signature: str
    length: str
    min_os: str
    release_url: str | None
    description_html: str


def _parse_previous_appcast(xml_path: Path | None) -> list[AppcastItem]:
    if not xml_path or not xml_path.is_file():
        return []
    text = xml_path.read_text(encoding="utf-8").strip()
    if not text:
        return []
    root = ET.fromstring(text)
    channel = root.find("channel")
    if channel is None:
        return []

    items: list[AppcastItem] = []
    for el in channel.findall("item"):
        enclosure = el.find("enclosure")
        if enclosure is None:
            continue
        build = (
            enclosure.attrib.get(f"{{{SPARKLE_NS}}}version")
            or (el.findtext(f"{{{SPARKLE_NS}}}version") or "")
        ).strip()
        short_ver = (
            enclosure.attrib.get(f"{{{SPARKLE_NS}}}shortVersionString")
            or (el.findtext(f"{{{SPARKLE_NS}}}shortVersionString") or "")
        ).strip()
        if not build and not short_ver:
            continue

        items.append(
            AppcastItem(
                title=(el.findtext("title") or f"Version {short_ver or build}").strip(),
                short_version=short_ver or build,
                build_version=build or short_ver,
                pub_date=(el.findtext("pubDate") or "").strip(),
                download_url=enclosure.attrib.get("url", "").strip(),
                signature=enclosure.attrib.get(f"{{{SPARKLE_NS}}}edSignature", "").strip(),
                length=enclosure.attrib.get("length", "0").strip(),
                min_os=(
                    el.findtext(f"{{{SPARKLE_NS}}}minimumSystemVersion") or "14.4"
                ).strip(),
                release_url=(el.findtext("link") or "").strip() or None,
                description_html=(el.findtext("description") or "").strip(),
            )
        )
    return items


def _escape_cdata(text: str) -> str:
    return text.replace("]]>", "]]]]><![CDATA[>")


def _serialize_item(item: AppcastItem) -> str:
    lines = [
        "    <item>",
        f"      <title>{xml_escape(item.title)}</title>",
    ]
    if item.release_url:
        lines.append(f"      <link>{xml_escape(item.release_url)}</link>")
    if item.pub_date:
        lines.append(f"      <pubDate>{xml_escape(item.pub_date)}</pubDate>")
    lines.append(
        f"      <sparkle:version>{xml_escape(item.build_version)}</sparkle:version>"
    )
    lines.append(
        f"      <sparkle:shortVersionString>{xml_escape(item.short_version)}</sparkle:shortVersionString>"
    )
    lines.append(
        f"      <sparkle:minimumSystemVersion>{xml_escape(item.min_os)}</sparkle:minimumSystemVersion>"
    )
    lines.append(
        f"      <description><![CDATA[{_escape_cdata(item.description_html)}]]></description>"
    )
    lines.append(
        "      <enclosure "
        f"url={quoteattr(item.download_url)} "
        f"sparkle:version={quoteattr(item.build_version)} "
        f"sparkle:shortVersionString={quoteattr(item.short_version)} "
        f"sparkle:edSignature={quoteattr(item.signature)} "
        f"length={quoteattr(item.length)} "
        'type="application/octet-stream" />'
    )
    lines.append("    </item>")
    return "\n".join(lines)


def generate_appcast(
    version: str,
    build: str,
    download_url: str,
    signature: str,
    length: str,
    notes_markdown: str,
    min_os: str = "14.4",
    release_url: str | None = None,
    previous_appcast: Path | None = None,
    max_items: int = 20,
    max_cumulative_notes: int = 5,
    pub_date: str | None = None,
) -> str:
    clean_ver = strip_v(version.strip())
    build_str = str(build).strip()
    prior_items = _parse_previous_appcast(previous_appcast)

    filtered_prior = [
        item
        for item in prior_items
        if item.build_version != build_str and item.short_version != clean_ver
    ]

    sections: list[str] = [build_release_section(clean_ver, build_str, notes_markdown)]
    seen_builds = {build_str}
    if max_cumulative_notes > 1:
        for prior in filtered_prior:
            if len(sections) >= max_cumulative_notes:
                break
            extracted = extract_release_sections(prior.description_html)
            if extracted:
                for sec_build, sec_html in extracted:
                    if len(sections) >= max_cumulative_notes:
                        break
                    if sec_build not in seen_builds:
                        seen_builds.add(sec_build)
                        sections.append(sec_html)
            elif prior.description_html and prior.build_version not in seen_builds:
                seen_builds.add(prior.build_version)
                sections.append(
                    f'<section class="release" data-sparkle-version="{html.escape(prior.build_version, quote=True)}">\n'
                    f'<h2 class="release-version">Version {html.escape(prior.short_version, quote=True)}</h2>\n'
                    f"{prior.description_html}\n"
                    "</section>"
                )

    current_item = AppcastItem(
        title=f"Version {clean_ver}",
        short_version=clean_ver,
        build_version=build_str,
        pub_date=pub_date or email.utils.format_datetime(datetime.now(timezone.utc)),
        download_url=download_url,
        signature=signature,
        length=str(length),
        min_os=min_os,
        release_url=release_url,
        description_html=wrap_release_notes_document(sections),
    )

    all_items = [current_item] + filtered_prior[: max(0, max_items - 1)]
    items_xml = "\n".join(_serialize_item(item) for item in all_items)
    xml_output = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<rss version="2.0" '
        f'xmlns:sparkle="{SPARKLE_NS}" '
        f'xmlns:dc="{DC_NS}">\n'
        "  <channel>\n"
        "    <title>Tokie Updates</title>\n"
        "    <link>https://github.com/limboy/tokie</link>\n"
        "    <description>Most recent changes with links to updates.</description>\n"
        "    <language>en</language>\n"
        f"{items_xml}\n"
        "  </channel>\n"
        "</rss>\n"
    )
    # Validate well-formed XML before returning
    ET.fromstring(xml_output)
    return xml_output


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    bn_parser = subparsers.add_parser("build-number", help="Compute monotonic CFBundleVersion")
    bn_parser.add_argument("version", help="Semantic version (e.g. 0.2.0 or v0.2.0-beta.1)")

    rn_parser = subparsers.add_parser("release-notes", help="Resolve Markdown release notes")
    rn_parser.add_argument("--version", required=True)
    rn_parser.add_argument("--notes-file", type=Path)
    rn_parser.add_argument("--changelog", type=Path, default=Path("CHANGELOG.md"))
    rn_parser.add_argument("--prev-tag")

    gen_parser = subparsers.add_parser("generate", help="Generate Sparkle appcast.xml")
    gen_parser.add_argument("--version", required=True)
    gen_parser.add_argument("--build", required=True)
    gen_parser.add_argument("--download-url", required=True)
    gen_parser.add_argument("--signature", required=True)
    gen_parser.add_argument("--length", required=True)
    gen_parser.add_argument("--notes-file", type=Path, required=True)
    gen_parser.add_argument("--output", type=Path, required=True)
    gen_parser.add_argument("--min-os", default="14.4")
    gen_parser.add_argument("--release-url")
    gen_parser.add_argument("--previous-appcast", type=Path)
    gen_parser.add_argument("--max-items", type=int, default=20)
    gen_parser.add_argument("--max-cumulative-notes", type=int, default=5)

    args = parser.parse_args(argv)

    if args.command == "build-number":
        print(compute_build_number(args.version))
        return 0

    if args.command == "release-notes":
        notes = resolve_release_notes(
            version=args.version,
            notes_file=args.notes_file,
            changelog_path=args.changelog,
            prev_tag=args.prev_tag,
        )
        sys.stdout.write(notes)
        if not notes.endswith("\n"):
            sys.stdout.write("\n")
        return 0

    if args.command == "generate":
        notes_md = args.notes_file.read_text(encoding="utf-8")
        xml_text = generate_appcast(
            version=args.version,
            build=args.build,
            download_url=args.download_url,
            signature=args.signature,
            length=args.length,
            notes_markdown=notes_md,
            min_os=args.min_os,
            release_url=args.release_url,
            previous_appcast=args.previous_appcast,
            max_items=args.max_items,
            max_cumulative_notes=args.max_cumulative_notes,
        )
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(xml_text, encoding="utf-8")
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
