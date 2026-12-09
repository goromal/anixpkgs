{
  writeArgparseScriptBin,
  color-prints,
  foxglove-studio,
  coreutils,
  git,
  gnutar,
  gnused,
  jq,
}:
let
  pkgname = "drone-sitl";
  printErr = "${color-prints}/bin/echo_red";
  printYlw = "${color-prints}/bin/echo_yellow";
  printGrn = "${color-prints}/bin/echo_green";
  # Foxglove's deep link for a live Foxglove WebSocket connection; a layoutId
  # parameter selects a stored layout.
  foxgloveLink = "foxglove://open?ds=foxglove-websocket&ds.url=ws%3A%2F%2Flocalhost%3A8765";
in
(writeArgparseScriptBin pkgname
  ''
    usage: ${pkgname} [options]

    Fly the drone SITL interactively: boot the SITL VM (JSON physics,
    autopilot gateway, INDI outer loop) flying the figure-8 until Ctrl-C, and
    open Foxglove connected to its ROS 2 graph. On exit the drone's logs are
    copied to the output directory (drone-logs.tar.gz).

    Options:
      -a|--anixpkgs DIR   anixpkgs checkout to build the VM from
                          [default: <anixpkgs> on NIX_PATH, else ~/sources/anixpkgs]
      -l|--local          build the VM from that checkout's own packages (a
                          copy of its tracked files with local-build = true)
                          instead of the anixpkgs release it pins
      -c|--cases LIST     cases flown in turn [lemniscate_slow,lemniscate_fast]
      -d|--drag           enable rotor drag in the physics backend
      -n|--no-foxglove    don't open Foxglove
      -L|--layout FILE    Foxglove layout to open with
                          [default: ~/data/drone/foxglove/drone-sitl-layout.json]
      -o|--out DIR        output directory [./drone-sitl-<UTC time>]

    Ports on this machine: 8765 (Foxglove WebSocket), 14550/udp (ground
    station through the gateway's relay).
  ''
  [
    {
      var = "anixpkgs_dir";
      isBool = false;
      default = "";
      flags = "-a|--anixpkgs";
    }
    {
      var = "cases";
      isBool = false;
      default = "lemniscate_slow,lemniscate_fast";
      flags = "-c|--cases";
    }
    {
      var = "local_build";
      isBool = true;
      default = "0";
      flags = "-l|--local";
    }
    {
      var = "drag";
      isBool = true;
      default = "0";
      flags = "-d|--drag";
    }
    {
      var = "no_foxglove";
      isBool = true;
      default = "0";
      flags = "-n|--no-foxglove";
    }
    {
      var = "layout_file";
      isBool = false;
      default = "";
      flags = "-L|--layout";
    }
    {
      var = "out_dir";
      isBool = false;
      default = "";
      flags = "-o|--out";
    }
  ]
  ''
    set -euo pipefail
    if [[ -z "$anixpkgs_dir" ]]; then
      anixpkgs_dir=$(nix-instantiate --find-file anixpkgs 2>/dev/null || echo "$HOME/sources/anixpkgs")
    fi
    env_file="$anixpkgs_dir/pkgs/nixos/sitl-envs/indi-interactive-flight.nix"
    if [[ ! -f "$env_file" ]]; then
      ${printErr} "No interactive SITL environment at $env_file (use --anixpkgs)."
      exit 1
    fi
    if [[ "$local_build" == "1" ]]; then
      # Build from a copy of the checkout's tracked files with local-build
      # on, leaving the checkout itself untouched.
      src_copy=$(mktemp -d)
      trap 'rm -rf "$src_copy"' EXIT
      ${git}/bin/git -C "$anixpkgs_dir" ls-files -z \
        | (cd "$anixpkgs_dir" && ${gnutar}/bin/tar --null -T - -cf -) \
        | ${gnutar}/bin/tar -C "$src_copy" -xf -
      ${gnused}/bin/sed -i 's|local-build = false;|local-build = true;|' "$src_copy/pkgs/nixos/dependencies.nix"
      env_file="$src_copy/pkgs/nixos/sitl-envs/indi-interactive-flight.nix"
      ${printYlw} "Building from the packages in $anixpkgs_dir (local build)"
    fi
    if [[ -z "$out_dir" ]]; then
      out_dir="$PWD/drone-sitl-$(${coreutils}/bin/date -u +%Y%m%dT%H%M%SZ)"
    fi
    mkdir -p "$out_dir"
    drag_arg=false
    [[ "$drag" == "1" ]] && drag_arg=true

    ${printYlw} "Building the SITL VM from $anixpkgs_dir ..."
    driver=$(nix-build "$env_file" -A driver --argstr cases "$cases" --arg drag "$drag_arg" --no-out-link)

    ${printYlw} "Booting; flying $cases until Ctrl-C. Output: $out_dir"
    # The VM runs in its own session: a terminal Ctrl-C reaches only this
    # script, which asks the driver to stop. The driver then exports the
    # drone's logs before shutting the VM down (a Ctrl-C reaching QEMU
    # directly would lose them).
    (cd "$out_dir" && exec setsid "$driver/bin/nixos-test-driver" --output_dir "$out_dir") \
      > >(tee "$out_dir/driver.log") 2>&1 &
    driver_pid=$!
    stop() {
      ${printYlw} "Stopping: collecting the drone's logs ..."
      kill -TERM $driver_pid 2>/dev/null || true
    }
    trap stop INT TERM

    # Foxglove can only open a layout it has stored (by id), not a file. Find
    # the stored layout named after the file (an import stores it under the
    # file's name, in the account's synced store when signed in).
    layout_arg=""
    if [[ "$no_foxglove" != "1" ]]; then
      [[ -n "$layout_file" ]] || layout_file="$HOME/data/drone/foxglove/drone-sitl-layout.json"
      layout_name=$(basename "$layout_file" .json)
      layout_id=""
      for store in "$HOME/.config/Foxglove/studio-datastores" "$HOME/.config/Foxglove Studio/studio-datastores"; do
        [[ -d "$store" ]] || continue
        layout_id=$(find "$store" -path "*/layouts-*/*" -type f -print0 2>/dev/null \
          | xargs -0 -r ${jq}/bin/jq -r --arg n "$layout_name" \
              'select((.name | rtrimstr("\n")) == $n) | "\(.lastViewedAt // "") \(.id)"' 2>/dev/null \
          | sort -r | head -n1 | cut -d' ' -f2)
        [[ -n "$layout_id" ]] && break
      done
      if [[ -n "$layout_id" ]]; then
        layout_arg="&layoutId=$layout_id"
        ${printGrn} "Foxglove layout: $layout_name"
      else
        ${printYlw} "Foxglove has no layout named '$layout_name' yet. Import it once:"
        ${printYlw} "  Layouts -> Import from file -> $layout_file"
        ${printYlw} "(when signed in, it syncs to your other machines; drone-sitl then selects it)"
      fi
    fi

    if [[ "$no_foxglove" != "1" ]]; then
      # Wait for the bridge, then open Foxglove connected to it.
      until grep -q "FOXGLOVE READY" "$out_dir/driver.log" 2>/dev/null; do
        kill -0 $driver_pid 2>/dev/null || { ${printErr} "The VM exited early; see $out_dir/driver.log"; exit 1; }
        sleep 2
      done
      ${printGrn} "Opening Foxglove on ws://localhost:8765"
      ${foxglove-studio}/bin/foxglove-studio "${foxgloveLink}$layout_arg" >/dev/null 2>&1 &
    fi
    # wait returns early when a trapped signal arrives; wait again for the
    # driver to finish exporting the logs.
    while kill -0 $driver_pid 2>/dev/null; do wait $driver_pid || true; done
    if [[ -f "$out_dir/drone-logs.tar.gz" ]]; then
      ${printGrn} "Drone logs: $out_dir/drone-logs.tar.gz"
    fi
  ''
)
// {
  meta = {
    description = "Fly the drone SITL interactively with live Foxglove visualization.";
    longDescription = ''
      Boots the drone SITL VM (JSON physics backend, autopilot gateway, INDI
      outer loop) flying the figure-8 until interrupted, and opens Foxglove
      connected to the VM's Foxglove bridge. See the drone SITL README in
      `pkgs/nixos/sitl-envs/`.
    '';
  };
}
