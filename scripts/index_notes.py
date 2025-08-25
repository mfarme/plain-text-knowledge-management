#!/usr/bin/env python3
"""
Index notes metadata from the /notebook directory into Postgres.
- Scans for .md, .qmd, .txt files
- Extracts title (first markdown header or filename)
- Parses YAML/TOML frontmatter if present
- Collects simple hashtag tags (#tag) and frontmatter tags
- Upserts rows into the notes table (metadata + tags)
Environment defaults read from docker-compose:
  DB_HOST=localhost
  DB_PORT=5432
  DB_NAME=pkm
  DB_USER=pkm_user
  DB_PASSWORD=password
"""
import os
import re
import sys
import json
import argparse
from pathlib import Path
from typing import Dict, List, Optional, Tuple, Set

import psycopg2
from psycopg2.extras import execute_values, Json

NOTE_EXTS = {".md", ".qmd", ".txt"}

HASHTAG_RE = re.compile(r"(?<![\w-])#([\w-]+)")
MD_LINK_RE = re.compile(r"\[([^\]]+)\]\(([^)]+)\)")
WIKI_LINK_RE = re.compile(r"\[\[([^\]]+)\]\]")
FRONTMATTER_DELIMS = ("---", "+++")  # YAML or TOML


def find_frontmatter(lines: List[str]) -> Tuple[Optional[str], int]:
    if not lines:
        return None, 0
    first = lines[0].strip()
    if first not in FRONTMATTER_DELIMS:
        return None, 0
    delim = first
    for i in range(1, len(lines)):
        if lines[i].strip() == delim:
            block = "".join(lines[1:i])
            return block, i + 1
    return None, 0


def parse_frontmatter(block: str) -> Dict:
    block = block.strip()
    if not block:
        return {}
    # Try YAML first
    try:
        import yaml  # type: ignore
        return yaml.safe_load(block) or {}
    except Exception:
        pass
    # Try TOML
    try:
        import tomllib  # Python 3.11+
    except Exception:
        tomllib = None
    if tomllib:
        try:
            return tomllib.loads(block) or {}
        except Exception:
            pass
    # Fallback: return raw text
    return {"_raw": block}


def extract_title(lines: List[str], default: str) -> str:
    for line in lines[:100]:
        s = line.strip()
        if s.startswith("# "):
            return s[2:].strip()
        if s.startswith("title:"):
            return s.split(":", 1)[1].strip().strip('"\'')
    return default


def extract_hashtags(text: str) -> List[str]:
    return sorted(set(m.group(1) for m in HASHTAG_RE.finditer(text)))


def to_array(val) -> List[str]:
    if val is None:
        return []
    if isinstance(val, list):
        return [str(v) for v in val]
    if isinstance(val, str):
        return [val]
    return [str(val)]


def connect_db():
    host = os.getenv("DB_HOST", "localhost")
    port = int(os.getenv("DB_PORT", "5432"))
    name = os.getenv("DB_NAME", "pkm")
    user = os.getenv("DB_USER", "pkm_user")
    password = os.getenv("DB_PASSWORD", "password")
    return psycopg2.connect(host=host, port=port, dbname=name, user=user, password=password)


def upsert_notes(conn, rows: List[Tuple[str, Optional[str], List[str], Optional[dict]]]):
    with conn.cursor() as cur:
        # Insert without explicitly setting tsv to support both schemas
        template = (
            "("
            "%s, %s, %s, %s, NOW(), NOW()"
            ")"
        )

        expanded = []
        for (p, t, tg, fm) in rows:
            expanded.append((p, t, tg, fm))

        execute_values(
            cur,
            """
            INSERT INTO notes (path, title, tags, frontmatter, created_at, updated_at)
            VALUES %s
            ON CONFLICT (path)
            DO UPDATE SET
              title = EXCLUDED.title,
              tags = EXCLUDED.tags,
              frontmatter = EXCLUDED.frontmatter,
              updated_at = NOW()
            """,
            expanded,
            template=template,
        )
    conn.commit()


def parse_links(text: str, file_dir: Path, root: Path) -> List[Tuple[str, str]]:
    links: List[Tuple[str, str]] = []
    # Markdown links [text](target)
    for m in MD_LINK_RE.finditer(text):
        label, target = m.group(1), m.group(2)
        # Skip URLs
        if re.match(r"^[a-zA-Z]+://", target):
            continue
        # Drop anchors
        target = target.split('#', 1)[0]
        if not target:
            continue
        # Resolve relative to file_dir
        candidate = (file_dir / target).resolve()
        try:
            candidate_rel = candidate.relative_to(root.resolve())
        except Exception:
            continue
        links.append((label, f"notebook/{candidate_rel.as_posix()}"))

    # Wiki links [[target]] or [[target|label]]
    for m in WIKI_LINK_RE.finditer(text):
        raw = m.group(1)
        if '|' in raw:
            target, label = raw.split('|', 1)
        else:
            target, label = raw, raw
        target = target.strip()
        if not target:
            continue
        # Try resolving with common extensions in same folder first
        for ext in ("", ".md", ".qmd", ".txt"):
            t = target if ext == "" else target + ext
            candidate = (file_dir / t).resolve()
            if candidate.exists() or ext != "":
                try:
                    candidate_rel = candidate.relative_to(root.resolve())
                    links.append((label, f"notebook/{candidate_rel.as_posix()}"))
                    break
                except Exception:
                    continue
    return links


