{
  runCommand,
  writeShellScriptBin,
  imagemagick,
  pkgData,
  screenResolution,
  label,
}:
let
  minWpIdx = pkgData.img.wallpapers.minWallpaperIdx;
  maxWpIdx = pkgData.img.wallpapers.maxWallpaperIdx;

  # Small previews for wallpaper pickers, cropped like the real thing.
  thumbnails = runCommand "wallpaper-thumbnails" { nativeBuildInputs = [ imagemagick ]; } ''
    mkdir $out
    ${builtins.concatStringsSep "\n" (
      builtins.genList (
        i:
        let
          idx = toString (i + 1);
        in
        "magick ${
          pkgData.img.wallpapers."wallpaper${idx}".data
        } -resize 416x234^ -gravity west -extent 416x234 -strip -quality 85 $out/${idx}.jpg"
      ) maxWpIdx
    )}
  '';

  script = writeShellScriptBin "wallpaper-regen" ''
    set -euo pipefail

    # wallpaper-regen                 random wallpaper to ~/.background-image
    # wallpaper-regen INDEX OUTPUT    that wallpaper to OUTPUT
    # wallpaper-regen --list          "INDEX<TAB>THUMBNAIL" for each wallpaper
    if [[ "''${1:-}" == --list ]]; then
      for ((i = ${toString minWpIdx}; i <= ${toString maxWpIdx}; i++)); do
        printf '%s\t%s\n' "$i" "${thumbnails}/$i.jpg"
      done
      exit 0
    fi

    # Use the given index, or a random one
    IDX=''${1:-$((${toString minWpIdx} + RANDOM % ${toString maxWpIdx}))}

    # Determine source image based on the index
    case $IDX in
      ${builtins.concatStringsSep "\n" (
        builtins.genList (
          i:
          let
            idx = i + 1;
          in
          "  ${toString idx}) SOURCE_IMAGE=\"${pkgData.img.wallpapers."wallpaper${toString idx}".data}\" ;;"
        ) maxWpIdx
      )}
      *) echo "wallpaper-regen: no wallpaper '$IDX'" >&2; exit 1 ;;
    esac

    # Parse screen resolution
    RESOLUTION="${screenResolution}"
    WIDTH=$(echo "$RESOLUTION" | cut -d'x' -f1)
    HEIGHT=$(echo "$RESOLUTION" | cut -d'x' -f2)

    # Calculate positions
    MARGIN_BUFFER=50
    LABEL_X=$MARGIN_BUFFER
    LABEL_Y=$((HEIGHT - MARGIN_BUFFER))
    LOGO_W=250
    LOGO_H=250
    LOGO_X=$((WIDTH / 2 - LOGO_W / 2))
    LOGO_Y=$((HEIGHT / 2 - LOGO_H / 2))
    ANIX_W=325
    ANIX_H=150
    ANIX_X=$((WIDTH - ANIX_W))
    ANIX_Y=$((HEIGHT - ANIX_H))

    # Output path
    OUTPUT="''${2:-$HOME/.background-image}"
    TEMP_OUTPUT="$OUTPUT.tmp"

    # Generate wallpaper
    ${imagemagick}/bin/magick -font ${pkgData.fonts.nexa.data} -pointsize 30 -fill white \
      "$SOURCE_IMAGE" \
      -resize "$RESOLUTION^" -gravity west -extent "$RESOLUTION" -gravity northwest \
      \( ${pkgData.img.ajt-logo-outline.data} -resize ''${LOGO_W}x''${LOGO_H}! \) \
        -geometry +''${LOGO_X}+''${LOGO_Y} -composite \
      \( ${pkgData.img.anix-logo-white-bmp.data} -resize ''${ANIX_W}x''${ANIX_H}! \) \
        -geometry +''${ANIX_X}+''${ANIX_Y} -composite \
      -draw "text ''${LABEL_X},''${LABEL_Y} \"${label}\"" \
      "png:$TEMP_OUTPUT"

    # Atomically replace the wallpaper
    mv "$TEMP_OUTPUT" "$OUTPUT"

    echo "Wallpaper regenerated (index: $IDX)"
  '';
in
script
