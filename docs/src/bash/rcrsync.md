# rcrsync

Cloud directory management tool.


## Usage

```bash
usage: rcrsync [OPTS] init|sync|copy|override|mirror|restore CLOUD_DIR [subdir]

Manage cloud directories with rclone.

Commands:
      init       Download CLOUD_DIR. An existing local directory is kept;
                 you may merge in the cloud files it is missing.
      sync       Two-way sync (rclone bisync).
      copy       Copy cloud to local, overwriting changed local files.
      override   Copy local to cloud, overwriting changed cloud files.
      mirror     Make the cloud match local, deleting extra cloud files.
      restore    Non-interactive download into a new or empty directory.
                 Exits 3 when the cloud directory does not exist.

Options:
      -v|--verbose          Print verbose output
      --local-dir DIR       Use DIR instead of the configured local directory
      --filter-from FILE    rclone filter rules limiting the transfer
      --no-history          Do not record the transfer in the history file

CLOUD_DIR options:

      

```

