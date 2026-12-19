# The released files of the mail tools: the version, and the SHA-256 of each file as the release's SHA256SUMS lists it (written as an SRI hash). `bin` is the
# static executable, `tools` the archive of the scripts that ship beside it (cmlq has the one executable only, its hash is a single string). A new release is a change of this file and nothing else; nothing here is compiled.
{
  cmlp = {
    version = "0.2.0";
    hash = {
      bin = "sha256-YdNnq+yyyEXQXwBC8cAAEKXSCe+YMcVqJ9lr4Z2oZyU=";
      tools = "sha256-mphA/6OUgKM0gwd+nSgRf/qvUQLQiJ4hszCW2yDk1lk=";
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
}
