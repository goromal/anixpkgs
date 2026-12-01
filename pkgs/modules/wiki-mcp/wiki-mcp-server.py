#!/usr/bin/env python3  # noqa: E265
# Wiki MCP Server
# Provides Claude Code with direct access to DokuWiki pages via MCP protocol.

import sys
import json
import os
import re
import socket
import subprocess
import http.cookiejar
import urllib.parse
import urllib.request
import xmlrpc.client
from typing import Any


class CookieTransport(xmlrpc.client.Transport):
    """XMLRPC transport using cookie-based session auth (DokuWiki cookieAuth mode)."""

    def __init__(self, scheme: str):
        super().__init__()
        self._scheme = scheme
        jar = http.cookiejar.CookieJar()
        self._opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))

    def request(self, host, handler, request_body, verbose=False):
        self.verbose = verbose
        url = f"{self._scheme}://{host}{handler}"
        req = urllib.request.Request(url, request_body, {"Content-Type": "text/xml"})
        resp = self._opener.open(req)
        return self.parse_response(resp)


class WikiClient:
    """Client for DokuWiki XMLRPC API using cookie-based auth."""

    def __init__(self, wiki_url: str, wiki_user: str, wiki_pass: str):
        self.wiki_url = wiki_url
        xmlrpc_url = f"{wiki_url}/lib/exe/xmlrpc.php"
        scheme = urllib.parse.urlparse(xmlrpc_url).scheme
        if scheme not in ("http", "https"):
            raise ValueError(f"Unsupported wiki URL scheme: {scheme!r}")
        transport = CookieTransport(scheme)
        self.server = xmlrpc.client.ServerProxy(xmlrpc_url, transport=transport)
        if not self.server.dokuwiki.login(wiki_user, wiki_pass):
            raise Exception(f"DokuWiki login failed for user {wiki_user!r}")

    def search(self, query: str) -> list[dict]:
        results = self.server.dokuwiki.search(query)
        clean = []
        for r in results:
            snippet = re.sub(r"<[^>]+>", "", r.get("snippet", ""))
            snippet = snippet.replace("&quot;", '"').replace("&#039;", "'").replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
            clean.append({"id": r["id"], "title": r.get("title", ""), "score": r["score"], "snippet": snippet.strip()})
        return clean

    def list_pages(self, namespace: str = "") -> list[str]:
        pages = self.server.wiki.getAllPages()
        ids = [p["id"] for p in pages]
        if namespace:
            prefix = namespace.rstrip(":") + ":"
            ids = [i for i in ids if i.startswith(prefix)]
        return sorted(ids)

    def get_page(self, page_id: str) -> str:
        return self.server.wiki.getPage(page_id)

    def put_page(self, page_id: str, content: str) -> None:
        self.server.wiki.putPage(page_id, content, {})


# ---------------------------------------------------------------------------
# Format conversion helpers (DokuWiki <-> Markdown)
# ---------------------------------------------------------------------------

def _apply_conversions(text: str, rules: list) -> str:
    for pattern, replacement in rules:
        text = re.sub(pattern, replacement, text, flags=re.M)
    return text


def doku_to_markdown(doku: str) -> str:
    rules = [
        (r"======\s+([^=]+)\s+======", r"# \1"),
        (r"=====\s+([^=]+)\s+=====", r"## \1"),
        (r"====\s+([^=]+)\s+====", r"### \1"),
        (r"===\s+([^=]+)\s+===", r"#### \1"),
        (r"//([^/]+)//", r"*\1*"),
        (r"\[\[(.+)\|(.*)\]\]", r"[\2](\1)"),
    ]
    return _apply_conversions(doku, rules)


def markdown_to_doku(markdown: str) -> str:
    rules = [
        (r"####\s+(.+)", r"=== \1 ==="),
        (r"###\s+(.+)", r"==== \1 ===="),
        (r"##\s+(.+)", r"===== \1 ====="),
        (r"#\s+(.+)", r"====== \1 ======"),
        (r"([^\*])\*([^\*]+)\*([^\*])", r"\1//\2//\3"),
        (r"\[(.+)\]\((.+)\)", r"[[\2|\1]]"),
    ]
    return _apply_conversions(markdown, rules)


