# One bitd health check per synced cloud directory (machines.base.cloudDirs),
# warning when the local and cloud copies differ and naming the files, plus one
# that warns about home directory files no cloud directory covers.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  base = config.machines.base;
  rcloneDirs = [
    "${base.homeDir}/.config/rclone"
    "${base.homeDir}/.cache/rclone"
  ];
  # Edited in RCRSync UI and read by every check here. One folder per machine,
  # so that pushing it cannot overwrite another machine's list.
  ignoreFile = "${base.homeDir}/configs/home-coverage/${config.networking.hostName}/ignore.txt";
  mkCheck =
    dir: subdir:
    let
      suffix = lib.optionalString (subdir != "") "/${subdir}";
      # bitd check names allow only alphanumerics, `_` and `-`.
      # Box lists one folder per request and rejects bursts, which would also
      # fail real backups. Go slowly (the ats wiki has ~2400 folders) and rarely.
      isBox = lib.hasPrefix "box:" dir.cloudname;
      name = lib.replaceStrings [ "/" "." " " ] [ "_" "_" "_" ] "sync_${dir.name}${suffix}";
    in
    lib.nameValuePair name {
      kind = "health";
      command = lib.mkDefault "${config.services.bitd.package.cloud_sync}/bin/bit-check-cloud-sync";
      rateHz = lib.mkDefault (1.0 / (if isBox then 21600.0 else 1800.0));
      # Every bounded try at an unreachable remote, then the local listing.
      timeoutMs = lib.mkDefault (if isBox then 3600000 else 360000);
      settings = {
        rclone = lib.mkDefault "${pkgs.rclone}/bin/rclone";
        rclone_config = lib.mkDefault "${base.homeDir}/.config/rclone/rclone.conf";
        remote = "${dir.cloudname}${suffix}";
        local = "${base.homeDir}/${dir.dirname}${suffix}";
        rcrsync_args = dir.name + lib.optionalString (subdir != "") " ${subdir}";
        # Like rcrsync, which applies excludes only to the whole directory.
        excludes = lib.optionals (subdir == "") dir.excludes;
        ignore = {
          file = lib.mkDefault ignoreFile;
          local = "${dir.dirname}${suffix}";
        };
      }
      // lib.optionalAttrs isBox {
        attempts = lib.mkDefault 2;
        list_timeout_seconds = lib.mkDefault 1200;
        tps_limit = lib.mkDefault 4;
      };
      # rclone saves refreshed OAuth tokens; losing one breaks later transfers.
      writablePaths = rcloneDirs;
    };
  checks = lib.listToAttrs (
    lib.concatMap (
      dir: lib.optional dir.syncCheck (mkCheck dir "") ++ map (mkCheck dir) dir.syncCheckSubdirs
    ) base.cloudDirs
  );
in
{
  config.services.bitd = {
    checks = builtins.attrNames checks ++ lib.optional (base.cloudDirs != [ ]) "home_coverage";
    plugins = checks // {
      home_coverage = {
        kind = "health";
        command = lib.mkDefault "${config.services.bitd.package.home_coverage}/bin/bit-check-home-coverage";
        rateHz = lib.mkDefault (1.0 / 600.0);
        timeoutMs = lib.mkDefault 120000;
        settings = {
          home = base.homeDir;
          covered = map (dir: dir.dirname) base.cloudDirs;
          ignore_file = lib.mkDefault ignoreFile;
          # Source checkouts, kept in git.
          ignore = lib.mkDefault [
            "dev"
            "sources"
          ];
        };
      };
    };
  };
}
