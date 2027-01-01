import tempfile
import unittest
from pathlib import Path

from build_site import build, find_pages

TEMPLATE = Path(__file__).with_name("index.html")


class BuildSiteTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.source = Path(tmp.name) / "source"
        self.out = Path(tmp.name) / "out"
        self.source.mkdir()
        self.out.mkdir()

    def write(self, name, text):
        path = self.source / name
        path.parent.mkdir(exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def test_finds_files_and_directories_sorted_by_title(self):
        self.write("z.html", "<title>apples\n &amp; pears</title>")
        self.write(
            "trip/index.html",
            '<title>Trip</title><meta name="description" content="Two weeks">'
            "<svg><title>Icon</title></svg>",
        )
        self.write("trip/map.html", "<title>Not listed</title>")
        self.write("assets/style.css", "")
        self.write("README.md", "")
        pages = find_pages(self.source)
        self.assertEqual([p["title"] for p in pages], ["apples & pears", "Trip"])
        self.assertEqual([p["href"] for p in pages], ["view/z.html", "view/trip/"])
        self.assertEqual(pages[1]["description"], "Two weeks")

    def test_untitled_page_uses_file_name(self):
        self.write("some notes.html", "<p>hi</p>")
        (page,) = find_pages(self.source)
        self.assertEqual(page["title"], "some notes")
        self.assertEqual(page["href"], "view/some%20notes.html")

    def test_build_escapes_titles_and_copies_assets(self):
        self.write("a.html", "<title>&lt;em&gt; \"x\"</title>")
        self.write("trip/index.html", "<title>Trip</title>")
        self.write("trip/photo.svg", "<svg/>")
        self.write("README.md", "")
        build(self.source, TEMPLATE, self.out)
        index = (self.out / "index.html").read_text(encoding="utf-8")
        self.assertIn("&lt;em&gt; &quot;x&quot;", index)
        self.assertNotIn("<em>", index)
        self.assertNotIn("@ITEMS@", index)
        self.assertTrue((self.out / "view/trip/photo.svg").is_file())
        self.assertFalse((self.out / "view/README.md").exists())

    def test_empty_source_builds(self):
        build(self.source, TEMPLATE, self.out)
        self.assertNotIn("<li ", (self.out / "index.html").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
