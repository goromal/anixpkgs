{
  buildPythonPackage,
  setuptools,
  flask,
  werkzeug,
  pytestCheckHook,
  python,
  pkg-src,
}:
let
  pythonLibDir = "lib/python${python.passthru.pythonVersion}/site-packages";
in
buildPythonPackage rec {
  pname = "budget_ui";
  version = "0.0.0";
  pyproject = true;
  build-system = [ setuptools ];
  src = "${pkg-src}/budget_ui";
  prePatch = ''
    # The source symlinks the shared JS to ../../shared, which is outside src.
    cp --remove-destination ${pkg-src}/shared/agent_composer.js static/agent_composer.js
    cp --remove-destination ${pkg-src}/shared/agent_terminal.js static/agent_terminal.js
    mkdir -p $out/${pythonLibDir}/templates
    cp main.html $out/${pythonLibDir}/templates/main.html
    cp upload_config.html $out/${pythonLibDir}/templates/upload_config.html
    mkdir -p $out/${pythonLibDir}/static
    cp budget_agent_panel.js budget_agent_panel.css static/agent_composer.js static/agent_terminal.js $out/${pythonLibDir}/static/
  '';
  propagatedBuildInputs = [
    flask
    werkzeug
  ];
  nativeCheckInputs = [ pytestCheckHook ];
  pytestFlags = [ "tests" ];
  meta = {
    description = "Provides an easy interface for doing the budget.";
    longDescription = "Must be run on a server with the `budget_report` tool.";
    autoGenUsageCmd = "--help";
  };
}
