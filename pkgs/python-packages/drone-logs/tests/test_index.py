import json
import os

from drone_logs import index


def touch(path, mtime):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write("x")
    os.utime(path, (mtime, mtime))


def test_sessions_and_window(tmp_path):
    sd = tmp_path / "sessions"
    sd.mkdir()
    (sd / "20261208T050906Z.json").write_text(json.dumps(
        {"id": "20261208T050906Z", "armed_utc": "2026-12-08T05:09:06Z", "disarmed_utc": None,
         "closed_by": None}))
    (sd / "20261208T050803Z.json").write_text(json.dumps(
        {"id": "20261208T050803Z", "armed_utc": "2026-12-08T05:08:03Z",
         "disarmed_utc": "2026-12-08T05:08:40Z", "closed_by": "disarm"}))
    (sd / ".partial.json.tmp").write_text("{")
    records = index.load_sessions(str(sd))
    assert [r["id"] for r in records] == ["20261208T050803Z", "20261208T050906Z"]
    assert index.find(records, "latest")["id"] == "20261208T050906Z"
    start, end = index.window(records[0], 30.0)
    assert end - start == 37 + 60
    # A session in progress ends now.
    _, end = index.window(records[1], 0.0, now=1e10)
    assert end == 1e10


def test_select_keeps_files_written_during_the_window(tmp_path):
    src = tmp_path / "src"
    touch(str(src / "before.bin"), 100.0)        # finished before the flight
    touch(str(src / "during.bin"), 150.0)
    touch(str(src / "sub" / "spanning.mcap"), 400.0)  # opened before, written after start
    touch(str(src / "after.bin"), 500.0)         # created after the flight
    births = {str(src / "during.bin"): 120.0, str(src / "sub" / "spanning.mcap"): 50.0,
              str(src / "after.bin"): 450.0}
    got = index.select(str(src), 110.0, 200.0, births=lambda paths: {p: births.get(p, 0.0) for p in paths})
    assert got == ["during.bin", "sub/spanning.mcap"]


def test_manifest_lists_sources_and_configs(tmp_path):
    src = tmp_path / "gw"
    touch(str(src / "dataflash" / "a.bin"), 1e9)
    conf = tmp_path / "gateway.toml"
    conf.write_text("log_mode = 'while_armed'\n")
    cfg = {"sessions_dir": str(tmp_path / "none"), "sources": {"gateway": str(src), "missing": "/nonexistent"},
           "configs": {"gateway.toml": str(conf)}}
    record = {"id": "x", "armed_utc": "2001-09-09T01:46:40Z", "disarmed_utc": None}
    m = index.manifest(cfg, record, 0.0, now=2e9)
    assert m["sources"]["gateway"]["files"] == ["dataflash/a.bin"]
    assert m["sources"]["missing"]["files"] == []
    assert m["configs"]["gateway.toml"]["content"].startswith("log_mode")