# ---------------------------------------------------------------------------
# Section helpers (read part of a large page, e.g. one day of a journal year)
# ---------------------------------------------------------------------------

_HEADING_RE = re.compile(r"^[ \t]*(={2,6})(.+?)=+[ \t]*$")
_BLOCK_OPEN_RE = re.compile(r"<(code|file|nowiki)\b[^>]*?(/?)>", re.I)


def parse_sections(doku: str) -> list[dict]:
    """Split a page into one entry per heading.

    Each entry has the heading path from the top of the page, its level
    (1 = top), the section's own text up to the next heading of any level
    ("body"), and its text including all subsections ("full"). Text before
    the first heading is returned as an entry with an empty path.
    """
    lines = doku.splitlines()
    headings = []  # (line index, level, title)
    in_block = None
    for i, line in enumerate(lines):
        if in_block:
            if re.search(rf"</{in_block}>", line, re.I):
                in_block = None
            continue
        m = _HEADING_RE.match(line)
        if m:
            headings.append((i, 7 - len(m.group(1)), m.group(2).strip()))
            continue
        for b in _BLOCK_OPEN_RE.finditer(line):
            tag = b.group(1).lower()
            if not b.group(2) and not re.search(rf"</{tag}>", line[b.end():], re.I):
                in_block = tag

    sections = []
    if not headings or headings[0][0] > 0:
        end = headings[0][0] if headings else len(lines)
        text = "\n".join(lines[:end]).strip()
        if text:
            sections.append({"path": [], "level": 0, "body": text, "full": text})

    stack = []  # (level, title)
    for n, (start, level, title) in enumerate(headings):
        while stack and stack[-1][0] >= level:
            stack.pop()
        stack.append((level, title))
        body_end = headings[n + 1][0] if n + 1 < len(headings) else len(lines)
        full_end = len(lines)
        for later_start, later_level, _ in headings[n + 1:]:
            if later_level <= level:
                full_end = later_start
                break
        sections.append({
            "path": [t for _, t in stack],
            "level": level,
            "body": "\n".join(lines[start:body_end]).strip(),
            "full": "\n".join(lines[start:full_end]).strip(),
        })
    return sections


def _path_matches(path: list[str], wanted: list[str]) -> bool:
    """True when `wanted` (e.g. ["July", "17"]) matches the tail of `path`."""
    if not wanted or len(wanted) > len(path):
        return False
    return [p.lower() for p in path[-len(wanted):]] == [w.lower() for w in wanted]


def _term_regex(term: str) -> re.Pattern:
    # DokuWiki-style '*' wildcard; otherwise a case-insensitive substring.
    return re.compile(".*?".join(re.escape(p) for p in term.split("*")), re.I)


def get_sections(doku: str, heading: str = "", query: str = "",
                 max_results: int = 10, max_chars: int = 20000) -> dict:
    sections = parse_sections(doku)

    if not heading and not query:
        outline = [{"path": s["path"], "level": s["level"], "chars": len(s["full"])}
                   for s in sections if s["path"]]
        return {"outline": outline}

    if heading:
        wanted = [h.strip() for h in heading.split(">") if h.strip()]
        candidates = [s for s in sections if _path_matches(s["path"], wanted)]
        key = "full"
    else:
        candidates = sections
        key = "body"

    if query:
        terms = [_term_regex(t) for t in query.split() if t.strip("*")]
        if heading:
            # Narrow to the leaf sections inside the matched headings.
            prefixes = [s["path"] for s in candidates]
            candidates = [s for s in sections
                          if any(s["path"][:len(p)] == p for p in prefixes)]
            key = "body"
        candidates = [s for s in candidates if all(t.search(s[key]) for t in terms)]

    results, used, truncated = [], 0, False
    for s in candidates:
        if len(results) >= max_results:
            truncated = True
            break
        text = s[key]
        if used + len(text) > max_chars:
            remaining = max_chars - used
            if remaining <= 0:
                truncated = True
                break
            text = text[:remaining] + "\n...[truncated]"
            truncated = True
        results.append({"path": s["path"], "content": text})
        used += len(text)
    return {"matches": len(candidates), "sections": results, "truncated": truncated}


# ---------------------------------------------------------------------------
# MCP Tool Definitions
# ---------------------------------------------------------------------------

