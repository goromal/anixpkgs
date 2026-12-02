"""Report Oura ring sleep to the tactical server's "Adequate sleep" question.

Sums the total_sleep_duration of the day's long_sleep periods (naps and
other short periods are ignored) and submits full credit for >= 7 hours,
partial credit for >= 6 hours, no credit otherwise, to the "Adequate sleep"
question of the "Misc. Care" survey. Oura attributes a night's sleep to the day you wake up, matching
the survey's "Did you sleep >= 7 hours last night?" phrasing.

The tactical server keeps the highest result submitted for a question, so
re-running is safe: a later run (or a manual "Yes" in the survey form) can
only raise the day's result, never lower it.

Oura rotates refresh tokens on every use, so the token file must not live
anywhere that gets overwritten by a sync (e.g. ~/secrets).
"""

import os
import sys
import json
import asyncio
import datetime
import urllib.parse

import click
import requests
from grpc import aio
from aapis.tactical.v1 import tactical_pb2_grpc, tactical_pb2

SURVEY_NAME = "Misc. Care"
QUESTION_NAME = "Adequate sleep"
FULL_CREDIT_SECONDS = 7 * 60 * 60
PARTIAL_CREDIT_SECONDS = 6 * 60 * 60

AUTHORIZE_URL = "https://cloud.ouraring.com/oauth/authorize"
TOKEN_URL = "https://api.ouraring.com/oauth/token"
SLEEP_URL = "https://api.ouraring.com/v2/usercollection/sleep"
SCOPES = "daily"
HTTP_TIMEOUT = 30


def _load_client(path):
    with open(os.path.expanduser(path)) as f:
        client = json.load(f)
    for key in ("client_id", "client_secret", "redirect_uri"):
        if not client.get(key):
            raise click.ClickException(f"{path} is missing '{key}'")
    return client


