# One bitd health check per synced cloud directory (machines.base.cloudDirs),
# warning when the local and cloud copies differ and naming the files.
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
  mkCheck =
    dir: subdir:
    let
      suffix = lib.optionalString (subdir != "") "/${subdir}";
      # bitd check names allow only alphanumerics, `_` and `-`.
      name = lib.replaceStrings [ "/" "." " " ] [ "_" "_" "_" ] "sync_${dir.name}${suffix}";
    in
    lib.nameValuePair name {
      kind = "health";
      command = lib.mkDefault "${config.services.bitd.package.cloud_sync}/bin/bit-check-cloud-sync";
      rateHz = lib.mkDefault (1.0 / 1800.0);
      # Three bounded tries at an unreachable remote, then the local listing.
      timeoutMs = lib.mkDefault 360000;
      settings = {
        rclone = lib.mkDefault "${pkgs.rclone}/bin/rclone";
        rclone_config = lib.mkDefault "${base.homeDir}/.config/rclone/rclone.conf";
        remote = "${dir.cloudname}${suffix}";
        local = "${base.homeDir}/${dir.dirname}${suffix}";
        rcrsync_args = dir.name + lib.optionalString (subdir != "") " ${subdir}";
        # Like rcrsync, which applies excludes only to the whole directory.
        excludes = lib.optionals (subdir == "") dir.excludes;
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
    checks = builtins.attrNames checks;
    plugins = checks;
  };
}
