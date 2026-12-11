# The mail plan tools from their releases: `cmlp` (the plan diff and render, with the drift report and the HTTP settings applier) and `cmlu` (the people and groups
# rendered into the plan, with the appliers of Stalwart's directory objects). Each is the static executable the release run of its repository published, plus the
# archive of its scripts (under bin/); the hash of each file is in releases.nix. Assembled, never compiled.
#
# The scripts are bash and stdlib-only Python. Their interpreters are fixed to this store by patchShebangs, which looks them up among the build inputs (an image has
# no /usr/bin/env); the static executable is left byte-identical to the release.
{ pkgs }:
let
  releases = import ../releases.nix;
  fetchrelease = import ./fetchrelease.nix;
  forge = "https://forge.corbet.ch/corbet-mail";

  tool = { name, description }:
    let
      r = releases.${name};
      bin = "${name}-v${r.version}-x86_64-unknown-linux-musl";
      tools = "${name}-tools-v${r.version}.tar.gz";
      file = f: hash: fetchrelease { name = f; url = "${forge}/${name}/releases/download/v${r.version}/${f}"; inherit hash; };
    in
    pkgs.stdenvNoCC.mkDerivation {
      pname = name;
      inherit (r) version;
      srcBin = file bin r.hash.bin;
      srcTools = file tools r.hash.tools;
      dontUnpack = true;
      dontBuild = true;
      dontFixup = true;
      buildInputs = [ pkgs.python3 ];
      installPhase = ''
        install -Dm755 $srcBin $out/bin/${name}
        tar -xzf $srcTools -C $out --no-same-owner
        patchShebangs $out/bin
      '';
      meta = {
        inherit description;
        mainProgram = name;
      };
    };
in
{
  cmlp = tool { name = "cmlp"; description = "Mail plan tool: normalize, diff and render Stalwart idempotent plans"; };
  cmlu = tool { name = "cmlu"; description = "Mail user tool: declared people and groups to the account part of a Stalwart plan"; };
}
