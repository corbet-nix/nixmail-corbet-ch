# The released files of the mail tools: the version, and the SHA-256 of each file as the release's SHA256SUMS lists it (written as an SRI hash). `bin` is the
# static executable, `tools` the archive of the scripts that ship beside it (cmlq has the one executable only, its hash is a single string). A new release is a change of this file and nothing else; nothing here is compiled.
{
  cmlp = {
    version = "0.1.0";
    hash = {
      bin = "sha256-hil8qNoz3MhSiGlRZYfuwPKwyCekvT5StMFM0LI9uDc=";
      tools = "sha256-ufTuoXUF+ICw3tsFOCsQzRnAdJCfWeqMiCAG3sgJZYk=";
    };
  };
  cmlu = {
    version = "0.3.1";
    hash = {
      bin = "sha256-WhdMqz4Zb4+SFOxjqvHgFmBnIMC3octVrUVEhtuJBeo=";
      tools = "sha256-Dg9fvP/Lkf1OPj9ukZQpoe7H3slBHtCwiv1rK7QklkI=";
    };
  };
  # The spool watchdog (cmlq): TODO: the version and the hash of the release's SHA256SUMS line, as SRI, once the release v0.2.0 exists.
  cmlq = {
    version = "0.2.0";
    hash = "TODO";
  };
}
