# oura_sleep_report

Report Oura ring sleep to the tactical server.

Fetches the night's long_sleep periods (naps excluded) from the Oura v2
API and submits the "Adequate sleep" question of the tactical server's
"Misc. Care" survey: full credit for >= 7 hours of total sleep, partial
credit for >= 6 hours, no credit otherwise. Oura attributes a night to the day you wake up, which is the
default report date (today). Safe to re-run: the tactical server keeps the
highest result submitted per question.

Requires an Oura API application. Put its `client_id`, `client_secret`, and
`redirect_uri` in `~/secrets/oura/client_secrets.json`, then run
`oura_sleep_report authorize` once. Oura rotates refresh tokens on every
use, so they are kept in `~/.local/state/oura_sleep_report/tokens.json`
rather than in the synced `~/secrets` directory.

## Usage

```bash
Usage: oura_sleep_report [OPTIONS] COMMAND [ARGS]...

  Report Oura ring sleep to the tactical server.

Options:
  --client-secrets PATH  JSON with client_id, client_secret, and redirect_uri
                         of your Oura API app  [default:
                         ~/secrets/oura/client_secrets.json]
  --token-file PATH      Where the rotating OAuth tokens are kept (must not be
                         overwritten by syncs)  [default:
                         ~/.local/state/oura_sleep_report/tokens.json]
  --help                 Show this message and exit.

Commands:
  authorize  One-time OAuth consent; stores the initial refresh token.
  report     Score a night's sleep and submit it to the tactical server.
```

### authorize


```bash
Usage: oura_sleep_report authorize [OPTIONS]

  One-time OAuth consent; stores the initial refresh token.

Options:
  --help  Show this message and exit.
```

### report


```bash
Usage: oura_sleep_report report [OPTIONS]

  Score a night's sleep and submit it to the tactical server.

Options:
  --report-date TEXT       Local date (YYYY-MM-DD) whose preceding night to
                           report; defaults to today
  --tactical-port INTEGER  [default: 60060]
  --dry-run                Fetch and score, but don't submit
  --help                   Show this message and exit.
```

