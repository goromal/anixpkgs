{
  buildNpmPackage,
  pkg-src,
  agent-shared-src,
}:
buildNpmPackage {
  pname = "folio-frontend";
  version = "0.0.1";
  src = "${pkg-src}/frontend";

  # Deps are pinned by the committed package-lock.json; the generated
  # schema.d.ts / openapi.json are committed too, so the build needs no backend.
  npmDepsHash = "sha256-IY945uFHCjGnhvFz3X147o86wGptN6oJrPYhxbzXq30=";

  # The agent terminal code is owned by flasks/shared. Folio commits a copy for
  # standalone development; always ship the current version, so a flasks fix
  # reaches Folio without being ported.
  postPatch = ''
    for f in src/agent/shared/*.js; do
      new="${agent-shared-src}/$(basename "$f")"
      cmp "$new" "$f" || echo "folio's copy of $(basename "$f") is behind flasks; run: npm run sync-shared"
      cp "$new" "$f"
    done
  '';

  # Folio's own tests must pass against the flasks version it is built with.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    npx vitest run src/agent
    runHook postCheck
  '';

  # `npm run build` = `tsc -b && vite build` -> dist/ (static SPA assets).
  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r dist/* $out/
    runHook postInstall
  '';

  meta = {
    description = "folio Book Study Companion web SPA (Vite/React static build).";
    longDescription = ''
      [Repository](https://github.com/goromal/folio)

      The web frontend for folio, the Book Study Companion. This package is the
      compiled single-page application: `npm run build` (`tsc -b && vite build`)
      emits the static `dist/` assets, which are installed verbatim into `$out`.

      The build is fully offline and hermetic. JavaScript dependencies are pinned
      by the committed `package-lock.json` (surfaced to Nix through `npmDepsHash`),
      and the TypeScript API bindings (`schema.d.ts` / `openapi.json`) are
      committed in the source tree, so the SPA compiles without contacting the
      folio backend.

      The resulting static bundle is meant to be served by the folio backend: the
      NixOS folio module points `FOLIO_STATIC_DIR` at this derivation, and the
      backend serves it under `/folio`. It is also what the `folio-desktop`
      Electron shell loads.
    '';
  };
}
