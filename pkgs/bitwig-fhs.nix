# pkgs/bitwig-fhs.nix
{
  buildFHSEnv,
  bitwig-studio6,
  vidplayvst,
  findutils,
  coreutils,
  pipewire,
  extraPkgs ? [],
}:
buildFHSEnv {
  name = "bitwig-studio-fhs-env";

  # `pipewire.jack` supplies PipeWire's libjack.so: Bitwig dlopens libjack for
  # its JACK backend, and without it the app falls back to jack2's client lib,
  # which needs a real `jackd`/JACK server socket. This used to come from the
  # now-deprecated `services.pipewire.jack.enable`, which put it on the
  # session-wide LD_LIBRARY_PATH; scoping it here keeps JACK working for Bitwig
  # without making every process on the box resolve libraries out of a
  # session-wide path.
  targetPkgs = _pkgs: [bitwig-studio6 pipewire.jack] ++ extraPkgs;

  buildInputs = [findutils coreutils];

  extraBuildCommands = ''
    # Part 1: Handle the dependency libraries
    mkdir -p $out/usr/share/vidplayvst
    cp -r ${vidplayvst}/lib/vidplayvst-libs/* $out/usr/share/vidplayvst/
    find $out/usr/share/vidplayvst -name '*.so' -exec chmod +x {} +

    # Part 2: Handle the main VST plugins
    mkdir -p $out/usr/lib64/vst
    ln -s ${vidplayvst}/lib/vst/*.so $out/usr/lib64/vst/

    # Part 3: Standard plugin directories
    mkdir -p $out/usr/lib64/vst3
    mkdir -p $out/usr/lib64/lv2
    mkdir -p $out/usr/lib64/clap
  '';

  runScript = ''
    bash -c '
      # The Bitwig wrapper *suffixes* its lib dirs (incl. jack2) onto
      # LD_LIBRARY_PATH, so prefixing the PipeWire JACK lib here makes Bitwig
      # dlopen the PipeWire libjack (talks to the pipewire daemon) rather than
      # the jack2 one (needs a real jackd server socket).
      export LD_LIBRARY_PATH="${pipewire.jack}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      if [ $# -eq 0 ]; then
        bitwig-studio
      else
        "$@"
      fi
    ' -- "$@"
  '';
}
