"""Split docs/report.md into a Markdown bundle that imports cleanly into Notion.

Notion's "Import -> Markdown & CSV" accepts a .md file or a .zip of .md files;
each top-level .md becomes a page. A 1200-line single page is unusable, so this
splits the report into one page per top-level chapter plus an index page, and
copies referenced local images into an images/ folder.

Usage (from the repository root):
    python script/export_notion_bundle.py
    python script/export_notion_bundle.py --source docs/report.md --out build/notion
"""
import argparse
import re
from dataclasses import field
import shutil
import zipfile
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INDEX_NAME = '00-RISC-V-SoC-设计思路与实践思路.md'
IMAGE_DIR = 'images'
# Notion cannot create a page title from these on some platforms.
RESERVED = {'con', 'prn', 'aux', 'nul', *[f'com{i}' for i in range(1, 10)],
            *[f'lpt{i}' for i in range(1, 10)]}
HEADING = re.compile(r'^# (?!#)(.+?)\s*$')
IMAGE = re.compile(r'!\[([^\]]*)\]\(([^)\s]+)\)')
MD_LINK = re.compile(r'(?<!!)\[([^\]]*)\]\(([^)\s]+)\)')
CODE_SPAN = re.compile(r'`[^`\n]*`')


@dataclass
class Section:
    title: str
    body: str
    body_lines: list[str] = field(default_factory=list)


def split_document(text: str, title: str | None = None
                   ) -> tuple[str, list[Section]]:
    """Return (front matter, sections).

    Every level-1 heading outside a code fence starts a section. When ``title``
    is given and matches the first level-1 heading, that heading and its body
    become front matter instead, so a document's own title does not turn into a
    near-empty page.
    """
    front: list[str] = []
    sections: list[Section] = []
    current: Section | None = None
    in_fence = False
    for line in text.splitlines():
        stripped = line.lstrip()
        if stripped.startswith('```') or stripped.startswith('~~~'):
            in_fence = not in_fence
            (current.body_lines if current else front).append(line)
            continue
        match = None if in_fence else HEADING.match(line)
        if match:
            if current is not None:
                sections.append(_finish(current))
            current = Section(match.group(1).strip(), '', [])
            continue
        if current is None:
            front.append(line)
        else:
            current.body_lines.append(line)
    if current is not None:
        sections.append(_finish(current))
    if title is not None and sections and sections[0].title == title:
        leading = sections.pop(0)
        head = '\n'.join(front).strip('\n')
        front = [head, '# ' + leading.title, leading.body]
    if not sections:
        raise ValueError('document has no level-1 section to split into pages')
    return '\n'.join(front).strip('\n') + '\n', sections


def _finish(section: Section) -> Section:
    body = '\n'.join(section.body_lines).strip('\n')
    return Section(section.title, body)


def safe_filename(title: str, suffix: str = '.md') -> str:
    name = re.sub(r'[\\/:*?"<>|\s]+', '-', title.strip())
    name = re.sub(r'-{2,}', '-', name).strip('-')
    name = re.sub(r'[^\w\u4e00-\u9fff.-]', '', name)
    if not name:
        name = 'section'
    if name.split('.')[0].lower() in RESERVED:
        name = f'page-{name}'
    return name + suffix


def unique_names(titles: list[str]) -> list[str]:
    seen: dict[str, int] = {}
    out = []
    for title in titles:
        name = safe_filename(title)
        if name in seen:
            seen[name] += 1
            stem = name[:-len('.md')]
            name = f'{stem}-{seen[name]}.md'
        else:
            seen[name] = 1
        out.append(name)
    return out


def collect_images(text: str, source_dir: Path) -> tuple[str, list[str], list[str]]:
    """Return (text unchanged, present relative images, missing relative images)."""
    present: list[str] = []
    missing: list[str] = []
    for _, target in IMAGE.findall(text):
        if target.startswith(('http://', 'https://', 'data:')):
            continue
        (present if (source_dir / target).is_file() else missing).append(target)
    return text, sorted(set(present)), sorted(set(missing))


def rewrite_images(text: str, _source_dir: Path) -> tuple[str, list[str]]:
    """Point local images at the bundle's flat images/ folder."""
    copied: list[str] = []

    def repl(match: re.Match) -> str:
        alt, target = match.group(1), match.group(2)
        if target.startswith(('http://', 'https://', 'data:')):
            return match.group(0)
        name = Path(target).name
        copied.append(f'{IMAGE_DIR}/{name}')
        return f'![{alt}]({IMAGE_DIR}/{name})'

    return IMAGE.sub(repl, text), sorted(set(copied))


