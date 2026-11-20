import tempfile
import unittest
from pathlib import Path

import export_notion_bundle as bundle


DOC = """# 总标题

导语段落。

## 目录表

| 想知道什么 | 去 |
|---|---|
| 一件事 | 1.1 |

---

# 第 1 章 定位

正文一。

![时钟波形](waveforms/clock_reset.png)

```powershell
.\\script\\build.ps1
```

## 1.1 一句话

正文二，见 [第 2 章](#第-2-章-思路)。

# 第 2 章 思路

正文三。

## P1 原则一

- 要点 A
- 要点 B

# 附录 A 术语

术语表。

# 附录 B 波形

![缓存波形](waveforms/cache_hit.png)
"""


class SplitTest(unittest.TestCase):
    def test_front_matter_and_sections(self):
        front, sections = bundle.split_document(DOC, title='总标题')
        self.assertIn('# 总标题', front)
        self.assertIn('一件事', front)
        self.assertNotIn('正文一', front)
        self.assertEqual([s.title for s in sections],
                         ['第 1 章 定位', '第 2 章 思路', '附录 A 术语', '附录 B 波形'])

    def test_no_sections_is_error(self):
        with self.assertRaises(ValueError):
            bundle.split_document('只有正文，没有任何一级标题。\n')

    def test_title_argument_folds_document_title(self):
        front, sections = bundle.split_document(DOC, title='总标题')
        self.assertIn('# 总标题', front)
        self.assertEqual([s.title for s in sections],
                         ['第 1 章 定位', '第 2 章 思路', '附录 A 术语', '附录 B 波形'])

    def test_leading_heading_detection(self):
        self.assertEqual(bundle.document_title(DOC), '总标题')
        self.assertIsNone(bundle.document_title('前言\n\n# 章\n'))
        self.assertIsNone(bundle.document_title(''))

    def test_section_body_excludes_title_line(self):
        _, sections = bundle.split_document(DOC, title='总标题')
        self.assertTrue(sections[0].body.startswith('正文一。'))
        for section in sections:
            self.assertNotIn('# ' + section.title, section.body)

    def test_code_fence_hash_line_is_not_a_heading(self):
        text = '# 第 1 章 A\n\n```sh\n# 注释不是标题\n```\n\n正文\n'
        _, sections = bundle.split_document(text)
        self.assertEqual(len(sections), 1)
        self.assertIn('# 注释不是标题', sections[0].body)

    def test_empty_section_has_empty_body(self):
        _, sections = bundle.split_document('# 第 1 章 A\n\n# 第 2 章 B\n\n内容\n')
        self.assertEqual(sections[0].body.strip(), '')


class FilenameTest(unittest.TestCase):
    def test_sanitizes_path_separators_and_spaces(self):
        name = bundle.safe_filename('第 1 章 项目/定位：一句话')
        self.assertNotIn('/', name)
        self.assertNotIn(' ', name)
        self.assertTrue(name.endswith('.md'))

    def test_unique_names_when_sanitized_equal(self):
        names = bundle.unique_names(['第 1 章 A', '第 1 章 A'])
        self.assertEqual(len(names), 2)
        self.assertEqual(len(set(names)), 2)

    def test_windows_reserved_names_avoided(self):
        self.assertNotEqual(bundle.safe_filename('CON').lower(), 'con.md')


