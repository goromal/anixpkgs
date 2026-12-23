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
  run [DIR]        (re)start the shell from DIR (default: /nix/store/zycs448yhqaic058mdrv5cap0xw78mnz-facet-0.1.0/share/facet/shell)
  dev [DIR]        like run, but from a checkout; edits to its QML reload live
                   (default: ./shell if present)
  restart          restart the shell from the directory it last ran from
  kill             stop the shell
  portals          restart the desktop portals for this session (run at login)
  windows save     remember the open windows (the bar's capture button), replacing
                   what was remembered before
  windows restore  relaunch the remembered apps and put their windows back, then
                   forget them (run at login)
  ipc ARGS...      forward to 'quickshell ipc' for the running shell,
                   e.g. 'facet ipc call launcher toggle'
  log              follow the running shell's log
  screenshot [area|screen|window]
                   save a screenshot to ~/Pictures/Screenshots and copy it to the
                   clipboard: a selected area (default), the monitor under the
                   pointer, or the focused window
```

