# The settings sync of the mail web family (cmlw) from its release: the one static executable the release run of the cmlw
# repository published. The hash of the executable is in releases.nix. Assembled, never compiled.
{ pkgs }:
let
  releases = import ../releases.nix;
  fetchrelease = import ./fetchrelease.nix;
  r = releases.cmlw;
  file = "cmlw-settings-sync-v${r.version}-x86_64-unknown-linux-musl";
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "cmlw";
  inherit (r) version;
  src = fetchrelease { name = file; url = "https://forge.corbet.ch/corbet-mail/cmlw/releases/download/v${r.version}/${file}"; inherit (r) hash; };
  dontUnpack = true;
  dontBuild = true;
  # static: there is no interpreter or library path to set
  dontFixup = true;
  installPhase = ''
    install -Dm755 $src $out/bin/cmlw-settings-sync
  '';
  meta = {
    description = "Keeps a durable copy of Bulwark settings in a Kubernetes Secret";
    mainProgram = "cmlw-settings-sync";
  };
}
