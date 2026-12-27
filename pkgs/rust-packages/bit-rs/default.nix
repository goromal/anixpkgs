{
  lib,
  rustPlatform,
  protobuf,
  bash,
  pkg-src,
  aapis-src,
}:
rustPlatform.buildRustPackage {
  pname = "bit-rs";
  version = "0.1.0";
  src = pkg-src;
  cargoHash = "sha256-cwicbxk5SAiJbIki2ihbk3JXRRv/LlW/XWkh7QAKuHY=";
  nativeBuildInputs = [ protobuf ];
  AAPIS_PROTO_DIR = "${aapis-src}/protos";
  BIT_TEST_SHELL = "${bash}/bin/bash";
  outputs = [
    "out"
    "internet"
    "avahi"
    "cozy_imgedit2"
    "cozy_imggen_quantized"
    "cozy_video"
    "nvidia_power"
    "ardupilot"
    "ros2_topics"
    "user_units"
    "systemd_units"
    "ssh_known_hosts"
    "agent_sessions"
    "memory"
    "backup_freshness"
    "cloud_quota"
    "restore_drill"
    "cloud_sync"
    "home_coverage"
  ];
  postInstall = ''
    mkdir -p $internet/bin $avahi/bin $cozy_imgedit2/bin $cozy_imggen_quantized/bin $cozy_video/bin \
      $nvidia_power/bin \
      $ardupilot/bin $ros2_topics/bin $user_units/bin $systemd_units/bin \
      $ssh_known_hosts/bin $agent_sessions/bin $memory/bin \
      $backup_freshness/bin $cloud_quota/bin $restore_drill/bin $cloud_sync/bin \
      $home_coverage/bin
    mv $out/bin/bit-check-internet $internet/bin/
    mv $out/bin/bit-check-avahi $avahi/bin/
    mv $out/bin/bit-check-cozy-imgedit2 $cozy_imgedit2/bin/
    mv $out/bin/bit-check-cozy-imggen-quantized $cozy_imggen_quantized/bin/
    mv $out/bin/bit-check-cozy-video $cozy_video/bin/
    mv $out/bin/bit-check-nvidia-power $nvidia_power/bin/
    mv $out/bin/bit-check-ardupilot $ardupilot/bin/
    mv $out/bin/bit-check-ros2-topics $ros2_topics/bin/
    mv $out/bin/bit-check-user-units $user_units/bin/
    mv $out/bin/bit-check-systemd-units $systemd_units/bin/
    mv $out/bin/bit-check-ssh-known-hosts $ssh_known_hosts/bin/
    mv $out/bin/bit-check-agent-sessions $agent_sessions/bin/
    mv $out/bin/bit-check-memory $memory/bin/
    mv $out/bin/bit-check-backup-freshness $backup_freshness/bin/
    mv $out/bin/bit-check-cloud-quota $cloud_quota/bin/
    mv $out/bin/bit-check-restore-drill $restore_drill/bin/
    mv $out/bin/bit-check-cloud-sync $cloud_sync/bin/
    mv $out/bin/bit-check-home-coverage $home_coverage/bin/
  '';
  meta = {
    description = "Machine health and regression checks with bitd and the bitctl TUI.";
    longDescription = ''
      [Repository](https://github.com/goromal/bit-rs).
      Rust executable plugins run concurrently with deadlines and journal logging.
      Configure services.bitd.checks in NixOS; run bitctl to monitor health or
      bitctl run --wait to execute all installed regression checks.
    '';
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "bitctl";
  };
}