TOOLS = [
    {
        "name": "wiki_search",
        "description": (
            "Full-text search across all wiki pages. Returns matching pages with "
            "their IDs, titles, relevance scores, and text snippets showing the "
            "context around each match. Much more efficient than fetching full pages "
            "when looking for mentions of a specific term. Matches whole words: use "
            "'camp*' for prefixes, '\"exact phrase\"' for phrases, '-word' to exclude, "
            "and '@namespace' (e.g. 'camping @journals') to limit to a namespace. "
            "Follow up on a hit in a large page with wiki_get_section rather than "
            "fetching the whole page."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "query": {
                    "type": "string",
                    "description": "Search query string",
                }
            },
            "required": ["query"],
        },
    },
    {
        "name": "wiki_list_pages",
        "description": (
            "List all page IDs in the wiki. Optionally filter by namespace "
            "(e.g. 'notes' returns all pages under 'notes:'). "
            "Returns a sorted list of page ID strings."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "namespace": {
                    "type": "string",
                    "description": "Optional namespace prefix to filter by (e.g. 'notes', 'journals')",
                }
            },
            "required": [],
        },
    },
    {
        "name": "wiki_get_page",
        "description": (
            "Read the raw DokuWiki content of a page by its page ID "
            "(e.g. 'namespace:pagename'). Returns the page content as a string."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "page_id": {
                    "type": "string",
                    "description": "The DokuWiki page ID (e.g. 'notes:2024' or 'start')",
                }
            },
            "required": ["page_id"],
        },
    },
    {
        "name": "wiki_get_page_md",
        "description": (
            "Read a DokuWiki page by its page ID and return the content "
            "converted to Markdown format."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "page_id": {
                    "type": "string",
                    "description": "The DokuWiki page ID (e.g. 'notes:2024' or 'start')",
                }
            },
            "required": ["page_id"],
        },
    },
    {
        "name": "wiki_get_section",
        "description": (
            "Read part of a page instead of the whole thing. Use it for large pages "
            "such as journal years (e.g. 'journals:2016'), where headings are months "
            "and days. With only page_id, returns the page outline: every heading "
            "path and its size in characters. With heading, returns that section "
            "including its subsections; give a path from the end, separated by '>', "
            "to disambiguate (e.g. 'July > 17'). With query, returns only the "
            "smallest sections containing every query word (case-insensitive "
            "substrings, '*' wildcard), e.g. the journal days that mention "
            "'camping'. heading and query can be combined to search within a section."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "page_id": {
                    "type": "string",
                    "description": "The DokuWiki page ID (e.g. 'journals:2016')",
                },
                "heading": {
                    "type": "string",
                    "description": "Heading text or '>'-separated heading path, matched case-insensitively against the end of each section's path",
                },
                "query": {
                    "type": "string",
                    "description": "Space-separated words that must all appear in a returned section",
                },
                "markdown": {
                    "type": "boolean",
                    "description": "Convert returned content to Markdown (default false)",
                },
                "max_results": {
                    "type": "integer",
                    "description": "Maximum sections to return (default 10)",
                },
                "max_chars": {
                    "type": "integer",
                    "description": "Maximum total characters of content to return (default 20000)",
                },
            },
            "required": ["page_id"],
        },
    },
    {
        "name": "wiki_put_page",
        "description": (
            "Write raw DokuWiki content to a page, replacing its current content. "
            "Use DokuWiki syntax (e.g. '====== Title ======' for headings)."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "page_id": {
                    "type": "string",
                    "description": "The DokuWiki page ID to write to",
                },
                "content": {
                    "type": "string",
                    "description": "Raw DokuWiki content to write",
                },
            },
            "required": ["page_id", "content"],
        },
    },
    {
        "name": "wiki_put_page_md",
        "description": (
            "Write Markdown content to a DokuWiki page, converting it to DokuWiki "
            "syntax automatically. Replaces the current page content."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "page_id": {
                    "type": "string",
                    "description": "The DokuWiki page ID to write to",
                },
                "content": {
                    "type": "string",
                    "description": "Markdown content to convert and write",
                },
            },
            "required": ["page_id", "content"],
        },
    },
]


