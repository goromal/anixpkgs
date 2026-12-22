let
  nixos-version = (builtins.readFile ../../NIXOS_VERSION);
  anixpkgs-version = (builtins.readFile ../../ANIX_VERSION);
  anixpkgs-meta = (builtins.readFile ../../ANIX_META);
  emulatedAarch64SdlTestsOverlay = _final: prev: {
    # QEMU user-mode emulation does not preserve posix_spawn's synchronous
    # ENOENT result, and SDL's rwlock stress test can time out under emulation.
    # Keep the other SDL tests while allowing AArch64 remote builders.
    sdl3 = prev.sdl3.overrideAttrs (
      _:
      prev.lib.optionalAttrs prev.stdenv.hostPlatform.isAarch64 {
        checkPhase = ''
          runHook preCheck
          ctest --output-on-failure -E '^(testrwlock|testprocess)$'
          runHook postCheck
        '';
      }
    );
    # Python tests that only fail under QEMU:
    # - imageio: the ffmpeg children run as qemu-aarch64, so the
    #   process-termination test can't find them by name ("assert 0 == 2").
    # - cvxpy: emulated SCIPY hits its tiny time limit before finding any
    #   feasible point, so the solve errors instead of reporting the limit.
    pythonPackagesExtensions =
      prev.pythonPackagesExtensions
      ++ prev.lib.optionals prev.stdenv.hostPlatform.isAarch64 [
        (_pyFinal: pyPrev: {
          imageio = pyPrev.imageio.overridePythonAttrs (old: {
            disabledTests = (old.disabledTests or [ ]) ++ [ "test_process_termination" ];
          });
          cvxpy = pyPrev.cvxpy.overridePythonAttrs (old: {
            disabledTests = (old.disabledTests or [ ]) ++ [ "test_scipy_mi_time_limit_reached" ];
          });
        })
      ];
  };
  # NixOS modules must instantiate package sets for the machine being built,
  # not for whichever host evaluates the configuration: an aarch64 Jetson
  # evaluated on x86_64 ATS would otherwise get x86_64 anixpkgs binaries.
  # Modules use `(import ./dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system`;
  # standalone callers keep the plain attrset, which follows builtins.currentSystem.
  mkDependencies = systemArgs: rec {
    inherit local-build;
    inherit nixos-version; # Should match the channel in <nixpkgs>
    inherit anixpkgs-version;
    inherit anixpkgs-meta;
    inherit emulatedAarch64SdlTestsOverlay;
    inherit anixpkgs-src;
    anixpkgs = import anixpkgs-src (
      systemArgs
      // {
        overlays = [ emulatedAarch64SdlTestsOverlay ];
      }
    );
    unstable =
      let
        lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
      in
      import (fetchTarball {
        url = "https://github.com/NixOS/nixpkgs/archive/${lock.nodes.nixpkgs-unstable.locked.rev}.tar.gz";
        sha256 = lock.nodes.nixpkgs-unstable.locked.narHash;
      }) systemArgs;
    # ROS2 package set from nix-ros-overlay, built on its own pinned nixpkgs
    # (required for compatibility and for ros.cachix.org binary cache hits).
    ros-pkgs =
      let
        lock = builtins.fromJSON (builtins.readFile ../../flake.lock);
      in
      import (fetchTarball {
        url = "https://github.com/lopsided98/nix-ros-overlay/archive/${lock.nodes.nix-ros-overlay.locked.rev}.tar.gz";
        sha256 = lock.nodes.nix-ros-overlay.locked.narHash;
      }) systemArgs;
    service-ports = import ./service-ports.nix;
  };
  local-build = false;
  anixpkgs-src =
    if local-build then
      # builtins.path explicitly registers the source tree in the Nix store, which is
      # required when running via `nix build .#...` (flake evaluation): Nix copies the
      # flake source into the store, so the relative path ../../. would resolve to a
      # /nix/store/HASH path. flake-compat's builtins.storePath then fails because the
      # sed-modified tree has a different hash. builtins.path forces a fresh store
      # registration of the current (modified) tree, making builtins.storePath succeed.
      builtins.path {
        path = ../../.;
        name = "anixpkgs-source";
        filter = p: t: baseNameOf p != ".git" && baseNameOf p != "result";
      }
    else
      (builtins.fetchTarball "https://github.com/goromal/anixpkgs/archive/refs/tags/v${anixpkgs-version}.tar.gz");
in
mkDependencies { }
// {
  forSystem = system: mkDependencies { inherit system; };
}
