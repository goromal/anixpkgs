"""Build the static Z-Pages site: the pages themselves plus a searchable index.

A page is a top-level `<name>.html` or a `<name>/index.html` in the source
directory. Everything is copied under `view/`, so pages may carry assets.
"""

import argparse
import html
import shutil
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import quote


class _HeadParser(HTMLParser):
    """Collects the document's first <title> and its meta description."""

    def __init__(self):
        super().__init__()
        self.title = None
        self.description = ""
        self._in_title = False

    def handle_starttag(self, tag, attrs):
        if tag == "title" and self.title is None:
            self._in_title = True
            self.title = ""
        elif tag == "meta" and not self.description:
            attrs = dict(attrs)
            if (attrs.get("name") or "").lower() == "description":
                self.description = attrs.get("content") or ""

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False

    def handle_data(self, data):
        if self._in_title:
            self.title += data


def find_pages(source):
    """Return the pages in `source` as dicts, sorted by title."""
    pages = []
    for entry in source.iterdir():
        if entry.is_dir() and (entry / "index.html").is_file():
            document, name, href = entry / "index.html", entry.name, entry.name + "/"
        elif entry.is_file() and entry.suffix == ".html":
            document, name, href = entry, entry.stem, entry.name
        else:
            continue
        parser = _HeadParser()
        parser.feed(document.read_text(encoding="utf-8", errors="replace"))
        parser.close()
        pages.append(
            {
                "title": " ".join((parser.title or "").split()) or name,
                "description": " ".join(parser.description.split()),
                "name": name,
                "href": "view/" + quote(href),
            }
        )
    return sorted(pages, key=lambda page: (page["title"].casefold(), page["name"]))


def render_item(page):
    search = " ".join((page["title"], page["description"], page["name"]))
    description = (
        f'<span class="description">{html.escape(page["description"])}</span>'
        if page["description"]
        else ""
    )
    return (
        f'<li data-search="{html.escape(search)}">'
        f'<a href="{html.escape(page["href"])}" class="service-card">'
        '<span class="service-icon"><img src="/icons/file-lines.svg" width="20" height="20" alt=""></span>'
        '<span class="service-info">'
        f'<span class="service-name">{html.escape(page["title"])}</span>'
        f"{description}</span></a></li>"
    )


def build(source, template, out):
    pages = find_pages(source)
    shutil.copytree(source, out / "view", ignore=shutil.ignore_patterns("README.md"))
    items = "\n".join(render_item(page) for page in pages)
    (out / "index.html").write_text(
        template.read_text(encoding="utf-8").replace("@ITEMS@", items),
        encoding="utf-8",
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("template", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    build(args.source, args.template, args.out)