def document_title(text: str) -> str | None:
    """Return the leading level-1 heading when the file opens with it."""
    for line in text.splitlines():
        if not line.strip():
            continue
        match = HEADING.match(line)
        return match.group(1).strip() if match else None
    return None


def rewrite_internal_links(text: str, page_names: set[str], depth: int = 0) -> str:
    """Keep links to bundle pages; turn everything else into a code path.

    Repo-relative targets such as ``stage3/FLASH_UPDATE_DESIGN.md`` or
    ``../AGENTS.md`` do not exist inside the imported Notion workspace, so a
    live link would just be broken. Code text keeps the reference readable.
    """
    spans: list[str] = []

    def hide(match: re.Match) -> str:
        spans.append(match.group(0))
        return f'\x00{len(spans) - 1}\x00'

    protected = CODE_SPAN.sub(hide, text)

    def repl(match: re.Match) -> str:
        label, target = match.group(1), match.group(2)
        if target.startswith(('http://', 'https://', 'mailto:', 'data:', '#')):
            return match.group(0)
        path, _, _anchor = target.partition('#')
        clean = re.sub(r'^(?:\.{1,2}/)+', '', path.strip())
        if clean in page_names:
            return match.group(0)
        return f'`{clean}`' if clean else label

    out = MD_LINK.sub(repl, protected)
    for index, span in enumerate(spans):
        out = out.replace(f'\x00{index}\x00', span)
    return out


def build_bundle(text: str, source_dir: Path, out_dir: Path) -> Path:
    title = document_title(text)
    try:
        front, sections = split_document(text, title=title)
    except ValueError:
        # A single-heading document: keep its heading as the one page.
        front, sections = split_document(text)
    names = unique_names([s.title for s in sections])

    images: list[str] = []
    for section in sections:
        _, present, missing = collect_images(section.body, source_dir)
        if missing:
            raise ValueError('missing images: ' + ', '.join(missing))
        images.extend(present)

    if out_dir.exists():
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True)
    image_out = out_dir / IMAGE_DIR
    image_out.mkdir()
    seen: set[str] = set()
    for rel in images:
        target = Path(rel).name
        if target in seen:
            continue
        seen.add(target)
        shutil.copyfile(source_dir / rel, image_out / target)

    for section, name in zip(sections, names):
        body, _ = rewrite_images(section.body, source_dir)
        body = rewrite_internal_links(body, set(names))
        (out_dir / name).write_text(body + '\n', encoding='utf-8')

    index = [f'# {_title_from(front)}', '',
             '本页为总索引。以下每一章是独立子页面，已按原报告顺序排列。', '']
    if '|' in front:
        table = front[front.index('|'):] if '|' in front else ''
        if table.strip():
            index.append('## 阅读导引')
            index.append('')
            index.append(table.strip())
            index.append('')
    index.append('## 章节')
    index.append('')
    for section, name in zip(sections, names):
        index.append(f'- [{section.title}]({name})')
    index.append('')
    (out_dir / INDEX_NAME).write_text('\n'.join(index), encoding='utf-8')
    return out_dir


def _title_from(front: str) -> str:
    for line in front.splitlines():
        match = HEADING.match(line)
        if match:
            return match.group(1).strip()
    return 'RISC-V SoC'


def write_zip(out_dir: Path) -> Path:
    archive = out_dir.with_suffix('.zip')
    if archive.exists():
        archive.unlink()
    with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED) as zf:
        for path in sorted(out_dir.rglob('*')):
            if path.is_file():
                zf.write(path, path.relative_to(out_dir).as_posix())
    return archive


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'docs/report.md')
    parser.add_argument('--out', type=Path, default=ROOT / 'build/notion')
    parser.add_argument('--no-zip', action='store_true')
    args = parser.parse_args()
    text = args.source.read_text(encoding='utf-8')
    out = build_bundle(text, args.source.parent, args.out)
    pages = [p for p in out.glob('*.md') if p.name != INDEX_NAME]
    print(f'{len(pages)} pages + index -> {out}')
    if not args.no_zip:
        print(f'zip -> {write_zip(out)}')


if __name__ == '__main__':
    main()
