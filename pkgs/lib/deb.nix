# Repackage an upstream .deb for NixOS (non-Electron apps with bundled libraries).
#
#   mkDeb {
#     pname = "ladybird";
#     appDir = "opt/ladybird";       # app directory inside the .deb, relative to $out
#     executable = "bin/ladybird";   # main binary inside appDir
#     meta = { ... };
#   }
#
# The source, version and supported systems all come from pkgs/sources.lock.json.
{
  lib,
  stdenv,
  pkgs,
  sources,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
}:

{
  pname,
  appDir,
  executable ? "bin/${pname}",
  binName ? pname,
  # Extra names in $out/bin that point at the wrapper.
  binAliases ? [ ],
  # Libraries the binaries link against (and that autoPatchelfHook patches into RPATH).
  buildInputs ? [ ],
  # Libraries loaded with dlopen() at runtime.
  runtimeDependencies ? [ ],
  autoPatchelfIgnoreMissingDeps ? [ ],
  wrapperArgs ? [ ],
  postPatch ? "",
  postInstall ? "",
  meta ? { },
}:

stdenv.mkDerivation {
  inherit pname postPatch;
  version = sources.version pname;
  src = sources.fetch pname stdenv.hostPlatform.system;

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeWrapper
  ];
  inherit buildInputs runtimeDependencies autoPatchelfIgnoreMissingDeps;

  # dpkg-deb -x would keep setuid bits, which the Nix sandbox rejects.
  unpackPhase = ''
    runHook preUnpack
    dpkg-deb --fsys-tarfile "$src" | tar -x --no-same-owner --no-same-permissions
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out"
    [ -d usr ] && cp -a usr/. "$out/"
    [ -d opt ] && cp -a opt "$out/"
    # Maintainer scripts and AppArmor profiles have no place in a store path.
    rm -rf "$out/etc"

    main="$out/${appDir}/${executable}"
    if [ ! -x "$main" ]; then
      echo "ERROR: unexpected ${pname} layout, expected $main" >&2
      find "$out" -maxdepth 4 >&2
      exit 1
    fi

    # Upstream bin/ entries are symlinks into /opt; replace them with a wrapper
    # that also points at the app's bundled libraries first.
    rm -rf "$out/bin"
    mkdir -p "$out/bin"
    makeWrapper "$main" "$out/bin/${binName}" \
      --prefix LD_LIBRARY_PATH : "$out/${appDir}/lib:${lib.makeLibraryPath (buildInputs ++ runtimeDependencies)}" \
      ${lib.escapeShellArgs wrapperArgs}
    ${lib.concatMapStrings (a: ''ln -s ${binName} "$out/bin/${a}"'' + "\n") binAliases}

    # Point every desktop entry (and its actions) at the wrapper.
    for desktop in "$out"/share/applications/*.desktop; do
      [ -f "$desktop" ] || continue
      sed -i -E \
        -e "s|^Exec=[^ ]+|Exec=$out/bin/${binName}|" \
        -e "s|^TryExec=.*|TryExec=$out/bin/${binName}|" \
        "$desktop"
    done

    runHook postInstall
  '';
  inherit postInstall;

  meta = {
    mainProgram = binName;
    platforms = sources.systems pname;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  }
  // meta;
}
