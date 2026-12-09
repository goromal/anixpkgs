{
  lib,
  python313Packages,
  rsync,
  openssh,
  coreutils,
}:
python313Packages.buildPythonApplication {
  pname = "drone-logs";
  version = "0.1.0";
  pyproject = true;
  src = ./.;
  build-system = [ python313Packages.setuptools ];
  nativeCheckInputs = [ python313Packages.pytestCheckHook ];
  pythonImportsCheck = [ "drone_logs" ];
  # rsync and ssh for the pull side, stat (birth times) for the index side;
  # appended, so the system's own ssh (and its configuration) wins.
  makeWrapperArgs = [
    "--suffix PATH : ${
      lib.makeBinPath [
        rsync
        openssh
        coreutils
      ]
    }"
  ];
  meta = {
    description = "Index and pull a drone's flight-session logs";
    longDescription = ''
      `drone-logs-index` runs on the drone and lists flight sessions (recorded
      by the autopilot gateway) or one session's files across every registered
      log source. `drone-logs` runs on a personal machine and pulls a session
      over SSH and rsync into `flights/<session>/<source>/`, with a manifest
      and the service configurations in use. See the drone SITL README in
      `pkgs/nixos/sitl-envs/`.
    '';
    autoGenUsageCmd = "--help";
    mainProgram = "drone-logs";
  };
}
