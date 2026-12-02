{
  callPackage,
  pytestCheckHook,
  buildPythonPackage,
  aapis-py,
  grpcio,
  requests,
  click,
}:
callPackage ../pythonPkgFromScript.nix {
  pname = "oura_sleep_report";
  version = "1.0.0";
  description = "Report Oura ring sleep to the tactical server.";
  script-file = ./report.py;
  test-dir = ./tests;
  inherit pytestCheckHook buildPythonPackage;
  propagatedBuildInputs = [
    aapis-py
    grpcio
    requests
    click
  ];
  checkPkgs = [ ];
  longDescription = ''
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
  '';
  subCmds = [
    "authorize"
    "report"
  ];
}
