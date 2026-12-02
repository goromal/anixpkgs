import datetime

from aapis.tactical.v1 import tactical_pb2

from oura_sleep_report import cli

FULL = tactical_pb2.SurveyQuestionResultType.SURVEY_QUESTION_RESULT_TYPE_FULL_CREDIT
PARTIAL = tactical_pb2.SurveyQuestionResultType.SURVEY_QUESTION_RESULT_TYPE_PARTIAL_CREDIT
NONE = tactical_pb2.SurveyQuestionResultType.SURVEY_QUESTION_RESULT_TYPE_NO_CREDIT


def _period(type_, seconds, day="2026-12-01"):
    return {"day": day, "type": type_, "total_sleep_duration": seconds}


def test_naps_do_not_count():
    periods = [_period("long_sleep", 5 * 3600), _period("late_nap", 2 * 3600)]
    assert cli._night_sleep_seconds(periods) == 5 * 3600
    assert cli._result_type(cli._night_sleep_seconds(periods)) == NONE


def test_split_night_is_summed():
    periods = [_period("long_sleep", 4 * 3600), _period("long_sleep", 3 * 3600)]
    assert cli._result_type(cli._night_sleep_seconds(periods)) == FULL


def test_thresholds_are_inclusive():
    assert cli._result_type(7 * 3600) == FULL
    assert cli._result_type(7 * 3600 - 1) == PARTIAL
    assert cli._result_type(6 * 3600) == PARTIAL
    assert cli._result_type(6 * 3600 - 1) == NONE


def test_no_night_sleep_is_none():
    assert cli._night_sleep_seconds([]) is None
    assert cli._night_sleep_seconds([_period("late_nap", 3600)]) is None


def test_fetch_filters_to_day_and_paginates(monkeypatch):
    pages = [
        {"data": [_period("long_sleep", 1, "2026-11-30")], "next_token": "t"},
        {"data": [_period("long_sleep", 2, "2026-12-01")], "next_token": None},
    ]
    seen = []

    class Resp:
        ok = True

        def __init__(self, body):
            self._body = body

        def json(self):
            return self._body

    def fake_get(url, headers, params, timeout):
        seen.append(dict(params))
        return Resp(pages[len(seen) - 1])

    monkeypatch.setattr(cli.requests, "get", fake_get)
    periods = cli._fetch_sleep_periods("tok", datetime.date(2026, 12, 1))
    assert [p["total_sleep_duration"] for p in periods] == [2]
    assert seen[1]["next_token"] == "t"
