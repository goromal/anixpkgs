{
  git,
  python,
  stdenv,
  overrideCC,
  gcc13,
  gcc-arm-embedded-13,
  flakeInputs,
}:
let
  arduSitlEnv = overrideCC stdenv gcc13;
  arduEmbdEnv = overrideCC stdenv gcc-arm-embedded-13;
  pythonWithPkgs = python.withPackages (ps: [
    ps.empy
    ps.pexpect
    ps.setuptools
  ]);
  mkArduCopter =
    {
      arduEnv,
      board,
      installPhase,
      extraConfigureFlags ? "",
      extraNativeBuildInputs ? [ ],
    }:
    arduEnv.mkDerivation rec {
      name = "arducopter-${flakeInputs.ardupilot.shortRev}-${board}";
      version = flakeInputs.ardupilot.shortRev;
      src = flakeInputs.ardupilot;
      inherit board;
      nativeBuildInputs = [
        git
        pythonWithPkgs
      ]
      ++ extraNativeBuildInputs;
      patchPhase = ''
        git init
        git add modules/ChibiOS modules/mavlink modules/gtest modules/littlefs
        echo ${flakeInputs.ardupilot.rev} > .git/HEAD
        patchShebangs ./waf
        sed -i 's#BINDING_CC="gcc"#BINDING_CC="${gcc13}/bin/gcc"#g' libraries/AP_Scripting/wscript
        sed -i 's/-Werror//g' libraries/AP_Scripting/wscript
        sed -i '1s/^/#include <cstdint>\n/' libraries/AP_HAL_SITL/CANSocketIface.cpp
      '';
      configurePhase = ''
        ./waf configure --board ${board} ${extraConfigureFlags}
        ./waf clean
      '';
      buildPhase = ''
        ./waf copter
      '';
      inherit installPhase;
    };
in
{
  copter = {
    sitl = mkArduCopter {
      arduEnv = arduSitlEnv;
      board = "sitl";
      installPhase = ''
        mkdir -p $out/bin
        mv ./build/sitl/bin/* $out/bin/arducopter
      '';
    };
  };
}
