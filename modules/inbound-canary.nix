# modules/inbound-canary.nix
#
# Periodic end-to-end inbound-mail delivery canary: a scheduled oneshot
# that sends a probe message in through an external relay and watches for
# its arrival (and correct filing) in a mailbox over JMAP, writing a
# verdict to status.json in its state directory. This module only deploys
# the systemd service and timer; the probe program itself is supplied by
# the consumer through the `package` option, so any executable
# implementing the CANARY_* environment contract can be used.
{ config, lib, ... }:

let
  cfg = config.nixmail.inboundCanary;
  stateDirStr = toString cfg.stateDir;
  stateDirBaseName = lib.removePrefix "/var/lib/" stateDirStr;
  stateDirValid = lib.hasPrefix "/var/lib/" stateDirStr && stateDirBaseName != "";
in
{
  options.nixmail.inboundCanary = {
    enable = lib.mkEnableOption "the end-to-end inbound-mail delivery canary";

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      example = "pkgs.writeShellScriptBin \"mail-inbound-canary\" \"...\"";
      description = ''
        The canary program to run. Its executable is used as the service
        `ExecStart` (via `lib.getExe`). Required when the module is
        enabled: pass a published canary release binary or a wrapped
        script derivation implementing the `CANARY_*` environment
        contract.
      '';
    };

    loginAs = lib.mkOption {
      type = lib.types.str;
      example = "canary-reader";
      description = ''
        Member login identifier read from the mail secrets file; the
        canary signs in as this login to watch the target mailbox.
      '';
    };

    mailbox = lib.mkOption {
      type = lib.types.str;
      default = "catchall";
      description = ''
        Target mailbox or group account watched for the probe message.
      '';
    };

    from = lib.mkOption {
      type = lib.types.str;
      example = "mail-canary@example.org";
      description = "Envelope/header sender for the probe message.";
    };

    to = lib.mkOption {
      type = lib.types.str;
      example = "canary@example.org";
      description = "Probe recipient address.";
    };

    deadlineSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 240;
      description = "Seconds to wait for probe arrival before marking inbound broken.";
    };

    pollSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 15;
      description = "Seconds between JMAP arrival polls within a run.";
    };

    quietSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 21600;
      description = "Mailbox silence threshold, in seconds, before spending a probe.";
    };

    intervalSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3600;
      description = ''
        Monotonic interval, in seconds, between canary runs
        (`OnUnitActiveSec`).
      '';
    };

    probeMaxGapSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 86400;
      description = "Maximum seconds without sending a filing-verification probe.";
    };

    mailSecretsFile = lib.mkOption {
      type = lib.types.path;
      example = "/run/secrets/mail-canary.yml";
      description = ''
        Path to the mail credentials file (`CANARY_MAIL_SECRETS`).
      '';
    };

    relaySecretsFile = lib.mkOption {
      type = lib.types.path;
      example = "/run/secrets/mail-relays.yml";
      description = ''
        Path to the outbound relay credentials file
        (`CANARY_RELAY_SECRETS`).
      '';
    };

    ageKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/run/secrets/age-key.txt";
      description = ''
        Optional age identity file, exported as `SOPS_AGE_KEY_FILE`
        when non-null.
      '';
    };

    stateDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/mail-inbound-canary";
      description = ''
        Persistent state directory where `status.json` is written; must
        live under `/var/lib/` so systemd `StateDirectory=` can manage
        it.
      '';
    };

    dependsOnUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "sops-nix.service" ];
      description = ''
        Extra systemd units ordered before and required by the canary
        service.
      '';
    };

    onBootSec = lib.mkOption {
      type = lib.types.str;
      default = "10min";
      description = "Delay after boot before the first timer tick (`OnBootSec`).";
    };

    randomizedDelaySec = lib.mkOption {
      type = lib.types.str;
      default = "60s";
      description = "Randomised timer jitter (`RandomizedDelaySec`).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.package != null;
        message = "nixmail.inboundCanary.package must be set when nixmail.inboundCanary.enable is true.";
      }
      {
        assertion = stateDirValid;
        message = "nixmail.inboundCanary.stateDir must live under /var/lib/ so systemd StateDirectory= can manage it (got ${stateDirStr}).";
      }
      {
        assertion = cfg.pollSec <= cfg.deadlineSec;
        message = "nixmail.inboundCanary.pollSec (${toString cfg.pollSec}) must not exceed deadlineSec (${toString cfg.deadlineSec}).";
      }
    ];

    systemd.services.mail-inbound-canary = {
      description = "End-to-end inbound mail delivery canary";
      after = [ "network-online.target" ] ++ cfg.dependsOnUnits;
      wants = [ "network-online.target" ];
      requires = cfg.dependsOnUnits;

      serviceConfig = {
        Type = "oneshot";
        TimeoutStartSec = cfg.deadlineSec + 120;
        StateDirectory = stateDirBaseName;
        ExecStart = if cfg.package != null then lib.getExe cfg.package else "";
      };

      environment = {
        CANARY_STATE_DIR = stateDirStr;
        CANARY_MAIL_SECRETS = toString cfg.mailSecretsFile;
        CANARY_RELAY_SECRETS = toString cfg.relaySecretsFile;
        CANARY_MAILBOX = cfg.mailbox;
        CANARY_LOGIN_AS = cfg.loginAs;
        CANARY_FROM = cfg.from;
        CANARY_TO = cfg.to;
        CANARY_DEADLINE_SEC = toString cfg.deadlineSec;
        CANARY_POLL_SEC = toString cfg.pollSec;
        CANARY_QUIET_SEC = toString cfg.quietSec;
        CANARY_PROBE_MAX_GAP_SEC = toString cfg.probeMaxGapSec;
      } // lib.optionalAttrs (cfg.ageKeyFile != null) {
        SOPS_AGE_KEY_FILE = toString cfg.ageKeyFile;
      };
    };

    systemd.timers.mail-inbound-canary = {
      description = "Periodic end-to-end inbound mail delivery canary";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = cfg.onBootSec;
        OnUnitActiveSec = "${toString cfg.intervalSec}s";
        RandomizedDelaySec = cfg.randomizedDelaySec;
        Persistent = false;
      };
    };
  };
}
