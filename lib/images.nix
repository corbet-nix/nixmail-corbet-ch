{ self }:
{
  # OCI image for mail and calendar plan jobs (drift reports and plan apply):
  # ships cmlp, optional calp, stalwart-cli, a minimal POSIX shell/toolset, and
  # a CA bundle under an unprivileged UID/GID. When `tag` is left null,
  # dockerTools.buildLayeredImage derives the tag from the image content hash.
  mailPlanImage =
    { pkgs
    , name ? "mail-plan"
    , tag ? null
    , cmlp ? self.packages.${pkgs.stdenv.hostPlatform.system}.cmlp
    , calp ? self.packages.${pkgs.stdenv.hostPlatform.system}.calp
    , stalwart-cli ? self.packages.${pkgs.stdenv.hostPlatform.system}.stalwart-cli
    , extraContents ? [ ]
    }:
    pkgs.dockerTools.buildLayeredImage ({
      inherit name;
      contents =
        [ cmlp ]
          ++ pkgs.lib.optional (calp != null) calp
          ++ [
          stalwart-cli
          pkgs.bashInteractive
          pkgs.coreutils
          pkgs.gnused
          pkgs.gnugrep
          pkgs.cacert
          pkgs.dockerTools.fakeNss
        ]
          ++ extraContents;
      extraCommands = "mkdir -m 1777 tmp";
      config = {
        Env = [
          "PATH=/bin"
          "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        ];
        User = "65534:65534";
      };
    } // pkgs.lib.optionalAttrs (tag != null) { inherit tag; });

  # OCI image for the mail bridges, spool watchdog, and applier jobs:
  # Python runtime with httpx + aiosmtpd, CA bundle, and the mail family tool
  # packages under an unprivileged UID/GID. When `tag` is left null,
  # dockerTools.buildLayeredImage derives the tag from the image content hash.
  mailBridgeImage =
    { pkgs
    , name ? "mail-bridge"
    , tag ? null
    , python ? pkgs.python314
    , extraPythonPackages ? (_: [ ])
    , tools ? (with self.packages.${pkgs.stdenv.hostPlatform.system}; [
        outbound-bridge
        inbound-bridge
        cmlq
        cmlw
        cmlf
        cmlk
        cmlm
        cmlu
        cmlp
      ])
    , extraContents ? [ ]
    }:
    pkgs.dockerTools.buildLayeredImage ({
      inherit name;
      contents =
        [
          (python.withPackages (ps: [ ps.httpx ps.aiosmtpd ] ++ extraPythonPackages ps))
          pkgs.cacert
        ]
        ++ tools
        ++ extraContents;
      config = {
        Entrypoint = [ "/bin/python3" ];
        User = "65534:65534";
        Env = [
          "PATH=/bin"
          "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        ];
      };
    } // pkgs.lib.optionalAttrs (tag != null) { inherit tag; });
}
