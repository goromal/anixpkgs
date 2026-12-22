{
  overlays ? [ ],
  ...
}@args:
let
  lock = builtins.fromJSON (builtins.readFile ./flake.lock);
  flake-compat = builtins.fetchTarball {
    url = "https://github.com/edolstra/flake-compat/archive/${lock.nodes.flake-compat.locked.rev}.tar.gz";
    sha256 = lock.nodes.flake-compat.locked.narHash;
  };
  inherit ((import flake-compat { src = ./.; }).defaultNix) inputs;
in
# Forward caller arguments (notably `system`) to nixpkgs rather than merging
# them into the resulting package set.
import inputs.nixpkgs (
  builtins.removeAttrs args [ "overlays" ]
  // {
    overlays = [ (import ./overlay.nix) ] ++ overlays;
  }
)
