#!/usr/bin/env python3
"""Render Moria8's online Markdown documentation into printable PDFs.

Uses the repository's local ``markdown-it`` installation (via Node.js) to convert
each Markdown guide into print-styled HTML, then prints it to PDF via headless
Chromium into ``docs/pdf/`` with running page headers and footers.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import html
import json
import os
from pathlib import Path, PurePosixPath
import posixpath
import re
import shutil
import subprocess
import sys
import tempfile
from typing import Iterable


REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUT_DIR = REPO_ROOT / "docs" / "pdf"
GITHUB_BLOB_BASE = "https://github.com/dcgibbons/moria8/blob/main/"
WEBSITE_BASE = "https://moria8.org/"

MD_RENDER_JS = r"""
const fs = require("fs");
const MarkdownIt = require("markdown-it");

const md = new MarkdownIt({
  html: true,
  linkify: true,
  typographer: true,
});

const seenSlugs = new Map();
function slugify(text) {
  let slug = text
    .toLowerCase()
    .trim()
    .replace(/[^\w\s-]/g, "")
    .replace(/\s+/g, "-");
  if (!slug) slug = "section";
  const count = seenSlugs.get(slug) || 0;
  seenSlugs.set(slug, count + 1);
  return count === 0 ? slug : `${slug}-${count}`;
}

md.core.ruler.push("heading_ids", (state) => {
  const tokens = state.tokens;
  for (let i = 0; i < tokens.length; i += 1) {
    if (tokens[i].type === "heading_open" && /^h[2-4]$/.test(tokens[i].tag)) {
      const inline = tokens[i + 1];
      const text = inline && inline.type === "inline" ? inline.content : "";
      tokens[i].attrSet("id", slugify(text));
    }
  }
});

const input = fs.readFileSync(0, "utf8");
process.stdout.write(md.render(input));
"""

CSS_TEMPLATE = r"""
@page {
  size: letter;
  margin: 0.74in 0.68in 0.78in 0.68in;
  @top-left {
    content: "MORIA8 \00b7  v__VERSION__";
    font: 700 7.5pt "Noto Sans", "Liberation Sans", sans-serif;
    color: #7c6f58;
    letter-spacing: 0.08em;
    text-transform: uppercase;
  }
  @top-right {
    content: "__DOC_HEADER__";
    font: 700 7.5pt "Noto Sans", "Liberation Sans", sans-serif;
    color: #7c6f58;
    letter-spacing: 0.06em;
    text-transform: uppercase;
  }
  @bottom-left {
    content: "moria8.org \00b7  GNU GPL v3.0";
    font: 7.5pt "Noto Sans", "Liberation Sans", sans-serif;
    color: #7c6f58;
  }
  @bottom-right {
    content: "Page " counter(page) " of " counter(pages);
    font: 600 7.5pt "Noto Sans", "Liberation Sans", sans-serif;
    color: #5a4e3a;
  }
}

@page :first {
  margin-top: 0.58in;
  @top-left { content: none; }
  @top-right { content: none; }
}

* {
  box-sizing: border-box;
}

html, body {
  margin: 0;
  padding: 0;
  background: #ffffff;
  color: #1c1915;
  font-family: "Noto Sans", "Liberation Sans", sans-serif;
  font-size: 9.3pt;
  line-height: 1.46;
  font-variant-numeric: tabular-nums;
  -webkit-print-color-adjust: exact;
  print-color-adjust: exact;
}

.doc-banner {
  border: 1px solid #d9ccb4;
  border-top: 4px solid #9a5f00;
  background: #faf6ec;
  padding: 14pt 16pt 13pt;
  margin-bottom: 16pt;
}

.doc-eyebrow {
  display: flex;
  justify-content: space-between;
  align-items: baseline;
  gap: 12pt;
  margin: 0 0 6pt;
  font-size: 7.5pt;
  font-weight: 700;
  letter-spacing: 0.12em;
  text-transform: uppercase;
  color: #8f5700;
}

.doc-title {
  margin: 0 0 4pt;
  font-size: 20pt;
  font-weight: 800;
  line-height: 1.15;
  letter-spacing: -0.01em;
  color: #14110d;
}

.doc-subtitle {
  margin: 0 0 8pt;
  font-size: 10pt;
  color: #4f4638;
}

