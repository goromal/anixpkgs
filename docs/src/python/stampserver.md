# stampserver

Provides an interface for stamping metadata on PNGs, JPEGs, HEICs, and MP4s.


## Usage

```bash
usage: stampserver [-h] [--port PORT] [--subdomain SUBDOMAIN]
                   [--data-dir DATA_DIR] --secrets-file SECRETS_FILE
                   [--state-dir STATE_DIR]

options:
  -h, --help            show this help message and exit
  --port PORT           Port to run the server on
  --subdomain SUBDOMAIN
                        Subdomain for a reverse proxy
  --data-dir DATA_DIR   Directory containing the stampable elements
  --secrets-file SECRETS_FILE
                        Path to JSON file with username, secret_key and
                        password_hash
  --state-dir STATE_DIR
                        Directory for the persistent edit job queue and saved
                        views
```

