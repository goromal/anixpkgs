# facet

Dark, geometric Quickshell desktop running on Hyprland.

[Repository](https://github.com/goromal/facet)

![The Facet desktop](https://raw.githubusercontent.com/goromal/facet/main/docs/screenshot.png)

Provides the `facet` CLI and a `Facet` login session. Enable it on a machine with
`machines.features.quickshellDesktop`. Inside the session, run `facet dev` from a
checkout to iterate on the shell with live reload.

## Usage

```bash
usage: facet <command> [args]

  session          start Hyprland with the facet config (used by the login session)
  run [DIR]        (re)start the shell from DIR (default: /nix/store/gxwvhgsv8brms93iyj0mf80ar8w7a89y-facet-0.1.0/share/facet/shell)
  dev [DIR]        like run, but from a checkout; edits to its QML reload live
                   (default: ./shell if present)
  restart          restart the shell from the directory it last ran from
  kill             stop the shell
  ipc ARGS...      forward to 'quickshell ipc' for the running shell,
                   e.g. 'facet ipc call launcher toggle'
  log              follow the running shell's log
  screenshot [area|screen|window]
                   save a screenshot to ~/Pictures/Screenshots and copy it to the
                   clipboard: a selected area (default), the monitor under the
                   pointer, or the focused window
```