.doc-meta {
  font-size: 7.6pt;
  color: #6f634f;
  border-top: 1px solid #e5dac4;
  padding-top: 6pt;
}

.doc-meta code {
  background: #efe7d6;
}

h2 {
  margin: 16pt 0 6pt;
  padding-bottom: 3pt;
  border-bottom: 1.5px solid #d8cab0;
  font-size: 13pt;
  font-weight: 800;
  line-height: 1.25;
  color: #6f4200;
  break-after: avoid;
  page-break-after: avoid;
}

h3 {
  margin: 12pt 0 4pt;
  font-size: 10.6pt;
  font-weight: 700;
  line-height: 1.28;
  color: #241e17;
  break-after: avoid;
  page-break-after: avoid;
}

h4 {
  margin: 9pt 0 3pt;
  font-size: 9.6pt;
  font-weight: 700;
  color: #3a3126;
  break-after: avoid;
  page-break-after: avoid;
}

p {
  margin: 0 0 7pt;
  orphans: 3;
  widows: 3;
}

ul, ol {
  margin: 0 0 8pt;
  padding-left: 17pt;
}

li {
  margin-bottom: 2.5pt;
}

li > ul, li > ol {
  margin-top: 2.5pt;
  margin-bottom: 3pt;
}

a {
  color: #7c4b00;
  text-decoration: underline;
  text-decoration-color: rgba(124, 75, 0, 0.4);
  text-underline-offset: 1.5pt;
}

code, pre {
  font-family: "Liberation Mono", "JetBrainsMono Nerd Font", monospace;
}

code {
  background: #f3ede0;
  color: #2b2113;
  padding: 0.5pt 3pt;
  border-radius: 2pt;
  font-size: 0.87em;
}

pre {
  margin: 6pt 0 9pt;
  padding: 7pt 9pt;
  background: #f7f3ea;
  border: 1px solid #e2d7c2;
  border-left: 3pt solid #9a5f00;
  font-size: 7.9pt;
  line-height: 1.38;
  white-space: pre-wrap;
  word-break: break-word;
  break-inside: avoid;
  page-break-inside: avoid;
}

pre code {
  background: transparent;
  padding: 0;
  border-radius: 0;
  font-size: inherit;
}

blockquote {
  margin: 7pt 0 9pt;
  padding: 5pt 10pt;
  border-left: 3pt solid #c57900;
  background: #fbf8f0;
  color: #3c3428;
  break-inside: avoid;
  page-break-inside: avoid;
}

blockquote p:last-child {
  margin-bottom: 0;
}

hr {
  border: 0;
  border-top: 1px solid #ddd1ba;
  margin: 12pt 0;
}

table {
  width: 100%;
  border-collapse: collapse;
  margin: 6pt 0 11pt;
  font-size: 8.1pt;
  line-height: 1.34;
}

thead {
  display: table-header-group;
}

tr {
  break-inside: avoid;
  page-break-inside: avoid;
}

th {
  background: #f4ecdc;
  color: #362815;
  font-weight: 700;
  text-align: left;
  padding: 4.5pt 5.5pt;
  border-top: 1.5px solid #c9b796;
  border-bottom: 1.5px solid #c9b796;
}

td {
  padding: 3.5pt 5.5pt;
  border-bottom: 1px solid #e7decb;
  vertical-align: top;
  overflow-wrap: break-word;
}

tbody tr:nth-child(even) td {
  background: #fcfaf4;
}

