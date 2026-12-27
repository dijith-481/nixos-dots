# OpenCode Desktop — official .deb from opencode.ai.
# Since 2.6.7 upstream installs the main binary at usr/bin/opencode, the CLI
# sidecar at usr/share/opencode/opencode-cli, and a symlink at opt/OpenCode/ai.opencode.
{
  lib,
  stdenv,
  pkgs,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  dotsLib,
}:

let
  inherit (dotsLib) sources;
  pname = "opencode-desktop";
  libs = import ../lib/electron-libs.nix pkgs;
  runtimeLibs = with pkgs; [
    systemd
    libnotify
    libsecret
    libGL
  ];
in
stdenv.mkDerivation {
  inherit pname;
  version = sources.version pname;
  src = sources.fetch pname stdenv.hostPlatform.system;

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = libs;
  runtimeDependencies = runtimeLibs;

  autoPatchelfIgnoreMissingDeps = [
    "libQt6Core.so.6"
    "libQt6Gui.so.6"
    "libQt6Widgets.so.6"
    "libQt5Core.so.5"
    "libQt5Gui.so.5"
    "libQt5Widgets.so.5"
    "libc.musl-x86_64.so.1"
    "libc.musl-aarch64.so.1"
  ];

  # dpkg-deb -x would keep setuid bits, which the Nix sandbox rejects.
  unpackPhase = ''
    runHook preUnpack
    dpkg-deb --fsys-tarfile "$src" | tar -x --no-same-owner --no-same-permissions
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/libexec/${pname}" "$out/bin" "$out/opt/OpenCode"
    [ -d usr/share ] && cp -a usr/share "$out/share"
    rm -f "$out/share/opencode/apparmor-profile"

    main="$out/libexec/${pname}/opencode"
    if [ ! -x usr/bin/opencode ]; then
      echo "ERROR: unexpected ${pname} layout, expected usr/bin/opencode" >&2
      find . -maxdepth 4 >&2
      exit 1
    fi
    install -Dm755 usr/bin/opencode "$main"

    makeWrapper "$main" "$out/bin/${pname}" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath (libs ++ runtimeLibs)}" \
      --set ELECTRON_DISABLE_SANDBOX 1
    ln -s "${pname}" "$out/bin/ai.opencode.desktop"
    ln -s "$out/bin/${pname}" "$out/opt/OpenCode/ai.opencode"

    for desktop in "$out"/share/applications/*.desktop; do
      [ -f "$desktop" ] || continue
      sed -i -E \
        -e "s|^Exec=[^ ]+|Exec=$out/bin/${pname}|" \
        -e "s|^TryExec=.*|TryExec=$out/bin/${pname}|" \
        "$desktop"
    done

    runHook postInstall
  '';

  dontStrip = true;

  meta = {
    description = "OpenCode Desktop, the AI coding agent GUI";
    homepage = "https://opencode.ai/download";
    license = lib.licenses.mit;
    mainProgram = pname;
    platforms = sources.systems pname;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