class ImageTest(unittest.TestCase):
    def test_relative_image_paths_become_bundle_local(self):
        out, copied = bundle.rewrite_images('![x](waveforms/a.png)', Path('/src'))
        self.assertIn('(images/a.png)', out)
        self.assertEqual(copied, ['images/a.png'])

    def test_remote_image_untouched(self):
        out, copied = bundle.rewrite_images('![x](https://e.com/a.png)', Path('/src'))
        self.assertIn('https://e.com/a.png', out)
        self.assertEqual(copied, [])

    def test_missing_image_file_reported(self):
        with tempfile.TemporaryDirectory() as tmp:
            text = '![x](waveforms/missing.png)'
            _, _, missing = bundle.collect_images(text, Path(tmp))
            self.assertEqual(missing, ['waveforms/missing.png'])

    def test_existing_image_collected(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / 'waveforms'
            src.mkdir()
            (src / 'a.png').write_bytes(b'png')
            _, present, missing = bundle.collect_images('![x](waveforms/a.png)', Path(tmp))
            self.assertEqual(present, ['waveforms/a.png'])
            self.assertEqual(missing, [])


class InternalLinkTest(unittest.TestCase):
    def test_link_to_page_becomes_bundle_link(self):
        out = bundle.rewrite_internal_links(
            '见 [第 2 章](第-2-章-思路.md)', {'第-2-章-思路.md'})
        self.assertEqual(out, '见 [第 2 章](第-2-章-思路.md)')

    def test_link_outside_bundle_becomes_code_path(self):
        out = bundle.rewrite_internal_links(
            '见 [设计稿](stage3/FLASH_UPDATE_DESIGN.md)', {'a.md'})
        self.assertEqual(out, '见 `stage3/FLASH_UPDATE_DESIGN.md`')

    def test_parent_relative_link_becomes_code_path(self):
        out = bundle.rewrite_internal_links('见 [边界](../AGENTS.md)', set())
        self.assertEqual(out, '见 `AGENTS.md`')

    def test_anchor_inside_page_stripped_when_outside(self):
        out = bundle.rewrite_internal_links('见 [片段](stage3/X.md#sec)', set())
        self.assertEqual(out, '见 `stage3/X.md`')

    def test_remote_and_code_links_untouched(self):
        text = '[a](https://e.com) 与 `[b](c.md)`'
        self.assertEqual(bundle.rewrite_internal_links(text, set()), text)


class BuildTest(unittest.TestCase):
    def build(self, tmp, doc):
        src = Path(tmp)
        (src / 'waveforms').mkdir(exist_ok=True)
        (src / 'waveforms/clock_reset.png').write_bytes(b'png')
        (src / 'waveforms/cache_hit.png').write_bytes(b'png')
        return bundle.build_bundle(doc, src, Path(tmp) / 'out')

    def test_index_and_pages_written(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = self.build(tmp, DOC)
            index = out / bundle.INDEX_NAME
            self.assertTrue(index.is_file())
            pages = sorted(p.name for p in out.glob('*.md')
                           if p.name != bundle.INDEX_NAME)
            self.assertEqual(len(pages), 4)
            text = (out / pages[0]).read_text(encoding='utf-8')
            self.assertIn('正文一', text)
            self.assertNotIn('# 第 1 章 定位', text)
            self.assertTrue((out / 'images/clock_reset.png').is_file())

    def test_index_links_every_page(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = self.build(tmp, DOC)
            index = (out / bundle.INDEX_NAME).read_text(encoding='utf-8')
            for page in out.glob('*.md'):
                if page.name == bundle.INDEX_NAME:
                    continue
                self.assertIn(page.name, index)

    def test_no_leftover_waveforms_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = self.build(tmp, DOC)
            for page in out.glob('*.md'):
                self.assertNotIn('](waveforms/', page.read_text(encoding='utf-8'))

    def test_idempotent_rebuild_clears_stale_pages(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = self.build(tmp, DOC)
            stale = out / 'stale-page.md'
            stale.write_text('old', encoding='utf-8')
            out = self.build(tmp, DOC)
            self.assertFalse(stale.exists())

    def test_missing_image_is_an_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp)
            (src / 'waveforms').mkdir()
            with self.assertRaises(ValueError):
                bundle.build_bundle(DOC, src, Path(tmp) / 'out')

    def test_repo_relative_links_not_left_broken(self):
        doc = '# 第 1 章 A\n\n见 [设计稿](stage3/FLASH_UPDATE_DESIGN.md)。\n'
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp)
            (src / 'waveforms').mkdir()
            out = bundle.build_bundle(doc, src, Path(tmp) / 'out')
            text = next(p for p in out.glob('*.md')
                        if p.name != bundle.INDEX_NAME).read_text(encoding='utf-8')
            self.assertNotIn('](stage3/', text)
            self.assertIn('`stage3/FLASH_UPDATE_DESIGN.md`', text)

    def test_zip_created_and_contains_pages(self):
        import zipfile
        with tempfile.TemporaryDirectory() as tmp:
            out = self.build(tmp, DOC)
            archive = bundle.write_zip(out)
            self.assertTrue(archive.is_file())
            with zipfile.ZipFile(archive) as zf:
                names = zf.namelist()
            self.assertTrue(any(n.endswith('.md') for n in names))
            self.assertTrue(any('images/' in n for n in names))


if __name__ == '__main__':
    unittest.main()
