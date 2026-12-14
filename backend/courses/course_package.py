"""Portable course source. The app and the downloadable starter use the same layout."""
import posixpath

import yaml
from django.utils.text import slugify

from .course_repo import CONFIG_FILENAME, compose_markdown, load_frontmatter_dict, safe_course_path


def _config(title, root="notes"):
    return yaml.safe_dump({
        "version": 1,
        "preset": "custom",
        "course": {"title": title},
        "content": {"root": root, "include": ["**/*.md", "**/*.mdx"]},
    }, allow_unicode=True, sort_keys=False)


def starter_files(title="My library", *, chinese=False):
    if chinese:
        overview = ("概览", "在这里记录主题、背景和参考资料。参阅 [第一条笔记](first-note.md)。")
        first = ("第一条笔记", "记下一个想法，添加 #主题，或链接到另一篇笔记。")
    else:
        overview = ("Overview", "Introduce the subject and add references. See [First note](first-note.md).")
        first = ("First note", "Capture an idea, add a #topic or link to another note.")
    return {
        CONFIG_FILENAME: _config(title),
        "notes/basics/index.md": compose_markdown({"title": overview[0], "order": 1}, overview[1]),
        "notes/basics/first-note.md": compose_markdown({"title": first[0], "order": 2}, first[1]),
    }


def course_notes(course):
    return course.notes.filter(
        creator_id=course.creator_id, deleted_at__isnull=True, note_type="N",
    ).order_by("sort_order", "id")


def document_paths(notes):
    """Use the same filenames for export and import without writing on GET."""
    notes = list(notes)
    mapped = {n.git_path: n for n in notes if safe_course_path(n.git_path)}
    for note in notes:
        if mapped.get(note.git_path) is note:
            continue
        module = slugify(note.module, allow_unicode=True)[:54]
        stem = slugify(note.title, allow_unicode=True)[:54] or "note"
        base = posixpath.join("notes", module, f"{stem}-{note.uuid.hex[:8]}")
        ext = ".mdx" if (note.git_path or "").endswith(".mdx") else ".md"
        path = base + ext
        suffix = 2
        while path in mapped:
            path = f"{base}-{suffix}{ext}"
            suffix += 1
        mapped[path] = note
    return mapped


def document_frontmatter(note, *, export=False):
    """Refresh app-managed values while leaving plain Markdown free of YAML."""
    meta = load_frontmatter_dict(note.custom_meta)
    if export or "title" in meta:
        meta["title"] = note.title
    kind = load_frontmatter_dict(note.metadata_json).get("format")
    if kind == "post" or (kind == "note" and "format" in meta):
        meta["format"] = kind
    return meta


def course_files(course):
    """Export only the owner's active notes. Keep existing template paths stable."""
    paths = document_paths(course_notes(course))
    root = "notes" if all(p.startswith("notes/") for p in paths) else "."
    files = {CONFIG_FILENAME: _config(course.title, root)}
    for position, (path, note) in enumerate(paths.items(), 1):
        meta = document_frontmatter(note, export=True)
        if not any(k in meta for k in ("sidebar_position", "order", "nav_order")):
            meta["order"] = note.sort_order or position
        files[path] = compose_markdown(meta, note.content)
    return files
