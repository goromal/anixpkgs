from datetime import datetime

import pytest

from goromail.cli import process_keyword

DATE = datetime(2026, 12, 31, 14, 5, 9)


class FakeNotion:
    def __init__(self):
        self.items = []

    def append_blocks(self, page_id, text):
        self.items.append((page_id, text))


@pytest.mark.parametrize(
    "text, keyword, expected",
    [
        ("Log: took meds", "log", "[**12/31/2026 14:05**] took meds"),
        ("log: p0: fever", "log", "[::::12/31/2026 14:05::::] fever"),
        ("log: p1: fever", "log", "[:::12/31/2026 14:05:::] fever"),
        ("Sort log. took meds", "log", "[**12/31/2026 14:05**] took meds"),
        ("House: fix sink", "house", "[**12/31/2026**] fix sink"),
        ("house: p0: fix sink", "house", "[::::12/31/2026::::] fix sink"),
        ("Sort house. fix sink", "house", "[**12/31/2026**] fix sink"),
    ],
)
def test_only_log_entries_are_stamped_with_time(text, keyword, expected):
    notion = FakeNotion()
    assert process_keyword(text, DATE, keyword, notion, "page") is True
    assert notion.items == [("page", expected)]
