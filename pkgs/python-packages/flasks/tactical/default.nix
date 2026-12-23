{
  buildPythonPackage,
  setuptools,
  pkg-src,
  lib,
  makeWrapper,
  click,
  aapis-py,
  grpcio,
  flask,
  colorama,
  statsd,
  aiosqlite,
  aiofiles,
  wiki-tools,
  task-tools,
  service-ports,
  sqlalchemy,
}:
buildPythonPackage rec {
  pname = "daily_tactical_server";
  version = "0.0.0";
  pyproject = true;
  build-system = [ setuptools ];
  src = "${pkg-src}/tactical";
  buildInputs = [ makeWrapper ];
  propagatedBuildInputs = [
    click
    aapis-py
    grpcio
    flask
    colorama
    statsd
    aiosqlite
    aiofiles
    wiki-tools
    task-tools
    sqlalchemy
  ];
  postInstall = ''
    wrapProgram $out/bin/tacticald \
      --add-flags "--server-port ${builtins.toString service-ports.tactical.insecure} --web-port ${builtins.toString service-ports.tactical.web}"
    wrapProgram $out/bin/tactical \
      --add-flags "--port ${builtins.toString service-ports.tactical.insecure}"
  '';
  doCheck = false;
  meta = {
    description = "Daemon + CLI for managing a daily tactical webpage.";
    longDescription = ''
      [Source](https://github.com/goromal/flasks/tree/master/tactical)
    '';
  };
}