strong {
  font-weight: 700;
  color: #120f0c;
}
"""


@dataclass(frozen=True)
class DocSpec:
    source_rel: str
    pdf_name: str
    title: str
    subtitle: str
    category: str


def load_base_version() -> str:
    version_data = json.loads((REPO_ROOT / "version.json").read_text(encoding="utf-8"))
    if isinstance(version_data, dict):
        versions = [str(v) for v in version_data.values()]
        if versions:
            return versions[0]
    raise RuntimeError("Could not determine base SemVer from version.json")


def build_doc_specs(version: str) -> list[DocSpec]:
    return [
        DocSpec(
            source_rel="docs/MANUAL.md",
            pdf_name="moria8-manual.pdf",
            title="Player Manual",
            subtitle="Commands, game systems, platform targets, and dungeon rules",
            category="Player Documentation",
        ),
        DocSpec(
            source_rel="docs/PLAYER_GUIDE.md",
            pdf_name="moria8-player-guide.pdf",
            title="Survival Guide",
            subtitle="Practical strategy for town preparation, survival, and deep dives",
            category="Player Documentation",
        ),
        DocSpec(
            source_rel="docs/MONSTERS.md",
            pdf_name="moria8-monsters.pdf",
            title="Monster Reference",
            subtitle="Complete 279-species VMS Moria 4.8 creature catalog and combat traits",
            category="Reference Catalog",
        ),
        DocSpec(
            source_rel="docs/SPELLS.md",
            pdf_name="moria8-spells.pdf",
            title="Spells & Prayers",
            subtitle="Complete 31-spell mage and 31-prayer priest book, level, mana, and effect tables",
            category="Reference Catalog",
        ),
        DocSpec(
            source_rel="docs/TROUBLESHOOTING.md",
            pdf_name="moria8-troubleshooting.pdf",
            title="Troubleshooting Guide",
            subtitle="Hardware, emulator setup, save compatibility, and storage diagnostics",
            category="Support & Setup",
        ),
        DocSpec(
            source_rel=f"docs/release_notes/release_notes-v{version}.md",
            pdf_name="moria8-release-notes.pdf",
            title=f"Release Notes — v{version}",
            subtitle=f"What is new in Moria8 v{version} across all ten 8-bit platforms",
            category="Release Notes",
        ),
        DocSpec(
            source_rel="docs/DEVELOPMENT_PROCESS.md",
            pdf_name="moria8-development-process.pdf",
            title="Development Process",
            subtitle="The story of building Moria8 across 6502, Z80, and Intel 8080",
            category="Engineering Notes",
        ),
        DocSpec(
            source_rel="docs/ARCHITECTURE.md",
            pdf_name="moria8-architecture.pdf",
            title="Architecture Reference",
            subtitle="Source layout, platform memory models, and footprint budgets",
            category="Engineering Notes",
        ),
    ]


def strip_leading_h1(markdown_text: str) -> str:
    lines = markdown_text.splitlines(keepends=True)
    idx = 0
    while idx < len(lines) and not lines[idx].strip():
        idx += 1
    if idx < len(lines) and lines[idx].startswith("# "):
        idx += 1
        while idx < len(lines) and not lines[idx].strip():
            idx += 1
        return "".join(lines[idx:])
    return markdown_text


def render_markdown_to_html(markdown_text: str, node_bin: str) -> str:
    proc = subprocess.run(
        [node_bin, "-e", MD_RENDER_JS],
        input=markdown_text,
        text=True,
        capture_output=True,
        cwd=str(REPO_ROOT),
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"markdown-it render failed ({proc.returncode}): {proc.stderr.strip()}"
        )
    return proc.stdout


def rewrite_relative_links(body_html: str, source_rel: str) -> str:
    source_dir = PurePosixPath(source_rel).parent
    attr_re = re.compile(r'href="([^"]+)"')

    def _replace(match: re.Match[str]) -> str:
        raw_href = html.unescape(match.group(1))
        if (
            not raw_href
            or raw_href.startswith("#")
            or raw_href.startswith(("http://", "https://", "mailto:"))
        ):
            return match.group(0)

        target_path, sep, fragment = raw_href.partition("#")
        frag_suffix = f"#{fragment}" if sep else ""
        joined = posixpath.normpath(
            posixpath.join(source_dir.as_posix(), target_path)
        )
        if joined.startswith("../"):
            return match.group(0)
        if joined == "docs/monsters.html":
            new_href = f"{WEBSITE_BASE}monsters.html{frag_suffix}"
        else:
            new_href = f"{GITHUB_BLOB_BASE}{joined}{frag_suffix}"
        return f'href="{html.escape(new_href, quote=True)}"'

    return attr_re.sub(_replace, body_html)


def escape_css_string(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def build_html_document(spec: DocSpec, body_html: str, version: str) -> str:
    css = (
        CSS_TEMPLATE.replace("__VERSION__", escape_css_string(version))
        .replace("__DOC_HEADER__", escape_css_string(spec.title))
    )
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Moria8 {html.escape(spec.title)} (v{html.escape(version)})</title>
  <style>
{css}
  </style>
</head>
<body>
  <header class="doc-banner">
    <div class="doc-eyebrow">
      <span>Moria8 &middot; {html.escape(spec.category)}</span>
      <span>Version {html.escape(version)}</span>
    </div>
    <h1 class="doc-title">{html.escape(spec.title)}</h1>
    <p class="doc-subtitle">{html.escape(spec.subtitle)}</p>
    <div class="doc-meta">
      Source: <code>{html.escape(spec.source_rel)}</code> &middot; Online: <a href="{WEBSITE_BASE}">moria8.org</a>
    </div>
  </header>
  <main>
{body_html}
  </main>
</body>
</html>
"""


