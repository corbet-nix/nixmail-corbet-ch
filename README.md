# nixmail

A self-hosted mail stack for a small NixOS host: Stalwart (IMAP, JMAP, SMTP
submission), the Bulwark webmail frontend, and two bridge daemons that let a
mail server work on a host with unusual outbound and inbound delivery paths.
Identity — an LDAP directory and an OIDC/SSO provider — is not provided by
this repository; the Stalwart module contains an LDAP *client* configuration
that can be pointed at any directory server.

The repository also re-exports the mail tools from the corbet-mail
repositories (plan render/diff/apply, user rendering, queue watchdog, web
settings sync, Sieve rules, certificates and metrics) and a client-tool
catalogue as packages and options. All service modules are independent
NixOS modules: there is no shared core that has to be imported first.

## Repository layout

```text
flake.nix                        # modules, packages, lib, checks, formatter
lib/clients.nix                  # client tool catalogue (pacman/nixpkgs data)
lib/images.nix                   # OCI image builders (mailPlanImage, mailBridgeImage)
modules/stalwart.nix             # Stalwart mail server
modules/bulwark.nix              # Bulwark webmail container
modules/outbound-bridge.nix      # SMTP -> HTTPS-API relay
modules/inbound-bridge.nix       # HTTP -> LMTP relay
modules/inbound-canary.nix       # end-to-end inbound delivery canary (service + timer)
modules/clients.nix              # client tool selection options
examples/host/configuration.nix  # minimal composition used by the eval check
```

## Flake outputs

Each service module is exported as a `nixosModules` entry. Option names with
hyphens keep their quoted attribute names.

| Output | Contents |
|---|---|
| `nixosModules.stalwart` | Stalwart module (takes `probeFact`/`collectProbes` from the `nixhost` input) |
| `nixosModules.bulwark` | Bulwark webmail module |
| `nixosModules."outbound-bridge"` | Outbound bridge module |
| `nixosModules."inbound-bridge"` | Inbound bridge module |
| `nixosModules."inbound-canary"` | End-to-end inbound-mail delivery canary (service + timer; probe program supplied via `nixmail.inboundCanary.package`) |
| `nixosModules.clients` | Client tool selection options (publishes package intent, installs nothing) |
| `systemManagerModules.clients` | The same `modules/clients.nix` file for system-manager |
| `packages.x86_64-linux.cmlp` | Mail plan diff/apply tool: the released static executable and its scripts, fetched by version and checksum |
| `packages.x86_64-linux.calp` | Calendar plan tool (drift and apply of the calendar permissions and services): the released static executable and its job scripts `calp-drift`, `calp-apply`, fetched by version and checksum |
| `packages.x86_64-linux.cmlq` | Mail spool watchdog (mail queue family): the released executable, fetched by version and checksum |
| `packages.x86_64-linux.cmlu` | Mail user/plan render tool: the released static executable and its appliers, fetched by version and checksum |
| `packages.x86_64-linux.cmlw` | Webmail settings sync (mail web family): the released static executable, fetched by version and checksum |
| `packages.<system>.cmlf` | Mail filter (Sieve) tool |
| `packages.<system>.cmlk` | Mail keys/certificates tool |
| `packages.<system>.cmlm` | Mail metrics settings tool |
| `packages.<system>.outbound-bridge` | Outbound bridge program from cmlr |
| `packages.<system>.inbound-bridge` | Inbound bridge program from cmlr |
| `packages.<system>.stalwart-cli` | Management CLI, pinned on a separate nixpkgs revision |
| `lib.mailPlanImage` | Parameterized OCI image builder for the mail and calendar plan jobs |
| `lib.mailBridgeImage` | Parameterized OCI image builder for the mail bridges, spool watchdog and applier jobs |
| `checks.<system>.*` | Six evaluation checks, described below |
| `formatter.<system>` | `nixpkgs-fmt` |

`supportedSystems` is `x86_64-linux` and `aarch64-linux`. The flake exports
no `nixosConfigurations` and no overlays.

### Container images (`lib.mailPlanImage`, `lib.mailBridgeImage`)

Both builders only assemble existing `packages` outputs and nixpkgs runtime
packages via `pkgs.dockerTools.buildLayeredImage`; nothing is compiled here.
When `tag` is left `null` (the default) the tag is derived from the image
content hash, so a job that names the tag is pinned to exactly this build.
Both images run under the unprivileged `65534:65534` UID/GID and carry a CA
bundle (`SSL_CERT_FILE`).

