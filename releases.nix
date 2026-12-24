# The released files of the mail tools: the version, and the SHA-256 of each file as the release's SHA256SUMS lists it (written as an SRI hash). `bin` is the
# static executable, `tools` the archive of the scripts that ship beside it (cmlq has the one executable only, its hash is a single string). A new release is a change of this file and nothing else; nothing here is compiled.
{
  # 0.3.0 leaves part of a map-valued property to another plan (omit_prefix, render -c): the calendar permissions of roles and the caldav/carddav/webdav
  # services go to calp.
  cmlp = {
    version = "0.3.0";
    hash = {
      bin = "sha256-eeik6nElqHTqJghGXMhU1NGm3kSHuLFFMlqqo7UplT4=";
      tools = "sha256-B+gkL6S2dk5vYpLw6DxegLaRVjowuNheEw0XrBxXKSY=";
    };
  };
  # The calendar plan tool (corbet-cal/calp), with the same two files as cmlp: the static executable and the archive of its job scripts (calp-drift, calp-apply).
  calp = {
    version = "0.2.0";
    hash = {
      bin = "sha256-aJUYj1pdPVfKbm0bxcCZmioNoBHYdTMVmRkFYJpaCFg=";
      tools = "sha256-nNG+3ZVCtR4wrJbDpa14/P5qmwuW0NWLYngcvIYjMAY=";
    };
  };
  cmlu = {
    version = "0.3.1";
    hash = {
      bin = "sha256-WhdMqz4Zb4+SFOxjqvHgFmBnIMC3octVrUVEhtuJBeo=";
      tools = "sha256-Dg9fvP/Lkf1OPj9ukZQpoe7H3slBHtCwiv1rK7QklkI=";
    };
  };
  # The spool watchdog (cmlq): the version and the hash of the release's SHA256SUMS line, as SRI.
  cmlq = {
    version = "0.2.0";
    hash = "sha256-dkuoCLmZ8nG49FD2+h2goORhsfs2BPdXSuOgnbyanVI=";
  };
  # The webmail settings sync (cmlw), the one static executable: version and hash of the release's SHA256SUMS line, as SRI.
  cmlw = {
    version = "0.2.0";
    hash = "sha256-/xNEt8sy8sLojHINXg435HPis8TCnAQlWkjKLgNlQYs=";
  };
}
