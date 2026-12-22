{
  config,
  pkgs,
  lib,
  ...
}:
with (import ../../nixos/dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
{
  options.services.folio-mcp = {
    enable = lib.mkEnableOption "folio MCP server for local coding agents";
  };

  config = lib.mkIf config.services.folio-mcp.enable {
    environment.systemPackages = [ anixpkgs.folio-mcp ];
  };
}
