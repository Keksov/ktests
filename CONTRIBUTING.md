# Contributing to ktests

ktests is a submodule of [kbool](https://github.com/Keksov/kbool), and its
tests need the whole tree. The full guide — the one test command, what CI
checks, what the verdicts mean, the house rules — is
[kbool's CONTRIBUTING.md](https://github.com/Keksov/kbool/blob/main/CONTRIBUTING.md).

Work in the `ktests/` folder of a kbool checkout
(`git clone --recurse-submodules https://github.com/Keksov/kbool.git`) and send
the pull request here, against `main`.

* The suite is `tests/` — gate suite id `ktests`. Every suite runs on this
  framework, so a ktests change is checked with every suite: from the kbool
  root, `bash ktests/tools/gate.sh all`.
* The runner and the assertions: [docs/README.md](docs/README.md); the gate,
  `strays.sh` and the platform layer: [tools/README.md](tools/README.md).
* The gate's own tests (`tests/050_GateCli.sh` … `057_GateDeafStop.sh`) use the
  suites under `tests/gate_fixtures/` as data — those are not test files of this suite.
* `tests/058_Bash51Hazards.sh` checks the bash 5.1 floor over the non-test code.
* Reading text: in a UTF-8 locale (ktests always runs in C.UTF-8), bash 5.1
  and 5.2 read a lone UTF-8 lead byte (a Latin-1 `é`) and the delimiter
  after it as one character. The line then runs on into the next one, and a
  here-string's last field keeps its LF when IFS holds no LF. Read files and
  command output with `mapfile`. Split a captured string with word splitting
  on LF under `local -; set -f`, as the runner's scans do. Feed a here-string
  only with text below 16384 characters: one of 65,537 to 65,664 bytes hangs
  bash on Git-bash, MSYS2 and Cygwin. `tests/063_ReadLocaleLint.sh` flags
  every other `read`, and every here-string or printf-fed `read` whose IFS
  lacks an LF or whose rc is used, unless its function is on the test's
  ALLOW / EALLOW list with the reason. Only a read of a kernel `/proc` file
  (stat, ppid, uptime and the like, never user data such as cmdline or cwd)
  passes on its own; a timed nap needs an ALLOW entry too.
* CI: `.github/workflows/ci.yml` runs kbool's 13 rows with your PR in place of
  ktests; the checks are named `kbool / linux (debian 13)` and so on.