- `lib.mailPlanImage` — mail and calendar plan jobs (drift reports and plan
  apply). Parameters: `pkgs` (required), `name` (default `"mail-plan"`),
  `tag` (default `null`), `cmlp`, `calp` (optional; omit with `calp = null`),
  `stalwart-cli` (each defaulting to this flake's `packages`), and
  `extraContents` (default `[ ]`). Contents are `cmlp`, optional `calp`,
  `stalwart-cli`, a minimal shell/toolset (`bashInteractive`, `coreutils`,
  `gnused`, `gnugrep`), `cacert` and `fakeNss`, plus a world-writable `/tmp`.
- `lib.mailBridgeImage` — mail bridges, spool watchdog and applier jobs.
  Parameters: `pkgs` (required), `name` (default `"mail-bridge"`), `tag`
  (default `null`), `python` (default `pkgs.python314`),
  `extraPythonPackages` (default `_: [ ]`, called with the package set and
  appended to `httpx` and `aiosmtpd`), `tools` (defaulting to this flake's
  `outbound-bridge`, `inbound-bridge`, `cmlq`, `cmlw`, `cmlf`, `cmlk`, `cmlm`,
  `cmlu` and `cmlp`), and `extraContents` (default `[ ]`). The entrypoint is
  `/bin/python3`.

## What the modules do

- **`stalwart`** renders Stalwart's 0.16 registry-object configuration
  (domains, listeners, LDAP directory client, TLS certificate, MTA routing,
  CORS, web UI, spam rules) as an NDJSON apply-plan and applies it with
  `stalwart-cli`. The plan is create-only and intended for a fresh database:
  a guard detects domains from the plan already present in the database and
  then refuses to apply again. A separate settings plan carries idempotent
  `update` operations (size limits and similar mutable values) and is
  re-applied when the rendered values change. DKIM keys are not rendered.
- **`bulwark`** runs the upstream Bulwark OCI image as a rootless podman
  container. By default the image is fetched at build time
  (`dockerTools.pullImage`) and loaded from the Nix store at runtime, so the
  target host never contacts the container registry. Setting
  `imageFile = null` switches to a normal runtime pull.
- **`outbound-bridge`** accepts SMTP from the mail server and re-sends each
  message through an ordered chain of HTTPS transactional-mail provider
  APIs, stopping at the first success. If every provider fails it returns an
  SMTP retry status. The program lives in the `cmlr` repository; this module
  deploys it.
- **`inbound-bridge`** accepts an HTTP POST containing a raw message and
  delivers it through LMTP, one transaction per recipient, mapping the LMTP
  result to an HTTP status. It does no parsing, Sieve or alias resolution.
  The program lives in `cmlr`; this module deploys it.
- **`inbound-canary`** deploys a periodic end-to-end inbound delivery
  check: a oneshot service and monotonic timer that run the consumer-supplied
  probe program (`nixmail.inboundCanary.package`), which sends a probe
  through an external relay and watches for its arrival and filing in a
  mailbox, writing a verdict to `status.json` in its state directory. This
  repository contains no probe program code; the module only renders the
  `mail-inbound-canary` service/timer and the `CANARY_*` environment
  contract. Generic single-hop probers such as Prometheus Blackbox
  Exporter or Gatus complement it for endpoint reachability (DNS MX,
  SMTP/IMAP banners, HTTP) but do not verify end-to-end delivery and
  Inbox-versus-Junk filing.
- **`clients`** is an option surface only. It maps a selection of client
  tools to Arch `pacman`, AUR and nixpkgs package names, and names any
  selected tool that nixpkgs does not package. It installs nothing.

## Options

### `nixmail.stalwart`

#### Core

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.stalwart.enable` | boolean | `false` | Enable the Stalwart module. |
| `nixmail.stalwart.package` | package | `pkgs.stalwart_0_16` | Server package; the rendered plan targets one registry schema. |
| `nixmail.stalwart.cliPackage` | package | `pkgs.stalwart-cli` | CLI used by the bootstrap and settings units and for manual work. |
| `nixmail.stalwart.user` | string | `"stalwart-mail"` | System user the server runs as. |
| `nixmail.stalwart.group` | string | `"stalwart-mail"` | System group the server runs as. |
| `nixmail.stalwart.uid` | null or integer | uid of `nixiam.posix.identities.<user>`, else `null` | Numeric uid for the service user; explicit values win. |
| `nixmail.stalwart.gid` | null or integer | `nixiam.posix.groups.<group>`, else the resolved gid of `nixiam.posix.identities.<group>`, else `null` | Numeric gid for the service group. |
| `nixmail.stalwart.stateDir` | path | `"/var/lib/stalwart-mail"` | Base state directory, realized through systemd `StateDirectory=`. |
| `nixmail.stalwart.dataDir` | path | `<stateDir>/data` | RocksDB store path written into `config.json`. |
| `nixmail.stalwart.domains` | attribute set of submodule | `{ }` | Mail domains, keyed by domain name; the bootstrap plan renders from this. |
| `nixmail.stalwart.defaultDomain` | string | required | Key of `domains` used as `SystemSettings.defaultDomainId`. |
| `nixmail.stalwart.publicHostname` | string | `"mail.example.org"` | `SystemSettings.defaultHostname`. |
| `nixmail.stalwart.httpPublicUrl` | string | required | Public HTTPS origin exported as `STALWART_PUBLIC_URL` and advertised in the JMAP session. |
| `nixmail.stalwart.listeners` | attribute set of submodule | lmtp `127.0.0.1:2424`, submission `127.0.0.1:587`, imap `127.0.0.1:143`, http `127.0.0.1:8080` | Loopback-bound listeners. |
| `nixmail.stalwart.publicListeners.enable` | boolean | `false` | Create the four public TLS listeners (IMAPS 993, SMTPS 465, Submission 587, POP3S 995). |
| `nixmail.stalwart.publicListeners.bindAddress` | string | `"[::]"` | Bind address for the four public listeners, concatenated with `:<port>`. |
| `nixmail.stalwart.forceOutboundThroughSmarthost` | boolean | `true` when `smarthost` is set, else `false` | Install an `MtaOutboundStrategy` routing every non-local message through `smarthost`. |
| `nixmail.stalwart.permissiveCors` | boolean | `false` | Set `Http.usePermissiveCors` (wildcard Access-Control-Allow-Origin). |
| `nixmail.stalwart.dependsOnUnits` | list of strings | `[ ]` | Units the server is ordered after (`after`, not `wants`/`requires`). |
| `nixmail.stalwart.openFirewall` | boolean | `false` | Open TCP 993/465/587/995 when `publicListeners.enable` is also set. |

#### `nixmail.stalwart.domains.<name>`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `...domains.<name>.enable` | boolean | `true` | Emit this domain's `create` operation in the bootstrap plan. |
| `...domains.<name>.catchAll` | null or string | `null` | Address that receives mail for unrecognized recipients at the domain. |
| `...domains.<name>.subAddressing` | boolean | `true` | Accept RFC 5233 `user+tag@domain` sub-addressing. |

#### `nixmail.stalwart.listeners.<name>`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `...listeners.<name>.protocol` | one of `smtp`, `imap`, `pop3`, `lmtp`, `http` | required | Service the listener speaks. |
| `...listeners.<name>.bind` | string | required | `host:port` or `[ipv6]:port` literal. |
| `...listeners.<name>.useTls` | boolean | `false` | Whether TLS is available on the listener. |
| `...listeners.<name>.tlsImplicit` | boolean | `false` | Implicit TLS (`true`) versus STARTTLS (`false` with `useTls`). |

#### TLS and ACME

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.stalwart.tls.certificateFile` | null or path | `null` | Externally managed certificate chain (PEM). |
| `nixmail.stalwart.tls.keyFile` | null or path | `null` | Private key matching `certificateFile`. |
| `nixmail.stalwart.acme.enable` | boolean | `false` | Manage certificates through `security.acme` with a DNS-01 challenge. |
| `nixmail.stalwart.acme.email` | string | required | Let's Encrypt account contact address. |
| `nixmail.stalwart.acme.hostname` | string | required | Certificate name and `security.acme.certs.<name>` key. |
| `nixmail.stalwart.acme.extraDomainNames` | list of strings | `[ ]` | Additional subject alternative names. |
| `nixmail.stalwart.acme.dnsProvider` | string | `"cloudflare"` | lego DNS provider name. |
| `nixmail.stalwart.acme.credentialsFile` | null or path | `null` | Environment file with the DNS provider credentials. |
| `nixmail.stalwart.acme.dnsResolver` | null or string | `null` | `host:port` resolver lego queries for the propagation check. |

#### Smarthost

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.stalwart.smarthost` | null or submodule | `null` | Outbound relay route; `null` attempts direct MX delivery. |
| `...smarthost.host` | string | required | Address of the outbound relay. |
| `...smarthost.port` | port | `587` | Relay port. |
| `...smarthost.protocol` | string | `"smtp"` | Relay protocol. |
| `...smarthost.implicitTls` | boolean | `false` | Use implicit TLS to the relay. |
| `...smarthost.allowInvalidCerts` | boolean | `true` | Skip certificate validation when connecting to the relay. |
| `...smarthost.name` | string | `"smarthost"` | Registry object name, also referenced by the routing expression. |

#### LDAP directory client

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.stalwart.ldap.url` | string | `"ldap://127.0.0.1:3890"` | LDAP URL of the directory. |
| `nixmail.stalwart.ldap.baseDn` | string | required | Directory base DN. |
| `nixmail.stalwart.ldap.bindDn` | null or string | `null` (resolves to `uid=admin,ou=people,<baseDn>`) | Bind DN used for the search. |
| `nixmail.stalwart.ldap.bindPasswordFile` | path | required | File containing the bind password; only the path is rendered. |
| `nixmail.stalwart.ldap.description` | string | `"External LDAP directory"` | Description on the Directory registry object. |
| `nixmail.stalwart.ldap.mailGroupDn` | string | `cn=mail,ou=groups,<baseDn>` | Group whose membership gates mail delivery. |
| `nixmail.stalwart.ldap.filterLogin` | string | lookup by uid, primary mail, or alias attributes | Filter used to find a principal by login name. |
| `nixmail.stalwart.ldap.filterMailbox` | string | membership in `mailGroupDn` plus primary mail/alias match | Filter deciding whether an address may receive mail. |
| `nixmail.stalwart.ldap.filterMemberOf` | string | group lookup by `uniqueMember` | Filter used for group-membership lookups. |
| `nixmail.stalwart.ldap.groupClass` | string | `"groupOfUniqueNames"` | objectClass of group entries. |
| `nixmail.stalwart.ldap.attrEmail` | list of strings | `[ "mail" ]` | Attribute(s) holding a primary email address. |
| `nixmail.stalwart.ldap.attrEmailAlias` | list of strings | `[ ]` | Attribute(s) holding secondary email addresses. |
| `nixmail.stalwart.ldap.attrMemberOf` | list of strings | `[ "memberOf" ]` | Attribute(s) exposing group memberships. |
| `nixmail.stalwart.ldap.attrSecret` | list of strings | `[ "dummyStalwartSecret" ]` | Placeholder secret attribute required by the registry schema. |
| `nixmail.stalwart.ldap.poolMaxConnections` | positive integer | `10` | LDAP connection pool size. |

#### Offline resources and build workarounds

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.stalwart.offlineResources.webui` | null or path | build-time fetched web UI archive | Store path of the admin/account web UI asset; `null` lets Stalwart fetch it at runtime. |
| `nixmail.stalwart.offlineResources.webuiSource` | attribute set of strings | `{ url, hash, version }` of the pinned web UI release | Read-only description of the web UI pin. |
| `nixmail.stalwart.offlineResources.webuiUrlPrefixes` | list of strings | `[ "/admin" "/account" ]` | HTTP path prefixes the web UI is mounted under. |
| `nixmail.stalwart.offlineResources.spamFilterRules` | null or path | build-time fetched ruleset | Store path of the spam-filter ruleset; `null` fetches at runtime. |
| `nixmail.stalwart.offlineResources.spamFilterRulesSource` | attribute set of strings | `{ url, hash, version }` of the pinned ruleset | Read-only description of the ruleset pin. |
| `nixmail.stalwart.workarounds.dropSystemJemalloc` | boolean | `false` | Rebuild `package` without `pkgs.rust-jemalloc-sys` in `buildInputs`. |
| `nixmail.stalwart.workarounds.skipCargoCheck` | boolean | `false` | Rebuild `package` with `doCheck = false`. |

#### Recovery admin and bootstrap

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.stalwart.recoveryAdmin.enable` | boolean | `true` | Provide the break-glass admin credential and use it for the bootstrap unit. |
| `nixmail.stalwart.recoveryAdmin.username` | string | `"recovery-admin"` | Username portion of `STALWART_RECOVERY_ADMIN`. |
| `nixmail.stalwart.recoveryAdmin.passwordFile` | path | required | File read at every service start for the recovery-admin password. |
| `nixmail.stalwart.bootstrap.enable` | boolean | `true` | Run the create-only bootstrap unit. |
| `nixmail.stalwart.bootstrap.markerFile` | path | `<stateDir>/.applied-plan` | Records the hash of the last applied bootstrap plan. |
| `nixmail.stalwart.bootstrap.readinessTimeout` | positive integer | `120` | Seconds to poll for the management API (every 2 s). |
| `nixmail.stalwart.bootstrap.continueOnError` | boolean | `true` | Pass `--continue-on-error` to `stalwart-cli apply`. |
| `nixmail.stalwart.bootstrap.extraPlanOps` | list of attribute sets | `[ ]` | Additional raw registry operations appended to the bootstrap plan. |

#### Size limits and settings plan

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.stalwart.limits.markerFile` | path | `<stateDir>/.applied-settings` | Records the hash of the last applied settings plan. |
| `nixmail.stalwart.limits.smtpMaxMessageSize` | null or positive integer | `null` | Wire-format message size accepted by SMTP/LMTP and advertised in `SIZE`. |
| `nixmail.stalwart.limits.smtpMaxMessageSizeByPort` | attribute set of positive integers | `{ }` | Per-listener overrides keyed by local port. |
| `nixmail.stalwart.limits.emailMaxMessageSize` | null or positive integer | `null` | Largest assembled message the JMAP layer submits, in wire bytes. |
| `nixmail.stalwart.limits.emailMaxAttachmentSize` | null or positive integer | `null` | Summed attachment size in raw octets. |
| `nixmail.stalwart.limits.jmapMaxUploadSize` | null or positive integer | `null` | Largest single JMAP upload in raw octets. |
| `nixmail.stalwart.limits.jmapUploadQuota` | null or positive integer | `null` | Per-account temporary upload quota in bytes. |
| `nixmail.stalwart.limits.imapMaxRequestSize` | null or positive integer | `null` | Largest IMAP request in wire bytes (`APPEND` ceiling). |
| `nixmail.stalwart.limits.restartServerAfterApply` | boolean | `true` | Restart `stalwart.service` after the settings plan is applied. |
| `nixmail.stalwart.limits.extraSettingsOps` | list of attribute sets | `[ ]` | Additional idempotent `update` operations for the settings plan. |

#### Queue monitor

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.stalwart.queueMonitor.enable` | boolean | `false` | Run a timer and unit that fail when outbound mail is stuck in the queue. |
| `nixmail.stalwart.queueMonitor.maxAgeMinutes` | positive integer | `30` | Age after which a queued message makes the unit fail. |
| `nixmail.stalwart.queueMonitor.interval` | string | `"*:0/15"` | systemd `OnCalendar` expression for the check. |

### `nixmail.bulwark`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.bulwark.enable` | boolean | `false` | Enable the Bulwark container. |
| `nixmail.bulwark.image.name` | string | `"ghcr.io/bulwarkmail/webmail"` | Container image repository, without tag or digest. |
| `nixmail.bulwark.image.tag` | string | `"1.7.3"` | Human-readable image tag. |
| `nixmail.bulwark.image.digest` | string | `"sha256:a8a66a19bd038b695d18c354ef33fd978b48191d2cdc1caced6e805346fbf030"` | Manifest-index digest the build-time image pull uses. |
| `nixmail.bulwark.image.sha256` | string | `"sha256-jpeQ35LLsvlqgpjboiQEdZBiaTL316pxS4pfWxpgBm8="` | Expected fixed-output hash of the pulled image tarball. |
| `nixmail.bulwark.imageFile` | null or path | image tarball built by `dockerTools.pullImage` | Store path loaded by podman; `null` pulls at runtime instead. |
| `nixmail.bulwark.listenAddress` | string | `"127.0.0.1"` | Host address the container port is published on. |
| `nixmail.bulwark.port` | port | `3000` | Host port mapped to the container's fixed internal port 3000. |
| `nixmail.bulwark.jmapServerUrl` | string | required | Public, browser-reachable JMAP origin Bulwark is configured against. |
| `nixmail.bulwark.appName` | string | `"Webmail"` | Branding name in the UI title bar and PWA manifest. |
| `nixmail.bulwark.oidc.enable` | boolean | `false` | Enable Bulwark's OIDC environment surface. |
| `nixmail.bulwark.oidc.issuerUrl` | string | required | OIDC issuer URL used for endpoint discovery. |
| `nixmail.bulwark.oidc.clientId` | string | `"webmail"` | OAuth `client_id`. |
| `nixmail.bulwark.oidc.onlySso` | boolean | `false` | Hide the username/password form and force SSO. |
| `nixmail.bulwark.stateDir` | path | required | Host directory bind-mounted at `/app/data`. |
| `nixmail.bulwark.environmentFile` | path | required | Environment file supplying `SESSION_SECRET` (and optionally `OAUTH_CLIENT_SECRET`). |
| `nixmail.bulwark.dependsOnUnits` | list of strings | `[ ]` | Units the container is ordered after and requires. |
| `nixmail.bulwark.memoryMax` | string | `"256M"` | Memory cap passed to podman `--memory` and, when `slice` is set, to the slice's `MemoryMax=`. |
| `nixmail.bulwark.slice` | null or string | `null` | systemd slice to place the unit in; bare name or full unit name accepted. |
| `nixmail.bulwark.manageBackend` | boolean | `true` | Set `virtualisation.podman.enable` and `virtualisation.oci-containers.backend`. |
| `nixmail.bulwark.backend` | one of `podman`, `docker` | `"podman"` | OCI backend used when `manageBackend` is true. |
| `nixmail.bulwark.settings` | attribute set of strings | `{ }` | Extra environment variables; typed options win over the same keys. |

### `nixmail.outboundBridge`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.outboundBridge.enable` | boolean | `false` | Enable the outbound bridge. |
| `nixmail.outboundBridge.package` | package | `pkgs.python3` with `aiosmtpd`, `httpx` and `dnspython` | Interpreter and package set the bridge runs under. |
| `nixmail.outboundBridge.port` | port | `2525` | SMTP port the bridge listens on. |
| `nixmail.outboundBridge.bindHost` | string | `"127.0.0.1"` | Address the SMTP listener binds; a wildcard is rejected. |
| `nixmail.outboundBridge.bindInterface` | null or string | `null` | Resolve `bindHost` from `config.nixhost.resources.net.<interface>.addresses.<role>`. |
| `nixmail.outboundBridge.bindInterfaceRole` | string | `"lan"` | Role key used with `bindInterface`. |
| `nixmail.outboundBridge.allowedClients` | list of strings | loopback IPv4 `/32` and IPv6 `/128` | Additional source addresses or CIDRs allowed to relay; `bindHost` is always added. |
| `nixmail.outboundBridge.keysEnvFile` | path | required | Environment file with provider API keys. |
| `nixmail.outboundBridge.dependsOnUnits` | list of strings | `[ ]` | Units this service is ordered after and requires. |
| `nixmail.outboundBridge.relayChain` | null or list of relay names | `null` | Ordered provider override; `null` uses the built-in order. |
| `nixmail.outboundBridge.defaultRelayChain` | list of relay names | computed from `bridge.py`'s `DEFAULT_CHAIN_ORDER` | Read-only built-in failover order. Relay names: `brevo`, `resend`, `mailersend`, `smtp2go`, `postmark`. |
| `nixmail.outboundBridge.msRouting.enable` | boolean | `true` | Try `msRouting.relay` first for Microsoft-hosted recipients. |
| `nixmail.outboundBridge.msRouting.relay` | relay name | `"postmark"` | Relay preferred for Microsoft-hosted recipients. |
| `nixmail.outboundBridge.maxMessageSize` | positive integer | `26214400` | Largest message accepted by aiosmtpd's `data_size_limit`. |
| `nixmail.outboundBridge.httpTimeout` | positive number | `30` | Per-request HTTPS timeout in seconds. |
| `nixmail.outboundBridge.logLevel` | one of `DEBUG`, `INFO`, `WARNING`, `ERROR` | `"INFO"` | Python logging level. |
| `nixmail.outboundBridge.nat64Resolvers` | list of strings | three public NAT64/DNS64 resolver addresses | Resolvers used to reach IPv4-only relay APIs over IPv6. |
| `nixmail.outboundBridge.memoryHigh` | string | `"96M"` | systemd `MemoryHigh=` for the service. |
| `nixmail.outboundBridge.memoryMax` | string | `"160M"` | systemd `MemoryMax=` for the service. |

### `nixmail.inboundBridge`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.inboundBridge.enable` | boolean | `false` | Enable the inbound bridge. |
| `nixmail.inboundBridge.listenHost` | string | `"127.0.0.1"` | Address the HTTP listener binds. |
| `nixmail.inboundBridge.listenPort` | port | `2526` | HTTP listener port. |
| `nixmail.inboundBridge.lmtpHost` | string | `"127.0.0.1"` | Address of the mail server's LMTP listener. |
| `nixmail.inboundBridge.lmtpPort` | port | `24` | Port of the mail server's LMTP listener. |
| `nixmail.inboundBridge.lhloName` | string | `config.networking.fqdnOrHostName` | Name announced in the LMTP `LHLO` greeting. |
| `nixmail.inboundBridge.maxSizeBytes` | positive integer | `67108864` | Largest request body accepted before an HTTP 400. |
| `nixmail.inboundBridge.lmtpTimeoutSeconds` | positive integer | `60` | LMTP socket timeout per delivery. |
| `nixmail.inboundBridge.secretFile` | null or path | `null` | Environment file containing `INBOUND_BRIDGE_SECRET=<token>`. |
| `nixmail.inboundBridge.allowUnauthenticated` | boolean | `false` | Permit startup with no secret and accept unauthenticated POSTs. |
| `nixmail.inboundBridge.allowedClientAddresses` | list of strings | `[ ]` | Optional source-address restriction checked before the bearer secret. |
| `nixmail.inboundBridge.logLevel` | string | `"INFO"` | Python logging level name. |
| `nixmail.inboundBridge.dependsOnUnits` | list of strings | `[ ]` | Units this service is ordered after and requires. |

### `nixmail.inboundCanary`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.inboundCanary.enable` | boolean | `false` | Enable the end-to-end inbound-mail delivery canary. |
| `nixmail.inboundCanary.package` | null or package | `null` (required when enabled) | Canary program run as `ExecStart` via `lib.getExe`; a published release binary or a wrapped script derivation implementing the `CANARY_*` contract. |
| `nixmail.inboundCanary.loginAs` | string | required | Member login identifier read from the mail secrets file. |
| `nixmail.inboundCanary.mailbox` | string | `"catchall"` | Target mailbox/group account watched for the probe message. |
| `nixmail.inboundCanary.from` | string | required | Envelope/header sender for the probe. |
| `nixmail.inboundCanary.to` | string | required | Probe recipient address. |
| `nixmail.inboundCanary.deadlineSec` | positive integer | `240` | Seconds to wait for probe arrival before marking inbound broken. |
| `nixmail.inboundCanary.pollSec` | positive integer | `15` | Seconds between JMAP arrival polls within a run. |
| `nixmail.inboundCanary.quietSec` | positive integer | `21600` | Mailbox silence threshold before spending a probe. |
| `nixmail.inboundCanary.intervalSec` | positive integer | `3600` | Monotonic interval between canary runs (`OnUnitActiveSec`). |
| `nixmail.inboundCanary.probeMaxGapSec` | positive integer | `86400` | Maximum seconds without sending a filing-verification probe. |
| `nixmail.inboundCanary.mailSecretsFile` | path | required | Mail credentials file (`CANARY_MAIL_SECRETS`). |
| `nixmail.inboundCanary.relaySecretsFile` | path | required | Outbound relay credentials file (`CANARY_RELAY_SECRETS`). |
| `nixmail.inboundCanary.ageKeyFile` | null or path | `null` | Optional age identity file exported as `SOPS_AGE_KEY_FILE` when non-null. |
| `nixmail.inboundCanary.stateDir` | path | `"/var/lib/mail-inbound-canary"` | State directory for `status.json`; must live under `/var/lib/`. |
| `nixmail.inboundCanary.dependsOnUnits` | list of strings | `[ ]` | Extra units ordered before and required by the canary service. |
| `nixmail.inboundCanary.onBootSec` | string | `"10min"` | Delay after boot before the first timer tick (`OnBootSec`). |
| `nixmail.inboundCanary.randomizedDelaySec` | string | `"60s"` | Randomised timer jitter (`RandomizedDelaySec`). |

The service is `mail-inbound-canary.service` (oneshot,
`TimeoutStartSec = deadlineSec + 120`, `StateDirectory` from `stateDir`)
and the timer is `mail-inbound-canary.timer` (`Persistent = false`).
Open-source single-hop endpoint probers (Prometheus Blackbox Exporter,
Gatus) complement this module for reachability checks; this module
verifies end-to-end delivery and filing through the `CANARY_*` contract.

### `nixmail.clients`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixmail.clients.tools` | list of one of `s-nail`, `imapsync` | `[ ]` | Client tools selected for this host. |
| `nixmail.clients.archPackages` | list of strings | computed | Official-repository pacman names. |
| `nixmail.clients.aurPackages` | list of strings | computed | AUR names; empty with the current catalogue. |
| `nixmail.clients.nixosPackages` | list of strings | computed | nixpkgs attribute names for the selected tools. |
| `nixmail.clients.unavailableOnNixos` | list of strings | computed | Selected tools that nixpkgs does not package. |

## Usage

Add the flake as an input and import the modules you need. The module output
names are quoted where they contain a hyphen.

```nix
{
  inputs.nixmail.url = "git+https://example.org/nixmail.git";

  outputs = { self, nixpkgs, nixmail, ... }: {
    nixosConfigurations.host-a = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        nixmail.nixosModules.stalwart
        nixmail.nixosModules.bulwark
        nixmail.nixosModules."outbound-bridge"
        nixmail.nixosModules."inbound-bridge"
        nixmail.nixosModules.clients
        ./configuration.nix
      ];
    };
  };
}
```

A minimal `configuration.nix` for the same host:

```nix
{ ... }:
{
  nixmail.stalwart = {
    enable = true;
    domains."example.org" = { };
    defaultDomain = "example.org";
    publicHostname = "mail.example.org";
    httpPublicUrl = "https://mail.example.org";

    ldap = {
      baseDn = "dc=example,dc=org";
      bindPasswordFile = "/run/secrets/ldap-bind";
    };
    recoveryAdmin.passwordFile = "/run/secrets/recovery-admin";

    # Non-local mail goes to the outbound bridge below.
    smarthost = {
      host = "192.0.2.10";
      port = 2525;
    };
  };

  nixmail.bulwark = {
    enable = true;
    jmapServerUrl = "https://mail.example.org";
    stateDir = "/var/lib/bulwark";
    environmentFile = "/run/secrets/bulwark-env";
  };

  nixmail.outboundBridge = {
    enable = true;
    bindHost = "192.0.2.10";
    keysEnvFile = "/run/secrets/relay-keys";
  };

  nixmail.inboundBridge = {
    enable = true;
    lmtpPort = 2424;            # matches nixmail.stalwart.listeners.lmtp
    secretFile = "/run/secrets/inbound-secret";
  };

  nixmail.clients.tools = [ "imapsync" ];
}
```

Public listeners, ACME, the queue monitor and the Bulwark OIDC surface are
off unless enabled explicitly. The offline web UI and spam-filter resources
default to build-time fetched assets; set their paths to `null` to fetch
them at runtime instead. See the option tables above.

## Integration with sibling repositories

Flake inputs other than nixpkgs:

| Input | Used for |
|---|---|
| `nixhost` (nixhost-corbet-ch) | `lib.probeFact` and `lib.collectProbes`, passed closed over to the Stalwart module so it can read `nixiam.posix.identities`/`.allGroups` defensively. |
| `cmlr` | The two bridge programs re-exported as packages and deployed by the bridge modules. |
| `cmlf`, `cmlk`, `cmlm` | Mail filter, keys and metrics tools, re-exported as packages. (`cmlp`, `cmlu`, `calp`, `cmlq` and `cmlw` are not inputs: their released files are named in `releases.nix`.) |
| `nixpkgs-stalwart-cli` | A separate nixpkgs revision used only for `packages.<system>.stalwart-cli`. |

The Stalwart module has no flake input on nixiam. It reads
`config.nixiam.posix.identities` and `config.nixiam.posix.allGroups` only if
a consumer's configuration composes them, and reports the composed-but-broken
case through `probeFact` warnings. The outbound bridge likewise has no flake
input on nixhost; `bindInterface` reads `config.nixhost.resources.net` only
when that option is set.

No sibling `nix*` repository lists this repository as a flake input. The
modules in this repository do not import each other and none requires
another to evaluate.

## Checks and tests

Each check is defined per system for `x86_64-linux` and `aarch64-linux`.

| Check | What it verifies |
|---|---|
| `checks.<system>.mail-plan-tools` | The derivation paths of `cmlp`, `cmlu`, `calp`, `cmlq` and `cmlw` (x86_64-linux only), `cmlf`, `cmlk`, `cmlm`, `outbound-bridge`, `inbound-bridge` and `stalwart-cli` evaluate. The paths are written to a text file with string context discarded, so nothing is built. |
| `checks.<system>.mail-images` | `lib.mailPlanImage` and `lib.mailBridgeImage` evaluate with their default names and with a custom `name`/`tag`; on `aarch64-linux` (where `cmlp`/`calp`/`cmlu`/`cmlq`/`cmlw` are not published yet) a stub tool and a reduced bridge tool list stand in. The four derivation paths are written with string context discarded, so no container tarball is built. |
| `checks.<system>.modules-evaluate` | All `nixosModules` entries plus `examples/host/configuration.nix` compose into one `lib.nixosSystem`; the top-level derivation path is written with string context discarded, so the system is evaluated but not built. This is what catches option collisions in the shared `nixmail.*` namespace. |
| `checks.<system>.bulwark-memory-cap` | Two configurations, one with `slice = "bulwark.slice"` and one with `slice = "bulwark"`, render the same slice: `MemoryMax=256M` on the slice unit, `Slice=bulwark.slice` on the container unit, and `--memory=256M` in the podman command. It also asserts that `256m`, `256MB`, `256MiB`, `0` and `0M` are rejected at evaluation, and that `256M`, `1G` and a plain byte count are accepted. |
| `checks.<system>.clients-catalogue` | Evaluating `modules/clients.nix` with no tools yields empty lists; selecting `s-nail` and `imapsync` yields the correct Arch, AUR and nixpkgs lists, and `s-nail` appears in `unavailableOnNixos`. |
| `checks.<system>.inbound-canary` | Disabled by default (no units); enabled with example.org values the rendered `mail-inbound-canary` service/timer carry the `CANARY_*` contract, `TimeoutStartSec=360` and `OnBootSec=10min`/`OnUnitActiveSec=3600s`, with `SOPS_AGE_KEY_FILE` only when `ageKeyFile` is set; `package = null`, `stateDir` outside `/var/lib/` and `pollSec > deadlineSec` are rejected at evaluation. |

Run the checks with `nix flake check` for the current system, or
`nix flake check --all-systems` for both. No check boots a service; there is
no `nixosTest` in this repository. The bridges' own unit tests are not part
of this flake — they live with the bridge programs in the `cmlr` repository.

CI uses the shared ccid runner: `.ci/ccid.toml` declares the `native`,
`eval`, `list` and `all-systems` check selections; `.ci/run-cached.sh` runs
the selected checks with result caching. The `verify` job runs `native` and
`list` on pushes and pull requests; the `heavy` job runs `all-systems` and is
manual-only.

## Roadmap

- Support for running Stalwart on an encrypted S3 store.

## License

MIT.
