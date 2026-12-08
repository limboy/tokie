#!/usr/bin/env python3
"""Unit tests for scripts/appcast.py."""

from __future__ import annotations

import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

from scripts import appcast


class AppcastTests(unittest.TestCase):
    def test_build_numbers_are_monotonic_and_above_dev_default(self) -> None:
        versions = [
            "0.0.1-alpha.1",
            "0.0.1-beta.1",
            "0.0.1-rc.1",
            "0.0.1",
            "0.1.0",
            "v0.2.0-beta.2",
            "v0.2.0",
            "1.0.0",
        ]
        builds = [appcast.compute_build_number(v) for v in versions]
        self.assertTrue(all(b > 1 for b in builds))
        self.assertEqual(builds, sorted(builds))
        self.assertEqual(len(builds), len(set(builds)))
        self.assertEqual(appcast.compute_build_number("0.0.1"), 199)
        self.assertEqual(appcast.compute_build_number("0.1.0"), 100099)
        self.assertEqual(appcast.compute_build_number("0.2.0"), 200099)

    def test_invalid_semver_raises(self) -> None:
        for bad in ["", "1.0", "0.1000.0", "latest", "1.2.3.4"]:
            with self.assertRaises(ValueError):
                appcast.compute_build_number(bad)

    def test_extract_changelog_section(self) -> None:
        changelog = """# Changelog

## [Unreleased]
- Unreleased item

## [0.2.0] - 2026-12-10
### Added
- Auto-update support via Sparkle 2

## v0.1.0 (2026-12-01)
- Initial release
"""
        sec = appcast.extract_changelog_section(changelog, "v0.2.0")
        self.assertIsNotNone(sec)
        self.assertIn("Auto-update support via Sparkle 2", sec)
        self.assertNotIn("Initial release", sec)

        sec_old = appcast.extract_changelog_section(changelog, "0.1.0")
        self.assertEqual(sec_old, "- Initial release")
        self.assertIsNone(appcast.extract_changelog_section(changelog, "9.9.9"))

    def test_markdown_to_html_escapes_html_and_cdata(self) -> None:
        md = """## Highlights
- Added `auto-update` with **Sparkle** and *dark mode*
- Fixed <script>alert(1)</script> & [link](https://example.com) and [`code`](https://example.com) and [bad](javascript:alert(1))
"""
        rendered = appcast.markdown_to_html(md)
        self.assertIn("<h3>Highlights</h3>", rendered)
        self.assertIn("<code>auto-update</code>", rendered)
        self.assertIn("<strong>Sparkle</strong>", rendered)
        self.assertIn("<em>dark mode</em>", rendered)
        self.assertIn("&lt;script&gt;alert(1)&lt;/script&gt;", rendered)
        self.assertIn('<a href="https://example.com">link</a>', rendered)
        self.assertIn('<a href="https://example.com"><code>code</code></a>', rendered)
        self.assertNotIn("\x00", rendered)
        self.assertNotIn("javascript:", rendered)

        xml_text = appcast.generate_appcast(
            version="0.2.1",
            build="200199",
            download_url="https://example.com/Tokie-0.2.1.zip",
            signature="sig",
            length="123",
            notes_markdown=md,
        )
        ET.fromstring(xml_text)

    def test_generate_merges_previous_releases_cumulatively_and_deduplicates(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = Path(tmpdir)
            first_xml = appcast.generate_appcast(
                version="0.1.0",
                build="100099",
                download_url="https://example.com/Tokie-0.1.0.zip",
                signature="sig1",
                length="1000",
                notes_markdown="- Initial release",
                release_url="https://example.com/releases/v0.1.0",
                pub_date="Tue, 08 Dec 2026 12:00:00 +0000",
            )
            prev_path = tmp / "prev.xml"
            prev_path.write_text(first_xml, encoding="utf-8")

            second_xml = appcast.generate_appcast(
                version="0.2.0",
                build="200099",
                download_url="https://example.com/Tokie-0.2.0.zip",
                signature="sig2",
                length="2000",
                notes_markdown="- Added changelog in update UI\n- Bug fixes ]]>",
                release_url="https://example.com/releases/v0.2.0",
                previous_appcast=prev_path,
                pub_date="Wed, 09 Dec 2026 12:00:00 +0000",
            )
            root = ET.fromstring(second_xml)
            items = root.findall("./channel/item")
            self.assertEqual(len(items), 2)
            latest_desc = items[0].findtext("description") or ""
            self.assertIn('data-sparkle-version="200099"', latest_desc)
            self.assertIn('data-sparkle-version="100099"', latest_desc)
            self.assertIn("Added changelog in update UI", latest_desc)
            self.assertIn("Initial release", latest_desc)
            self.assertIn(".sparkle-installed-version ~ .release", latest_desc)

            # Re-running generation for 0.2.0 must deduplicate instead of adding a 3rd item
            second_path = tmp / "second.xml"
            second_path.write_text(second_xml, encoding="utf-8")
            rerun_xml = appcast.generate_appcast(
                version="0.2.0",
                build="200099",
                download_url="https://example.com/Tokie-0.2.0.zip",
                signature="sig2b",
                length="2001",
                notes_markdown="- Updated release notes",
                previous_appcast=second_path,
            )
            rerun_items = ET.fromstring(rerun_xml).findall("./channel/item")
            self.assertEqual(len(rerun_items), 2)
            rerun_desc = rerun_items[0].findtext("description") or ""
            self.assertIn("Updated release notes", rerun_desc)
            self.assertEqual(rerun_desc.count('data-sparkle-version="200099"'), 1)


if __name__ == "__main__":
    unittest.main()