def find_browser(explicit: str | None) -> str:
    candidates: Iterable[str] = (
        [explicit]
        if explicit
        else [
            os.environ.get("CHROMIUM", ""),
            "chromium",
            "chromium-browser",
            "google-chrome",
        ]
    )
    for candidate in candidates:
        if not candidate:
            continue
        found = shutil.which(candidate)
        if found:
            return found
        if Path(candidate).is_file():
            return candidate
    raise RuntimeError(
        "Headless Chromium binary not found (tried chromium, chromium-browser, google-chrome)."
    )


def render_pdf(browser_bin: str, html_doc: str, out_pdf: Path) -> None:
    out_pdf.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="moria8_pdf_") as tmpdir:
        tmp_path = Path(tmpdir)
        html_path = tmp_path / "document.html"
        profile_dir = tmp_path / "chrome-profile"
        profile_dir.mkdir(parents=True, exist_ok=True)
        html_path.write_text(html_doc, encoding="utf-8")

        env = os.environ.copy()
        env["HOME"] = tmpdir
        env["XDG_CONFIG_HOME"] = tmpdir
        env["XDG_CACHE_HOME"] = tmpdir

        cmd = [
            browser_bin,
            "--headless=new",
            "--no-sandbox",
            "--disable-gpu",
            "--disable-dev-shm-usage",
            f"--user-data-dir={profile_dir}",
            "--no-pdf-header-footer",
            f"--print-to-pdf={out_pdf}",
            html_path.as_uri(),
        ]
        proc = subprocess.run(
            cmd,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode != 0 or not out_pdf.is_file() or out_pdf.stat().st_size == 0:
            raise RuntimeError(
                f"Chromium PDF render failed for {out_pdf.name} (rc={proc.returncode}): {proc.stderr.strip()}"
            )


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Build printable PDFs from Moria8 Markdown documentation."
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=DEFAULT_OUT_DIR,
        help="Destination directory for generated PDFs (default: docs/pdf)",
    )
    parser.add_argument(
        "--version",
        default=None,
        help="Override document version string (default: read from version.json)",
    )
    parser.add_argument(
        "--chromium",
        default=None,
        help="Path or command name of headless Chromium binary",
    )
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    version = args.version or load_base_version()
    out_dir = args.out_dir if args.out_dir.is_absolute() else (REPO_ROOT / args.out_dir)

    node_bin = shutil.which("node")
    if not node_bin:
        raise RuntimeError("node binary not found in PATH")
    if not (REPO_ROOT / "node_modules" / "markdown-it").exists():
        raise RuntimeError("node_modules/markdown-it missing; run npm ci first")
    browser_bin = find_browser(args.chromium)

    specs = build_doc_specs(version)
    for spec in specs:
        src_path = REPO_ROOT / spec.source_rel
        if not src_path.is_file():
            raise FileNotFoundError(f"Missing documentation source: {src_path}")
        raw_md = src_path.read_text(encoding="utf-8")
        md_body = strip_leading_h1(raw_md)
        body_html = render_markdown_to_html(md_body, node_bin)
        body_html = rewrite_relative_links(body_html, spec.source_rel)
        full_html = build_html_document(spec, body_html, version)
        out_pdf = out_dir / spec.pdf_name
        render_pdf(browser_bin, full_html, out_pdf)
        rel_out = out_pdf.relative_to(REPO_ROOT) if out_pdf.is_relative_to(REPO_ROOT) else out_pdf
        print(f"Generated {rel_out} ({out_pdf.stat().st_size:,} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
