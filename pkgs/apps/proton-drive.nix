# Official Proton Drive CLI (raw prebuilt binary).
{
  lib,
  stdenv,
  autoPatchelfHook,
  makeWrapper,
  libsecret,
  glib,
  dotsLib,
}:

let
  inherit (dotsLib) sources;
  pname = "proton-drive";
  runtimeLibs = [
    libsecret
    glib
  ];
in
stdenv.mkDerivation {
  inherit pname;
  version = sources.version pname;
  src = sources.fetch pname stdenv.hostPlatform.system;

  dontUnpack = true;
  dontStrip = true;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    stdenv.cc.cc.lib
  ]
  ++ runtimeLibs;

  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/libexec/${pname}/${pname}"
    makeWrapper "$out/libexec/${pname}/${pname}" "$out/bin/${pname}" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath runtimeLibs}"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    export HOME="$TMPDIR"
    "$out/bin/${pname}" --version
    runHook postInstallCheck
  '';

  meta = {
    description = "Official Proton Drive command-line interface";
    homepage = "https://proton.me/drive";
    license = lib.licenses.gpl3Plus;
    mainProgram = pname;
    platforms = sources.systems pname;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
