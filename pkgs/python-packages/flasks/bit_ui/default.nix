{
  buildPythonPackage,
  setuptools,
  flask,
  pytestCheckHook,
  python,
  pkg-src,
}:
let
  pythonLibDir = "lib/python${python.passthru.pythonVersion}/site-packages";
in
buildPythonPackage rec {
  pname = "bit_ui";
  version = "0.0.1";
  pyproject = true;
  build-system = [ setuptools ];
  src = "${pkg-src}/bit_ui";
  prePatch = ''
    mkdir -p $out/${pythonLibDir}/templates
    cp templates/main.html $out/${pythonLibDir}/templates/main.html
  '';
  propagatedBuildInputs = [ flask ];
  nativeCheckInputs = [ pytestCheckHook ];
  pytestFlags = [ "tests" ];
  meta = {
    description = "Web UI to see and run a machine's bitd health and regression checks";
    longDescription = "Serves /bit, which lists the checks bitctl reports, worst first, with their details and remediation, and runs one named check at a time.";
    autoGenUsageCmd = "--help";
  };
}