def upsert_links(conn, path_to_id: Dict[str, int], link_map: Dict[str, List[Tuple[str, str]]]):
    """link_map: src_path -> list of (label, dst_path)"""
    src_paths = [p for p in link_map.keys() if p in path_to_id]
    if not src_paths:
        return
    src_ids = [path_to_id[p] for p in src_paths]
    with conn.cursor() as cur:
        # Delete existing links for these sources to avoid stale edges
        execute_values(cur, "DELETE FROM note_links WHERE src_note_id IN %s RETURNING 1", [(tuple(src_ids),)], template="(%s)")
        rows = []
        for src_path, pairs in link_map.items():
            src_id = path_to_id.get(src_path)
            if not src_id:
                continue
            for label, dst_path in pairs:
                dst_id = path_to_id.get(dst_path)
                if not dst_id or dst_id == src_id:
                    continue
                rows.append((src_id, dst_id, label))
        if rows:
            execute_values(
                cur,
                """
                INSERT INTO note_links (src_note_id, dst_note_id, link_text)
                VALUES %s
                ON CONFLICT (src_note_id, dst_note_id) DO UPDATE SET link_text = EXCLUDED.link_text
                """,
                rows,
            )
    conn.commit()


def index_once(root: Path) -> int:
    files: List[Path] = []
    for p in root.rglob("*"):
        if p.is_file() and p.suffix.lower() in NOTE_EXTS:
            files.append(p)

    if not files:
        print("No note files found.")
        return 0

    rows = []
    links_by_src: Dict[str, List[Tuple[str, str]]] = {}
    for fp in files:
        rel = fp.relative_to(root)
        repo_rel_path = f"notebook/{rel.as_posix()}"
        text = fp.read_text(encoding="utf-8", errors="ignore")
        lines = text.splitlines(True)

        fm_block, start_idx = find_frontmatter(lines)
        frontmatter = parse_frontmatter(fm_block) if fm_block else {}
        remainder = lines[start_idx:]
        title = extract_title(remainder, default=fp.stem)

        tags = set()
        tags.update(extract_hashtags(text))
        if isinstance(frontmatter.get("tags"), list):
            tags.update(str(t) for t in frontmatter.get("tags", []))
        elif "tags" in frontmatter and frontmatter.get("tags") is not None:
            tags.add(str(frontmatter.get("tags")))

        rows.append((repo_rel_path, title, sorted(tags), json.dumps(frontmatter) if frontmatter else None))

        # Parse links
        file_dir = fp.parent
        links = parse_links(text, file_dir=file_dir, root=root)
        if links:
            links_by_src[repo_rel_path] = links

    # Convert frontmatter back to JSON for insertion
    cleaned_rows = []
    for path, title, tags, fm in rows:
        fm_json = json.loads(fm) if fm else None
        fm_param = Json(fm_json) if fm_json is not None else None
        cleaned_rows.append((path, title, tags if tags else None, fm_param))

    with connect_db() as conn:
        upsert_notes(conn, cleaned_rows)
        # Build path -> id map for involved paths
        needed_paths: Set[str] = set(p for p, *_ in cleaned_rows)
        for _, pairs in links_by_src.items():
            for _, dst_path in pairs:
                needed_paths.add(dst_path)
        path_to_id: Dict[str, int] = {}
        if needed_paths:
            with conn.cursor() as cur:
                execute_values(cur, "SELECT note_id, path FROM notes WHERE path = ANY(%s)", [(list(needed_paths),)])
                res = cur.fetchall()
                path_to_id = {path: nid for (nid, path) in res}
            upsert_links(conn, path_to_id, links_by_src)

    print(f"Indexed {len(cleaned_rows)} notes into Postgres.")
    return len(cleaned_rows)


def main(root: Path, watch: bool = False, interval: int = 10):
    if not watch:
        index_once(root)
        return 0
    # Watch loop (simple polling)
    print(f"Watching '{root}' every {interval}s for changes...")
    try:
        while True:
            index_once(root)
            import time
            time.sleep(interval)
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Index notes from /notebook into Postgres")
    parser.add_argument("--root", type=str, default=str(Path(__file__).resolve().parents[1] / "notebook"), help="Notebook directory root")
    parser.add_argument("--watch", action="store_true", help="Run continuously and re-index periodically")
    parser.add_argument("--interval", type=int, default=10, help="Watch interval in seconds")
    args = parser.parse_args()

    sys.exit(main(Path(args.root), watch=args.watch, interval=args.interval))