# ---------------------------------------------------------------------------
# Request handling
# ---------------------------------------------------------------------------

def handle_tool_call(client: WikiClient, tool_name: str, arguments: dict[str, Any]):
    try:
        if tool_name == "wiki_search":
            results = client.search(arguments["query"])
            return {"success": True, "results": results}

        elif tool_name == "wiki_list_pages":
            pages = client.list_pages(arguments.get("namespace", ""))
            return {"success": True, "pages": pages}

        elif tool_name == "wiki_get_page":
            content = client.get_page(arguments["page_id"])
            return {"success": True, "content": content}

        elif tool_name == "wiki_get_page_md":
            content = client.get_page(arguments["page_id"])
            return {"success": True, "content": doku_to_markdown(content)}

        elif tool_name == "wiki_get_section":
            content = client.get_page(arguments["page_id"])
            if not content:
                return {"success": False, "error": f"Page {arguments['page_id']!r} does not exist or is empty"}
            result = get_sections(
                content,
                heading=arguments.get("heading", ""),
                query=arguments.get("query", ""),
                max_results=int(arguments.get("max_results", 10)),
                max_chars=int(arguments.get("max_chars", 20000)),
            )
            if arguments.get("markdown"):
                for section in result.get("sections", []):
                    section["content"] = doku_to_markdown(section["content"])
            return {"success": True, **result}

        elif tool_name == "wiki_put_page":
            client.put_page(arguments["page_id"], arguments["content"])
            return {"success": True}

        elif tool_name == "wiki_put_page_md":
            doku_content = markdown_to_doku(arguments["content"])
            client.put_page(arguments["page_id"], doku_content)
            return {"success": True}

        else:
            return {"success": False, "error": f"Unknown tool: {tool_name}"}

    except Exception as e:
        print(f"Error in {tool_name}: {type(e).__name__}: {e}", file=sys.stderr)
        return {"success": False, "error": str(e)}


def handle_request(client: WikiClient, request: dict[str, Any]) -> dict[str, Any] | None:
    method = request.get("method")

    if method == "initialize":
        return {
            "protocolVersion": "2024-11-05",
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "wiki-mcp-server", "version": "1.0.0"},
        }

    elif method == "notifications/initialized":
        return None

    elif method == "tools/list":
        return {"tools": TOOLS}

    elif method == "tools/call":
        params = request.get("params", {})
        result = handle_tool_call(client, params.get("name"), params.get("arguments", {}))
        return {"content": [{"type": "text", "text": json.dumps(result, indent=2)}]}

    else:
        return {"error": f"Unknown method: {method}"}


def main():
    wiki_url = os.environ.get("WIKI_URL", f"http://{socket.gethostname()}.local")
    secrets_dir = os.path.expanduser(
        os.environ.get("WIKI_SECRETS_DIR", "~/secrets/wiki")
    )

    try:
        user_file = os.path.join(secrets_dir, "u.txt")
        pass_file = os.path.join(secrets_dir, "p.txt.tyz")
        with open(user_file) as f:
            wiki_user = f.read().strip()
        result = subprocess.run(
            ["sread", pass_file], capture_output=True, text=True, check=True
        )
        wiki_pass = result.stdout.strip()
    except Exception as e:
        print(
            json.dumps({"error": f"Failed to read wiki credentials from {secrets_dir}: {e}"}),
            file=sys.stderr,
        )
        sys.exit(1)

    client = WikiClient(wiki_url, wiki_user, wiki_pass)

    for line in sys.stdin:
        try:
            request = json.loads(line)
            result = handle_request(client, request)
            if result is not None:
                response = {
                    "jsonrpc": "2.0",
                    "id": request.get("id"),
                    "result": result,
                }
                print(json.dumps(response))
                sys.stdout.flush()

        except json.JSONDecodeError:
            print(json.dumps({
                "jsonrpc": "2.0",
                "id": None,
                "error": {"code": -32700, "message": "Parse error"},
            }))
            sys.stdout.flush()
        except Exception as e:
            print(json.dumps({
                "jsonrpc": "2.0",
                "id": request.get("id") if "request" in locals() else None,
                "error": {"code": -32603, "message": str(e)},
            }))
            sys.stdout.flush()


if __name__ == "__main__":
    main()
