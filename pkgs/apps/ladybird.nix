# Ladybird — official .deb from the Ladybird apt repo (noble).
#
# The .deb bundles its own Qt 6 under opt/ladybird/lib and carries a
# $ORIGIN/../lib RUNPATH; the libraries below are the ones it expects from
# the system (glib, GL/Vulkan, Wayland/X11, xcb-util, audio).
{ dotsLib, pkgs }:

dotsLib.mkDeb {
  pname = "ladybird";
  appDir = "opt/ladybird";
  executable = "bin/ladybird";
  binAliases = [ "Ladybird" ];

  buildInputs = with pkgs; [
    glib
    libdrm
    libglvnd
    libpulseaudio
    libxkbcommon
    pipewire
    pkgs.stdenv.cc.cc.lib
    vulkan-loader
    wayland
    xorg.libX11
    xorg.libxcb
    xorg.xcbutil
    xorg.xcbutilcursor
    xorg.xcbutilimage
    xorg.xcbutilkeysyms
    xorg.xcbutilrenderutil
    xorg.xcbutilwm
  ];

  runtimeDependencies = with pkgs; [
    libglvnd
    vulkan-loader
  ];

  # Optional/legacy references: a GLESv1 fallback that modern Mesa no longer
  # ships under this name, and Steam's overlay API. Neither is in the .deb's
  # Depends and Ladybird does not require them to start.
  autoPatchelfIgnoreMissingDeps = [
    "libGLES_CM.so.1"
    "libsteam_api.so"
  ];

  meta = {
    description = "Ladybird web browser (alpha)";
    homepage = "https://ladybird.org";
    license = pkgs.lib.licenses.bsd2;
  };
}
