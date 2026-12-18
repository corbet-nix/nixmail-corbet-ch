# The spool watchdog of the mail queue family (cmlq) from its release: the one executable the release run of the cmlq repository published. The hash of the
# executable is in releases.nix. Assembled, never compiled.
#
# The release binary is dynamically linked against the C library (and libgcc_s) and carries the interpreter and library paths of the runner that built it.
# autoPatchelfHook sets both again for the store paths of this flake (the old runpath is removed first, so no path of the build runner stays in the closure).
# The program trusts the system certificates (SSL_CERT_FILE or SSL_CERT_DIR); the image that runs it names a CA bundle.
{ pkgs }:
let
  releases = import ../releases.nix;
  fetchrelease = import ./fetchrelease.nix;
  r = releases.cmlq;
  file = "cmlq-spool-watchdog-x86_64-linux-gnu";
in
pkgs.stdenv.mkDerivation {
  pname = "cmlq";
  inherit (r) version;
  src = fetchrelease { name = file; url = "https://forge.corbet.ch/corbet-mail/cmlq/releases/download/v${r.version}/${file}"; inherit (r) hash; };
  dontUnpack = true;
  dontBuild = true;
  nativeBuildInputs = [ pkgs.autoPatchelfHook pkgs.patchelf ];
  buildInputs = [ pkgs.stdenv.cc.cc.lib ];
  installPhase = ''
    install -Dm755 $src $out/bin/cmlq-spool-watchdog
    patchelf --remove-rpath $out/bin/cmlq-spool-watchdog
  '';
  meta = {
    description = "Mail spool watchdog: alarms through ntfy when the inbound spool stalls";
    mainProgram = "cmlq-spool-watchdog";
  };
}
