{
  description = "Self-hosted mail stack: Stalwart, a webmail frontend, and the two glue daemons that make outbound/inbound delivery work on an IPv6-only host behind an HTTP-only inbound mail route. Identity (an LDAP directory, OIDC SSO) is out of scope here -- see README.";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # For exactly one thing: `lib.probeFact`/`lib.collectProbes` (github:corbet-nix/nixhost-corbet-ch, `lib/facts.nix`) -- the shared, plain-function fix for the
    # cross-namespace defensive-read defect class (a bare `config.nixfoo.bar or fallback`
    # cannot tell "nixfoo not composed here" from "nixfoo composed but `bar`
    # moved/renamed/rejected" -- see nixhost's own `lib/facts.nix` header). `stalwart.nix`'s own
    # `config.nixiam.posix.identities`/`.groups` read is exactly this shape, so it takes
    # `probeFact`/`collectProbes` closed over as plain function arguments (below), never
    # `_module.args` -- the same partially-applied-before-the-module-system-sees-it pattern this
    # family already uses for `nixfsCatalogue` (see infra's own flake.nix comment on `mkNixnas`
    # for that precedent) -- so a consumer importing `nixosModules.stalwart` sees an ordinary
    # module function and never needs to know `probeFact` exists.
    nixhost = {
      url = "git+https://git.corbet.ch/corbet-nix/nixhost-corbet-ch.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The two bridge programs (and their unit tests) live in their own repository; the modules
    # here only deploy them.
    cmlr = {
      url = "git+https://forge.corbet.ch/corbet-mail/cmlr.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The mail web family (today the Bulwark settings sync): `packages.<system>.cmlw`.
    cmlw = {
      url = "git+https://forge.corbet.ch/corbet-mail/cmlw.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # cmlf: the mail filter family (the Sieve rule applier and generator), `packages.<system>.cmlf`.
    cmlf = {
      url = "git+https://forge.corbet.ch/corbet-mail/cmlf.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # cmlk: the mail keys and certificates family (the internal certificate applier), `packages.<system>.cmlk`.
    cmlk = {
      url = "git+https://forge.corbet.ch/corbet-mail/cmlk.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # cmlm: the mail metrics family (the metrics settings applier), `packages.<system>.cmlm`.
    cmlm = {
      url = "git+https://forge.corbet.ch/corbet-mail/cmlm.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The upstream management CLI, pinned on its own: its version has to speak the protocol of the Stalwart server it
    # talks to (stalwart-cli 1.0.14 is the one verified against server 1.2.1; the main nixpkgs of this flake carries an
    # older one, nixos-unstable already a 2.x). A bump of this input is a deliberate step, checked against the server.
    nixpkgs-stalwart-cli.url = "github:NixOS/nixpkgs/1e073abc9ca908ab52da62b3987bc0d662fbe714";
  };

  outputs = { self, nixpkgs, nixhost, cmlr, cmlw, cmlf, cmlk, cmlm, nixpkgs-stalwart-cli }:
    let
      lib = nixpkgs.lib;
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = lib.genAttrs supportedSystems;
    in
    {
      # ---------------------------------------------------------------
      # Each service is independent -- there is no shared "core" engine
      # to opt into here (unlike nixnet's core+providers shape). Import
      # whichever of these your deployment actually runs; none of them
      # requires another to evaluate, though stalwart + one or both
      # bridges is the common pairing (see README).
      #
      # Named after the actual upstream project/binary behind each
      # module, not an abstract role -- see each module's header comment
      # for why (a fake generic interface with exactly one implementation
      # behind it documents a boundary that doesn't exist).
      # ---------------------------------------------------------------
      # `probeFact`/`collectProbes` closed over here, before the module system ever sees the
      # result -- see the input comment above. The exported value is a plain module function
      # taking the usual `{ config, lib, pkgs, ... }`; nothing about consuming it changes.
      nixosModules.stalwart = import ./modules/stalwart.nix { inherit (nixhost.lib) probeFact collectProbes; };
      nixosModules.bulwark = ./modules/bulwark.nix;
      nixosModules."outbound-bridge" = import ./modules/outbound-bridge.nix { inherit cmlr; };
      nixosModules."inbound-bridge" = import ./modules/inbound-bridge.nix { inherit cmlr; };
      nixosModules."inbound-canary" = ./modules/inbound-canary.nix;

      # The CLIENT half: tools that TALK to a mail server rather than being one (a terminal mail
      # user agent, an IMAP-to-IMAP synchroniser). Pure option surface -- it publishes package
      # intent and installs nothing -- so the identical file serves both planes rather than
      # needing a system-manager-specific twin. See modules/clients.nix for the one line each
      # plane wires, and lib/clients.nix for the catalogue and its verification.
      nixosModules.clients = ./modules/clients.nix;
      systemManagerModules.clients = ./modules/clients.nix;

      # The programs of the mail plan pipeline (cmlu renders the people into the plan and the signatures, cmlp diffs and applies the plan, calp does the same for the calendar settings), as packages (a deploying side builds an image or a unit from them):
      # `stalwart-cli snapshot ... | cmlp diff ...` (`bin/cmlp-drift` of the cmlp package wraps that pair as the read-only drift report) and `cmlp render ... | stalwart-cli apply --stdin`.
      #
      # `cmlp`, `cmlu` and `calp` are the released files of their repositories (pkgs/plan-tools.nix, versions and hashes in releases.nix), and so is `cmlq`, the spool watchdog
      # (pkgs/cmlq.nix): they exist for x86_64-linux only.
      # Parameterized OCI image builders (lib/images.nix): a consumer passes
      # its own `pkgs` and image `name` and gets the same derivation that is
      # checked below, with a content-hashed tag unless `tag` is given.
      lib = import ./lib/images.nix { inherit self; };

      packages = forAllSystems (system: lib.optionalAttrs (system == "x86_64-linux")
        ((import ./pkgs/plan-tools.nix { pkgs = import nixpkgs { inherit system; }; }) // {
          cmlq = import ./pkgs/cmlq.nix { pkgs = import nixpkgs { inherit system; }; };
        }) // {
        cmlw = cmlw.packages.${system}.cmlw;
        cmlf = cmlf.packages.${system}.cmlf;
        cmlk = cmlk.packages.${system}.cmlk;
        cmlm = cmlm.packages.${system}.cmlm;
        # The two bridges of cmlr as the deploying side runs them (bin/cmlr-<bridge>): the outbound bridge (SMTP in, provider HTTP
        # APIs out) and the inbound bridge (HTTP in, LMTP out, with the pause switch INBOUND_BRIDGE_PAUSE_FILE).
        outbound-bridge = cmlr.packages.${system}.outbound-bridge;
        inbound-bridge = cmlr.packages.${system}.inbound-bridge;
        stalwart-cli = nixpkgs-stalwart-cli.legacyPackages.${system}.stalwart-cli;
      });

      # ---------------------------------------------------------------
      # The bridges are real programs; their unit tests run in the cmlr repository.
      # ---------------------------------------------------------------
      checks = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          # The image builders evaluate on both systems. On aarch64-linux
          # cmlp/calp/cmlu/cmlq are not published yet, so the check passes a
          # stub tool and a reduced bridge tool list there; everywhere the
          # default name, a custom name, and an explicit tag are all asserted.
          # String context is discarded so the four derivations evaluate
          # without building any container tarball.
          mail-images =
            let
              stub = pkgs.writeText "stub-tool" "";
              onX86 = system == "x86_64-linux";

              defaultPlan =
                if onX86 then self.lib.mailPlanImage { inherit pkgs; }
                else self.lib.mailPlanImage { inherit pkgs; cmlp = stub; calp = null; };
              customPlan =
                if onX86 then self.lib.mailPlanImage { inherit pkgs; name = "example/mail-plan"; calp = null; extraContents = [ pkgs.jq ]; }
                else self.lib.mailPlanImage { inherit pkgs; name = "example/mail-plan"; cmlp = stub; calp = null; extraContents = [ pkgs.jq ]; };
              defaultBridge =
                if onX86 then self.lib.mailBridgeImage { inherit pkgs; }
                else self.lib.mailBridgeImage { inherit pkgs; tools = with self.packages.${system}; [ outbound-bridge inbound-bridge cmlw cmlf cmlk cmlm ]; };
              customBridge =
                self.lib.mailBridgeImage (
                  { inherit pkgs; name = "example/mail-bridge"; tag = "test"; }
                  // lib.optionalAttrs (!onX86) { tools = with self.packages.${system}; [ outbound-bridge inbound-bridge cmlw cmlf cmlk cmlm ]; }
                );

              ok =
                defaultPlan.imageName == "mail-plan"
                && customPlan.imageName == "example/mail-plan"
                && defaultBridge.imageName == "mail-bridge"
                && customBridge.imageName == "example/mail-bridge"
                && customBridge.imageTag == "test";
            in
            if ok
            then
              pkgs.writeText "nixmail-images-drvpaths"
                (builtins.unsafeDiscardStringContext
                  (lib.concatStringsSep "\n" [
                    defaultPlan.drvPath
                    customPlan.drvPath
                    defaultBridge.drvPath
                    customBridge.drvPath
                  ] + "\n"))
            else
              throw ''
                nixmail image builders FAILED:
                  defaultPlan.imageName  -> ${builtins.toJSON defaultPlan.imageName}
                  customPlan.imageName   -> ${builtins.toJSON customPlan.imageName}
                  defaultBridge.imageName -> ${builtins.toJSON defaultBridge.imageName}
                  customBridge.imageName/tag -> ${builtins.toJSON customBridge.imageName}/${builtins.toJSON customBridge.imageTag}
              '';

          # The plan tools evaluate (the derivation paths only, string context discarded as below): a broken input or
          # a package that no longer exists fails here without building either program.
          mail-plan-tools = pkgs.writeText "nixmail-plan-tools-drvpaths"
            (builtins.unsafeDiscardStringContext
              (lib.optionalString (system == "x86_64-linux") "${self.packages.${system}.cmlp.drvPath}
${self.packages.${system}.cmlu.drvPath}
${self.packages.${system}.calp.drvPath}
${self.packages.${system}.cmlq.drvPath}
" + "${self.packages.${system}.cmlw.drvPath}
${self.packages.${system}.cmlf.drvPath}
${self.packages.${system}.cmlk.drvPath}
${self.packages.${system}.cmlm.drvPath}
${self.packages.${system}.outbound-bridge.drvPath}
${self.packages.${system}.inbound-bridge.drvPath}
${self.packages.${system}.stalwart-cli.drvPath}
"));

          # ---------------------------------------------------------------
          # The inbound canary, asserted on the RENDERED systemd unit text
          # and on evaluation assertions. Disabled by default it creates no
          # unit; enabled with example.org values the service and timer
          # render the CANARY_* contract (SOPS_AGE_KEY_FILE only when an
          # age key file is given); the three invalid shapes (no package,
          # stateDir outside /var/lib/, pollSec above deadlineSec) are
          # refused at evaluation.
          # ---------------------------------------------------------------
          inbound-canary =
            let
              stubCanary = pkgs.writeShellScriptBin "mail-inbound-canary" "exit 0";

              baseModule = {
                fileSystems."/" = {
                  device = "nodev";
                  fsType = "tmpfs";
                };
                boot.loader.grub = {
                  enable = true;
                  devices = [ "nodev" ];
                };
                networking.hostName = "example-node";
                system.stateVersion = "25.05";
              };

              mkConfig = extra:
                (lib.nixosSystem {
                  inherit system;
                  modules = [
                    self.nixosModules."inbound-canary"
                    baseModule
                    extra
                  ];
                }).config;

              base = {
                nixmail.inboundCanary = {
                  enable = true;
                  package = stubCanary;
                  loginAs = "canary-reader";
                  from = "mail-canary@example.org";
                  to = "canary@example.org";
                  mailSecretsFile = "/run/secrets/mail-canary.yml";
                  relaySecretsFile = "/run/secrets/mail-relays.yml";
                };
              };

              disabled = (lib.nixosSystem {
                inherit system;
                modules = [
                  self.nixosModules."inbound-canary"
                  baseModule
                ];
              }).config;

              valid = mkConfig base;

              withAge = mkConfig (base // {
                nixmail.inboundCanary = base.nixmail.inboundCanary // {
                  ageKeyFile = "/run/secrets/age-key.txt";
                  dependsOnUnits = [ "secrets-ready.service" ];
                };
              });

              noPackage = mkConfig {
                nixmail.inboundCanary = base.nixmail.inboundCanary // { package = null; };
              };

              badStateDir = mkConfig {
                nixmail.inboundCanary = base.nixmail.inboundCanary // { stateDir = "/tmp/canary"; };
              };

              badPoll = mkConfig {
                nixmail.inboundCanary = base.nixmail.inboundCanary // { pollSec = 300; deadlineSec = 240; };
              };

              failsMentioning = host: needle:
                lib.any (a: !a.assertion && lib.hasInfix needle a.message) host.assertions;

              unit = host: name: host.systemd.units.${name}.text or "<no unit ${name}>";

              svc = unit valid "mail-inbound-canary.service";
              tmr = unit valid "mail-inbound-canary.timer";
              svcAge = unit withAge "mail-inbound-canary.service";

              needles = [
                "Type=oneshot"
                "TimeoutStartSec=360"
                "StateDirectory=mail-inbound-canary"
                "CANARY_MAILBOX=catchall"
                "CANARY_LOGIN_AS=canary-reader"
                "CANARY_FROM=mail-canary@example.org"
                "CANARY_TO=canary@example.org"
                "CANARY_DEADLINE_SEC=240"
                "CANARY_POLL_SEC=15"
                "CANARY_QUIET_SEC=21600"
                "CANARY_PROBE_MAX_GAP_SEC=86400"
              ];
              timerNeedles = [
                "OnBootSec=10min"
                "OnUnitActiveSec=3600s"
                "RandomizedDelaySec=60s"
                "Persistent=false"
              ];

              ok =
                !(lib.hasAttr "mail-inbound-canary.service" disabled.systemd.units)
                && !(lib.hasAttr "mail-inbound-canary.timer" disabled.systemd.units)
                && lib.all (a: a.assertion) valid.assertions
                && lib.all (n: lib.hasInfix n svc) needles
                && !(lib.hasInfix "SOPS_AGE_KEY_FILE" svc)
                && lib.all (n: lib.hasInfix n tmr) timerNeedles
                && lib.hasInfix "SOPS_AGE_KEY_FILE=/run/secrets/age-key.txt" svcAge
                && lib.hasInfix "After=" svcAge
                && lib.hasInfix "Requires=" svcAge
                && lib.hasInfix "secrets-ready.service" svcAge
                && failsMentioning noPackage "package"
                && failsMentioning badStateDir "stateDir"
                && failsMentioning badPoll "pollSec";
            in
            if ok
            then pkgs.runCommand "nixmail-inbound-canary" { } "touch $out"
            else
              throw ''
                nixmail inbound canary FAILED:
                  disabled has no units -> ${builtins.toJSON [
                    (lib.hasAttr "mail-inbound-canary.service" disabled.systemd.units)
                    (lib.hasAttr "mail-inbound-canary.timer" disabled.systemd.units)
                  ]}
                  valid assertions all pass -> ${builtins.toJSON (lib.all (a: a.assertion) valid.assertions)}
                  service -> ${builtins.toJSON svc}
                  timer -> ${builtins.toJSON tmr}
                  service with age key -> ${builtins.toJSON svcAge}
                  rejects package=null -> ${builtins.toJSON (failsMentioning noPackage "package")}
                  rejects stateDir=/tmp/canary -> ${builtins.toJSON (failsMentioning badStateDir "stateDir")}
                  rejects pollSec=300/deadlineSec=240 -> ${builtins.toJSON (failsMentioning badPoll "pollSec")}
              '';

          # All four modules composed into one system. They share the `nixmail.*`
          # namespace, so this is what catches a collision between two of them —
          # the failure mode a per-module check cannot see by construction.
          #
          # The string context around the derivation path MUST be discarded: a
          # store path inside a string is tracked as a build dependency, so
          # keeping it would BUILD an entire NixOS system rather than evaluate
          # one — minutes and a multi-gigabyte download versus seconds.
          modules-evaluate =
            let
              host = lib.nixosSystem {
                inherit system;
                modules = lib.attrValues self.nixosModules
                  ++ [ ./examples/host/configuration.nix ];
              };
            in
            pkgs.writeText "nixmail-host-drvpath"
              (builtins.unsafeDiscardStringContext host.config.system.build.toplevel.drvPath);

          # ---------------------------------------------------------------
          # Bulwark's memory cap, asserted on the RENDERED systemd units and
          # the RENDERED podman command line — never on the option value.
          #
          # That distinction is the entire point of this check. Both defects
          # it pins leave `nixmail.bulwark.memoryMax` and `.slice` holding
          # exactly the values the consumer wrote, so an assertion on the
          # options passes while the host runs uncapped:
          #
          #   * `memoryMax = "256m"` reaches podman's `--memory` (Docker's
          #     RAMInBytes, case-INsensitive: accepted) and systemd's
          #     `MemoryMax=` (case-SENSITIVE: "Invalid memory limit '256m',
          #     ignoring"). The slice sits at infinity and nothing says so.
          #   * `slice = "bulwark.slice"` passed through verbatim keys
          #     `systemd.slices."bulwark.slice"`, which NixOS renders as the
          #     unit `bulwark.slice.slice`, while `Slice=` names
          #     `bulwark.slice` — systemd auto-vivifies that second, empty
          #     slice and the container joins it instead.
          #
          # Reading the unit text is what catches both, so that is what this
          # reads. `.text`/`.script` carry store paths as string context;
          # they are compared, never embedded in the output, so evaluating
          # this builds nothing but an empty file.
          # ---------------------------------------------------------------
          bulwark-memory-cap =
            let
              hostConfig = bulwark: (lib.nixosSystem {
                inherit system;
                modules = lib.attrValues self.nixosModules
                  ++ [ ./examples/host/configuration.nix { nixmail.bulwark = bulwark; } ];
              }).config;

              # Both spellings a consumer might reasonably write for the same
              # slice. They must render identically — the module normalises
              # rather than passing the string to two grammars that disagree.
              suffixed = hostConfig { slice = "bulwark.slice"; };
              bare = hostConfig { slice = "bulwark"; };

              unit = host: name: host.systemd.units.${name}.text or "<no unit ${name}>";

              capped = host:
                # The slice systemd will actually parse carries the cap, in
                # the case systemd actually accepts.
                lib.hasInfix "MemoryMax=256M" (unit host "bulwark.slice")
                # …and the container is enrolled in THAT slice, not a
                # differently-named one that nothing configured.
                && lib.hasInfix "Slice=bulwark.slice" (unit host "podman-bulwark.service")
                # …and podman's own inner cap got the identical string.
                && lib.hasInfix "'--memory=256M'" host.systemd.services."podman-bulwark".script
                # Nothing was renamed into an adjacent unit on the way.
                && !(lib.hasAttr "bulwark.slice.slice" host.systemd.units);

              # A size the two parsers do not agree on must be refused at
              # evaluation, because neither parser will refuse it at runtime.
              rejected = value:
                lib.any (a: !a.assertion && lib.hasInfix "memoryMax" a.message)
                  (hostConfig { memoryMax = value; }).assertions;

              ok =
                capped suffixed && capped bare
                && rejected "256m" && rejected "256MB" && rejected "256MiB"
                # "0" is the disagreement in the opposite direction: podman's
                # "no limit" against systemd's "Memory limit '0' out of
                # range, ignoring". Both end uncapped, silently, so it is
                # refused too — `slice = null` is how you spell "no cap".
                && rejected "0" && rejected "0M"
                # …while the default and its neighbours stay legal.
                && !(rejected "256M") && !(rejected "1G") && !(rejected "268435456");
            in
            if ok
            then pkgs.runCommand "nixmail-bulwark-memory-cap" { } "touch $out"
            else
              throw ''
                nixmail bulwark memory cap FAILED:
                  units (slice = "bulwark.slice") -> ${builtins.toJSON (builtins.filter (lib.hasInfix "bulwark") (builtins.attrNames suffixed.systemd.units))}
                  bulwark.slice  -> ${builtins.toJSON (unit suffixed "bulwark.slice")}
                  Slice=/--memory -> ${builtins.toJSON (unit suffixed "podman-bulwark.service")}
                                     ${builtins.toJSON suffixed.systemd.services."podman-bulwark".script}
                  bare spelling renders the same -> ${builtins.toJSON (capped bare)}
                  rejects 256m/256MB/256MiB -> ${builtins.toJSON [ (rejected "256m") (rejected "256MB") (rejected "256MiB") ]}
                  rejects 0/0M              -> ${builtins.toJSON [ (rejected "0") (rejected "0M") ]}
                  accepts 256M/1G/bytes     -> ${builtins.toJSON [ (rejected "256M") (rejected "1G") (rejected "268435456") ]}
              '';

          # ---------------------------------------------------------------
          # The client catalogue. Three properties, and the third is the one
          # that matters: a selected tool nixpkgs does not package must be
          # REPORTED rather than quietly dropped, because a host that selects
          # a tool, evaluates cleanly and does not have it is the silent
          # partial outcome this option surface exists to prevent.
          # ---------------------------------------------------------------
          clients-catalogue =
            let
              evalClients = tools: (lib.evalModules {
                modules = [ ./modules/clients.nix { nixmail.clients.tools = tools; } ];
              }).config.nixmail.clients;

              none = evalClients [ ];
              both = evalClients [ "s-nail" "imapsync" ];

              ok =
                # Nothing selected contributes nothing, on every plane.
                none.archPackages == [ ] && none.nixosPackages == [ ]
                && none.unavailableOnNixos == [ ]
                # Both are official-repo pacman names, so neither may reach the AUR half -- and
                # nothing may reach it that is not there deliberately.
                && lib.sort (a: b: a < b) both.archPackages == [ "imapsync" "s-nail" ]
                && both.aurPackages == [ ]
                # nixpkgs packages exactly one of the two, and the other is NAMED rather than
                # silently missing.
                && both.nixosPackages == [ "imapsync" ]
                && both.unavailableOnNixos == [ "s-nail" ];
            in
            if ok
            then pkgs.runCommand "nixmail-clients-catalogue" { } "touch $out"
            else
              throw ''
                nixmail client catalogue FAILED:
                  selected both -> arch=${builtins.toJSON both.archPackages} aur=${builtins.toJSON both.aurPackages}
                                   nixos=${builtins.toJSON both.nixosPackages} unavailable=${builtins.toJSON both.unavailableOnNixos}
                  selected none -> arch=${builtins.toJSON none.archPackages} nixos=${builtins.toJSON none.nixosPackages}
              '';
        });

      formatter = forAllSystems (system: (import nixpkgs { inherit system; }).nixpkgs-fmt);
    };
}