def _save_tokens(path, tokens):
    """Atomically persist tokens; a lost write would orphan the rotated
    refresh token and force a re-authorize."""
    path = os.path.expanduser(path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(tokens, f, indent=2)
    os.replace(tmp, path)


def _token_request(client, **data):
    response = requests.post(
        TOKEN_URL,
        data={
            "client_id": client["client_id"],
            "client_secret": client["client_secret"],
            **data,
        },
        timeout=HTTP_TIMEOUT,
    )
    if not response.ok:
        raise click.ClickException(
            f"Oura token request failed ({response.status_code}): {response.text}"
        )
    return response.json()


def _refresh_access_token(client, token_file):
    path = os.path.expanduser(token_file)
    if not os.path.isfile(path):
        raise click.ClickException(
            f"No token file at {token_file}; run `oura_sleep_report authorize` first"
        )
    with open(path) as f:
        tokens = json.load(f)
    tokens = _token_request(
        client, grant_type="refresh_token", refresh_token=tokens["refresh_token"]
    )
    _save_tokens(token_file, tokens)
    return tokens["access_token"]


def _fetch_sleep_periods(access_token, day):
    """Fetch every sleep period Oura attributes to `day`. The query window is
    padded by a day on each side and filtered client-side so the result does
    not depend on whether the API's end_date bound is inclusive."""
    params = {
        "start_date": (day - datetime.timedelta(days=1)).isoformat(),
        "end_date": (day + datetime.timedelta(days=1)).isoformat(),
    }
    periods = []
    while True:
        response = requests.get(
            SLEEP_URL,
            headers={"Authorization": f"Bearer {access_token}"},
            params=params,
            timeout=HTTP_TIMEOUT,
        )
        if not response.ok:
            raise click.ClickException(
                f"Oura sleep request failed ({response.status_code}): {response.text}"
            )
        body = response.json()
        periods.extend(body.get("data", []))
        if not body.get("next_token"):
            break
        params["next_token"] = body["next_token"]
    return [p for p in periods if p.get("day") == day.isoformat()]


def _night_sleep_seconds(periods):
    """Total sleep across the day's long_sleep periods; returns None when
    there are none (ring not worn or not yet synced)."""
    nights = [p for p in periods if p.get("type") == "long_sleep"]
    if not nights:
        return None
    return sum(p.get("total_sleep_duration") or 0 for p in nights)


def _result_type(sleep_seconds):
    if sleep_seconds >= FULL_CREDIT_SECONDS:
        return tactical_pb2.SurveyQuestionResultType.SURVEY_QUESTION_RESULT_TYPE_FULL_CREDIT
    if sleep_seconds >= PARTIAL_CREDIT_SECONDS:
        return tactical_pb2.SurveyQuestionResultType.SURVEY_QUESTION_RESULT_TYPE_PARTIAL_CREDIT
    return tactical_pb2.SurveyQuestionResultType.SURVEY_QUESTION_RESULT_TYPE_NO_CREDIT


async def _submit(port, date, result_type):
    async with aio.insecure_channel(f"localhost:{port}") as channel:
        stub = tactical_pb2_grpc.TacticalServiceStub(channel)
        response = await stub.SubmitSurveyResult(
            tactical_pb2.SubmitSurveyResultRequest(
                result=tactical_pb2.SurveyResult(
                    year=date.year,
                    month=date.month,
                    day=date.day,
                    survey_name=SURVEY_NAME,
                    results=[
                        tactical_pb2.SurveyQuestionResult(
                            question_name=QUESTION_NAME,
                            result=result_type,
                        )
                    ],
                )
            )
        )
    return response.success


@click.group()
@click.pass_context
@click.option(
    "--client-secrets",
    type=click.Path(),
    default="~/secrets/oura/client_secrets.json",
    show_default=True,
    help="JSON with client_id, client_secret, and redirect_uri of your Oura API app",
)
@click.option(
    "--token-file",
    type=click.Path(),
    default="~/.local/state/oura_sleep_report/tokens.json",
    show_default=True,
    help="Where the rotating OAuth tokens are kept (must not be overwritten by syncs)",
)
def cli(ctx: click.Context, client_secrets, token_file):
    """Report Oura ring sleep to the tactical server."""
    ctx.obj = {"client_secrets": client_secrets, "token_file": token_file}


@cli.command()
@click.pass_context
def authorize(ctx: click.Context):
    """One-time OAuth consent; stores the initial refresh token."""
    client = _load_client(ctx.obj["client_secrets"])
    url = AUTHORIZE_URL + "?" + urllib.parse.urlencode(
        {
            "response_type": "code",
            "client_id": client["client_id"],
            "redirect_uri": client["redirect_uri"],
            "scope": SCOPES,
            "state": os.urandom(8).hex(),
        }
    )
    print("Open this URL in any browser and approve access:\n")
    print(f"  {url}\n")
    print("You will be redirected to your redirect URI (it may fail to load; that's fine).")
    redirected = click.prompt("Paste the full URL you were redirected to")
    query = urllib.parse.parse_qs(urllib.parse.urlparse(redirected.strip()).query)
    if "code" not in query:
        raise click.ClickException(f"No authorization code in that URL: {query}")
    tokens = _token_request(
        client,
        grant_type="authorization_code",
        code=query["code"][0],
        redirect_uri=client["redirect_uri"],
    )
    _save_tokens(ctx.obj["token_file"], tokens)
    print(f"Authorized; tokens saved to {ctx.obj['token_file']}")


@cli.command()
@click.pass_context
@click.option(
    "--report-date",
    type=str,
    default=None,
    help="Local date (YYYY-MM-DD) whose preceding night to report; defaults to today",
)
@click.option("--tactical-port", type=int, default=60060, show_default=True)
@click.option("--dry-run", is_flag=True, help="Fetch and score, but don't submit")
def report(ctx: click.Context, report_date, tactical_port, dry_run):
    """Score a night's sleep and submit it to the tactical server."""
    day = (
        datetime.date.fromisoformat(report_date)
        if report_date is not None
        else datetime.date.today()
    )
    client = _load_client(ctx.obj["client_secrets"])
    access_token = _refresh_access_token(client, ctx.obj["token_file"])
    sleep_seconds = _night_sleep_seconds(_fetch_sleep_periods(access_token, day))
    if sleep_seconds is None:
        print(f"No long_sleep period recorded for {day.isoformat()}; not submitting")
        return

    result_type = _result_type(sleep_seconds)
    credit = tactical_pb2.SurveyQuestionResultType.Name(result_type)
    hours, minutes = divmod(sleep_seconds // 60, 60)
    print(f"Slept {hours}h{minutes:02d}m the night before {day.isoformat()}; reporting {credit}")
    if dry_run:
        print("Dry run; not submitting.")
        return

    try:
        success = asyncio.run(_submit(tactical_port, day, result_type))
    except Exception as e:
        print(f"Failed to reach tactical server on port {tactical_port}: {e}")
        sys.exit(1)
    if not success:
        print("Tactical server rejected the survey result")
        sys.exit(1)


def main():
    cli()


if __name__ == "__main__":
    main()
