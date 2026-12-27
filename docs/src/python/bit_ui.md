# bit_ui

Web UI to see and run a machine's bitd health and regression checks

Serves /bit, which lists the checks bitctl reports, worst first, with their details and remediation, and runs one named check at a time.
## Usage

```bash
usage: bit_ui [-h] [--port PORT] [--subdomain SUBDOMAIN]
              [--bitctl-bin BITCTL_BIN] [--exclusive [EXCLUSIVE ...]]
              [--rcrsync-url RCRSYNC_URL]

Web UI for this machine's bitd checks

options:
  -h, --help            show this help message and exit
  --port PORT
  --subdomain SUBDOMAIN
  --bitctl-bin BITCTL_BIN
                        Path to bitctl
  --exclusive [EXCLUSIVE ...]
                        Checks that need the machine to themselves; the page
                        warns before running them
  --rcrsync-url RCRSYNC_URL
                        RCRSync UI address, linked from the cloud directory
                        checks
```

