# The host environment for a local recovery build on NixOS.
#
# AOSP does not build on NixOS as it ships. Soong executes prebuilt binaries
# (aapt2, the bundled clang, mkbootimg, ...) that are linked against the
# classic FHS layout: /lib64/ld-linux-x86-64.so.2, the usual /usr/lib search
# path, and /bin/bash in shebangs. NixOS has none of those. buildFHSEnv builds
# a sandbox that has them, so the same tools CI uses run here.
#
# The AOSP tree also wants JDK 17 (Soong refuses a newer one), schedtool, lzop,
# pngcrush and the image tools; all of them come from this shell rather than
# from the host.
#
# scripts/nix/wrap.sh enters this shell automatically, passing the repository
# path as foxRoot.
#
# Everything here is a host tool: the kernel image and its modules are in
# device/prebuilt/ and were built elsewhere, so no compiler is selected here.
{ pkgs ? import <nixpkgs> { }, foxRoot ? "" }:

let
  hostTools = pkgs: with pkgs; [
    # Shell and core utilities. AOSP scripts call bash, sed, awk, grep, find,
    # tar, xz and friends through /usr/bin/env, which the sandbox provides.
    bashInteractive
    coreutils
    findutils
    gnused
    gawk
    gnugrep
    diffutils
    patch
    gnutar
    gzip
    xz
    zstd
    lz4
    lzop
    cpio
    rsync
    which
    file
    hostname
    util-linux
    procps

    # Build tools.
    gnumake
    gcc
    binutils
    pkg-config
    bc
    bison
    flex
    gperf
    schedtool
    kmod
    elfutils

    # Java. Soong requires 17; a newer JDK is rejected.
    jdk17_headless

    # Python drives repo, the AOSP build scripts and some host tools.
    python3
    perl

    # Libraries and headers the build links against.
    openssl
    zlib
    ncurses
    libxml2
    libxslt
    libpng
    freetype
    fontconfig

    # Image and archive tooling used while packaging.
    imagemagick
    pngcrush
    zip
    unzip

    # Sources.
    git
    git-lfs
    curl
    wget
    cacert
  ];

  # Libraries the prebuilt AOSP binaries link against at run time. The -dev
  # outputs carry the headers the host-side helpers compile against.
  runtimeLibs = pkgs: with pkgs; [
    glibc
    stdenv.cc.cc.lib
    zlib
    openssl
    elfutils
    ncurses
    libxml2
    libxslt
    freetype
    fontconfig
  ];

  fhs = pkgs.buildFHSEnv {
    name = "orangefox-build";

    targetPkgs = pkgs: hostTools pkgs ++ runtimeLibs pkgs;

    extraOutputsToInstall = [ "dev" "out" "lib" ];

    runScript = "bash";

    profile = ''
      export FOX_IN_NIX_SHELL=1
      export FOX_ROOT="${foxRoot}"
      # Soong shells out to javac/jar; point it at the JDK this shell carries
      # instead of whatever the host may have.
      export JAVA_HOME="${pkgs.jdk17_headless}"
      export PATH="$JAVA_HOME/bin:$PATH"
      export PATH="$PATH:/usr/local/bin:/usr/bin:/bin"
    '';
  };
in
fhs.env
