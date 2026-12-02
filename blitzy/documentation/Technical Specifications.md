# Technical Specification

# 1. Introduction

## 1.1 Executive Summary

This repository is a single-purpose quality-assurance probe rather than an application. Its `readme.md` — five lines, 218 bytes — states the intent in one sentence ("QA test repo for AINF-3190 (git hooks leaking the job environment)"), follows it with the constraint "Do not use for anything else.", and closes with the activation instruction: "Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/." Nine tracked paths carry out that intent and nothing else: the seven fixture paths — `setup.sh`, which configures a set of committed Git hooks, and the five scripts in `.githooks/` (`fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction`), each recording the sorted names of the environment variables that Git hands to a hook process running inside the working copy — plus two Markdown documents under `blitzy/documentation/` (this specification and a project guide) that are prose records only and are read by no code. There is no application source, no build system, no package manifest, no test suite, no CI definition and no runtime service anywhere in the checkout.

**Core business problem.** When repository-controlled code runs as a Git hook, it inherits the environment of whichever agent invoked Git — an interactive shell, a build runner, or a hosted job. Ticket AINF-3190 asserts that in the hosted job that inherited environment exposes the job's own variable surface, so a repository capable of committing a hook gains a readable view of it. Turning that assertion into verifiable fact requires a probe that is reproducible from a clean clone, attributable per hook entry point, non-blocking for normal Git work, and safe to re-run without publishing credentials. This repository is that probe:

- **Reproducible** — `setup.sh` performs the whole activation with three dependency-free shell commands (`chmod +x .githooks/*`, `git config core.hooksPath .githooks`, `git config core.fsmonitor "$(pwd)/.githooks/fsmon"`). The five hooks are committed with index mode 100755, so the `chmod` is idempotent and the run's only lasting effect is the two configuration keys.
- **Attributable** — each hook writes `AINF3190-<hook name>.txt` at the repository top level, the name derived at run time from `basename "$0"`.
- **Bounded** — the capture pipeline cuts every `env` line at its first `=` and keeps only the leading field, so variable *names* are recorded and values never reach disk.
- **Non-intrusive** — no hook script can abort a Git operation: all five bodies end in a redirection and exit 0, and every Git command exercised during verification returned success even when a hook itself reported failure.

**Key stakeholders and users.**

| Stakeholder | What they need from the fixture | Primary interaction |
|---|---|---|
| QA engineers owning ticket AINF-3190 | A deterministic reproduction of the reported hook-environment exposure | Clone, run `sh setup.sh`, execute Git operations, collect the artefacts |
| Git and developer-platform engineers | Proof of which hook entry points a job's Git operations actually invoke | Read the set of `AINF3190-*.txt` files produced by one checkout/commit/merge cycle |
| Security reviewers | A bound on what a committed hook can read from a job environment | Inspect the five hook bodies and the name-only capture filter |
| CI and release engineers | An activation step that is safe to run in every fresh clone | Invoke `setup.sh` during provisioning; expect one config entry per key while the hooks keep the mode 0755 they carry in the index |

**Expected business impact and value proposition.** The fixture converts an unverifiable claim into a small, inspectable set of plain-text artefacts, and it does so without dependencies, network access or privileges. Its impact is deliberately bounded: it ships no production behaviour, and the repository's own documentation forbids any other use. Within that bound, the value is concentrated in four properties.

| Property | Mechanism in the repository | Observed behaviour |
|---|---|---|
| Reproducible provisioning | `setup.sh` sets both Git configuration keys; the hooks already carry mode 0755 from the index, so the preceding `chmod` only restores a bit that was lost, and the run's sole effect is the two keys | Three consecutive runs left exactly one `hooksPath` and one `fsmonitor` entry in `.git/config`, each exiting 0, with the hooks at 0755 and `git status --porcelain` reporting no change to the tracked tree |
| Hook-entry-point coverage | Five committed hook names cover the state-changing operations jobs perform | A branch switch, a commit and a merge dispatched `fsmon`, `reference-transaction` twice, and the corresponding `post-*` hook, each writing its own artefact |
| Low-risk evidence | Only variable names are persisted; identifiers are never written | Artefact content derives from `env` output cut at the first `=`; no value field is retained |
| Temporally accurate evidence | Artefacts are rewritten in place on every dispatch | The file for a hook always reflects the most recent invocation, not an append-only log |

The one structural cost is that the fixture is a manual, per-clone instrument: the readme documents the one-time `sh setup.sh` run, but nothing in the repository invokes it automatically, nothing cleans the artefacts it produces, and nothing asserts on them afterwards. Comparison of the produced files is the work of an out-of-repository QA process, which is consistent with the readme's scoping of the repository as a test fixture for a single ticket.

## 1.2 System Overview

### 1.2.1 Project Context

**Business context and market positioning.** The repository is an internal QA asset attached to a single defect ticket, not a product, library or service. It holds no distribution surface: there is no manifest, no version file and no tags, and `git describe --tags` reports no names. The references have diverged: `0112_01`, `origin/0112_01` and the checked-out `HEAD` resolve to `e77350b`, which is therefore the version of record, while `main`, `origin/main` and `origin/HEAD` remain at `8bb92c7`, and `origin/blitzy-97c86802-3ae2-4d42-a366-1ff4e0230a87` sits at `e6d16a0`. Their trees differ accordingly — `ad45b07e` at `HEAD`, `0112_01` and `origin/0112_01`, versus `4689983a` on `main` and `origin/main`. Its documentation is the five-line `readme.md`, which names the ticket and the subject ("git hooks leaking the job environment"), forbids any other use, and closes with the one-time activation command, plus two tracked Markdown documents under `blitzy/documentation/` — this specification and a project guide — that no code reads.

The system occupies two roles at once, and both explain its design. As an **instrument**, it activates and exposes Git's hook dispatch so that each entry point Git invokes leaves evidence. As a **subject**, the working copy is itself the thing whose hooks run inside the surrounding job environment; the repository therefore has to look and behave like an ordinary repository (working tree, branches, commits, merges) while carrying its probe code inside the tracked tree rather than in the untracked `.git/hooks` directory.

**Current system limitations.** The fixture exists because the obvious alternative — hand-copying probe scripts into `.git/hooks` in each clone — is not reproducible, is invisible in review, and leaves no record of which hook fired. Replacing that practice removes the manual step, but the fixture carries limitations of its own, all of them observable in the checkout.

| Limitation | Evidence in the repository | Effect |
|---|---|---|
| The committed execute bit can be lost in transit | All five `.githooks` files are index and work-tree mode 100755, so a normal clone carries the bit; a transport that discards it — archive extraction, a Windows checkout, or `core.fileMode = false` — delivers non-executable files | Git then skips the hooks with `hint: ... ignored because it's not set as executable` until `setup.sh` line 2 restores the bit; the first committed `setup.sh` (`5f71619`) lacked that line and gained it only in `a9012e1` |
| Activation is manual and per clone | `readme.md` line 5 documents the step ("Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/"), but no CI definition and no hook executes it | A clone that was never provisioned produces no evidence at all; the instruction is documentation, not automation |
| Activation depends on the caller's working directory | The `chmod` glob `.githooks/*` and the `$(pwd)`-derived fsmonitor path are relative to the invocation directory | Run from a sub-directory, the script exits 0 while `chmod` reports `cannot access '.githooks/*'`, the hooks keep their committed 0755 mode, and `core.fsmonitor` points at a non-existent `<subdir>/.githooks/fsmon` |
| The fsmonitor wiring is bound to one filesystem location | `core.fsmonitor` stores an absolute path captured at setup time | After the clone is moved, Git reports `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` and no `fsmon` evidence is produced |
| `fsmon` does not implement Git's fsmonitor protocol | The script writes no version token to standard output and ignores its input | Git warns `Empty last update token.` on every command; the script functions as an invocation detector, not a filesystem monitor |
| Evidence is untracked and never cleaned | No `.gitignore` anywhere in the checkout and no cleanup logic in any hook | Each clone accumulates up to five `AINF3190-*.txt` files that `git status` reports as untracked |
| Only five hook entry points are probed | `.githooks` contains `fsmon`, `post-checkout`, `post-commit`, `post-merge` and `reference-transaction` | Client-side `pre-commit`, `pre-push`, `commit-msg`, `pre-rebase` and every receive-side hook are unobserved |
| No automated assertion | No tests, no expected-output fixtures, no comparison script | Judging the artefacts is a manual or out-of-repository activity |

**Integration with the existing enterprise landscape.** The fixture touches the surrounding toolchain at exactly four points, all of them Git-native and all of them read-only with respect to anything outside the working copy.

| Integration surface | Direction | Contract observed |
|---|---|---|
| Repository-local Git configuration (`core.hooksPath`, `core.fsmonitor`) | Outbound — the fixture configures Git | `.githooks` stored as a relative path; the fsmonitor path stored absolute under `$(pwd)` |
| Git hook dispatch (`post-checkout`, `post-commit`, `post-merge`, `reference-transaction`, fsmonitor) | Inbound — Git invokes the fixture | Each hook receives its own arguments (such as the reference-transaction phase) and standard input; the scripts ignore both and depend only on `$0` and the repository location |
| Process environment of the invoking agent | Inbound — read-only | `env` is read once per dispatch and reduced to sorted variable names |
| `AINF3190-*.txt` artefacts in the working copy's top level | Outbound — consumed downstream | Plain text, one sorted variable name per line, rewritten on each dispatch; the consumer lives outside this repository |

No file among the seven fixture paths performs a network request, references a credential, contacts a service or writes outside the repository top level. The only executables the system depends on are `/bin/sh`, `chmod`, `pwd`, `git`, `basename`, `env`, `cut` and `sort`.

### 1.2.2 High-Level Description

**Primary system capabilities.**

| Capability | Implementation | Behaviour |
|---|---|---|
| One-step activation of a tracked hook directory | `setup.sh` lines 2–4 | Restores the committed 0755 mode if the transport dropped it, points `core.hooksPath` at `.githooks`, registers `fsmon` as the fsmonitor program |
| Coverage of the hook entry points jobs exercise | The five committed hook names | A branch switch, a commit and a merge dispatch `fsmon`, `reference-transaction`, and the matching `post-*` hook |
| Environment-surface capture | The shared hook body | Reads `env` once, keeps the field before the first `=`, sorts, and writes the result |
| Human-readable dispatch trace | First line of every hook body | Emits `AINF3190 HOOK <name> ran` on standard error, visible in the terminal that ran the Git command |
| Persistent, hook-attributable evidence | Artefact path built from `git rev-parse --show-toplevel` and `basename "$0"` | One `AINF3190-<name>.txt` file at the repository top level per hook that has fired |
| Non-blocking operation | Absence of any non-zero exit path | Hooks never reject, amend or abort a Git operation |

**Major system components.**

| Component | Path | Responsibility |
|---|---|---|
| Activation bootstrap | `setup.sh` | Confirms the committed hook modes, restoring them only if they were lost, and writes the two repository-local configuration keys; the only entry point a user invokes |
| Probe hooks (five, byte-identical) | `.githooks/fsmon`, `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge`, `.githooks/reference-transaction` | Emit the dispatch marker and write the environment-name artefact named after themselves |
| Repository-local configuration | `.git/config` keys `core.hooksPath` and `core.fsmonitor` | Route Git's hook and fsmonitor lookups into the tracked directory |
| Evidence artefacts | `AINF3190-<hook name>.txt` at the working-copy top level | Hold the most recent sorted list of environment variable names for that hook |
| Intent documentation | `readme.md` | States the ticket, the subject under test, the prohibition on other use, and the one-time activation command |

**Core technical approach.** Five design decisions define how the system works.

- **Configuration over copying.** Git is redirected at the tracked directory through `core.hooksPath` instead of hooks being copied into `.git/hooks`, so the probe code is version-controlled, reviewable and identical across clones; `sh setup.sh` is the only per-clone step.
- **One body, many names.** All five hooks share a single Git blob (`acac0be9be8551cc7e27f1eb58a83d990ec57a5f`), so behaviour cannot drift between entry points. Identity comes exclusively from `basename "$0"`, which means a copy of a probe saved under a new name automatically produces a new artefact name.
- **Names, not values.** The capture pipeline takes `env`, cuts each line at the first `=` and keeps the leading field, then sorts. The evidence proves which identifiers the hook environment exposes without persisting any value.
- **Location resolution at run time.** The artefact directory is asked of Git (`git rev-parse --show-toplevel`) rather than hard-coded, so the file lands at the top level of whichever work tree runs the hook, regardless of the directory the Git command was issued from.
- **Failure tolerance.** Every body writes its diagnostic marker first and redirects the capture last; the scripts contain no conditionals, no `set -e` and no `exit` statements, so a hook can neither fail Git nor be silenced by an earlier error.

```sh
echo "AINF3190 HOOK $(basename "$0") ran" >&2
env | cut -d= -f1 | sort > "$(git rev-parse --show-toplevel)/AINF3190-$(basename "$0").txt"
```

**Component and data flow.**

```mermaid
flowchart TD
    Setup["setup.sh (run once per clone)"]
    Perms["chmod +x .githooks/* (no-op when the committed 0755 is intact)"]
    CfgHooks["git config core.hooksPath = .githooks"]
    CfgFsmon["git config core.fsmonitor = absolute path to fsmon"]
    GitOp["Git operation in the working copy"]
    Dispatch["Git hook dispatch"]
    Probe["Probe script for the invoked hook"]
    Marker["stderr marker: AINF3190 HOOK name ran"]
    Artefact["AINF3190-name.txt at repository top level"]
    Setup --> Perms
    Setup --> CfgHooks
    Setup --> CfgFsmon
    Perms -->|"restores the execute bit if lost"| Probe
    CfgHooks -->|"activates .githooks"| Dispatch
    CfgFsmon -->|"registers fsmonitor"| Dispatch
    GitOp --> Dispatch
    Dispatch --> Probe
    Probe --> Marker
    Probe --> Artefact
```

**Runtime sequence.** Provisioning happens once per clone: `sh setup.sh` runs from the repository top level, leaves the five hook files at the 0755 mode they already carry in the index (line 2's `chmod` has no effect unless the bit was lost), and writes `core.hooksPath = .githooks` plus `core.fsmonitor = <clone path>/.githooks/fsmon` into `.git/config`. Because the execute bit is committed rather than granted at provisioning time, the run leaves the tracked tree clean: `git status --porcelain` reports no hook as modified. From then on every Git command consults the fsmonitor program first, and each state-changing command dispatches the hooks whose names match it. In verification, a branch switch produced `fsmon`, two `reference-transaction` invocations and `post-checkout`; a commit produced `fsmon`, two `reference-transaction` invocations and `post-commit`; a merge produced `fsmon`, two `reference-transaction` invocations and `post-merge`. Each invocation emits its marker on standard error and overwrites its own artefact, so the five files present at any moment reflect the most recent dispatch of each hook.

### 1.2.3 Success Criteria

**Measurable objectives.** Each objective is stated as an observable condition that a provisioned clone either satisfies or does not.

| Objective | Observable signal | Pass condition |
|---|---|---|
| Activate the tracked hooks with one command | `.git/config` contents and hook modes after `sh setup.sh` | `core.hooksPath = .githooks`, `core.fsmonitor` an absolute path to `fsmon`, all five hook files mode 0755, exit status 0 |
| Prove dispatch through every probed entry point | Set of `AINF3190-*.txt` files after a checkout, commit and merge | One file per hook name: `fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction` |
| Capture the environment surface without values | Content shape of each artefact | Every line is an identifier with no `=` and no value text; lines are sorted |
| Leave Git work unimpeded | Exit status of every Git command issued while hooks are active | 0 for checkout, commit and merge, including when a hook's own execution fails |
| Keep provisioning idempotent | `.git/config` and `git status --porcelain` after repeated `sh setup.sh` runs | Exactly one `hooksPath` entry and one `fsmonitor` entry, the tracked tree unmodified, exit status 0 each run |
| Attribute every artefact to its source hook | Artefact file names | Name matches `AINF3190-<basename of the hook that fired>.txt` |

**Critical success factors.**

- **Correct working directory.** `setup.sh` must run from the repository top level; from a sub-directory it reports a `chmod` failure and records a useless fsmonitor path, yet still exits 0 — so a passing exit status alone does not prove provisioning succeeded.
- **A work tree for path resolution.** The artefact path comes from `git rev-parse --show-toplevel`, so hooks must run inside a working copy; a bare repository has no top level to write to.
- **An environment worth reading.** The probe reports identifiers, so its usefulness depends on the invoking agent exporting a meaningful set; an empty environment yields an empty or near-empty artefact, which is a valid but uninformative result.
- **A stable clone location between provisioning and use.** Moving the clone after `setup.sh` invalidates the absolute fsmonitor path even though the remaining hooks keep working through the relative `hooksPath`.

**Key performance indicators.** These are the quantities a reviewer reads off a provisioned clone; none of them is a service-level commitment, because the repository defines no timing, throughput or availability target.

| Indicator | Measurement | Expected value in a correctly provisioned clone |
|---|---|---|
| Hook coverage | Distinct artefact files produced by one checkout/commit/merge cycle | 5 of 5 |
| Dispatch multiplicity for reference updates | Marker lines on standard error per ref update | 2 (one per reference-transaction phase), collapsed into 1 artefact by in-place overwrite |
| Provisioning idempotency | Config entries per key after N runs of `setup.sh` | 1 per key, for any N |
| Blocking incidents | Git operations aborted by a hook | 0 |
| Value exposure | Artefact lines containing `=` | 0 |
| Evidence presence | Byte size of each artefact after its hook fires | Non-zero, growing with the number of identifiers exported by the invoking agent |

## 1.3 Scope

### 1.3.1 In-Scope

**Core features and functionalities.** The must-have set is small enough to enumerate completely: every capability below is present in the checkout and would break the fixture's purpose if removed.

| Must-have capability | Where it lives | Why it is essential |
|---|---|---|
| Tracked hook activation | `setup.sh`, lines 2–4 | Git looks in `.git/hooks` by default, so only `core.hooksPath` plus `core.fsmonitor` make the tracked probes dispatch; the hooks already carry mode 100755 in the index, so line 2's `chmod` contributes nothing unless the bit was lost in transit |
| Dispatch diagnostics | First line of every hook body | Establishes which entry point Git actually invoked, independently of the captured data |
| Environment-name capture | Second line of every hook body | The measurement the ticket depends on: the identifier set visible to a hook process |
| Deterministic ordering | `sort` in the capture pipeline | Makes artefacts comparable between runs and between environments |
| Hook attribution and overwrite | Artefact name from `basename "$0"`, single redirection target | One file per hook, always reflecting that hook's most recent dispatch |
| Idempotent provisioning | `setup.sh` as a whole | The same command must be safe in every clone, every time, without accumulating configuration and without dirtying the tracked tree |
| Declared intent and use restriction | `readme.md`, lines 1–5 | Bounds the fixture to ticket AINF-3190, prevents reuse as an application, and states the one-time activation command |

**Primary user workflows.**

1. **Provision a clone.** Clone the repository, change to the repository root, run `sh setup.sh`, then confirm `core.hooksPath = .githooks` and an absolute `core.fsmonitor` exist and that the five hook files are mode 0755. Running the script from the top level is a precondition; the exit status alone does not prove success.
2. **Collect evidence.** Perform the Git operation under investigation — a branch switch, a commit, a merge, or any command that updates a reference — and read the resulting set of `AINF3190-*.txt` files at the repository top level. Files present identify which hooks fired; their contents list the identifiers that hook inherited.
3. **Repeat or compare.** Re-run a Git operation to refresh the artefacts, or run the same sequence in a second environment and compare the sorted name lists. Because each dispatch overwrites its file, a comparison is always between last-known states rather than accumulated history.
4. **Re-provision.** Re-run `sh setup.sh` whenever a clone is reused or relocated; it rewrites the same two configuration values, leaves the committed 0755 file modes untouched, and exits 0.

**Essential integrations.** These are the only external contracts the fixture relies on; each is supplied by Git or by the POSIX shell rather than by any application code.

| Integration | Essential because | Consequence if absent |
|---|---|---|
| `core.hooksPath` support in Git | Redirects hook lookup into the tracked `.githooks` directory | Git would ignore the tracked hooks entirely and the fixture would produce no evidence |
| `core.fsmonitor` support in Git | Makes Git invoke `fsmon` on every command, not only state-changing ones | The fsmonitor entry point would never fire and no `AINF3190-fsmon.txt` would appear |
| `post-checkout`, `post-commit`, `post-merge`, `reference-transaction` dispatch | Cover the operations a job performs on a working copy | Those hook names would be inert and their artefacts absent |
| POSIX shell with `chmod`, `env`, `cut`, `sort`, `basename`, `git` | The entire implementation and activation | `setup.sh` or the hooks would fail outright; no fallback path exists |

**Key technical requirements.** Each requirement is observable in the four lines of `setup.sh` and the two lines shared by the hooks.

| Requirement | How the repository satisfies it | Constraint it imposes |
|---|---|---|
| Portable shell only | `#!/bin/sh` shebang; command substitution, no arrays, no conditionals | No Bash-specific syntax can ever be introduced into the hooks |
| No external dependencies | Only Git and POSIX utilities are invoked | Nothing may be installed or downloaded at run time |
| Invocation from the repository root | Relative `chmod` glob and `$(pwd)`-derived fsmonitor path | A sub-directory invocation exits 0 while `chmod` reports `cannot access '.githooks/*'` and `core.fsmonitor` records a broken absolute path; the hooks keep the committed 0755 mode, so the diagnostic is the only signal of the mistake |
| A work tree to resolve the artefact location | `git rev-parse --show-toplevel` at capture time | Hooks cannot write evidence from a bare repository |
| Writable top level and `.git/config` | Both are the only write targets | A read-only checkout or locked configuration defeats provisioning |
| Modern Git with the reference-transaction hook | The fixture depends on `core.fsmonitor` and `reference-transaction` existing | Older Git builds would dispatch a subset of the five probes |

**Implementation boundaries.**

| Boundary | Included | Excluded |
|---|---|---|
| System boundary | The nine tracked paths (the seven fixture paths plus the two `blitzy/documentation/` Markdown records), the two repository-local configuration keys `setup.sh` sets, and the artefacts written at the working-copy top level | Any daemon, service, wrapper, scheduler or agent; nothing runs except when a user or Git invokes it |
| User groups covered | QA engineers, Git and developer-platform engineers, security reviewers and CI engineers working with shell access to a clone | Non-technical stakeholders, dashboards, and any consumer without a clone |
| Geographic and market coverage | Any location that provides a POSIX shell and Git; the system transmits nothing and holds no localisation surface | Native Windows shells (`cmd`, PowerShell) and any assumption of a hosted or regional service |
| Data domains included | Names of environment variables visible to a hook process; hook identity via the script name; artefact modification time | Variable values, file and object contents, reference names, hook arguments and hook standard input — every one of these is discarded or ignored |

### 1.3.2 Out-of-Scope

**Explicitly excluded features.** The exclusions are as deliberate as the inclusions; each is evidenced by the absence of the corresponding code.

| Excluded capability | Evidence | Consequence |
|---|---|---|
| Capturing environment values or secrets | The capture pipeline keeps only the field before the first `=` | The artefact proves exposure of identifiers, never of values |
| Enforcing policy or blocking Git operations | No hook contains a conditional or a non-zero exit | Hooks are observational only; they cannot reject a commit or push |
| A protocol-correct filesystem monitor | `fsmon` writes nothing to standard output and ignores standard input | Git warns `Empty last update token.` on every command; the script detects invocation rather than accelerating index refreshes |
| Artefact cleanup, rotation or exclusion | No `.gitignore` anywhere and no deletion logic in any hook | The files persist as untracked noise in every provisioned clone |
| Aggregation or reporting across environments | Each clone writes only to its own top level, with no identifiers beyond the hook name | Comparison is an out-of-repository activity |
| Automated verification | No tests, expected-output fixtures or comparison script; there is no testable application code | Pass or fail is a human judgement made by reading the artefacts |
| Provisioning automation | No CI definition and no hook invokes `setup.sh`; only `readme.md` line 5 records the step | Every clone must be provisioned by hand, following that instruction from the repository root |
| Coverage of Git's other hook entry points | Only five names exist in `.githooks` | `pre-commit`, `pre-push`, `commit-msg`, `pre-rebase` and all receive-side hooks are unobserved |
| Cross-platform launchers | A POSIX shell shebang and a `chmod`-based activation step | No Windows-native path exists |
| Configurable behaviour | No variables, arguments or flags in `setup.sh` or the hooks | Capture cannot be narrowed, sampled or filtered without editing the tracked scripts |

**Future phase considerations.** None of the following is implemented; each follows from a limitation recorded in 1.2.1 and would extend the fixture rather than change its purpose.

| Candidate extension | Motivation | Prerequisite |
|---|---|---|
| Single shared probe body plus per-name wrappers | The five hooks are already byte-identical and must be edited five times today | A design that preserves per-name attribution through `basename "$0"` or symlinks |
| Cleanup and ignore rules for artefacts | Provisioned clones accumulate up to five untracked files | Either hook-side removal after consumption or a `.gitignore` entry |
| Protocol-aware `fsmon` | The current script triggers a Git warning on every command | Implementing Git's fsmonitor handshake on standard output |
| Additional hook names | `pre-commit`, `pre-push`, `commit-msg` and receive-side hooks are unobserved today | Nothing beyond committing further scripts, subject to the same body |
| Relocation-safe provisioning | `core.fsmonitor` stores an absolute path and survives a move only as a broken reference | A relative path strategy or re-running `setup.sh` after relocation |
| Automated comparison of artefacts | Judging evidence is manual today | A verifier that consumes the `AINF3190-*.txt` files; it would live outside this repository per the readme's restriction |
| Provisioning inside job definitions | Nothing invokes `setup.sh` automatically, though the readme documents the step | A consumer-side job configuration, which is outside this repository |

**Integration points not covered.**

| Integration point | Status | Note |
|---|---|---|
| Job or pipeline definitions that would run `setup.sh` | Not covered | The repository contains no pipeline configuration of any kind |
| Server-side and receive-side hook execution | Not covered | Only client-side hooks are committed; nothing observes what the hosting side runs |
| Version-control systems other than Git | Not covered | Configuration keys, hook names and path resolution are all Git-specific |
| Fleet-wide aggregation across many repositories | Not covered | The probe is scoped to one working copy per clone |
| Logging, metrics or telemetry pipelines | Not covered | The only outputs are standard-error markers and local files |
| Secret managers or credential stores | Not covered, by design | Nothing is read except `env`, and only identifier fields are retained |

**Unsupported use cases.**

| Use case | Why it is unsupported |
|---|---|
| Hosting or serving application functionality | `readme.md` states the repository is a QA test repo for AINF-3190, directs that it not be used for anything else, and documents only the hook-activation step; there is no application code, build or entry point |
| Auditing or extracting secret values | Values are cut away before the artefact is written, so the evidence cannot be inverted into credentials |
| Measuring hook latency or throughput | No timestamps are recorded, files are overwritten per dispatch, and no timing instrumentation exists |
| Gating merges or enforcing security policy | Hooks never return non-zero, so they cannot prevent any Git operation |
| Modifying or sanitising the hook environment | The scripts only read `env`; nothing is exported, unset or rewritten |
| Monitoring a bare repository or a directory that is not a work tree | The artefact path requires `git rev-parse --show-toplevel`, which has no value outside a working copy |
| Running on native Windows shells or restricted environments without `chmod` semantics | Activation depends on POSIX file modes and a `/bin/sh` shebang |

## 1.4 References

- `readme.md` — the fixture's intent record (5 lines, 218 bytes); establishes the ticket AINF-3190 subject ("git hooks leaking the job environment"), the restriction "Do not use for anything else", and the one-time activation instruction "Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/", which bounds this entire section.
- `setup.sh` — the single activation entry point (4 lines, 118 bytes); establishes the `chmod +x .githooks/*` step, `core.hooksPath = .githooks`, the absolute `$(pwd)`-derived `core.fsmonitor` value, the absence of error handling, and the dependency on the caller's working directory.
- `.githooks/` — the tracked hook directory activated by `core.hooksPath`; contains exactly the five probe scripts stated in this section and no other hook, each committed with index mode 100755.
- `.githooks/fsmon` — establishes the fsmonitor probe and the warning it produces in Git because the script implements no protocol handshake.
- `.githooks/post-checkout` — establishes the probe dispatched on branch switches and checkouts.
- `.githooks/post-commit` — establishes the probe dispatched after each commit.
- `.githooks/post-merge` — establishes the probe dispatched after merges.
- `.githooks/reference-transaction` — establishes the probe dispatched on every reference update, including its double invocation per update.
- `.git/config` — repository-local configuration written by `setup.sh`; establishes the two keys (`hooksPath`, `fsmonitor`), their values, and the idempotency of repeated provisioning.
- Git history of the checkout (`e77350b`, `e6d16a0`, `4eff8f5`, `4ce5183`, `41e6537`, `8bb92c7`, `5f71619`, `a9012e1`, `b0f509d`) — establishes that `chmod` was added only in the second `setup.sh` revision, that a duplicated block was later removed, that the readme gained its activation line in `41e6537`, that the five hook modes moved from 100644 to 100755 in `4ce5183`, and that no tags exist. The refs have diverged: `HEAD`, `0112_01` and `origin/0112_01` are `e77350b`, `main`, `origin/main` and `origin/HEAD` are `8bb92c7`, and `origin/blitzy-97c86802-3ae2-4d42-a366-1ff4e0230a87` is `e6d16a0`.
- No external web sources were consulted; every statement in this section derives from the nine tracked paths and the repository's own Git metadata.

# 2. Product Requirements

## 2.1 Feature Catalog Overview

The repository declares no product surface of its own: `readme.md` confines it to a QA fixture for ticket AINF-3190 ("git hooks leaking the job environment"), forbids any other use, and closes with the one-time activation command. The requirements below therefore describe the behaviours that the seven fixture paths — among the nine tracked paths — must exhibit to serve that ticket, not the behaviours of an application. Six features cover the entire implementation surface.

Three features (`F-001`–`F-003`) are the mechanism the ticket depends on: without any one of them the fixture produces no evidence. Two features (`F-004`, `F-005`) are the properties that make the produced evidence usable — correctly attributed, always current, and never an obstacle to the Git operation under test. One feature (`F-006`) is the governance statement that bounds interpretation and reuse.

Every feature is catalogued as `Completed`. Each is implemented by lines present in the checkout at commit `e77350b`, and each was exercised in a provisioned clone while this section was written. No feature is recorded as `Proposed`, `Approved` or `In Development`, because the checkout holds no stub, no partial branch and no unimplemented path — `setup.sh` and all five hook bodies contain no conditional statement of any kind.

### 2.1.1 Identifier, Priority and Status Conventions

**Identifiers.** Features use the form `F-<nnn>` (`F-001`–`F-006`); their requirements use `F-<nnn>-RQ-<yyy>`, numbered from `001` within each feature. These documentation identifiers are distinct from the identifiers the system itself emits — the artefact file name `AINF3190-<hook name>.txt` and the diagnostic `AINF3190 HOOK <hook name> ran`, whose `AINF3190-` prefix is the ticket number already hard-coded in every hook script.

**Status.** The vocabulary admitted by this section is `Proposed`, `Approved`, `In Development`, `Completed`. Only `Completed` is applicable to this repository, as described above. A requirement that later turns out to be unimplemented or contradicted by the code would move its feature back to `In Development` rather than silently inherit the current value.

**Feature priority.** Priority measures the effect of removing the feature from a provisioned clone.

| Priority | Meaning in this fixture | Features |
|---|---|---|
| Critical | The fixture produces no evidence at all; the ticket cannot be demonstrated | `F-001`, `F-002`, `F-003` |
| High | Evidence is produced but becomes misattributed, stale or obstructive to the Git operation under test | `F-004`, `F-005` |
| Medium | Evidence is unaffected; only its interpretation and permissible use are bounded | `F-006` |
| Low | Not assigned — no catalogued feature is optional | — |

**Requirement priority (MoSCoW) and complexity.** Each requirement carries one MoSCoW value and one complexity value, shown together in the last column of its requirement table as `<priority> · <complexity>`.

| Value | Criterion applied | | Value | Criterion applied |
|---|---|---|---|---|
| Must-Have | A tracked line implements it, and without that line the feature fails its acceptance criteria | | Low | One shell command or one literal Git configuration write; no branching, no run-time resolution |
| Should-Have | Implemented, and its loss degrades evidence quality or diagnosability without preventing capture | | Medium | Behaviour depends on dispatch timing, dispatch multiplicity or run-time path resolution |
| Could-Have | Implemented as a by-product of the chosen design; stated as a requirement only to make it testable | | High | Would require cooperating components or services; none exists in this repository, so no requirement is rated High |

### 2.1.2 Feature Summary Matrix

| ID | Feature | Category | Priority · Status |
|---|---|---|---|
| `F-001` | Tracked Hook Activation and Provisioning | Provisioning and configuration | Critical · Completed |
| `F-002` | Hook Dispatch Diagnostics | Observability | Critical · Completed |
| `F-003` | Environment Identifier Capture | Evidence capture | Critical · Completed |
| `F-004` | Hook-Attributed Evidence Placement | Evidence management | High · Completed |
| `F-005` | Non-Intrusive Git Operation | Reliability and safety | High · Completed |
| `F-006` | Fixture Intent and Use Restriction | Governance and documentation | Medium · Completed |

### 2.1.3 Catalog-to-Source Traceability

Every feature maps to a small, fixed set of lines. The five hook files are byte-identical — all share blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f` — so a line reference to one hook applies to all five.

| Feature | Implementation | Lines | Verified effect in a provisioned clone |
|---|---|---|---|
| `F-001` | `setup.sh` | 2–4 | Hook modes are 0755 at clone time and stay 0755; `core.hooksPath = .githooks`; `core.fsmonitor = <clone>/.githooks/fsmon`; three consecutive runs leave one entry per key and a clean tracked tree |
| `F-002` | `.githooks/*` (five files) | 2 | `AINF3190 HOOK <name> ran` on standard error for each dispatch; a checkout/commit/merge cycle exercises all five entry points |
| `F-003` | `.githooks/*` | 3 | Artefacts contain one variable name per line, zero `=` characters, in `sort` order |
| `F-004` | `.githooks/*` | 3 | Artefact named `AINF3190-<hook>.txt` appears at the work-tree top level, overwritten on each dispatch |
| `F-005` | `.githooks/*` lines 1–3; `setup.sh` lines 1–4 | — | No conditional, `exit` or `set -e` anywhere; every Git command exercised exited 0, including when the capture failed |
| `F-006` | `readme.md` | 1–5 | Heading, one three-sentence paragraph naming ticket AINF-3190, its subject and the single-purpose restriction, and a closing line giving the one-time activation command, its repository-root working directory and its `.githooks` target |

## 2.2 F-001 Tracked Hook Activation and Provisioning

### 2.2.1 Feature Metadata

| Attribute | Value |
|---|---|
| Feature ID | `F-001` |
| Feature name | Tracked Hook Activation and Provisioning |
| Feature category | Provisioning and configuration |
| Priority | Critical |
| Status | Completed |
| Implementation | `setup.sh`, lines 2–4 (three commands under a `#!/bin/sh` shebang) |
| Stored mode | `setup.sh` itself is 100644 in the index, so it is invoked as `sh setup.sh`; the five hook files it targets are 100755 in the index |

### 2.2.2 Description

**Overview.** `setup.sh` is the single entry point a user invokes. Line 2 (`chmod +x .githooks/*`) confirms the executable bit on the five committed hook scripts, which already carry mode 100755 in the index, so the line changes nothing in a normal clone and only repairs a bit lost in transit; line 3 (`git config core.hooksPath .githooks`) redirects Git's hook lookup from `.git/hooks` to the tracked directory; line 4 (`git config core.fsmonitor "$(pwd)/.githooks/fsmon"`) registers `fsmon` as the repository's fsmonitor program. Both configuration writes land in the repository-local `.git/config`, so the effect is confined to the clone in which the script runs.

**Business value.** The fixture exists to replace the alternative practice of hand-copying probe scripts into every clone's `.git/hooks` directory. That practice is unreproducible, invisible in review and leaves no record of which hook fired. One idempotent mode confirmation plus two configuration writes turn activation into a reviewable, repeatable step whose entire behaviour is visible in four tracked lines.

**User benefits.** A QA engineer provisions a clone with one command. A CI or release engineer can re-run the same command in a reused or freshly provisioned clone without accumulating configuration — three consecutive runs of `sh setup.sh` left exactly one `core.hooksPath` entry and one `core.fsmonitor` entry, each exiting 0. A reviewer sees the whole activation surface without reading script internals.

**Technical context.** The script has no arguments, variables, functions, conditionals or error handling. Its only external commands are `chmod`, `pwd` and `git config`. Because it uses the relative path `.githooks` for the hook directory and an absolute `$(pwd)`-derived path for the fsmonitor program, the two writes have different relocation behaviour: `core.hooksPath` keeps working after the clone is moved, while `core.fsmonitor` becomes a broken reference and Git reports `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` on the next command that consults the fsmonitor. Line 2 is idempotent: the five hooks are committed with mode 100755, so `chmod +x` neither raises a mode nor dirties the working tree, and `git status --porcelain` reports nothing after a provisioning run. Run from a sub-directory, the script exits 0 while `chmod` prints `cannot access '.githooks/*'`, leaving the hooks at the mode the checkout already carries while `core.fsmonitor` records a non-existent `<subdir>/.githooks/fsmon`.

### 2.2.3 Dependencies

| Dependency type | Item | Evidence and requirement |
|---|---|---|
| Prerequisite features | None | `F-001` is the first feature in the chain; every other feature's entry points stay inert until it runs, because Git looks in `.git/hooks` unless the two keys below are set — the hooks are already executable at rest |
| System dependencies | POSIX `/bin/sh`, `chmod`, `pwd` | `setup.sh` line 1 shebang, line 2 `chmod`, line 4 `$(pwd)` |
| System dependencies | `git config` with `core.hooksPath` and `core.fsmonitor` support | `setup.sh` lines 3–4; both keys are written into `.git/config` |
| System dependencies | Writable `.git/config` and writable hook files | Both are the script's only write targets |
| External dependencies | None | No network call, package manager, credential or service reference appears in `setup.sh` |
| Integration requirements | Invocation from the work-tree top level | The `chmod` glob `.githooks/*` and the `$(pwd)`-derived fsmonitor path are both relative to the caller's directory |
| Integration requirements | Git reads both keys at dispatch time | The hook directory is resolved from `core.hooksPath`, the fsmonitor program from `core.fsmonitor` |

## 2.3 F-002 Hook Dispatch Diagnostics

### 2.3.1 Feature Metadata

| Attribute | Value |
|---|---|
| Feature ID | `F-002` |
| Feature name | Hook Dispatch Diagnostics |
| Feature category | Observability |
| Priority | Critical |
| Status | Completed |
| Implementation | Line 2 of each of the five hooks: `echo "AINF3190 HOOK $(basename "$0") ran" >&2` |
| Entry points covered | `fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction` |

### 2.3.2 Description

**Overview.** Each hook prints one line to standard error naming the entry point that Git invoked. The five committed names are the hook entry points a working copy exercises during ordinary job activity, and the marker is the direct proof that a given Git command reached a given hook. Observed dispatch in a provisioned clone:

| Git operation | Markers emitted (standard error) |
|---|---|
| `git checkout -b <branch>` | `reference-transaction` twice, then `post-checkout` |
| `git commit` | `fsmon`, `reference-transaction` twice, then `post-commit` |
| `git merge --no-ff <branch>` | `post-checkout` (during the branch switch), `reference-transaction` twice, then `post-merge` |
| `git status`, `git diff`, `git ls-files` | `fsmon` only |

Commands that do not consult the fsmonitor and do not move a reference stay silent — `git rev-parse HEAD`, `git log --oneline`, and `git branch --list` produced no marker. Reference updates always produce two `reference-transaction` invocations, one for the prepared phase and one for the committed phase, and both resolve to the single `AINF3190-reference-transaction.txt` artefact described in 2.5.

**Business value.** The ticket asserts that a job's Git activity executes repository-controlled hooks and thereby exposes the job environment. A per-dispatch marker converts that assertion into an attributable trace: the reviewer can say which of the five entry points a given job step reached, rather than inferring it from files that may be stale.

**User benefits.** The marker appears in the terminal that ran the Git command, so the operator sees a hook fire at the moment it fires. It also separates the two possible causes of a missing artefact — a hook that never ran versus a hook that ran and failed to write — because the marker is emitted before the capture pipeline starts.

**Technical context.** Identity comes exclusively from `basename "$0"`, not from a hard-coded string in the body. This makes attribution self-describing: a copy of a hook saved under another name reports that other name, which was confirmed by running a copy named `pc` and observing `AINF3190 HOOK pc ran`. The marker is confined to standard error so that Git's own use of a hook's standard output is untouched; the visible consequence for `fsmon` is that Git finds no fsmonitor handshake on standard output and warns `warning: Empty last update token.` once per consultation (recorded in 2.10.2).

### 2.3.3 Dependencies

| Dependency type | Item | Evidence and requirement |
|---|---|---|
| Prerequisite features | `F-001` | Without executable hooks and `core.hooksPath = .githooks`, Git dispatches nothing and no marker is emitted |
| System dependencies | Git hook dispatch for the five committed names | The file names in `.githooks` are the dispatched names; only those five exist in the checkout |
| System dependencies | Git support for `reference-transaction` and `core.fsmonitor` | The `reference-transaction` and `fsmon` markers were observed firing in a provisioned clone |
| External dependencies | A readable standard error stream | Markers reached the invoking shell and a captured stderr pipe; no log file, syslog or telemetry path exists |
| Integration requirements | Container of standard error | The consumer is the terminal running the Git command or the job log that captures it; nothing in the repository redirects or parses the marker |
| Integration requirements | Marker precedes capture | Line 2 executes before line 3 in every hook body, so the marker survives a failed capture |

## 2.4 F-003 Environment Identifier Capture

### 2.4.1 Feature Metadata

| Attribute | Value |
|---|---|
| Feature ID | `F-003` |
| Feature name | Environment Identifier Capture |
| Feature category | Evidence capture |
| Priority | Critical |
| Status | Completed |
| Implementation | Line 3 of each hook: `env | cut -d= -f1 | sort > "<top level>/AINF3190-<basename>.txt"` (the redirection target is `F-004`) |
| Output shape | Plain text, one variable name per line, sorted, no values |

### 2.4.2 Description

**Overview.** The capture pipeline reads the hook process's environment once, reduces every `NAME=value` line to the `NAME` field, sorts the result and writes it to the artefact. Nothing else is collected: no values, no arguments, no standard input, no file or object content, no timestamps, no host details. In a provisioned clone the pipeline produced artefacts of 20 to 25 lines (261 to 353 bytes), the count tracking the number of identifiers the invoking agent exported.

**Business value.** The measurement the ticket depends on is the set of identifiers a repository-controlled hook can read from a job's environment. Sampling that set — without the values — is enough to prove exposure and is not enough to reconstruct a credential, so the evidence can be shared with security reviewers and attached to the ticket.

**User benefits.** A QA engineer can compare the identifier list produced under two agents and see, per name, whether the hook's view of the environment changed. Because the reduction happens in the pipe, no unsafe intermediate file exists on disk at any point.

**Technical context.** The pipeline is three commands with no shell variables: `env` prints the hook process environment, `cut -d= -f1` keeps the field before the first `=` so a value containing `=` still reduces to its name, and `sort` imposes a stable order so two artefacts can be diffed meaningfully. Two properties follow from the code and are recorded as constraints in 2.10.2: the pipeline does not pin `LC_ALL` or `LC_COLLATE`, so `sort` orders by the locale inherited from the invoking agent and byte-identical output across differently configured agents is not guaranteed; and an empty environment yields an empty artefact, which satisfies the format while carrying no information. Because `env` is read inside the hook process, the artefact characterises the agent that invoked Git, not the repository — the same clone produces different lists under different agents.

### 2.4.3 Dependencies

| Dependency type | Item | Evidence and requirement |
|---|---|---|
| Prerequisite features | `F-001` | The pipeline runs only when Git dispatches an executable hook from `.githooks` |
| Prerequisite features | `F-002` | The marker identifies which entry point produced a given identifier list; without it the lists are unattributable |
| System dependencies | `env`, `cut`, `sort` | All three appear in the single pipeline on line 3 of every hook |
| System dependencies | A populated hook process environment | The pipeline reads only what Git and the invoking agent export; an empty environment produces an empty artefact |
| External dependencies | None | No network access, credential, or third-party utility is involved |
| Integration requirements | A writable redirection target at the work-tree top level | The `>` redirection is the pipeline's only output; its target is resolved by `F-004` |
| Integration requirements | Comparable ordering across runs | `sort` provides it within one locale; the pipeline does not pin the locale |

## 2.5 F-004 Hook-Attributed Evidence Placement

### 2.5.1 Feature Metadata

| Attribute | Value |
|---|---|
| Feature ID | `F-004` |
| Feature name | Hook-Attributed Evidence Placement |
| Feature category | Evidence management |
| Priority | High |
| Status | Completed |
| Implementation | Redirection target on line 3 of each hook: `"$(git rev-parse --show-toplevel)/AINF3190-$(basename "$0").txt"` |
| Artefact produced | One `AINF3190-<hook name>.txt` per hook that has fired, at the work-tree top level |

### 2.5.2 Description

**Overview.** Each dispatch resolves the work-tree top level, builds a file name from the ticket prefix `AINF3190-` plus the invoked hook's own name, and replaces that file's contents. A checkout, commit and merge cycle therefore leaves exactly five artefacts — `AINF3190-fsmon.txt`, `AINF3190-post-checkout.txt`, `AINF3190-post-commit.txt`, `AINF3190-post-merge.txt`, `AINF3190-reference-transaction.txt` — regardless of the directory the Git commands were issued from.

**Business value.** Two questions have to be answerable from the evidence alone: which hook fired, and how current the answer is. Deriving the file name from `basename "$0"` answers the first without parsing file contents, and rewriting a single target per hook answers the second, because the file always reflects that hook's most recent dispatch rather than an append-only log whose tail must be interpreted.

**User benefits.** The set of files present is the coverage result — five present out of five means every probed entry point was reached. Reading one file gives that hook's latest environment picture. Both are plain text under the repository root, so they can be opened, diffed and attached to the ticket without tooling.

**Technical context.** The directory is resolved at dispatch time from `git rev-parse --show-toplevel`, so the artefact lands at the top level of whichever work tree runs the hook; this was confirmed by committing from a sub-directory and finding the artefacts at the repository root. The resolution is also the feature's single point of failure: when the substitution returns nothing — a bare repository, or any environment where `rev-parse` fails — the target collapses to the absolute path `/AINF3190-<hook name>.txt`, an attempted write outside the repository, which was observed to succeed at the filesystem root when the process had the privilege and is otherwise a silent failure. Because the checkout contains no `.gitignore` and no hook deletes anything, every artefact remains untracked noise that `git status` reports until a human removes it.

### 2.5.3 Dependencies

| Dependency type | Item | Evidence and requirement |
|---|---|---|
| Prerequisite features | `F-003` | The artefact's contents come from the capture pipeline; placement alone carries no evidence |
| Prerequisite features | `F-001` | Hooks must be dispatched at all, which requires the executable bit and `core.hooksPath` |
| System dependencies | `git rev-parse --show-toplevel` | The only source of the artefact directory; a work tree is therefore mandatory |
| System dependencies | `basename` | The only source of hook attribution in the file name |
| External dependencies | None | Writes are local; no consumer inside the repository reads the files |
| Integration requirements | Writable work-tree top level | The single `>` redirection is the only write target |
| Integration requirements | Out-of-repository consumer | Comparison, assertion and cleanup of the artefacts happen outside this repository, consistent with the `readme.md` restriction |

## 2.6 F-005 Non-Intrusive Git Operation

### 2.6.1 Feature Metadata

| Attribute | Value |
|---|---|
| Feature ID | `F-005` |
| Feature name | Non-Intrusive Git Operation |
| Feature category | Reliability and safety |
| Priority | High |
| Status | Completed |
| Implementation | Absence of control flow in all five hook bodies (lines 1–3); `setup.sh` limits its writes to hook modes and two configuration keys |
| Guarantee boundary | Holds while the work-tree top level is writable; a failed capture in `reference-transaction` can abort the reference update |

### 2.6.2 Description

**Overview.** The fixture measures what a hook can see during a Git operation, so the measurement must not change that operation's outcome. No hook body contains a conditional, a `set -e`, or an `exit` statement, and the diagnostic marker is written before the capture starts. Every Git command exercised in a provisioned clone — checkout, commit, merge, status, diff — exited 0, and a hook whose capture failed still emitted its marker.

**Business value.** A probe that alters the behaviour it observes invalidates its own evidence, and a probe that adds new failure modes to a job would be rejected before it could answer the ticket. The feature also bounds the fixture's footprint: the only mutations the system performs are file mode bits and two Git configuration keys during provisioning, and one file rewrite per hook dispatch.

**User benefits.** A CI or release engineer can leave the hooks active during ordinary work without expecting build failures, provided the work-tree top level is writable. A security reviewer can confirm from the five bodies that nothing is exported, unset, rewritten or transmitted — the environment is read, never modified, and no value is persisted.

**Technical context.** The guarantee is real but bounded, and the boundary was measured rather than assumed. Because the hook body has no explicit `exit`, its status is the status of the final `sort` in the capture pipeline. When the artefact target cannot be created — a work-tree top level without write permission — that status is non-zero (2 in the observed case). Git ignores that status for `post-commit`, `post-checkout` and `post-merge`, and a deliberately failing `post-commit` stub did not prevent a commit. Git does not ignore it for `reference-transaction`: with a provisioned clone whose top level was mode 0555, `git commit` printed the two `fsmon` write failures, then `AINF3190 HOOK reference-transaction ran` with its own write failure, then `fatal: ref updates aborted by hook`, and exited 128 without moving the branch. The precise statement of the feature is therefore: hooks never block a Git operation while their artefact target is writable, and the single path by which they can block one is a failed write inside `reference-transaction`.

### 2.6.3 Dependencies

| Dependency type | Item | Evidence and requirement |
|---|---|---|
| Prerequisite features | `F-004` | The redirection target determines whether the capture can fail; a writable top level is what keeps the exit status at 0 |
| Prerequisite features | `F-002` | The marker must be emitted before the capture so that a failed capture still leaves a diagnostic |
| System dependencies | Git's treatment of hook exit statuses | Observed: `post-commit` failure does not stop a commit; `reference-transaction` failure aborts the ref update |
| System dependencies | POSIX shell semantics | Exit status of a pipeline is that of its last command, here `sort`; no `set -e` or `trap` alters it |
| External dependencies | None | No network call, credential, or third-party service is referenced by any hook or by `setup.sh` |
| Integration requirements | Writable work-tree top level | The condition under which the non-intrusive guarantee holds |
| Integration requirements | Read-only relationship to the environment | Hooks read `env` and never export, unset or rewrite a variable |

## 2.7 F-006 Fixture Intent and Use Restriction

### 2.7.1 Feature Metadata

| Attribute | Value |
|---|---|
| Feature ID | `F-006` |
| Feature name | Fixture Intent and Use Restriction |
| Feature category | Governance and documentation |
| Priority | Medium |
| Status | Completed |
| Implementation | `readme.md`, lines 1–5 (218 bytes: a level-one heading, a blank line, then one three-sentence paragraph) |
| Statement carried | "QA test repo for AINF-3190 (git hooks leaking the job environment). Do not use for anything else. Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/." |

### 2.7.2 Description

**Overview.** The repository's governance record is the `readme.md`: it names the ticket, names the subject under test, prohibits any other use, and tells the reader how to activate the hooks. It is also the only file that connects the artefacts to their purpose: the `AINF3190-` prefix used by every hook and artefact is the ticket number stated in the readme heading. Two further tracked Markdown files under `blitzy/documentation/` — this specification and a project guide — record the same fixture for readers of the project documentation, and like the readme they are prose only: no code reads any of the three.

**Business value.** All six other features are meaningful only as evidence for one ticket. Without a recorded intent, a future reader finds five hook scripts that copy environment variable names into the repository root — a pattern that looks like data exfiltration or like scaffolding for a product feature. The restriction sentence bounds that interpretation and gives a reviewer grounds to reject reuse of the fixture as an application component, a shared library or a repository template.

**User benefits.** Anyone who lands in the clone knows within five lines what the code is for, what it is not for, and the one command that provisions it. A reviewer quoting the artefact names in a security discussion can point at the same file to establish the authorised scope of the exercise.

**Technical context.** Apart from the two `blitzy/documentation/` records, no other governance artefact exists in the checkout: there is no licence file, no contribution guide and no architecture document, and neither `setup.sh` nor any hook reads, prints or validates the readme. The statement therefore has no runtime enforcement and does not prevent a clone from being used elsewhere; its effect is entirely declarative. Its factual content is the ticket identity, the subject, and the activation step — line 5 gives the one-time command (`sh setup.sh`), its required working directory (the repository root) and its target directory (`.githooks/`) — but no prerequisites beyond a Git work tree, no expected output and no cleanup step are documented, which is why the workflows in 1.3.1 and the acceptance criteria in 2.8 are derived from the code rather than from the readme.

### 2.7.3 Dependencies

| Dependency type | Item | Evidence and requirement |
|---|---|---|
| Prerequisite features | None | The readme is committed independently and constrains interpretation of every other feature rather than depending on one |
| System dependencies | None | Plain markdown; no tool reads it at run time |
| External dependencies | The ticket AINF-3190 as the external reference of record | The readme names the ticket but the ticket itself lives outside the repository |
| Integration requirements | Consistency with emitted identifiers | The `AINF3190-` prefix in hook and artefact names matches the readme heading, so evidence traces back to the stated intent |
| Integration requirements | Consistency with the activation flow | Readme line 5 documents the `sh setup.sh` run stated as `F-001`; it is the only place where the governance record points at the provisioning feature |

## 2.8 Functional Requirements Tables

Twenty-four requirements cover the six features. Each feature has three tables: requirement details, technical specifications and validation rules, all keyed by the same requirement identifiers. Priority and complexity share the last column of the first table as `<MoSCoW> · <complexity>`.

Every acceptance criterion below is checkable by reading the tracked lines and running shell commands in a provisioned clone; nothing in the repository automates the check, because there is no test harness, no expected-output fixture and no comparison script. Criteria marked *observed* were exercised in a provisioned clone while this section was written.

### 2.8.1 F-001 Requirements

| Req ID | Description | Acceptance Criteria | Priority · Complexity |
|---|---|---|---|
| `F-001-RQ-001` | Ship the five `.githooks` files executable and keep them so through provisioning | At clone time `git ls-files -s .githooks` reports index mode 100755 for all five files and `stat -c %a .githooks/*` reports 755 in the work tree; after `sh setup.sh` from the repository top level the modes are unchanged, `git status --porcelain` reports no hook as modified, and the script exits 0 | Must-Have · Low |
| `F-001-RQ-002` | Point Git's hook lookup at the tracked directory | `git config --local core.hooksPath` returns `.githooks`, and the following Git operation dispatches hooks from that directory | Must-Have · Low |
| `F-001-RQ-003` | Register `fsmon` as the fsmonitor program | `git config --local core.fsmonitor` returns an absolute path ending `/.githooks/fsmon` that exists on disk; `git status` then produces `AINF3190-fsmon.txt` | Must-Have · Low |
| `F-001-RQ-004` | Provision idempotently | After three consecutive `sh setup.sh` runs, `--get-all` returns exactly one line for each of the two keys, the tracked tree is unmodified, and every run exits 0 | Must-Have · Low |
| `F-001-RQ-005` | Provide one dependency-free entry point | `sh setup.sh` runs under `/bin/sh` with no arguments and installs nothing; the script invokes only `chmod`, `pwd` and `git` | Should-Have · Low |

| Req ID | Input Parameters | Output / Response | Performance · Data Requirements |
|---|---|---|---|
| `F-001-RQ-001` | The committed index modes; caller's working directory; glob `.githooks/*` | Execute bit already present on five files and left unchanged; exit 0 | One `chmod` process per run; permission bits only, no file content read |
| `F-001-RQ-002` | `git config` key `core.hooksPath`, value `.githooks` | One line in `.git/config`; exit 0 | One `git config` process; a single repository-local key holding a relative path |
| `F-001-RQ-003` | `git config` key `core.fsmonitor`, value `$(pwd)/.githooks/fsmon` | One absolute path in `.git/config`; exit 0 | One `git config` process; a single key holding an absolute path |
| `F-001-RQ-004` | None; no flags or arguments | Config unchanged by repetition; exit 0 each run | Constant work per run; single-value replace semantics, no accumulated entries |
| `F-001-RQ-005` | Shell invocation from the top level | Exit 0 with three child processes | Three child processes (`chmod`, `pwd` via substitution, `git` twice) and no network access |

| Req ID | Business Rules | Data Validation | Security · Compliance |
|---|---|---|---|
| `F-001-RQ-001` | The execute bit must travel with the code, so a clone is dispatchable without a mode change; the glob covers any hook added later without a script change | The index must report 100755 for all five files; the glob must resolve at least one file, and if it does not, `chmod` fails while the script still exits 0 — exit status alone does not prove success | Commits execute permission for repository-controlled code under one reviewable blob; no compliance control exists in the repository |
| `F-001-RQ-002` | A relative value keeps working after the clone is moved | The value must name a directory present in the same commit | Causes Git to execute tracked scripts; the fixture itself applies no scoping |
| `F-001-RQ-003` | The value must be absolute because Git execs the program directly | No existence check is performed; after relocating the clone Git reports `fatal: cannot exec '<old path>/.githooks/fsmon'` | Registers an executable outside `.git` for Git to run; no compliance control |
| `F-001-RQ-004` | The command must be safe in every clone at every provisioning | Verification is `git config --local --get-all <key>` line count = 1 plus an empty `git status --porcelain` | Writes no secret; both keys are repository-local |
| `F-001-RQ-005` | No installer, package manager, network fetch or privilege escalation may be introduced | `setup.sh` is stored 0644, so invocation is `sh setup.sh` (or `./setup.sh` after an explicit `chmod`) | Nothing is downloaded or elevated; no compliance control |

### 2.8.2 F-002 Requirements

| Req ID | Description | Acceptance Criteria | Priority · Complexity |
|---|---|---|---|
| `F-002-RQ-001` | Emit one dispatch marker per invocation on standard error | Each dispatched hook writes exactly one line matching `AINF3190 HOOK <name> ran` to stderr and nothing to stdout | Must-Have · Low |
| `F-002-RQ-002` | Cover the five surveyed hook entry points | One checkout, commit and merge cycle yields markers and artefacts for `fsmon`, `post-checkout`, `post-commit`, `post-merge` and `reference-transaction` | Must-Have · Medium |
| `F-002-RQ-003` | Derive hook identity from the running file | A copy of a hook saved as `pc` prints `AINF3190 HOOK pc ran`; no hook body hard-codes its own name | Must-Have · Low |
| `F-002-RQ-004` | Remain observable in non-interactive execution | Markers appear in captured stderr (`2>&1`) as well as on a terminal; no TTY detection or colour escapes | Should-Have · Low |

| Req ID | Input Parameters | Output / Response | Performance · Data Requirements |
|---|---|---|---|
| `F-002-RQ-001` | `$0` (path of the executing hook) | One stderr line; no stdout bytes | One shell builtin `echo`; no data retained |
| `F-002-RQ-002` | Git operations: checkout, commit, merge, status, diff | Five distinct marker names over a full cycle | One marker write per dispatch; reference updates produce two dispatches, hence two markers and one artefact |
| `F-002-RQ-003` | `$0` of the invoked file | Hook name taken from `basename` | One `basename` process; hook name is the only identity datum |
| `F-002-RQ-004` | The stderr stream supplied by the caller | Same line, identical in terminal and captured form | No additional processes; no data retained |

| Req ID | Business Rules | Data Validation | Security · Compliance |
|---|---|---|---|
| `F-002-RQ-001` | The marker is the definitive proof that an entry point fired; it must not be conditional on capture success | Line must match `^AINF3190 HOOK [^ ]+ ran$` and must not appear on stdout | Discloses only the ticket identifier and the hook name |
| `F-002-RQ-002` | Each name must be a genuine Git hook name; new probes are added by committing a file of the same body | Set comparison of `AINF3190-*.txt` names against the five committed files | None beyond the ticket identifier; no compliance control |
| `F-002-RQ-003` | Identity must exist once, not once per file — the five bodies are byte-identical (blob `acac0be9`) | All five hook files must resolve to the same blob | None; no compliance control |
| `F-002-RQ-004` | Logs of a job step are the intended consumer, so output must survive redirection | Verify by running a Git command with stderr redirected to a file | None; no compliance control |

### 2.8.3 F-003 Requirements

| Req ID | Description | Acceptance Criteria | Priority · Complexity |
|---|---|---|---|
| `F-003-RQ-001` | Read the hook process environment once per dispatch | Exactly one `env` invocation per hook body; artefact line count equals the number of exported variables (20 and 25 in two observed runs) | Must-Have · Low |
| `F-003-RQ-002` | Persist variable names only, never values | Every artefact line is a bare identifier: `grep -c '=' <artefact>` returns 0 | Must-Have · Low |
| `F-003-RQ-003` | Order the captured names deterministically | `sort -c <artefact>` succeeds on every artefact; two artefacts from the same environment are identical | Must-Have · Low |
| `F-003-RQ-004` | Ignore hook arguments and standard input | Artefact content is identical whether the hook runs under Git or manually with no arguments; no body references `$1`, `$@` or stdin | Should-Have · Low |

| Req ID | Input Parameters | Output / Response | Performance · Data Requirements |
|---|---|---|---|
| `F-003-RQ-001` | The environment inherited by the hook process | Newline-separated `NAME=value` stream into the pipe | One `env` process; a single consistent snapshot per dispatch |
| `F-003-RQ-002` | The `env` stream; delimiter `=` | Identifier stream only | One `cut` process; values discarded inside the pipe and never written |
| `F-003-RQ-003` | The identifier stream | Sorted identifier stream | One `sort` process; ordering uses the inherited locale because `LC_ALL` is not pinned |
| `F-003-RQ-004` | None used; arguments and stdin are discarded | Unchanged artefact shape | No additional process; reference names, phase tokens and object identifiers are never recorded |

| Req ID | Business Rules | Data Validation | Security · Compliance |
|---|---|---|---|
| `F-003-RQ-001` | One sample per dispatch, so evidence reflects a single moment rather than a merged history | Exactly one `env` occurrence in each of the five bodies | Values exist only in process memory and the pipe |
| `F-003-RQ-002` | A value must never reach disk, a log or a second process | No line may contain `=`; an empty environment yields a valid but empty artefact | Primary control limiting exposure to identifier names; no formal compliance artefact exists in the repository |
| `F-003-RQ-003` | Comparability between runs and between agents is the purpose of the ordering | `sort -c` passes; ordering depends on the agent's locale | None; no compliance control |
| `F-003-RQ-004` | Branch names, tag names and object identifiers must not be captured | Source inspection: no hook reads `$1`, `$2` or stdin | Keeps the evidence free of repository-identifying data; no compliance control |

### 2.8.4 F-004 Requirements

| Req ID | Description | Acceptance Criteria | Priority · Complexity |
|---|---|---|---|
| `F-004-RQ-001` | Name each artefact after the hook that produced it | After a checkout/commit/merge cycle the file set is exactly `AINF3190-{fsmon,post-checkout,post-commit,post-merge,reference-transaction}.txt` | Must-Have · Low |
| `F-004-RQ-002` | Place the artefact at the work-tree top level, resolved at dispatch time | Running a commit from a sub-directory still writes the artefact at the repository root | Must-Have · Medium |
| `F-004-RQ-003` | Replace the artefact on each dispatch instead of appending | Exactly one file per hook after repeated dispatches; its modification time advances and its size tracks the current environment | Must-Have · Low |
| `F-004-RQ-004` | Prefix artefact names with the ticket identifier | Every artefact name starts with `AINF3190-`, matching the `readme.md` heading | Could-Have · Low |

| Req ID | Input Parameters | Output / Response | Performance · Data Requirements |
|---|---|---|---|
| `F-004-RQ-001` | `basename "$0"`; literal prefix `AINF3190-`, suffix `.txt` | One file per hook name | One `basename` process per dispatch; the name carries the only attribution datum |
| `F-004-RQ-002` | `git rev-parse --show-toplevel` result | Absolute artefact path inside the work tree | One `git` child process per dispatch; requires a work tree, so a bare repository cannot satisfy this |
| `F-004-RQ-003` | The single `>` redirection target | File content replaced | Constant space: size is bounded by the identifier count, not by dispatch count |
| `F-004-RQ-004` | Literal `AINF3190-` prefix | File name beginning with the ticket identifier | None beyond the name |

| Req ID | Business Rules | Data Validation | Security · Compliance |
|---|---|---|---|
| `F-004-RQ-001` | Attribution must come from execution, never from a hard-coded string, so a renamed copy reports its own name | Set of artefact names must equal the set of hook files that fired | None; no compliance control |
| `F-004-RQ-002` | Evidence must land where a reviewer expects it regardless of the directory the Git command was issued from | If `rev-parse` returns nothing the target collapses to `/AINF3190-<name>.txt`, an out-of-tree write, while the hook still exits 0 | Out-of-tree write attempt is the one path that escapes the repository boundary |
| `F-004-RQ-003` | The evidence must represent the latest dispatch, not a history | One file per hook; repeated dispatches must not increase file count | Nothing is deleted by the fixture; artefacts remain untracked because no `.gitignore` exists |
| `F-004-RQ-004` | Artefacts must be recognisable as belonging to this ticket's exercise | Name pattern check on the file set | Prefix reveals the ticket identifier only; no compliance control |

### 2.8.5 F-005 Requirements

| Req ID | Description | Acceptance Criteria | Priority · Complexity |
|---|---|---|---|
| `F-005-RQ-001` | Return success and let the Git operation complete whenever artefacts are writable | `git checkout`, `git commit`, `git merge`, `git status` and `git diff` all exit 0 in a provisioned clone with a writable top level | Must-Have · Low |
| `F-005-RQ-002` | Emit the diagnostic before the capture runs | The marker is present when the capture fails, whether `git` is unavailable or the artefact target is unwritable | Should-Have · Low |
| `F-005-RQ-003` | Confine all writes to the two configuration keys and the artefact | Only `.git/config` and the artefact path change; no network call, credential read or write elsewhere | Must-Have · Low |
| `F-005-RQ-004` | Leave the inherited environment unmodified | No body contains `export`, `unset` or a variable assignment; artefacts list names exactly as inherited | Could-Have · Low |

| Req ID | Input Parameters | Output / Response | Performance · Data Requirements |
|---|---|---|---|
| `F-005-RQ-001` | A dispatched hook whose target is writable | Hook exit 0; Git operation exit 0 | Adds one `env`, one `cut`, one `sort`, one `basename` and one `git rev-parse` process per dispatch; no measurable effect on the operation |
| `F-005-RQ-002` | A failing capture | Marker on stderr; status of the failed pipeline returned | Same process count; marker precedes any capture work |
| `F-005-RQ-003` | Repository-local paths only | No file created outside `.git/config` and the artefact path, except the empty-`rev-parse` collapse noted in `F-004-RQ-002` | No network access; no credential lookup in any hook or in `setup.sh` |
| `F-005-RQ-004` | The inherited environment | Environment unchanged for the remainder of the Git command | No additional process; no data retained |

| Req ID | Business Rules | Data Validation | Security · Compliance |
|---|---|---|---|
| `F-005-RQ-001` | The probe must not change the outcome of the operation it measures; the guarantee holds only while the target is writable | Verify exit status of each Git command in a provisioned clone | Hooks run with the caller's privileges; no privilege change occurs |
| `F-005-RQ-002` | Diagnosability must not depend on the capture succeeding | Run a Git command with the artefact target made unwritable and confirm the marker still appears | None; no compliance control |
| `F-005-RQ-003` | No telemetry, upload, credential store or external service may be introduced | Source inspection of all five bodies and `setup.sh` for network commands | No secret is read: `env` is reduced to names before any write |
| `F-005-RQ-004` | The evidence must describe the environment as delivered, not a modified one | No assignment statement may appear in a hook body | Read-only access to the environment; no compliance control |

### 2.8.6 F-006 Requirements

| Req ID | Description | Acceptance Criteria | Priority · Complexity |
|---|---|---|---|
| `F-006-RQ-001` | State the ticket and the subject under test | `readme.md` names `AINF-3190` and the subject "git hooks leaking the job environment" | Must-Have · Low |
| `F-006-RQ-002` | State the single-purpose restriction | `readme.md` contains the instruction "Do not use for anything else." | Must-Have · Low |
| `F-006-RQ-003` | State the one-time activation step, where to run it and what it targets | `readme.md` contains the instruction "Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/", naming the command, the repository root as working directory and `.githooks/` as target | Should-Have · Low |

| Req ID | Input Parameters | Output / Response | Performance · Data Requirements |
|---|---|---|---|
| `F-006-RQ-001` | None; static text | Five-line markdown file (218 bytes) | No runtime cost; no data processed |
| `F-006-RQ-002` | None; static text | Same file, restriction sentence | No runtime cost; no data processed |
| `F-006-RQ-003` | None; static text | Same file, activation sentence on line 5 | No runtime cost; no data processed; the instruction is documentation only and no code reads it |

| Req ID | Business Rules | Data Validation | Security · Compliance |
|---|---|---|---|
| `F-006-RQ-001` | Artefact and marker prefixes must remain consistent with the ticket named here | Text match on the file | Declares the authorised purpose of environment inspection; no formal compliance artefact |
| `F-006-RQ-002` | The restriction is declarative only — nothing enforces it at run time | Text match on the file; no script reads or validates the readme | Bounds interpretation of the fixture; no licence file exists, so the repository grants no reuse terms |
| `F-006-RQ-003` | The instruction must be sufficient for a reader to provision a fresh clone without reading the scripts, and must stay consistent with `setup.sh` lines 2–4 | Text match for `sh setup.sh`, "repository root" and `.githooks/`; nothing executes or validates the instruction | Discloses that repository-controlled hooks will be activated; no compliance control |

### 2.8.7 Requirement Index

| Feature | Requirements | Must / Should / Could | Notes |
|---|---|---|---|
| `F-001` | `F-001-RQ-001` … `F-001-RQ-005` (5) | 4 / 1 / 0 | All provisioned by four lines of `setup.sh`; the execute bit itself is committed, so line 2 is a repair, not a grant |
| `F-002` | `F-002-RQ-001` … `F-002-RQ-004` (4) | 3 / 1 / 0 | One line of each hook; the only Medium-complexity requirement is entry-point coverage (`F-002-RQ-002`) |
| `F-003` | `F-003-RQ-001` … `F-003-RQ-004` (4) | 3 / 1 / 0 | One pipeline of three commands |
| `F-004` | `F-004-RQ-001` … `F-004-RQ-004` (4) | 3 / 0 / 1 | Only Medium-complexity placement requirement is `F-004-RQ-002`; the Could-Have is the name prefix |
| `F-005` | `F-005-RQ-001` … `F-005-RQ-004` (4) | 2 / 1 / 1 | Guarantee is conditional on a writable artefact target |
| `F-006` | `F-006-RQ-001` … `F-006-RQ-003` (3) | 2 / 1 / 0 | Declarative only; the Should-Have states the activation command, its working directory and its target |
| **Total** | **24** | **17 / 5 / 2** | No requirement rated High complexity; no automation exists to run them |

## 2.9 Feature Relationships

Only relationships visible in the nine tracked paths are recorded here. The repository contains no module system, no imports and no shared library, so the "components" are the shell scripts themselves and the Git facilities they attach to.

### 2.9.1 Feature Dependency Map

`F-001` is the prerequisite of every other feature: until it runs, Git looks in `.git/hooks`, so nothing dispatches — and because the hooks are committed mode 100755, the gate `F-001` opens is the two configuration keys alone, not the execute bit. Features `F-002` to `F-005` are not separate components at all — all four are properties of the one hook body, which exists as five byte-identical copies of a single blob.

```mermaid
flowchart TD
    F001["F-001 Activation and provisioning<br/>setup.sh lines 2-4"]
    Body["Shared hook body<br/>blob acac0be9, five file names"]
    F002["F-002 Dispatch diagnostics<br/>body line 2"]
    F003["F-003 Environment identifier capture<br/>body line 3 pipeline"]
    F004["F-004 Artefact placement<br/>body line 3 redirection"]
    F005["F-005 Non-intrusive operation<br/>no conditionals, no exit"]
    F006["F-006 Intent and use restriction<br/>readme.md lines 1-5"]

    F001 -->|"core.hooksPath and core.fsmonitor"| Body
    Body --> F002
    Body --> F003
    Body --> F004
    Body --> F005
    F003 -->|"sorted identifier stream"| F004
    F004 -->|"writable target keeps the exit status at 0"| F005
    F006 -.->|"declares the authorised purpose; line 5 documents the activation step"| F001
```

The chain has one ordering constraint worth stating explicitly: `F-003` produces the content that `F-004` places, so a placement failure destroys the evidence of an otherwise successful capture, while a capture failure leaves an empty or absent artefact but keeps the `F-002` diagnostic. The `F-006` link is the only documented connection between the governance record and the provisioning feature: readme line 5 names the `sh setup.sh` command, its repository-root working directory and its `.githooks` target, which makes the readme the sole in-repository pointer to `F-001`.

### 2.9.2 Integration Points

| Integration point | Features involved | Contract observed | Evidence |
|---|---|---|---|
| Git hook dispatch | `F-001` → `F-002`, `F-003`, `F-004`, `F-005` | Git executes `.githooks/<hook name>` for the five names, passing hook-specific arguments and standard input that every body ignores | `setup.sh` line 3; hook bodies lines 1–3 |
| Git fsmonitor dispatch | `F-001` → `F-002` | Git execs the absolute `core.fsmonitor` path when it consults the fsmonitor for an index refresh; the program returns no handshake, so Git warns `Empty last update token.` | `setup.sh` line 4; `fsmon` lines 2–3; warning observed on `git status` |
| Git repository query | `F-004` | `git rev-parse --show-toplevel` supplies the artefact directory at dispatch time; it yields nothing outside a work tree | Hook body line 3 |
| Invoking agent's environment | `F-003` | Read-only, single sample per dispatch, names only | Hook body line 3 (`env \| cut -d= -f1`) |
| Process standard error | `F-002` | One line per dispatch, delivered to the terminal or job log that ran Git | Hook body line 2 |
| Work-tree top level | `F-004`, `F-005` | One plain-text artefact per hook, untracked, rewritten per dispatch; read by a consumer outside this repository | Observed `AINF3190-*.txt` files; `git status` reports them as untracked |
| `.git/config` | `F-001` | Two repository-local keys written once per provisioning; consumed by every later Git command | `setup.sh` lines 3–4 |
| Intent record | `F-006` → `F-001` | Readme line 5 states the provisioning command and its working directory; no code consumes it | `readme.md` line 5 |

### 2.9.3 Shared Components and Common Services

| Shared element | Shared by | Nature of the sharing |
|---|---|---|
| Single hook body (blob `acac0be9`) | `F-002`, `F-003`, `F-004`, `F-005` across all five entry points | One implementation copied into five file names, not one file referenced five times; there is no `source`, no `eval` and no symlink, so behaviour cannot drift but an edit must be made five times |
| `setup.sh` | `F-001`, and transitively every other feature | The only provisioning path; nothing else in the repository writes Git configuration |
| `basename "$0"` | `F-002` (marker text) and `F-004` (artefact name) | Both derive attribution from the same expression, so the marker and the artefact can never disagree about which hook ran |
| `AINF3190-` ticket prefix | `F-002`, `F-004`, `F-006` | The same literal appears in the marker, the artefact name and the readme heading, which is what ties the evidence to the stated intent |
| POSIX utilities `env`, `cut`, `sort`, `basename`, plus `git` | All five hooks, identically | The fixture's only "common services"; there is no daemon, scheduler, logger, metric emitter or network client anywhere in the checkout |

## 2.10 Implementation Considerations

Each feature is examined against the five dimensions the implementation imposes. Quantities given below were measured in a provisioned clone on a single host; none of them is a commitment, because the repository defines no timing, throughput or availability target.

### 2.10.1 F-001 Tracked Hook Activation and Provisioning

| Dimension | Consideration | Evidence |
|---|---|---|
| Technical constraints | Must be invoked from the work-tree top level; the script is stored 0644, so invocation is `sh setup.sh`; requires a Git build that supports `core.hooksPath` and `core.fsmonitor`, plus write access to `.git/config` and to the hook files | `setup.sh` lines 1–4; `git ls-files -s` shows 100755 for the five hooks and 100644 for `setup.sh` and `readme.md` |
| Performance requirements | Three child processes per run, once per clone; indistinguishable from Git start-up cost | `chmod`, `pwd`, `git config` ×2 — no loops |
| Scalability considerations | Provisioning is per clone with no fleet mechanism; the absolute `core.fsmonitor` value binds one clone to one filesystem location, so a copy or move needs the script run again | Observed `fatal: cannot exec '<old path>/.githooks/fsmon'` after relocating a provisioned clone |
| Security implications | Grants every subsequent Git command the right to execute tracked code, and because the execute bit is committed at 100755 the grant sits in the same reviewable diff as the code it applies to. `chmod` on line 2 changes nothing in a normal clone, so provisioning leaves the tracked tree clean; a bit lost to a non-preserving transport is restored by that line. The absolute local path written into `.git/config` discloses host layout, but only locally | `git ls-files -s .githooks` reports 100755 for all five files; `git status --porcelain` reports no hook after `sh setup.sh` |
| Maintenance requirements | No error handling: run from a sub-directory the script exits 0 while `chmod` prints `cannot access '.githooks/*'`. History shows the `chmod` line added only in the second revision (`a9012e1`), a duplicated block introduced there and removed in `b0f509d`, and the hook modes raised from 100644 to 100755 in `4ce5183` — three fix-up commits with no test to catch any of them | `git show a9012e1 -- setup.sh`; `git show b0f509d -- setup.sh`; `git show 4ce5183 --stat` |

### 2.10.2 F-002 Hook Dispatch Diagnostics

| Dimension | Consideration | Evidence |
|---|---|---|
| Technical constraints | Only genuine Git hook names are dispatched, so the five committed names bound the observable entry points; the marker is confined to standard error; `reference-transaction` is invoked twice per reference update and `fsmon` only when Git consults the fsmonitor for an index refresh | Dispatch matrix in 2.3.2; `git log`, `git rev-parse` and `git branch --list` produced no `fsmon` marker |
| Performance requirements | One `echo` builtin and one `basename` process per dispatch; a full hook dispatch measured about 6 ms, of which the marker is a fraction | 50 sequential dispatches of the hook body took 0.309 s real |
| Scalability considerations | Marker volume grows linearly with Git activity — two lines per reference update, one per index refresh — with no de-duplication, so a long job log accumulates repeated lines | Observed two `reference-transaction` markers per commit and per branch creation |
| Security implications | The marker advertises the probe's presence, the hook name and the ticket identifier to anyone who can read the terminal or job log; it discloses nothing about the environment | `echo "AINF3190 HOOK $(basename "$0") ran" >&2` |
| Maintenance requirements | Identity comes from the file name, so renaming a hook renames both its marker and its artefact; the `AINF3190` literal is hard-coded in all five bodies, so a ticket renumbering touches five files; nothing asserts that the five bodies remain identical | All five files share blob `acac0be9`; no test exists |

### 2.10.3 F-003 Environment Identifier Capture

| Dimension | Consideration | Evidence |
|---|---|---|
| Technical constraints | The name-only reduction holds for single-line values: a value containing a newline leaves its continuation text on a line of its own, where `cut` cannot distinguish it from a name. Ordering follows the inherited locale because `LC_ALL` is not pinned, and an empty environment yields an empty artefact | Synthetic variable with an embedded newline produced a second artefact line holding the value text |
| Performance requirements | Three of the roughly six processes per dispatch (`env`, `cut`, `sort`); artefact sizes observed at 261–353 bytes for 20–25 variables | Artefact line and byte counts recorded in provisioned clones |
| Scalability considerations | Artefact size is linear in exported variable count with no cap, and up to five artefacts per clone persist simultaneously | Five artefacts of 286–353 bytes after one cycle |
| Security implications | This is the control that keeps values off disk, and its one gap is a multi-line value. Artefacts are created 0644, so on a shared host they are readable by other users, and nothing redacts or truncates the list | File modes observed as `-rw-r--r--` |
| Maintenance requirements | Changes to the collection scope require the same edit in five identical files; because nothing parses values, changes in value format need no maintenance, but a change in the intended filter (for example excluding multi-line values) would | All five bodies identical; pipeline on line 3 only |

### 2.10.4 F-004 Hook-Attributed Evidence Placement

| Dimension | Consideration | Evidence |
|---|---|---|
| Technical constraints | Requires a work tree, since the directory comes from `git rev-parse --show-toplevel`; when that returns nothing the target collapses to `/AINF3190-<hook name>.txt`, an out-of-tree path; the redirection replaces content, so no history within a clone is possible | Observed write of `/AINF3190-pc.txt` with a failing `git` stub |
| Performance requirements | One truncate-and-write per dispatch, no `fsync`, no temporary file | Single `>` redirection |
| Scalability considerations | Bounded per clone at five files of environment-sized text; the absence of history means run-to-run comparison requires copying artefacts out before the next dispatch, and multi-clone comparison is entirely manual | Overwrite verified by unchanged size and advanced modification time |
| Security implications | Identifier lists persist after the exercise in world-readable files at the repository root, and they can be committed: `git add -A` staged `AINF3190-fsmon.txt` and a subsequent commit recorded it. No hook, script or ignore rule removes them | Commit stat showing `AINF3190-fsmon.txt | 22 ++`; no `.gitignore` in the checkout |
| Maintenance requirements | Cleanup is manual and out of repository; the absence of a `.gitignore` leaves the residue visible in every `git status`, which is the only prompt to delete it | `git status --porcelain` reports `??` entries |

### 2.10.5 F-005 Non-Intrusive Git Operation

| Dimension | Consideration | Evidence |
|---|---|---|
| Technical constraints | The hook's exit status is the exit status of the final `sort`, and Git honours that status for `reference-transaction` while ignoring it for the `post-*` hooks. The non-intrusive guarantee therefore holds only while the artefact target is writable | Mode-0555 top level produced `fatal: ref updates aborted by hook` and exit 128; a failing `post-commit` stub did not stop a commit |
| Performance requirements | Roughly six child processes per dispatch (`basename` twice, `env`, `cut`, `sort`, `git rev-parse`), measured at about 6 ms per dispatch, which is added to every Git command that dispatches a hook | 50 dispatches in 0.309 s on one host |
| Scalability considerations | Overhead multiplies with dispatch count, so a job that performs many index-reading commands pays it repeatedly; the fixture also occupies Git's fsmonitor slot without implementing the protocol, so the index-acceleration benefit a real fsmonitor would give is not obtained | `warning: Empty last update token.` on each fsmon consultation |
| Security implications | Hooks execute with the privileges of whoever ran Git, and because the code is tracked, anyone able to commit to the branch can change what runs — the exposure the ticket reports. The fixture itself opens no channel: it reads the environment, writes one file and writes nothing to the network | Five bodies and `setup.sh` contain no network, credential or privilege operation |
| Maintenance requirements | Any future edit must preserve the absence of conditionals and explicit exits, and must keep the capture after the marker; the one scenario that turns an observer into a blocker (unwritable target in `reference-transaction`) is not documented in the code | Bounds of the guarantee demonstrated above; no comment in any hook |

### 2.10.6 F-006 Fixture Intent and Use Restriction

| Dimension | Consideration | Evidence |
|---|---|---|
| Technical constraints | Purely declarative: no script reads, prints or validates the readme, and there is no licence file to grant reuse terms; the two `blitzy/documentation/` records are prose as well, so nothing consumes them at run time | `readme.md` is not referenced by `setup.sh` or any hook |
| Performance requirements | None | Five lines of markdown, 218 bytes |
| Scalability considerations | Not applicable; the file describes one ticket and one purpose | Single heading and a three-sentence paragraph |
| Security implications | This is the only in-repository evidence of authorised purpose, and its line 5 is the only place a reader is told that provisioning grants repository-controlled code the right to execute. Cloned without it, five hook scripts that copy environment variable names to the repository root resemble data exfiltration rather than a probe | Readme text quoted in 2.7.1 |
| Maintenance requirements | If the fixture is reused for another ticket, the identifier appears in the readme heading and in all five hook bodies, so both must move together; nothing enforces the restriction if they do not | `AINF3190` literal in `readme.md` and in five hook bodies |

## 2.11 Traceability Matrix

### 2.11.1 Requirement-to-Evidence Traceability

Every requirement traces to a specific line of a tracked file and to a check a reviewer can perform. `setup.sh` line numbers refer to the four-line script; hook line numbers refer to the body shared by all five hooks, which resolve to the same blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`.

| Requirement | Implementation evidence | Verification anchor |
|---|---|---|
| `F-001-RQ-001` | `setup.sh` line 2; the five hook index modes | `git ls-files -s .githooks` reports mode 100755 for five files at clone time; `stat -c %a .githooks/*` still reports 755 after `sh setup.sh`, and `git status --porcelain` reports no hook as modified |
| `F-001-RQ-002` | `setup.sh` line 3 | `git config --local core.hooksPath` returns `.githooks` |
| `F-001-RQ-003` | `setup.sh` line 4 | `git config --local core.fsmonitor` returns a real absolute path; `git status` creates `AINF3190-fsmon.txt` |
| `F-001-RQ-004` | `setup.sh` lines 2–4 | `git config --local --get-all <key> \| wc -l` returns 1 after three runs, with `git status --porcelain` empty |
| `F-001-RQ-005` | `setup.sh` lines 1–4 | `sh setup.sh` runs with no arguments and no installation step |
| `F-002-RQ-001` | hook line 2 | Captured stderr contains one `AINF3190 HOOK <name> ran` line per dispatch and stdout stays empty |
| `F-002-RQ-002` | five files in `.githooks` | Artefact name set after checkout, commit and merge equals the five committed names |
| `F-002-RQ-003` | hook line 2 (`basename "$0"`) | A copy saved as `pc` prints `AINF3190 HOOK pc ran` |
| `F-002-RQ-004` | hook line 2 (`>&2`) | Marker visible in stderr redirected to a file as well as on a terminal |
| `F-003-RQ-001` | hook line 3 (`env`) | One `env` occurrence per body; artefact line count = exported variable count |
| `F-003-RQ-002` | hook line 3 (`cut -d= -f1`) | `grep -c '=' <artefact>` returns 0 for single-line values |
| `F-003-RQ-003` | hook line 3 (`sort`) | `sort -c <artefact>` succeeds on every artefact |
| `F-003-RQ-004` | hook lines 1–3 | No `$1`, `$@` or stdin read appears in any body |
| `F-004-RQ-001` | hook line 3 (`basename "$0"` in the target) | File set after a full cycle equals `AINF3190-<hook>.txt` for the five hooks |
| `F-004-RQ-002` | hook line 3 (`git rev-parse --show-toplevel`) | Commit issued from a sub-directory still writes the artefact at the repository root |
| `F-004-RQ-003` | hook line 3 (`>` redirection) | One file per hook after repeated dispatches; modification time advances |
| `F-004-RQ-004` | hook line 3 (literal `AINF3190-`) | Every artefact name begins with the ticket prefix |
| `F-005-RQ-001` | hook lines 1–3 (no `exit`, no `set -e`) | Checkout, commit, merge, status and diff all exit 0 with a writable top level |
| `F-005-RQ-002` | hook line 2 ordering before line 3 | Marker present when `git` fails or the artefact target is unwritable |
| `F-005-RQ-003` | `setup.sh` lines 3–4; hook line 3 | Only `.git/config` and the artefact path change; no network command in any file |
| `F-005-RQ-004` | hook lines 1–3 | No `export`, `unset` or assignment in any body |
| `F-006-RQ-001` | `readme.md` lines 1 and 3 | Text match for `AINF-3190` and the subject phrase |
| `F-006-RQ-002` | `readme.md` line 4 | Text match for "Do not use for anything else." |
| `F-006-RQ-003` | `readme.md` line 5 | Text match for the `sh setup.sh` invocation, "repository root" and ".githooks/" within one line |

### 2.11.2 Process and Specification Cross-References

| Related artefact | What it establishes for these requirements | Documented in |
|---|---|---|
| Component and data flow flowchart | The provisioning → dispatch → marker → artefact path that `F-001` to `F-004` implement in sequence | 1.2.2 High-Level Description |
| Feature dependency map | `F-001` as the gate on every other feature; `F-003` feeding `F-004`, `F-004`'s writable target gating `F-005`, and readme line 5 as the documented pointer from `F-006` to `F-001` | 2.9.1 Feature Dependency Map |
| Dispatch matrix | Which entry points a given Git command reaches, and the double `reference-transaction` invocation behind `F-002-RQ-002` and `F-004-RQ-003` | 2.3.2 Description |
| Success criteria and indicators | The measurable objectives these requirements serve — five of five hooks covered, one config entry per key, zero blocking incidents, zero value exposure | 1.2.3 Success Criteria |
| In-scope and out-of-scope statements | The boundary these requirements must not cross: five entry points only, names only, no cleanup, no aggregation, no automated assertion | 1.3.1 and 1.3.2 |
| Integration surfaces | The four Git-native integration points that `2.9.2` restates at requirement level | 1.2.1 Project Context |

## 2.12 Requirement Version Control, Assumptions and Constraints

### 2.12.1 Requirement Versions

The repository carries no tags, no version file and no changelog, so the commit identifier is the only durable baseline for a version of these requirements. At the time of writing the refs have diverged: `0112_01`, `origin/0112_01` and `HEAD` resolve to `e77350b`, which makes that commit the single version of record, while `main`, `origin/main` and `origin/HEAD` remain at `8bb92c7` and `origin/blitzy-97c86802-3ae2-4d42-a366-1ff4e0230a87` sits at `e6d16a0`.

| Version | Repository basis | Change to the requirement set |
|---|---|---|
| 1.0 | `8bb92c7`, branch `0112_01` | Initial baseline: features `F-001`–`F-006` and requirements `F-001-RQ-001` … `F-006-RQ-002` (23 in total) |
| 1.1 | `e77350b`, branch `0112_01` (`e77350b` merges `41e6537`, `4ce5183`, `4eff8f5` and `e6d16a0`; `main` and `origin/main` still at `8bb92c7`) | `41e6537` adds the readme activation instruction, creating `F-006-RQ-003`; `4ce5183` moves the five hook index modes from 100644 to 100755, which re-states `F-001-RQ-001` and reverses constraint `C-09`; `4eff8f5` and `e6d16a0` add the two `blitzy/documentation/` records without changing any requirement. Requirement set: 24 in total |

The requirement set is derived from the code, so its history is the code's history. Each group of requirements rests on a specific commit, and the fix-up commits show that requirement content changed even though `setup.sh` is four lines long.

| Requirements affected | Commit | Effect on the requirement set |
|---|---|---|
| `F-001-RQ-002`, `F-001-RQ-003` | `5f71619` | The two `git config` writes were introduced; no executable bit was set, so activation could not work at that revision |
| `F-001-RQ-001`, and the activation prerequisites of `F-002`–`F-005` | `a9012e1` | `chmod +x .githooks/*` added, making an executable hook state representable for the first time; the same commit left a duplicated four-line block at the end of the file |
| No requirement change | `b0f509d` | Duplicated block removed, restoring a four-line script; behaviour unchanged from the intended state of `a9012e1` |
| `F-002`–`F-005` for a given entry point | `28ae237`, `8415b67`, `569ea4d`, `13f5622`, `4e0247c` | One hook file per commit (`post-checkout`, `post-merge`, `reference-transaction`, `fsmon`, `post-commit`), all with the identical body |
| `F-006-RQ-001`, `F-006-RQ-002` | `8bb92c7` | Readme added, stating the ticket, the subject and the restriction |
| `F-006-RQ-003` | `41e6537` | A fifth readme line added, documenting the one-time `sh setup.sh` run, its repository-root working directory and its `.githooks` target |
| `F-001-RQ-001` re-stated; `C-09` reversed | `4ce5183` | The five hook blobs re-recorded with index mode 100755, so the execute bit is committed with the code and provisioning no longer changes any mode |
| No requirement change | `4eff8f5`, `e6d16a0` | Project guide and technical specification added under `blitzy/documentation/`; documentation only, read by no code |
| No requirement change | `e77350b` | Merge commit that makes `41e6537`–`e6d16a0` reachable from `0112_01` |

Change control rule for future revisions: a commit that adds or renames a hook file, alters the artefact path or name, introduces a conditional or explicit exit into a hook body, changes the capture filter, or changes the mode the hooks are committed with changes the requirement set and requires a new row in the version table above. Nothing in the repository enforces this, because there is no test, no expected-output fixture and no automated comparison.

### 2.12.2 Assumptions

| ID | Assumption | Basis | Requirements that depend on it |
|---|---|---|---|
| `A-01` | The installed Git supports `core.hooksPath`, `core.fsmonitor` and the `reference-transaction` hook | No version floor is declared anywhere in the checkout | `F-001-RQ-002`, `F-001-RQ-003`, `F-002-RQ-002` |
| `A-02` | A POSIX shell and the utilities `env`, `cut`, `sort`, `chmod`, `pwd`, `basename` are present | Each appears in `setup.sh` or in the hook body | `F-001-RQ-005`, `F-003-RQ-001`–`F-003-RQ-003` |
| `A-03` | The clone is a working copy with a writable top level, not a bare repository | The artefact path comes from `git rev-parse --show-toplevel` | `F-004-RQ-002`, `F-005-RQ-001` |
| `A-04` | `setup.sh` runs from the work-tree top level | Both the `chmod` glob and the `$(pwd)`-derived fsmonitor path are relative to the caller | `F-001-RQ-001`, `F-001-RQ-003` |
| `A-05` | The invoking agent exports a meaningful set of variables | The hook samples `env` once and synthesises nothing | `F-003-RQ-001` |
| `A-06` | A captured value contains no newline | `cut -d= -f1` removes only the first field of each line, so a multi-line value leaves a continuation line in the artefact | `F-003-RQ-002` |
| `A-07` | The clone is not moved between provisioning and use | `core.fsmonitor` stores an absolute path | `F-001-RQ-003` |
| `A-08` | Artefacts are read, compared and deleted by a consumer outside this repository | No in-repository reader, assertion or cleanup exists; the readme restricts use | `F-004-RQ-003`, `F-006-RQ-002` |
| `A-09` | File modes behave POSIXly and the transport or checkout preserves the committed execute bit | The hooks are index mode 100755, so a clone starts executable; `setup.sh` line 2 repairs the bit only if a transport dropped it | `F-001-RQ-001` |
| `A-10` | Locale settings are stable enough for the intended comparison | The pipeline does not pin `LC_ALL` or `LC_COLLATE` | `F-003-RQ-003` |

### 2.12.3 Constraints

| ID | Constraint | Basis | Consequence for the requirement set |
|---|---|---|---|
| `C-01` | No dependency may be installed, and no network access may occur | `setup.sh` and the hook bodies invoke only POSIX utilities and Git | `F-001-RQ-005`, `F-005-RQ-003` |
| `C-02` | Only shell syntax valid under `#!/bin/sh` may be used | Shebang in all six scripts; no Bash construct appears | `F-001-RQ-005`, `F-005-RQ-001` |
| `C-03` | Only the five committed hook names are observable | `.githooks` contains exactly those five files | `F-002-RQ-002` |
| `C-04` | Only variable names may be persisted, never values | `cut -d= -f1` in the capture pipeline | `F-003-RQ-002` |
| `C-05` | Evidence is a latest-state file per hook; no history is retained in the clone | Single `>` redirection target | `F-004-RQ-003` |
| `C-06` | Provisioning must be idempotent and safe to repeat in every clone | `git config` single-value replace semantics | `F-001-RQ-004` |
| `C-07` | The fsmonitor wiring is bound to the clone's absolute path | `$(pwd)` at provisioning time | `F-001-RQ-003`, `A-07` |
| `C-08` | The non-intrusive guarantee holds only while the artefact target is writable | Hook status equals `sort`'s status; Git honours it for `reference-transaction` | `F-005-RQ-001` |
| `C-09` | Provisioning leaves the tracked tree clean, because the execute bit is committed rather than granted | The five hooks are index mode 100755, so line 2's `chmod` changes no mode and `git status --porcelain` stays empty | `F-001-RQ-001` |
| `C-10` | No artefact is deleted, ignored or rotated by the fixture | No `.gitignore`, no removal logic in any hook | `F-004-RQ-003` |
| `C-11` | No automated assertion exists; every requirement is verified manually | No tests, expected-output fixtures or comparison script in the checkout | All requirements in 2.11.1 |
| `C-12` | The repository must not be used for anything other than ticket AINF-3190 | `readme.md` line 4 | `F-006-RQ-002` |

## 2.13 Requirement Priority, Complexity and Verification Conventions

The rubric introduced in 2.1.1 packs two scales into one table. This sub-section restates each scale on its own so that a requirement's priority and its complexity can be read unambiguously, and records how each requirement is to be verified.

### 2.13.1 Priority Scale (MoSCoW)

| Value | Criterion applied | Requirements with this value |
|---|---|---|
| Must-Have | A tracked line implements it, and without that line the feature fails its acceptance criteria | 17 of 24 |
| Should-Have | Implemented, and its loss degrades evidence quality or diagnosability without preventing capture | 5 of 24 |
| Could-Have | Implemented as a by-product of the chosen design, stated only to make it testable | 2 of 24 |

### 2.13.2 Complexity Scale

| Value | Criterion applied | Requirements with this value |
|---|---|---|
| Low | One shell command or one literal Git configuration write; no branching, no run-time resolution | 22 of 24 |
| Medium | Behaviour depends on dispatch timing, dispatch multiplicity or run-time path resolution | 2 of 24 — `F-002-RQ-002`, `F-004-RQ-002`, and no others |
| High | Would require cooperating components or services; none exists in this repository | 0 of 24 |

### 2.13.3 Verification Method

No requirement has an automated check: the checkout contains no test file, no expected-output fixture and no comparison script, and the readme restricts the repository to ticket AINF-3190. Every acceptance criterion is therefore established by one of four methods, all of which were used while this section was written.

| Verification class | Method | Requirements covered |
|---|---|---|
| Static inspection | Read the six tracked scripts and the five-line readme, and confirm presence or absence of the cited construct | `F-001-RQ-002`, `F-001-RQ-003`, `F-001-RQ-005`, `F-002-RQ-003`, `F-002-RQ-004`, `F-003-RQ-004`, `F-005-RQ-003`, `F-005-RQ-004`, `F-006-RQ-001`, `F-006-RQ-002`, `F-006-RQ-003` |
| Provisioned-clone execution | Run `sh setup.sh` from the top level, then perform checkout, commit and merge and read the results | `F-001-RQ-001`, `F-001-RQ-004`, `F-002-RQ-001`, `F-002-RQ-002`, `F-004-RQ-001`–`F-004-RQ-003`, `F-005-RQ-001` |
| Text assertion on artefacts | `grep -c '='` must return 0, `sort -c` must succeed, and the artefact name set must equal the five hook names | `F-003-RQ-001`–`F-003-RQ-003`, `F-004-RQ-004` |
| Fault injection | Replace `git` with a failing stub, make the work-tree top level mode 0555, relocate a provisioned clone, and invoke `setup.sh` from a sub-directory | `F-005-RQ-002`, and the evidence for constraints `C-07`, `C-08`, `C-09` and assumption `A-04` |

The minimal reproducible check, in order: provision with `sh setup.sh` from the repository root; confirm `core.hooksPath`, `core.fsmonitor` and hook mode 0755, which the index already carries; create a branch, commit and merge while capturing standard error; confirm five `AINF3190-*.txt` files and the expected markers; confirm zero `=` characters and `sort -c` success in each file; then remove the artefacts, because nothing else does.

### 2.13.4 Requirement Set Distribution

The distribution below is authoritative; it corrects the per-value counts quoted in 2.13.1 and 2.13.2. Of the 24 requirements, exactly two are Medium complexity — `F-002-RQ-002` (entry-point coverage) and `F-004-RQ-002` (run-time top-level resolution) — and the remaining 22 are Low.

| Scale | Value | Count | Requirements |
|---|---|---|---|
| MoSCoW | Must-Have | 17 | All requirements not listed in the other two rows |
| MoSCoW | Should-Have | 5 | `F-001-RQ-005`, `F-002-RQ-004`, `F-003-RQ-004`, `F-005-RQ-002`, `F-006-RQ-003` |
| MoSCoW | Could-Have | 2 | `F-004-RQ-004`, `F-005-RQ-004` |
| Complexity | Low | 22 | — |
| Complexity | Medium | 2 | `F-002-RQ-002`, `F-004-RQ-002` |
| Complexity | High | 0 | None: no cooperating component or service exists in the repository |

Per feature, the totals are: `F-001` five requirements (4 Must, 1 Should), `F-002` four (3 Must, 1 Should), `F-003` four (3 Must, 1 Should), `F-004` four (3 Must, 1 Could), `F-005` four (2 Must, 1 Should, 1 Could), and `F-006` three (2 Must, 1 Should). These figures match the index in 2.8.7.

## 2.14 References

- `readme.md` — the fixture's intent record (5 lines, 218 bytes, blob `805cbab6903fcabb96bdf2b5206f51b0340a6b46`); establishes the ticket AINF-3190 subject, the single-purpose restriction behind `F-006`, the activation instruction behind `F-006-RQ-003`, and the `AINF3190-` prefix shared by every artefact and marker.
- `setup.sh` — the sole provisioning entry point (4 lines, 118 bytes, blob `8c771c899774324ce7289db1ed10587f3a3ce794`); establishes `F-001` in full: the idempotent `chmod +x` step, the relative `core.hooksPath`, the absolute `$(pwd)`-derived `core.fsmonitor`, the absence of error handling, and the dependence on the caller's working directory.
- `.githooks/` — the tracked hook directory activated by `core.hooksPath`; contains exactly the five probe scripts, which fixes the entry-point coverage requirement `F-002-RQ-002`, and all five are committed with index mode 100755, which is the basis of `F-001-RQ-001` and assumption `A-09`.
- `.githooks/fsmon` — the fsmonitor probe; establishes the index-refresh-only dispatch observed for `fsmon` and the `warning: Empty last update token.` that follows from writing nothing to standard output.
- `.githooks/post-checkout` — the probe dispatched on branch switches and checkouts.
- `.githooks/post-commit` — the probe dispatched after each commit.
- `.githooks/post-merge` — the probe dispatched after merges.
- `.githooks/reference-transaction` — the probe dispatched on every reference update, including its double invocation per update and its status being the one hook status Git honours.
- `.githooks/*` blob identity — all five files resolve to `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`, which establishes the "one body, five names" relationship in 2.9.3 and the `basename "$0"` attribution in `F-002-RQ-003` and `F-004-RQ-001`.
- `.git/config` — repository-local configuration written by `setup.sh`; establishes the two configuration keys, their values and the idempotency requirement `F-001-RQ-004`. As shipped it contains neither key, which shows provisioning has not been run in this checkout.
- `blitzy/documentation/Technical Specifications.md` and `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked Markdown records (index mode 100644); they carry no requirement and are read by no code, and their presence is why the checkout tracks nine paths rather than seven.
- Git history — `5f71619`, `a9012e1`, `b0f509d` for the three `setup.sh` revisions; `28ae237`, `8415b67`, `569ea4d`, `13f5622`, `4e0247c` for the five hook files; `8bb92c7` for `readme.md` and for the 1.0 requirement baseline; `41e6537` for the readme activation line and `4ce5183` for the hook index modes, which together define version 1.1 at `e77350b`; `4eff8f5`, `e6d16a0` for the two documentation records and `e77350b` for the merge that makes all four reachable from `0112_01`. No tags exist, so a commit identifier is the only version of record, and `e77350b` is that version.
- `git ls-files -s` index of the checkout — establishes the stored modes of the nine tracked paths: 100755 for the five hooks, 100644 for `setup.sh`, `readme.md` and the two documentation records. This is the basis of assumption `A-09` and of constraint `C-09`, which records that provisioning leaves the tracked tree clean.
- No external web sources were consulted; every statement in this section derives from the nine tracked paths, the repository's Git metadata, and executions performed in provisioned scratch clones of this checkout.

# 3. Technology Stack

## 3.1 Stack Overview and Selection Criteria

The repository implements a four-layer stack, and every layer is inherited from the host rather than declared by the project. There is no manifest, no version file and no dependency declaration anywhere in the nine tracked paths — the seven fixture paths plus the two `blitzy/documentation/` Markdown records; the stack is therefore defined entirely by what the scripts invoke and what Git does when it runs them. Of those nine paths, six are POSIX shell scripts (`setup.sh` and the five probes) and three are Markdown documents. Versions in the table below were read from the host that executed the verification described in 1.2.2 and 3.8.

| Layer | Component | Verified version | Used by | Role in the system |
|---|---|---|---|---|
| Language and runtime | POSIX shell, `#!/bin/sh` (resolves to dash on the verified host) | dash 0.5.12-6ubuntu5+sec1 | `setup.sh` and all five hooks | Executes the provisioning logic and every probe body |
| Platform and framework | Git | 2.43.0-1ubuntu7.4 | `git config` (×2 in `setup.sh`), `git rev-parse --show-toplevel` (in each hook), hook and fsmonitor dispatch | Supplies the hook dispatch framework, the repository-local configuration store, and work-tree path resolution |
| Utility tier | GNU coreutils | 9.4-3ubuntu6.3 | `chmod`, `basename`, `env`, `cut`, `sort` (`pwd` is a shell builtin here) | Mode confirmation, hook-name derivation, environment read, field cut, deterministic ordering |
| Documentation | Markdown (plain text, never parsed by code) | not applicable | `readme.md`, `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` | `readme.md` declares the ticket intent, the use restriction and the activation step; the two documentation records restate the fixture for its readers and are read by no code |

**Selection criteria.** Five constraints, each traceable to a repository fact, decided the stack; nothing outside them was admitted.

| Criterion | Evidence that forced it | What it excludes |
|---|---|---|
| Zero installation at run time | `readme.md` restricts the repository to ticket AINF-3190 and 1.3.1 states "No external dependencies ... nothing may be installed or downloaded at run time" | Package managers, interpreters that are not part of a base POSIX host, vendored libraries |
| Run in-band with Git's own dispatch | The probe's purpose is to observe the environment in which Git invokes hook code, so the code must be invoked by Git itself through `core.hooksPath` and `core.fsmonitor` | Wrappers, daemons, sidecar agents, re-executed interpreters |
| POSIX-only portability | Every script carries `#!/bin/sh` and uses no construct outside the POSIX subset (see 3.2) | Bash-only syntax, Node/Python/Perl runtimes, platform-specific launchers |
| No build or artefact stage | The tracked scripts are executed verbatim; `setup.sh` only confirms modes and writes configuration | Compilers, transpilers, bundlers, container builds |
| Observational neutrality | The only read is `env` in the hook body; the only writes are one file per hook and two configuration keys | Anything that would change the environment under measurement, such as an installed agent or an injected `LD_PRELOAD` |

**Default stack not adopted.** The reference stack supplied with this task describes a networked application: cloud infrastructure, containers, a Python web service, an identity provider, a document database, an AI framework and three client platforms. None of those components has a counterpart in this repository, and each omission is evidenced by an absence recorded in 1.3.2 rather than by a preference.

| Default component | Status | Evidence-based reason |
|---|---|---|
| AWS (cloud platform) | Not used | Nothing is hosted; the system's entire I/O is one text file per hook plus two `.git/config` keys, and no tracked file names any cloud API, SDK or endpoint |
| Docker (containerization) | Not used | The fixture must observe the environment of the job that runs Git; measuring inside a purpose-built image would describe the image instead. No `Dockerfile`, `docker-compose*` or registry reference exists |
| Terraform (infrastructure as code) | Not used | No infrastructure is provisioned; the only state written is repository-local Git configuration |
| GitHub Actions (CI/CD) | Not used | No pipeline exists and nothing invokes `setup.sh` automatically; the 14-commit history contains no workflow file and no deleted path |
| Python, Flask (backend) | Not used | There is no application, no HTTP surface and no process that outlives a Git invocation; the language actually present is POSIX shell |
| Auth0 (authentication) | Not used | No identity flow exists; the clone's `credential.helper` is empty and `credential.interactive=false`, so no credential is ever requested or stored by the fixture |
| MongoDB (database) | Not used | Persistence is a plain-text file written by shell redirection (3.6), with no driver, schema or query layer in the tree |
| Langchain (AI framework) | Not used | No model, embedding or external inference call appears in any tracked file |
| React + TypeScript, TailwindCSS | Not used | No front end, no build toolchain, no stylesheet; the three tracked Markdown files are prose, and none of them is an interface asset or a build input |
| React-Native, Swift, Kotlin, Objective-C, Electron | Not used | No client application and no platform-specific launcher; a native Windows shell is explicitly out of scope in 1.3.2 because activation depends on a POSIX shebang and `chmod` semantics |

**Where the stack is pinned — and where it is not.** The only pinning is prose: 1.3.1 requires "modern Git with the reference-transaction hook", and 2.10.1 requires a Git build supporting `core.hooksPath` and `core.fsmonitor`. Because no manifest exists, the effective versions of Git, coreutils and the shell are whatever the executing host provides; 3.3 and 3.4 record which Git capabilities actually gate the system and what degrades when one is missing.

## 3.2 Programming Languages

**Languages by component.** One programming language is present. Six of the nine tracked paths are POSIX shell scripts; the remaining three are Markdown documents that no code reads.

| Component | Files | Language | Interpreter | Index mode | How it is invoked |
|---|---|---|---|---|---|
| Provisioning bootstrap | `setup.sh` | POSIX shell (`#!/bin/sh`) | `/bin/sh` → dash | 100644 | Explicitly, as `sh setup.sh`, because the file is not executable as stored |
| Probe hooks | `.githooks/fsmon`, `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge`, `.githooks/reference-transaction` | POSIX shell (`#!/bin/sh`), all five byte-identical at blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f` | `/bin/sh` → dash | 100755 as committed on every clone | By Git, as executables, once `core.hooksPath` and `core.fsmonitor` are in place; `setup.sh` line 2 restores the bit only if a transport dropped it |
| Intent documentation | `readme.md` | Markdown (plain text) | None | 100644 | Never executed; not referenced by any script |
| Technical specification record | `blitzy/documentation/Technical Specifications.md` | Markdown (plain text) | None | 100644 | Never executed; a prose description of the fixture |
| Project guide record | `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` | Markdown (plain text) | None | 100644 | Never executed; a prose record of project status and remaining human tasks |

No compiled language, no JavaScript/TypeScript, no Python, and no data-format file (JSON, YAML, TOML, INI) exists anywhere in the tree; the extension census of the whole checkout is five extensionless scripts, one `.sh`, and three `.md` files.

**Interpreter evidence and constraints.** `/bin/sh` is a symlink to dash 0.5.12-6ubuntu5+sec1 on the verified host, and bash 5.2.21-2ubuntu4 is installed but unreachable through these scripts because every shebang names `/bin/sh`. Because that path is a POSIX-mandated shell rather than a specific implementation, the dialect in force is the POSIX subset: the same six files run under dash, bash invoked as `sh`, or any conforming shell. The host, not the repository, selects the implementation, which is why the scripts may never use a bashism.

| Posix construct used | Location | Purpose | Constraint it imposes on future edits |
|---|---|---|---|
| Command substitution `$(...)` | `setup.sh` line 4 (`$(pwd)`); hook lines 2–3 (`$(basename "$0")`, `$(git rev-parse --show-toplevel)`) | Build the absolute fsmonitor path; derive hook identity; resolve the artefact directory | Nesting and quoting must stay valid under POSIX rules; no `$(...)` may contain an unquoted path with spaces |
| Pipeline with three stages | Hook line 3: `env \| cut -d= -f1 \| sort` | Read the environment, cut at the first `=`, order the result | The script's exit status is the status of `sort`, so the pipeline's last stage governs whether Git sees a failure |
| Truncating redirection `>` and `>&2` | Hook line 3 (file) and line 2 (standard error) | Write the artefact and the dispatch marker on separate streams | Writes replace, never append, so no history exists per clone (3.6); the artefact is created or truncated before the pipeline runs |
| Positional parameter `$0` | Hook lines 2–3 via `basename "$0"` | Identify the hook that fired | A renamed hook silently renames both its marker and its artefact |
| Pathname expansion (globbing) | `setup.sh` line 2: `chmod +x .githooks/*` | Confirm the executable bit on every committed hook, repairing it if it was lost | The glob is resolved against the caller's working directory, the root cause of the sub-directory failure recorded in 1.2.1 and verified in 3.7 |

**Deliberately absent language features.** No function is defined, no loop, no conditional, no `set -e`, no `exit`, no array, no `local`, no `[[ ]]`, and nothing is sourced from another file. The consequence is compositional rather than stylistic: because the language has no module mechanism, shared behaviour is expressed by keeping the five hook files byte-identical (one Git blob), and identity is carried only by the file name. It also fixes the failure semantics described in 2.10.5 — a hook cannot reject a Git operation except by the incidental exit status of its final pipeline stage.

**Two environment sensitivities implied by the language choice.** `sort` orders according to the inherited locale because nothing pins `LC_ALL`, so the artefact's line order is deterministic only for a fixed environment (2.10.3). `echo` in POSIX leaves backslash handling implementation-defined; the marker text contains no backslash, so the builtin and the external `/usr/bin/echo` agree on the output observed in the verification runs.

## 3.3 Frameworks & Libraries

**Git is the only framework, and the choice is not discretionary.** The property under test is the environment Git hands to hook code, so the framework must be the Git binary that runs in the job — a wrapper, daemon or alternate VCS could not observe the same dispatch. Git supplies four services the repository depends on; no library is linked, imported or vendored.

| Git service | Consumed at | Evidence |
|---|---|---|
| Hook dispatch (client-side entry points plus the fsmonitor slot) | `.githooks/*` | Markers observed for `fsmon`, `reference-transaction` (twice), `post-commit` during a single commit; `post-checkout` and `post-merge` documented in 1.2.2 |
| Repository-local configuration store | `setup.sh` lines 3–4 | `core.hooksPath=.githooks` and an absolute `core.fsmonitor` written to `.git/config` and read back with `git config --get` |
| Work-tree path resolution | Hook line 3 (`git rev-parse --show-toplevel`) | Artefacts land at the top level of whichever work tree dispatched the hook |
| Version-control substrate for the probes themselves | All tracked files | The five hooks are tracked at blob `acac0be9`, so review and distribution use Git rather than a package registry |

**Verified version and recognised capability surface.** The installed build is Git 2.43.0-1ubuntu7.4. `git help --config` on that build lists `core.hooksPath`, `core.fsmonitor` and `core.fsmonitorHookVersion`, and the binary provides `git hook run [--ignore-missing] [--to-stdin=<path>] <hook-name> [-- <hook-args>]`. Every Git feature the repository relies on is therefore present in the verified baseline.

| Git capability relied on | Where the repository depends on it | Observed behaviour on 2.43.0 | Effect if the capability is absent |
|---|---|---|---|
| `core.hooksPath` | `setup.sh` line 3 | `.githooks` accepted as a relative path; the tracked hooks executed, since the index already carries their execute bit | Git keeps looking only in `.git/hooks`, no hook fires, no evidence is produced |
| `core.fsmonitor` in its program-path form | `setup.sh` line 4 | `.githooks/fsmon` executed on every Git command that consults the monitor; marker printed; Git emits `warning: Empty last update token.` | The fsmonitor entry point never fires and `AINF3190-fsmon.txt` never appears |
| Boolean forms of `core.fsmonitor` | Not relied on — a compatibility hazard | `-c core.fsmonitor=false` and `-c core.fsmonitor=true` both suppressed the `fsmon` marker | Confirms the repository's absolute path, not a boolean, is what invokes the script |
| `post-checkout`, `post-commit`, `post-merge` dispatch | The corresponding hook files | Marker emitted per matching operation (1.2.2) | Those names become inert |
| `reference-transaction` hook | `.githooks/reference-transaction` | Dispatched twice per reference update (`prepared` and `committed` phases), collapsing to one artefact by overwrite | The reference-update probe is lost; upstream added this hook in Git 2.28, which is later than the `post-*` hooks the other files use |
| `git rev-parse --show-toplevel` | Hook line 3 | Returns the work-tree root used to build the artefact path | Outside a work tree the substitution is empty and the target collapses to `/AINF3190-<hook>.txt`, as recorded in 2.10.4 |
| Repository-local `git config` write | `setup.sh` lines 3–4 | Both keys present exactly once after repeated runs | A locked or read-only `.git/config` defeats provisioning while `setup.sh` still exits 0 |

**Compatibility requirements.** These are the conditions under which the framework contract holds; each was exercised rather than assumed.

- **A work tree, not a bare repository.** The artefact path comes from `git rev-parse --show-toplevel`; a bare repository has no top level to write to (1.3.1).
- **A Git build carrying all five hook names plus the fsmonitor slot.** A build missing `reference-transaction` or external-fsmonitor support runs successfully while producing a strict subset of the evidence, so the shortfall is silent.
- **Committed execute bits honoured by the transport.** The five hooks are index mode 100755, so `chmod +x` on line 2 changes no mode and provisioning leaves `git status --porcelain` empty — 2.10.1 and constraint `C-09` record that clean-tree result. With `core.filemode = true` (present in the clone's `.git/config`) a checkout likewise restores 0755 rather than 0644; only a transport that discards the bit, such as archive extraction or a Windows checkout, makes line 2 load-bearing.
- **`core.fsmonitorHookVersion` left unset.** The variable exists in 2.43.0 but the repository never writes it; because `fsmon` ignores its standard input and writes nothing to standard output, both query formats are tolerated — at the cost of the `Empty last update token.` warning on every consult (1.2.1).
- **The program-path form of `core.fsmonitor` must persist.** A future Git release that resolved the value only as a boolean would stop invoking the script, so the absolute path written by `setup.sh` is a compatibility constraint rather than an implementation detail.
- **Git on `PATH` for both phases.** `setup.sh` shells out to `git config`, and each hook shells out to `git rev-parse`, so an interactive shell or job step that omits Git from `PATH` fails at configuration time or at capture time respectively.

**Supporting libraries.** The POSIX shell has no library system, so the supporting tier is the host's utility programs rather than code libraries. Each is a separately executed process, which is also why the per-dispatch cost in 2.10.5 is expressed in process counts.

| Utility | Owning package (verified) | Function in the stack | Invoked at |
|---|---|---|---|
| `chmod` | `coreutils` 9.4-3ubuntu6.3 | Confirms the committed mode 0755 on the five hooks and restores it only when a transport dropped it | `setup.sh` line 2 |
| `basename` | `coreutils` | Derives hook identity from `$0` | Hook lines 2 and 3 (twice per dispatch) |
| `env` | `coreutils` | Emits the inherited environment | Hook line 3 |
| `cut` | `coreutils` | Keeps the field before the first `=` | Hook line 3 |
| `sort` | `coreutils` | Orders the identifier list and supplies the script's exit status | Hook line 3 |
| `pwd` | Shell builtin in dash, `/usr/bin/pwd` in `coreutils` | Supplies the fsmonitor path prefix | `setup.sh` line 4, via `$(pwd)` |
| `echo` | Shell builtin in dash | Writes the dispatch marker to standard error | Hook line 2 |

## 3.4 Open Source Dependencies

**Declared dependencies: none.** There is no `package.json`, lockfile, `requirements.txt`, `pyproject.toml`, `Gemfile`, `go.mod`, `Cargo.toml`, `pom.xml`, `build.gradle`, `Makefile` or any other manifest in the checkout, and the 14-commit history has never contained one — nine paths have been created in total: `.githooks/{fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction}`, `readme.md`, `setup.sh`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` and `blitzy/documentation/Technical Specifications.md`, and no path was ever deleted. The registry inventory is therefore empty; the distribution channel for the probe code is the Git repository itself, and the only third-party components are the host packages the scripts invoke.

| Open-source component | Kind | Verified version | Registry or provider | Declared in repository | Constraint it must satisfy |
|---|---|---|---|---|---|
| Git | Version-control system *and* the hook/configuration framework | 2.43.0-1ubuntu7.4 (Debian package `git`) | Operating-system package repository (Ubuntu/Debian `apt`) | No | Must support `core.hooksPath`, the program-path form of `core.fsmonitor`, the `post-checkout` / `post-commit` / `post-merge` / `reference-transaction` hooks, and `rev-parse --show-toplevel` |
| GNU coreutils | POSIX utility suite (`chmod`, `basename`, `env`, `cut`, `sort`) | 9.4-3ubuntu6.3 | Operating-system package repository | No | `cut -d= -f1`, `sort`, `basename` and `env` semantics as specified by POSIX; no GNU-only flags are used |
| dash | The `/bin/sh` implementation reached through the shebang | 0.5.12-6ubuntu5+sec1 | Operating-system package repository | No | Must implement the POSIX shell subset listed in 3.2 |
| bash | Alternative shell present on the host but never reached, because no shebang names it | 5.2.21-2ubuntu4 | Operating-system package repository | No | Would remain compatible if a host pointed `/bin/sh` at bash, since the scripts use no bashism |

**How far the versions can be pinned.** Nothing in the repository constrains a version at install time; every version above is what the verifying host happened to provide. The consequence is that the same checkout exercised on an older or newer toolchain can behave differently without any repository change, and the difference is silent rather than announced. 1.3.1 and 2.10.1 state the requirement in prose only ("modern Git"), so the following table separates what the checkout proves from what is upstream guidance.

| Capability | Minimum Git release | Basis |
|---|---|---|
| `core.hooksPath` | Upstream introduction of the key | Documented by the Git project; not verifiable from this checkout — the installed 2.43.0 accepts it |
| `core.fsmonitor` as an external program path, with a boolean form recognised in later releases | Upstream introduction, then redefinition | Documented by the Git project; 2.43.0 accepts both forms, and only the path form reaches `.githooks/fsmon` (verified) |
| `reference-transaction` hook | 2.28 | Documented by the Git project; 2.43.0 dispatches it twice per reference update (verified) |

**Supply-chain and licensing posture.** All executable code that the probe runs is in the repository — five 148-byte hooks and a four-line `setup.sh` — and nothing is downloaded, generated or fetched at run time, so the fixture adds no download surface of its own. The exposure it does carry is inverted: the host toolchain (Git, coreutils, the shell) is what executes tracked content, which is precisely the risk recorded in 2.10.5, where anyone able to commit to the branch can change what every subsequent Git command runs. The only additions after the initial seven fixture paths are the two `blitzy/documentation/` Markdown records, which are prose and carry no executable content. No third-party source is copied into the tree, and no `LICENSE` file exists among the nine tracked paths, so the terms under which this code may be reused are unspecified in-repository and bounded only by the restriction stated in `readme.md`.

## 3.5 Third-Party Services

**No third-party service is used at run time.** A scan of the seven fixture paths — `setup.sh`, the five hooks and `readme.md` — for HTTP(S) URLs, `curl`, `wget`, API keys, tokens, authentication terms, cloud-provider names, database names, `ssh`, sockets, webhooks and monitoring products returned no match, and the only absolute paths in those files are the six `#!/bin/sh` shebangs. The two further tracked Markdown records under `blitzy/documentation/` are deliberately outside that scan: they are prose descriptions of the fixture and do contain such vocabulary (repository URLs, platform names and ticket references), but no code reads them, so they cannot introduce a service dependency. The fixture's entire behaviour is local: it reads the environment it inherits, writes one text file per hook, and mutates two repository-local configuration keys.

| Service category | Used | Evidence of absence |
|---|---|---|
| External APIs / REST or GraphQL endpoints | No | No URL, hostname, port or HTTP client appears in any of the seven fixture paths; no fixture path reads a network stream |
| Authentication or identity provider (Auth0 or equivalent) | No | The clone's `.git/config` sets an empty `credential.helper`, `credential.interactive=false` and `core.askpass=echo`, so no credential prompt or helper is consulted; the scripts record variable *names* only, so no credential value is ever captured |
| Monitoring, APM or telemetry (Datadog, Sentry or equivalent) | No | The only observability is the `AINF3190 HOOK <name> ran` marker on standard error (2.10.2) and the local artefact files (3.6); nothing is shipped anywhere |
| Cloud services (AWS, GCP, Azure, object storage, managed queues) | No | No SDK, credentials file, environment contract or endpoint is referenced in any fixture path; the fixture would function on an offline host |
| Message broker, cache service or scheduled job runner | No | Nothing is asynchronous; every hook body runs and exits inside the Git command that dispatched it |
| Software-as-a-service integrations (issue trackers, chat, artifact stores) | No | The ticket identifier `AINF3190` is a hard-coded literal in file text and output, never a network call (2.10.2, 2.10.6) |

**The one external relationship, and its boundary.** The clone's `.git/config` records `remote.origin.url = https://github.com/lakshya-blitzy/AINF-3190.git` with `branch.main.remote = origin`. That link exists to distribute and back up the repository — clone, fetch and push are actions taken by a person or job, not by the fixture — and the probe code itself never contacts the remote. Section 1.3.2 records the corresponding exclusion: logging, metrics, telemetry pipelines and secret managers are all out of scope by design.

**Integration requirements arising from this.** Because there is no service endpoint, no credentials and no telemetry, adoption requires no account, key, endpoint configuration or egress allowance. The reverse is also true: the stack offers no external signal, so any monitoring, aggregation or alerting that a job needs around these probes must be supplied outside this repository, reading the artefacts or the job log (1.3.2, "Future phase considerations").

## 3.6 Databases & Storage

**No database, cache or storage service.** There is no DBMS, embedded database, key-value store, message queue or object store: no driver, connection string, schema or dependency for one exists in the tree, and the only persistence the code performs is a shell redirection to a file inside the working copy. The complete storage model is three artefacts.

| Store | Location | Format | Written by | Lifetime |
|---|---|---|---|---|
| Hook evidence artefact | `<work-tree top>/AINF3190-<hook name>.txt`, resolved at run time from `git rev-parse --show-toplevel` | Plain text, LF-terminated lines, one environment-variable name per line, sorted, no header, no delimiter beyond the line break | Hook line 3 (`env | cut -d= -f1 | sort > …`) | Truncated and rewritten on every dispatch of that hook; untracked and never removed or rotated |
| Repository-local configuration | `.git/config` keys `core.hooksPath` and `core.fsmonitor` | Git configuration syntax, one entry per key | `setup.sh` lines 3–4 | Persists for the life of the clone; relocated clones retain a stale absolute fsmonitor path (3.7) |
| Dispatch diagnostic | Standard error of the Git command | Single line: `AINF3190 HOOK <hook name> ran` | Hook line 2 (`>&2`) | Transient — survives only as long as the capturing terminal or job log |

**Content and size.** Each artefact holds identifier text only; `cut -d= -f1` discards everything from the first `=` onward, which is the control that keeps variable values off disk (2.10.3). Observed files measured 308–350 bytes over 23–26 lines for a shell started in the verified host, and size grows linearly with the number of exported variables, with no cap or truncation. One documented edge case escapes the name-only guarantee: a value containing a newline leaves its continuation text on a line of its own, where `cut` cannot distinguish it from a name (2.10.3). Line order follows the inherited locale, because nothing pins `LC_ALL`.

**Write semantics and their consequences.** The redirection is a single truncating `>` with no temporary file, no `fsync` and no rename, so a reader that races a dispatch can observe a truncated or partially written file, and a failing pipeline stage leaves the artefact empty rather than holding the previous content. The target is resolved at run time, which makes the store work-tree-dependent: outside a work tree the substitution is empty and the path collapses to `/AINF3190-<hook name>.txt` at the filesystem root, as recorded in 2.10.4.

**No caching layer, and one occupied cache slot.** `setup.sh` assigns Git's fsmonitor slot to `.githooks/fsmon`, but the script writes nothing to standard output and ignores its input, so it implements none of the fsmonitor protocol. The practical effect is the opposite of caching: Git warns `Empty last update token.` on every consult (1.2.1) and gains no index-acceleration benefit (2.10.5). The slot is being used as a dispatch trigger, not as a cache.

**Retention, capacity and exposure.** Per clone the store is bounded at five files of environment-sized text, and because no `.gitignore` exists anywhere and no hook deletes anything, those files persist after the exercise, appear as `??` entries in `git status`, and can be committed — 2.10.4 records `git add -A` staging `AINF3190-fsmon.txt`. Files are created mode 0644, so on a shared host their identifier lists are readable by any local user, and nothing redacts or truncates them. Cleanup is manual and out of repository (1.3.2). No backup, replication, replication lag, durability target or recovery procedure applies, because no durable store is claimed: every artefact is a last-known-state scratch file whose value ends when it is read.

## 3.7 Development & Deployment

**Development toolchain.** Nothing needs installing to work on this repository: the source files are five 148-byte shell scripts and a four-line provisioning script, and the only tools the edit-run-inspect loop requires are the ones the system already depends on.

| Activity | Tooling present | Evidence |
|---|---|---|
| Authoring | Any text editor; no formatter, linter or editor configuration exists in the tree | The checkout contains no `.editorconfig`, no lint configuration and no dotfile of any kind besides `.githooks` |
| Running | `sh setup.sh` followed by an ordinary Git command | `setup.sh` is stored 0644, so it is invoked through `sh` rather than executed directly |
| Verifying | Reading the `AINF3190-*.txt` artefacts and the markers on standard error | No test runner, expected-output fixture or comparison script exists (1.3.2); Git 2.43.0's `git hook run` could invoke a hook directly but the repository does not use it |
| Debugging | Standard-error markers, artefact contents, and `git config --get` readback | 2.10.2 and 2.10.4 |

**Build system: none, by construction.** Nothing is compiled, bundled or packaged. The only transformation applied to the checkout is the mode confirmation and the two configuration writes performed by `setup.sh`, executed in the order below. Step 1 is idempotent: the five hooks are committed mode 100755, so the `chmod` changes nothing on a clone that preserved the bit, and it is the two configuration writes of steps 2–3 that gate dispatch.

| Step | Command | Effect | Prerequisite |
|---|---|---|---|
| 1 | `chmod +x .githooks/*` | No mode change on a normal clone — all five hooks are already 0755 from the index; the line restores the bit only if a transport (archive extraction, Windows checkout, `core.fileMode=false`) dropped it | Working directory is the work-tree root; write permission on the hook files |
| 2 | `git config core.hooksPath .githooks` | Git resolves hook lookups against the tracked directory (relative path) | Write access to `.git/config` |
| 3 | `git config core.fsmonitor "$(pwd)/.githooks/fsmon"` | Git invokes `fsmon` as an external program from an absolute path captured now | Write access to `.git/config`; the path must remain valid for the clone's lifetime |

**Provisioning characteristics, verified.** Three child processes run per invocation (`chmod`, the `pwd` substitution and two `git config` calls, with no loop), and the script is idempotent: two consecutive runs leave exactly one `core.hooksPath` entry (`.githooks`), exactly one `core.fsmonitor` entry, and an unmodified tracked tree, because the execute bit is committed rather than granted. There is no validation step, no argument parsing, no `set -e` and no error handling, so the exit status alone does not prove success.

| Failure mode | Observed result | Consequence for a deployment |
|---|---|---|
| Invoked from a sub-directory | Exit status 0; `chmod: cannot access '.githooks/*'` on standard error; `core.fsmonitor` becomes a path under the sub-directory that does not exist, while the hooks keep their committed 0755 mode | Automation must change to the work-tree root first and must check the resulting configuration and the `chmod` diagnostic, not the exit code |
| Provisioned clone relocated or renamed | `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` on every Git command | Either re-run `setup.sh` after any move, or treat the clone path as immutable |
| `core.filemode = true` (present here) | No effect from provisioning: the modes are already 0755 in the index, so `git status --porcelain` stays empty and no mode-change commit is needed | A clean-tree gate can be enforced across provisioning (2.10.1, `C-09`) |
| Committed bit lost in transit (archive extraction, Windows checkout, `core.fileMode=false`) | Git skips the hooks with `hint: ... ignored because it's not set as executable` until `setup.sh` line 2 restores the bit | The provisioning step is the repair; skipping it leaves the clone silent |
| Artefact target not writable | `reference-transaction` aborts the reference update (`fatal: ref updates aborted by hook`, exit 128), while a failing `post-*` hook does not block | The one scenario in which the observer blocks a Git operation (2.10.5) |
| `git` absent from `PATH` | Configuration or capture step fails outright; there is no fallback path | Git must be resolvable in the environment where hooks run |

**Deployment and enablement model.** The repository *is* the deliverable: it is distributed by `git clone` (no package, image, binary or version artefact exists), and enablement is a manual per-clone step that no automation triggers — `readme.md` line 5 documents it, but no CI definition and no hook executes `setup.sh` (1.2.1, 1.3.2). Each clone therefore lives in one of two states: unprovisioned, producing no evidence at all even though its hooks are executable, or provisioned, producing up to five artefacts.

**Containerization.** None exists: there is no `Dockerfile`, `docker-compose` file, registry reference or image definition in the tree or in the 14-commit history. The stack does not require one either — three host packages cover it — and any image adopted for automation must supply the prerequisites below, must run `setup.sh` from the work-tree root, and must carry the hooks' 0755 mode through the build context (or rely on line 2 to restore it), because the absolute fsmonitor path is captured at setup time and survives only while the path is stable.

**CI/CD requirements.** No pipeline definition exists, so these are the obligations an adopting job inherits rather than repository features: provide a POSIX `/bin/sh` with Git and GNU coreutils on `PATH`; run `sh setup.sh` once from the work-tree root after checkout, as `readme.md` line 5 instructs; avoid relocating the workspace afterwards; capture standard error so the dispatch markers survive; and copy the artefacts out before the next dispatch of the same hook, since each dispatch overwrites them. Provisioning adds no working-tree change, so a clean-tree gate can remain in force across it.

| Host prerequisite | Requirement | Verified host value | Failure symptom if unmet |
|---|---|---|---|
| Shell | A POSIX `/bin/sh` implementing the constructs in 3.2 | dash 0.5.12-6ubuntu5+sec1 | Scripts fail or behave differently under a non-conforming shell |
| Git | A build supporting `core.hooksPath`, external `core.fsmonitor` and `reference-transaction` (3.4) | 2.43.0-1ubuntu7.4 | A silent subset of probes, or no probes at all |
| Coreutils | `chmod`, `basename`, `env`, `cut`, `sort` on `PATH` | GNU coreutils 9.4-3ubuntu6.3 | Hooks fail at capture or setup fails at `chmod` |
| Filesystem | A work tree with a writable top level, a writable `.git/config`, POSIX mode semantics and a transport that preserves the committed execute bit | `core.filemode = true` | No artefacts, or provisioning that reports success without taking effect |
| Platform | A POSIX-like host; native Windows `cmd`/PowerShell shells are out of scope (1.3.2) | Linux | Activation depends on a shebang and `chmod`, which those shells do not provide |

## 3.8 Integration Requirements and Version Compatibility

**Component integration.** The stack has four components and seven contracts between them; nothing else participates. The diagram shows which component invokes which, and on what contract.

```mermaid
flowchart TD
    subgraph HostToolchain["Host toolchain"]
        SH["/bin/sh (dash 0.5.12)"]
        GIT["git 2.43.0"]
        CU["GNU coreutils 9.4"]
    end
    subgraph TrackedFiles["Tracked files (7)"]
        SETUP["setup.sh"]
        HOOKS[".githooks - 5 POSIX sh probes"]
        README["readme.md"]
    end
    subgraph EmittedState["Emitted state"]
        CFG[".git/config: core.hooksPath, core.fsmonitor"]
        ART["AINF3190-hook.txt at work-tree top"]
        MARK["stderr marker"]
    end
    OPERATOR["Operator or job"]
    OPERATOR -->|"sh setup.sh from work-tree root"| SETUP
    SETUP -->|"chmod, pwd"| CU
    SETUP -->|"git config, twice"| GIT
    SETUP -->|"writes two keys"| CFG
    CFG -->|"routes hook and fsmonitor lookup"| GIT
    GIT -->|"executes hook through shebang"| HOOKS
    HOOKS -->|"needs POSIX interpreter"| SH
    HOOKS -->|"env, cut, sort, basename"| CU
    HOOKS -->|"rev-parse --show-toplevel"| GIT
    HOOKS -->|"writes identifier list"| ART
    HOOKS -->|"writes dispatch marker"| MARK
    README -->|"declares intent and restriction"| OPERATOR
```

| Contract | Provider | Consumer | Verified behaviour | Requirement on the provider |
|---|---|---|---|---|
| Hook-path routing | Git (`core.hooksPath`) | The five hooks | `.githooks`, stored relative, resolved against the work tree | Work tree, not bare repository |
| Fsmonitor program invocation | Git (`core.fsmonitor`) | `.githooks/fsmon` | Script executed on each consult; standard input ignored; no standard output, so Git warns `Empty last update token.` | The value must be a program path, not a boolean |
| Environment read | Shell and `env` | Hook line 3 | Inherited environment reduced to names | The invoking job must export the variables it wants observed |
| Path resolution | Git (`rev-parse --show-toplevel`) | Hook line 3 | Work-tree root returned | Work tree present at dispatch time |
| Exit-status contract | Hook body (final stage `sort`) | Git | Honoured by `reference-transaction`; ignored by `post-*` | The final pipeline stage must not fail for the non-intrusive guarantee to hold (2.10.5) |
| Configuration write | `setup.sh` | `.git/config` | One entry per key, stable across repeated runs | Write access to `.git/config` and to the hook files |
| Artefact consumption | Hook | Reader outside this repository | Sorted identifier names, single truncating write | Read before that hook's next dispatch, which overwrites the file |

**Version compatibility matrix.** The verified baseline is the only combination exercised; 3.4 records which of these figures come from the checkout and which are upstream guidance.

| Layer | Verified baseline | Minimum the system needs | Behaviour below the minimum |
|---|---|---|---|
| Git | 2.43.0-1ubuntu7.4 | `core.hooksPath` (upstream 2.9), program-path `core.fsmonitor` (upstream 2.16), `reference-transaction` hook (upstream 2.28) | A build without `reference-transaction` loses one probe silently; without external fsmonitor it loses `fsmon`; without `core.hooksPath` it produces no evidence at all — every case still exits 0 |
| POSIX shell | dash 0.5.12-6ubuntu5+sec1 | Any conforming `/bin/sh`; bash 5.2.21-2ubuntu4 is present but unreached | A shell lacking the POSIX constructs in 3.2 breaks provisioning and capture |
| GNU coreutils | 9.4-3ubuntu6.3 | POSIX-conforming `chmod`, `basename`, `env`, `cut`, `sort`; no GNU-only option is used | Untested on non-GNU implementations: only GNU coreutils was exercised on this host |
| Documentation | Markdown, unused by code | None | No effect |

**Direction of integration risk.** Two upgrade paths deserve attention because they would change behaviour without any change to the repository. First, `core.fsmonitor` has acquired boolean semantics in later Git releases: because `-c core.fsmonitor=true` and `-c core.fsmonitor=false` both suppressed the `fsmon` marker on the verified build, a value that stopped being interpreted as a program path would silently retire the fsmonitor probe while leaving the other four working. Second, any Git release that changes how the fsmonitor program is invoked (the query format selected by `core.fsmonitorHookVersion`, which the repository leaves unset) does not break the script — it ignores its input — but the `Empty last update token.` warning is the visible symptom that the slot is occupied by a non-implementing program (1.2.1, 2.10.5).

**Integration requirements for adoption.** A host satisfies the stack with four things: a POSIX `/bin/sh`, a Git build carrying the three gated capabilities, GNU coreutils on `PATH`, and a writable work tree whose path will not change after provisioning. Nothing else is needed — no image, no package install step, no credential, endpoint, network route or environment variable of the system's own.

## 3.9 References

- `setup.sh` - the entire provisioning surface: `chmod +x .githooks/*`, `core.hooksPath = .githooks`, `core.fsmonitor = $(pwd)/.githooks/fsmon`; establishes the three provisioning steps, their ordering, the two configuration keys and the absence of error handling (3.1, 3.3, 3.7)
- `.githooks/fsmon` - probe body and the fsmonitor target; establishes the `#!/bin/sh` dialect, the identifier-capture pipeline, the standard-error marker and the run-time artefact path (3.2, 3.3, 3.6)
- `.githooks/post-checkout` - probe for the checkout entry point; byte-identical to `fsmon` (blob `acac0be9`), establishing the one-body-many-names design (3.2)
- `.githooks/post-commit` - probe for the commit entry point; its artefact was the one observed on the verified empty commit (3.2, 3.6)
- `.githooks/post-merge` - probe for the merge entry point; confirms the `post-*` family is covered (3.3)
- `.githooks/reference-transaction` - probe for reference updates; the only hook whose exit status Git honours, and the one dispatched twice per update (3.3, 3.8)
- `.githooks/` - folder holding all five probes, every one committed at index mode 100755, so the execute bit travels with the code and activation needs only the two configuration keys that `setup.sh` writes (3.1, 3.7)
- `readme.md` - five-line, 218-byte Markdown declaring the ticket AINF-3190, the subject under test ("git hooks leaking the job environment"), the use restriction that justifies the zero-dependency stack, and the one-time activation command its line 5 documents (3.1, 3.4)
- `blitzy/documentation/Technical Specifications.md` and `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` - the two tracked Markdown records that complete the nine-path census; prose only, executed by nothing, and the reason the documentation tier of the stack holds three files (3.1, 3.2)
- `.git/config` - repository-local configuration read to establish the configuration surface: `core.filemode=true`, `core.askpass=echo`, empty `credential.helper`, `credential.interactive=false`, and the GitHub `remote.origin.url` used for clone only (3.5, 3.7)
- Repository root (`""`) - the first-order tracked children are `.githooks/`, `blitzy/` (holding the two documentation records), `setup.sh` and `readme.md`; the root census and the absence of every manifest, lockfile, container and CI definition establish the "no declared dependencies" finding (3.1, 3.4)
- Git history (`git log --all`, `git ls-files -s`, `git rev-list --objects --all`) - 14 commits, 9 paths ever created, zero deletions, no `.gitmodules`; establishes that no build, CI, container or dependency file has ever existed (3.4, 3.7)
- [local] `git --version`, `git help --config`, `git hook run -h` on the verifying host - Git 2.43.0-1ubuntu7.4, with `core.hooksPath`, `core.fsmonitor` and `core.fsmonitorHookVersion` recognised (3.1, 3.3, 3.8)
- [local] `dpkg -l` / `dpkg -S /usr/bin/{env,cut,sort,basename,chmod,pwd}` - package versions and ownership: coreutils 9.4-3ubuntu6.3, dash 0.5.12-6ubuntu5+sec1, bash 5.2.21-2ubuntu4, git 1:2.43.0-1ubuntu7.4 (3.3, 3.4, 3.7)
- [local] Provisioned throwaway clones (`git clone`, `sh setup.sh`, `git status`, empty commit, relocation, sub-directory invocation) - verified hook dispatch (fsmon, reference-transaction ×2, post-commit), artefact sizes 308–350 bytes, configuration idempotency, the clean tracked tree after provisioning, and the three provisioning failure modes (3.6, 3.7, 3.8)
- [web] Git project release history - upstream introduction versions for `core.hooksPath` (2.9), external-form `core.fsmonitor` (2.16) and the `reference-transaction` hook (2.28); cited as upstream guidance because the checkout cannot verify them (3.4, 3.8)
- Cross-referenced sections of this specification: 1.2 System Overview (runtime sequence and integration surfaces), 1.3 Scope (dependency, integration and exclusion constraints), 2.10 Implementation Considerations (per-feature technical, security and maintenance bounds) — used as the authoritative statements the stack choices in this section are consistent with

# 4. Process Flowchart

## 4.1 Workflow Model, Actors and Diagram Conventions

The repository defines no service, endpoint, scheduler or background worker: its nine tracked paths — the seven fixture paths (`setup.sh`, `readme.md`, and the five byte-identical hook bodies in `.githooks/`) plus two Markdown records under `blitzy/documentation/` that no code reads — describe a fixture in which every workflow is a short, synchronous chain executed inside a single Git command on a single host. Two workflows exist in the literal sense — one provisioning run and the per-dispatch capture that follows every relevant Git command — and the rest of this section decomposes them into the journeys, decision points, failure paths and state changes the code actually produces.

### 4.1.1 Actors, Systems and Boundaries

| Actor or system | Role in the workflows | Evidence |
|---|---|---|
| Operator / job agent | The only human or automated caller. Runs `sh setup.sh` once from the work-tree top level, then issues ordinary Git commands. Holds whatever privileges the hook processes inherit | `setup.sh` lines 1–4; `readme.md` line 5, which instructs the one-time run and names the repository root as the required working directory |
| Git client process | Resolves `core.hooksPath` and `core.fsmonitor` from `.git/config`, execs the named hook for each event, and decides whether a hook's exit status matters (ignored for `post-*`, honoured for `reference-transaction`) | Observed dispatch of all five names; `git version 2.43.0` in this checkout |
| Probe hook process | A `/bin/sh` process per dispatch executing `.githooks/<name>`: writes one stderr line, samples the environment, rewrites one artefact | Hook bodies lines 2–3 |
| Repository-local configuration | `.git/config` keys `core.hooksPath = .githooks` and `core.fsmonitor = <clone>/.githooks/fsmon`; written once per provisioning and read by every later Git command | `setup.sh` lines 3–4 |
| Invoking environment | Read-only source of the evidence: `NAME=value` pairs sampled once per dispatch and reduced to the `NAME` field | `env \| cut -d= -f1 \| sort` on hook line 3 |
| Work-tree top level | The artefact directory, resolved at dispatch time by `git rev-parse --show-toplevel`; the only write target of a hook | Hook line 3 redirection |
| Reviewer / consumer outside the repository | Reads the stderr trace and the `AINF3190-*.txt` files, judges coverage and content, and deletes the residue. No in-repository consumer exists | No reader of the artefacts anywhere in the checkout |

Three boundaries shape every diagram that follows. The **process boundary** separates the Git client from each hook process, and nothing crosses it except the inherited environment, the hook's exit status and its two output streams. The **tracked/untracked boundary** separates the probe code, `readme.md` and the two `blitzy/documentation/` records from `.git/config` and the artefacts, which is why provisioning is required at all. The **work-tree boundary** is the edge of legitimate writes: the artefact path is derived from `git rev-parse --show-toplevel`, and when that substitution returns nothing the target collapses to `/AINF3190-<name>.txt`, outside the repository.

### 4.1.2 Diagram Conventions

| Convention | Meaning in this section |
|---|---|
| Requirement identifiers in node labels | The step is the implementation of that `F-00N-RQ-00M` requirement from 2.8 |
| Rectangles | A process step, per actor lane |
| Diamonds | A decision with labelled branches; every branch carries the observed or code-derived condition |
| Solid arrows | Runtime transitions, in execution order |
| Dashed arrows | Declarative-only relationship — the written intent in `readme.md`, which nothing enforces |
| Error-branch labels | Quoted text is the literal message observed from `git` or the shell in a provisioned clone |
| Swim lanes (`subgraph`) | One lane per actor: operator/job agent, Git client, hook process, filesystem |

No diagram in this section implies a timing guarantee: the repository states none, and the latencies quoted in 4.4.5 are single-host observations, not commitments.

### 4.1.3 Actor and Component View

```mermaid
flowchart LR
    OP["Operator / job agent<br/>sh setup.sh then git commands"]
    ENV["Invoking environment<br/>NAME=value pairs"]
    CFG[".git/config<br/>core.hooksPath = .githooks<br/>core.fsmonitor = absolute path"]
    GIT["Git client process<br/>reads config, dispatches hooks"]
    HOOKS[".githooks hook files<br/>five byte-identical bodies<br/>committed mode 100755"]
    PROC["/bin/sh hook process"]
    MARK["stderr<br/>AINF3190 HOOK name ran"]
    ART["Work-tree top level<br/>AINF3190-name.txt"]
    REVIEW["Reviewer outside the repository"]

    OP -->|"line 2: chmod +x .githooks/* (idempotent)"| HOOKS
    OP -->|"lines 3-4: git config"| CFG
    CFG -->|"resolved at dispatch"| GIT
    OP -->|"git status / commit / checkout / merge"| GIT
    GIT -->|"exec by hook name"| HOOKS
    HOOKS -->|"one process per dispatch"| PROC
    ENV -->|"read-only sample"| PROC
    PROC --> MARK
    PROC -->|"truncate and rewrite"| ART
    MARK --> REVIEW
    ART --> REVIEW
```

### 4.1.4 Workflow Inventory

| ID | Workflow | Trigger | Participants | Terminal outcome | Requirements |
|---|---|---|---|---|---|
| `W-1` | Provisioning | Operator runs `sh setup.sh` from the work-tree top level | Operator, shell, `chmod`, `git config` | Hooks left at their committed 0755 mode, two config keys written, tracked tree unchanged, exit 0 | `F-001-RQ-001` … `F-001-RQ-005` |
| `W-2` | Dispatch and evidence capture | Any Git command that Git routes to one of the five hook names | Git client, hook process, environment, work-tree top level | One stderr marker and one rewritten artefact per dispatch | `F-002`, `F-003`, `F-004`, `F-005` |
| `W-3` | Reference-update event flow | `git commit`, `git checkout -b`, `git merge` moving a ref | Git's reference-transaction machinery, hook process | Two dispatches (prepared, committed) collapsing into one artefact | `F-002-RQ-002`, `F-004-RQ-003` |
| `W-4` | Evidence review and cleanup | Reviewer inspects the clone after the exercise | Reviewer, terminal, the five artefacts | Coverage judgement, artefact deletion | `F-004-RQ-003`, `F-006-RQ-002` |
| `W-5` | Failure detection and recovery | A hook write fails, the committed execute bit was lost, or the clone moves | Operator, Git client, hook process | Git either continues or aborts; operator re-provisions or cleans up | `F-005-RQ-001`, `F-005-RQ-002` |
| `W-6` | Intent and use-restriction gate | A reader or reviewer arrives in the clone | Reader, `readme.md` | Authorised use confirmed, the one-time activation step delivered, or the fixture rejected for other purposes | `F-006-RQ-001`, `F-006-RQ-002`, `F-006-RQ-003` |

## 4.2 Core Business Processes

The core business processes are the two literal workflows of the fixture: `W-1` provisioning, which converts an inert clone into an instrumented one, and `W-2` dispatch, which converts Git activity into attributable evidence. `W-4` closes the loop outside the repository. Each process below is drawn at the granularity the code supports — three shell commands in `W-1`, three shell commands per hook body in `W-2`.

### 4.2.1 End-to-End Journey

The journey has five phases: obtain the clone, provision it, operate in it, observe the trace, and judge the artefacts. Only the second and third phases touch Git; the last two read what the hook processes left behind.

```mermaid
flowchart TD
    S1["Clone the repository"]
    S2["Run sh setup.sh from the work-tree top level"]
    P1["Two keys written to .git/config<br/>five hook files already 0755 from the index<br/>tracked tree stays clean"]
    S3["Run Git commands"]
    S4{"Does the command reach a probed entry point?"}
    S5["Exec .githooks/name"]
    H1["Emit AINF3190 HOOK name ran on stderr"]
    H2["Sample env, keep the field before the first =, sort"]
    H3{"Artefact target writable?"}
    H4["Rewrite AINF3190-name.txt at the top level"]
    H5["Capture pipeline exits non-zero"]
    S6["Git operation continues and exits 0"]
    X1["Git aborts: ref updates aborted by hook"]
    S7["Observe the markers in the terminal or job log"]
    S8["Collect the AINF3190-*.txt set"]
    S9(["Coverage judged 5 of 5, content judged name-only"])

    S1 --> S2 --> P1 --> S3 --> S4
    S4 -->|"no: rev-parse, log, branch --list"| S6
    S4 -->|"yes: status, diff, commit, checkout, merge"| S5
    S5 --> H1 --> H2 --> H3
    H3 -->|"yes"| H4 --> S6
    H3 -->|"no"| H5
    H5 -->|"post-commit, post-checkout, post-merge"| S6
    H5 -->|"reference-transaction"| X1
    H1 --> S7
    H4 --> S8
    S6 --> S7
    S7 --> S8 --> S9
```

**User touchpoints.** Exactly two: the single provisioning command (`sh setup.sh`, invoked with `sh` because the script is stored mode 0644) and, later, reading the terminal output and the artefact files. No other command, flag or configuration step exists, and nothing in the repository prompts, validates or reports progress.

**System interactions.** `chmod` confirms five mode bits that the index already carries, and changes none of them; `git config` twice writes repository-local keys; Git execs a hook per event; each hook runs three shell commands (`echo`, `basename` inside it, the `env | cut | sort` pipeline, and `git rev-parse` inside it). The dependency chain matches 2.9.1: `F-001` activates the body, the body supplies `F-002`, `F-003`, `F-004` and `F-005`, and `F-003`'s identifier stream is what `F-004` places.

### 4.2.2 W-1 Provisioning Process (F-001)

```mermaid
flowchart TD
    P0(["Operator runs sh setup.sh"]) --> P1{"Invoked from the work-tree top level?"}
    P1 -->|"yes"| P2["chmod +x .githooks/*<br/>no mode change: files already 0755"]
    P1 -->|"no"| P2B["chmod prints cannot access .githooks/*<br/>committed mode 0755 remains"]
    P2 --> P3["git config core.hooksPath .githooks"]
    P2B --> P3
    P3 --> P4["git config core.fsmonitor $(pwd)/.githooks/fsmon"]
    P4 --> P5{"Caller reads exit status only?"}
    P5 -->|"yes"| P6["Exit 0 either way: success is not proven"]
    P5 -->|"no: verify state"| P7{"Modes 0755 and both keys present?"}
    P7 -->|"yes"| P8(["Clone instrumented, W-2 available"])
    P7 -->|"no"| P9["Re-run from the top level<br/>after relocating the clone"]
```

| Step | Business rule | Failure mode and its observable effect | Requirement |
|---|---|---|---|
| `chmod +x .githooks/*` | Activation must not require editing tracked files, and must not dirty them either; the glob also covers hooks added later | Run from a sub-directory: `chmod: cannot access '.githooks/*': No such file or directory`, while the hooks keep the 0755 mode the index already gives them, so the damage is confined to the fsmonitor value below. Where a transport has dropped the bit, Git ignores the hooks with `hint: The '.githooks/<name>' hook was ignored because it's not set as executable.` until this line runs | `F-001-RQ-001`, `F-001-RQ-005` |
| `git config core.hooksPath .githooks` | A relative value survives relocation of the clone | None observed; a relative `hooksPath` still resolved when a commit was issued from a sub-directory | `F-001-RQ-002` |
| `git config core.fsmonitor "$(pwd)/.githooks/fsmon"` | The value must be absolute because Git execs it directly | From a sub-directory the value becomes `<clone>/deep/.githooks/fsmon`; every later command prints `fatal: cannot exec '<value>': No such file or directory`, and after relocation of a correctly provisioned clone the same message appears with the stale path | `F-001-RQ-003` |
| Whole script | Must be idempotent and dependency-free | Three consecutive runs left one line per key and exited 0 each time; re-running rewrites the same values and changes no tracked file | `F-001-RQ-004` |

**Decision points.** Only one decision matters to the caller: whether the script was invoked from the work-tree top level. The script itself contains no conditional, no `set -e` and no argument parsing, so it cannot detect its own failure — the exit status is the exit status of the final `git config`, which succeeds even when the `chmod` that preceded it failed.

**Side effect of a successful run.** None on the tracked tree: the five hooks are committed with index mode 100755, so `chmod +x` changes nothing and `git status --porcelain` reports no modification afterwards. With `core.filemode = true` (the setting in this checkout) that clean result holds by construction, because there is no 0644-to-0755 transition to record; a bit lost to a transport that discards modes is the only case in which the line writes anything, and it restores exactly the mode the index already specifies.

### 4.2.3 W-2 Dispatch and Evidence Capture (F-002, F-003, F-004)

```mermaid
flowchart TD
    D0(["Git command issued in a provisioned clone"]) --> D1{"Probed entry point reached?"}
    D1 -->|"fsmon consulted for an index refresh"| D2["Exec the core.fsmonitor program"]
    D1 -->|"state-changing command"| D3["Exec .githooks/name for the event"]
    D1 -->|"no probed entry point"| D9["Command completes silently"]
    D2 --> D4
    D3 --> D4["Line 2: echo AINF3190 HOOK name ran to stderr"]
    D4 --> D5["Line 3: basename twice, env, cut, sort"]
    D5 --> D6{"git rev-parse --show-toplevel returned a path?"}
    D6 -->|"yes: inside a work tree"| D7{"Target writable?"}
    D6 -->|"no: bare repository or no repo"| D8["Target collapses to /AINF3190-name.txt"]
    D7 -->|"yes"| D10["Rewrite AINF3190-name.txt at the top level"]
    D7 -->|"no"| D11["Sort exits non-zero after the redirect error"]
    D8 --> D12(["Out-of-tree write attempt, or a silent failure"])
    D10 --> D13["Git continues; exit 0 for the whole command"]
    D11 --> D14{"Which hook class failed?"}
    D14 -->|"post-commit, post-checkout, post-merge"| D13
    D14 -->|"reference-transaction"| D15(["Git aborts: fatal: ref updates aborted by hook, exit 128"])
    D9 --> D16(["No marker, no artefact"])
```

**Observed multiplicity.** `reference-transaction` is dispatched twice per reference update — once for the prepared phase and once for the committed phase — and both dispatches overwrite the same file, so a commit leaves one artefact but two markers. `fsmon` is dispatched once per index-refresh consultation, which means several times across a single `commit` or `merge`. The dispatch matrix is recorded in 2.3.2.

**Decision points.** Three, all inside the hook body rather than in code the fixture owns: which entry point Git reached, whether the top level resolved, and whether the target could be written. The body itself never branches — it has no conditional, no `exit`, and its status is the status of `sort`.

### 4.2.4 W-4 Evidence Review and Cleanup Journey

```mermaid
flowchart TD
    R0(["Exercise finished; reviewer at the clone"]) --> R1["Count the artefact set"]
    R1 --> R2{"Five distinct names present?"}
    R2 -->|"yes"| R3["Coverage 5 of 5: every probed entry point fired"]
    R2 -->|"no"| R4["Map missing names to the Git commands that never ran<br/>or to an unprovisioned clone"]
    R3 --> R5["Check shape: no line contains = , lines are sorted"]
    R4 --> R5
    R5 --> R6{"Content name-only and ordered?"}
    R6 -->|"yes"| R7["Evidence admissible for the ticket"]
    R6 -->|"no"| R8["Inspect the hook body and the invoking environment"]
    R7 --> R9["Copy artefacts out if a run-to-run comparison is needed"]
    R9 --> R10["Delete the artefact files"]
    R10 --> R11{"Blanket git add -A planned?"}
    R11 -->|"yes"| R12["Stop: it stages the artefacts"]
    R11 -->|"no"| R13(["Clone left as found, minus the artefacts"])
```

| Review check | Command | Pass condition | Requirement |
|---|---|---|---|
| Coverage | `ls -1 AINF3190-*.txt` | Exactly `fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction` | `F-002-RQ-002`, `F-004-RQ-001` |
| Value exposure | `grep -c '=' AINF3190-*.txt` | `0` for every file | `F-003-RQ-002` |
| Ordering | `sort -c AINF3190-*.txt` | No output, exit 0 | `F-003-RQ-003` |
| Freshness | File modification times versus the Git commands issued | Each artefact advanced on its hook's last dispatch | `F-004-RQ-003` |
| Residue | `git status --porcelain` | `??` entries for the artefacts only; the five hooks show no modification because their 0755 mode is committed | `F-004-RQ-003`, `F-005-RQ-003` |

Both the comparison across runs and the deletion are manual: no `.gitignore` exists, no hook removes anything, and the artefacts persist at the work-tree top level until a human deletes them. Because `git add -A --dry-run` lists the five artefacts — and none of the hooks, whose modes occupy no diff — a blanket commit would carry the evidence into the repository.

## 4.3 Integration Workflows

The fixture integrates with four surfaces, all Git-native or filesystem-native: repository-local Git configuration, Git's hook dispatch, the invoking process's environment, and the work-tree top level. There is no network call, no credential, no message broker and no external service anywhere in the seven fixture paths (the two tracked `blitzy/documentation/` records are prose and carry no integration of their own), so the integration workflows below cover the complete set of crossings in both directions.

### 4.3.1 Integration Surfaces and Data Flow

| Crossing | Payload | Direction | Observed control |
|---|---|---|---|
| Operator → `.git/config` | `core.hooksPath = .githooks`, `core.fsmonitor = <clone>/.githooks/fsmon` | Outbound configuration — the only outbound write provisioning performs | Repository-local scope only; no `--global` or `--system` write |
| Operator → hook files | No mode change: the five files are committed at index mode 100755, so `chmod` writes nothing | Verification only — restores the bit if a transport discarded it | `chmod +x .githooks/*` |
| Git client → hook process | `$0` (the hook path Git execs), hook-specific argv, hook-specific stdin, the inherited environment | Inbound dispatch | The bodies read only `$0` and the environment; argv and stdin are never referenced |
| Invoking environment → hook process | `NAME=value` pairs, sampled once per dispatch | Inbound read-only | Reduced to names by `cut -d= -f1` before anything is written |
| Hook process → stderr | `AINF3190 HOOK <basename of $0> ran` | Outbound diagnostic | One line per dispatch, emitted before the capture |
| Hook process → work-tree top level | Sorted environment variable names, one per line | Outbound evidence | Single `>` redirection; the file is replaced, never appended |
| Hook process → Git client | Exit status of the last pipeline command (`sort`) | Inbound to Git | Ignored for `post-*`, honoured for `reference-transaction` |
| Artefacts → reviewer | The five `AINF3190-*.txt` files | Outbound | Consumed outside this repository; nothing in the checkout reads them |

```mermaid
flowchart LR
    subgraph OpLane["Operator / job agent"]
        CMD["sh setup.sh<br/>and Git commands"]
        REVIEW["Reads markers and artefacts"]
    end
    subgraph GitLane["Git client process"]
        RESOLVE["Resolve hook path<br/>and fsmonitor program"]
        RUNHOOK["Exec hook for the event"]
        DECIDE["Apply exit-status rule<br/>per hook class"]
    end
    subgraph HookLane["Hook process /bin/sh"]
        BODY["Marker, capture, write"]
    end
    subgraph StoreLane["Local state"]
        CONFIG[".git/config"]
        TREE["Work-tree top level<br/>five artefacts"]
    end
    subgraph EnvLane["Invoking environment"]
        VARS["NAME=value pairs"]
    end

    CMD -->|"two config keys"| CONFIG
    CMD -->|"git commit / checkout / merge / status"| RESOLVE
    CONFIG --> RESOLVE
    RESOLVE --> RUNHOOK --> BODY
    VARS -->|"read-only sample"| BODY
    BODY -->|"names only, sorted"| TREE
    BODY -->|"marker + exit status"| DECIDE
    DECIDE -->|"exit 0, or abort for reference-transaction"| CMD
    TREE --> REVIEW
    CMD -->|"stderr trace"| REVIEW
```

### 4.3.2 API Interactions

The system exposes no HTTP, RPC or library API. Its three protocol surfaces are Git's own:

| Surface | Contract | How the fixture meets it |
|---|---|---|
| Git configuration keys | `core.hooksPath` names the directory Git searches for hooks; `core.fsmonitor` names an executable Git runs instead of its built-in index refresh | Values written once by `setup.sh`; both are read at dispatch time by every later command |
| Git hook protocol | Git execs `.githooks/<event>` with event-specific arguments and stdin; the exit status is interpreted per hook class | Bodies ignore arguments and stdin, return the pipeline status, and never call `exit` |
| fsmonitor handshake | Git expects a version token followed by changed-path entries on the hook's standard output | Not implemented — the body writes nothing to stdout, so Git warns `warning: Empty last update token.` on every consultation and falls back to a full index scan |

The last row is the fixture's only protocol violation, and it is benign in effect: status output stays correct, the warning is advisory, and the fsmon slot is used as an invocation detector rather than as a performance feature.

### 4.3.3 Integration Sequence: Commit

```mermaid
sequenceDiagram
    autonumber
    participant OP as Operator
    participant GIT as Git client
    participant CFG as .git/config
    participant FS as fsmon hook
    participant RT as reference-transaction hook
    participant PC as post-commit hook
    participant TREE as Work-tree top level

    OP->>GIT: git commit -m message
    GIT->>CFG: read core.hooksPath and core.fsmonitor
    loop one or more index-refresh consultations
        GIT->>FS: exec the fsmonitor program
        FS->>TREE: rewrite AINF3190-fsmon.txt
        FS-->>GIT: marker on stderr, empty stdout
        GIT-->>OP: warning: Empty last update token.
    end
    GIT->>RT: exec reference-transaction, prepared phase
    RT->>TREE: rewrite AINF3190-reference-transaction.txt
    RT-->>GIT: exit status of sort
    GIT->>RT: exec reference-transaction, committed phase
    RT->>TREE: rewrite the same artefact
    RT-->>GIT: exit status of sort
    GIT->>PC: exec post-commit
    PC->>TREE: rewrite AINF3190-post-commit.txt
    PC-->>GIT: exit status of sort, ignored
    GIT-->>OP: commit created, exit 0, markers on stderr
```

### 4.3.4 Integration Sequence: Branch Switch and Merge

```mermaid
sequenceDiagram
    autonumber
    participant OP as Operator
    participant GIT as Git client
    participant FS as fsmonitor program
    participant RT as reference-transaction hook
    participant POST as post-checkout or post-merge hook
    participant TREE as Work-tree top level

    OP->>GIT: git checkout -b new-branch
    GIT->>FS: fsmonitor consultation
    FS->>TREE: rewrite AINF3190-fsmon.txt
    GIT->>RT: exec reference-transaction, prepared and committed
    RT->>TREE: rewrite AINF3190-reference-transaction.txt twice
    GIT->>POST: exec post-checkout
    POST->>TREE: rewrite AINF3190-post-checkout.txt
    GIT-->>OP: branch created, exit 0

    OP->>GIT: git merge --no-ff new-branch
    GIT->>FS: repeated fsmonitor consultations
    FS->>TREE: rewrite AINF3190-fsmon.txt each time
    GIT->>RT: exec reference-transaction, prepared and committed
    RT->>TREE: rewrite AINF3190-reference-transaction.txt
    GIT->>POST: exec post-merge
    POST->>TREE: rewrite AINF3190-post-merge.txt
    GIT-->>OP: merge created, exit 0
```

A merge additionally dispatches `post-checkout` during the branch switch that precedes it, which is why a checkout/commit/merge cycle exercises all five names even though the merge itself reaches only three of them.

### 4.3.5 Event Processing Flow: Reference Updates

Git's reference machinery is the only event source in the system with an internal phase structure. Both phases dispatch the same body, so the event produces two markers and one artefact.

```mermaid
flowchart TD
    E0(["Reference update requested"]) --> E1["Phase: prepared"]
    E1 --> E2["Dispatch .githooks/reference-transaction<br/>argv carries the phase name, stdin lists the refs"]
    E2 --> E3["Body ignores argv and stdin"]
    E3 --> E4["Marker to stderr, artefact rewritten"]
    E4 --> E5{"Hook exit status"}
    E5 -->|"0"| E6["Ref update proceeds"]
    E5 -->|"non-zero"| E7(["Ref update aborted: fatal: ref updates aborted by hook"])
    E6 --> E8["Phase: committed"]
    E8 --> E9["Second dispatch, identical body"]
    E9 --> E10["Second marker, same artefact rewritten again"]
    E10 --> E11(["Update visible; one artefact, two markers"])
```

The reference names, the phase token and the object identifiers that Git passes to this hook are never recorded: no body references `$1`, `$@` or stdin, so the artefact is identical in shape whatever the ref involved (`F-003-RQ-004`).

### 4.3.6 Batch Processing Sequences

No batch processing sequence exists in this system: there is no scheduler, queue, worker, retry loop or job definition, and nothing in the repository runs unattended. Three properties bound what "batch" behaviour there is.

| Property | Observed behaviour | Evidence |
|---|---|---|
| Bulk operation | The only operation applied to more than one item is `chmod +x .githooks/*`, which addresses all five hook files in a single command — and changes none of them, since they are committed 0755 — plus a later-added hook without any script change | `setup.sh` line 2 |
| Ordering | Git runs hooks sequentially within one command, so markers and artefact rewrites are serialized and interleaved in the order Git invokes them: `fsmon`, then `reference-transaction` twice, then the matching `post-*` | stderr sequence of a commit in a provisioned clone |
| Aggregation | None. Each dispatch is independent and each artefact is last-write-wins, so N dispatches of one hook leave one file, not N records | Five artefacts after a full checkout/commit/merge cycle |
| Parallelism | Only across clones: two provisioned clones share no state, write no shared location and coordinate nothing | No path outside the clone is written except the `/AINF3190-<name>.txt` collapse |

## 4.4 Flowchart Requirements and Validation Rules

This sub-section states what each diagram must contain, which business rules hold at each step, and how a reviewer checks conformance. Every rule below is derived from the tracked lines or from behaviour observed in a provisioned clone; none of them is enforced by an automated test, because the checkout contains no test harness, no expected-output fixture and no comparison script.

### 4.4.1 Required Elements per Workflow

| Workflow | Start | End | Process steps | Decisions | System boundaries | User touchpoints | Error states and recovery | Timing |
|---|---|---|---|---|---|---|---|---|
| `W-1` Provisioning | `sh setup.sh` issued | Modes unchanged at the committed 0755, two keys written, tracked tree clean, exit 0 | `chmod`, `git config` ×2 | Invoked from the top level? Exit status trusted or state verified? | Shell ↔ filesystem (`.githooks` modes, `.git/config`) | Operator issues one command | `chmod` failure is silent to the caller; recovery is a re-run from the top level | ≈18 ms per run (4.4.6) |
| `W-2` Dispatch and capture | Any Git command reaching a probed entry point | Marker on stderr, artefact rewritten, Git continues | Marker, then `basename`/`env`/`cut`/`sort`, then `git rev-parse` and the redirect | Entry point reached? Top level resolved? Target writable? Which hook class failed? | Git client ↔ hook process ↔ work-tree top level | Operator sees the marker in the terminal or log | Capture failure keeps the marker; `reference-transaction` failure aborts the ref update | ≈6.75 ms per dispatch (4.4.6) |
| `W-3` Reference-update event flow | Ref update requested | Update visible or aborted | Two dispatches, prepared then committed | Hook exit status after the prepared phase | Git reference machinery ↔ hook process | None directly | Non-zero status aborts the update; recovery is to restore target writability and retry the Git command | Two dispatches per update |
| `W-4` Review and cleanup | Reviewer opens the clone | Coverage judged, artefacts deleted | Count names, check shape, check ordering, copy out, delete | Five names present? Any `=` line? Additive commit planned? | Work tree ↔ reviewer | Reviewer reads files and runs `git status` | Missing names imply an unprovisioned clone or a command-coverage gap; recovery is a re-run or an added command | Manual, unbounded |
| `W-5` Failure detection and recovery | An error message, a missing artefact or an aborted command | Clone restored to a working state | Locate the failing layer, repair modes/config/permissions, re-run | Which layer failed: provisioning, dispatch, or target? | Operator ↔ Git ↔ filesystem | Operator reads `fatal:`, `hint:` and `chmod:` messages | Described in 4.5.4 | Diagnosed from messages; no retry automation |

### 4.4.2 Business Rules at Each Step

| Step | Business rule | Requirement |
|---|---|---|
| Provisioning, `chmod` | Activation must not require editing tracked files, and must not change their committed mode either; the glob covers hooks added later without a script change | `F-001-RQ-001` |
| Provisioning, `core.hooksPath` | The hook directory must be tracked code, and a relative value keeps working after the clone moves | `F-001-RQ-002` |
| Provisioning, `core.fsmonitor` | The value must be absolute because Git execs it directly, and it is bound to one filesystem location | `F-001-RQ-003` |
| Provisioning, whole script | Re-provisioning must not accumulate configuration and must leave the tracked tree clean; a single value per key is required for any number of runs | `F-001-RQ-004` |
| Dispatch, marker | The marker is the definitive proof that an entry point fired and must not be conditional on the capture succeeding | `F-002-RQ-001`, `F-002-RQ-003` |
| Dispatch, coverage | Only genuine hook names are dispatched, so a new probe is added by committing a file with the same body under a hook name | `F-002-RQ-002` |
| Capture | The environment is read once per dispatch and only names are persisted; a value must never reach disk, a log or a second process | `F-003-RQ-001`, `F-003-RQ-002` |
| Capture, ordering | Captured names must be ordered so two artefacts from the same environment are comparable | `F-003-RQ-003` |
| Capture, scope | Hook arguments, standard input, ref names and object identifiers must not be captured | `F-003-RQ-004` |
| Placement | Attribution must come from execution (`basename "$0"`), never from a hard-coded name, so a renamed copy reports its own name | `F-004-RQ-001` |
| Placement | Evidence must land at the work-tree top level regardless of the directory the Git command was issued from | `F-004-RQ-002` |
| Placement | The artefact must represent the latest dispatch, not a history: one file per hook, rewritten | `F-004-RQ-003` |
| Non-intrusiveness | The probe must not change the outcome of the operation it measures, and it must be diagnosable when it fails | `F-005-RQ-001`, `F-005-RQ-002` |
| Non-intrusiveness | No telemetry, upload, credential read or write outside the artefact path may be introduced | `F-005-RQ-003` |
| Non-intrusiveness | The inherited environment must be left unmodified | `F-005-RQ-004` |
| Intent | Artefact and marker naming must stay consistent with the ticket named in `readme.md`, and the activation step that file documents must stay consistent with `setup.sh` | `F-006-RQ-001`, `F-006-RQ-002`, `F-006-RQ-003` |

### 4.4.3 Data Validation Requirements

| Validation | Method | Pass condition | Enforced by |
|---|---|---|---|
| Hook executability | `git ls-files -s .githooks` at clone time, `ls -l .githooks` after provisioning | Five files at index mode 100755, work-tree mode `-rwxr-xr-x`, unchanged by the provisioning run | Nothing — verified by the operator; Git's own `hint:` messages expose a lost bit |
| Hook directory wiring | `git config --local --get core.hooksPath` | `.githooks` | Nothing |
| fsmonitor wiring | `git config --local --get core.fsmonitor` | Absolute path ending `/.githooks/fsmon` that exists | Nothing; a stale value surfaces as `fatal: cannot exec ...` |
| Config idempotency | `git config --local --get-all <key> \| wc -l` | `1` per key after any number of runs | Nothing |
| Names-only content | `grep -c '=' AINF3190-*.txt` | `0` in every artefact | The `cut -d= -f1` stage of the pipeline, at write time |
| Ordering | `sort -c AINF3190-*.txt` | No output, exit 0 | The `sort` stage, per locale |
| Coverage | Set comparison of artefact names against the five hook file names | Sets equal | Nothing |
| Freshness | Artefact modification times versus the last Git command | Each file advanced on its hook's last dispatch | The `>` redirection, which replaces content |
| Non-intrusiveness | Exit status of every Git command in a provisioned clone with a writable top level | `0` | Git's own exit-status rule; conditional on writability |

Two validation gaps follow directly from the code: an artefact line can carry continuation text from a multi-line environment value, because `cut` cannot distinguish it from a name, and artefact ordering depends on the inherited locale because `LC_ALL` is never pinned.

### 4.4.4 Authorization Checkpoints

The fixture has no authentication, no authorization decision and no identity concept; there is nothing to log in to and no permission model inside the code. The checkpoints that do exist are ambient and are held by the operating system and by Git:

| Checkpoint | Who grants it | Consequence when withheld | Evidence |
|---|---|---|---|
| Write access to `.git/config` | Filesystem ownership of the clone | Provisioning fails; `git config` returns non-zero, but the script has no error handling, so earlier steps may already have applied | `setup.sh` lines 3–4 |
| Write access to the tracked files' mode bits | Filesystem ownership of the tracked files | Affects only a checkout whose mode bits were already lost: `chmod` then prints its access error and Git keeps skipping the hooks with `hint: ... ignored because it's not set as executable.` A normal clone needs no such access, because the 0755 mode is committed | Observed restore path; index mode 100755 |
| Right to commit to the branch | Repository hosting policy, outside this repository | No effect on dispatch, but it is the control that decides *what* code Git will execute: because the hooks are tracked, anyone able to commit changes what runs on every clone that provisions | Five hook files tracked; blob `acac0be9…` |
| Write access to the work-tree top level | Filesystem permissions on the work tree | Capture fails; `post-*` hooks are ignored, `reference-transaction` aborts the ref update | Observed `fatal: ref updates aborted by hook` |
| Read access to the artefacts | File mode `0644` on the work-tree top level | Artefacts are world-readable on a shared host by default; nothing redacts or restricts them | `-rw-r--r--` observed |
| Read access to stderr | Whoever captures the terminal or job log | Markers are absent from the record, though artefacts may still exist | Hook line 2 |

### 4.4.5 Regulatory and Compliance Checks

No regulatory framework, licence, retention rule or audit control is implemented in the repository. The only governance artefact is `readme.md`, which declares the ticket, the subject under test, the restriction "Do not use for anything else" and the one-time activation command of its fifth line. That statement is declarative — no script reads, prints or validates it — so it constrains interpretation rather than behaviour. The one engineering control with a compliance effect is the name-only reduction in the capture pipeline: it is what allows the evidence to be circulated to security reviewers without carrying credential values. There is no licence file, so the checkout grants no reuse terms, and no audit trail exists beyond the stderr markers and the five overwritten files.

### 4.4.6 Timing and SLA Considerations

The repository defines no target, timeout, deadline or availability objective, and nothing in the code measures time. The latencies below were measured once on a single host (`git version 2.43.0`) and are reported as observations that bound a workflow's cost, not as commitments.

| Measurement | Observed value | Effect on the workflow |
|---|---|---|
| `sh setup.sh`, one run | 18–19 ms over three runs | Provisioning cost is indistinguishable from Git start-up; no timeout risk |
| One direct hook-body dispatch | ≈6.75 ms (20 dispatches in 135 ms) | Added to every Git command that dispatches a hook |
| `git status --short`, fsmonitor registered | ≈9.2 ms per run (20 in 183 ms) | Includes one fsmon consultation per run |
| `git status --short`, fsmonitor unset | ≈2.7 ms per run (20 in 54 ms) | The fsmon consultation costs ≈6.5 ms per index refresh |
| `reference-transaction` per reference update | Two dispatches | Doubles the dispatch cost of any ref-moving command |

Two ordering constraints are timing constraints in the only sense the code enforces: the marker must be written **before** the capture starts, so a failed capture still leaves a diagnostic (`F-005-RQ-002`), and the capture must complete **before** Git decides whether to honour the hook's exit status. Both follow from the three-line body order and neither depends on wall-clock time.

## 4.5 Technical Implementation: State Management and Error Handling

The fixture holds no in-memory state and no datastore. Its state is the committed mode bits of five files, two Git configuration values, and up to five plain-text files at the work-tree top level, all of which persist between commands. What follows describes how those items move between states, where each is written, and what happens when a write fails.

### 4.5.1 State Model

```mermaid
stateDiagram-v2
    [*] --> Unprovisioned
    Unprovisioned --> Provisioned : sh setup.sh from the top level
    Unprovisioned --> PartiallyActive : sh setup.sh from a sub-directory
    PartiallyActive --> Provisioned : re-run from the top level
    PartiallyActive --> HooksIgnored : the committed bit was already lost
    Provisioned --> EvidencePresent : Git command reaches a probed hook
    EvidencePresent --> EvidencePresent : later dispatch overwrites the same artefact
    Provisioned --> Relocated : clone moved or copied after provisioning
    Relocated --> Provisioned : re-run setup.sh in the new location
    Provisioned --> HooksIgnored : mode bits lost by a copy, archive or Windows checkout
    HooksIgnored --> Provisioned : chmod +x .githooks
    Provisioned --> DirtyWorkTree : untracked artefacts written
    EvidencePresent --> DirtyWorkTree
    DirtyWorkTree --> Provisioned : artefacts deleted
    EvidencePresent --> RefUpdateAborted : reference-transaction target unwritable
    RefUpdateAborted --> EvidencePresent : target restored, Git command retried
```

| State | Entry condition | Observable signal | Exit paths |
|---|---|---|---|
| `Unprovisioned` | A fresh clone, or `setup.sh` never run | `git config --get core.hooksPath` empty; the five hook files are mode 0755 from the index but inert, because Git searches `.git/hooks`; no artefacts; a commit produces no markers | `Provisioned`, or `PartiallyActive` on a mislocated run |
| `PartiallyActive` | `setup.sh` run from a sub-directory | Exit 0 from the script, `chmod: cannot access '.githooks/*'`, `core.fsmonitor` pointing at `<subdir>/.githooks/fsmon`; the hooks keep the committed 0755 mode | Re-run from the top level, or drift into `HooksIgnored` where the transport had already dropped the bit |
| `Provisioned` | Both keys present, hooks executable from the index | `core.hooksPath = .githooks`, absolute `core.fsmonitor`, five hooks executable, tracked tree clean | `EvidencePresent` on the next probed Git command |
| `EvidencePresent` | At least one hook has fired | One `AINF3190-<name>.txt` per fired hook; marker lines in stderr | `DirtyWorkTree`, `RefUpdateAborted` |
| `DirtyWorkTree` | Artefacts written at the work-tree top level | `git status --porcelain` reports `??` for the artefacts and nothing for the five hooks, whose 0755 mode is committed | Artefact deletion |
| `Relocated` | The clone was moved after provisioning | `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` on every command consulting the fsmonitor; the other four hooks keep working through the relative `hooksPath` | Re-run `setup.sh` in the new location |
| `HooksIgnored` | The committed execute bit was lost — archive extraction, a Windows checkout, or `core.fileMode = false` | `hint: The '.githooks/<name>' hook was ignored because it's not set as executable.`; no markers, no artefacts, Git exits 0 | `setup.sh` line 2 (`chmod +x .githooks`) restores the committed mode |
| `RefUpdateAborted` | The artefact target could not be written inside `reference-transaction` | `cannot create <path>: Is a directory` (or a permission error) followed by `fatal: ref updates aborted by hook`, exit 128, no commit created | Restore writability and re-issue the command |

### 4.5.2 Data Persistence Points and Transaction Boundaries

| Persisted item | Location | Write mechanism | Transaction boundary |
|---|---|---|---|
| Hook executability | Committed mode bits of the five `.githooks` files (index mode 100755) | `chmod +x .githooks/*`, which changes nothing on a clone that preserved the bit | One `chmod` process over the glob; on a clone whose transport dropped the bit it restores 0755 file by file, so a partial failure leaves some files below 0755 |
| Hook directory wiring | `.git/config` key `core.hooksPath` | One `git config` process | Independent of the other two writes; nothing groups or rolls them back |
| fsmonitor registration | `.git/config` key `core.fsmonitor` | One `git config` process | Written last, so an interruption before it leaves hooks active and the fsmonitor unregistered |
| Evidence artefact | `<work-tree top level>/AINF3190-<hook>.txt` | Single `>` redirection: truncate, then write | No temporary file, no rename, no `fsync`; a reader can observe an empty or partial file, and a crash can leave a truncated artefact |
| Marker | The stderr stream of the hook process | Shell `echo` | Not persisted by the fixture; durability depends entirely on whoever captures the stream |

Provisioning has **no transaction boundary at all**. `setup.sh` runs three unrelated commands in sequence with no `set -e`, no verification and no rollback, so the intermediate state after one or two commands — hooks still inert because `hooksPath` is unset, or `hooksPath` set with no fsmonitor — is reachable and observable, and the script exits 0 in every case. Dispatch has no boundary either: the artefact write is a single shell redirection, and the only ordering guarantee is the line order inside the body, where the marker precedes the capture.

### 4.5.3 Caching Requirements

There is no cache in this system, and the one cache slot the fixture occupies is deliberately unused.

| Aspect | Behaviour |
|---|---|
| fsmonitor cache | `core.fsmonitor` registers `fsmon` in the slot Git uses to avoid rescanning the index, but the body never emits the required version token, so Git warns `warning: Empty last update token.` on each consultation and rescans the index in full. The registration buys invocation detection, not acceleration |
| Artefact as state | The single `>` redirection makes each artefact a last-write-wins snapshot of its hook's most recent environment, not a log. Run-to-run comparison requires copying the file out before the next dispatch |
| In-process reuse | None; each dispatch is a fresh `/bin/sh` process that re-reads the environment and re-resolves the work-tree top level |
| Ordering stability | The `sort` stage gives a stable order within one locale only, because `LC_ALL` and `LC_COLLATE` are not pinned |

### 4.5.4 Error Handling Model

**Retry mechanisms.** None. No body contains a loop, a `set -e`, a `trap` or an `exit` statement, and `setup.sh` makes no attempt to re-run a failed command. Any retry is a human decision: re-issue the Git command, or re-run `setup.sh`.

**Fallback processes.** Two exist, both implicit:

| Fallback | Trigger | Result |
|---|---|---|
| Root-path collapse | `git rev-parse --show-toplevel` returns nothing (no work tree, no repository) | The artefact target becomes `/AINF3190-<name>.txt`; the write succeeds only if the process may write the filesystem root, and otherwise fails silently |
| Git's own hook-skip | A hook file is not executable — only possible where the committed bit was lost | Git ignores the hook, prints an `advice.ignoredHook` hint, and completes the command; the fixture produces no evidence and no marker |

**Error notification flows.** Three channels, none of them owned by the fixture except the first:

| Channel | Content | Consumer |
|---|---|---|
| Stderr marker | `AINF3190 HOOK <name> ran`, emitted before any capture work | Terminal or job log that ran the Git command |
| Shell diagnostic | The `chmod`/redirect error text, e.g. `cannot create <path>: Is a directory` | Same stream, from the shell executing the body |
| Git diagnostic | `warning: Empty last update token.`, `hint: ... ignored because it's not set as executable.`, `fatal: cannot exec ...`, `fatal: ref updates aborted by hook` | Same stream, from the Git client |

**Recovery procedures.**

| Symptom | Diagnosis | Recovery action |
|---|---|---|
| No markers, no artefacts, commit succeeds | Either configuration key is unset, or the committed execute bit was lost in a transport that discarded it | Re-run `sh setup.sh` from the work-tree top level; confirm both keys are set and that `git ls-files -s .githooks` still reports 100755 |
| `chmod: cannot access '.githooks/*'` with exit 0 | Script run from a sub-directory | `cd` to the top level and re-run; the hook modes need no repair, but the fsmonitor value does |
| `fatal: cannot exec '<path>/.githooks/fsmon': No such file or directory` | Clone moved, or the fsmonitor path was recorded from a sub-directory | Re-run `sh setup.sh` in the current location |
| `fatal: ref updates aborted by hook` and a missing commit | Artefact target not writable from inside `reference-transaction` | Restore write permission at the work-tree top level (or remove the blocking path), then re-issue the Git command |
| Commit succeeds but `AINF3190-post-commit.txt` is missing or stale | `post-*` failure is ignored by Git | Inspect the redirect error on stderr, fix the target, run any probed command again |
| `warning: Empty last update token.` on every command | Expected; `fsmon` does not implement the fsmonitor protocol | None required — treat the warning as the proof that the fsmonitor was consulted |
| Untracked artefacts in `git status` | Normal residue of a provisioned, exercised clone; the hook modes contribute nothing because 0755 is committed | Delete the artefacts; never use `git add -A` unthinkingly |

### 4.5.5 Error Handling Flowchart

```mermaid
flowchart TD
    F0(["Git command issued in a clone"]) --> F1{"Both configuration keys set?"}
    F1 -->|"no"| E0["Hooks stay inert: Git searches .git/hooks<br/>no marker, no artefact unless the bit was lost"]
    F1 -->|"yes"| F2{"Provisioned from the work-tree top level?"}
    F2 -->|"no"| E1["chmod reports cannot access .githooks/*<br/>fsmonitor path recorded under the sub-directory"]
    E1 --> E4["fatal: cannot exec missing or stale path"]
    F2 -->|"yes"| F5{"Clone moved since provisioning?"}
    F5 -->|"yes"| E4
    F5 -->|"no"| F6{"Marker written before capture?"}
    F6 -->|"yes, always by line order"| F7{"Artefact target writable?"}
    F7 -->|"yes"| OK(["Marker and artefact, Git exits 0"])
    F7 -->|"no"| F8["Redirect error on stderr"]
    F8 --> F9{"Which hook class failed?"}
    F9 -->|"post-commit, post-checkout, post-merge"| OK2(["Marker only; Git exits 0, commit stands"])
    F9 -->|"reference-transaction"| AB(["fatal: ref updates aborted by hook; exit 128"])
    AB --> R1["Restore target writability"]
    R1 --> R2(["Re-issue the Git command"])
    E4 --> R3["Re-run sh setup.sh from the top level"]
    E0 --> R3
    R3 --> OK
```

### 4.5.6 Failure Matrix

| Failure | Trigger | Observed message | Hook exit | Git outcome |
|---|---|---|---|---|
| Hooks not executable | The committed execute bit was lost — archive extraction, a Windows checkout, or `core.fileMode = false` | `hint: The '.githooks/<name>' hook was ignored because it's not set as executable.` | Not run | Command succeeds; no evidence until `setup.sh` restores the bit |
| Stale fsmonitor path | Clone moved after provisioning, or `$(pwd)` captured from a sub-directory | `fatal: cannot exec '<path>/.githooks/fsmon': No such file or directory` | Not run | Command continues; no fsmon evidence |
| Blocked `post-commit` artefact | Target path is a directory or read-only | `cannot create <path>: Is a directory` | 2 (status of `sort`) | Commit created, exit 0 |
| Blocked `reference-transaction` artefact | Same | `cannot create <path>: Is a directory` then `fatal: ref updates aborted by hook` | 2 | Commit **not** created, exit 128 |
| No work tree | Hook run outside a repository | `fatal: not a git repository` from `rev-parse`, then a write to `/AINF3190-<name>.txt` | 0 when the root is writable | Out-of-tree file, or a silent failure |
| fsmonitor protocol unimplemented | Every fsmonitor consultation | `warning: Empty last update token.` | 0 | Full index scan; command succeeds |

## 4.6 Detailed Process Flows for Core Features

Each core feature is one link in the same three-line body or one provisioning step, so the flows below trace the decision logic *inside* a feature rather than repeat the journeys of 4.2. Every diagram maps to named requirements from 2.8.

### 4.6.1 F-001 Tracked Hook Activation and Provisioning

The provisioning flow is three writes in a fixed order with no verification. The interesting property is that each write has an implicit guard the script never checks.

```mermaid
flowchart LR
    A["Operator at the work-tree top level"] --> B["Step 1: chmod +x .githooks/* (idempotent)"]
    B --> C["Step 2: git config core.hooksPath .githooks"]
    C --> D["Step 3: git config core.fsmonitor absolute path"]
    D --> E(["Exit 0; no verification step"])
    G1["Implicit guard: caller at the top level"] -.->|"not checked"| B
    G2["Implicit guard: .git/config writable"] -.->|"not checked"| C
    G3["Implicit guard: clone location stable"] -.->|"not checked"| D
```

| Step | Precondition taken for granted | Postcondition when it holds | Requirements |
|---|---|---|---|
| `chmod +x .githooks/*` | The glob resolves from the caller's directory | No mode change: all five files are already 0755 from the index, so the line only restores the bit if a transport dropped it | `F-001-RQ-001`, `F-001-RQ-005` |
| `core.hooksPath = .githooks` | `.git` is writable and the directory is committed | Git resolves hooks from the tracked directory | `F-001-RQ-002` |
| `core.fsmonitor = $(pwd)/.githooks/fsmon` | The clone will not move, and the caller is at the top level | Git execs `fsmon` on every index-refresh consultation | `F-001-RQ-003` |
| Repetition of all three | None | One value per key and an unchanged tracked tree, however many times it runs | `F-001-RQ-004` |

### 4.6.2 F-002 Hook Dispatch Diagnostics

Identity is derived at run time from the path Git used to invoke the file, so the marker and the artefact can never disagree about which hook ran.

```mermaid
flowchart TD
    F{"File name is a genuine Git hook name?"} -->|"yes"| A["Git dispatches .githooks/name"]
    F -->|"no"| G["Git never dispatches the file"]
    A --> B["$0 holds the invoked path"]
    B --> C["basename $0 yields the hook name"]
    C --> D["echo AINF3190 HOOK name ran redirected to stderr"]
    D --> E{"Capture starts next?"}
    E -->|"always: line 3 follows line 2"| H(["Marker survives any capture failure"])
```

| Property | Behaviour | Requirements |
|---|---|---|
| Identity source | `basename "$0"`; no body hard-codes its own name, and a copy saved as `pc` reports `pc` | `F-002-RQ-003` |
| Stream | Standard error only; standard output stays empty, which is what leaves the fsmonitor handshake unimplemented | `F-002-RQ-001`, `F-002-RQ-004` |
| Multiplicity | One line per dispatch: two per reference update, one per index-refresh consultation | `F-002-RQ-002` |
| Coverage bound | Only the five committed names are dispatched, so unprobed events stay silent | `F-002-RQ-002` |

### 4.6.3 F-003 Environment Identifier Capture

```mermaid
flowchart LR
    ENV["Hook process environment<br/>NAME=value pairs"] --> E1["env: one line per variable"]
    E1 --> E2["cut -d= -f1: keep the field before the first ="]
    E2 --> E3["sort: order under the inherited locale"]
    E3 --> E4{"Any variables exported?"}
    E4 -->|"yes"| E5(["One identifier per line"])
    E4 -->|"no"| E6(["Empty artefact, valid format"])
    E2 -.->|"values discarded inside the pipe"| X["No value reaches disk, a log or another process"]
    E1 -.->|"never read"| Y["argv, stdin, ref names, object ids"]
```

| Stage | Transformation | Failure or edge behaviour | Requirements |
|---|---|---|---|
| `env` | Dumps the inherited environment once per dispatch | Empty environment yields an empty artefact | `F-003-RQ-001` |
| `cut -d= -f1` | Keeps the name field, so a value containing `=` still reduces correctly | A value containing a newline leaves continuation text on its own line, indistinguishable from a name | `F-003-RQ-002` |
| `sort` | Imposes comparable order | Order depends on the inherited locale because `LC_ALL` is not pinned | `F-003-RQ-003` |
| Whole pipeline | Reads only the environment | Arguments, stdin and repository identifiers are never captured | `F-003-RQ-004` |

### 4.6.4 F-004 Hook-Attributed Evidence Placement

```mermaid
flowchart TD
    A["Hook line 3 runs"] --> B["basename $0"]
    A --> C["git rev-parse --show-toplevel"]
    B --> D["Name = AINF3190- + hook name + .txt"]
    C --> E{"A top-level path returned?"}
    E -->|"yes: inside a work tree"| F["Target = top level / Name"]
    E -->|"no: bare repository or none"| G["Target = / Name"]
    D --> F
    D --> G
    F --> H{"Write permitted?"}
    H -->|"yes"| I(["Artefact replaced; prior content lost"])
    H -->|"no"| J(["Redirect error, hook exits 2, marker already printed"])
    G --> K(["Out-of-tree write when privileged, otherwise silent failure"])
```

| Decision | Rule | Requirement |
|---|---|---|
| Name construction | Prefix from the ticket, middle from `basename "$0"`, `.txt` suffix | `F-004-RQ-001`, `F-004-RQ-004` |
| Directory resolution | Asked of Git at dispatch time, so a commit issued from a sub-directory still lands at the repository root | `F-004-RQ-002` |
| Write semantics | Single redirection replaces content, so one file per hook regardless of dispatch count | `F-004-RQ-003` |

### 4.6.5 F-005 Non-Intrusive Git Operation

The guarantee is a property of the absent control flow: the body has no conditional and no `exit`, so the hook's status is the status of `sort`, and only one hook class lets Git act on it.

```mermaid
flowchart TD
    A(["Capture pipeline finished"]) --> B{"Body contains a conditional or exit?"}
    B -->|"no"| C["Hook status equals the status of the final sort"]
    C --> D{"Artefact target writable?"}
    D -->|"yes"| E["sort exits 0"]
    D -->|"no"| F["sort exits 2"]
    E --> G(["Git operation unaffected"])
    F --> H{"Which hook class?"}
    H -->|"post-commit, post-checkout, post-merge"| I(["Git ignores the status; operation completes with its marker"])
    H -->|"reference-transaction"| J(["Git honours the status; ref update aborted, exit 128"])
```

| Condition | Guarantee | Requirement |
|---|---|---|
| Target writable | Every probed Git command exits 0 | `F-005-RQ-001` |
| Capture fails after the marker | The marker remains, so the failure is diagnosable | `F-005-RQ-002` |
| Any condition | No network call, credential read or write outside the artefact path | `F-005-RQ-003` |
| Any condition | The inherited environment is read and never modified | `F-005-RQ-004` |

### 4.6.6 F-006 Fixture Intent and Use Restriction

This feature has no runtime flow: nothing in the checkout reads `readme.md`. Its flowchart is a governance gate, and the dashed edge records that the gate is advisory.

```mermaid
flowchart TD
    A(["Reader or reviewer opens the clone"]) --> B["readme.md names the ticket, the subject, the restriction and the one-time activation command"]
    B --> C{"Is the intended use this ticket's QA exercise?"}
    C -->|"yes"| D["Provision the clone from the repository root and exercise it (W-1, W-2)"]
    C -->|"no"| E(["Use is outside the stated purpose; no licence grants reuse terms"])
    B -.->|"declarative: nothing reads or enforces this"| F(["No effect on any other flow"])
```

| Statement carried | Effect | Requirement |
|---|---|---|
| Ticket and subject under test | Ties the `AINF3190-` prefix in every marker and artefact name to an authorised purpose | `F-006-RQ-001` |
| "Do not use for anything else." | Bounds interpretation of the fixture; not enforced | `F-006-RQ-002` |
| "Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/." | Delivers the third stated effect: the one-time command, its required working directory and its target directory, and points the reader from the governance record at the provisioning feature (`F-001`); nothing executes or validates it | `F-006-RQ-003` |

## 4.7 Diagram Index and Requirement Traceability

This index maps every diagram in the section to the workflow or feature it documents, the requirements it evidences, and the prompt's required-diagram categories.

### 4.7.1 Diagram Index

| ID | Diagram | Sub-section | Workflow or feature | Requirements evidenced | Required-diagram category |
|---|---|---|---|---|---|
| `D-1` | Actor and component view | 4.1.3 | All | `F-001` … `F-006` | High-level system workflow |
| `D-2` | End-to-end journey with decision points | 4.2.1 | `W-2`, `W-4` | `F-002-RQ-001` … `F-005-RQ-001` | High-level system workflow |
| `D-3` | Provisioning process | 4.2.2 | `W-1` / `F-001` | `F-001-RQ-001` … `F-001-RQ-005` | Detailed process flow |
| `D-4` | Dispatch and evidence capture | 4.2.3 | `W-2` / `F-002`, `F-003`, `F-004` | `F-003-RQ-001`, `F-004-RQ-002`, `F-005-RQ-001` | Detailed process flow |
| `D-5` | Evidence review and cleanup | 4.2.4 | `W-4` | `F-002-RQ-002`, `F-003-RQ-002`, `F-004-RQ-003` | Detailed process flow |
| `D-6` | Integration surfaces and data flow | 4.3.1 | All integration crossings | `F-001-RQ-002`, `F-001-RQ-003`, `F-003-RQ-002` | Data flow between systems |
| `D-7` | Commit integration sequence | 4.3.3 | `W-2`, `W-3` | `F-002-RQ-002`, `F-004-RQ-003` | Integration sequence diagram |
| `D-8` | Branch switch and merge integration sequence | 4.3.4 | `W-2`, `W-3` | `F-002-RQ-002` | Integration sequence diagram |
| `D-9` | Reference-update event flow | 4.3.5 | `W-3` | `F-002-RQ-002`, `F-003-RQ-004`, `F-005-RQ-001` | Event processing flow |
| `D-10` | Clone state model | 4.5.1 | `W-1`, `W-2`, `W-5` | `F-001-RQ-001` … `F-005-RQ-002` | State transition diagram |
| `D-11` | Error handling flowchart | 4.5.5 | `W-5` | `F-005-RQ-001`, `F-005-RQ-002`, `F-004-RQ-002` | Error handling flowchart |
| `D-12` | F-001 provisioning guards | 4.6.1 | `F-001` | `F-001-RQ-001` … `F-001-RQ-005` | Detailed process flow |
| `D-13` | F-002 marker derivation | 4.6.2 | `F-002` | `F-002-RQ-001` … `F-002-RQ-004` | Detailed process flow |
| `D-14` | F-003 capture pipeline | 4.6.3 | `F-003` | `F-003-RQ-001` … `F-003-RQ-004` | Detailed process flow |
| `D-15` | F-004 placement decisions | 4.6.4 | `F-004` | `F-004-RQ-001` … `F-004-RQ-004` | Detailed process flow |
| `D-16` | F-005 exit-status path | 4.6.5 | `F-005` | `F-005-RQ-001` … `F-005-RQ-004` | Error handling flowchart |
| `D-17` | F-006 intent gate | 4.6.6 | `F-006` | `F-006-RQ-001` … `F-006-RQ-003` | Governance flow (declarative only) |

### 4.7.2 Requirement Coverage

| Feature | Requirements | Diagrams covering them |
|---|---|---|
| `F-001` | `F-001-RQ-001` … `F-001-RQ-005` | `D-3`, `D-10`, `D-12` |
| `F-002` | `F-002-RQ-001` … `F-002-RQ-004` | `D-2`, `D-7`, `D-8`, `D-9`, `D-13` |
| `F-003` | `F-003-RQ-001` … `F-003-RQ-004` | `D-4`, `D-6`, `D-14` |
| `F-004` | `F-004-RQ-001` … `F-004-RQ-004` | `D-4`, `D-5`, `D-9`, `D-15` |
| `F-005` | `F-005-RQ-001` … `F-005-RQ-004` | `D-2`, `D-11`, `D-16` |
| `F-006` | `F-006-RQ-001` … `F-006-RQ-003` | `D-17` |

All 24 requirements in 2.8 appear in at least one diagram. Every decision diamond in this section corresponds to a branch that exists in the code or was directly observed: the provisioning location check, the work-tree resolution check, the write-permission check, the hook-class check, and the dispatch-reached check. No diagram introduces a branch the fixture does not have — in particular, none shows a retry, a queue, a network hop or an authorization decision, because the checkout contains none.

## 4.8 References

- `readme.md` — five-line intent statement (218 bytes) that names ticket AINF-3190, the subject under test and the use restriction, and whose fifth line documents the one-time activation command from the repository root against `.githooks/`; the declarative basis of `F-006` (including `F-006-RQ-003`) and of `W-6`.
- `setup.sh` — the three provisioning commands (`chmod +x .githooks/*`, `git config core.hooksPath .githooks`, `git config core.fsmonitor "$(pwd)/.githooks/fsmon"`), the entire `W-1` flow and `F-001`.
- `.githooks/` — folder holding the five byte-identical hook bodies (md5 `56261703061837e3c94d26a19b08b473`), each committed at index mode 100755, that implement `F-002` to `F-005`.
- `.githooks/fsmon` — the program registered as `core.fsmonitor`; source of the fsmon dispatch path, the empty-token warning and the `AINF3190-fsmon.txt` artefact.
- `.githooks/post-checkout` — hook dispatched on branch switch; source of the `post-checkout` marker and artefact in `D-8`.
- `.githooks/post-commit` — hook dispatched after a commit; source of the commit-path flow in `D-7` and of the exit-status observations in 4.5.6.
- `.githooks/post-merge` — hook dispatched after a merge; source of the merge path in `D-8`.
- `.githooks/reference-transaction` — the only hook whose exit status Git honours; source of `W-3`, `D-9` and the abort path `fatal: ref updates aborted by hook`.
- `.git/config` — repository-local configuration inspected in this checkout, where `core.hooksPath` and `core.fsmonitor` are absent until provisioning and where the two keys appear after it.
- `.git/hooks/` — contains only stock `*.sample` files, confirming that Git's default hook lookup location holds no probe code and that `core.hooksPath` is what redirects dispatch.
- `blitzy/documentation/Technical Specifications.md` and `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked Markdown records; they take part in no workflow stage, appear in no diagram and are executed by nothing.
- Work-tree top level (generated at run time) — the five `AINF3190-<hook name>.txt` artefacts, observed with 20–25 lines each and no `=` characters, untracked in `git status`.

No web sources were consulted; every statement in this section rests on the tracked files above and on behaviour reproduced in disposable clones of this repository.

# 5. System Architecture

## 5.1 High-Level Architecture

### 5.1.1 System Overview

**Architecture style.** The system is an **event-driven, process-per-event hook instrumentation layer installed onto the Git client**, provisioned by a one-shot imperative bootstrap. It has no server, no daemon, no library, no database and no network surface. Every architecture decision follows from two facts visible in the checkout: the whole fixture is seven tracked paths (`setup.sh`, `readme.md`, and the five files under `.githooks/`) inside a nine-path checkout whose remaining two paths are the prose records under `blitzy/documentation/`, and the behaviour to be observed is the *surrounding job's* process environment as seen from inside a Git child process.

Structurally the system is two tiers that never run concurrently:

| Tier | Trigger | Durability | Implementation |
|---|---|---|---|
| Control plane — provisioning | One explicit human or CI action per clone | Persistent: writes the two `.git/config` keys; the hook modes are already committed and need no write | `setup.sh`, four lines of POSIX shell |
| Data plane — dispatch and capture | Every Git command Git decides to dispatch a hook for | Ephemeral process, persistent artefact | The five `.githooks/*` scripts, one Git blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f` |

The architecture is **stateless and idempotent**. A dispatch is a fresh `/bin/sh` process that inherits no memory of earlier dispatches; the only carried state is what provisioning wrote into `.git/config` and what the previous dispatch of the same hook left in its artefact file. Re-running the bootstrap rewrites identical values, so provisioning converges rather than accumulates (verified: `git config --local --list` after `sh setup.sh` shows exactly one `core.hookspath` and one `core.fsmonitor` entry, and `git status --porcelain` reports nothing).

**Rationale for this style.** Three options existed for placing probe code where Git would run it; the choice is recorded in the repository's own history and layout.

- **Chosen — tracked directory plus `core.hooksPath`.** Probe code lives in the version-controlled `.githooks` directory and Git is redirected to it. The probe is reviewable in diffs, identical across clones, and updateable by a normal `git pull`, because the single tracked copy is the only copy. `setup.sh` line 3 does the redirection.
- **Rejected — copying scripts into `.git/hooks`.** That directory is untracked and per-clone; copies drift, cannot be reviewed, and leave no record of which hook fired. `.git/hooks` in this checkout contains only the 14 stock `*.sample` files, confirming nothing is installed there.
- **Rejected — an external observer (wrapper script, CI plug-in, or re-exec of the job under instrumentation).** The subject under test is the environment a hook inherits *inside* the job's process tree; anything outside that tree observes a different environment. Capture must therefore execute as Git's own child process, which is exactly what a hook is.

**Key architectural principles and patterns.**

1. **Configuration over replication.** One tracked directory, one configuration key. `git config core.hooksPath .githooks` (`setup.sh` line 3) is the entire activation mechanism for four of the five hooks.
2. **One implementation, many identities.** The five hooks are one Git blob; behaviour cannot drift between entry points. Identity is derived at run time from `basename "$0"`, so the file name is the only difference between hooks — a pattern used instead of any shared library or sourcing mechanism, which POSIX shell without modules cannot provide.
3. **Data minimisation.** The capture pipeline keeps the field before the first `=` and discards every value, then sorts (`hooks` line 3: `env | cut -d= -f1 | sort`). Verified on produced artefacts: zero characters `=` present, 22–25 identifier lines each.
4. **Late binding of location.** The artefact directory is asked of Git at dispatch time (`git rev-parse --show-toplevel`), never hard-coded, so the artefact lands at the top level of whichever work tree runs the hook, independent of the issuing directory (verified from a nested sub-directory).
5. **Observe, never interfere.** No hook body contains a conditional, `set -e`, `trap` or `exit`; the diagnostic marker is emitted before the capture begins. Every Git operation exercised with hooks active — `status`, `checkout -b`, `commit`, `merge --no-ff` — exited 0.
6. **Degrade rather than fail.** The `fsmon` script does not implement Git's fsmonitor protocol, so Git warns `Empty last update token.` and falls back to a full index scan; the dispatch still occurs and its evidence is still written. The architecture tolerates a partially-conforming component instead of failing the operation.
7. **Explicit, out-of-band provisioning.** `readme.md` line 5 documents the one-time `sh setup.sh` run and its working directory, but nothing executes it: no CI definition and no hook invokes it. Activation is a deliberate operator action, which keeps an unprovisioned clone inert even though its hooks are already executable.

**System boundaries.**

| Boundary | Inside the system | Outside the system |
|---|---|---|
| Code | `setup.sh` and the five `.githooks/*` scripts (7 fixture paths within the 9 tracked paths; the five hooks are mode 100755 at rest, `setup.sh` is invoked as `sh setup.sh`) | Git binary and its hook dispatcher; `/bin/sh` and the coreutils it calls (`chmod`, `pwd`, `env`, `cut`, `sort`, `basename`); the two `blitzy/documentation/` prose records, which carry no architecture |
| Configuration | Two repository-local keys written by the bootstrap | The rest of `.git/config`; global and system Git configuration |
| Data | Up to five `AINF3190-<hook name>.txt` files at the work-tree top level; the sorted identifier lists inside them | The invoking job's environment block (read, never modified); any consumer that compares or asserts on the artefacts |
| Process | The hook child process for the duration of one dispatch | The Git process that spawned it; the shell session that ran `setup.sh` |

**Major interfaces.**

| ID | Interface | Direction | Contract observed |
|---|---|---|---|
| I-1 | Operator or CI runner → `setup.sh` | Inbound control | Invoked as `sh setup.sh` (file is stored mode 100644, not executable); must run from the work-tree top level, as `readme.md` line 5 states; exit 0 |
| I-2 | `setup.sh` → `.git/config` | Outbound write | Sets `core.hooksPath=.githooks` and `core.fsmonitor=<absolute>/ .githooks/fsmon`; idempotent |
| I-3 | Git → hook process | Inbound event | Git executes the hook by path; supplies argv, stdin, the inherited environment and the work directory. Verified: `fsmon` received 2 arguments (protocol version `2`, empty token) |
| I-4 | Hook → standard error | Outbound diagnostic | Fixed marker `AINF3190 HOOK <hook name> ran`, one per dispatch, emitted before capture |
| I-5 | Hook → work-tree top level | Outbound evidence | Truncating write of `AINF3190-<hook name>.txt`; last dispatch wins |
| I-6 | Hook ← process environment | Inbound read | `env` read once per dispatch, reduced to sorted identifiers, no value persisted |
| I-7 | Evidence artefact → external consumer | Outbound consumption | Plain text, one identifier per line; read and judged outside this repository |

Explicitly **outside** the system's scope: `pre-commit`, `commit-msg`, `pre-push`, `pre-rebase` and every receive-side hook (`.githooks` holds five names only); any assertion or comparison logic (no tests exist); any network, credential or third-party service call (none is referenced by any of the seven fixture paths).

### 5.1.2 Core Components

| Component Name | Primary Responsibility | Key Dependencies | Integration Points |
|---|---|---|---|
| **C-01 Activation bootstrap** (`setup.sh`) | Confirm the committed execute bit on the tracked hook suite and route Git's hook and fsmonitor lookups into it; the single entry point a user invokes | `/bin/sh`, `chmod`, `pwd`, `git config`; a work-tree top level as working directory | I-1 (invoked), I-2 (writes `.git/config`); consumes no input data |
| **C-02 Probe hook suite** (`.githooks/fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction`) | On each dispatch, announce itself on standard error and rewrite its own artefact with the sorted environment identifiers | `/bin/sh`, `env`, `cut`, `sort`, `basename`, `git rev-parse`; the execute bit committed with the hooks and restorable by C-01 | I-3 (invoked by Git), I-4 (marker), I-5 (artefact write), I-6 (environment read) |
| **C-03 Repository-local configuration** (`.git/config` keys `core.hooksPath`, `core.fsmonitor`) | Persist the routing decision across Git invocations; the only durable state the system creates | Git's configuration reader; write access to `.git/config` | I-2 (written by C-01); read by C-04 on every command |
| **C-04 Git dispatch layer** (`git`, observed 2.43.0) | External host runtime: selects which hooks fire, executes them as child processes, interprets their exit status | The invoked Git subcommand; a configured or default hook directory | I-3 to C-02; consumes C-03; carries the work-tree top level used by I-5 |
| **C-05 Evidence artefact store** (`AINF3190-<hook name>.txt`, ≤5 files) | Hold the most recent capture per hook — the deliverable the ticket is measured on | A writable work-tree top level; the capture pipeline in C-02 | I-5 (written), I-7 (read externally) |
| **C-06 Intent constraint record** (`readme.md`) | Record the ticket, the subject under test, the prohibition on other use, and the one-time activation instruction; the governing scope statement no code reads | None | None — documentation only; constrains how every other component may be used |

**Critical considerations per component.**

| Component | Critical consideration | Evidence |
|---|---|---|
| C-01 | Working-directory sensitive: the `chmod +x .githooks/*` glob and the `$(pwd)`-derived fsmonitor path resolve against the caller's directory, and the script still exits 0 from a sub-directory, where the fsmonitor value is wrong | `setup.sh` lines 2 and 4; recorded in 1.2.1 and 2.10 |
| C-01 | Stores a machine- and location-specific absolute path, so moving the clone breaks the fsmonitor entry while `core.hooksPath` keeps working | `.git/config` shows `core.fsmonitor=/tmp/hookprobe/.githooks/fsmon` after provisioning in the probe |
| C-02 | `fsmon` is a protocol stub: it ignores its argv and writes nothing to standard output, so Git degrades to a full index scan and warns on every command | `warning: Empty last update token.` observed on `status`, `checkout` and `merge` |
| C-02 | Exit status is that of the final `sort`; for `reference-transaction` a non-zero status aborts the reference update, the only path by which the fixture can block Git | 2.6.2 records `fatal: ref updates aborted by hook`, exit 128, when the top level was read-only |
| C-03 | `.git/config` is per-clone and untracked: nothing in the repository records that provisioning happened | `.git/config` in the pristine checkout contains neither key |
| C-04 | Git determines dispatch multiplicity — `reference-transaction` fires twice per ref update (prepared and committed), collapsing into one artefact by overwrite | Two `AINF3190 HOOK reference-transaction ran` lines per `commit`, `checkout -b` and `merge` |
| C-05 | Artefacts are untracked and never cleaned; no `.gitignore` exists, and each dispatch truncates rather than appends, so there is no history | `git status` reports the files as untracked; file sizes 286–353 bytes across runs |
| C-06 | Imposes a hard scope restriction — the fixture may not be reused for any other purpose — and its line 5 is the only statement of how to activate the hooks | `readme.md`: "Do not use for anything else." and "Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/." |

### 5.1.3 Data Flow Description

**Provisioning flow (one-shot, control plane).** An operator or CI step runs `sh setup.sh` from the work-tree top level. The script resolves `.githooks/*` against the current directory and confirms the executable bit on all five hooks, which the index already records at 100755, so no mode changes; it then writes `core.hooksPath` as the relative path `.githooks` and `core.fsmonitor` as an absolute path built from `$(pwd)`. Both writes are repository-local, so the flow terminates inside `.git/config`. No data is read; nothing is emitted on success. The flow is idempotent, and its only outputs are two configuration values — no mode bit changes and no tracked file is modified.

**Dispatch flow (per Git command, data plane).** Git reads `core.hooksPath` (C-03), determines which hook names the current operation requires, and executes each matching script by absolute path as a child process, passing argv, stdin, the inherited environment and the work directory. The hook emits its marker on standard error first, then runs the capture pipeline: `env` produces `NAME=VALUE` lines, `cut -d= -f1` keeps the leading field, `sort` orders the result, and the truncating redirection `>` writes it to `<working-copy top level>/AINF3190-<hook name>.txt`. The Git operation then continues under its normal rules, with the hook's exit status as its only influence.

**Observed dispatch sets** (probe copy, hooks active):

| Git operation | Hooks dispatched, in order | Artefacts written |
|---|---|---|
| `git status` | `fsmon` (warns `Empty last update token.`) | `AINF3190-fsmon.txt` |
| `git checkout -b <branch>` | `reference-transaction` ×2, then `post-checkout` | `AINF3190-reference-transaction.txt`, `AINF3190-post-checkout.txt` |
| `git commit` | `fsmon`, `reference-transaction` ×2, then `post-commit` | `AINF3190-fsmon.txt`, `AINF3190-reference-transaction.txt`, `AINF3190-post-commit.txt` |
| `git merge --no-ff` | `fsmon` ×4, `reference-transaction` ×2, then `post-merge` | `AINF3190-fsmon.txt`, `AINF3190-reference-transaction.txt`, `AINF3190-post-merge.txt` |

**Consumption flow (out of repository).** A human or an external harness lists the `AINF3190-*.txt` files present — the set itself is the coverage result — and reads each file to see which identifiers that hook's environment exposes. No in-repository code reads the artefacts, and no component deletes them.

```mermaid
flowchart LR
    Op["Operator / CI<br/>sh setup.sh"] -->|"2 config keys (modes already committed)"| Cfg[".git/config<br/>core.hooksPath, core.fsmonitor"]
    Cfg -->|"read on each command"| Git["Git dispatch layer"]
    Git -->|"fork + exec with argv, env, cwd"| Hook["Probe hook process<br/>one per dispatch"]
    Env["Inherited job environment<br/>(NAME=VALUE block)"] -->|"read via env"| Hook
    Hook -->|"marker line"| Err["Standard error<br/>AINF3190 HOOK name ran"]
    Hook -->|"names only, sorted, truncate"| Store["Work-tree top level<br/>AINF3190-name.txt"]
    Store -->|"plain-text read"| Consumer["Out-of-repository consumer"]
```

**Transformation points.**

| ID | Transformation | Input | Output | Where |
|---|---|---|---|---|
| T-1 | Hook identity resolution | `$0` (path Git executed) | Bare hook name used for both the marker and the file name | Hook lines 2–3, `basename "$0"` |
| T-2 | Environment reduction | `NAME=VALUE` lines from `env` | Sorted unique identifier list, all values dropped | Hook line 3, `cut -d= -f1 \| sort` |
| T-3 | Location resolution | Current working directory | Absolute work-tree top level | Hook line 3, `git rev-parse --show-toplevel` |
| T-4 | Configuration rendering | `$(pwd)` and literal `.githooks` | Relative hook path plus absolute fsmonitor path | `setup.sh` lines 3–4 |
| T-5 | Argument handling | fsmon argv (protocol version, prior token) | Discarded — deliberately unconsumed, producing the `Empty last update token.` warning | `.githooks/fsmon` (no argv use) |

**Key data stores and caches.** There is no cache, no queue and no database. Three stores exist:

- `.git/config` — durable, mutable, repository-local; holds the two routing keys; written only by C-01.
- `AINF3190-<hook name>.txt` at the work-tree top level (≤5 files) — durable, mutable, truncate-on-write; the only evidence store; last-write-wins per hook, so multiplicity (two `reference-transaction` dispatches per ref update) collapses to one file.
- The Git index — read by Git itself rather than by this system; `fsmon` was wired intending to accelerate it, but because the script never answers the fsmonitor protocol Git performs the full scan instead.

### 5.1.4 External Integration Points

| System Name | Integration Type | Data Exchange Pattern | Protocol/Format |
|---|---|---|---|
| **Git client** (`git` 2.43.0 on the verification host) | Host runtime / event source — the platform the system extends | Synchronous callback: Git execs the hook and waits for it to exit before continuing the operation | Process execution; hook resolution via `core.hooksPath` and `core.fsmonitor`; fsmonitor protocol v2 invoked but unanswered |
| **Repository-local Git configuration** (`.git/config`) | Configuration store | Write-once per clone, read before every command | Git config (INI-like) file; two keys set by `setup.sh` |
| **POSIX shell and coreutils** (`/bin/sh`, `chmod`, `pwd`, `env`, `cut`, `sort`, `basename`) | Runtime dependency / platform | Synchronous in-process command invocation, one call per use | POSIX shell semantics, text on streams, process exit status |
| **Invoking job or CI environment** | Evidence source | Read-only pull once per dispatch; nothing written back, no variable exported, unset or rewritten | Process environment block (`NAME=VALUE` strings) |
| **Out-of-repository consumer** (human reviewer or external harness) | Downstream consumer | Pull: lists the artefact set and reads the files; no notification or callback | Plain text, one identifier per line, UTF-8, at the work-tree top level |
| **Operator or CI runner invoking `sh setup.sh`** | Control plane | Explicit one-shot command per clone, documented in `readme.md` line 5; no scheduled or automatic invocation exists | Command line; exit status 0 |

**SLA requirements for these integrations.**

| Integration | SLA or guarantee | Basis |
|---|---|---|
| Git client → probe hooks | No dispatch latency budget and no availability target is defined anywhere in the repository; the design guarantee is non-interference — hooks must not change the operation's outcome | Absence of any timing configuration or test; F-005 in 2.6 |
| Hook → work-tree artefact | Evidence exists after the dispatch iff the work-tree top level is writable; the only documented exception is `reference-transaction`, whose failed write aborts the reference update | Observed exit 0 for `status`/`checkout`/`commit`/`merge`; read-only top level produced `fatal: ref updates aborted by hook`, exit 128 (2.6.2) |
| Hook → standard error | Exactly one marker line per dispatch, emitted before capture so it survives a failed write | Fixed first statement of every hook body |
| Bootstrap → Git configuration | Idempotent: repeated runs leave one entry per key, an unmodified tracked tree, and exit 0 | Verified by comparing `git config --local --list` and `git status --porcelain` before and after |
| Artifact → consumer | No freshness or completeness guarantee beyond last-dispatch: files are truncated in place with no timestamp, no append and no rotation | `>` redirection on hook line 3; artefact sizes varied (286–353 bytes) across runs |

No external integration in this system carries a network protocol, credential, authentication token or third-party availability dependency: none of the seven fixture paths performs a network request or contacts a service.

## 5.2 Component Details

### 5.2.1 C-01 Activation Bootstrap (`setup.sh`)

**Purpose and responsibilities.** Converts a fresh clone into a provisioned clone in one command, and is the only component a user invokes directly. It has three responsibilities and no others: confirm the executable bit that the tracked hook directory already carries, point Git's hook lookup at that directory, and register `fsmon` as the fsmonitor program.

| Attribute | Detail |
|---|---|
| Source | `setup.sh`, four lines, 118 bytes, tracked as blob `8c771c899774324ce7289db1ed10587f3a3ce794`, mode 100644 |
| Technologies | POSIX shell (`#!/bin/sh`); the external commands `chmod`, `pwd` and `git config`; no framework, no dependency manifest |
| Key interfaces | I-1 inbound: `sh setup.sh` from the work-tree top level. I-2 outbound: two repository-local `git config` writes. No arguments, no options, no stdin, no stdout |
| Data persistence | Writes two keys in `.git/config`. The five hook mode bits are already 100755 in the index, so no mode changes and no tracked file is modified; the component creates no files and holds no state |
| Failure signalling | None beyond tool exit status: the script emits no output on success and, critically, still exits 0 when `chmod` reports `cannot access '.githooks/*'` from a sub-directory |

**Behaviour, line by line.**

| Line | Statement | Architectural effect |
|---|---|---|
| 1 | `#!/bin/sh` | Binds the script to the POSIX shell dialect; the interpreter is selected by the host, not the repository |
| 2 | `chmod +x .githooks/*` | Confirms the executable bit Git requires before it will run a hook. The bit is committed at 100755, so the line is an idempotent no-op on a normal clone and repairs only a mode a transport discarded; the glob resolves against the *caller's* directory, which is why the script must run from the top level |
| 3 | `git config core.hooksPath .githooks` | Redirects hook lookup using a **relative** path, so the routing survives the clone being moved |
| 4 | `git config core.fsmonitor "$(pwd)/.githooks/fsmon"` | Registers the fsmonitor program using an **absolute** path captured at provisioning time, so this wiring does not survive relocation |

**Scaling considerations.** The bootstrap is per clone and has no coordination with any other clone, so provisioning scales linearly with clone count and requires no shared state. Its cost is constant and negligible (three external commands, of which the first changes nothing). Its scaling weakness is locational rather than volumetric: the absolute fsmonitor path binds one clone to one filesystem position, and the relative glob binds the invocation to one working directory. Repository history shows the script arrived without the `chmod` line (`5f71619`), gained it in `a9012e1` together with a duplicated copy of the whole block, was corrected to its present four-line form in `b0f509d`, and saw the hook modes it targets raised from 100644 to 100755 in `4ce5183`.

### 5.2.2 C-02 Probe Hook Suite (`.githooks/*`)

**Purpose and responsibilities.** For each hook entry point Git dispatches, announce the dispatch on standard error and rewrite one artefact holding the sorted names of the environment variables the dispatch inherited. Five files implement this: `fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction`.

| Attribute | Detail |
|---|---|
| Source | Five files, each 148 bytes and three lines; all identical, md5 `56261703061837e3c94d26a19b08b473`, one Git blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`, stored 100755 |
| Technologies | POSIX shell only; `echo`, `env`, `cut`, `sort`, `basename`, `git rev-parse`. No function, loop, conditional, `set -e`, `trap`, `exit`, array or sourcing |
| Key interfaces | I-3 inbound: Git execs the file by path with argv, stdin, environment and cwd (argv and stdin are ignored). I-4 outbound: one marker line on stderr. I-5 outbound: one truncating file write. I-6 inbound: one read of the process environment |
| Data persistence | Exactly one artefact per hook name at the work-tree top level, overwritten in place; the script keeps no other state |
| Failure semantics | Exit status is that of the final `sort`. Git ignores a non-zero status for the three `post-*` hooks and for fsmon, but treats it as an abort for `reference-transaction` |

**Why five byte-identical files instead of one shared script.** POSIX shell offers no module mechanism, so shared behaviour is expressed by keeping the implementations identical rather than by importing. Identity is then carried entirely by the file name through `basename "$0"`, which means the marker text, the artefact name and the artefact contents all follow automatically from whatever name the file is given — including a copy saved under a new name.

**Per-hook characteristics.**

| Hook | Role in the dispatch set | Dispatches observed | Notes |
|---|---|---|---|
| `fsmon` | Registered as `core.fsmonitor` rather than through `hooksPath`; intended to accelerate the Git index | On `status`, `checkout`, `commit`, `merge` — up to four times per merge | Invoked with two arguments (protocol version `2`, empty token); writes nothing to stdout, so Git warns `Empty last update token.` and performs a full index scan. Functions as an invocation detector, not a monitor |
| `post-checkout` | Evidence for branch switches and file checkouts | Once per successful `checkout -b` | Fires after the work tree is updated |
| `post-commit` | Evidence for commits | Once per `commit`, after the commit object exists | Runs after the commit is recorded, so the artefact it writes is never part of the commit |
| `post-merge` | Evidence for merges | Once per successful `merge --no-ff` | Environment at merge time included transient Git-internal identifiers such as `GITHEAD_<sha>` |
| `reference-transaction` | Evidence for every reference update | Twice per ref update (prepared and committed phases) | The only hook whose failure can block Git; both dispatches overwrite the same artefact, so multiplicity is not visible in the evidence |

**Scaling considerations.** Cost per dispatch is one shell process plus four coreutils processes — negligible in absolute terms but multiplied by dispatch multiplicity: a single merge in the probe produced four `fsmon`, two `reference-transaction` and one `post-merge` dispatch. The suite does not scale by adding hooks alone: a new entry point requires a new file, and because the body is byte-identical, a new file inherits the behaviour automatically but also inherits every limitation. The material scaling limit is that the artefacts are *overwritten*, so evidence volume does not grow with the number of dispatches — coverage scales, history does not. Concurrent Git processes in one work tree race on the same five file names.

### 5.2.3 C-03 Repository-Local Configuration (`.git/config`)

**Purpose and responsibilities.** The system's only durable state. It carries the routing decision that makes an inert tracked script directory live, and it is re-read by Git on every command.

| Attribute | Detail |
|---|---|
| Source | `.git/config` in each clone; the pristine checkout contains neither key, proving provisioning is external to the tracked content |
| Technologies | Git's own configuration reader; keys are written by `git config` in repository-local scope |
| Key interfaces | I-2 inbound write from C-01; read by C-04 on every invocation; `.githooks/fsmon` reads the work-tree path derived from it indirectly |
| Data persistence | Two keys: `core.hooksPath=.githooks` (relative) and `core.fsmonitor=<absolute>/ .githooks/fsmon` |
| Configuration semantics | `core.hooksPath` routes the four `post-*`/`reference-transaction` hooks; `core.fsmonitor` routes `fsmon` by absolute path. The two are wired by different mechanisms, which is why a moved clone keeps producing four artefact types and silently stops producing the fifth |

**Scaling considerations.** State is per clone and untracked, so every clone must be provisioned independently — a *N*-clone environment requires *N* executions of the bootstrap, and nothing verifies that any of them happened. Because the state lives outside version control, it does not travel with the repository: a clone produces no evidence until provisioned, and its provisioning is invisible to review and to other clones.

### 5.2.4 C-04 Git Dispatch Layer (`git`)

**Purpose and responsibilities.** The external host runtime the system extends. Git decides which hooks a command requires, resolves them through C-03, executes each as a synchronous child process, interprets the exit status, and continues or aborts the operation accordingly.

| Attribute | Detail |
|---|---|
| Source | Installed Git client, version 2.43.0 on the verification host; not part of the repository |
| Technologies | Git's hook dispatcher and fsmonitor client; default `.git/hooks` in this checkout holds only the 14 stock `*.sample` files |
| Key interfaces | I-3 outbound: fork/exec of the hook path with argv, stdin, environment and work directory. Reads C-03. Supplies the work-tree top level that I-5 resolves |
| Data persistence | None on the system's behalf; Git maintains the index, refs and objects as it normally would |
| Behavioural contract observed | `post-commit`, `post-checkout`, `post-merge` and `fsmon` failures do not stop the operation; a `reference-transaction` failure aborts the ref update (`fatal: ref updates aborted by hook`, exit 128) |

**Scaling considerations.** Dispatch multiplicity is Git's decision, not the fixture's, so cost and evidence granularity change with the Git version's hook model — `reference-transaction` firing twice per ref update is the clearest example. The fixture's behaviour is therefore coupled to the host Git version rather than pinned by anything in the repository; there is no version constraint anywhere in the checkout.

### 5.2.5 C-05 Evidence Artefact Store (`AINF3190-<hook name>.txt`)

**Purpose and responsibilities.** Holds the deliverable the ticket is judged on: the most recent sorted identifier list captured at each hook entry point. It is a fixed-name, fixed-count store rather than a log.

| Attribute | Detail |
|---|---|
| Source | Created at run time at the work-tree top level; never tracked, never listed in any ignore file, never deleted by any component |
| Technologies | Plain text produced by `sort`; one identifier per line; no header, no timestamp, no delimiter beyond the newline |
| Key interfaces | I-5 inbound truncating write from C-02; I-7 outbound read by an external consumer |
| Data persistence | Maximum five files; truncate-and-rewrite per dispatch; observed sizes 286–353 bytes, 22–25 identifier lines; zero lines contain `=` |
| Content characteristics | Includes transient Git-internal identifiers (`GIT_AUTHOR_NAME`, `GIT_INDEX_FILE`, `GITHEAD_<sha>`) alongside job identifiers; sorted under the inherited locale, so ordering is deterministic only for a fixed environment |

**Scaling considerations.** Storage is bounded and constant — five names regardless of dispatch count — so the store never grows with usage and needs no rotation, retention or compaction policy. The same bound is its weakness: rewriting makes the store a *snapshot* per hook, so a session's second commit destroys the evidence of the first, and covering a new entry point means adding a new name rather than adding records. Because the write truncates before the pipeline runs and the path is not unique per process, two concurrent dispatches of the same hook in one work tree can leave a partial or interleaved artefact.

### 5.2.6 Component Interaction

```mermaid
flowchart TD
    subgraph ControlPlane["Control plane - provisioning, one shot per clone"]
        Operator["Operator / CI runner"]
        Setup["C-01 setup.sh"]
        Chmod["chmod +x .githooks/* (confirms committed 0755)"]
        CfgWrite["git config core.hooksPath, core.fsmonitor"]
        Operator -->|"sh setup.sh from top level"| Setup
        Setup --> Chmod
        Setup --> CfgWrite
    end

    subgraph DataPlane["Data plane - dispatch and capture, per Git command"]
        Cfg["C-03 .git/config"]
        Git["C-04 Git dispatch layer"]
        FSmon["C-02 .githooks/fsmon"]
        RefTx["C-02 .githooks/reference-transaction"]
        PostCO["C-02 .githooks/post-checkout"]
        PostCI["C-02 .githooks/post-commit"]
        PostM["C-02 .githooks/post-merge"]
        Env["Inherited job environment"]
        Err["stderr marker channel"]
        Cfg -->|"read before each command"| Git
        Git -->|"exec fsmonitor program"| FSmon
        Git -->|"exec on ref update, twice"| RefTx
        Git -->|"exec after checkout"| PostCO
        Git -->|"exec after commit"| PostCI
        Git -->|"exec after merge"| PostM
        Env -->|"env read"| FSmon
        Env -->|"env read"| RefTx
        FSmon --> Err
        RefTx --> Err
    end

    subgraph Evidence["Evidence store - work-tree top level"]
        Arts["C-05 AINF3190-fsmon.txt, -reference-transaction.txt, -post-checkout.txt, -post-commit.txt, -post-merge.txt"]
        Consumer["Out-of-repository consumer"]
    end

    CfgWrite -->|"persists two keys"| Cfg
    FSmon -->|"truncating write"| Arts
    RefTx -->|"truncating write"| Arts
    PostCO -->|"truncating write"| Arts
    PostCI -->|"truncating write"| Arts
    PostM -->|"truncating write"| Arts
    Arts -->|"plain-text read"| Consumer
```

### 5.2.7 State Transitions

The system has three observable life-cycle states per clone, plus the intra-dispatch states of one artefact write.

```mermaid
stateDiagram-v2
    [*] --> Unprovisioned
    Unprovisioned --> Provisioned: "sh setup.sh from top level"
    Unprovisioned --> Unprovisioned: "bootstrap skipped - clone stays inert though hooks are 0755"
    Provisioned --> Dispatched: "Git command matching a hook name"
    Dispatched --> Captured: "marker emitted, artefact written, exit 0"
    Dispatched --> CaptureFailed: "artefact target not writable"
    CaptureFailed --> OpContinues: "post-checkout, post-commit, post-merge, fsmon"
    CaptureFailed --> OpAborted: "reference-transaction - ref update rejected"
    Captured --> Dispatched: "next matching Git command"
    OpContinues --> Dispatched: "next matching Git command"
    OpAborted --> Provisioned: "target made writable again"
    Provisioned --> Relocated: "clone moved after provisioning"
    Relocated --> Dispatched: "hooksPath still relative - four hooks keep working"
    Captured --> [*]
```

**Transition notes.**

- **Unprovisioned → Provisioned** is the only transition under human control, and it is not observable in the tracked content, only in `.git/config`.
- **Provisioned → Dispatched** depends on Git's dispatch rules, not on the fixture; the same clone moves through this transition a different number of times per command (two, for `reference-transaction` per ref update).
- **Dispatched → Captured** is the normal path: marker first, then the artefact, exit status from `sort`.
- **CaptureFailed** splits by hook kind, and only `reference-transaction` can reach **OpAborted** — the single failure path that changes a Git outcome.
- **Provisioned → Relocated** is one-way: the relative `hooksPath` keeps four hooks working while the absolute fsmonitor path is invalidated, so a moved clone degrades to four artefact types rather than failing outright.

### 5.2.8 Sequence Diagrams for Key Flows

**Provisioning sequence.**

```mermaid
sequenceDiagram
    participant Op as Operator
    participant S as setup.sh
    participant FS as Working tree
    participant Cfg as .git/config
    Op->>S: "sh setup.sh (cwd = top level)"
    S->>FS: "chmod +x .githooks/*"
    FS-->>S: "no change: five files already 0755 from the index"
    S->>S: "pwd"
    S->>Cfg: "git config core.hooksPath .githooks"
    S->>Cfg: "git config core.fsmonitor $(pwd)/.githooks/fsmon"
    Cfg-->>S: "exit 0, no output"
    S-->>Op: "exit 0"
    Note over FS: "no tracked change: git status stays clean"
```

**Commit dispatch sequence, including the degraded fsmonitor path.**

```mermaid
sequenceDiagram
    participant Dev as Developer
    participant G as Git
    participant F as fsmon
    participant R as reference-transaction
    participant P as post-commit
    participant A as Artefact store
    Dev->>G: "git commit"
    G->>F: "exec fsmon 2 (empty token)"
    F->>F: "emit marker on stderr"
    F->>A: "write AINF3190-fsmon.txt"
    F-->>G: "no stdout token"
    G-->>Dev: "warning, Empty last update token (full index scan)"
    G->>R: "reference-transaction prepared"
    R->>A: "write AINF3190-reference-transaction.txt"
    G->>R: "reference-transaction committed"
    R->>A: "overwrite same artefact"
    G->>P: "post-commit"
    P->>A: "write AINF3190-post-commit.txt"
    P-->>G: "exit 0"
    G-->>Dev: "commit recorded, exit 0"
```

**Capture-failure branch inside `reference-transaction`.**

```mermaid
sequenceDiagram
    participant Dev as Developer
    participant G as Git
    participant R as reference-transaction
    participant A as Artefact store
    Dev->>G: "git commit"
    G->>R: "reference-transaction prepared"
    R->>A: "open AINF3190-reference-transaction.txt"
    A-->>R: "permission denied (top level read-only)"
    R-->>G: "non-zero status (final pipeline stage sort)"
    G-->>Dev: "fatal, ref updates aborted by hook (exit 128)"
    Note over G,A: "post-commit never dispatched - artefact absent is the diagnostic"
```

## 5.3 Technical Decisions

### 5.3.1 Architecture Style Decisions and Tradeoffs

Five style-level decisions define the system. Each is recorded with the alternative that was rejected and the cost that was accepted.

| Decision | Chosen approach | Rejected alternative and why | Tradeoff accepted |
|---|---|---|---|
| Capture location | Execute inside Git's own child process via the hook mechanism | External wrapper around `git`, or re-executing the job under instrumentation — both observe a different environment from the one under test | The fixture must live with Git's dispatch semantics, including double `reference-transaction` dispatch and the fact that `post-*` hooks run only after the operation has already succeeded |
| Probe placement | Tracked `.githooks` directory plus `core.hooksPath` (`setup.sh` line 3), with the hooks' execute bit committed at 100755 | Copying scripts into `.git/hooks` — untracked, per-clone, unreviewable, silently drifting | Provisioning becomes a mandatory manual step that nothing automates, and an unprovisioned clone produces no evidence even though its hooks are already executable |
| Code organisation | One byte-identical three-line body across five files, identity from `basename "$0"` | Per-hook bespoke logic — would diverge and make evidence incomparable across entry points | No hook can do anything entry-point-specific, such as capturing `reference-transaction` phase arguments or `post-checkout`'s old/new ref |
| Activation model | Explicitly manual, documented in `readme.md` line 5 for the operator, and executed by nothing | Automatic activation from a hook or CI step — would make the fixture mutate repositories it is merely attached to | A clone can look provisioned and be inert; the readme states the step, but neither it nor any other file executes or verifies it |
| Runtime footprint | Six stateless POSIX-shell scripts, no manifest, no dependency install | A packaged tool or test framework — would add an install step and a version surface to a fixture whose whole value is being inspection-sized | No test harness, no assertion layer, no dependency pinning; judging the artefacts is manual or out-of-repository |

**Why these tradeoffs are proportionate.** The system's only consumer is a QA exercise, and its entire evidence surface is five text files. Every heavier alternative — a service, a package, a test framework — would add installation and version state that could itself alter the environment under observation, which is precisely the quantity the ticket asks about.

### 5.3.2 Communication Pattern Choices

| Interaction | Pattern selected | Rationale | Consequence measured |
|---|---|---|---|
| Git → probe hook | Synchronous fork/exec, Git blocks until the hook exits | The hook mechanism is the only channel Git offers, and it runs inside the job's process tree, which is where the environment must be read | One shell process plus four coreutils processes per dispatch; a slow hook would delay the Git command |
| Probe → human | Out-of-band diagnostic on file descriptor 2 | Keeps the marker visible in the terminal that ran the Git command while leaving stdout free, which matters for `fsmon` because Git parses its stdout | Attribution is immediate; the channel is unbuffered per line and is not persisted anywhere |
| Probe → consumer | Indirect, through the filesystem (no call, no notification) | The consumer is outside the repository and may not exist at dispatch time; decoupling means evidence survives after the job ends | No freshness guarantee and no delivery guarantee — a consumer cannot distinguish "hook never fired" from "artefact deleted" |
| Git → fsmon | fsmonitor protocol v2 invocation, deliberately unanswered | Registering the real fsmonitor entry point is the only way to prove whether that entry point is dispatched at all in the surrounding job | Git warns `Empty last update token.` and re-scans; evidence is produced, acceleration is not |
| Bootstrap → Git config | CLI write, one process per key | No file parsing, no `.git/config` rewriting by hand, and atomicity delegated to `git config` | Requires `git` on `PATH` and a valid repository; nothing verifies success afterwards |
| Probe → artefact | Single truncating redirection `>` | One statement produces one complete self-describing file per hook, matching the ticket's question ("which environment does this hook see") | No append, no timestamp, no rotation; concurrent dispatches of one hook in one work tree can interleave |

No message queue, no RPC, no HTTP client, no socket and no shared memory exists anywhere in the checkout; every interaction above is a local process or a local file.

### 5.3.3 Data Storage Solution Rationale

| Store | Technology | Why this store was sufficient | Limitation accepted |
|---|---|---|---|
| Routing state | Git's own config file (`.git/config`), two keys | Git reads it natively before every command, so no parsing or daemon is needed; repository-local scope avoids touching global configuration | Per clone and untracked, so provisioning does not travel with the repository |
| Evidence | Plain text at the work-tree top level, one file per hook name | Inspectable with `cat`/`diff`, attachable to a ticket without tooling, and durable for exactly as long as the work tree exists | Untracked, uncleaned and overwritten; no schema, no metadata, no provenance beyond the file name |
| Capture source | The live process environment | There is no other place the environment of the dispatch exists; nothing is staged or buffered before capture | Whatever the invoking agent exports determines the value of the evidence; an empty environment yields an uninformative result |

A database, an object store, a message log or a time-series sink would each require infrastructure the fixture cannot assume in an arbitrary QA job, and would each introduce a second environment whose behaviour could confound the measurement. File-per-hook was therefore the correct ceiling, not a compromise: it keeps the number of artefacts bounded at five and the access path to a single `open`.

**Data-volume characteristics.** Maximum five files, each 286–353 bytes and 22–25 lines in the verification runs, with size varying only with the number of exported identifiers and the transient Git variables present. Storage is therefore constant with respect to usage, and no retention policy is needed — but equally, no history exists: a second commit in the same session destroys the evidence of the first.

### 5.3.4 Caching Strategy

**There is no cache in this system, and its single cache-shaped component was deliberately wired as a detector instead.**

| Candidate | Decision | Rationale | Evidence |
|---|---|---|---|
| Git index acceleration via fsmonitor | Wired but not implemented — `fsmon` emits no token and ignores its argv | Registering the genuine `core.fsmonitor` entry point is the only way to learn whether that entry point is dispatched, and whether the job's environment reaches it; implementing the protocol would add state that could change what is observed | Git warned `Empty last update token.` and performed a full scan on every command; the fsmon artefact was still produced |
| Caching captured evidence between dispatches | Rejected | The point of the capture is the environment at that instant; a cache would report a stale environment as current | Each dispatch re-runs `env` and truncates its own artefact |
| Caching hook identity or the work-tree path | Rejected | Both are single command substitutions whose result must reflect where the hook actually runs | `basename "$0"` and `git rev-parse --show-toplevel` are evaluated per dispatch; artefact placement was verified correct from a nested sub-directory |
| Invalidation logic | Not required | With no cache, there is nothing to invalidate — the only mutable state is two config keys rewritten identically on each bootstrap | Repeated `sh setup.sh` runs leave one entry per key and an unmodified tracked tree |

The accepted cost of having no cache is that every dispatch pays for a process launch and a full environment read. That cost was measured as negligible relative to the Git operations that trigger it, and it buys the guarantee that no evidence can be stale.

### 5.3.5 Security Mechanism Selection

The system has **no authentication, no authorization, no session management and no network surface**, because it has no users, no endpoints and no multi-tenant data. Its security relevance is entirely about what it does with the environment it reads, which is the subject of the ticket ("git hooks leaking the job environment").

| Risk | Mechanism selected | Rationale | Residual exposure |
|---|---|---|---|
| Secret *values* leaking into evidence | Reduction to variable names only: `env \| cut -d= -f1 \| sort` | A name identifies a variable without disclosing its value, which answers the ticket's question while making value disclosure structurally impossible | None for values: no value is written. Verified zero `=` characters across all artefacts |
| Evidence being modified by the observer | Read-only relationship to the environment — no `export`, `unset` or reassignment in any hook | A probe that mutates what it measures invalidates its own evidence | None in the tracked code |
| Hook code being unauthorised or unreviewable | Code lives in the tracked tree — body and execute bit alike at index mode 100755 — and is redirectable by one visible configuration key | Every change, including a change of mode, is reviewable in the same diff and identical in every clone, unlike code copied into `.git/hooks` | Anyone with commit access can change hook behaviour; the `readme.md` prohibition is the only control |
| Privilege | None sought or granted — hooks run with the privileges Git already has | The fixture performs no elevation, no `sudo`, no credential use | Artefacts are created with the process umask (observed mode `rw-r--r--`), so other local users may read the identifiers |
| Access control to the evidence | Delegated entirely to filesystem permissions on the work tree | The only consumer is a human or harness that already has repository access | No authentication, no per-file restriction, no encryption |
| Network exfiltration | Nothing to secure — none of the seven fixture paths performs a network request, references a credential, or contacts a service | The capture path terminates at a local file | None observed |
| Credential-adjacent configuration | The bootstrap writes exactly two keys and touches no credential, helper or identity setting | Minimal blast radius: provisioning cannot change how authentication behaves | None by this system; the checkout's own config is not modified beyond the two keys |

**Explicit non-decisions.** No authorisation framework, no token validation, no audit log, no TLS configuration and no secret-management integration were selected, because the system exposes no service and stores no secret. Asserting otherwise would misrepresent the fixture; the security section for this repository is a data-minimisation statement, not an access-control design.

### 5.3.6 Decision Tree

```mermaid
flowchart TD
    Start{"Where must the job environment<br/>be read?"}
    InProc{"Inside the job's own<br/>process tree?"}
    NoObs["External observer - rejected:<br/>would read a different environment"]
    HookRoute{"How is the probe<br/>placed where Git runs it?"}
    CopyHooks["Copy into .git/hooks - rejected:<br/>untracked, per clone, unreviewable"]
    CfgRoute["Tracked directory + core.hooksPath - chosen"]
    Identity{"How does each hook know<br/>which entry point it is?"}
    PerHook["Bespoke per-hook code - rejected:<br/>divergence, incomparable evidence"]
    NameDerived["basename of 0 - chosen:<br/>one body, many identities"]
    Content{"What is written to the artefact?"}
    Values["NAME=VALUE pairs - rejected:<br/>persists secret values"]
    Names["Sorted names only - chosen"]
    Placement{"Where is the artefact written?"}
    HardPath["Hard-coded path - rejected:<br/>wrong under other clones or subdirectories"]
    Resolved["git rev-parse --show-toplevel - chosen"]
    Writer{"Append or replace?"}
    Append["Append-only log - rejected:<br/>grows without bound, needs rotation"]
    Replace["Truncate one file per hook - chosen"]
    FsmonFit{"Is fsmon a real<br/>fsmonitor implementation?"}
    Impl["Implement protocol - rejected:<br/>adds state that could alter what is observed"]
    Detector["Leave as dispatch detector - chosen:<br/>Git warns and re-scans"]
    Start --> InProc
    InProc -->|"yes"| HookRoute
    InProc -->|"no"| NoObs
    HookRoute -->|"configuration"| CfgRoute
    HookRoute -->|"replication"| CopyHooks
    CfgRoute --> Identity
    Identity -->|"shared body"| NameDerived
    Identity -->|"per file"| PerHook
    NameDerived --> Content
    Content -->|"minimise"| Names
    Content -->|"full fidelity"| Values
    Names --> Placement
    Placement -->|"resolve"| Resolved
    Placement -->|"literal"| HardPath
    Resolved --> Writer
    Writer -->|"snapshot"| Replace
    Writer -->|"history"| Append
    Replace --> FsmonFit
    FsmonFit -->|"no"| Detector
    FsmonFit -->|"yes"| Impl
```

### 5.3.7 Architecture Decision Records

| ID | Decision | Status | Driving constraint |
|---|---|---|---|
| ADR-01 | Capture through Git's native hook mechanism rather than an external observer | Accepted | Only a hook child process inherits the job environment the ticket asks about |
| ADR-02 | Activate via `core.hooksPath` pointing at a tracked directory; never copy into `.git/hooks` | Accepted | Reviewability and clone-identical behaviour |
| ADR-03 | Keep the five hooks byte-identical (one blob) and derive identity from `basename "$0"` | Accepted | POSIX shell has no module mechanism; parity across entry points matters more than per-hook richness |
| ADR-04 | Persist environment variable names only, never values | Accepted | The ticket concerns leakage of the environment; names answer it without disclosing secrets |
| ADR-05 | One truncating artefact per hook, named `AINF3190-<hook name>.txt` at the work-tree top level | Accepted | Bounded storage, self-describing coverage, no rotation logic |
| ADR-06 | Resolve the artefact directory at dispatch time with `git rev-parse --show-toplevel` | Accepted | Correct placement regardless of the directory a Git command is issued from |
| ADR-07 | Forbid control flow in hook bodies: no conditional, `set -e`, `trap` or `exit` | Accepted | The probe must not change the outcome of the operation it observes |
| ADR-08 | Register `fsmon` as `core.fsmonitor` without implementing the fsmonitor protocol | Accepted, with degraded behaviour | Proving dispatch of that entry point was worth the `Empty last update token.` warning and full index scan |
| ADR-09 | Write `core.fsmonitor` as an absolute path derived from `$(pwd)` | Accepted, known limitation | Git requires a path to the program; the price is that a moved clone loses fsmon evidence |
| ADR-10 | Keep provisioning deliberately manual — stated in `readme.md` line 5 for the operator, executed by nothing, and never automated — and restrict use by the same file | Accepted | A fixture attached to a QA job must not silently reconfigure unrelated repositories, and its activation must stay an explicit operator act even once documented |
| ADR-11 | Adopt no database, no cache, no network client and no dependency manifest | Accepted | Any second environment would confound the measurement and require infrastructure |
| ADR-12 | Adopt no authentication or authorisation mechanism | Accepted | There is no service, no user and no stored secret; access control belongs to the filesystem |

**ADR dependency graph.**

```mermaid
flowchart LR
    ADR01["ADR-01<br/>capture in hook"] --> ADR02["ADR-02<br/>core.hooksPath"]
    ADR01 --> ADR04["ADR-04<br/>names only"]
    ADR02 --> ADR03["ADR-03<br/>one body, many names"]
    ADR04 --> ADR05["ADR-05<br/>one artefact per hook"]
    ADR03 --> ADR07["ADR-07<br/>no control flow"]
    ADR05 --> ADR06["ADR-06<br/>resolve toplevel at dispatch"]
    ADR02 --> ADR08["ADR-08<br/>fsmon as detector"]
    ADR08 --> ADR09["ADR-09<br/>absolute fsmon path"]
    ADR02 --> ADR10["ADR-10<br/>manual, documented provisioning"]
    ADR05 --> ADR11["ADR-11<br/>no DB, cache or network"]
    ADR04 --> ADR12["ADR-12<br/>no authn or authz"]
```

**Consequences worth restating.** ADR-02 and ADR-10 together mean activation is documented but unverified: the readme states the command, yet nothing runs it and nothing confirms it ran. ADR-03 and ADR-07 together mean no hook can ever suppress or amend a Git operation except by the incidental exit status of its last pipeline stage; ADR-08 and ADR-09 together mean the fsmonitor integration is the least durable part of the routing surface, and the fixture degrades to four artefact types rather than four hooks working and one silently missing.

## 5.4 Cross-Cutting Concerns

### 5.4.1 Monitoring and Observability

Observability in this system is the product itself rather than a supporting capability: the fixture exists to make Git's hook dispatch and hook environment observable. It nevertheless uses no metrics backend, no health endpoint, no telemetry agent and no dashboard, so every signal is either a terminal line or a file.

| Signal | Where it appears | Who consumes it | What it establishes |
|---|---|---|---|
| Dispatch marker `AINF3190 HOOK <name> ran` | Standard error of the process that ran the Git command | The operator watching the command | That the named hook was dispatched, at that moment, in that shell |
| Artefact presence | `AINF3190-<name>.txt` at the work-tree top level | Human reviewer or external harness | Which of the five entry points have been reached since the last cleanup — the coverage result |
| Artefact contents | Sorted identifier list inside each file | Human reviewer or external harness | Which variable names that hook's environment exposed |
| Git's own diagnostics | Standard error | Operator | Behaviour of the host runtime, e.g. `warning: Empty last update token.` for fsmon, or `hint: The '.githooks/post-commit' hook was ignored because it's not set as executable.` where a transport discarded the committed bit |

**What the evidence can and cannot answer.**

| Question | Answerable | Basis |
|---|---|---|
| Did hook *X* ever fire in this clone? | Yes, while its artefact exists | One durable file per hook name |
| Did hook *X* fire more than once? | No | Each dispatch truncates the same file; the two `reference-transaction` dispatches per ref update collapse into one artefact |
| When did hook *X* last fire? | No | No timestamp or sequence number is recorded, and the file has no metadata beyond its modification time |
| In what order did hooks fire during a command? | Only from the live stderr sequence; not from the artefacts | Markers are emitted in dispatch order but are not persisted |
| What environment did hook *X* see? | Yes — the names, not the values | The capture pipeline keeps the field before the first `=` |
| Whether the clone was provisioned at all | Only by inspecting `.git/config` | Nothing in the tracked content records provisioning, and the hook modes are identical before and after |

There is no alerting and no self-check: nothing in the repository detects that provisioning was never run, that the committed execute bit was lost in a non-preserving transport, or that the fsmonitor path is stale.

### 5.4.2 Logging and Tracing Strategy

**No log file exists and none is created.** The system writes no timestamps, no sequence numbers, no correlation identifiers and no severity levels. Its two tracing mechanisms are a transient stderr narration and a per-hook snapshot.

| Mechanism | Lifetime | Granularity | Limitation |
|---|---|---|---|
| stderr marker (hook line 2) | The dispatch only; scrolls away with the terminal | One line per dispatch | Not persisted, so it cannot be reviewed after the fact; interleaves with Git's own output |
| Per-hook artefact (hook line 3) | Until the hook fires again | One file per hook name | Last-write-wins; no history, no ordering, no timestamp |

**Tracing across the dispatch set.** Attribution is structural rather than injected: the artefact name is derived from `basename "$0"`, so a file's existence identifies its source hook without any correlation ID. This is sufficient for the ticket's question ("which entry points see the job environment") but insufficient for reconstructing a command's hook sequence from files alone — the sequence exists only in the operator's terminal output. Marker emission is deliberately placed *before* capture so that a dispatch whose write fails still leaves a trace, which makes the stderr channel the more faithful record of dispatch attempts and the artefact store the record of successful captures.

**Deliberate silence on standard output.** No hook writes to fd 1. This is not incidental: `fsmon` is invoked by Git's fsmonitor client, which parses the program's standard output as protocol tokens, so any diagnostic printed there would corrupt the protocol. Keeping all human-readable output on fd 2 is what allows the same body to serve both a protocol position and ordinary notification hooks.

### 5.4.3 Error Handling Patterns

**The pattern is the absence of error handling, chosen deliberately.** No hook contains a conditional, `set -e`, `trap` or `exit`; no script checks the status of an earlier command; the bootstrap never inspects `git config` or `chmod` results. Error behaviour is therefore emergent from POSIX shell semantics and Git's own hook rules, and it was measured rather than assumed.

| Failure mode | Mechanism | Observed consequence |
|---|---|---|
| Artefact target not writable | Shell redirection fails, so the pipeline exits non-zero (status of the failed stage) | `post-*` and fsmon failures are ignored by Git and the operation continues; a `reference-transaction` failure aborts the ref update with `fatal: ref updates aborted by hook`, exit 128 |
| Committed execute bit lost in a non-preserving transport | Git refuses to run the non-executable file and prints a hint | Commit still succeeded (exit 0), the artefact was absent, and Git emitted `hint: The '.githooks/post-commit' hook was ignored because it's not set as executable.` — the state `setup.sh` line 2 repairs |
| Hook run outside a work tree | `git rev-parse --show-toplevel` fails and prints `fatal: not a git repository`; the substitution is empty | The redirect target became `/AINF3190-<hook>.txt` at the filesystem root: it succeeded where the process had privilege and would be a permission denial otherwise — a write outside the repository |
| Bootstrap run from a sub-directory | `chmod` glob and `$(pwd)` resolve against the caller's directory | `chmod` reports `cannot access '.githooks/*'` while the hooks keep the committed 0755 mode, `core.fsmonitor` records a non-existent path, and the script still exits 0 |
| Clone moved after provisioning | Absolute fsmonitor path no longer resolves | Git reports `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory`; the four `hooksPath` hooks keep working |
| `fsmon` protocol non-conformance | Script writes no token to stdout | Git warns `Empty last update token.` and falls back to a full index scan; dispatch still recorded |
| Coreutils missing from `PATH` | Each stage fails to exec | Pipeline exit status 127 (`env: not found`, `cut: not found`, `sort: not found`) — indistinguishable at the Git level from a write failure |
| Locale differences | `sort` inherits the ambient locale; nothing pins `LC_ALL` | Line ordering is deterministic only for a fixed environment, so artefacts are not byte-comparable across locales |
| Evidence accumulation | No `.gitignore`, no cleanup in any hook | Artefacts remain untracked and are reported by `git status` until a human removes them; a broad `git add` could commit them |

**Design rule that follows.** Because the hooks are fail-open for `post-*` and fail-closed only for `reference-transaction`, the fixture can never make a job fail on account of a notification hook, but it can reject a ref update — the one error path a user must know about before enabling it on a repository where the top level may be read-only.

### 5.4.4 Error Handling Flow

```mermaid
flowchart TD
    Cmd["Git command issued in provisioned clone"]
    Dispatch["Git selects matching hook names"]
    Exec{"Execute bit present on the hook file?"}
    Skip["Git prints hint, hook ignored (bit lost in transit)"]
    Run["Hook process starts"]
    Marker["Emit marker on stderr (always first)"]
    Open{"Can redirection target be opened?"}
    Write["Capture pipeline runs, artefact replaced"]
    Fail["Non-zero status from pipeline stage"]
    Kind{"Which hook failed?"}
    Ignore["Git ignores status, operation proceeds"]
    Abort["fatal: ref updates aborted by hook, exit 128"]
    Cmd --> Dispatch
    Dispatch --> Exec
    Exec -->|"no"| Skip
    Skip --> Ignore
    Exec -->|"yes"| Run
    Run --> Marker
    Marker --> Open
    Open -->|"yes"| Write
    Open -->|"no"| Fail
    Fail --> Kind
    Kind -->|"post-checkout, post-commit, post-merge, fsmon"| Ignore
    Kind -->|"reference-transaction"| Abort
    Write --> Ignore
```

The flow encodes the system's whole reliability stance: the marker precedes the only operation that can fail, the failure path branches on the hook's role in the Git lifecycle rather than on the error's cause, and no recovery or retry exists at any node.

### 5.4.5 Authentication and Authorization Framework

**Neither exists, and their absence is an architectural decision rather than an omission.** The system has no service, no endpoint, no user account, no session, no token and no stored credential; the only code that runs is executed by Git under the invoking user's existing privileges.

| Concern | Status | Reason |
|---|---|---|
| Authentication | Not applicable | There is no remote caller to authenticate; the only triggers are a local shell command and Git's own dispatch |
| Authorization | Delegated to the filesystem | Read access to the work tree governs who can see the evidence; execute access on `.githooks/*`, which the index already grants at 100755, governs whether hooks run; write access to `.git/config` governs who can provision |
| Identity and sessions | None | No session, cookie, token or API key is created, read or transmitted anywhere in the checkout |
| Secrets management | Out of scope by design | No value of any environment variable is persisted, which removes the main reason a fixture like this would need secret handling |
| Transport security | Not applicable | No network request is made by any of the seven fixture paths |
| Audit | Not implemented | Nothing records who provisioned a clone or who ran which Git command; the marker lines are the nearest thing to an activity trace, and they are not persisted |

Any authorization requirement placed on this fixture would have to be met by the surrounding job or repository host, not by the fixture.

### 5.4.6 Performance Requirements and Service Level Expectations

**The repository defines no response-time, throughput, availability or concurrency target.** There is no timing configuration, no benchmark, no performance test and no service-level statement in any tracked file — a service-level agreement would have no subject, because the system exposes no service.

| Performance characteristic | Observation | Implication |
|---|---|---|
| Cost of one dispatch | One `/bin/sh` process plus `env`, `cut`, `sort` and one `basename`/`git rev-parse` substitution | Negligible against the Git operation that triggers it, but paid per dispatch, not per command |
| Dispatches per command (measured) | `status`: 1; `checkout -b`: 3; `commit`: 4; `merge --no-ff`: 7 | The merge path is the most expensive, driven by four `fsmon` invocations |
| Dominant performance risk | The unimplemented fsmonitor protocol makes Git perform a full index scan and print a warning on every command | Cost grows with the size of the work tree, and the fixture makes ordinary Git use slower rather than faster — the opposite of a working fsmonitor |
| Evidence volume | Constant: at most five files, 286–353 bytes each, 22–25 lines | No growth with usage; no retention or compaction cost |
| Bootstrap cost | Three external commands, run once per clone, of which the first changes no mode | Immaterial; idempotent on repeat |
| Concurrency | No locking, no atomic rename, no per-process file name | Two Git processes dispatching the same hook in one work tree can leave a truncated or interleaved artefact; a reader may observe a partially written file |
| Throughput ceiling | Bounded only by process-creation rate on the host | Adding hook entry points multiplies dispatch count linearly |

The only defensible performance expectation is stated as a guarantee rather than a number: dispatch cost must remain small relative to the Git operation, and evidence volume must remain constant regardless of how many commands run. Both hold in the observed behaviour.

### 5.4.7 Disaster Recovery Procedures

There is no backup, no replication, no snapshot and no restore tooling in the repository. What exists instead is a property that serves the same purpose: the system's durable state is trivially reconstructible, because both kinds of state derive from tracked content and from re-running Git.

| Loss scenario | Cause | Recovery action | Data loss |
|---|---|---|---|
| Evidence lost | Artefact deleted, or overwritten by a later dispatch of the same hook | Re-run the Git operations that dispatch the hooks (commit, checkout, merge) | Yes — the previous environment snapshot is unrecoverable; only the new one exists |
| Activation lost | `.git/config` rewritten, clone re-created, or clone relocated | Run `sh setup.sh` from the top level; for a relocated clone also re-run it so `core.fsmonitor` records the new absolute path | None — no evidence is held in configuration |
| Hook files modified or deleted locally | Local edit or partially applied checkout | `git checkout -- .githooks` restores all five from blob `acac0be9…` at their committed mode 100755, so no `chmod` is needed | None |
| Hooks not running at all | Clone never provisioned — both configuration keys unset — or, for the fsmon entry point only, a provisioning run from a sub-directory | Re-run `sh setup.sh` from the top level, then verify `.git/config` contains both keys and that `git ls-files -s .githooks` still reports 100755 | All evidence from the unprovisioned period |
| Bootstrap itself damaged | Uncommitted local change | Restore from the tracked blob `8c771c899774324ce7289db1ed10587f3a3ce794` (`git checkout -- setup.sh`) | None |

**Absent capabilities, stated plainly.** No recovery-time objective, recovery-point objective, failover tier or runbook exists; there is no monitoring that would detect a degraded fixture, and no component that could fail over to another. Recovery is a documented manual sequence, and the only irrecoverable loss is overwritten evidence — chosen in ADR-05 in exchange for bounded storage.

### 5.4.8 Architectural Assumptions and Constraints

| Assumption | Why the architecture depends on it | Consequence if false |
|---|---|---|
| Git is present and is the version the measure assumes | Dispatch names and multiplicity are Git's decision; `reference-transaction` double dispatch and fsmonitor protocol v2 are host behaviour, and nothing in the checkout pins a version | Different hook sets or argument shapes would change which evidence exists, while the fixture would still appear to work |
| The system runs inside a non-bare work tree | Artefact placement depends on `git rev-parse --show-toplevel` returning a writable directory | The target collapses to `/AINF3190-<hook>.txt`, a write outside the repository, as observed |
| The work-tree top level is writable | Captures are plain redirections into it | `post-*` captures vanish silently; `reference-transaction` aborts the ref update (exit 128) |
| Provisioning happens exactly once per clone, from the top level | `chmod` uses a relative glob and `core.fsmonitor` stores an absolute `$(pwd)` path | Activation partially fails while still exiting 0: the fsmonitor entry is wrong, though the committed hook modes keep the other four working |
| The transport preserves the committed execute bit | The hooks are 100755 in the index, and nothing re-applies the bit automatically | A clone whose bit was dropped runs no hooks at all, with only Git's `hint:` message as the signal, until `setup.sh` line 2 repairs it |
| The clone stays at its provisioning location | The fsmonitor path is absolute | fsmon evidence stops with `cannot exec`; the other four hooks continue |
| A POSIX shell and the standard utilities are available | All six scripts are `/bin/sh`; capture needs `env`, `cut`, `sort`, `basename` | Pipeline exits 127; captures fail and are ignored for `post-*` |
| The invoking process exports a meaningful environment | The evidence is a reduction of that environment; nothing is captured from elsewhere | Artefacts are empty or near-empty — a valid but uninformative result |
| Environment variable values are not needed | Names-only capture is the security and simplicity decision (ADR-04) | The evidence cannot answer any question about values; that gap is intentional |
| Artefact identity is the hook's file name | The body derives everything from `basename "$0"` | A renamed hook silently produces a differently named artefact and marker |
| The fixture is used only for ticket AINF-3190 | `readme.md` forbids other use; hook behaviour affects every Git operation in a provisioned clone | Reuse would introduce hook interference and untracked artefacts into an unrelated repository |
| The evidence is judged outside the repository | No assertion, comparison or cleanup logic exists in the checkout | Nothing inside the repository detects wrong or missing evidence |

## 5.5 References

### 5.5.1 Repository Files

| Path | What it established for this section |
|---|---|
| `setup.sh` | The complete control plane: four lines that confirm the executable bit on the hooks — already committed at 100755, so no mode changes — and write `core.hooksPath` and the absolute `$(pwd)`-derived `core.fsmonitor`. Blob `8c771c899774324ce7289db1ed10587f3a3ce794`, 118 bytes, committed mode 100644, which is why it must be invoked as `sh setup.sh`. Its line-by-line behaviour, idempotency and working-directory sensitivity are documented in 5.2.1; its history across `5f71619`, `a9012e1` and `b0f509d` shows the `chmod` line being added and a duplicated block being corrected, and `4ce5183` raised the hook modes to 100755. |
| `readme.md` | The intent, scope constraint and activation instruction ("QA test repo for AINF-3190 (git hooks leaking the job environment). Do not use for anything else. Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/."), which bounds the whole architecture at `C-06`, supplies ADR-10 and appears as an assumption in 5.4.8. Five lines, 218 bytes, blob `805cbab6903fcabb96bdf2b5206f51b0340a6b46`. |
| `.githooks/fsmon` | The fsmonitor-registered probe: 148 bytes, 3 lines, one shared body; confirmed to receive two arguments (protocol version `2` and an empty token), to write nothing to stdout, and to trigger Git's `Empty last update token.` warning and full index scan. |
| `.githooks/post-checkout` | Confirmed to fire once per successful `checkout -b`, after the work tree is updated, and to write `AINF3190-post-checkout.txt`. |
| `.githooks/post-commit` | Confirmed to fire once per commit after the commit object exists; used to demonstrate that a hook whose execute bit was removed is skipped with Git's `hint:` while the commit still exits 0, and that a read-only top level makes the capture fail without blocking the commit. |
| `.githooks/post-merge` | Confirmed to fire on `merge --no-ff` after the merge commit, capturing transient Git identifiers such as `GITHEAD_<sha>` in its artefact. |
| `.githooks/reference-transaction` | Confirmed to fire twice per ref update (prepared and committed), and identified as the only hook whose failure aborts a ref update. |
| `.git/config` | Established the durable state boundary: in the pristine checkout it contains **neither** routing key, proving provisioning is external to tracked content; after `sh setup.sh` it contains exactly `core.hookspath=.githooks` and `core.fsmonitor=<absolute path>/.githooks/fsmon`. |
| `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` | The two tracked Markdown records that complete the nine-path census; prose only, read by no component and mentioned in no architecture decision. |

All five hook files share md5 `56261703061837e3c94d26a19b08b473` and Git blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f` at index mode 100755, which is the evidence for the "one body, many identities" principle (5.1.1) and ADR-03.

### 5.5.2 Repository Folders

| Path | What it contained |
|---|---|
| `.githooks/` | The complete probe hook suite: exactly five files, all stored mode 100755, all redirectable through `core.hooksPath` except `fsmon` (registered by `core.fsmonitor`). Its five names are the entire dispatch coverage of the fixture. |
| `blitzy/documentation/` | The two tracked Markdown records — this specification and the project guide — which are the only tracked content outside the fixture itself and participate in no runtime path. |
| `.git/hooks/` | Only the 14 stock `*.sample` files (`applypatch-msg.sample` through `update.sample`); no active hook is installed there, which is the evidence that the rejected copy-into-`.git/hooks` approach is not in use. |
| `.git/` | The repository store whose configuration holds the system's only durable state; also the source of the commit history (`5f71619` through `e77350b`, 14 commits) and of the tracked-path modes used to establish that the five hooks are committed 100755 while `setup.sh`, `readme.md` and the two documentation records are committed 100644. |
| repository root (`""`) | Holds exactly four tracked first-order entries — `setup.sh`, `readme.md`, `.githooks/` and `blitzy/` — with no manifest, build configuration, source folder, test, `.gitignore` or `.blitzyignore`. This absence is what makes the system a fixture rather than an application, and it is the basis for the "no dependency, no cache, no database" decisions in 5.3. |

### 5.5.3 Runtime Verification Sources

Behavioural claims in 5.1.3, 5.2.2, 5.4.3 and 5.4.4 rest on execution in an out-of-tree copy of the checkout (`/tmp/hookprobe`, created with `cp -a` so the documented repository was never modified) using the installed Git 2.43.0. The observations: `sh setup.sh` wrote both configuration keys, left the hooks at their committed 0755 mode and left the tracked tree clean; `git status`, `git checkout -b`, `git commit`, `git commit --allow-empty` and `git merge --no-ff` each exited 0 while dispatching one, three, four, four and seven hook invocations respectively; artefacts appeared as `AINF3190-<hook name>.txt` at the work-tree top level, including when Git was run from a nested sub-directory; artefacts contained 22–25 identifier lines with no `=` character; a hook executed outside any repository targeted `/AINF3190-post-commit.txt` at the filesystem root; a hook whose execute bit had been cleared produced Git's `hint:` and no artefact; and omitting the coreutils from `PATH` produced exit status 127.

No web sources were consulted for this section; every statement is drawn from the repository files and folders listed above.

# 6. SYSTEM COMPONENTS DESIGN

## 6.1 Core Services Architecture

### 6.1.1 Applicability Determination

**Core Services Architecture is not applicable for this system.**

The repository is a nine-path QA fixture whose seven fixture paths are `setup.sh`, `readme.md`, and five byte-identical POSIX shell scripts under `.githooks/` (`fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction`); the remaining two paths are the prose records under `blitzy/documentation/`. Verified with `git ls-files -s`, the five hooks are stored mode `100755` while `setup.sh`, `readme.md` and the two documentation records are stored `100644`; the six scripts share the shebang `#!/bin/sh`; the five hooks share one Git blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f` (md5 `56261703061837e3c94d26a19b08b473`, 148 bytes each); `.githooks` and `blitzy/` are the only directories in the work tree besides `.git`. There is no server, no daemon, no container, no orchestration manifest, no library, no database, no message broker and no network surface. A case-insensitive search of the seven fixture paths for `docker`, `kubernetes`, `terraform`, `service`, `daemon`, `systemd`, `listen`, `socket`, `port`, `nginx`, `haproxy`, `load balanc`, `circuit`, `retry`, `replica`, `cluster`, `http`, `curl`, `api`, `redis`, `kafka`, `queue` and `amqp` returns no matches; the two `blitzy/documentation/` records are excluded from that sweep because they are prose that discusses such vocabulary without containing any implementation.

Every unit of execution is a short-lived child process that the local Git client creates to run a hook. `ps` during a dispatch shows the hook shell as a direct child of the invoking shell; `/proc/self/fd` inside a dispatch shows only `/dev/null` on standard input and two inherited stream sockets — no listening socket, no bound port, no client connection. The only write in the entire codebase is a single shell redirection to a path on the local filesystem (hook line 3). The only durable state the system creates is two keys in `.git/config` plus at most five `AINF3190-<hook>.txt` files at the work-tree top level.

| Property that defines a service | Observed in this repository | Evidence |
|---|---|---|
| Independently deployable unit with its own lifecycle | No — all code ships inside the tracked work tree and arrives by `git clone` / `git pull`; nothing is built, packaged or released | 9 tracked paths (7 fixture paths), no manifest, no CI definition, no container file |
| Network or inter-process contract (RPC, HTTP, queue) | No — Git `exec`s the script in its own process tree, passing argv, stdin, environment and working directory, and reads only the exit status | `argc=2 args=[2 1796121117683249215]` measured for `fsmon`; no socket opened |
| Service registry and health/liveness checks | No — Git resolves hooks from local configuration; nothing probes them | `core.hooksPath` / `core.fsmonitor` in `.git/config`; no `.git/hooks/*` active (14 stock `*.sample` files only) |
| Replica count, load balancing, autoscaling | No — one process per dispatch, terminated when the hook exits; dispatch multiplicity is Git's decision | Measured 6.2 ms and ~11.7 MB peak resident set per dispatch; no pool, no queue, no proxy |
| Owned data store with redundancy or failover | No — one shared local directory capped at five files, rewritten in place | `>` truncating write on hook line 3; observed 261–353 bytes per artefact |

**How the prompt's areas are treated in this section.** Each area of the Core Services Architecture prompt is answered explicitly, and a "not applicable" verdict names the nearest mechanism that exists in the code plus the file that proves it, so the negative is as auditable as a positive finding would be.

| Prompt area | Determination | Basis in the checkout | Detailed in |
|---|---|---|---|
| Service boundaries and responsibilities | Not applicable as services; one provisioning job plus one capture unit with five entry points | `setup.sh`; one shared hook blob | 6.1.2.1 |
| Inter-service communication patterns | Fork/exec with inherited environment and exit status; no RPC or messaging | No client library, protocol or socket in any script | 6.1.2.2 |
| Service discovery mechanisms | Git's local hook lookup and the committed executable bit; no registry | `core.hooksPath`, `core.fsmonitor`, index mode 100755 | 6.1.2.3 |
| Load balancing strategy | Not applicable — Git dispatches serially; concurrency only from concurrent Git processes | No pool, proxy, queue or lock anywhere | 6.1.2.4 |
| Circuit breaker patterns | Not applicable — a static fail-open / fail-closed split by hook class replaces it | `reference-transaction` can abort a ref update | 6.1.2.5 |
| Retry and fallback mechanisms | No retry anywhere; the sole fallback is inside Git's fsmonitor client | No loop, conditional or `retry` token in any script | 6.1.2.6 |
| Horizontal / vertical scaling approach | Neither — cost scales with clone count and Git command rate, not replicas | No replica, autoscaler or sizing surface | 6.1.3.1 |
| Auto-scaling triggers and rules | None — the implicit trigger is Git's dispatch predicate, not a load metric | No configuration surface at all | 6.1.3.2 |
| Resource allocation strategy | Process-per-dispatch with inherited rlimits; storage capped at five files | No `ulimit`, `prlimit`, `nice` or `timeout` | 6.1.3.3 |
| Performance optimisation techniques | Single-pass pipeline, single write, data minimisation, late binding | Measured 6.2 ms per dispatch | 6.1.3.4 |
| Capacity planning guidelines | Bounded by process-creation rate and a writable work-tree top level | Measured dispatch multipliers per command | 6.1.3.5 |
| Fault tolerance mechanisms | Marker emitted before the only failing operation; fail-open except ref updates | Hook line order; exit status of the final pipeline stage | 6.1.4.1 |
| Disaster recovery procedures | Reconstruct from tracked blobs and re-run Git operations; no RTO or RPO | Single tracked blob per script | 6.1.4.2 |
| Data redundancy approach | None — one snapshot per hook name, truncated in place | `>` redirection; no append, rotation or backup | 6.1.4.3 |
| Failover configurations | None, except Git's own fsmonitor fallback to a full index scan | `warning: Empty last update token.` on every fsmon dispatch | 6.1.4.4 |
| Service degradation policies | Silent, layered degradation with exactly one blocking case | Read-only top level yields `fatal: ref updates aborted by hook`, exit 128 | 6.1.4.5 |

**What the process-per-event model means for service-level attributes.** The runtime shape is a fork-join call from Git into a shell script and back, repeated up to seven times per command. There is no persistent process to keep warm, no connection to pool, no registry entry to refresh and no replica to drain. Consequently, the attributes that a service architecture normally reviews — availability targets, replica counts, rolling deploys, health checks, inter-service retries and traffic routing — have no subject in this repository. What does exist, and what the rest of section 6.1 documents, is the cost, concurrency and failure behaviour of that fork-join call, because those are the properties the fixture's observers (a QA harness, or the operator reading a terminal) can actually be affected by. The architecture style, component inventory and data flow behind these statements are established in 5.1 and 5.2; this section re-reads them through a services lens rather than restating them.

### 6.1.2 Service Components

#### 6.1.2.1 Component Boundaries and Responsibilities

The system decomposes into three boundaries rather than into services: one one-shot provisioning job, one capture unit exposed at five entry points, and one shared local evidence store. Component definitions and per-component attributes remain in 5.1.2 and 5.2; the table below states what each boundary is responsible for and why it does not qualify as a service.

| Boundary | Responsibility | Why it is not a service | Evidence |
|---|---|---|---|
| Provisioning job — `setup.sh` | Confirm the execute bit the five tracked hooks already carry, route Git's hook lookup to `.githooks`, register `fsmon` as the fsmonitor program | Runs once to completion and exits; no listener, no request handler, no state; invoked by a human or CI step, never by another component | 4-line script, mode `100644`, 118 bytes; external commands `chmod`, `pwd`, `git config` ×2 |
| Capture unit — `.githooks/*` | On each dispatch, announce the dispatch on standard error and rewrite one artefact holding the sorted environment variable names | Five files, one Git blob (`acac0be9…`): a single implementation with five names, not five addressable components. Nothing calls a hook by name across a boundary — Git `exec`s a file path | Three identical lines per file, 148 bytes each, index mode 100755 |
| Evidence store — `AINF3190-<hook>.txt` | Hold the most recent capture per hook; the deliverable the ticket is measured on | No schema, no access layer, no concurrency control; a plain text file replaced in place, read by an out-of-repository consumer | `>` redirection on hook line 3; ≤5 files, 261–353 bytes observed, mode `0644` |

Two boundaries carry most of the architectural weight. **Configuration is the interface between provisioning and dispatch**: `setup.sh` writes `core.hooksPath=.githooks` (a relative path, which keeps resolving after the clone moves) and `core.fsmonitor="$(pwd)/.githooks/fsmon"` (an absolute path captured at provisioning time, which does not). **The work-tree top level is the interface between capture and consumption**: every artefact lands there because the hook asks Git for it (`git rev-parse --show-toplevel`), never because a path is compiled in. Responsibility for identity is delegated a third way — to the file name, through `basename "$0"` — so a copy of the hook saved under another name produces a differently named marker and artefact without any code change.

#### 6.1.2.2 Inter-Service Communication Patterns

All communication in this system is fork-join call and file handoff. Git `exec`s the hook as a synchronous child process, the hook reads its inputs from the inherited environment and the working directory, and control returns through the exit status. There is no network call, no message broker, no shared memory, no RPC stub and no protocol implementation in any tracked file.

| Channel | Direction | Observed shape | Consumer |
|---|---|---|---|
| Process creation | Git → hook, synchronous | Git executes the hook by path and waits for exit before continuing the operation | Git hook dispatcher (`fsmon` is invoked as the configured fsmonitor program instead) |
| `argv` | Git → hook | `fsmon` received two arguments — protocol version `2` and a 19-digit last-update token — and ignores them; no other channel is consumed either | Unused by the hook body |
| Process environment | Job → hook | One read per dispatch via `env`; reduced to names by `cut -d= -f1` with every value discarded | `AINF3190-<hook>.txt` |
| Standard error | Hook → operator | Exactly one marker line per dispatch, `AINF3190 HOOK <name> ran`, emitted before capture | The operator or CI log watching the Git command |
| Standard output | Hook → Git | Nothing is ever written to fd 1, deliberately, because Git parses the fsmonitor program's stdout as protocol tokens | Git's fsmonitor client |
| Exit status | Hook → Git | Status of the final pipeline stage (`sort`); interpreted per hook class by Git | Git decides whether to continue or abort (see 6.1.2.5) |
| File write | Hook → work tree | One truncating write of `AINF3190-<basename "$0">.txt` at the work-tree top level | Out-of-repository consumer |

Fan-out exists only inside a single Git command and is sequential, not concurrent: one `git status` produces 1 dispatch, `git checkout -b` 3, `git commit` 4, and `git merge --no-ff` 7 (four of them `fsmon`). Each dispatch is an independent short-lived process with no memory of the previous one, so there is no session, no handshake and no ordering guarantee other than the order in which Git forks them.

**Figure 6.1-1 — Service interaction diagram (actual process, configuration and evidence topology).**

```mermaid
flowchart LR
    subgraph Host["Single host, one trust and failure domain - developer workstation or CI runner"]
        Operator["Operator or CI step"]
        Setup["setup.sh<br/>one-shot provisioning job"]
        Cfg[".git/config routing table<br/>core.hooksPath relative<br/>core.fsmonitor absolute"]
        Git["Git client - the only dispatcher<br/>synchronous fork and exec, waits for exit"]
        Hooks["Five hook entry points, one implementation<br/>fsmon, reference-transaction, post-checkout,<br/>post-commit, post-merge"]
        Env["Inherited job environment<br/>NAME=VALUE block, read once per dispatch"]
        Marker["Standard error<br/>AINF3190 HOOK name ran"]
        Store["Work-tree top level<br/>AINF3190-name.txt, at most 5 files"]
        Consumer["Out-of-repository consumer"]
    end

    subgraph Absent["Absent from the repository - no component of this kind exists"]
        Net["No network listener, RPC or HTTP client"]
        Reg["No service registry, health check or heartbeat"]
        Broker["No message broker, queue or scheduler"]
        Datastore["No database, cache or replica"]
    end

    Operator -->|"sh setup.sh, exit 0"| Setup
    Setup -->|"chmod +x on 5 files (no mode change)"| Hooks
    Setup -->|"2 repository-local keys"| Cfg
    Cfg -->|"hook and fsmonitor lookup"| Git
    Git -->|"exec by path, argv, env, cwd"| Hooks
    Env -->|"env read per dispatch"| Hooks
    Hooks -->|"marker before capture"| Marker
    Hooks -->|"exit status only influence"| Git
    Hooks -->|"truncating write, last writer wins"| Store
    Store -->|"plain-text read"| Consumer
```

#### 6.1.2.3 Service Discovery Mechanisms

There is no registry, no name server and no health endpoint. Discovery is Git's own local lookup, driven by two configuration keys written once per clone, plus the executable bit, which the index already sets at 100755 and which therefore acts as a standing registration predicate for the four hooks that `core.hooksPath` routes.

| Discovery concern | Mechanism | Failure signal when it breaks |
|---|---|---|
| Locating the four `post-*` / `reference-transaction` hooks | `core.hooksPath=.githooks`, a relative value Git resolves against the work-tree root, so it survives both relocation and invocation from a sub-directory | Nothing breaks from a sub-directory run: the hooks stay executable, and the only damage is the fsmonitor value recorded below |
| Locating the fsmonitor program | `core.fsmonitor` holding an absolute path built from `$(pwd)` at provisioning time | Bootstrap run from a sub-directory records a non-existent path, and after relocation Git prints `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` while the Git command still exits 0 |
| Deciding whether a discovered hook may run | Executable bit committed at index mode 100755, confirmed — and, where a transport dropped it, restored — by `chmod +x .githooks/*` (`setup.sh` line 2) | A hook whose bit was lost is silently skipped with `hint: The '.githooks/<name>' hook was ignored because it's not set as executable.`; no marker, no artefact |
| Confirming that discovery succeeded | Nothing performs this check — `.git/config` is the only place provisioning is visible, and no script reads it back | Undetectable from inside the system; the absence of artefacts is the only evidence |

The asymmetry between the two keys is the single most consequential discovery fact in the architecture: four of five entry points keep being discovered after a clone is moved, while `fsmon` stops being discoverable, so a relocated clone degrades to four artefact types rather than failing outright. Because discovery state lives in `.git/config` (per clone, untracked) — the mode bits themselves travel with the code — each clone must still be provisioned independently, and nothing in the repository records that provisioning ever happened.

#### 6.1.2.4 Load Balancing Strategy

Not applicable. No load balancer, reverse proxy, worker pool, queue or admission control exists, and none is needed: Git serialises the dispatches it makes for a single command, so the hook work of one command is strictly sequential. Concurrency arises only when several Git processes run against the same work tree at once, and the operating system's scheduler, not the system, decides how they interleave.

The one place where concurrency is observable is the artefact name space. Each hook writes a fixed path derived from its own name, and no script contains a lock, a temporary file or an atomic rename (a search for `flock`, `mkdir`, `mv`, `lock` and `tmp` across `.githooks/*` returns nothing). Eight simultaneous executions of the same hook body in one work tree produced eight markers and a single artefact of 261 bytes and 20 intact lines — the last writer replaced the file, and because every writer produced identical content the result was coherent. Two readers of that file during the write could observe a truncated snapshot, which is the concrete cost of holding no coordination state at all. Concurrent dispatches of *different* hook names do not interact, because each writes its own file; four simultaneous distinct hooks produced four distinct artefacts.

#### 6.1.2.5 Circuit Breaker Patterns

No circuit breaker, bulkhead, timeout or outage threshold exists anywhere in the repository; there is no breaker state to open, half-open or close, and no counter that could trigger one. The functional equivalent is a static, per-hook-class split in how Git treats a failing dispatch, which the hooks inherit rather than implement.

| Hook class | Git's treatment of a non-zero exit status | Consequence observed |
|---|---|---|
| `post-checkout`, `post-commit`, `post-merge`, `fsmon` | Ignored — the operation proceeds | A blocked artefact path still leaves the commit created and the command at exit 0; only the capture is missing |
| `reference-transaction` | Honoured — the ref update is rejected | `fatal: ref updates aborted by hook`, Git exited 128, no ref written (top level at mode 0555) |

This is not a resilience mechanism that adapts; it is a fixed contract that decides, before any failure occurs, whether a failed capture can affect the caller. An operator who needs to know whether the fixture can block work has one fact to check: whether `reference-transaction` is among the entry points and whether the work-tree top level is writable. The error taxonomy behind the table is recorded in 5.4.3.

#### 6.1.2.6 Retry and Fallback Mechanisms

**Retry: absent by construction.** A search across `setup.sh` and all five hooks for `for`, `while`, `until`, `if`, `case`, `trap`, `set -e`, `exit`, `sleep`, `timeout`, `retry` and `backoff` returns no matches. Each dispatch is a single unguarded pass: the marker is printed, the pipeline runs once, the process exits. A failed capture is never re-attempted, and no component inspects the status of an earlier command. Provisioning has no automatic retry either, but its manual re-execution is safe — repeated `sh setup.sh` runs leave exactly one entry per configuration key, an unmodified tracked tree and exit 0, so re-running is the operator's idempotent recovery step rather than an automated one.

**Fallback: one, and it belongs to Git.** `fsmon` answers nothing on standard output, so Git's fsmonitor client discards the empty token, warns `warning: Empty last update token.`, and performs a full index scan instead of a token-assisted one. Results stay correct and the dispatch is still recorded; only the acceleration is lost. That fallback is Git's behaviour, triggered by the hook's silence — no script contains a fallback branch.

| Failure | Retried? | Fallback | Outcome |
|---|---|---|---|
| Artefact target not writable | No | None | Capture lost; operation continues for four entry points, ref update aborted for `reference-transaction` |
| `fsmon` returns no protocol token | No | Git scans the full index and warns | Correct status results; per-command cost rises |
| Committed execute bit lost in transit | No | `setup.sh` line 2 restores the mode when the operator re-runs it | Until then Git skips every hook, prints a hint, and the command succeeds with no evidence |
| `git rev-parse --show-toplevel` fails (outside a work tree) | No | None | Substitution collapses and the redirect targets `/AINF3190-<name>.txt`, a write outside the repository |
| Coreutils missing from `PATH` | No | None | Pipeline exits 127; indistinguishable at the Git level from a write failure |

### 6.1.3 Scalability Design

#### 6.1.3.1 Horizontal and Vertical Scaling Approach

Neither horizontal nor vertical scaling applies in the orchestrated sense: there is no replica count to raise and no instance size to change. The system has exactly two scaling axes, both of them environmental.

| Scaling axis | What scales | Per-unit cost | Coordination required |
|---|---|---|---|
| Clones and work trees | Provisioning work grows linearly; each clone needs its own `sh setup.sh` because both configuration keys are repository-local and untracked | Bootstrap measured at 18–19 ms per run, three external commands | None — no shared state, no registry entry, no cross-clone dependency |
| Git commands per work tree | Dispatch cost grows with the number of commands and with Git's dispatch multiplicity for each | ≈6.2 ms and ≈11.7 MB peak resident set per dispatch (20 dispatches in 0.125 s real, 0.040 s user, 0.122 s system) | None — processes are independent and short-lived |

Vertical scaling is not merely unnecessary but unexpressible: there is no heap, thread pool, connection pool, buffer or cache to size, and no configuration file in which a size could be stated. The only per-process resources the fixture consumes are the ones the host grants every child process, because no script sets a limit (see 6.1.3.3). The practical consequence for capacity planning is that this system never becomes a bottleneck by saturation; it only ever adds a fixed per-dispatch overhead to the Git commands that already run in the job.

#### 6.1.3.2 Auto-Scaling Triggers and Rules

No auto-scaler, replica controller, queue-depth monitor or throughput metric exists, and nothing in the repository can be configured to add one. The only thing that decides how much work the system performs is Git's dispatch predicate — a static function of the subcommand, the repository state and the configured hook names, not a measurement of load.

| Trigger (observed Git event) | Dispatches produced | Artefacts written |
|---|---|---|
| `git status`, `git diff --stat`, `git ls-files` | 1 `fsmon` | `AINF3190-fsmon.txt` |
| `git checkout -b <branch>` | `reference-transaction` ×2, then `post-checkout` | 2 of the 5 possible artefacts |
| `git commit` | `fsmon`, `reference-transaction` ×2, then `post-commit` | 3 |
| `git merge --no-ff` | `fsmon` ×4, `reference-transaction` ×2, then `post-merge` | 3 |

The predicate is selective in both directions, which matters for cost estimates: `fsmon` fired for `status`, `diff`, `ls-files` and `commit`, but stayed silent for `rev-parse`, `log`, `branch --list` and `checkout -b` on the same provisioned clone. Read-only plumbing commands therefore cost nothing, while commands that refresh the index pay for the fsmonitor consultation on every invocation.

#### 6.1.3.3 Resource Allocation Strategy

Allocation is process-per-dispatch with no reservation and no ceiling. Each dispatch is one `/bin/sh` process that spawns a small fixed set of external programs — `env`, `cut`, `sort`, one or two `basename` calls and one `git rev-parse` — and exits. The measured accounting for a single `post-commit` dispatch was exit status 0, peak resident set ≈11.7 MB for the process tree, 8.5 ms of system time against effectively no user time, and 8 blocks written. System time dominating user time is the expected signature: the cost is process creation, not computation.

| Resource | How it is allocated | Bound or ceiling | Evidence |
|---|---|---|---|
| CPU | No reservation, default scheduling class, no `nice` or `ionice`; the dispatch competes with the Git command that spawned it | None set by the system | No `nice`/`ionice`/`timeout`/`ulimit`/`prlimit` token in any script |
| Memory | One short-lived process tree per dispatch; nothing retained between dispatches | ≈11.7 MB peak, freed at exit | `resource.getrusage(RUSAGE_CHILDREN)` over one dispatch |
| Disk | At most five fixed-name artefacts at the work-tree top level, each truncated in place | 261–353 bytes and 20–26 lines observed per artefact; no rotation, no retention | `ls -l` on produced artefacts, mode `0644` |
| Process slots | One process tree per dispatch; concurrency multiplied by concurrent Git processes | Host process-creation rate | 8 concurrent dispatches executed without coordination and left one coherent artefact |
| Limits and quotas | None declared; the hook inherits the invoking process's resource limits and any container or job cgroup that encloses it | Wholly determined by the surrounding job | Absence of any limit-setting statement in the 6 scripts |

#### 6.1.3.4 Performance Optimization Techniques

The techniques present are those of keeping the work per dispatch minimal and constant, not those of making a scaled service efficient.

| Technique | Implementation | Effect |
|---|---|---|
| Single-pass pipeline, no temporary files | `env \| cut -d= -f1 \| sort > target` in one pipeline, one write at the end | One artefact write per dispatch (8 blocks observed); no intermediate files to clean or collide on |
| Data minimisation before the write | `cut -d= -f1` discards every value before sorting and writing | Artefacts stay at ~300 bytes and 20–26 lines; no variable value ever reaches disk |
| Fixed, bounded output set | One file name per hook derived from `basename "$0"` | No directory growth, no rotation logic, no retention job |
| Late binding of location | `git rev-parse --show-toplevel` resolved at dispatch time, never hard-coded | Artefact placement is independent of the directory the command was issued from |
| Identity without lookup | Marker and artefact names come from `$0` alone | No configuration read, no argument parsing, no branch in the hook body |
| Cheap bootstrap | Three external commands (`chmod`, `pwd` substitution, two `git config`) | Provisioning completes in 18–19 ms and is idempotent |

Two deliberate non-optimisations define the cost profile. First, no caching of the work-tree path: `git rev-parse` runs on every dispatch rather than reading a stored value, which is why the cost is ~6 ms rather than microseconds. Second, and far larger in effect, `fsmon` does not implement the fsmonitor protocol, so instead of accelerating index refreshes it makes them slower: 20 `git status --short` runs took 183 ms with `core.fsmonitor` registered versus 54 ms with it unset, an added ≈6.5 ms per consultation on top of the full index scan Git performs when no valid token is returned. That regression is intrinsic to the fixture's purpose — `fsmon` exists to observe that Git consults a monitor, not to accelerate Git — and it is the dominant performance fact an operator should carry into capacity planning.

#### 6.1.3.5 Capacity Planning Guidelines

No throughput, latency or availability target is defined for this system (see 5.4.6), so capacity planning here means predicting the overhead the fixture adds to the job that hosts it, and confirming the environment can absorb it. The parameters below are the only ones that need measuring.

| Parameter | Measured or derived value | Planning consequence |
|---|---|---|
| Cost per dispatch | ≈6.2 ms real, ≈11.7 MB peak resident set | Multiply by dispatch count to size the fixture's share of job runtime |
| Dispatch multiplier per command | 1 for `status`/`diff`/`ls-files`; 3 for `checkout -b`; 4 for `commit`; 7 for `merge --no-ff` | Estimate from the job's Git command mix, not from its command count alone |
| Added fsmonitor cost | ≈6.5 ms per index refresh with `core.fsmonitor` registered (183 ms vs 54 ms over 20 `git status` runs) | Included in the per-command figures above; the largest single overhead the fixture introduces |
| Provisioning cost per clone | 18–19 ms, one execution per clone | Multiply by clone count; `N` clones require `N` runs, with nothing verifying that any of them happened |
| Storage footprint | ≤5 files × ≤~400 bytes per clone, untracked and never reclaimed | Constant regardless of usage; no retention or compaction planning needed |
| Evidence capacity | Fixed at one snapshot per hook name | Additional commands add no storage and preserve no history — plan evidence collection around a single end-state snapshot per hook |

Three environment conditions bind capacity more tightly than any figure above, and each must be satisfied before the fixture can produce evidence at all: the work-tree top level must be writable (otherwise four entry points lose their captures silently and `reference-transaction` rejects ref updates); a POSIX shell with `env`, `cut`, `sort`, `basename` and `git` must be on `PATH` (otherwise the pipeline exits 127); and the clone must sit where it was provisioned, because the absolute `core.fsmonitor` path is invalidated by relocation. Because artefacts are untracked and no `.gitignore` exists, a broad `git add -A` in a provisioned clone will stage the evidence files themselves — a capacity concern for the repository's history rather than for the system's runtime, and one that argues for cleaning artefacts before any commit that matters.

**Figure 6.1-2 — Scalability architecture (the two real scaling axes, the measured multipliers, and the fixed bounds that make autoscaling meaningless).**

```mermaid
flowchart TD
    CL["Axis 1 - clones and work trees<br/>linear growth, no shared state<br/>N clones require N bootstraps at 18-19 ms each"]
    CM["Axis 2 - Git commands per work tree<br/>cost paid per dispatch, not per command"]
    M1["git status, diff, ls-files - 1 dispatch"]
    M2["git checkout -b - 3 dispatches"]
    M3["git commit - 4 dispatches"]
    M4["git merge --no-ff - 7 dispatches"]
    B1["Fixed per-dispatch bound<br/>approx 6.2 ms, approx 11.7 MB peak resident set"]
    B2["Fixed storage bound<br/>5 artefact names, 261-353 bytes each, no rotation"]
    B3["No replica count, no autoscaler,<br/>no queue depth, no pool to size"]
    L1["Binding constraint - writable work-tree top level"]
    L2["Binding constraint - POSIX shell and coreutils on PATH"]
    L3["Binding constraint - clone stays at its provisioning path"]

    CL --> CM
    CM --> M1
    CM --> M2
    CM --> M3
    CM --> M4
    M1 --> B1
    M2 --> B1
    M3 --> B1
    M4 --> B2
    B1 --> B3
    B2 --> B3
    B3 --> L1
    B3 --> L2
    B3 --> L3
```

### 6.1.4 Resilience Patterns

#### 6.1.4.1 Fault Tolerance Mechanisms

Tolerance is achieved by ordering and by omission rather than by supervision. The hook body has no conditional, no `trap`, no `set -e` and no `exit`, so nothing can short-circuit the notification path; the only statement that can fail is the last one, and its status is the process's status. The marker is printed *before* the capture runs, so a dispatch whose write fails still leaves a trace on standard error, and nothing is ever written to standard output — which is what allows one identical body to occupy both a protocol position (`fsmon`) and ordinary notification positions without corrupting either.

| Fault | Detected by | Contained how | Git outcome |
|---|---|---|---|
| Artefact target unwritable | Shell redirection fails; the pipeline exits non-zero | Nothing — the failure is reported only by the shell's own error text on stderr and by the absence of a fresh artefact | Operation continues for `post-*` and `fsmon`; the ref update aborts for `reference-transaction` |
| `fsmon` does not answer the protocol | Git's fsmonitor client parses empty output | Git warns `Empty last update token.` and rescans the full index | Correct results, higher cost |
| Committed execute bit lost in a non-preserving transport | Git's executable check before exec | Git prints `hint: The '.githooks/<name>' hook was ignored because it's not set as executable.`; `setup.sh` line 2 restores the committed mode | Command succeeds; no marker, no artefact until the repair run |
| Hook run outside a work tree | `git rev-parse --show-toplevel` fails, printing `fatal: not a git repository` | None — the substitution collapses and the redirect targets `/AINF3190-<name>.txt` | Write attempted outside the repository; no protection exists |
| Coreutils absent from `PATH` | Each pipeline stage fails to exec | None | Pipeline exits 127, indistinguishable at the Git level from a write failure |
| Repeated dispatch of the same hook | Not detected | Fixed file name and truncating write make repetition safe but lossy | Last snapshot wins; earlier evidence is destroyed |

The one deliberate asymmetry is that tolerance is *not* uniform: four of the five entry points are fail-open and one is fail-closed. That is a property of the host runtime's hook contract, not of the fixture's code, and it is documented as the system's single blocking path in 6.1.2.5.

#### 6.1.4.2 Disaster Recovery Procedures

No backup, snapshot, replication or restore tooling exists, but the system's durable state is entirely reconstructible: the code is tracked in Git, the configuration is re-derivable by re-running one script, and the evidence is re-generable by re-running the Git operations that dispatched the hooks. Recovery is therefore a manual sequence of tracked commands rather than a procedure with an owner and a time budget — no recovery-time objective and no recovery-point objective is defined anywhere in the repository.

| Loss | Recovery action | Residual loss |
|---|---|---|
| Artefacts deleted or overwritten | Re-run the Git operations that dispatch the hooks (`commit`, `checkout`, `merge`) and read the fresh artefacts | Every earlier snapshot of the same hook is unrecoverable by design |
| Activation lost (`.git/config` rewritten, clone re-created) | Run `sh setup.sh` from the work-tree top level, then confirm both keys are present and the hooks still report mode 0755 | None — configuration holds no evidence |
| Clone moved after provisioning | Re-run `sh setup.sh` from the new location so `core.fsmonitor` records the new absolute path | `fsmon` evidence from the interval before the re-run |
| Hook files edited or deleted locally | `git checkout -- .githooks` restores all five from blob `acac0be9…` at their committed mode 100755, so no `chmod` is needed | None |
| Bootstrap damaged | `git checkout -- setup.sh` restores the tracked 118-byte script | None |
| Clone never provisioned | Re-run `sh setup.sh` from the top level; verify both keys exist | All evidence from the unprovisioned period |

The recovery point is the most recent dispatch of each hook and nothing earlier; the recovery time is the duration of the Git commands needed to regenerate the snapshot. Both are properties of the truncate-in-place design rather than of any recovery mechanism. The full loss-scenario matrix, including its security-relevant entries, is in 5.4.7.

#### 6.1.4.3 Data Redundancy Approach

There is no redundancy of evidence. Each hook name maps to exactly one file, written with a truncating redirection, so the store holds a single mutable snapshot per entry point and never a history. No append mode, temporary file, atomic rename, generation number, checksum or backup copy appears in any of the five hook bodies, and no component ever copies an artefact elsewhere.

| Redundancy property | Status | Consequence |
|---|---|---|
| Copies per artefact | Exactly one, at the work-tree top level | A lost or overwritten file cannot be reconstructed from the system |
| Write atomicity | None — the target is truncated in place before the pipeline produces content | A concurrent reader can observe a partial snapshot during a write |
| Version history | None — no append, no timestamps, no sequence numbers | The number of dispatches and their order are invisible in the store |
| Access protection | Artefacts are created mode `0644` | Any local user who can read the work tree can read the snapshot of environment variable names |
| Protection from accidental commit | None — no `.gitignore` exists | A broad `git add -A` stages the artefacts into the repository |

The redundancy that does exist is in the *code*: five hooks are one blob, committed at a single mode, so there are no divergent copies to reconcile, and restoring them is a single checkout. Re-capture is also cheap — one Git command plus ≈6 ms per dispatch — which is why a snapshot policy without history was a reasonable trade against unbounded artefact growth.

#### 6.1.4.4 Failover Configurations

No failover configuration exists: there is no standby hook directory, no secondary evidence location, no alternate path for the capture, and no component that could take over from a failed one. A failure either degrades the capture or, in the single `reference-transaction` case, blocks the Git operation; in neither case does another component assume the failed component's role.

Two partial substitutes can be observed, and neither is failover in the service sense. Git's fsmonitor client substitutes a full index scan when the monitor returns no token — a functional substitution inside the host runtime that preserves correctness while losing acceleration. And the relative `core.hooksPath` value keeps the four routed hooks discoverable after a clone is relocated, while the absolute `core.fsmonitor` value does not, so a relocated clone continues at four-fifths of its capture coverage without any intervention.

| Failure | Automatic substitution | Manual action required |
|---|---|---|
| `fsmon` returns no protocol token | Git performs a full index scan | None |
| Clone relocated after provisioning | Four hooks keep working through the relative `core.hooksPath`; `fsmon` fails with `cannot exec` | Re-run `sh setup.sh` from the new location |
| Artefact target unwritable | None for `post-*` and `fsmon`; none for `reference-transaction`, whose ref update is rejected | Make the top level writable and repeat the Git operation; no automatic retry exists |
| Delivered from a fresh clone | None — an unprovisioned clone is inert even though its hooks are executable | Run `sh setup.sh` once from the top level |

#### 6.1.4.5 Service Degradation Policies

Degradation is layered and, with one exception, silent: nothing alerts, nothing retries, and no component reports that it has stopped producing evidence. The operator's only signals are stderr lines and missing files.

| Degraded state | What still works | What is lost | Signal | Git affected? |
|---|---|---|---|---|
| Clone never provisioned | Git behaves normally; the hooks are executable but nothing routes to them | All five artefact types; all markers | None from the system | No |
| Committed execute bit lost in transit (archive extraction, Windows checkout, `core.fileMode = false`) | Provisioning keys may be set | All captures, because Git skips every hook | `hint: The '...' hook was ignored because it's not set as executable.` | No |
| `fsmon` protocol unanswered | Capture, marker, other four hooks | Index-refresh acceleration | `warning: Empty last update token.` per consultation | No, but slower |
| Artefact target unwritable, `post-*` or `fsmon` | The Git operation completes normally | That dispatch's snapshot | Shell error text on stderr; absent artefact | No |
| Artefact target unwritable, `reference-transaction` | Earlier artefacts remain | The ref update itself is rejected | `fatal: ref updates aborted by hook`; exit 128 | Yes — the only blocking degradation |
| Clone relocated | Four of five entry points keep capturing | `fsmon` evidence | `fatal: cannot exec '<old path>/.githooks/fsmon'` while the command exits 0 | No |
| Coreutils unavailable | Nothing | Every capture | `env: not found` (or the failing stage) on stderr | Only for `reference-transaction`, via exit 127 |

The ordering of this ladder is what an operator must internalise before enabling the fixture on a repository whose top level may be read-only: degradation moves from *inert* (no hooks dispatched) through *silent loss of evidence* (most failures) to *blocked ref update* (`reference-transaction` with an unwritable target), and only the last state changes the outcome of the user's Git command.

**Figure 6.1-3 — Resilience pattern implementation (fail-open versus fail-closed, and the degradation ladder).**

```mermaid
flowchart TD
    Start["Git command in a work tree"]
    Prov{"Provisioned?<br/>core.hooksPath set"}
    Inert["No dispatch - clone inert<br/>Git unaffected, no evidence"]
    Exec{"Hook file executable?"}
    Skip["Git prints hint, hook skipped<br/>no marker, no artefact"]
    Run["Dispatch starts<br/>marker on stderr first"]
    Write{"Artefact target writable?"}
    Captured["Artefact replaced<br/>snapshot per hook, last writer wins"]
    Fail["Capture failed<br/>non-zero status from final pipeline stage"]
    Kind{"Hook class"}
    Open["Fail-open<br/>post-checkout, post-commit, post-merge, fsmon<br/>Git ignores status, operation proceeds"]
    Closed["Fail-closed<br/>reference-transaction<br/>fatal: ref updates aborted by hook, exit 128"]
    Fsmon["fsmon only - no stdout token<br/>Git warns Empty last update token<br/>full index scan, capture unaffected"]
    Manual["Operator makes target writable<br/>and repeats the Git command - no retry exists"]

    Start --> Prov
    Prov -->|"no"| Inert
    Prov -->|"yes"| Exec
    Exec -->|"no"| Skip
    Exec -->|"yes"| Run
    Run --> Write
    Run -.->|"fsmon dispatch"| Fsmon
    Write -->|"yes"| Captured
    Write -->|"no"| Fail
    Fail --> Kind
    Kind -->|"4 entry points"| Open
    Kind -->|"1 entry point"| Closed
    Closed --> Manual
```

### 6.1.5 Diagram Index and Cross-References

Three diagrams accompany this section, each labelled and scoped to one prompt area. Every diagram describes the fork-join interaction topology that replaces a service topology here; none of them contains a network hop, because the system has none.

| Figure | Title | What it establishes | Elaborated in |
|---|---|---|---|
| Figure 6.1-1 | Service interaction diagram | The complete interaction topology: one provisioning job, Git as the only dispatcher, five entry points, and the shared artefact store — with the four service constructs that are absent named explicitly | 6.1.2.2, with boundaries in 6.1.2.1 and discovery in 6.1.2.3 |
| Figure 6.1-2 | Scalability architecture | The two real scaling axes (clones, commands per clone), the measured dispatch multipliers per command type, the fixed per-dispatch and storage bounds, and the three binding environment constraints | 6.1.3.1 through 6.1.3.5 |
| Figure 6.1-3 | Resilience pattern implementation | The fail-open / fail-closed split at the single decision point that can block a Git operation, plus the degradation ladder from inert clone to skipped hook to aborted ref update | 6.1.4.1 through 6.1.4.5 |

| Related section | Relationship to 6.1 |
|---|---|
| 5.1 High-Level Architecture | Establishes the event-driven, process-per-event style and the two tiers (provisioning control plane, dispatch data plane) that 6.1.1 determines is not a service architecture |
| 5.2 Component Details | Owns the component definitions and per-component attributes (C-01 to C-06) that 6.1.2.1 re-reads as boundaries rather than services |
| 5.4 Cross-Cutting Concerns | Owns observability, logging, error handling, authentication, performance expectations and organisation-level disaster recovery; 6.1.4 covers the resilience behaviour of the dispatch path and defers the loss-scenario matrix and the error taxonomy to 5.4.3, 5.4.6 and 5.4.7 |
| 2.3, 2.6, 2.10 | Supply the feature-level dispatch diagnostics, the non-intrusive-operation requirement and the implementation considerations (including the ~6 ms dispatch measurement) that the scalability figures in 6.1.3 refine |
| 3.2, 3.7 | Establish the POSIX shell runtime, the absence of a package manifest, build system, CI definition or container image, which is the basis for the "no deployable unit" finding in 6.1.1 |
| 4.6 | Details the per-feature process flows whose fork-join steps Figure 6.1-1 shows in aggregate |

### 6.1.6 References

**Repository files and folders**

- `setup.sh` — the four-line provisioning bootstrap (118 bytes, mode `100644`, blob `8c771c89…`); establishes the idempotent executable-bit step and the two configuration writes that 6.1.2.1 and 6.1.2.3 treat as the provisioning boundary and the discovery mechanism.
- `.githooks/` — with `blitzy/`, one of the only two directories in the work tree besides `.git`; holds the five hook scripts and nothing else, all committed at index mode `100755`.
- `.githooks/fsmon` — the fsmonitor entry point registered through `core.fsmonitor`; source of the discovered `argc=2` invocation, the empty-token warning and the fsmonitor fallback described in 6.1.2.3 and 6.1.4.4.
- `.githooks/reference-transaction` — the only entry point whose failure aborts a ref update (`fatal: ref updates aborted by hook`, exit 128); basis of the fail-closed row in 6.1.2.5 and the blocking degradation in 6.1.4.5.
- `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge` — fail-open notification hooks; with `fsmon`, the four entries that continue after a failed capture.
- `.git/config` — repository-local configuration store; the two keys `core.hooksPath` (relative) and `core.fsmonitor` (absolute) are the system's only durable state and its whole discovery surface.
- `.git/hooks/` — contains only 14 stock `*.sample` files, confirming no hook is installed by the conventional mechanism.
- `readme.md` — records the fixture's ticket (AINF-3190), its subject (git hooks leaking the job environment), the "do not use for anything else" constraint that bounds the architecture's intended use, and the one-time activation command of line 5.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked Markdown records (mode `100644`); prose only, with no role in any boundary, discovery path or degradation state described here.

**Measurements taken from this checkout**

- `git ls-files -s` — the nine tracked paths: the five hooks at mode `100755` sharing blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`, and `setup.sh` (`8c771c89…`), `readme.md` (`805cbab6…`) plus the two documentation records at `100644`.
- Hook bodies (`cat -A`, all five identical, 148 bytes each, md5 `56261703061837e3c94d26a19b08b473`) — the marker-then-capture ordering and the single truncating write.
- Timing and resource probes — 20 sequential dispatches in 0.125 s real / 0.040 s user / 0.122 s system, and one dispatch at ≈11,736 KB peak resident set with 8 blocks written.
- Concurrency probes — 8 simultaneous same-hook dispatches left one coherent 261-byte artefact, and 4 simultaneous distinct hooks produced 4 distinct artefacts, with no locking primitive present in any script.
- Keyword searches over the seven fixture paths — no match for any container, orchestration, network, broker, database or service-framework term; no `for`, `while`, `if`, `case`, `trap`, `exit`, `ulimit`, `prlimit`, `nice`, `timeout` or `retry` in any script.

**Technical specification sections referenced**

- 5.1 High-Level Architecture; 5.2 Component Details; 5.4 Cross-Cutting Concerns (5.4.3 error handling, 5.4.6 performance expectations, 5.4.7 disaster recovery); 2.3, 2.6, 2.10; 3.2, 3.7; 4.6.

No external web source was consulted for this section; every statement rests on the repository files above and on observations made directly against this checkout.

## 6.2 Database Design

### 6.2.1 Applicability Determination

**Database Design is not applicable to this system.**

The repository is a Git hook instrumentation fixture: nine tracked paths, of which the seven fixture paths are `.githooks/fsmon`, `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge`, `.githooks/reference-transaction`, `readme.md` and `setup.sh`, and the remaining two are prose records under `blitzy/documentation/`. Its entire runtime behaviour is to print one marker line and redirect a sorted list of environment-variable *names* into a plain text file at the work-tree top level. There is no database engine, no driver, no schema definition, no migration tool, no object-relational mapper, no persistence library and no dependency manifest of any kind from which one could be installed.

| Condition a database design requires | Present | Evidence |
|---|---|---|
| A DBMS, embedded engine or key-value store | No | No manifest, lockfile or build file exists in the tree; no driver, DSN, connection string or credential appears in any file |
| Schema, DDL or migration artefacts | No | No `*.sql`, `*.db` or `*.sqlite*` file exists anywhere in the checkout; no migration directory or tooling config |
| Query workload or query language | No | No script issues a query; the only read-side access is a whole-file text read by a consumer outside the repository |
| Concurrent multi-writer access | No | One hook process per dispatch, each writing its own file; no locking, no transactions, no isolation levels referenced |
| Multi-entity data with relationships | No | The only record structure is a one-column list of identifier strings |
| Persistent service or data tier | No | No server, daemon or listener; every write is a local shell redirection |

The determination rests on a full-text search of the seven fixture paths for database vocabulary (`sql`, `sqlite`, `postgres`, `mysql`, `mongo`, `redis`, `database`, `db`, `orm`, `schema`, `migration`, `index`, `jdbc`, `odbc`, `connection pool`, `cache`), which returned no match in any of them, together with a filename search for database artefacts. The two `blitzy/documentation/` records are excluded from that vocabulary sweep by scope rather than by content: they are prose that names such concepts while containing no implementation. All seven fixture paths were read in full, and the working tree holds no ignored content. The branch trees now differ in exactly the way this section would expect — `4689983a` on `main` and `origin/main` carrying the seven fixture paths, and `ad45b07e` at `HEAD`, `0112_01` and `origin/0112_01` adding the two documentation records — and neither tree contains a database artefact.

**Why the system does not need one.** Its data is a by-product of observation, not a system of record. Each hook captures the environment of the process that invoked it, reduces that environment to identifier names, and overwrites a single file. The output is bounded at five files of environment-sized text, is final the moment a reviewer reads it, is consumed outside the repository, and is never queried, joined, aggregated or compared across runs by any code. A DBMS would add a dependency, a daemon and a connection path to a fixture whose stated purpose (`readme.md`: "QA test repo for AINF-3190 (git hooks leaking the job environment)") is to observe what a Git child process inherits — and would itself enlarge the process environment under test.

**What this section documents instead.** Two persistence surfaces do exist, and they are described below in database terms so the data posture of the system is stated rather than skipped:

| Store | Location | Payload |
|---|---|---|
| Hook evidence artefact | `<work-tree top level>/AINF3190-<hook name>.txt`, up to five files | Sorted environment-variable identifiers, one per line, values discarded |
| Repository-local Git configuration | `.git/config`, keys `core.hooksPath` and `core.fsmonitor` | Hook routing directory and fsmonitor script path |

Every remaining database concept is mapped below to an observed fact or explicitly marked not applicable: relationships, keys and record structure (§6.2.2); indexing, partitioning, replication and backup (§6.2.3); migration, versioning, archival, retrieval and caching (§6.2.4); retention, fault tolerance, privacy, audit and access control (§6.2.5); and query, cache, pooling, read/write splitting and batching performance (§6.2.6). The storage inventory itself is stated in §3.6 and the component ownership of the artefact store in §5.1.2; this section does not restate them but draws out their database-facing consequences.

### 6.2.2 Data Stores and Logical Data Model

**Entities.** The persistent model has three logical entities and one singleton configuration record. All three are realised as files on the local filesystem, not as tables in a schema.

| Entity | Realisation | Population | Lifetime |
|---|---|---|---|
| Hook identity | Names in `.githooks/`, resolved per dispatch as `basename "$0"` | Five possible values: `fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction` | Immutable, version-controlled |
| Evidence artefact | File `AINF3190-<hook name>.txt` at the work-tree top level | One per hook that has fired since the last manual cleanup; at most five | Until manually deleted |
| Identifier row | A single line of an artefact file | 22–26 rows observed per artefact | Replaced on every dispatch of its hook |
| Configuration record | `.git/config` keys `core.hooksPath`, `core.fsmonitor` | Exactly one record per clone once `setup.sh` has run | Life of the clone |

**Entity relationships.** Each hook identity owns at most one artefact and each artefact belongs to exactly one hook identity; the relationship is 1:0..1 and holds by construction, because the artefact name is derived from the same `basename "$0"` that identifies the hook. Each artefact contains zero or more identifier rows. Nothing relates one artefact to another: there is no shared key, no parent table and no join path between hooks, so the five artefacts form five independent relations.

```mermaid
erDiagram
    HOOK_IDENTITY ||--|| ARTEFACT : "names exactly one file"
    ARTEFACT ||--|{ IDENTIFIER_ROW : "holds 22 to 26 rows"
    CLONE ||--|| GIT_CONFIG : "holds one record after setup"
    HOOK_IDENTITY {
        string hook_name PK
    }
    ARTEFACT {
        string file_name PK
        int byte_size
        int row_count
    }
    IDENTIFIER_ROW {
        string identifier
        int position
    }
    GIT_CONFIG {
        string hooks_path
        string fsmonitor_path
    }
    CLONE {
        string work_tree
    }
```

**Record structure.** An artefact is a relation of arity one: a flat, header-less, newline-delimited list of identifier strings. There is no second column, no delimiter other than the line break, no quoting, no escaping and no terminator beyond the final newline. Row order is the lexicographic order produced at write time by `sort` under whatever collation the inherited locale supplies — the scripts never set `LC_ALL` — so "position" in the ERD is a physical ordering, not an attribute the system ever reads back.

| Hook artefact | Bytes observed | Rows observed |
|---|---|---|
| `AINF3190-fsmon.txt` | 286 | 22 |
| `AINF3190-post-checkout.txt` | 304 | 23 |
| `AINF3190-post-commit.txt` | 346 | 26 |
| `AINF3190-post-merge.txt` | 371 | 25 |
| `AINF3190-reference-transaction.txt` | 320 | 24 |

Sizes are not fixed: they grow linearly with the number of exported variables in the invoking job, and the counts above differ between hooks only because each dispatch inherits the environment of the Git process at that moment (a commit exports `GIT_AUTHOR_*`/`GIT_INDEX_FILE`-style variables that a `status` does not). No cap, truncation or rotation applies at any size.

**Keys and constraints.** The system declares none and enforces almost none. The table below is the complete inventory of key-like and constraint-like behaviour in the storage model.

| Key or constraint | Declared | Enforced by | Evidence |
|---|---|---|---|
| Artefact primary key (file name) | Implicit | `basename "$0"` used once for the name, so identity and file name cannot diverge | Hook line 3 |
| Row uniqueness | No | Nothing: `sort` runs without `-u`, so duplicates would pass through untouched | Hook line 3 |
| Row ordering | Implicit | `sort` at write time; never re-verified on read | Verified ascending order in produced files |
| Not-null / type / format check | No | Nothing: any byte string reaching standard output becomes a row | No validation step in any hook |
| Size or row-count limit | No | Nothing | 286–371 byte files observed; no cap in code |
| Timestamp, version or provenance column | No | Nothing: the file has no header and no metadata | Produced files contain identifiers only |
| Value exclusion (column-level control) | Partially | `cut -d= -f1` discards every value from the first `=` onward | Zero `=` characters in all five produced artefacts |

Two consequences follow directly from that table. First, ordering is created but never used: no in-repository consumer exists, so the sort is a convenience for the human reader and not an access path. Second, the only real constraint in the system — that values must not be stored — is a text transformation, not a constraint, and it fails for any value containing a newline: the continuation text lands on a line of its own where `cut` cannot distinguish it from a variable name, producing a row that is not a valid identifier. A similar caveat applies to uniqueness: because `env` normally emits each name once, duplicates are absent in practice, but the pipeline itself would preserve them.

**Configuration record.** `.git/config` holds the second store as a two-attribute singleton written by `setup.sh`: `core.hooksPath` takes the literal relative value `.githooks`, while `core.fsmonitor` takes an absolute path built at run time from `$(pwd)`. The first attribute is portable across clones; the second binds the record to the machine, directory and clone in which provisioning ran, so a copied checkout carries a value pointing at the original location. Neither value is ever read by repository code — Git reads them — and neither is versioned, since `.git/config` is untracked by construction.

### 6.2.3 Indexing, Partitioning, Replication and Backup Architecture

**Indexing strategy.** There is no index. No artefact is accompanied by a sidecar file, no identifier is stored in a sorted structure that is reused between reads, and no component in the repository reads an artefact at all — the consumer is outside the checkout, per `readme.md`. The single access path is a sequential scan of a whole file of 22–26 lines, so any index would cost more than it saved.

| Access pattern | Mechanism available | Cost |
|---|---|---|
| Read one hook's identifiers | Full sequential read of that hook's file | One file open, 286–371 bytes |
| Look up a single identifier | None; the reader scans the file it already holds | Zero additional I/O |
| Read across hooks | Read up to five independent files and compare them by hand | Five file opens, no join key exists |
| Read prior versions of one hook | None; history is not retained | Not possible |

The lexicographic ordering produced by `sort` at write time is a physical, clustered ordering, not an index: it is derived afresh on each dispatch and discarded with the file it orders. The nearest thing the system does to indexing is the use of the file name itself as a direct-access key — the hook identity is encoded in the path, so a consumer needs no search to find a given hook's evidence.

**Partitioning approach.** Partitioning exists and is horizontal by hook identity. The partition key is the hook name used in the file name, which yields a maximum of five partitions, one per script in `.githooks/`. Each partition receives writes only from dispatches of its own hook, so the five hooks never contend with one another, and a merge (which dispatches `fsmon` four times, `reference-transaction` twice and `post-merge` once) writes into three partitions without cross-partition interference.

| Partition dimension | Applied | Reason |
|---|---|---|
| By hook identity | Yes, one file per hook, maximum five | File name is built from `basename "$0"` |
| By time | No | Each dispatch truncates its partition; no dated or append-only files exist |
| By size | No | Files are a few hundred bytes; no split threshold in any script |
| By clone or host | Emergent only | Each work tree holds its own copy; nothing coordinates them |

Within a partition there is no concurrency control: a dispatch opens the file with truncating `>` redirection, with no lock file, no temporary file and no atomic rename, so two concurrent dispatches of the same hook leave whichever finished last, and a reader racing a write can observe a truncated or partially written file. Because no history is kept, a lost update is unrecoverable.

**Replication configuration.** Replication is not applicable. The store is a set of ordinary files in one work tree on one filesystem, written by a child process of a local Git command; no script opens a socket, resolves a host or contacts a service, and nothing in the tree configures a replica, a log-shipper or a synchronisation target. The five artefacts are untracked and therefore not transported by `git push`; the only thing that crosses clones is the hook code itself, and it arrives as ordinary version-controlled content.

```mermaid
flowchart TB
    subgraph CloneA["Clone A - host 1"]
        AWrite["Hook dispatch<br/>truncating write"]
        AStore[("AINF3190-*.txt<br/>local filesystem, mode 0644")]
        AWrite --> AStore
    end
    subgraph CloneB["Clone B - host 2"]
        BWrite["Hook dispatch<br/>truncating write"]
        BStore[("AINF3190-*.txt<br/>local filesystem, mode 0644")]
        BWrite --> BStore
    end
    Remote[("Remote Git repository<br/>hook scripts and readme only")]
    Remote -->|"clone or pull delivers code"| AWrite
    Remote -->|"clone or pull delivers code"| BWrite
    AStore -.->|"no replica channel: artefacts untracked, never pushed"| BStore
```

| Replication dimension | Mechanism | Consequence |
|---|---|---|
| Clone to clone | None | Each clone's artefacts describe only its own dispatches; two clones of the same repository show different environments |
| Host to host | None | No network path exists in any script |
| Same host, two work trees | None | Config keys are repository-local, so each work tree routes to its own copy |
| Read replica or standby | None | No durable primary exists to replicate from |

**Backup architecture.** No backup exists in any form: no dump, snapshot, archive job, retention window, offsite copy or restore procedure is defined in the repository, and no dependency could produce one. The store is nevertheless *regenerable* rather than merely unprotected, which is the closest property to recoverability the system has:

| Component | Backup mechanism | Recovery route |
|---|---|---|
| `AINF3190-<hook>.txt` artefacts | None | Re-run the Git operation that fires the hook; content reflects the environment of that new dispatch, not the lost one |
| `.git/config` keys | None | Re-run `sh setup.sh` from the work-tree top level; both keys are rewritten idempotently |
| Hook scripts | Git history | Clone or check out the repository |

No RPO, RTO, durability target or restore-time guarantee is stated anywhere, and none can be inferred: an artefact's value ends when it is read, so losing it after consumption costs nothing, while losing it before consumption costs a single repeated Git command.

### 6.2.4 Data Management

**Migration procedures.** Not applicable: there is no schema, so there is no schema migration. The functional equivalent of a migration is an edit to the third line of the hook script — the capture pipeline — which changes the record format for every subsequent dispatch. Because all five hooks are the same Git blob (`acac0be9be8551cc7e27f1eb58a83d990ec57a5f`), such a change lands atomically across all five entry points and cannot leave one hook emitting an older format than another.

| Change type | Mechanism | Migration path |
|---|---|---|
| Record format change | Edit hook line 3; propagates to all five hooks by virtue of the shared blob | None for existing artefacts: they are not rewritten, re-read or tagged |
| New hook added | Add a script to `.githooks/`; `setup.sh` makes it executable on the next run | None; a sixth artefact simply appears |
| Routing change | Edit `setup.sh`; re-run it | Re-run overwrites both keys idempotently |
| Artefact relocation | Requires a code change, since placement is resolved at dispatch time | Existing files are left behind at the old location, unmanaged |

The absence of a migration path has one practical consequence: files produced before and after a format change are indistinguishable to a reader, because no artefact carries a version marker.

**Versioning strategy.** Data is unversioned and the system provides no way to version it. An artefact has no header, no schema-version field, no timestamp and no producer identifier beyond its own file name, so a consumer cannot tell which revision of the hook wrote it, when, or by which Git command. Version control applies only to the code: the five hooks and `setup.sh` are tracked, while the artefacts are not. `core.repositoryformatversion` in `.git/config` is Git's own repository-format field and carries no information about this system's data.

**Archival policies.** None exist. Every dispatch truncates its target before writing, so the previous content is destroyed rather than archived, and there is no second-generation file, no date-stamped copy and no rotation limit. A consumer that needs history must copy the file out of the work tree at read time — an action entirely outside the repository, consistent with the `readme.md` restriction that the fixture is not to be used for anything else. Artefacts are also not ignored: no `.gitignore` exists anywhere in the checkout, and `git add AINF3190-fsmon.txt` succeeds, so an artefact can be committed into version history. That is an accidental archive at best — once tracked, the same path is both a committed file and a dispatch target, and the next hook that fires reports the file as modified.

**Data storage and retrieval mechanisms.** Storage is one truncating redirection to a path resolved at dispatch time; retrieval is an ordinary whole-file text read. The write path is a five-process pipeline, each stage of which is data-losing by design except the placement stage.

| Stage | Command | Effect on the data |
|---|---|---|
| Capture | `env` | Reads the inherited environment as `NAME=VALUE` lines; nothing is written back |
| Column projection | `cut -d= -f1` | Keeps the field before the first `=`, discards every value |
| Ordering | `sort` | Lexicographic order under the inherited locale; no deduplication |
| Placement | `> "$(git rev-parse --show-toplevel)/AINF3190-$(basename "$0").txt"` | Truncates and rewrites the target; last dispatch of a hook wins |

There is no transaction and no durability primitive around the write: no temporary file, no `fsync`, no atomic rename. A failure between truncation and write completion therefore leaves an empty or partial artefact rather than preserving the previous one, and a concurrent reader can observe that intermediate state. On the read side there is no query interface, no accessor library and no consumer inside the repository; the contract is only that the file holds one identifier per line.

**Caching policies.** No caching policy exists because no cache exists. The one cache-like slot the system touches is Git's fsmonitor hook, which `setup.sh` points at `.githooks/fsmon`. That script implements none of the fsmonitor protocol — it ignores its arguments and writes nothing to standard output — so the slot yields no index acceleration and instead produces the warning `Empty last update token.` on every consult while performing a full index scan. The effect is the opposite of caching: a per-command cost with no reuse. The only caching in play is the operating system's page cache, which is neither configured nor invalidated by any code in the repository.

### 6.2.5 Compliance Considerations

**Data retention rules.** No retention rule is implemented, configured or documented. Nothing expires, rotates, compresses or deletes an artefact; the only removal path is a manual filesystem delete performed outside the repository, and the fixture's `readme.md` restricts the repository to its QA purpose rather than prescribing cleanup. Retention is therefore indefinite and unbounded in *time* while bounded in *volume* at five files per work tree.

| Data class | Retention rule | Effective retention | Removal path |
|---|---|---|---|
| Environment identifier list | None | Until manually deleted; overwritten in place each dispatch | Manual `rm`, out of repository |
| Artefact mtime | None | Overwritten each dispatch, so it reflects only the last dispatch | Not applicable |
| Configuration record (`.git/config`) | None | Life of the clone | Manual `git config --unset` or re-clone |
| Diagnostic marker on stderr | None | Only as long as the terminal or job log retains it | Not applicable |

Because no `.gitignore` exists and `git check-ignore` reports the artefacts as unignored, they also persist as untracked entries in `git status` and can be staged — a retention path that was never designed but is available and was verified to succeed.

**Backup and fault tolerance policies.** No backup policy exists (§6.2.3). Fault tolerance is accidental and asymmetric: the probe hooks are written so that a failed write cannot change a Git operation's outcome in four of five cases, but `reference-transaction` is invoked before the reference update is committed, so its non-zero exit status aborts the operation — the only route by which this fixture can block Git, and the route recorded in §2.6.2 (`fatal: ref updates aborted by hook`, exit 128) when the work-tree top level was made read-only.

| Failure mode | Effect on stored data | Effect on Git |
|---|---|---|
| Work-tree top level unwritable | Artefact not written or left empty | Aborts a ref update when `reference-transaction` fails; other hooks are fail-soft |
| Dispatch interrupted mid-write | Truncated or partial artefact; previous content already destroyed | Operation's exit status decided by the last pipeline stage |
| No work tree at all | Target collapses to `/AINF3190-<hook name>.txt` outside the repository; verified on a non-repository directory | Command continues |
| Environment value containing a newline | Extra, non-identifier row written into the artefact | Unaffected |
| Two concurrent dispatches of one hook | Last writer wins; no lock, no merge, no history to reconcile | Unaffected |
| Disk full | Zero-length artefact | Failure surfaces only through the pipeline's exit status |

**Privacy controls.** The system's one deliberate privacy control is data minimisation: `cut -d= -f1` retains the name before the first `=` and discards every value, which was verified as zero `=` characters across all five produced artefacts. That control protects values, not metadata, and it has documented gaps:

| Exposure | Status | Evidence |
|---|---|---|
| Variable values on disk | Prevented for single-line values | `cut -d= -f1`; zero `=` observed in artefacts |
| Continuation text of multi-line values | Not prevented | A value containing a newline yields an extra row that is not a real variable name |
| Sensitive identifier *names* | Not filtered | No redaction list, denylist or allowlist exists in any hook |
| Reading by other local users | Not prevented | Files are created mode 0644 under umask 0022; world-readable |
| Encryption at rest or in transit | Absent | Plain `>` redirection to local storage; no cryptography anywhere |

Nothing inside the repository can enumerate or delete data about a subject: there is no query interface, no owner list and no deletion API, so any access or erasure request is satisfied only by manual filesystem work. The repository's own framing should be read alongside this: `readme.md` describes it as a QA fixture for "git hooks leaking the job environment", which makes the exposure of the job's identifier set the intended observation, and "Do not use for anything else" the governing restriction on where that exposure may occur.

**Audit mechanisms.** Auditability is minimal and non-durable. Each dispatch writes the fixed marker `AINF3190 HOOK <hook name> ran` to standard error before capturing, which records that a hook fired and which one, but that line survives only in whichever terminal or job log captured it. The artefact records *what* was captured and, through its file modification time, *when it was last captured*; it holds no timestamp of its own, no producer identity beyond its file name and no chain of prior states.

| Audit question | Answerable from | Durability |
|---|---|---|
| Which hooks have fired in this work tree | Presence of the five artefact files | Until manual deletion |
| When a hook last fired | Artefact modification time | Overwritten each dispatch |
| What a hook captured on that occasion | The artefact content | Until the next dispatch of that hook |
| Whether a hook fired at all, in order | Marker lines in the console or job log | Transient |
| Whether an artefact was altered after capture | Nothing | Not detectable |

The last row is the significant gap for any audit use: an artefact is an ordinary writable file with no signature, checksum or append-only property, so a hand-written file is indistinguishable from one a hook produced. The system supplies evidence of the environment, not evidence *about* the evidence.

**Access controls.** Access control is entirely delegated to the host filesystem's discretionary permissions. There are no roles, grants, per-row policies, secrets or key material in the system: no script reads a credential, and no network endpoint exists to authenticate against.

| Principal | Access to artefacts | Basis |
|---|---|---|
| User that ran the Git command | Full read, write, delete | Ownership of the file it created |
| Other local users on the host | Read where mode 0644 permits | `umask` 0022 in the verified environment; no chmod in any hook |
| Read access to routing configuration | Read the two keys in `.git/config` | Permissions on the `.git` directory |
| External consumer | Read only, by design | Reads files it copies out of the work tree |

Two properties follow. First, the effective control is the work tree's own permissions, so a shared checkout on a multi-user host exposes every captured identifier to every local user. Second, `core.fsmonitor` stores an absolute path from the machine that ran provisioning, disclosing the local filesystem layout to anyone who can read `.git/config` — an exposure inherent to per-clone Git configuration rather than something this fixture adds.

### 6.2.6 Performance Optimization

**Query optimization patterns.** Not applicable: no query engine, planner, optimizer or statistics collector exists. Retrieval is a whole-file read whose cost is linear in the row count, and the row count is the size of an environment block.

| Operation | Complexity | Observed scale |
|---|---|---|
| Capture and reduce | O(n) over environment size | 22–26 rows |
| Order | O(n log n) on 22–26 rows, once per dispatch | Negligible against process startup |
| Full retrieval | O(n) sequential read | 286–371 bytes |
| Lookup of one identifier | O(n) scan of a file already in memory | No secondary structure to exploit |

The only pre-computation the system performs is the write-time `sort`, which trades one sort per dispatch for a scan-free read on the consumer side. No further optimisation is possible or needed: dispatch cost is dominated by the number of processes created, not by the volume of data handled, so an index or a summary structure would increase cost.

**Caching strategy.** There is no caching strategy, because there is no cache (§6.2.4). Worth stating here as a performance property: the one cache slot the fixture occupies actively costs performance. `setup.sh` points `core.fsmonitor` at `.githooks/fsmon`, but that script answers nothing on standard output, so Git emits `Empty last update token.` on every consult and then performs the full index scan it would have performed without the hook — the probe adds a dispatch and a warning without delivering any of the acceleration the fsmonitor mechanism exists to provide. No application-level cache, warm-up path, invalidation rule or eviction policy exists on either side of the artefact store.

**Connection pooling.** Not applicable: the system opens no connection of any kind, holds no session and has no server to pool against. The nearest analogue is process reuse across dispatches, and there is none — every dispatch is a fresh `/bin/sh` that exits immediately. Measured from the script text, one dispatch performs six external command executions plus the shell itself:

| Command | Purpose | Executions per dispatch |
|---|---|---|
| `basename "$0"` | Hook identity for the marker and the file name | 2 |
| `git rev-parse --show-toplevel` | Artefact directory | 1 |
| `env` | Read the inherited environment | 1 |
| `cut -d= -f1` | Project the name column | 1 |
| `sort` | Order the identifiers | 1 |

Because multiplicity is uncollapsed (below), a single `git merge --no-ff` with hooks active dispatches seven hook processes — `fsmon` four times, `reference-transaction` twice and `post-merge` once — which is roughly fifty process spawns for one user command. This is the system's dominant runtime cost and the reason no pooling or interpreter sharing was attempted: POSIX shell without modules offers no mechanism for it.

**Read/write splitting.** Not applicable: there is one store, one filesystem and one writer at a time, so there is nothing to split reads from. The consequence is not a performance problem but a consistency one — the single truncating writer and the consumer's whole-file read are not isolated, so a read that overlaps a dispatch can observe an empty or partially written file, and no snapshot, multi-version or read-only replica exists to fall back on. Where a consumer must be certain of a complete read, the only available technique is to copy the file out of the work tree when no dispatch is running.

**Batch processing approach.** There is no batching, debouncing, coalescing or queueing. Multiplicity produced by Git is absorbed by overwrite instead: each dispatch rewrites the same target from scratch, so commits of work are discarded rather than merged.

| Triggering operation | Dispatches of one hook | Writes to its artefact |
|---|---|---|
| `git status` | `fsmon` once | 1 |
| `git checkout -b` | `reference-transaction` twice | 2, last wins |
| `git commit` | `fsmon` once, `reference-transaction` twice | 3 total across two files |
| `git merge --no-ff` | `fsmon` four times, `reference-transaction` twice | 6 across two files |

Each of those writes repeats the full capture pipeline, so write amplification is proportional to Git's dispatch multiplicity and none of it is aggregated. Because the artefact is a last-known-state file, the repetition is behaviourally harmless — but it also means the store can never accumulate, and the per-work-tree footprint stays fixed at five files regardless of how long the fixture is exercised.

### 6.2.7 Data Flow Diagram

The system moves data through four boundaries: an inherited environment block (read-only, in memory), a capture pipeline (in process), a filesystem store (the five artefact files), and a consumer outside the repository. Provisioning contributes a separate control flow that carries configuration rather than evidence.

```mermaid
flowchart LR
    subgraph Source["Source of record"]
        EnvBlock["Invoking job environment<br/>NAME=VALUE block, read once"]
        Operator["Operator or CI runner"]
    end
    subgraph Provision["Provisioning - once per clone"]
        SetupScript["setup.sh"]
        GitConfig[(".git/config<br/>core.hooksPath, core.fsmonitor")]
    end
    subgraph Dispatch["Dispatch - per Git command"]
        GitDispatch["Git command and hook dispatcher"]
        HookProc["Hook process /bin/sh"]
        Reduce["Capture pipeline<br/>env, cut, sort"]
    end
    subgraph Store["Persistent store"]
        Artefacts[("AINF3190-hook.txt<br/>up to five files, mode 0644")]
        Stderr["Standard error marker line<br/>transient, never stored"]
    end
    subgraph Consume["Consumption - outside the repository"]
        Reviewer["QA reviewer or external harness"]
    end
    Operator --> SetupScript
    SetupScript -->|"two keys, idempotent"| GitConfig
    GitConfig -->|"routing read before every command"| GitDispatch
    GitDispatch -->|"fork, exec, argv, work directory"| HookProc
    EnvBlock -->|"inherited by the child process"| HookProc
    HookProc --> Reduce
    Reduce -->|"names only, sorted, truncating write"| Artefacts
    HookProc -->|"marker text"| Stderr
    Artefacts -->|"whole-file text read"| Reviewer
```

| ID | Transformation | Input to output | Location |
|---|---|---|---|
| D-1 | Configuration rendering | `$(pwd)` plus literal `.githooks` to two config values | `setup.sh` lines 3–4 |
| D-2 | Hook identity resolution | Executed path to bare hook name | `basename "$0"` |
| D-3 | Environment reduction | `NAME=VALUE` block to name column | `cut -d= -f1` |
| D-4 | Ordering | Unordered names to sorted names | `sort` |
| D-5 | Placement | Sorted names to a named file at the work-tree top level | `>` redirection |
| D-6 | Consumption | Artefact file to an out-of-repository judgement | Outside the system |

**Flow properties.** The evidence path is a straight line from an inherited environment to a single file; nothing fans out, nothing joins and no state is carried between dispatches except the artefact's own previous content, which is destroyed rather than referenced. Data at rest is exactly the five artefacts plus two configuration values — there is no intermediate store, no queue, no staging area and no spool. Data in flight is a stream of short text lines through pipeline processes, held only in memory. No network boundary is crossed: no script performs name resolution, opens a socket or invokes a transfer tool, so all data remains on the host that ran the Git command. The only flow *between* stores is the absence of one — artefacts are never read by the configuration store or by Git, and the configuration is never written by a hook.

**Write ordering and its failure windows.**

```mermaid
flowchart TD
    StartNode["Dispatch begins"] --> Marker["Write marker line to standard error"]
    Marker --> Resolve["Resolve directory via git rev-parse --show-toplevel"]
    Resolve -->|"substitution empty"| Outside["Target collapses to /AINF3190-hook.txt at filesystem root"]
    Resolve -->|"directory resolved"| Truncate["Open target for writing and truncate"]
    Truncate --> Pipeline["Run capture pipeline into the open file"]
    Pipeline -->|"all stages succeed"| Complete["Artefact holds this dispatch's capture"]
    Pipeline -->|"a stage fails"| Partial["Artefact empty or truncated; previous content already lost"]
```

Two properties of that sequence matter for anyone relying on the data. The marker precedes the write, so the diagnostic survives a failed capture. The truncation precedes the pipeline, so the store has no rollback path and a reader overlapping the write sees a partial state rather than a previous version.

### 6.2.8 References

- `readme.md` — establishes that the repository is a QA fixture for AINF-3190 (git hooks leaking the job environment), that it must not be used for anything else, and that activation is the one-time `sh setup.sh` run described on its fifth line; the governing restriction behind the retention and privacy findings.
- `setup.sh` — the only writer of the configuration record: `git config core.hooksPath .githooks` (line 3) and `git config core.fsmonitor "$(pwd)/.githooks/fsmon"` (line 4), plus the idempotent `chmod +x .githooks/*` (line 2); source of the machine-specific absolute path finding.
- `.githooks/post-commit` — the three-line capture pipeline: stderr marker on line 2, `env | cut -d= -f1 | sort > "$(git rev-parse --show-toplevel)/AINF3190-$(basename "$0").txt"` on line 3; the definition of the record structure, the value-exclusion control, the ordering, the truncating write and the artefact naming.
- `.githooks/post-checkout`, `.githooks/post-merge`, `.githooks/reference-transaction` — same content as `post-commit` (one Git blob), establishing that the five artefacts are independent partitions of one schema-free record format and that a format change propagates atomically.
- `.githooks/fsmon` — the non-conforming fsmonitor stub whose ignored argv produces `Empty last update token.`; evidence that the system occupies a cache slot without caching.
- `.githooks/` — the five-script hook suite, tracked at index mode 100755, maximum population of the artefact store's partition space.
- `AINF3190-<hook name>.txt` (runtime artefacts, not tracked) — the evidence store itself: five files of 286–371 bytes and 22–26 lines, mode 0644 preserved under umask 022, zero `=` characters, one identifier per line, written by a truncating redirection that keeps the store a last-known-state snapshot.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked Markdown records that complete the nine-path census and that are excluded from the vocabulary sweep in §6.2.1; they contain no store, schema or query.
- Whole-tree search results — no `*.sql`, `*.db`, `*.sqlite*`, `.gitignore` or `.gitattributes` file exists in either branch tree (`4689983a` on `main`/`origin/main`, `ad45b07e` at `HEAD`/`0112_01`/`origin/0112_01`), and none of the seven fixture paths contains database, driver, ORM, schema, migration, JDBC/ODBC, connection-pool or cache vocabulary. Basis for the §6.2.1 determination.

Cross-referenced specification sections: §2.5 (F-004 artefact placement and its single point of failure), §2.6 (F-005 non-intrusive operation and the `reference-transaction` abort path), §3.6 (storage inventory and write semantics), §5.1.2 (C-03 configuration store and C-05 evidence artefact store).

## 6.3 Integration Architecture

### 6.3.1 Integration Scope and Applicability

**Integration with external systems, third-party services, published APIs and message middleware is not applicable to this system.** The repository contains no network client, endpoint, credential, serialization format or broker binding. A case-insensitive scan of the seven fixture paths (`setup.sh`, `readme.md`, `.githooks/fsmon`, `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge`, `.githooks/reference-transaction`) for forty-six integration terms — `http`, `url`, `curl`, `wget`, `socket`, `port`, `listen`, `api`, `rest`, `graphql`, `grpc`, `soap`, `webhook`, `json`, `xml`, `yaml`, `queue`, `kafka`, `amqp`, `rabbit`, `mq`, `redis`, `sqs`, `sns`, `pubsub`, `topic`, `broker`, `stream`, `batch`, `cron`, `schedule`, `retry`, `backoff`, `token`, `auth`, `oauth`, `bearer`, `secret`, `password`, `tls`, `ssl`, `endpoint`, `dns`, `proxy`, `gateway`, `rate_limit`, `throttl`, `version` — returns no match in any of them. The two tracked `blitzy/documentation/` records are excluded from that scan by scope rather than by content: they are prose that does contain `http`, `url`, `version` and similar vocabulary, while adding no client, binding or format of its own. The refs have diverged — tree `4689983a` on `main` and `origin/main`, tree `ad45b07e` at `HEAD`, `0112_01` and `origin/0112_01` — and neither tree contains an integration artefact beyond the seven fixture paths.

| Integration concern | Required by this system | Evidence in the checkout |
|---|---|---|
| External API, RPC or endpoint to call | No — nothing in the system calls out, and nothing calls in | Zero occurrences of URL, host, port, HTTP verb, `rest`, `grpc`, `graphql` or `webhook` vocabulary in the seven fixture paths |
| Message broker, queue, topic or stream processor | No — producer and consumer both live inside one process tree, synchronously | No broker, queue, topic, consumer-group or client-library term; no dependency manifest from which a client could be installed |
| Third-party or cloud service | No — the fixture runs entirely on the host that invokes Git | Section 3.5 records no SDK, credentials file, endpoint contract or egress requirement |
| Identity provider, token service or secret store | No | No `token`, `auth`, `oauth`, `bearer`, `secret` or `password` term in any fixture path; the clone sets an empty `credential.helper` and `core.askpass=echo` (3.5) |
| External persistence or cache service | No | No driver, DSN or connection string; storage is a local file per hook (6.2.1) |
| Network transport of any kind | No | No `socket`, `port`, `dns`, `proxy` or `tls` term; every write is a shell redirection to a path on the local filesystem |

**Why the system needs none.** `readme.md` states the system's entire purpose in one sentence: it is a "QA test repo for AINF-3190 (git hooks leaking the job environment)", with the restriction "Do not use for anything else", followed by the one-time activation command. The subject of observation is what a Git child process inherits — its environment block, its working directory, its argument vector, its streams. A network client, a queue producer or an HTTP call inside a hook body would enlarge the environment under test, add a failure mode that does not belong to the behaviour being measured, and require credentials the fixture deliberately does not carry (the capture discards every variable *value*, keeping only names). The absence is therefore an architectural property, not an unfinished area, and it has three practical consequences: the system can be exercised on a host with no egress, it needs no contract-versioning or deprecation policy of its own (3.8), and it offers no integration surface that could be tested or monitored from outside (3.5).

**The four boundaries that do exist.** Integration vocabulary finds no subject here; what the system genuinely takes part in is four local contracts with the host runtime and with whoever reads its output. Each is examined in the rest of this section.

| Boundary | Counterpart | Direction | Contract |
|---|---|---|---|
| Dispatch | Git's hook dispatcher | Inbound | `execve` of a script path with an argument vector, the work-tree root as working directory, the inherited environment, a standard-input stream and an exit status |
| Fsmonitor | Git's fsmonitor client | Bidirectional | Program path from `core.fsmonitor`, argument vector `2 <token>`, standard output as the protocol channel, exit status as a support signal |
| Configuration | `git config` writing `.git/config` | Outbound, once per clone | Two repository-local keys, `core.hooksPath` and `core.fsmonitor`, read by Git on every command |
| Evidence | A consumer outside this repository | Outbound | One plain-text file per hook name at the work-tree top level, one identifier per line (6.2.2) |

**How the prompt's areas are answered.** Each area is addressed explicitly, and where the mechanism named by the area does not exist the nearest real mechanism is documented in its place, so the negative finding is as auditable as a positive one.

| Prompt area | Determination | Nearest real mechanism | Detailed in |
|---|---|---|---|
| API Design | Not applicable as a published interface; the system implements Git's hook interface instead | Per-dispatch argument, stdin, stream and exit-status contract | 6.3.2 |
| Message Processing | No middleware; dispatch is a synchronous, fire-and-forget call whose only emitted message is one stderr line | Git's dispatch sequence and the truncating artefact write | 6.3.3 |
| External Systems | No third-party system; the sole counterparts are Git, the POSIX toolchain and the operator-level remote | Hook lookup routing, fsmonitor protocol, toolchain inventory | 6.3.4 |
| Required diagrams | Produced as four figures, none of them containing a network hop, because the system has none | Integration flow, API architecture, message flow, sequence of a commit | 6.3.5 |

### 6.3.2 API Design

**The system publishes no API.** It implements Git's hook interface and is therefore invoked rather than called: there is no request a client can construct, no endpoint, no schema and no response body. What plays the role of an API here is the argument, stream and exit-status contract that Git applies to each entry point, plus the four channels through which the hook answers. Everything below maps the prompt's API-design areas onto that contract; where an area has no subject, the nearest real mechanism is named with the evidence that settles it.

**Protocol specification.** The transport is local process creation: Git forks and `execve`s the script path from `core.hooksPath` (or the program path from `core.fsmonitor`), sets the working directory to the work-tree root, and waits for the process to exit. There is no network protocol, no serialization format, no framing and no handshake. Measured against the provisioned clone, each entry point receives the following interface.

| Entry point | Invocation event | Arguments observed | Standard-input payload |
|---|---|---|---|
| `.githooks/post-checkout` | A checkout or switch that updates the work tree | 3 — previous HEAD SHA, new HEAD SHA, flag `1` (branch checkout) | Empty; not consumed |
| `.githooks/post-commit` | A commit object has been created | 0 | Empty; not consumed |
| `.githooks/post-merge` | A merge that updates the work tree | 1 — `0` (not a squash merge) | Empty; not consumed |
| `.githooks/reference-transaction` | Each state change of a ref-update transaction | 1 — `committed` (also `prepared`, `aborted`) | `<old> <new> <ref>` lines, e.g. `8bb92c76… a9fe2e6f… refs/heads/main` |
| `.githooks/fsmon` | Index refresh consulting the filesystem monitor | 2 — `2` (protocol version), last-update token (empty on first consult) | Empty; not consumed |

All five entry points received the work-tree root as their working directory, including when the Git command was issued from a nested subdirectory, which is why artefact placement does not depend on where the operator stood. The whole of the fixture's use of that interface is one line: no hook reads an argument, and none reads standard input (a search for `read`, `cat` and stdin handling across `.githooks/*` returns nothing), so the entire argument and payload surface shown above is discarded on arrival.

| Response channel | Written by | Observed content | Read by |
|---|---|---|---|
| Standard error | Hook line 2, before capture | Exactly one line, `AINF3190 HOOK <name> ran` | The operator or the job log |
| Standard output | Nothing ever writes to it | Empty by design, because Git parses the fsmonitor program's stdout as protocol tokens | Git's fsmonitor client |
| Exit status | The final pipeline stage, `sort` | `0` on success; non-zero when the redirect target cannot be opened or a pipeline stage cannot be executed | Git, interpreted differently per hook class (6.3.3) |
| Filesystem | Hook line 3 | `AINF3190-<hook name>.txt`, sorted identifier names, one per line | A consumer outside this repository |

**Authentication methods.** Not applicable, and the absence is deliberate rather than incomplete. There is no caller identity to establish: the only party that invokes the system is the Git process of the user who typed the command, running under that user's own credentials. No hook reads a token, a password, a certificate or an environment secret; the capture pipeline keeps variable *names* and discards every value, which removes the main reason a hook of this kind would need secret handling at all. The single authentication-like gate is the filesystem execute bit: when it was cleared on a hook, Git refused to run it and printed `hint: The '.githooks/post-commit' hook was ignored because it's not set as executable.` — the operating system's permission check standing in for any credential check. The full absence statement for authentication, sessions and secrets is recorded in 5.4.5.

**Authorization framework.** Authorization is delegated to the host filesystem's discretionary permissions; the system defines no roles, grants, scopes or policies, because it has no operation a caller could be authorized to perform.

| Permission | Governs | Evidence |
|---|---|---|
| Execute on `.githooks/*` | Whether Git runs a hook at all; `setup.sh` line 2 (`chmod +x .githooks/*`) grants it to every entry point in one step | With the bit cleared, Git skipped the hook, printed the hint, and the command still exited 0 |
| Write on the work-tree top level | Whether the capture succeeds, and for `reference-transaction`, whether the ref update is allowed | Read-only top level produced `fatal: ref updates aborted by hook`, exit 128 |
| Write on `.git/config` | Who can provision a clone, and therefore who can activate or redirect the five entry points | Both routing keys are repository-local and untracked; nothing records who wrote them |

**Rate limiting strategy.** None exists: no quota, counter, token bucket, backoff, concurrency cap or admission control appears in `setup.sh` or in any hook. The only limiter is Git's own dispatch predicate, a static function of the subcommand, the repository state and the configured hook names. The measured dispatch load per command is therefore the entire rate-limiting picture.

| Command | Dispatches | Composition observed |
|---|---|---|
| `git status --short` | 1 | `fsmon` |
| `git checkout -b <branch>` | 3 | `reference-transaction` ×2, `post-checkout` |
| `git commit --allow-empty` | 4 | `fsmon`, `reference-transaction` ×2, `post-commit` |
| `git merge --no-ff` | 9 | `fsmon` ×4, `reference-transaction` ×4, `post-merge` |

Two qualifications belong with those figures. `fsmon` participates only when the command actually refreshes the index, so its presence varies with repository state; and section 6.1.3.2 recorded 7 dispatches for `merge --no-ff` on an earlier probe, the difference being the number of `reference-transaction` invocations (2 there, 4 here). Because multiplicity is Git's decision, a consumer cannot bound the system's work without knowing which Git commands the surrounding job runs — the capacity view of the same fact is in 6.1.3.2 and 6.1.3.5.

**Versioning approach.** There is no interface versioning to manage. The system does not negotiate a version, expose a version field, deprecate anything or publish a compatibility policy; the only version token it ever receives is the fsmonitor protocol version in `argv[1]` (`2`), which it ignores. `core.fsmonitorHookVersion` is left unset, `core.repositoryformatversion` in `.git/config` is Git's own field and says nothing about this system, and the artefact format carries no header, schema version or timestamp (6.2.4). Code identity substitutes for interface versions: all five hooks are one Git blob, `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`, so the interface cannot be versioned at five different levels at once. The compatibility that does matter is the host's — which Git capabilities must be present for each entry point to fire — and that matrix is owned by 3.8.

**Documentation standards.** Documentation is `readme.md`: a heading and one three-clause sentence recording the ticket, its subject and the restriction on use. Nothing describes the interface — no argument table, no stream contract, no file format, no example, no changelog, and no comment inside any script.

| Documentation artefact | Present | Where the contract is actually established |
|---|---|---|
| Interface description (arguments, streams, exit status) | No | Git's upstream hook documentation; this repository records none of it |
| Artefact format description | No | The single redirection on hook line 3 — the field separator is the line break and values are dropped by `cut -d= -f1`, both undocumented |
| Naming convention | Implicit only | `AINF3190` prefix in the marker and the file name; identity taken from `basename "$0"` |
| Usage or provisioning instructions | No | `setup.sh` itself; the requirement to run it from the work-tree root is stated nowhere (5.4.3 records what happens when it is not) |
| Change history | No | Git commit history of the five files |

The practical consequence for an integrator is that the interface must be read out of a three-line script: nothing in the repository declares that identifiers arrive sorted, that values are excluded, that stdout is reserved, or that only `reference-transaction` can affect a Git operation.

### 6.3.3 Message Processing

**No message-processing infrastructure exists.** There is no broker, queue, topic, consumer, producer library, scheduler, stream processor or batch job in the repository, and none could be added without introducing the network dependency the system is defined by not having (6.3.1). What exists instead is a single message class — the *dispatch event* — that Git raises inside its own process, delivers synchronously by `execve`, and never tracks once the child exits. The patterns below describe that delivery model, because it is the whole of the system's messaging behaviour; the sequence diagrams in 6.3.5 show it end to end.

**Event processing pattern.** Processing is synchronous, in-process and fire-and-forget in effect: the producer (Git) blocks on the consumer (the hook) and reads exactly one outcome from it — the exit status — while the hook's real output goes to a side channel (standard error and a file) that Git never inspects.

| Pattern | Present | Manifestation in this system |
|---|---|---|
| Event-driven dispatch | Yes | Git selects hook names from the operation and the configured routing, then executes each matching script |
| Request/response | No | The hook answers nothing Git parses, except in the fsmonitor position where an empty answer is the response |
| Publish/subscribe | No | One producer, one subscriber per event, addressed by file name; no topic, no fan-out to multiple consumers |
| Fire-and-forget | Yes | The hook writes its own side effects; Git ignores its status for four of five entry points |
| Polling or scheduling | No | Nothing runs on a timer; dispatch happens only inside a Git command |
| Correlation identifiers | No | Identity comes from `basename "$0"`; no dispatch id, trace id or timestamp is recorded (5.4.2) |
| Delivery guarantee | None stated | Each dispatch runs exactly one process; the record it leaves is overwritten by the next dispatch of the same hook |
| Ordering | Partial | Order is Git's fork order within one command and is observable only in the live stderr sequence, never in the artefacts |

**Message queue architecture.** Not applicable. There is no enqueue or dequeue operation, no persistence of pending work, no acknowledgement, no redelivery, no dead-letter path, no visibility timeout and no backpressure: every dispatch is a child process that starts and finishes inside the Git command that raised it, so there is never a backlog to hold. The nearest thing to a queue is the dispatch sequence of a single command, and it is strictly sequential and unrecorded. Concurrency exists only when several Git processes run against one work tree at the same time; no hook takes a lock, uses a temporary file or renames atomically, so two dispatches of the same hook race on one path and the last writer wins — the concurrency behaviour, including the eight-writer probe, is documented in 6.1.2.4 and 6.1.4.3.

| Queue concern | Mechanism | Consequence |
|---|---|---|
| Buffering of pending events | None | Multiplicity is absorbed by overwrite rather than queued |
| Acknowledgement and redelivery | None | A failed capture is never retried; the next dispatch is an unrelated event |
| Ordering guarantee across commands | None | Two commands' captures of the same hook are indistinguishable in the store |
| Consumer groups or competing consumers | None | Each hook name has exactly one consumer — itself |
| Backpressure | None | A slow hook delays only the Git command that spawned it |

**Stream processing design.** Three streams cross the boundary and each has a fixed role; only one of them ever carries structured data, and the system deliberately does not read it.

| Stream | Direction | Content observed | The system's behaviour |
|---|---|---|---|
| Standard input | Git → hook | Empty for four entry points; for `reference-transaction`, one `<old> <new> <ref>` line per updated ref, e.g. `8bb92c76… a9fe2e6f… refs/heads/main` | Never read — no hook contains `read`, `cat` or any stdin handling; the payload is discarded unread and Git's write completes normally |
| Standard output | Hook → Git | Always empty | Reserved and kept silent, because Git parses this stream as fsmonitor protocol tokens; writing diagnostics here would corrupt the protocol position |
| Standard error | Hook → operator | One `AINF3190 HOOK <name> ran` line per dispatch | The only message the system emits; emitted before capture so a failed capture still leaves a trace (5.4.2) |

The unread `reference-transaction` payload is the most consequential streaming detail. Git distinguishes the `prepared` and `committed` states by invoking the hook twice with different arguments and ref lists, and the fixture's artefact keeps only the last of those invocations — which is why a single ref update leaves one file while four dispatches occurred during a merge, and why the intermediate state is invisible to any consumer of the store. Nothing breaks as a result: the payload is advisory to hooks that validate ref updates, and this hook validates nothing.

**Batch processing flows.** There is no batching, coalescing, debouncing, windowing or aggregation. Multiplicity produced by one Git command is not merged into a batch; it is applied to the same target repeatedly, so the store reflects the last write rather than the set of events.

| Command | Events raised | Artefact writes | Surviving records |
|---|---|---|---|
| `git status --short` | 1 `fsmon` | 1 | `AINF3190-fsmon.txt` |
| `git checkout -b <branch>` | 2 `reference-transaction`, 1 `post-checkout` | 3 | 2 files |
| `git commit` | 1 `fsmon`, 2 `reference-transaction`, 1 `post-commit` | 4 | 3 files |
| `git merge --no-ff` | 4 `fsmon`, 4 `reference-transaction`, 1 `post-merge` | 9 | 3 files |

The only durable effect of repetition is cost: each event repeats the full capture pipeline (`env`, `cut`, `sort`, one truncating write), so write amplification tracks Git's dispatch multiplicity exactly, while the store size stays fixed at five files per work tree (6.1.3.4, 6.2.6).

**Error handling strategy.** The system has no handlers, retries, timeouts, circuit breakers or fallbacks of its own; error handling is the exit status of the final pipeline stage, interpreted by Git according to the hook's position in its lifecycle. The strategy is therefore a fixed split that is decided before any failure occurs.

| Failure | Signal Git receives | Git's reaction observed | Hook outcome |
|---|---|---|---|
| Capture target unwritable, `post-*` or `fsmon` | Non-zero exit from the failing stage | Status ignored; the Git command completes normally | Capture lost silently apart from the shell's own error text |
| Capture target unwritable, `reference-transaction` | Non-zero exit | `fatal: ref updates aborted by hook`, exit 128, ref and commit not created | Capture lost and the user's operation is refused |
| `fsmon` exits non-zero or answers nothing | Non-zero status, empty stdout | No warning for exit 1; for empty stdout, `warning: Empty last update token.` followed by a full index scan | Capture still written; acceleration lost |
| Hook not executable | Nothing — the hook is never executed | `hint: The '…' hook was ignored because it's not set as executable.`; command exits 0 | No marker, no artefact |
| Toolchain missing from `PATH` | Non-zero exit (127) | Indistinguishable from a write failure; ignored for `post-*` | Capture lost |

Two properties of this strategy deserve emphasis because they are what an integrator must design around. First, the message the system emits on failure is Git's own diagnostic, not one of its own: the fixture never prints an error, so the only evidence a capture failed is a shell message on stderr and the absence of a refreshed file. Second, there is no recovery path inside the system at any node — no retry, no alternate target, no queue to replay from — so recovery is always a repeated Git command performed by the operator. The wider error taxonomy and degradation ladder are in 5.4.3 and 6.1.4.5; Figure 6.3-4 in 6.3.5 shows the abort path as a sequence.

### 6.3.4 External Systems

**The system integrates with no third-party system, and its only external counterparts are the host runtime it plugs into.** Three of them exist: the Git binary that dispatches the hooks and supplies the configuration surface, the POSIX toolchain the scripts execute, and — at operator level only, never from hook code — the Git remote from which the repository was cloned. Each is a process or a filesystem interface that is already present on any machine able to run a Git command; none requires an account, a credential, an endpoint, an egress rule or an installation step of its own (3.5, 3.8).

**Third-party integration patterns.** No pattern in the conventional sense applies: there is no client to a remote service, no webhook to receive one, no adapter, no anti-corruption layer and no service mesh. The pattern the system does implement is *in-process instrumentation by side effect* — it occupies an extension point that the host process already offers and records what it observes to a local file, coupling to the host only through interfaces the host already exposes.

| Third-party category | Used | Evidence |
|---|---|---|
| External API or SaaS platform | No | No URL, host, port or client library in any fixture path; the scan in 6.3.1 returns no match for API or network vocabulary |
| Cloud provider, object storage or managed queue | No | No SDK, credentials file, endpoint contract or egress requirement; the fixture runs offline |
| Identity, secrets or certificate service | No | No credential is read or written; the capture discards variable values |
| Observability or telemetry platform | No | The only signal is the stderr marker and the local artefact (5.4.1) |
| Hosted issue tracker or chat integration | No | The ticket identifier `AINF3190` is a literal in text and file names, never a network call |
| Package registry or dependency source | No | No manifest, lockfile or build definition exists — the seven fixture paths are the whole delivery, the other two tracked paths being prose records |

**Legacy system interfaces.** There is no legacy adapter, shim, protocol bridge or translation layer, because there is no legacy system to reach. The interface the fixture consumes — Git hook names, argument shapes, stdin payloads and exit-status semantics — is instead one of the longest-lived and most backward-compatible interfaces in the toolchain: hooks are invoked by file name from a directory, and their arguments and exit semantics are host-defined rather than negotiated. The cost of that stability is that nothing in this repository pins the host version: no manifest, no `.gitattributes`, no documentation of a minimum Git release, and no capability check at provisioning time. A host missing `core.hooksPath`, external fsmonitor support or the `reference-transaction` hook silently loses the corresponding entry points, and no code path detects the loss. The gated capabilities and their upstream introduction points are catalogued in 3.8.

The one structured protocol in play is the fsmonitor program contract, and the fixture deliberately implements none of it: it ignores the protocol version and time token it receives, writes nothing to standard output, and lets Git emit `warning: Empty last update token.` on every consultation. That non-conformance is the fixture's subject rather than a defect to be repaired — a conforming implementation would report changed paths instead of capturing the environment.

**API gateway configuration.** No gateway, proxy, load balancer or ingress exists. The functional analogue is Git's local hook lookup, which decides before every command which program handles which event, from two repository-local keys plus a filesystem permission check.

| Routing concern | Mechanism in this system | Failure signal when it breaks |
|---|---|---|
| Event-to-handler routing for four entry points | `core.hooksPath=.githooks`, stored as a relative value and resolved against the work-tree root, so it survives both relocation and invocation from a subdirectory | Value absent (clone never provisioned): no hook fires and no artefact appears — a commit in a fresh clone produced none |
| Routing of the fsmonitor event | `core.fsmonitor="$(pwd)/.githooks/fsmon"`, an absolute path captured at provisioning time | After relocating the clone: `fatal: cannot exec '<old absolute path>/.githooks/fsmon': No such file or directory`, while `git status` still exits 0 |
| Handler eligibility | The execute bit, committed at index mode 100755 and restored by `setup.sh` line 2 when a transport has discarded it | With the bit cleared: `hint: The '.githooks/post-commit' hook was ignored because it's not set as executable.` and the command still exits 0 |
| Health or readiness check | None — nothing verifies that provisioning succeeded | Undetectable from inside the system; the absence of artefacts is the only evidence |

The responsibilities that a gateway normally carries — TLS termination, credential injection, quota enforcement, request logging, canary routing — have no analogue here, because there is no request to terminate, authenticate, meter or log.

**External service contracts.** Four contracts bind the system to its host, and one conventions-level contract binds it to its consumer. Each was verified by observation on this checkout rather than assumed.

| Contract | Counterpart | Terms observed | Verification |
|---|---|---|---|
| Hook dispatch | Git's hook dispatcher | Script path from routing; arguments per entry point; work-tree root as working directory; inherited environment; stdin stream; exit status as the only reply | Instrumented hooks recorded argv, cwd and stdin for all five entry points |
| Fsmonitor program | Git's fsmonitor client | Program path from `core.fsmonitor`; argv `2 <token>`; stdout parsed as protocol output; exit status as a support signal | `argc=2`, `argv[1]=2`, empty token, empty stdout, warning per consultation |
| Exit-status semantics | Git, per hook class | `post-*` and `fsmon` statuses ignored; `reference-transaction` status honoured before the ref update is committed | Non-zero `reference-transaction` → `fatal: ref updates aborted by hook`, exit 128, commit absent |
| Artefact consumption | A consumer outside this repository | Plain text at the work-tree top level; one identifier per line; sorted; single truncating write per dispatch | Five artefacts of 286–353 bytes and 22–25 lines, zero `=` characters, no header or timestamp |
| Repository transport | The Git remote configured in the clone | `remote.origin.url=https://github.com/lakshya-blitzy/AINF-3190.git`; empty `credential.helper`; `core.askpass=echo`; operator-initiated clone, fetch and push | Recorded in the clone's untracked `.git/config`; no hook code contacts it (3.5) |

**External dependency inventory.** Every dependency the system has is a program already required to run a Git command, or a filesystem property of the work tree. Versions below are those observed on the host where this documentation was verified; nothing in the repository declares or constrains them.

| Dependency | Role | Version observed | Failure mode if absent or unsuitable |
|---|---|---|---|
| Git (`git`) | Dispatches hooks, resolves the work-tree root with `rev-parse --show-toplevel`, stores the two routing keys | 2.43.0-1ubuntu7.4 | Without `core.hooksPath` support no hook is dispatched and no evidence exists; without external-fsmonitor support or the `reference-transaction` hook, one entry point each is silently lost (3.8) |
| POSIX shell (`/bin/sh`) | Interprets `setup.sh` and all five hooks through their `#!/bin/sh` shebang | `dash` 0.5.12-6ubuntu5+sec1 | Scripts cannot run; a non-conforming shell could break provisioning or capture |
| GNU coreutils | `chmod` in provisioning; `env`, `cut -d= -f1`, `sort`, `basename` in every capture | 9.4-3ubuntu6.3 | Missing utility → pipeline exits 127, the capture is lost, and `reference-transaction` refuses ref updates |
| `pwd` (shell builtin) | Builds the absolute fsmonitor path in `setup.sh` line 4 | Provided by the shell | No absolute path recorded, so the fsmonitor entry point is not registered |
| Writable work-tree top level | Target of every capture, resolved per dispatch | Mode 0755 directories, files created 0644 under `umask` 0022 | `post-*` captures vanish silently; `reference-transaction` aborts the ref update with exit 128 |
| Execute-bit-preserving transport | Carries the hooks' committed 100755 mode from the index into the checkout | Index mode 100755 for all five hooks | A transport that drops the bit yields Git's `hint: ... ignored because it's not set as executable.` and no evidence until `setup.sh` line 2 restores it |
| Locale (`LC_COLLATE` et al.) | Determines the collation `sort` applies to the identifier list | `LANG` unset, `LC_CTYPE=C.UTF-8` | Artefact ordering is not byte-comparable across hosts, though still deterministic within one |

No dependency manifest, lockfile, container image, build definition, CI configuration or version declaration exists in the repository — `git ls-files` returns exactly nine paths, of which the seven fixture paths are the whole delivery — so the inventory above is the complete set of external requirements and 3.8 states the adoption conditions that follow from it.

### 6.3.5 Integration Diagrams and Message Flows

Four diagrams accompany this section. None of them contains a network hop, a broker, a gateway or an external service, because the system has none; each instead shows one of the four local boundaries established in 6.3.1. Diagram conventions follow 4.1.

**Figure 6.3-1 — Integration flow: the four real boundaries and the integrations that do not exist.**

```mermaid
flowchart LR
    subgraph HostRuntime["Host runtime - one machine, one trust and failure domain, no network hop"]
        Operator["Operator or CI job"]
        Setup["setup.sh<br/>provisioning job"]
        Cfg[(".git/config<br/>core.hooksPath relative<br/>core.fsmonitor absolute")]
        GitClient["Git client<br/>hook dispatcher and fsmonitor client"]
        EntryPost["post-checkout, post-commit, post-merge<br/>notification entry points"]
        EntryRt["reference-transaction<br/>the only blocking entry point"]
        EntryFs["fsmon<br/>fsmonitor protocol position"]
        Marker["Standard error<br/>AINF3190 HOOK name ran"]
        Store[("Artefact store<br/>AINF3190-name.txt, at most 5 files")]
    end
    subgraph AbsentIntegrations["Absent from the repository - no component of this kind exists"]
        NoApi["No external API, RPC, webhook or client library"]
        NoBroker["No broker, queue, topic or stream processor"]
        NoIdentity["No identity provider, secret store, gateway or telemetry platform"]
    end
    Consumer["Consumer outside the repository"]

    Operator -->|"sh setup.sh from the work-tree root"| Setup
    Setup -->|"two configuration keys"| Cfg
    Setup -->|"chmod +x on five files"| EntryPost
    Cfg -->|"routing read before every command"| GitClient
    GitClient -->|"execve with argv, cwd, env, stdin"| EntryPost
    GitClient -->|"execve before the ref update is committed"| EntryRt
    GitClient -->|"program path, protocol version 2, token"| EntryFs
    EntryFs -->|"empty stdout, exit 0, full-index fallback"| GitClient
    EntryPost -->|"marker before capture"| Marker
    EntryRt -->|"marker, then capture"| Marker
    EntryPost -->|"truncating write, one file per hook name"| Store
    EntryRt -->|"truncating write, last writer wins"| Store
    EntryFs -->|"capture of the same body"| Store
    Store -->|"plain-text read"| Consumer
    Marker -->|"terminal or job log"| Operator
```

**Figure 6.3-2 — API architecture: the interface surface, its request channels and its four response channels.**

```mermaid
flowchart TD
    GitClient["Git process - the only client of this interface"]
    Request["Request side, supplied by Git on every dispatch<br/>argv of 0 to 3 values, cwd at the work-tree root,<br/>inherited environment block, stdin empty except reference-transaction"]
    Surface["Interface surface - five entry points, one implementation<br/>fsmon, post-checkout, post-commit, post-merge, reference-transaction"]
    RespStdout["stdout - reserved and always empty<br/>fsmon protocol channel kept silent"]
    RespStderr["stderr - AINF3190 HOOK name ran<br/>one line per dispatch, emitted before capture"]
    RespExit["exit status - status of the final pipeline stage<br/>ignored for post-* and fsmon, honoured for reference-transaction"]
    RespFile["file write - AINF3190-name.txt<br/>sorted identifier names, values discarded"]
    LogSink["Operator terminal or CI job log"]
    ConsumerSink["Out-of-repository consumer"]
    AbortPath["fatal: ref updates aborted by hook, exit 128"]

    GitClient --> Request
    Request --> Surface
    Surface --> RespStdout
    Surface --> RespStderr
    Surface --> RespExit
    Surface --> RespFile
    RespStdout --> GitClient
    RespExit --> GitClient
    RespExit --> AbortPath
    RespStderr --> LogSink
    RespFile --> ConsumerSink
```

**Figure 6.3-3 — Message flow for `git commit`: the dispatch sequence, the streams exchanged and the artefact written by each event.**

```mermaid
sequenceDiagram
    actor Op as Operator or CI job
    participant Git as Git client
    participant Fs as fsmon hook
    participant Rt as reference-transaction hook
    participant Pc as post-commit hook
    participant Store as Artefact store

    Op->>Git: git commit
    Git->>Fs: execve argv [2, empty token], stdin empty
    Fs-->>Git: stdout empty, exit 0
    Fs->>Store: write AINF3190-fsmon.txt
    Git-->>Op: warning: Empty last update token
    Git->>Rt: execve argv [prepared], stdin old new ref
    Rt->>Store: write AINF3190-reference-transaction.txt
    Rt-->>Git: exit 0
    Git->>Rt: execve argv [committed], stdin old new ref
    Rt->>Store: write AINF3190-reference-transaction.txt
    Rt-->>Git: exit 0
    Git->>Pc: execve with no arguments, stdin empty
    Pc->>Store: write AINF3190-post-commit.txt
    Pc-->>Git: exit 0
    Git-->>Op: commit created, exit 0
    Note over Fs,Pc: Every hook prints AINF3190 HOOK name ran on stderr before it writes, and ignores the arguments and stdin it receives
```

**Figure 6.3-4 — Message flow on failure: the only path by which this system changes the outcome of a Git command.**

```mermaid
sequenceDiagram
    actor Op as Operator or CI job
    participant Git as Git client
    participant Rt as reference-transaction hook
    participant Store as Artefact store

    Op->>Git: git commit in a clone whose work-tree top level is read-only
    Git->>Rt: execve argv [prepared], stdin old new ref
    Rt->>Rt: emit marker on stderr
    Rt-->>Git: exit non-zero, redirection target could not be opened
    Rt-->>Store: no refresh, previous artefact left untouched
    Git->>Rt: execve argv [aborted], stdin old new ref
    Rt-->>Git: exit non-zero
    Git-->>Op: fatal: ref updates aborted by hook, exit 128
    Note over Op,Git: No retry, alternate target or compensation exists at any point in the sequence
```

| Figure | What it establishes | Elaborated in |
|---|---|---|
| Figure 6.3-1 | The complete integration topology: four local boundaries inside one host, the routing keys that connect them, and the three integration classes that are absent by design | 6.3.1, 6.3.4 |
| Figure 6.3-2 | The interface surface as a whole — one client, one request channel set, five entry points over one implementation, and four response channels of which two are read by Git | 6.3.2 |
| Figure 6.3-3 | The event sequence of a single commit: argument and stdin shapes per entry point, the empty fsmon answer that degrades Git to a full index scan, and the one artefact written per hook name | 6.3.3 |
| Figure 6.3-4 | The fail-closed path: how a failed capture in `reference-transaction` becomes `fatal: ref updates aborted by hook` at exit 128, with no recovery inside the system | 6.3.3, 6.1.4.1 |

### 6.3.6 References

**Repository files**

- `readme.md` — establishes the system's purpose, restriction and activation step ("QA test repo for AINF-3190 (git hooks leaking the job environment). Do not use for anything else. Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/."); basis for the non-applicability rationale in 6.3.1 and the documentation-standards finding in 6.3.2.
- `setup.sh` — the only provisioning path: `chmod +x .githooks/*` (line 2), `git config core.hooksPath .githooks` (line 3), `git config core.fsmonitor "$(pwd)/.githooks/fsmon"` (line 4); source of the routing table in 6.3.4 and the provisioning boundary in 6.3.1.
- `.githooks/fsmon` — the fsmonitor entry point; source of the `argc=2` invocation, the empty-token warning and the deliberate silence on standard output recorded in 6.3.2, 6.3.3 and 6.3.4.
- `.githooks/reference-transaction` — the only entry point whose exit status Git honours; basis of the fail-closed rows in 6.3.3 and of Figure 6.3-4.
- `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge` — fail-open notification entry points; source of the argument shapes in 6.3.2 and the fire-and-forget pattern in 6.3.3.
- `.githooks/` (folder) — holds exactly the five hook scripts; all five are one Git blob, `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`, committed at index mode 100755, the fact behind the "one implementation, five names" phrasing throughout this section.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked Markdown records that complete the nine-path census; prose only, outside the integration scan in 6.3.1 and party to no contract in this section.

**Repository-adjacent state observed during verification**

- `.git/config` — untracked per-clone configuration; records `core.hooksPath` and `core.fsmonitor` once provisioned, plus `remote.origin.url=https://github.com/lakshya-blitzy/AINF-3190.git`, `credential.helper` empty and `core.askpass=echo`; the evidence for the credential absence in 6.3.2 and the transport contract in 6.3.4. Both routing keys are unset in this checkout, so the hooks are inactive here until `setup.sh` runs, even though all five already carry mode 0755.
- `.git/hooks/` — contains only 14 stock `*.sample` files, confirming no hook is installed through Git's conventional directory.
- `AINF3190-<hook name>.txt` (runtime artefacts, untracked) — five files of 286–353 bytes and 22–25 lines, mode `0644`, produced during verification; evidence for the artefact-consumption contract in 6.3.4 and the write behaviour in 6.3.3.

**Measurements taken during preparation of this section**

All figures below were produced against throwaway clones of this repository on the host described in 6.3.4; no external web source was consulted.

- Instrumented hook bodies recording `"$@"`, working directory and standard input: `fsmon` argc 2 (`2`, empty token); `post-checkout` argc 3 (old SHA, new SHA, `1`); `post-commit` argc 0; `post-merge` argc 1 (`0`); `reference-transaction` argc 1 (`committed`) with `<old> <new> <ref>` lines on stdin; working directory the work-tree root in every case.
- Dispatch counts and composition per command with the real fixture hooks provisioned: `status` 1; `checkout -b` 3; `commit` 4; `merge --no-ff` 9; `rev-parse` and `log` 0.
- Exit-status probes: `reference-transaction` exiting non-zero produced `fatal: ref updates aborted by hook` and exit 128 with the commit absent; `fsmon` exiting 1 produced no warning and a normal exit 0; a hook whose committed execute bit had been cleared produced Git's `hook was ignored` hint and exit 0; a fresh unprovisioned clone produced no artefacts.
- Placement and relocation probes: a commit issued from a nested subdirectory placed its artefact at the work-tree top level; a relocated clone produced `fatal: cannot exec '<old absolute path>/.githooks/fsmon'` while `git status` exited 0.
- Environment scan of the seven fixture paths for 46 integration terms — no match in any of them, the two tracked prose records being outside the scan; `git ls-files -s` returns nine paths — the five hooks at index mode `100755`, and `setup.sh`, `readme.md` and the two documentation records at `100644`; the ref trees differ, `4689983a` on `main` and `origin/main` versus `ad45b07e` at `HEAD`, `0112_01` and `origin/0112_01`.
- Toolchain versions: `git` 2.43.0-1ubuntu7.4, `/bin/sh` → `dash` 0.5.12-6ubuntu5+sec1, GNU coreutils 9.4-3ubuntu6.3 (`chmod`, `env`, `cut`, `sort`, `basename`), `umask` 0022, `LANG` unset with `LC_CTYPE=C.UTF-8`.

**Technical specification sections referenced**

- 3.5 Third-Party Services — absence of any service dependency and the one operator-level remote relationship.
- 3.8 Integration Requirements and Version Compatibility — component contracts, the version compatibility matrix and adoption conditions.
- 4.1 Workflow Model, Actors and Diagram Conventions — the diagram conventions followed in 6.3.5.
- 5.4 Cross-Cutting Concerns — 5.4.1 observability, 5.4.2 logging and tracing, 5.4.3 error taxonomy, 5.4.5 authentication and authorization absence, 5.4.6 performance expectations.
- 6.1 Core Services Architecture — fork-join communication patterns (6.1.2.2), discovery (6.1.2.3), concurrency (6.1.2.4), the fail-open/fail-closed split (6.1.2.5) and scalability figures (6.1.3).
- 6.2 Database Design — the artefact store's record structure and write semantics (6.2.2, 6.2.4).

## 6.4 Security Architecture

### 6.4.1 Applicability Determination and Security Scope

**Detailed Security Architecture is not applicable for this system.**

The repository is a nine-path QA fixture whose seven fixture paths are `setup.sh`, `readme.md`, and five byte-identical POSIX shell scripts under `.githooks/` (`fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction`); the other two paths are the prose records under `blitzy/documentation/`. Verified with `git ls-files -s`, the five hooks are stored mode `100755` while `setup.sh`, `readme.md` and the two documentation records are stored `100644`, and the hooks share one blob. It has no service endpoint, no user account, no identity store, no session, no token, no password, no key material, no database, no network client and no listening socket. A case-insensitive search of the seven fixture paths for `password`, `passwd`, `token`, `secret`, `auth`, `session`, `login`, `role`, `permission`, `acl`, `credential`, `http`, `https`, `ssh`, `socket`, `openssl`, `gpg`, `encrypt`, `mask`, `umask` and `sudo` returns no matches — the two tracked prose records are outside that sweep because they discuss such vocabulary without containing any construct. The only external commands anywhere in the fixture are `chmod` and `pwd` (`setup.sh`) and `basename`, `echo`, `env`, `cut`, `sort` and `git rev-parse` (hooks). There is nothing to authenticate to and no principal to authorise, so the standard practices below are followed in place of a security architecture, and every prompt area is still answered explicitly in 6.4.2 through 6.4.8 with the mechanism that stands where an absent control would sit — so the negative findings are auditable rather than merely asserted.

**Standard security practices adopted instead.**

| Practice | What it means here | Where it lives |
|---|---|---|
| Data minimisation at capture | Only environment variable *names* are persisted; every value is discarded in the pipeline before any write occurs | Hook line 3, `env \| cut -d= -f1 \| sort > …` (ADR-04) |
| Delegated access control | Authorisation is left entirely to filesystem mode bits, work-tree permissions and Git's own hook-execution rules; no access-control code is written | No permission statement in any script (ADR-12) |
| Reviewable, tracked hook code | Hooks are version-controlled under `.githooks`, committed executable, and activated by one visible configuration key, instead of being copied into untracked `.git/hooks` | `setup.sh` line 3; `.git/hooks` holds only inactive `*.sample` files (ADR-02) |
| No credential handling and no network egress | The fixture neither reads, stores, prompts for nor transmits a credential, and no file references a network utility | Text search above; three external commands in `setup.sh` |
| Declared use restriction | The repository states its single authorised purpose and the one-time activation step, bounding any interpretation of the capture behaviour | `readme.md` lines 4–5 (F-006, ADR-10) |

**What the security surface actually consists of.** Three properties give this fixture genuine security content, and they are what the rest of this section documents rather than an authentication or authorisation design:

1. **Environment disclosure.** Each dispatch reads the environment of the job that invoked Git and reduces it to a sorted identifier list (`F-003`). The masking rule, and what it does and does not protect, is the subject of 6.4.4.
2. **Hook execution trust.** `setup.sh` points `core.hooksPath` at a directory inside the version-controlled work tree and registers `core.fsmonitor` as an absolute path under that directory, so committed content — the code together with its committed execute bit — becomes code that Git executes on every ref update, checkout, commit, merge and index refresh. Trust in that code is therefore trust in commit access to the repository.
3. **Local evidence files.** Five plain-text artefacts are written at the work-tree top level under the invoking user's permissions, mode `0644` (observed, with `umask` `0022`), untracked and unignored.

**Prompt-area determinations.**

| Prompt area | Determination | Nearest mechanism that exists | Detailed in |
|---|---|---|---|
| Authentication framework | Not applicable — no identity management, MFA, session, token or password surface | The operating-system user of the invoking Git process, plus Git's own transport trust | 6.4.2, 6.4.6 |
| Authorization system | Not applicable as RBAC — no roles, permissions or policy engine | File mode bits, work-tree writability, `core.hooksPath`, hook class | 6.4.3, 6.4.7 |
| Data protection | Applies in a reduced form — masking rule, placement and egress posture are real controls | The `cut -d= -f1` reduction, local-only writes, deliberate stdout silence | 6.4.4 |
| Security zones | Applies — five distinguishable trust domains, one of them outside the repository | Work tree, `.git/config`, hook process, evidence store, `/AINF3190-*.txt` fallback | 6.4.5 |
| Control matrix, policies, compliance | Applies as a control inventory over a fixture, not an enterprise control framework | Preventive, detective and corrective controls listed with their evidence | 6.4.8 |

**Deliberate non-decisions.** No authorisation framework, token validation, audit service, TLS configuration or secret-management integration was selected, because the system exposes no service and stores no value it could protect with them. Section 5.3.5 records the same conclusion from the decision-analysis side (ADR-12); this section records what the code, the configuration surface and the produced artefacts actually do, and the residual exposures an operator should accept knowingly.

### 6.4.2 Authentication Framework

**Determination: no authentication framework exists, and none is required by the system's design.** There is no caller to authenticate, no account to verify and no credential to present; the only trigger of any code in the repository is a local Git command issued by a process that already holds the work tree. The table states each authentication concern, its status, and the nearest thing in the system that occupies its place, so an auditor can verify the absence rather than take it on trust.

| Authentication concern | Status in this system | Nearest mechanism, with evidence |
|---|---|---|
| Identity management | Absent — no account, directory, identity provider or user table | Identity is the operating-system user of the process that invoked Git. Hooks are `fork`/`exec` children of that process and inherit its identity; no script calls `id`, `whoami`, `sudo` or any credential API (text search over the seven fixture paths returns no match) |
| Multi-factor authentication | Absent — no verification step of any kind, so there is no factor to combine | Possession of a shell with access to the work tree is the single and only prerequisite. `readme.md` bounds who may use the fixture at all ("Do not use for anything else"), but it is declarative, not enforced (F-006) |
| Session management | Absent — no cookie, session identifier, expiry, renewal or logout | There is no long-lived process to hold a session: each dispatch is a short-lived `/bin/sh` child that exits after one pipeline run, and successive dispatches share no memory. The nearest durable state is two keys in `.git/config`, which are configuration rather than a session |
| Token handling | Absent — the fixture creates, reads and stores no token | The only token-shaped value the fixture ever receives is Git's fsmonitor *last update token*, passed to `.githooks/fsmon` as its second argument. The hook ignores its arguments entirely and writes no token anywhere (measured invocation `argc=2`, protocol version `2` plus a 19-digit token, per 6.1.2.2) |
| Password policies | Absent — no password, passphrase or key material is requested, stored or validated | Credential surfaces are disabled in the clone rather than governed by policy: the observed repository-local configuration resolves `credential.helper` to an empty value (no credential store), sets `credential.interactive=false` (no prompting) and `core.askpass=echo` (an askpass program returning an empty string, so a prompt cannot block a job). `remote.origin.url` is an `https://` URL, leaving transport authentication to Git and the host |

**What carries identity instead.** Identity travels through the environment. The hook process inherits the invoking job's complete `NAME=VALUE` block, and that block — whose *names* are the evidence — is the only channel in the system that can describe who ran the command. The fixture deliberately does not record the values, so it cannot be used to attribute a dispatch to a person or an account; and because it does not create a session, it cannot be used to resume one.

**Consequence for operators.** Any authentication requirement placed on this fixture must be met by the surrounding job, the repository host or the filesystem; nothing in the checkout can satisfy, weaken or bypass it. The corollary matters for reading evidence: an artefact proves *that* a hook was dispatched inside a given environment, never *by whom*.

**Boundary of the claim.** This determination covers the seven fixture paths within the nine tracked paths, and the configuration surface they touch. It does not assert anything about the authentication posture of the CI system, Git host or container runtime that hosts the fixture; those layers authenticate the job, and the fixture observes only the environment that reaches it after they have done so.

### 6.4.3 Authorization System

**Determination: there is no application-level authorisation system.** No role, group, permission flag or policy document exists in any tracked file, and no code performs an access check. Authorisation is entirely delegated to three mechanisms that already exist outside the repository: filesystem mode bits on the work tree, write access to `.git/config`, and Git's own rules about which hook it may execute. The five prompt concerns are resolved individually below.

| Authorisation concern | Status in this system | Nearest mechanism, with evidence |
|---|---|---|
| Role-based access control | Absent — no roles, no subjects, no role-to-permission mapping | The functional equivalent is a single binary distinction applied by the filesystem: a principal either can write the work tree and `.git/config` or cannot. There is no intermediate granularity to express a role |
| Permission management | Absent as code; present as mode bits and configuration ownership | `git ls-files -s` shows the five hooks stored `100755` and the remaining four paths `100644`, so the execute bit is *committed with the code* and a clone is dispatchable without a mode change; `setup.sh` line 2 (`chmod +x .githooks/*`) only restores that bit where a transport discarded it. Provisioning therefore requires write access to `.git/config`, and capture requires write access to the work-tree top level |
| Resource authorisation | Delegated per resource, not per user | See the resource table below — four resources, each guarded by an operating-system rule rather than by fixture logic |
| Policy enforcement points | Four implicit gates; the fixture contains none of them | Gate 1 `core.hooksPath` selects the hook directory; gate 2 the committed execute bit decides whether Git runs a discovered hook; gate 3 work-tree writability decides whether the capture succeeds; gate 4 the hook's name decides whether a failure is ignored or blocks the ref update |
| Audit logging | Not implemented — nothing records who provisioned a clone, who ran a command, or when a hook fired | The nearest records are transient and indirect: the stderr marker `AINF3190 HOOK <name> ran` (not persisted), the artefact file whose existence proves a dispatch occurred (no actor, no timestamp), and Git's own reflog, enabled in the observed clone via `core.logallrefupdates=true`, which is host-runtime behaviour rather than fixture behaviour |

**Resource authorisation matrix.**

| Resource | Authorised operation | Enforced by |
|---|---|---|
| `.githooks/*` | Execute immediately after cloning, and by anyone with work-tree access | Filesystem mode bit; committed as `100755` in the index, so the grant needs no per-clone step and only a transport that dropped it requires `chmod +x` |
| `.git/config` | Write the two keys that activate and route the hooks | Repository ownership and filesystem permissions; `setup.sh` performs no privilege elevation |
| Work-tree top level | Create and truncate `AINF3190-<hook>.txt` | Write permission of the invoking user on the directory; failure surfaces as a shell error and a non-zero pipeline status |
| The hook process environment | Read once per dispatch | Inheritance from the invoking process; the fixture cannot widen or narrow it |

**Policy enforcement points, in order of effect.** The first gate is a configuration value: with `core.hooksPath` unset — the state of an unprovisioned clone, and the state observed in this checkout before `setup.sh` runs — Git consults `.git/hooks`, which contains only inactive `*.sample` files, and no fixture code runs at all, even though the tracked hooks are executable. The second gate is the committed execute bit, which a transport can discard and `setup.sh` line 2 restores; where it is missing Git prints `hint: The '.githooks/<name>' hook was ignored because it's not set as executable.` and proceeds. The third gate is the writability of the artefact target, the only condition under which a capture fails. The fourth gate is the only one that changes the outcome of a user's Git command: a failed write inside `reference-transaction` causes `fatal: ref updates aborted by hook` and exit 128, whereas the same failure in `post-checkout`, `post-commit`, `post-merge` or `fsmon` is ignored (F-005, 5.4.3).

**Where authorisation actually bites.** Because hook code is tracked and activated by configuration, anyone who can commit to this repository controls code that executes in every provisioned clone, under that clone owner's privileges, with no approval step inside the fixture. ADR-02 accepted this in exchange for reviewability — every change, including a change to the committed mode, is a reviewable diff and identical in each clone — and the only governance control in the repository is the `readme.md` restriction (F-006, ADR-10). A reviewer who needs the executable content of the fixture to be trustworthy must therefore trust the repository's commit-access policy, not any artefact in the checkout.

**Absent by design.** No permission check, deny path, allow-list, capability set or audit sink exists to be misconfigured, and no script inspects the identity of the caller before writing evidence. This is consistent with the delegation recorded in 5.4.5 and with ADR-12; any authorisation requirement on the evidence must be met by protecting the work tree itself.

### 6.4.4 Data Protection

Data protection is the one area of the security prompt that has real substance here, because the fixture exists to read a job's environment and to persist something derived from it. The design places its entire protective weight on a single decision — reduce every `NAME=VALUE` pair to its name before anything reaches disk — and leaves encryption, key management and transport security to the layers that host it.

#### 6.4.4.1 Data Classification and Masking Rules

| Data class | Definition in this system | Treatment applied | Evidence |
|---|---|---|---|
| Secret values | The value half of every environment variable in the job | Never read into a file, never printed, never transmitted — discarded in the pipeline before the write | `cut -d= -f1` keeps only the field before the first `=` (hook line 3, ADR-04) |
| Variable identifiers | The name half, e.g. a variable naming a tool, runtime or vendor | Persisted, sorted, one per line, in plain text at the work-tree top level | `AINF3190-<hook>.txt`, 261–353 bytes and 20–26 lines observed per artefact |
| Process arguments | Git's protocol version and last-update token passed to `fsmon` | Not captured and not stored; the hook ignores `argv` entirely | No `$1`/`$@` reference in any hook body |
| Repository content | Tracked files, objects, index, diff content | Never read or copied by any hook | Only `env` is read; the single `git` call is `rev-parse --show-toplevel` for a path |
| Host and operator metadata | Hostname, user name, timestamps, command line, parent process | Not collected — no artefact carries a date, an actor or a host field | Text search finds no `date`, `hostname`, `whoami`, `id` or `logname` reference |

**The masking rule and its verified mechanics.** The pipeline `env | cut -d= -f1 | sort` executes in the hook's own process, so no unmasked snapshot is ever staged, buffered to a temporary file, or left on disk at any intermediate step; the first and only write is the final redirection. Field-1 truncation is stronger than it may look: for a synthetic input of `ALPHA=1`, `BETA=secret=value` and `GAMMA=`, the output is `ALPHA`, `BETA`, `GAMMA` — a value that itself contains `=` cannot leak past the first delimiter, and an empty value still contributes only its name. The rule is recorded as ADR-04 and is the reason the artefact can be attached to a ticket and shared with a security reviewer at all.

| Masking rule | Implementation | Verified behaviour |
|---|---|---|
| Values are never persisted | `cut -d= -f1` applied before `sort` and before the redirection | No `=` character appears in the artefact; each line is a bare identifier |
| Masking happens before any write | Single pipeline, one redirection at the end | No temporary or unmasked intermediate file exists at any point |
| Output is deterministic in order | `sort` | Byte-identical ordering for a fixed environment; the locale is not pinned, so ordering across differently configured agents is not guaranteed |
| Output is bounded | One fixed artefact name per hook, truncating write | At most five files per clone, each replaced rather than appended, so no unbounded growth carries values or names forward |

**What the rule does not protect.** Identifiers are metadata, not secrets, and they are not anonymous: a variable name can disclose which vendors, toolchains and platforms were present in the job, and comparing two artefacts shows precisely which of those the environment gained or lost — the intended purpose of the exercise. The artefact therefore remains sensitive enough that its storage permissions and residency deserve the attention given next.

#### 6.4.4.2 Encryption Standards and Key Management

| Protection layer | Status | Basis |
|---|---|---|
| Encryption at rest applied by the system | None | No cryptographic utility or library appears in any file (`openssl`, `gpg`, `encrypt` all absent); artefacts are plain text so they can be read, diffed and attached without tooling |
| Encryption at rest applied by the host | Delegated, not specified | The repository defines no volume, container, mount option or storage class; confidentiality at rest is whatever the work tree's filesystem, backup and snapshot layers provide |
| Key management | Not applicable | The system holds no key, certificate or credential to manage, rotate or revoke; there is no keystore, no secret reference and no configuration key of that kind |
| Key or secret provisioning in `setup.sh` | None | The bootstrap writes exactly two keys, `core.hooksPath` and `core.fsmonitor`; it touches no credential, helper or identity setting (5.3.5) |
| Cryptographic integrity of evidence | None | Artefacts carry no checksum, signature, sequence number or timestamp; the file content is the only evidence, replaced in place by each dispatch |

#### 6.4.4.3 Evidence Placement, Permissions and Residency

Evidence is written to `$(git rev-parse --show-toplevel)/AINF3190-$(basename "$0").txt` — the work-tree top level of whichever clone dispatched the hook, resolved at dispatch time rather than hard-coded (F-004, ADR-06). Three properties of that placement are security-relevant:

1. **Mode.** The file is created by shell redirection with no `chmod` and no `umask` statement anywhere in the repository, so its mode follows the invoking shell's umask — `0644` under the `0022` observed in this checkout, i.e. readable by every local user who can reach the directory. Artefacts are therefore as confidential as the work tree, no more.
2. **Residency.** The file stays inside the work tree, which is the correct and reviewable location — except on one path. When `git rev-parse --show-toplevel` returns nothing (a bare repository, or any context where it fails), the substitution collapses and the target becomes the absolute path `/AINF3190-<hook name>.txt`. That is a write outside the repository, and consequently outside the work tree's permissions, `.gitignore` scope and any repository-level access control; it was observed to succeed where the process held the privilege and would otherwise be a silent permission denial (F-004, 5.4.3). It is the only data-placement defect in the design.
3. **Accidental persistence in the repository.** No `.gitignore` exists, so the artefacts are untracked, reported by `git status`, and staged by any broad `git add -A`. Committing them would move identifier lists into repository history, where they persist beyond the life of the work tree and beyond any later cleanup — the highest-impact residual exposure of the whole fixture, and a human-discipline control rather than a technical one.

#### 6.4.4.4 Secure Communication Posture

**The fixture transmits nothing.** No file in the checkout references a network utility (`curl`, `wget`, `nc`, `ssh` all absent), opens a socket, or contacts a service; the capture path terminates at a local file. Secure communication is therefore not a property the fixture implements but one it cannot weaken.

The only network hop anywhere in the surrounding workflow is Git's own transport to the configured remote — an `https://` URL in the observed clone — where TLS is provided by Git and the platform, not by any code here. Two further properties belong to this area because they protect data integrity during the operation: the hooks write nothing to standard output, deliberately, since `fsmon` occupies a protocol position whose stdout Git parses as fsmonitor tokens (writing diagnostics there would corrupt the protocol or, worse, be interpreted as a token); and the hooks never modify the environment they read — there is no `export`, `unset` or reassignment in any body — so the process that continues after the hook sees exactly the variables it exported (F-005).

#### 6.4.4.5 Compliance and Data-Protection Controls

| Control objective | Position in this system | Evidence |
|---|---|---|
| No personal data persisted | Supported by design: only identifiers are written, never values, so no name, credential or free-text field from the environment is stored | `cut -d= -f1` reduction; no `whoami`/`id`/`hostname` capture |
| No confidential data persisted | Supported by design: the value half of the environment is discarded before the write, which is where secret material would sit | Same pipeline; ADR-04 |
| Purpose limitation | Declared, not enforced: the repository authorises exactly one use — QA evidence for ticket AINF-3190 — and forbids any other | `readme.md` (F-006), the only governance artefact; there is no licence file, contribution guide or `docs` directory |
| Retention and disposal | Not automated: artefacts persist until a human deletes them, and each dispatch overwrites the previous snapshot of the same hook | No cleanup statement or `rm` in any script; no rotation logic |
| Data-subject rights, erasure workflows, DPIA | Not applicable — no personal data store, no data subject, no processing register | Identity is never recorded (6.4.2); evidence carries no actor |
| Evidence integrity | Weak by construction: no signature, no hash, no append-only history; a concurrent reader may see a partially written file, and a later dispatch destroys the earlier snapshot | Truncating `>` write with no lock, temporary file or atomic rename (6.1.4.3) |

No licence, security policy or vulnerability-disclosure file exists in the checkout, so no formal compliance artefact accompanies the code. The controls above are properties of the implementation, and the one place where the fixture's compliance position is stated at all is the two-sentence restriction in `readme.md`.

### 6.4.5 Security Zones and Trust Boundaries

Five trust domains are distinguishable in the observable behaviour, and only one piece of data crosses a boundary in the normal path: the sorted identifier list, moving from the privileged process domain into a plain file in the work tree. The diagram below places the tracked hook code in the *untrusted-content* zone deliberately — it is executable code whose content and execute bit are both decided by commit access — and shows the fifth zone, the filesystem root, that the design can reach only when the work-tree lookup fails.

**Figure 6.4-1 — Security zones and trust boundaries.**

```mermaid
flowchart TB
    subgraph ZoneA["Zone A - Untrusted content: version-controlled work tree"]
        HookFiles["Five hook scripts, stored mode 100755<br/>content and mode decided by commit access"]
        ReadmeFile["readme.md - declarative use restriction only"]
    end

    subgraph ZoneB["Zone B - Local routing state: .git/config, not tracked"]
        CfgHooks["core.hooksPath=.githooks<br/>relative value"]
        CfgFsmon["core.fsmonitor=absolute path<br/>captured from pwd at provisioning"]
        CfgCred["credential.helper empty<br/>credential.interactive=false<br/>core.askpass=echo"]
    end

    subgraph ZoneC["Zone C - Privileged process domain: invoking user"]
        GitProc["Git client process"]
        HookProc["Hook child: /bin/sh<br/>inherited environment, same uid"]
    end

    subgraph ZoneD["Zone D - Evidence: work-tree top level"]
        Artefact["AINF3190-hook.txt<br/>identifiers only, mode 0644<br/>untracked, not ignored"]
    end

    subgraph ZoneE["Zone E - Outside the repository"]
        RootTarget["/AINF3190-hook.txt<br/>reached only when toplevel collapses"]
        NoEgress["No network client, no listener<br/>no credential transmitted"]
    end

    ReadmeFile -.->|"bounds permitted use"| HookFiles
    HookFiles -->|"exec by path, execute bit committed"| HookProc
    CfgHooks -->|"selects directory"| HookProc
    CfgFsmon -->|"selects program Git execs"| HookProc
    CfgCred -->|"no stored or prompted secret"| GitProc
    GitProc -->|"fork and exec, environment inherited"| HookProc
    HookProc -->|"single truncating write"| Artefact
    HookProc -->|"collapsed target"| RootTarget
    HookProc -.->|"never"| NoEgress
```

| Zone | Contents | Trust level | Boundary control |
|---|---|---|---|
| A — version-controlled work tree | `.githooks/*` (mode `100755`), `readme.md`, `setup.sh`, and the two `blitzy/documentation/` prose records | Untrusted content, trusted only through repository review | Git's execute-bit check against a committed mode; every change — content or mode — is a visible diff, and a clone is dispatchable as soon as the two keys are set |
| B — local routing state | `.git/config`: `core.hooksPath`, `core.fsmonitor`, plus the clone's credential keys | Trusted, clone-local, untracked | Filesystem ownership of `.git`; the fixture writes nothing but the two keys |
| C — privileged process domain | Git client and hook child, both under the invoking user's identity | Most privileged domain in scope | None added by the fixture: no elevation, no `sudo`, no credential use |
| D — evidence store | Up to five `AINF3190-<hook>.txt` files at the work-tree top level | Sensitive metadata, unprotected by the fixture | Mode inherited from umask (`0644`); confidentiality equals the work tree's |
| E — outside the repository | `/AINF3190-<hook>.txt`, and the (unused) network | Out of scope and unguarded | None — reached only on the `git rev-parse` failure path described in 6.4.4.3 |

**Boundary crossings.** Only four transitions are possible, and each has a single direction and a single enforcement point:

| Crossing | Data that moves | Enforced by | Failure behaviour |
|---|---|---|---|
| A → C | Executable hook content | Committed execute bit plus `core.hooksPath` selection | Where a transport discarded the bit, Git prints an "ignored because it's not set as executable" hint and continues |
| C → D | Sorted variable identifiers | Work-tree write permission | Write denied; the four `post-*`/`fsmon` cases continue, `reference-transaction` blocks the ref update |
| C → E | The same identifiers, to an absolute path | Nothing | Silent write outside the repository when the substitution collapses |
| C → network | Nothing | Absence of any network client or socket call | Not applicable — no path exists |

### 6.4.6 Authentication Flow

The authentication flow is a single pass-through with no verification step: a command is issued by a process that already holds the work tree, and the hook inherits that process's identity and environment without asserting anything of its own. The diagram is drawn to show that shape explicitly, including the four controls that are absent, so a reader can see where a credential would have to enter if the fixture were ever changed to authenticate.

**Figure 6.4-2 — Authentication flow: inherited identity, zero credential exchange.**

```mermaid
flowchart TD
    Cmd(["Operator or CI job issues a Git command"])
    NoAuthStep["Authentication step: none exists<br/>no login, prompt, token or key presented"]
    Ident["Effective principal is the operating-system user<br/>of the invoking process"]
    EnvInherit["Environment inherited from that job<br/>read once with env, reduced to names"]
    NoSession["Session: none created<br/>no cookie, expiry, renewal or logout"]
    Dispatch["Git forks the hook child under the same identity"]
    Evidence["Artefact written under that identity's permissions<br/>no actor recorded in the file"]

    subgraph AbsentControls["Controls verified absent by exhaustive text search"]
        NoMFA["Multi-factor authentication<br/>no second factor exists to combine"]
        NoPassword["Password or passphrase policy<br/>no secret requested or validated"]
        NoToken["Token creation, validation or storage<br/>fsmon argv token ignored"]
        NoStore["Identity store or account directory<br/>no user record in any file"]
    end

    Cmd --> NoAuthStep
    NoAuthStep --> Ident
    Ident --> EnvInherit
    EnvInherit --> NoSession
    NoSession --> Dispatch
    Dispatch --> Evidence
    NoMFA -.->|"not present"| NoAuthStep
    NoPassword -.->|"not present"| NoAuthStep
    NoToken -.->|"not present"| NoAuthStep
    NoStore -.->|"not present"| Ident
```

**How to read the flow.** Every node from `Cmd` to `Evidence` is a *consequence* of the invoking process's identity rather than a check on it; there is no branch at which a principal could be rejected. The single decision that governs whether the flow continues at all is a configuration and file-mode question answered by Git before the hook is executed — with `core.hooksPath` unset, or with the committed execute bit discarded by a transport, the flow stops before `%Dispatch` and leaves no evidence, silently, because Git continues the user's command regardless.

**The identity-bearing channel.** The inherited environment is the only part of the flow that can describe the job, and the fixture records its *names* only (6.4.4.1). Two consequences follow for anyone reading evidence: an artefact establishes that a dispatch occurred inside a particular environment, never who the actor was; and the fixture cannot be used to correlate a dispatch with an account, a session or a person.

**Constraint for any future extension.** If this fixture ever needed to authenticate to something, the credential must not be exposed to the environment the hook reads, because the hook inventories the name of every variable the job exports — a credential passed through that environment would be recorded as an identifier in every artefact of every dispatch for as long as it remained set. The absence of an authentication flow is therefore not merely a gap in this design; it is what keeps the capture surface free of credential names.

**Boundary of the claim.** This diagram covers the fixture's own flow. Authentication of the job against the repository host, the CI system or the container runtime happens before any command reaches the work tree and is outside the seven fixture paths documented here; the fixture observes only what survives into the environment after those layers have acted.

### 6.4.7 Authorization Flow

No component in the fixture asks whether a principal may do something. What exists instead is a chain of five gates that the host runtime and the filesystem apply in a fixed order, and the flow below traces them because they are what actually decides whether evidence is produced, where it lands, and whether its failure can affect the user's Git command.

**Figure 6.4-3 — Authorization flow: the five gates that decide dispatch, placement and blocking.**

```mermaid
flowchart TD
    Cmd["Git command issued in a work tree"]
    Route{"Gate 1 - core.hooksPath set<br/>and hook discovered?"}
    Inert["No dispatch: clone inert<br/>Git completes normally, no evidence"]
    ExecCheck{"Gate 2 - hook file executable?"}
    Skipped["Git prints ignored-because-not-executable hint<br/>command continues, no evidence"]
    Resolve["Resolve target<br/>git rev-parse --show-toplevel plus basename of 0"]
    PathAuth{"Gate 3 - resolved target inside the work tree?"}
    OutsideWrite["Absolute /AINF3190-hook.txt<br/>outside every repository control"]
    WriteCheck{"Gate 4 - target writable by the invoking user?"}
    Captured["Artefact replaced in place<br/>identifiers only, mode from umask"]
    Denied["Shell write error<br/>pipeline exits non-zero"]
    Class{"Gate 5 - which hook class is failing?"}
    FailOpen["Fail-open: post-checkout, post-commit,<br/>post-merge, fsmon - Git ignores the status"]
    FailClosed["Fail-closed: reference-transaction<br/>ref update aborted, exit 128"]

    Cmd --> Route
    Route -->|"no"| Inert
    Route -->|"yes"| ExecCheck
    ExecCheck -->|"no"| Skipped
    ExecCheck -->|"yes"| Resolve
    Resolve --> PathAuth
    PathAuth -->|"no"| OutsideWrite
    PathAuth -->|"yes"| WriteCheck
    WriteCheck -->|"yes"| Captured
    WriteCheck -->|"no"| Denied
    Denied --> Class
    Class -->|"four entry points"| FailOpen
    Class -->|"one entry point"| FailClosed
```

| Gate | Question asked | Authority that answers it | Outcome when denied |
|---|---|---|---|
| 1 — route | Is `core.hooksPath` set, and does the name Git is about to dispatch exist? | `.git/config` (repository-local, written by `setup.sh` line 3) | No dispatch; the clone is inert and the Git command is unaffected |
| 2 — execute | Does the hook file carry the execute bit? | Filesystem mode on `.githooks/*`, granted by `setup.sh` line 2 | Git prints an ignored-because-not-executable hint, skips the hook, and completes the command |
| 3 — placement | Does `git rev-parse --show-toplevel` return a path? | Git itself, evaluated inside the hook at dispatch time | Target collapses to `/AINF3190-<hook>.txt`: a write outside the repository that no repository control covers |
| 4 — write | May the invoking user write the resolved target? | Filesystem permissions of the work-tree top level | Shell reports the failed redirection; the pipeline exits non-zero and that snapshot is lost |
| 5 — blocking | Does the failing hook's class let Git ignore the status? | Git's own hook contract, not the fixture | Four entry points fail open; `reference-transaction` fails closed and rejects the ref update (F-005) |

**What the flow reveals.** Authorisation here is *ambient*: it is decided by who owns `.git/config`, what mode the hook files carry and whether the top level is writable — never by a check written in the fixture. Two properties follow. First, the fixture cannot grant a privilege it does not already have, which is why it performs no elevation and holds no credential. Second, the only gate whose denial changes the outcome of a user's Git command is gate 5, and the only gate whose denial moves data outside the repository's control is gate 3; those two are the ones to review before enabling the hooks on a repository whose top level may be read-only.

**Absent by design.** There is no permission check, deny path, allow-list, capability set, elevation step or audit sink to inspect, and no script reads the identity of the caller before writing evidence. The consequences of that absence — chiefly that commit access to this repository is equivalent to code execution in every provisioned clone, and that the evidence itself is protected only by the work tree's own permissions — are recorded in 6.4.3 and carried into the risk register in 6.4.8.3.

### 6.4.8 Security Control Matrix, Policies and Compliance

#### 6.4.8.1 Security Control Matrix

| Control | Statement | Type | Implementation and evidence |
|---|---|---|---|
| SC-01 | No environment variable *value* may reach disk | Preventive | `cut -d= -f1` reduces every pair to its name before the write; verified so that a value containing `=` cannot leak (hook line 3, ADR-04) |
| SC-02 | The environment may be read but never modified | Preventive | No `export`, `unset` or reassignment in any of the five hook bodies (F-005) |
| SC-03 | No hook may write to standard output | Preventive | All diagnostics go to fd 2, preserving the integrity of the fsmonitor token stream Git parses (5.4.2) |
| SC-04 | Executable hook code must be reviewable and identical in every clone | Preventive | Hooks live in the tracked `.githooks` directory under one Git blob, activated by one visible configuration key (ADR-02) |
| SC-05 | Provisioning must be explicit and must never reconfigure an unrelated repository | Preventive | Activation requires a human or CI step running `sh setup.sh`, documented in `readme.md` line 5 but triggered by nothing; no hook, no automatic trigger and no global config write (ADR-10) |
| SC-06 | The execute bit must be committed with the code, so the grant is reviewable and every clone is dispatchable without a mode change | Preventive | All five hooks are stored mode `100755` in the index under one reviewable blob; Git runs a hook only where `core.hooksPath` points at it, and a bit lost to a non-preserving transport is restored by `setup.sh` line 2 |
| SC-07 | No credential may be stored, prompted for or transmitted | Preventive | No credential or network reference in any file; the clone's credential keys resolve to helper empty, `credential.interactive=false`, `core.askpass=echo` |
| SC-08 | Every dispatch must leave a diagnostic even when the capture fails | Detective | Marker `AINF3190 HOOK <name> ran` on stderr is emitted before the only fallible statement (F-002, ADR-07) |
| SC-09 | Coverage must be readable without parsing file contents | Detective | One artefact per hook, named from `basename "$0"`; presence of five files equals five entry points reached (F-004) |
| SC-10 | Evidence volume must stay bounded whatever the usage | Preventive | One fixed target per hook, truncated in place; at most five files, no append or rotation (ADR-05) |

**Controls that are absent, and their consequences.**

| Gap | Consequence | Nearest mitigation |
|---|---|---|
| No `.gitignore` and no cleanup step | Artefacts are untracked, reported by `git status`, and staged by any broad `git add -A`, which would move identifier lists into repository history permanently | Manual deletion before committing; review of staged files by the operator |
| No file-mode hardening on the evidence | Artefacts are created `0644` under the observed `umask 0022`, so any local user who can read the work tree can read the identifier list | Rely on work-tree permissions and host filesystem protection |
| No target-containment check | A failing `git rev-parse --show-toplevel` makes the redirect target `/AINF3190-<hook>.txt`, outside every repository control | None — the gate-3 path in 6.4.7 has no guard |
| No integrity or provenance on evidence | No checksum, signature, timestamp or sequence number; a later dispatch destroys the earlier snapshot and a concurrent reader may observe a partial file | Re-run the Git operations to regenerate; treat the newest file as the only fact |
| No audit record of provisioning or actors | Nothing records who ran `setup.sh`, who dispatched a hook, or when | Git's own reflog (`core.logallrefupdates=true` in the observed clone) and terminal output |

#### 6.4.8.2 Security Policies

| Policy | Statement | Enforced? | Basis |
|---|---|---|---|
| SP-01 | Environment values are never persisted; only identifiers are | Yes — by code | `cut -d= -f1` before the write (ADR-04) |
| SP-02 | A dispatch must not change the outcome of the Git command while the artefact target is writable | Yes, with one exception | No control flow in hook bodies (ADR-07); `reference-transaction` fails closed, per F-005 |
| SP-03 | Evidence must be written inside the work tree of the clone that dispatched the hook | Partially | `git rev-parse --show-toplevel` resolves correctly in a work tree; the collapse case writes to the filesystem root |
| SP-04 | Evidence must never enter repository history | No — unenforced | No `.gitignore`, no pre-commit guard, no cleanup in any hook |
| SP-05 | The repository may be used only to gather AINF-3190 QA evidence | No — declarative | `readme.md` states the restriction; nothing reads or validates it (F-006) |
| SP-06 | No secret, key, token or credential may be stored in or transmitted from the repository | Yes — by absence | Exhaustive text search finds no such construct and no network utility |
| SP-07 | Activation happens only through an explicit human or CI step | Yes — by design | Provisioning is a manual four-line script that `readme.md` line 5 documents and nothing executes automatically (ADR-10) |

#### 6.4.8.3 Residual Risk Register

| Risk | Scenario | Severity | Residual treatment |
|---|---|---|---|
| Secret *names* disclosed | An artefact lists identifiers that reveal which vendor, toolchain or platform the job carried | Low | Accepted — the disclosure is the ticket's whole purpose; artefacts stay local and are shared deliberately |
| Evidence read by another local user | `0644` artefact in a work tree readable by other accounts | Low to medium | Delegated to work-tree and filesystem permissions; no fixture-level control exists |
| Evidence committed to the repository | Broad `git add -A` in a provisioned clone stages `AINF3190-*.txt` into history | Medium | Human review before committing; no `.gitignore` protects against it |
| Code execution from commit access | A change to `.githooks/*` — content or committed mode — runs, with the clone owner's privileges, on every subsequent Git operation | Medium | Repository commit-access policy and diff review; the fixture adds no approval step (ADR-02, ADR-10) |
| Write outside the repository | `git rev-parse --show-toplevel` fails and the redirect targets `/AINF3190-<hook>.txt` | Medium | None; observed to succeed where the process held privilege, otherwise a silent denial |
| Blocked ref update | Unwritable top level makes `reference-transaction` exit non-zero, producing `fatal: ref updates aborted by hook` and exit 128 | Low | Documented as the single fail-closed path (F-005); resolution is to make the target writable and repeat the command |
| Stale program path executed | `core.fsmonitor` stores an absolute path captured at provisioning; Git executes whatever sits at that path on every index refresh | Low | Re-run `setup.sh` after any relocation so the key names the current clone's own hook (ADR-09) |
| Loss of evidence history | Each dispatch overwrites the previous snapshot; a second command in the same session destroys the first | Low | Accepted in exchange for bounded storage (ADR-05); regenerate by re-running the Git operations |

#### 6.4.8.4 Compliance Requirements and Traceability

| Requirement area | Applicability | How the system addresses it |
|---|---|---|
| Data minimisation and storage limitation | Applies | Values are discarded before any write; storage is capped at five fixed-name files (ADR-04, ADR-05) |
| Personal-data protection (e.g. GDPR, CCPA) | Not applicable in substance | No actor, host, timestamp or value is recorded, so no personal data is processed or stored by the fixture; the privacy exposure is limited to non-sensitive identifiers |
| Cardholder, health or special-category data | Not applicable | No such data exists in, or can be captured by, the seven fixture paths |
| Access control and logical access (e.g. SOC 2 CC6, ISO 27001 A.9) | Deferred, not implemented | Authorisation is delegated to filesystem permissions and `.git/config` ownership (6.4.3); the fixture contributes no access-control mechanism (ADR-12) |
| Secure development and change control | Partially met | Hook code is tracked, byte-identical, committed with the mode it needs and reviewable in diffs; there is no CI definition, no dependency manifest, no licence file and no security or disclosure policy in the checkout |
| Vulnerability and secret scanning of the repository | Trivially satisfied | There is no third-party dependency, no build step and no secret material to scan; the only supply-chain surface is Git itself |
| Incident response and audit | Not implemented | Recovery is the manual sequence in 5.4.7; the only activity traces are the transient stderr marker and Git's own reflog |

| Feature | Security control relied upon | Evidence |
|---|---|---|
| F-003 Environment Identifier Capture | SC-01, SC-02 | Names-only pipeline; no environment mutation |
| F-004 Hook-Attributed Evidence Placement | SC-09, SP-03, SP-04 | Per-hook artefact naming; placement defect on the lookup-failure path |
| F-005 Non-Intrusive Git Operation | SC-08, SP-02 | Marker before capture; fail-open except `reference-transaction` |
| F-006 Fixture Intent and Use Restriction | SP-05 | `readme.md` is the only governance artefact and has no runtime enforcement |

**Overall security position.** The fixture is safe to run where its purpose is authorised, its top-level directory is writable, and its evidence is treated as sensitive metadata that a human removes: no value, credential or personal datum is persisted, nothing leaves the host, and no access-control decision is either implemented or bypassed. What it does *not* provide — and what no configuration of it can provide — is confidentiality of the identifier lists themselves, protection against their accidental commit, containment of the out-of-tree write path, or any audit record of who provisioned a clone or ran a command. Those four gaps, not the absence of authentication, are what a security reviewer of this repository should record as accepted residual risk.

### 6.4.9 References

**Repository files and folders**

- `setup.sh` — the four-line provisioning bootstrap; establishes the only write surface (`chmod +x .githooks/*`, `core.hooksPath=.githooks`, `core.fsmonitor="$(pwd)/.githooks/fsmon"`) and therefore the entirety of the activation trust model.
- `readme.md` — the sole governance artefact; states the fixture's purpose ("git hooks leaking the job environment"), the restriction "Do not use for anything else", and the one-time activation command on line 5 (F-006, SP-05).
- `.githooks/` — with `blitzy/`, one of the only two directories in the work tree besides `.git`; holds the five hook scripts, committed at index mode `100755`, that constitute the untrusted-content zone in Figure 6.4-1.
- `.githooks/fsmon` — the program registered as `core.fsmonitor`; its invocation carries Git's protocol token that the hook ignores, and its silence on stdout is the reason for the standard-output control SC-03.
- `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge` — the fail-open notification entry points, basis of the gate-5 split in Figure 6.4-3.
- `.githooks/reference-transaction` — the single fail-closed entry point; a failed write here aborts the ref update with `fatal: ref updates aborted by hook` and exit 128.
- `.git/config` — clone-local routing and credential state: `core.hooksPath` (unset until provisioning), `core.askpass=echo`, `credential.helper` empty, `credential.interactive=false`, `core.logallrefupdates=true`, `remote.origin.url` on `https://`.
- `.git/hooks/` — contains only inactive `*.sample` files, confirming that no hook runs by the conventional mechanism and that activation depends entirely on `core.hooksPath`.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked Markdown records (mode `100644`); they state no control, hold no executable content and sit outside every zone boundary in Figure 6.4-1 except Zone A.

**Measurements taken from this checkout**

- `git ls-files -s` — nine tracked paths: the five hooks at index mode `100755` sharing blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`, and `setup.sh` (`8c771c89…`), `readme.md` (`805cbab6…`) plus the two documentation records at `100644`; establishes SC-06 in its current form — the execute bit is committed with the code, and a lost bit is recoverable through `setup.sh` line 2.
- Exhaustive case-insensitive text search over the seven fixture paths for `password`, `passwd`, `token`, `secret`, `auth`, `session`, `login`, `role`, `permission`, `acl`, `sudo`, `credential`, `export`, `eval`, `umask`, `curl`, `wget`, `http`, `https`, `ssh`, `socket`, `openssl`, `gpg`, `encrypt`, `mask`, `redact` — no matches; the complete external command vocabulary is `chmod`, `pwd`, `git`, `basename`, `echo`, `env`, `cut`, `sort`.
- Synthetic-input test of the masking pipeline (`ALPHA=1`, `BETA=secret=value`, `GAMMA=`) yielding `ALPHA`, `BETA`, `GAMMA` — confirms field-1 truncation discards values containing `=`.
- Shell `umask` (`0022`) — the basis for the `0644` artefact mode recorded in 6.4.4.3.
- `find` over the work tree — no `.gitignore`, no `.gitattributes`, no `.blitzyignore`, no environment or dotenv files, and no binaries beyond the nine tracked text files.

**Technical specification sections referenced**

- 2.4 F-003 Environment Identifier Capture; 2.5 F-004 Hook-Attributed Evidence Placement (out-of-repository write path); 2.6 F-005 Non-Intrusive Git Operation (fail-open and fail-closed behaviour, mode `0555` test); 2.7 F-006 Fixture Intent and Use Restriction.
- 5.3 Technical Decisions — 5.3.5 Security Mechanism Selection and ADR-02, ADR-04, ADR-05, ADR-07, ADR-09, ADR-10, ADR-12.
- 5.4 Cross-Cutting Concerns — 5.4.2 logging and deliberate stdout silence, 5.4.3 error handling patterns, 5.4.5 authentication and authorization, 5.4.7 loss scenarios.
- 6.1 Core Services Architecture — process-per-dispatch model, fsmonitor invocation shape and the "not applicable, nearest mechanism" evidentiary pattern.

No external web source was consulted for this section; every statement rests on the repository files listed above and on observations made directly against this checkout.

## 6.5 Monitoring and Observability

### 6.5.1 Applicability Determination and Observable Surface

**Detailed Monitoring Architecture is not applicable for this system.**

The repository is a nine-path QA fixture whose seven fixture paths are `setup.sh`, `readme.md`, and five byte-identical POSIX shell scripts under `.githooks/` (`fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction`); the other two paths are the prose records under `blitzy/documentation/`. It has no service, no listening socket, no long-lived process, no dependency manifest and no CI definition. A case-insensitive search of the seven fixture paths for `prometheus`, `statsd`, `datadog`, `opentelemetry`, `jaeger`, `zipkin`, `sentry`, `cloudwatch`, `grafana`, `metric`, `telemetry`, `syslog`, `loki`, `alert`, `dashboard`, `health`, `sla`, `uptime`, `monitor`, `tracing` and `log` returns exactly one hit: the fragment `monitor` inside `core.fsmonitor` on line 4 of `setup.sh`; the two documentation records are outside that sweep because they name such concepts in prose without containing an instrument. There is no process to scrape, no endpoint to probe, no request to trace, no counter to aggregate and no rule that could fire, because every line of code in the repository runs as a short-lived `/bin/sh` child of Git and exits after one pipeline. The work tree also contains no `.gitignore`, `.gitattributes`, licence, `Makefile`, container definition or CI configuration, and `.git/hooks` holds only inactive `*.sample` files.

The consequence for this section is precise: nothing is instrumented, and each monitoring concern below resolves to "absent, with the nearest mechanism being …". What the repository *does* provide is the observability surface it exists to create. `readme.md` states the purpose — "QA test repo for AINF-3190 (git hooks leaking the job environment)" — so observability is the product and the machinery of monitoring is what it lacks. Every negative finding in this section is therefore stated with the mechanism that occupies the absent control's place, so a reviewer can verify the absence rather than take it on trust.

**Prompt-area determinations.**

| Prompt area | Determination | Nearest mechanism, with evidence | Detailed in |
|---|---|---|---|
| Monitoring infrastructure (metrics, log aggregation, tracing, alerts, dashboards) | Not applicable — no agent, exporter, store, router or visualization asset exists | Two signal channels written directly by the hook body: the stderr marker on line 2 and the `AINF3190-<hook>.txt` artefact on line 3 | 6.5.2 |
| Observability patterns (health checks, performance, business metrics, SLA, capacity) | Applies in reduced form — the fixture's whole purpose is a coverage measurement, but nothing is collected automatically | Artefact presence as a coverage result; Git's own stderr diagnostics as the only self-report | 6.5.3 |
| Incident response (routing, escalation, runbooks, post-mortem, improvement tracking) | Not applicable as an implemented process; procedures are derivable from the code and are documented here, not automated | The ticket identifier `AINF3190` embedded in every artefact name and marker, and repository commit access | 6.5.4 |
| Required diagrams and tables (architecture, alert flow, dashboard layout, metric and threshold matrices) | Architecture, alert flow and dashboard layout are drawn as-built, including the absent tiers; metric, threshold and SLA tables define what an external observer can measure and what the system does not guarantee | Observed values from a provisioned probe clone plus the fail-open/fail-closed split of `F-005` | 6.5.5, 6.5.6 |

**The observability surface that does exist.** Four signals are produced, and each is either transient or last-write-wins. None is aggregated, timestamped inside its content, or forwarded anywhere.

| Signal | Produced by | Lifetime | What it establishes |
|---|---|---|---|
| Marker `AINF3190 HOOK <name> ran` | `.githooks/*` line 2, written to standard error before the capture runs | The dispatch only; scrolls away with the terminal or ends with the CI job log | That the named hook was dispatched, in dispatch order, in the environment that ran the Git command |
| Artefact presence | `.githooks/*` line 3, one fixed file name per hook at the work-tree top level | Until the same hook fires again or a human deletes it | Which of the five entry points have been reached since the last cleanup — the coverage result |
| Artefact content | The `env \| cut -d= -f1 \| sort` pipeline | Rewritten in place on every dispatch | Which environment variable *names* that hook's process saw; never values (ADR-04) |
| Git's own diagnostics | Git, on standard error of the same command | The dispatch only | Host-runtime behaviour such as `warning: Empty last update token.` for `fsmon`, or `hint: The '.githooks/post-commit' hook was ignored because it's not set as executable.` where a transport discarded the committed bit |

**Three properties govern everything downstream.** First, the fixture *pushes*: signals arrive on the stderr of the process that ran Git, with no endpoint an observer could pull from, so any monitoring must be attached to the consumer of that stream rather than to the repository. Second, attribution is structural rather than injected — the artefact name comes from `basename "$0"`, so a file identifies its own source hook without a correlation identifier. Third, time is absent from every record: no artefact contains a date, actor, sequence number or severity, and the only temporal evidence is the filesystem modification time of the file.

**Figure 6.5-1 — Monitoring architecture as built: three signal channels, no collection tier.**

```mermaid
flowchart TB
    subgraph Dispatch["Dispatch layer - Git and the hook child"]
        GitCmd["Git command in a provisioned clone"]
        HookChild["Hook child /bin/sh<br/>three lines, no timer, no counter"]
    end

    subgraph Signals["Signal layer - the only channels that exist"]
        StderrMarker["Standard error marker<br/>AINF3190 HOOK name ran<br/>transient, ordered, unstamped"]
        ArtefactSet["Artefact files x5<br/>AINF3190-hook.txt at work-tree top level<br/>durable, unordered, unstamped"]
        GitDiag["Git diagnostics on standard error<br/>warnings and hints"]
    end

    subgraph Consumers["Consumption layer - every consumer is manual or external"]
        Terminal["Terminal or captured CI job log"]
        Reviewer["QA reviewer"]
        Harness["External harness, if one is built"]
    end

    subgraph Absent["Deliberately absent - no collection tier"]
        NoAgent["No agent, exporter or scrape target"]
        NoStore["No metrics store and no log store"]
        NoRouter["No alert rule, route or receiver"]
        NoDash["No dashboard or visualization asset"]
    end

    GitCmd --> HookChild
    HookChild --> StderrMarker
    HookChild --> ArtefactSet
    GitCmd --> GitDiag
    StderrMarker --> Terminal
    GitDiag --> Terminal
    Terminal --> Reviewer
    ArtefactSet --> Reviewer
    ArtefactSet --> Harness
    NoAgent -.->|"not implemented"| StderrMarker
    NoStore -.->|"not implemented"| ArtefactSet
    NoRouter -.->|"not implemented"| Terminal
    NoDash -.->|"not implemented"| Reviewer
```

**Boundary of the claim.** This determination covers the seven fixture paths within the nine tracked paths, and the configuration surface they touch. It says nothing about the monitoring posture of the CI system, Git host or container runtime that hosts the fixture: those layers may collect their own job logs, and the fixture's markers and Git's diagnostics reach them only as ordinary output of the process that Git ran. Any monitoring requirement placed on this fixture must be satisfied by that surrounding layer or by an external harness reading the five artefacts.

### 6.5.2 Monitoring Infrastructure

None of the five infrastructure concerns is implemented. The table records, per concern, the nearest mechanism that exists so that the absence is auditable.

| Infrastructure concern | Status | Nearest mechanism, with evidence |
|---|---|---|
| Metrics collection | Absent — no counter, gauge, histogram, exporter, scrape endpoint or collection agent | Artefact presence is a binary per-hook reading; artefact line count is a per-dispatch reading of environment width; nothing aggregates either (`F-003`, `F-004`) |
| Log aggregation | Absent — no log file, no `syslog`/`journald`/`loki` call, no severity, no rotation, no shipping | The stderr marker stays in the terminal or the CI job log that captured it; the durable artefacts are last-write-wins snapshots, not an event log |
| Distributed tracing | Absent — no trace context, span, correlation identifier or propagation header, and no remote call to trace | Structural attribution through `basename "$0"`; dispatch order exists only in the live stderr sequence |
| Alert management | Absent — no rule, threshold expression, route, receiver, deduplication, silencing or on-call integration | Git's own warnings and hints, plus the single fail-closed path where a failed `reference-transaction` write makes Git print `fatal: ref updates aborted by hook` and exit 128 |
| Dashboard design | Absent — no dashboard, no metrics store to point one at, no visualization asset anywhere in the work tree | A three-panel command-line view over `.git/config`, the artefact set and stderr (6.5.5) |

#### 6.5.2.1 Metrics Collection

There is no metrics subsystem of any kind: no agent is installed, nothing binds a port, no file is written in an exposition format, and no script counts, times or samples anything. The hook body is three statements — a shebang, an `echo` to standard error and one pipeline — so there is no place where a measurement could be taken.

Four quantities are nevertheless recoverable from what the hooks leave behind, and each requires an external reader; none is maintained by the system.

| Derivable quantity | How it is derived today | Aggregation available | Basis |
|---|---|---|---|
| Dispatch count per Git command | Count `AINF3190 HOOK` lines in the captured stderr of that command | None — a single command's stream only | Observed 1 line for `git status`, 3 for `git checkout -b`, 4 for `git commit`, 9 for `git merge --no-ff` in a provisioned probe clone |
| Distinct entry points reached | Count `AINF3190-*.txt` files at the work-tree top level (maximum 5) | None — presence only, no history | One fixed file name per hook (`F-004`) |
| Environment width | `wc -l` on an artefact | None — one snapshot per hook | 22 to 25 identifiers, 286 to 353 bytes per artefact in the probe |
| Capture cost | Time the pipeline externally | None — no timing statement exists in the hook | 200 consecutive runs of `env \| cut -d= -f1 \| sort` took 401 ms, about 2.0 ms each |

The `fsmon` entry point additionally produces a quantity that is not a fixture metric but is measured by Git itself: because the script writes nothing to standard output, Git warns `warning: Empty last update token.` on each consultation and falls back to a full index scan (5.4.2). That warning is the only rate-like signal in the system, and it is discarded with the terminal.

#### 6.5.2.2 Log Aggregation

No log is written, shipped, rotated or retained. Every diagnostic the fixture emits is a single unstamped line on file descriptor 2; the artefacts are the only durable records, and each dispatch truncates its predecessor rather than appending to it.

| Log property | Present | Basis |
|---|---|---|
| Durable sink | No | No hook opens a file for diagnostics; the only write is the truncating capture redirection |
| Timestamp, severity or sequence | No | Marker format is the fixed string `AINF3190 HOOK <basename> ran`; no date, level or counter appears in any hook |
| Append or rotation | No | Each artefact is rewritten in place, so at most five files exist per clone whatever the dispatch count |
| Structured format or parser | No | Output is a bare sentence on stderr and a sorted list of bare identifiers in the file |

Aggregation is therefore the consumer's responsibility. In a CI job the marker lines land in the job log alongside Git's own output; locally they are lost when the terminal scrolls. Two consequences follow for anyone aggregating: markers interleave with Git's diagnostics and are distinguishable only by their fixed prefix, and because the marker is emitted *before* the capture, stderr is the more faithful record of dispatch attempts while the artefact set records only successful captures.

#### 6.5.2.3 Distributed Tracing

There is nothing distributed to trace. Each dispatch is one `/bin/sh` process that forks from the Git client, reads its inherited environment, writes one file and exits; the repository makes no network call, holds no credential and references no remote endpoint. No trace context exists — no trace or span identifier, no parent-child linkage, no propagation header, no sampling decision.

Attribution is achieved structurally instead of by injection. `basename "$0"` supplies the hook's own name to both the marker and the artefact file name, so a file on disk identifies its source entry point without any correlation identifier, and a copy of a hook saved under another name reports that other name (2.3.2). The one place where ordering is observable is the stderr stream, where markers appear in dispatch order; that ordering is never persisted, so a command's hook sequence cannot be reconstructed from the artefacts afterwards.

The closest thing to a protocol-level trace is the `fsmon` position itself: Git parses that program's standard output as fsmonitor tokens, which is why all diagnostics are pinned to descriptor 2 (SC-03). A monitoring tool that redirected a hook's stdout to a log would break that protocol, and the resulting `warning: Empty last update token.` on every command is the visible symptom.

#### 6.5.2.4 Alert Management

Nothing in the repository can raise an alert. No file contains a threshold, a comparison against a limit, a webhook, a mail or chat integration, a paging hook, a deduplication key, a silencing rule or an on-call reference; and no process lives long enough to evaluate a condition over time. The complete set of agent-generated notifications is what Git and the shell print on their own initiative:

| Notification | Origin | When it appears | What it signals |
|---|---|---|---|
| `hint: The '.githooks/<name>' hook was ignored because it's not set as executable.` | Git | A hook is discovered without its execute bit — possible only where a transport discarded the committed `100755` mode, since `setup.sh` line 2 restores it | Mode loss; the Git command proceeds and no artefact is written until the repair run |
| `warning: Empty last update token.` | Git | Each `fsmon` consultation, because the hook writes no token to stdout | The fsmonitor protocol is unimplemented; Git falls back to a full index scan |
| `fatal: cannot exec '<path>/.githooks/fsmon': No such file or directory` | Git | `core.fsmonitor` names a clone that has moved since provisioning | Stale absolute path in `.git/config`; the other four hooks keep working |
| `fatal: ref updates aborted by hook` with exit 128 | Git | A failed capture inside `reference-transaction` | The only blocking failure path (`F-005`), triggered by an unwritable work-tree top level |
| Shell error from the redirection, pipeline exits non-zero | `/bin/sh` | The capture target cannot be created | Capture lost; ignored by Git for the four `post-*`/`fsmon` entry points |

The last row is the important limitation for alerting: the failure of a notification hook is *deliberately* invisible to the Git command, so no automatic mechanism inside the repository can distinguish "the hook fired and captured" from "the hook fired and the write failed" after the terminal has scrolled — only the marker's presence and the artefact's absence together reveal it.

#### 6.5.2.5 Dashboard Design

No dashboard exists and none can be pointed at a metrics store, because no store exists. What an operator can assemble today is a three-panel command-line view assembled from the two files the fixture produces and the two configuration keys that activate it; the panel layout is drawn in 6.5.5 as Figure 6.5-3.

| Panel | Command used | Reading | Meaning of a bad reading |
|---|---|---|---|
| Activation | `git config --local --get core.hooksPath` and `--get core.fsmonitor` | Both keys present means the clone is provisioned | Either key unset means hooks are inert — the state observed in this checkout before `setup.sh` runs, even though the five hooks are already executable |
| Coverage | `ls AINF3190-*.txt \| wc -l` at the top level | 5 of 5 means every entry point has been reached since the last cleanup | Fewer than 5 means unexercised entry points or a failing capture |
| Live dispatch | Watch standard error while running the Git command | Marker lines in dispatch order, plus Git's warnings | Silence where a marker was expected means the hook was skipped or not provisioned |

All three readings are on-demand and non-persistent: nothing refreshes them, nothing compares them with a previous value, and nothing records them for later review. Any real dashboard would have to be built externally over the artefact set and the captured stderr stream.

### 6.5.3 Observability Patterns

The patterns below exist as properties of a three-line hook body and a two-key configuration, not as instrumentation. Each is stated with the reading it supports, the value observed in a provisioned probe clone, and the limit of that reading.

#### 6.5.3.1 Health Checks

There is no health endpoint, probe, readiness or liveness check, watchdog or self-test; nothing in the repository ever asks whether the fixture is functioning. Three checks are derivable by an outside observer, and all three fail in this checkout before provisioning.

| Check | Command | Passes when | Detects |
|---|---|---|---|
| Provisioning | `git config --local --get core.hooksPath` and `--get core.fsmonitor` | Both keys return a value | A clone where `setup.sh` was never run — the state observed here, where both are unset although the hooks are already executable |
| Executability | `test -x .githooks/post-commit` (and the other four) | The execute bit is set, which the committed `100755` mode makes true at clone time | Hooks that reached the checkout without their committed bit, e.g. through a mode-discarding transport; Git would then ignore them with a hint until `setup.sh` line 2 restores it |
| Dispatch currency | `ls -l AINF3190-*.txt` at the work-tree top level | Files exist and their modification times are at or after the last Git command | Entry points that have not fired, and captures that failed silently |

Two structural facts limit what any check can conclude. The fixture contains no self-check that could run *before* a Git command, so a broken clone is discovered only by using it; and the only condition the system actively enforces is the fail-closed write inside `reference-transaction`, which manifests as `fatal: ref updates aborted by hook` and exit 128 rather than as a health signal. Conversely, a hook that has lost its execute bit, or a write that fails for one of the four notification entry points, produces no failure the Git command can observe — the check must compare the marker against the artefact to tell the two apart.

#### 6.5.3.2 Performance Metrics

No timing instrumentation exists: no hook records a start or end time, no duration is written to any artefact, and no benchmark or performance test is present in the repository. The figures below were measured from outside the fixture against a provisioned probe clone and are reported as observations, not as guarantees.

| Quantity | Observation | Method | Caveat |
|---|---|---|---|
| Capture pipeline cost | About 2.0 ms per run | 200 consecutive `env \| cut -d= -f1 \| sort` runs completed in 401 ms | Measured in one shell on one host; the pipeline is the only fallible statement in a hook |
| Whole dispatch round trip | About 9 ms for one `git status` including its single `fsmon` dispatch | Wall time around the Git command | Includes Git's own work; a different work-tree size changes the dominant term |
| Dispatch count per command | 1 (`git status`), 3 (`git checkout -b`), 4 (`git commit`), 9 (`git merge --no-ff`) | Counting marker lines in captured stderr | 5.4.6 records 1/3/4/7 for the same commands; the merge count varies with how many fsmonitor consultations the index state requires |
| Dominant cost risk | A full index scan per command plus a warning line | Git's `warning: Empty last update token.` on each consultation | Cost grows with work-tree size, so the fsmonitor gap makes Git slower rather than faster |

The only performance statement the repository itself supports is relative: dispatch cost must stay small beside the Git operation that triggers it, which holds at the observed magnitudes. Nothing measures this in production, and no threshold exists anywhere in the checkout.

#### 6.5.3.3 Business Metrics

The fixture has one business question, and it is the ticket's: which hook entry points can read a job's environment, and which identifiers does each one expose? Two measures answer it, both derived from artefacts rather than collected.

| Business measure | Definition in this system | Source | Interpretation |
|---|---|---|---|
| Coverage | Distinct hooks reached out of the five committed entry points | Count of `AINF3190-<hook>.txt` files present at the top level | Five of five means every probed entry point was reached; fewer means either an unexercised path or a failed capture |
| Exposure breadth | Number of environment identifiers visible to one hook | Line count of a single artefact, 22 to 25 observed | The size of the surface a repository-controlled hook can see, without disclosing a single value |
| Exposure delta | Identifier names present in one artefact and absent in another | Diff of two artefacts, per hook | Which variables a different agent, image or CI environment adds or removes — the comparison the evidence exists for |

All three are computed by hand or by an external harness. Because values are discarded in the pipeline (`cut -d= -f1`), no measure of *content* — secret exposure, credential presence, configuration drift in values — can be derived from the evidence at all; that limit is deliberate (ADR-04) and is the reason the artefacts can be shared with a security reviewer.

#### 6.5.3.4 SLA Monitoring

No service-level agreement, objective or indicator is defined anywhere: no response-time, throughput, availability, retention or support-response target appears in any tracked file, and there is no service whose level could be agreed. SLA monitoring is therefore not merely unimplemented; it has no subject. What can be stated are four bounded expectations that follow from the code and were confirmed by observation, together with the fact that nothing measures them.

| Expectation | Statement | Holds on the evidence | Basis |
|---|---|---|---|
| Non-intrusiveness | A dispatch does not change the exit status of the Git command while the artefact target is writable | Yes, with the documented exception of `reference-transaction` | Every exercised Git command exited 0; the 0555 work-tree test in `F-005` produced `fatal: ref updates aborted by hook`, exit 128 |
| Bounded evidence | Volume stays constant regardless of usage: at most five files, 286 to 353 bytes each, 22 to 25 lines | Yes | One fixed, truncated file name per hook; observed after a full checkout/commit/merge cycle |
| Freshness | An artefact reflects that hook's most recent dispatch, never a history | Yes | Truncating `>` write; a second `git status` advanced the file's modification time without adding a file |
| Negative | No availability, latency, throughput, durability or retention guarantee exists | Not applicable — nothing is guaranteed | No statement of that kind in any file; no monitoring that could detect a breach |

The freshness expectation is the one an observer must internalise before reading evidence: a single artefact cannot show that a hook fired twice, and two `reference-transaction` dispatches per reference update collapse into one file.

#### 6.5.3.5 Capacity Tracking

No capacity metric, quota, retention policy, rotation or storage accounting exists, and none is needed for the evidence itself: the fixed artefact name per hook makes truncation-in-place the capacity control, so storage per clone is capped structurally rather than by policy (ADR-05). The dimensions that remain unbounded are outside that control.

| Capacity dimension | Bound today | Mechanism | Risk where it is unbounded |
|---|---|---|---|
| Evidence per clone | 5 files, 286 to 353 bytes each, 22 to 25 lines | One fixed name per hook, rewritten in place | None observed; content size tracks the invoking environment, so a job exporting hundreds of variables grows the files linearly |
| Evidence across clones | Unbounded | Each clone writes its own five files under its own top level | Growth is proportional to the number of provisioned clones, with no central accounting |
| Retention | Unbounded until a human acts | No cleanup, no expiry, no `.gitignore` | Artefacts persist, appear in `git status`, and would enter repository history if committed — permanent growth |
| Out-of-tree writes | Unbounded | Target collapses to `/AINF3190-<hook>.txt` when `git rev-parse --show-toplevel` fails | Files accumulate at the filesystem root, outside every repository control |
| Dispatch rate | Unbounded and invisible | Every index refresh, ref update, checkout, commit and merge dispatches | No rate counter exists, so a pathological loop of Git commands leaves no capacity evidence at all |

### 6.5.4 Incident Response

No incident-response process is implemented, and none of the five concerns below has a mechanism inside the repository: there is no issue template, no `CODEOWNERS`, no `SECURITY.md`, no `CONTRIBUTING` guide, no `docs` directory (the only documentation is the two prose records under `blitzy/documentation/`) and no notification integration. What exists is a stated purpose — `readme.md`: "QA test repo for AINF-3190 (git hooks leaking the job environment). Do not use for anything else." — its activation line, and a ticket identifier embedded in every artefact name and every marker line. Those facts are the whole of the routing, escalation and traceability surface, and the procedures below are documented rather than automated.

#### 6.5.4.1 Alert Routing

Nothing routes anything. A signal has exactly two destinations, both chosen by the consumer rather than by the system: the standard error of the process that ran the Git command, and the artefact file inside the work tree. Neither is addressable, and no component selects a destination based on severity, ownership or content.

| Signal | Default destination today | Routing control | Effective owner |
|---|---|---|---|
| Dispatch marker | Terminal running the Git command, or the CI job log that captured its stderr | None — the fixture never configures a sink | Whoever is reading that terminal or job log |
| Missing or stale artefact | The work-tree top level of the clone that dispatched the hook | None — a file appears or does not | The QA operator inspecting that clone |
| Git warning or hint (`Empty last update token`, ignored-not-executable) | Standard error, interleaved with the markers | None | Operator, or the owner of the CI job that captured it |
| Blocked ref update (`fatal: ref updates aborted by hook`, exit 128) | Standard error of the Git command, and that command's non-zero exit status | Only the exit status, which the surrounding job may treat as a failure | The job or repository that ran the command |
| Write outside the repository (`/AINF3190-<hook>.txt`) | Filesystem root, silently | None | Nobody — no component observes it |

The blocked ref update is the single case in which the fixture produces a signal with a defined, machine-readable destination: exit status 128. Everything else requires a human to look at a stream or a directory, which makes manual review the routing mechanism.

#### 6.5.4.2 Escalation Procedures

There is no severity ladder, no on-call rotation, no acknowledgement or escalation timer, and no ticketing integration. Escalation is naming a person and pasting evidence. The five conditions an operator can actually encounter, and the route each one takes, are:

| Condition | Nearest escalation route | Basis |
|---|---|---|
| Hooks do not fire in a job | QA operator re-runs `sh setup.sh` from the top level, then verifies both configuration keys and that `git ls-files -s .githooks` still reports 100755 | `setup.sh`; 5.4.7 recovery table; both keys observed unset in this clone |
| Git commands fail with exit 128 | Make the work-tree top level writable and repeat the command; escalate only if it stays unwritable | `F-005`: the only fail-closed path is the `reference-transaction` write |
| Evidence is missing though hooks ran | Compare stderr markers against the artefact set to separate a skipped hook from a failed capture, then inspect the target's writability | Marker is emitted before the capture (line 2 before line 3) |
| Artefacts were committed or about to be committed | Repository owner decides whether history must be rewritten, because identifier lists persist past any later cleanup | No `.gitignore`, no pre-commit guard (6.4.4.3) |
| The fixture is being used for anything other than ticket AINF-3190 | Repository owners, referencing the restriction in `readme.md` | `F-006`; the restriction is declarative and unenforced |

Absent by design: nothing in the checkout can page a person, open a ticket, or even record that something went wrong. Any escalation requirement must be met by the job or the repository host that runs the fixture.

#### 6.5.4.3 Runbooks

Four procedures follow completely from the code. Only the first has a script behind it; the others are manual sequences that no file in the repository implements.

| Procedure | Trigger | Steps | Verification |
|---|---|---|---|
| Provision and verify activation | A fresh or relocated clone; hooks silent | From the top level run `sh setup.sh`, then confirm `core.hooksPath`, `core.fsmonitor`, and `test -x` on all five hooks | `git status` prints `AINF3190 HOOK fsmon ran` and creates `AINF3190-fsmon.txt` |
| Collect evidence for a job | A job or image must be characterised | Capture stderr, then run the Git operations the job performs (branch checkout, commit, merge), then read the five artefacts at the top level | Five artefacts present; 22 to 25 identifiers each in the observed case; dispatch order readable only from the captured stderr |
| Recover a blocked ref update | `fatal: ref updates aborted by hook`, exit 128 | Restore write permission on the work-tree top level, then repeat the Git command | Command exits 0 and `AINF3190-reference-transaction.txt` is rewritten |
| Deactivate and clean up | Evidence gathered, or the fixture used on a repository that must stay unaffected | Unset `core.hooksPath` and `core.fsmonitor` and delete `AINF3190-*.txt`; the five hook files need no mode repair, since a checkout restores their committed `100755` mode | Git commands produce no markers and no new artefacts |

Two properties of these runbooks matter operationally. Provisioning is idempotent — re-running `setup.sh` writes the same two keys and changes no mode — but it is *positional*: because `chmod` uses the relative glob `.githooks/*` and `core.fsmonitor` stores `$(pwd)`, running it from a sub-directory records a non-existent fsmonitor path while still exiting 0, and the committed modes keep the other four hooks working. And deactivation is entirely manual: the repository ships no teardown script, so the sequence above is a documented procedure rather than a supported command.

#### 6.5.4.4 Post-Mortem Processes

There is no post-mortem template, no incident record, no review meeting convention and no blameless-review guidance. More limiting than the missing template is the missing evidence: the fixture records neither the actor, nor the time, nor the triggering command, and it replaces each snapshot on the next dispatch. A post-mortem can therefore answer only the questions the artefacts were designed for.

| Question a post-mortem asks | Answerable from | Gap |
|---|---|---|
| Did a given hook fire at all? | Presence of its artefact, or the marker in captured stderr | Only until the next dispatch of that hook or a cleanup; no history |
| When did it fire? | The file's modification time; nothing inside the file | No timestamp in any artefact, and overwriting destroys the previous one |
| In what order did hooks fire? | The captured stderr sequence, in dispatch order | Not persisted by the fixture; interleaved with Git's own output |
| What environment did it see? | The artefact's identifier list | Names only — never a value, and no actor, host or command line |
| Which Git command caused it? | Inferred from which hooks fired | Never recorded |
| Was the clone provisioned, and by whom? | `.git/config` at the time of inspection; Git's reflog (`core.logallrefupdates=true` in the observed clone) for ref movements | Provisioning itself leaves no record |

The practical consequence is that a post-mortem of a missing capture depends on evidence that the fixture does not keep: the captured stderr, the artefact modification times, and Git's reflog must all be preserved by the surrounding job if a timeline is ever to be reconstructed.

#### 6.5.4.5 Improvement Tracking

There is no backlog file, changelog, version number, tag, release note or roadmap in the checkout, and no reference to an issue tracker other than the ticket identifier inside the fixture's own output. Improvement tracking is external to the repository; what exists inside it is a change record and a naming convention.

| Mechanism | What it provides | Evidence |
|---|---|---|
| Ticket identifier in output | Any stray artefact or marker line can be traced to its originating ticket without repository context | Every artefact is named `AINF3190-<hook>.txt` and every marker begins `AINF3190 HOOK` |
| Git history | The only in-repository record of change: 14 commits, no tags, and refs `0112_01` (= `HEAD`), `main` and `origin/blitzy-97c86802-3ae2-4d42-a366-1ff4e0230a87` | `git log --oneline` shows `setup.sh` created, then revised twice, the last revision removing a duplicated body block, and later the readme activation line, the hook execute bits and the two documentation records |

No defect list, no known-issues section and no improvement cadence exists. The gaps documented across this section — no `.gitignore`, no target-containment check on the `git rev-parse` failure path, no fsmonitor protocol implementation, no timestamps — are recorded here and in 5.4.7 and 6.4.8.3 as accepted limitations; the repository carries no mechanism that would track closing them.

### 6.5.5 Alert Flow and Dashboard Layout

Both artefacts are absent from the repository, so the two figures below are drawn as-built: the alert flow shows the complete path a signal can take, including the automated branch that does not exist, and the dashboard layout composes the three command-line panels an operator can read today. Neither figure describes software that runs anywhere; they describe the manual path that stands where monitoring would be.

**Figure 6.5-2 — Alert flow: every path terminates at a human, and no automated route exists.**

```mermaid
flowchart TD
    Sig(["Signal produced by a dispatch or by Git"])
    HasMarker{"Marker seen on stderr?"}
    HasArt{"Artefact present for that hook?"}
    NotProv["Provisioning gap<br/>hooksPath unset or execute bit lost"]
    CapFail["Capture failure<br/>target unwritable or toplevel unresolved"]
    ClassQ{"Hook class is reference-transaction?"}
    Block["Git exits 128<br/>ref update rejected"]
    Silent["Git continues<br/>capture lost, marker stands"]
    Review["Manual review by the QA operator"]
    Triage["Triage outside the repository<br/>ticket AINF-3190, repository owners"]
    NoAuto["No alert rule, router, receiver,<br/>deduplication or on-call path exists"]

    Sig --> HasMarker
    HasMarker -->|"no"| NotProv
    HasMarker -->|"yes"| HasArt
    HasArt -->|"yes"| Review
    HasArt -->|"no"| CapFail
    CapFail --> ClassQ
    ClassQ -->|"yes"| Block
    ClassQ -->|"no"| Silent
    NotProv --> Review
    Block --> Triage
    Silent --> Review
    Review --> Triage
    NoAuto -.->|"absence confirmed"| Review
```

The flow has one machine-readable edge, `Block → Triage`: a failed `reference-transaction` write is the only condition that produces a non-zero exit status the surrounding job can act on. Every other edge depends on a person comparing what stderr said against what the top level contains — which is precisely the comparison the marker's position *before* the capture makes possible.

**Figure 6.5-3 — Dashboard layout: three on-demand command-line panels, no visualization tier.**

```mermaid
flowchart LR
    subgraph P1["Panel 1 - Activation state"]
        A1["core.hooksPath value"]
        A2["core.fsmonitor value"]
        A3["execute bit on the five hooks"]
    end

    subgraph P2["Panel 2 - Coverage and content"]
        B1["artefact count out of five"]
        B2["per-file line and byte counts"]
        B3["identifier diff between two runs"]
    end

    subgraph P3["Panel 3 - Live dispatch stream"]
        C1["marker lines in dispatch order"]
        C2["Git warnings and hints"]
        C3["exit status of the Git command"]
    end

    A3 --> B1
    B3 --> C1
```

Reading the layout left to right follows the causal order: activation decides whether any hook can run, coverage shows what has run since the last cleanup, and the live stream shows what is running now. Each panel's states and the action they imply:

| Panel | Reading | State | Operator action |
|---|---|---|---|
| Activation | Both keys set and five hooks executable | Ready | None; proceed to coverage |
| Activation | Either key unset — the state observed in this checkout — or a hook whose committed execute bit was lost in transit | Not provisioned | Run `sh setup.sh` from the top level, then re-read the panel |
| Coverage | Five artefacts present, expected line counts | Complete for the operations run so far | Record or attach the artefacts, then delete them before committing |
| Coverage | Fewer than five artefacts, markers present for the missing hook | Capture failed for that hook | Check top-level writability and the `git rev-parse` resolution |
| Live stream | Marker lines in dispatch order, no warnings beyond the known fsmon one | Healthy | None |
| Live stream | `hint: ... ignored because it's not set as executable.` | Execute bit lost in transit | Re-run `sh setup.sh`, or `chmod +x .githooks/*`, from the top level |
| Live stream | `fatal: ref updates aborted by hook`, exit 128 | Fail-closed path | Make the top level writable and repeat the command (6.5.4.3) |

No panel aggregates across clones, across sessions or over time, and no panel is rendered by software in this repository. Any persistent dashboard requires an external collection point — the captured stderr stream plus a sweep of `AINF3190-*.txt` — because the fixture itself retains nothing beyond the newest snapshot per hook.

### 6.5.6 Metric Definitions, Threshold Matrix and SLA Requirements

The three tables below define the metrics an external observer can derive from this fixture, the thresholds at which those readings should prompt action, and the service-level expectations the code actually supports. None of the definitions is implemented in the repository: every value is computed outside it, from `.git/config`, the five artefacts and the captured stderr stream.

#### 6.5.6.1 Metric Definitions

| ID | Definition | Derivation | Observed value |
|---|---|---|---|
| `M-01` | Dispatch attempts per Git command | Count of `AINF3190 HOOK` lines in that command's captured stderr | 1 for `git status`, 3 for `git checkout -b`, 4 for `git commit`, 9 for `git merge --no-ff` (5.4.6 records 7 for merge; the count varies with index state) |
| `M-02` | Provisioning completeness | `git config --local --get core.hooksPath` and `--get core.fsmonitor`, plus `test -x` on each hook | 0 of 2 keys in this checkout; 2 of 2 with all five hooks executable after `sh setup.sh` |
| `M-03` | Entry-point coverage | Number of distinct `AINF3190-<hook>.txt` files at the work-tree top level, maximum 5 | 0 before provisioning; 5 after one branch checkout, commit and merge in a probe clone |
| `M-04` | Exposure breadth | Line count of one artefact | 22 to 25 identifiers |
| `M-05` | Artefact byte size | Byte count of one artefact | 286 to 353 bytes |
| `M-06` | Capture latency | External timing of one `env \| cut -d= -f1 \| sort` run | About 2.0 ms (200 runs in 401 ms) |
| `M-07` | Dispatch round trip | Wall time of a Git command that dispatches once | About 9 ms for `git status` |
| `M-08` | Evidence freshness age | Inspection time minus artefact modification time, compared with the last Git command | Sub-second after a dispatch; increases without bound until the hook fires again |
| `M-09` | Out-of-tree artefact presence | Existence of `/AINF3190-<hook>.txt` at the filesystem root | Not produced when `git rev-parse --show-toplevel` resolves; the observed defect path when it does not |
| `M-10` | Uncommitted artefact count | `git status --porcelain` lines matching `AINF3190-` | Up to 5 per clone, permanently, because no `.gitignore` exists |

#### 6.5.6.2 Alert Threshold Matrix

The thresholds below are recommendations for a check built outside the repository — a CI job or an evidence harness — because the fixture evaluates no condition itself. Each is stated so that a reader can implement it without further interpretation.

| ID | Condition to evaluate | Threshold | Recommended action |
|---|---|---|---|
| `AL-01` | `core.hooksPath` or `core.fsmonitor` is empty | Any one missing → critical | Run `sh setup.sh` from the top level; re-read `M-02` |
| `AL-02` | Execute bit absent on any of the five hooks, which the committed `100755` index mode normally prevents | One or more not executable → critical | Restore the bit with `chmod +x .githooks/*` or by re-running `sh setup.sh` from the top level, then verify `M-02` |
| `AL-03` | Coverage after a checkout/commit/merge cycle | `M-03` < 5 → warning | Compare stderr markers with the artefact set to separate a skipped hook from a failed capture |
| `AL-04` | Artefact content | `M-04` = 0 → warning | The hook exported an empty environment; re-run from the intended job context |
| `AL-05` | Evidence freshness | `M-08` older than the most recent Git command → warning | Re-run the operation that should have dispatched the hook |
| `AL-06` | Artefact outside the work tree | Any `/AINF3190-*.txt` present → critical | Delete it, and investigate why `git rev-parse --show-toplevel` returned nothing |
| `AL-07` | Artefacts staged for commit | Any `AINF3190-` path in `git diff --cached --name-only` → critical | Unstage and delete before committing; identifier lists must not enter history |
| `AL-08` | Blocked ref update | `fatal: ref updates aborted by hook` or exit status 128 → critical | Make the work-tree top level writable and repeat the command |
| `AL-09` | Stale fsmonitor path | `fatal: cannot exec ... .githooks/fsmon` → warning | Re-run `setup.sh` so `core.fsmonitor` names the current clone |
| `AL-10` | fsmonitor protocol gap | `warning: Empty last update token.` once per command → informational | No action; the warning is a known limitation and the dispatch is still recorded |

#### 6.5.6.3 SLA Requirements

No service-level agreement exists, and none can be inferred: no availability, latency, throughput, durability, retention or response-time target appears in any tracked file, and there is no service whose level could be agreed. What the implementation does support is a set of bounded expectations, each traceable to code or measurement, which is the whole of this system's service-level content.

| ID | Requirement statement | Status | Basis |
|---|---|---|---|
| `SL-01` | No availability, latency, throughput, retention or support-response target is defined | Not defined | Keyword sweep over the seven fixture paths; the fixture runs only as a child process of a Git command |
| `SL-02` | A dispatch must not change the outcome of a Git command while the artefact target is writable | Held, with one exception | Every exercised command exited 0; a failed `reference-transaction` write aborts the ref update with exit 128 (`F-005`) |
| `SL-03` | Evidence volume must stay constant regardless of usage | Held | One truncated target per hook: 5 files, 286 to 353 bytes, 22 to 25 lines after a full cycle |
| `SL-04` | Evidence freshness is exactly one snapshot per hook — the most recent dispatch | Held by design | Truncating redirection with no append, lock or history (ADR-05) |
| `SL-05` | Dispatch cost must stay small relative to the triggering Git command | Held at the observed magnitudes, not measured in operation | About 2.0 ms capture cost against a ~9 ms dispatch round trip |
| `SL-06` | A breach of any expectation above must be detected | Not held | No monitoring, no threshold evaluation and no alert path exists in the checkout |
| `SL-07` | Evidence must survive for review | Not held | Each dispatch overwrites the previous snapshot; content is unrecoverable once replaced |

### 6.5.7 Basic Monitoring Practices Adopted Instead

In place of a monitoring architecture, the fixture relies on eight practices that a human or an external harness performs against the two signals it produces. They are ordered from the one built into the code to the ones that exist only as review discipline.

| Practice | Mechanism | Cadence | Evidence or basis |
|---|---|---|---|
| Diagnostic before capture | The marker is emitted on line 2 and the capture runs on line 3, so a dispatch whose write fails still leaves a trace | Every dispatch, automatically | Hook body ordering; SC-08 |
| Coverage by presence | One fixed artefact name per hook, so counting files at the top level answers "which entry points were reached" without opening any of them | Per QA session, after the Git operations under test | `F-004`; 5 of 5 observed after a checkout/commit/merge cycle |
| Bounded storage by design | Each hook truncates its single target, so no rotation, retention or compaction policy is needed | Every dispatch, automatically | ADR-05; at most five files per clone |
| Provisioning verification | Read `core.hooksPath` and `core.fsmonitor` and confirm the committed execute bit survived the clone before trusting any evidence | Before each evidence run, and after any clone relocation | `M-02`; both keys observed unset in this checkout although the hooks are already executable |
| Reading Git's own diagnostics | Treat Git's warnings and hints as the fixture's only self-report: ignored-not-executable, `Empty last update token`, `cannot exec`, `ref updates aborted by hook` | While watching the command or reading the job log | 6.5.2.4 |
| External capture of stderr | Preserve the invoking command's standard error, because dispatch order exists nowhere else | Per run, by the job or the operator | 5.4.2; markers are not persisted by the fixture |
| Review before commit | Inspect the top level for `AINF3190-*.txt` before staging, because no `.gitignore` and no cleanup step protects against committing evidence | Before every commit in a provisioned clone | 6.4.4.3; `M-10` |
| Comparative evidence reading | Diff two artefacts of the same hook to see which identifiers an environment adds or removes — the measurement the ticket actually needs | Per comparison of two environments | `F-003`; 22 to 25 identifiers per artefact |

**What is explicitly not done.** No polling, scheduled collection, aggregation across clones, retention policy, threshold evaluation, notification, paging or dashboard rendering exists, and none is planned in the repository: the fixture's declared purpose is to produce evidence for ticket AINF-3190, and `readme.md` forbids any other use. The practical consequence is that every question about *when* something happened, or about anything that happened before the most recent dispatch of that hook, must be answered from the surrounding job's captured output rather than from the fixture.

**Note on the threshold matrix.** In 6.5.6.2 the `AL-02` remedy (`chmod +x .githooks/*` from the work-tree top level, or a re-run of `sh setup.sh`, which performs the same `chmod` as its second statement) is a *repair*, not a routine step: the execute bit is committed at index mode 100755, so a normal clone already satisfies the check and only a transport that discarded the bit makes it fire.

### 6.5.8 References

**Repository files and folders**

- `readme.md` — the repository's stated purpose ("QA test repo for AINF-3190 (git hooks leaking the job environment)"), its use restriction ("Do not use for anything else") and its one-time activation line, which fix the scope of every alerting and incident-response statement in this section.
- `.githooks/` — the only directory of executable content in the work tree; holds the five hook scripts, committed at index mode `100755`, that produce every signal described here.
- `.githooks/fsmon` — the fsmonitor program Git invokes directly; its silence on standard output produces the `warning: Empty last update token.` and the full index scan recorded as the dominant performance risk.
- `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge` — the fail-open notification entry points; a failed capture here is invisible to the Git command, which is the central limitation of alerting on this fixture.
- `.githooks/reference-transaction` — the single fail-closed entry point; a failed write produces `fatal: ref updates aborted by hook` and exit 128, the only machine-readable incident signal in the system.
- `.git/config` — clone-local state read by every health check: `core.hooksPath` and `core.fsmonitor` (both unset in this checkout), `core.logallrefupdates=true` (the only durable activity record available to a post-mortem), and the credential keys that resolve to empty/disabled values.
- `.git/hooks/` — contains fourteen inactive `*.sample` files, confirming that no hook fires by the conventional mechanism and that dispatch depends entirely on provisioning.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked prose records that complete the nine-path census; they emit no signal and are monitored by nothing.

**Measurements taken for this section**

- Throwaway provisioned clone of this repository: `sh setup.sh` exited 0 and set `core.hooksPath=.githooks` and `core.fsmonitor=<clone>/.githooks/fsmon`, leaving the five hooks at the mode `0755` they already carried in the index, with no modification to the tracked tree; the five artefacts produced by a branch checkout, a commit and a `--no-ff` merge measured 286 to 353 bytes and 22 to 25 lines, holding variable identifiers only.
- Marker counts from the same probe: 1 for `git status`, 3 for `git checkout -b`, 4 for `git commit`, 9 for `git merge --no-ff` — recorded alongside 5.4.6's 1/3/4/7 because the merge count varies with index state.
- Timing: 200 consecutive `env | cut -d= -f1 | sort` runs completed in 401 ms (about 2.0 ms each); one `git status` including its single fsmon dispatch took about 9 ms.
- Freshness behaviour: a second `git status` advanced `AINF3190-fsmon.txt`'s modification time and added no file, confirming last-write-wins storage.
- Exhaustive case-insensitive text search of the seven fixture paths for `prometheus`, `statsd`, `datadog`, `opentelemetry`, `jaeger`, `zipkin`, `sentry`, `cloudwatch`, `grafana`, `metric`, `telemetry`, `syslog`, `loki`, `alert`, `dashboard`, `health`, `sla`, `uptime`, `monitor`, `tracing`, `log` — one hit, `core.fsmonitor` in `setup.sh`.
- `find` over the work tree and a presence check for `.gitignore`, `.gitattributes`, `LICENSE`, `Makefile`, `Dockerfile`, `.github/`, `.gitlab-ci.yml`, `.circleci/`, `package.json`, `requirements.txt` — none present; `git ls-files` reports nine tracked paths.

**Technical specification sections referenced**

- 2.3 F-002 Hook Dispatch Diagnostics and 2.4 F-003 Environment Identifier Capture — the marker and capture pipeline behind every signal in 6.5.1.
- 2.5 F-004 Hook-Attributed Evidence Placement — artefact naming, the out-of-tree write path (`M-09`, `AL-06`) and the absence of retention.
- 2.6 F-005 Non-Intrusive Git Operation — the fail-open/fail-closed split that decides which failures reach a human (`AL-08`, `SL-02`).
- 5.4 Cross-Cutting Concerns — 5.4.1 signal inventory, 5.4.2 logging and tracing limits, 5.4.3 error handling, 5.4.6 performance observations, 5.4.7 recovery procedures underpinning the runbooks in 6.5.4.3.
- 6.4 Security Architecture — masking rule (ADR-04), evidence permissions and the accidental-commit exposure behind `AL-07`.

No external web source was consulted; every statement rests on the repository files listed above and on observations made directly against this checkout and a throwaway provisioned clone of it.

## 6.6 Testing Strategy

### 6.6.1 Applicability Determination and Test Surface

**Detailed Testing Strategy is not applicable for this system.**

The repository is a nine-path QA fixture. Seven fixture paths are `setup.sh`, `readme.md` and five byte-identical 148-byte POSIX shell hooks under `.githooks/`; the other two are Markdown records under `blitzy/documentation/`. The shell content totals 19 lines and 858 bytes across six scripts (`setup.sh` 4 lines/118 bytes; each hook 3 lines/148 bytes), and the readme adds five lines and 218 bytes; tracked content overall is 1,076 bytes over 24 lines plus the two prose records. It has no application code, no functions, no arguments, no return values, no build, no dependency manifest, no service, no build artefact and no CI definition. There is no unit whose behaviour a unit-test framework could isolate, and nothing is installed to isolate it with: the verification host carries Git 2.43.0, `/bin/sh` (dash 0.5.12), `bash`, `dash` and `python3`, but no `bats`, `shunit2`, `shellcheck`, `checkbashisms`, `make`, `docker` or `expect`.

Nothing in the checkout supplies a test either. A case-insensitive sweep of the seven fixture paths for `test`, `spec`, `assert`, `expect`, `bats`, `shunit`, `shellcheck`, `pytest`, `junit`, `ci`, `pipeline`, `workflow`, `coverage`, `lint` and `makefile` returns exactly two hits, both the prose phrase "test repo" on lines 1 and 3 of `readme.md`; the two `blitzy/documentation/` records are outside that sweep because they describe verification in prose without containing a harness. `git ls-files` reports nine paths and no others; `.git/hooks/` holds only inactive `*.sample` files; and the work tree contains no `.github/`, `.gitlab-ci.yml`, `.circleci/`, `Makefile`, `Dockerfile`, `.gitignore` or dotfile other than `.githooks`.

Two further facts fix the reduced strategy that replaces a testing architecture. First, `readme.md` line 4 restricts the repository — "Do not use for anything else." — so a committed test suite would itself sit outside the fixture's declared purpose, and any harness belongs outside this repository, as 1.3.2 records. Second, the fixture *is* a test instrument: it exists to measure which Git hook entry points can see a job's environment (ticket AINF-3190). Testing therefore has two distinct meanings here, and both are documented below:

| Meaning | Subject | Where documented |
|---|---|---|
| Verification of the probe | Whether `setup.sh` and the five hooks do what the specification claims they do | 6.6.2 through 6.6.4, 6.6.9 |
| Use of the probe as a harness | Whether a given environment, image or CI job exposes identifiers through the five entry points | 6.6.4.1, 6.6.7.3, 6.6.8 |

**The ten verifiable units.** Every claim the specification makes about this system reduces to one of the contracts below. None is a function; each is a line of shell, a line of prose, a configuration key or a Git dispatch rule, and each is verified by one of the four classes in the table that follows.

| Unit | Location | Observable contract |
|---|---|---|
| `U-01` executable bit | `setup.sh` line 2 — `chmod +x .githooks/*` | The five hooks are committed mode 0755, so the line changes no mode; a bit lost in transit is restored, and `git status --porcelain` stays clean |
| `U-02` hook-path redirection | `setup.sh` line 3 | `core.hooksPath` reads back exactly `.githooks` |
| `U-03` fsmonitor wiring | `setup.sh` line 4 | `core.fsmonitor` reads back an absolute path ending `/.githooks/fsmon` |
| `U-04` dispatch marker | Hook line 2 | One line `AINF3190 HOOK <name> ran` on standard error, before the capture |
| `U-05` identifier capture | Hook line 3, first two stages | Artifact holds sorted environment *names*, one per line, no `=` character |
| `U-06` attribution | Hook line 3, `basename "$0"` | Artifact named `AINF3190-<script name>.txt`; identity follows the file name, not the hook role |
| `U-07` dispatch contract | `.githooks` names + Git | Which Git commands reach which of the five entry points |
| `U-08` non-intrusiveness | Hook exit status | Fail-open for `post-checkout`/`post-commit`/`post-merge`; fail-closed for `reference-transaction` |
| `U-09` use restriction | `readme.md` line 4 | Declarative only; no runtime enforcement, therefore not testable |
| `U-10` activation instruction | `readme.md` line 5 | One line naming the `sh setup.sh` command, the repository root as working directory and `.githooks/` as target; verified by text assertion, executed and validated by nothing |

**The four verification classes actually used.** These are the classes defined in 2.13.3, and all four were exercised against a throwaway provisioned clone of this repository while this section was written. Each row states the method, the assertions it supports and the result obtained, so a reviewer can reproduce the check rather than trust it.

| Verification class | Method | Assertions it supports | Result observed |
|---|---|---|---|
| Static inspection | Read the six scripts and the five-line readme; `sh -n` and `bash -n` each script | Syntax validity; absence of conditionals, of non-zero exits and of value retention (`cut -d= -f1`) | 6 of 6 scripts pass both syntax checks; no `if`, no `exit`, no value stage |
| Provisioned-clone execution | `sh setup.sh` from the work-tree top level, then run Git commands with standard error captured | `U-01`–`U-04`, `U-07`, `U-08` | Exit 0; five hooks still 0755; both keys set; markers per command; empty `git status --porcelain` |
| Text assertion on artifacts and prose | `grep -c '='`, `sort -c`, `wc -lc`, filename-set comparison, text match on readme line 5 | `U-05`, `U-06`, `U-10` | `grep -c '='` 0 in every artifact; `sort -c` succeeds; filenames equal hook names; line 5 matches on command, working directory and target |
| Fault injection | A hook whose execute bit was cleared; a directory placed at the artifact path; `setup.sh` from a sub-directory; a bare repository | `U-08` and every failure path in 6.6.5.5 | `hint:` + exit 0; `fatal: ref updates aborted by hook` + exit 128; broken `core.fsmonitor` |

**Boundary of the determination.** This sub-section covers the seven fixture paths within the nine tracked paths, and the two configuration keys they write; it says nothing about the testing posture of the CI system, image or Git host that runs the fixture. Those layers may run their own suites, and the fixture's only contribution to them is the five artifacts and the markers on standard error. Every discipline the section prompt enumerates — mocking frameworks, coverage tooling, database integration, UI automation, cross-browser matrices, parallel runners, quality gates — is therefore answered below in one of two ways: as *absent, with the nearest substitute named*, or as *not applicable, with the reason stated*. No row is left to inference.

### 6.6.2 Unit Testing

Unit testing here means exercising one line of shell, or one hook script in isolation, without Git in the loop where possible. No unit-test framework is committed, and none is required: each unit in 6.6.1 is a single statement whose entire observable effect is a file mode, a configuration value, one line on standard error or one file on disk. The sub-sections below state the tooling that exists, the structure that would hold such tests, the seams available for mocking, the coverage that is achievable, the naming convention to use and the data those tests consume.

#### 6.6.2.1 Testing Frameworks and Tools

No testing framework, assertion library, linter or coverage tool is present in the repository or on the verification host. What verifies this system is the same toolchain the system itself uses, which keeps the harness dependency-free and identical on any host that can run the fixture at all.

| Tool | Present | Role in verification |
|---|---|---|
| `dash` 0.5.12 as `/bin/sh` | Yes | Interpreter under test, and `sh -n` syntax validation of all six scripts |
| `bash` | Yes | Secondary syntax check (`bash -n`) and portability comparison |
| `git` 2.43.0 | Yes | System under test; `git config --get` readback; `git hook run <name>` dispatches one hook directly |
| GNU coreutils 9.4 (`env`, `cut`, `sort`, `grep`, `wc`, `stat`, `diff`) | Yes | Capture pipeline under test, `env -i` isolation, and every text assertion |
| `python3` | Yes | Optional harness language; nothing in the repository uses it |
| `bats`, `shunit2`, `shellcheck`, `checkbashisms`, `make`, `docker`, `expect` | No | Absent, so no framework can be assumed by any adopting job |

Four tools carry the whole verification burden, and each maps to a named assertion style. The patterns below are illustrative of the harness, not code that exists in the repository.

```sh
# static: syntax gate over every script in the fixture

for f in setup.sh .githooks/*; do sh -n "$f" || exit 1; done
```

```sh
# unit: dispatch one hook without any Git command, in a controlled environment

env -i PATH=/usr/bin:/bin HOME=/tmp/h PROBE_A=1 git hook run post-commit
```

```sh
# assertion: the masking invariant and the sort invariant, per artifact

test "$(grep -c '=' AINF3190-post-commit.txt)" -eq 0 && sort -c AINF3190-post-commit.txt
```

Two facts about `git hook run` matter for anyone building this harness. It is available on the host's Git 2.43.0 and it dispatches the named hook with exit status 0, so `U-04` through `U-06` can be verified without performing a commit or a checkout; the repository itself never uses it (3.7). And it does *not* reproduce Git's own dispatch rules, so it verifies the hook body, never `U-07`.

#### 6.6.2.2 Test Organization Structure

No test directory, suite file, fixture or expected-output file exists anywhere in the checkout; `git ls-files` returns the seven production paths and nothing else. Because `readme.md` restricts the repository to ticket AINF-3190 and 1.3.2 records that a verifier would live outside it, the structure below is the recommended external layout rather than a description of files present.

| Path | Holds | Status |
|---|---|---|
| `verify/run.sh` | Entry point: provisions one throwaway clone, runs the suites in order, prints a report | Not present — proposed |
| `verify/lib/assert.sh` | Shared assertions: `assert_file`, `assert_no_equals`, `assert_sorted`, `assert_config` | Not present — proposed |
| `verify/unit/` | Cases `TV-01`–`TV-09`: syntax, direct dispatch, attribution, masking, sort order | Not present — proposed |
| `verify/{integration,e2e}/` | Cases `TV-10`–`TV-24`: dispatch contract, configuration readback, fault injection, teardown | Not present — proposed |

The order is fixed by cost of setup, not by preference. Static checks need no clone; unit cases need one hook invocation each; integration cases need a provisioned clone and Git; end-to-end cases need a commit history. A failing static check therefore stops the run before anything is provisioned, which is the cheapest possible failure.

#### 6.6.2.3 Mocking Strategy

The seams are all external processes and file paths, so mocking is done by substitution rather than by a library. Every substitution below was exercised in the probe clone.

| Seam | Mock or substitution | Forces | Assertion it supports |
|---|---|---|---|
| `git` on `PATH` | A stub script returning 128 | `git rev-parse --show-toplevel` failure, so the artifact target collapses to `/AINF3190-<hook>.txt` | Out-of-tree write path is detectable |
| The invoking environment | `env -i PATH=… HOME=… PROBE_A=1` | A known, minimal, reproducible identifier set | Artifact content is comparable between runs |
| The artifact path | A directory created at `AINF3190-<hook>.txt` | The capture redirection fails at hook line 3 | Fail-open versus fail-closed classification |
| The interpreter | `dash` versus `bash` | Extra identifiers `SHLVL` and `_` injected by bash | Content assertions must not be exact-match |
| The work-tree top level | A bare repository (`git init --bare`) | `--show-toplevel` prints nothing and exits 128 | `U-05` degradation without writing to `/` |

```sh
#!/bin/sh
# stub git: no work tree, so the capture target collapses to the filesystem root

exit 128
```

One caveat governs every permission-based injection: when the probe runs as `root`, changing the top level to mode 0555 does **not** make the capture fail, because root bypasses the permission check — a commit in a 0555 top level still exited 0 in the probe. The reliable, privilege-independent way to force a capture failure is to place a directory where the artifact file must be created; that produced `Is a directory` on standard error, `fatal: ref updates aborted by hook` and exit 128 for `reference-transaction`, and exit 0 for `post-commit`. Any harness that ships a read-only-directory case must therefore run as a non-root user or use the directory technique.

#### 6.6.2.4 Code Coverage Requirements

No coverage tool exists for POSIX shell and none is needed, because the code base is small enough to enumerate exhaustively: 19 lines, 6 shebangs and 13 executable statements — three in `setup.sh` (`chmod`, two `git config` writes) and two in each of the five hooks (the marker `echo` and the `env | cut | sort` pipeline). Statement coverage is therefore auditable by reading, and the requirement is stated as a count rather than a percentage.

| Coverage dimension | Total | Requirement | How it is measured |
|---|---|---|---|
| Statements | 13 | 13 of 13 executed at least once | Enumerate the statements; a run that produces five artifacts and both key values has executed all of them |
| Hook entry points | 5 | 5 of 5 dispatched | Distinct `AINF3190-*.txt` files at the top level |
| Configuration keys | 2 | 2 of 2 set and read back | `git config --local --get core.hooksPath` and `--get core.fsmonitor` |
| Failure paths | 2 | Both exercised: fail-open and fail-closed | Non-executable or blocked `post-*` hook; blocked `reference-transaction` |

Two statements cannot be covered by running the fixture at all, and the harness must not claim them: the `chmod` statement inside a hook contains no branch, but `setup.sh` has no error handling, so the *failure* of `chmod` is only observable through the absence of the executable bit and a diagnostic on standard error, not through the exit status; and line 4's `$(pwd)` substitution captures the working directory at provisioning time, so its relocation behaviour can only be exercised by moving the clone.

#### 6.6.2.5 Test Naming Conventions

No test file exists, so there is no precedent to follow — only the convention that keeps a harness traceable to this specification. Verification case identifiers `TV-01` through `TV-24` are used in 6.6.9 and in the matrices of 6.6.6.4, and every artifact-level assertion is named after the unit it exercises in 6.6.1.

| Element | Convention | Example |
|---|---|---|
| Case identifier | `TV-<nn>`, allocated once in 6.6.9 and never reused | `TV-05` — masking invariant |
| Suite file | `tv-<nn>-<slug>.sh`, one case per file, POSIX shell | `tv-05-no-equals.sh` |
| Assertion name | `assert_<invariant>` returning non-zero with the offending path | `assert_no_equals AINF3190-fsmon.txt` |
| Report line | `<case-id> <PASS\|FAIL> <unit> <detail>` | `TV-05 PASS U-05 grep -c = 0` |

The `<unit>` field is the link back to 6.6.1 and lets a reviewer map any failure to one line of one file; the `<detail>` field should quote the observed value, because for this fixture the observation *is* the evidence.

#### 6.6.2.6 Test Data Management

Every input is generated at run time; nothing is stored in the repository, which is why the checkout has no `fixtures/`, `testdata/` or expected-output file. The data items below are the complete set.

| Data item | Origin | Lifecycle | Rule |
|---|---|---|---|
| Probe clone | `git clone` of this repository into a scratch path | Created per case; deleted after the run | Never provision an existing developer clone — `core.fsmonitor` records an absolute path |
| Capture environment | `env -i` plus a small, named variable set | Constructed per case | Values must not contain newlines (see below) and never come from the host |
| Artifacts (`AINF3190-*.txt`) | Written by the hooks into the probe clone | Deleted before each case and after the run | Never copied into, or committed to, any repository |
| Captured standard error | The Git command under test | Kept with the report for that case | Ordering evidence exists nowhere else (5.4.2) |
| Expected values | The tables in this specification | Read-only | Assert invariants (name set, sort order, absence of `=`) |

The critical data rule concerns the capture environment. An environment value that contains a newline breaks the artifact format: with `PROBE_MULTI=$'alpha\nbeta'`, the artifact gained a bare line `beta` — a fragment of the *value* — while `grep -c '='` still returned 0, so the masking assertion passed on a file that had partially exposed a value. A value containing `=` is handled correctly (`PROBE_EQ=a=b` produced the single line `PROBE_EQ`, zero `=` characters). Harness data must therefore use single-line values only, and any case that deliberately uses a multi-line value must assert the *line count equals the variable count*, not merely the absence of `=` (6.6.8).

### 6.6.3 Integration Testing

The fixture has no services, no API endpoints and no database, so integration testing here means one thing: proving that Git and the operating system honour the contracts the fixture depends on. Every integration case needs a provisioned clone, and each is written as "perform a Git command, capture standard error, then read the configuration and the artifacts".

#### 6.6.3.1 Service Integration Test Approach

Six integration points exist between the fixture and Git. Each is verified by observing dispatch, never by inspecting internals.

| Integration point | Contract relied on | Test performed | Result observed |
|---|---|---|---|
| `I-01` hook-path resolution | Git resolves hook names under `core.hooksPath` instead of `.git/hooks` | Set the key, run `git status`, `git checkout -b`, `git commit` | Markers and artifacts appear; with the key unset, zero markers |
| `I-02` external fsmonitor | Git executes `core.fsmonitor` as a program on nearly every command | Read back the key, run a read-only `git status` | `AINF3190 HOOK fsmon ran` plus `AINF3190-fsmon.txt` from a query-only command |
| `I-03` reference-transaction dispatch | Git invokes the hook around a reference update | Create a branch, then commit | Two `reference-transaction` markers per update, one artifact (last write wins) |
| `I-04` notification dispatch | `post-checkout`, `post-commit`, `post-merge` run after the operation | Checkout, commit, merge | One marker each; `post-merge` fires only when a merge actually occurs |
| `I-05` hook environment injection | Git augments the child environment | Dispatch one hook under `env -i` with three variables | Artifact contained Git's own `GIT_EXEC_PATH`, `GIT_CONFIG_PARAMETERS`, `GIT_PREFIX` and `PWD` alongside the three |
| `I-06` descriptor discipline | `fsmon`'s standard output is parsed as an fsmonitor token stream | Run the script and measure stdout | 0 bytes on stdout; both diagnostics on descriptor 2 |

`I-05` is the finding a naive test would miss: the artifact is **not** a copy of the caller's environment. A harness that asserts an exact identifier list will fail on `GIT_EXEC_PATH`, `GIT_CONFIG_PARAMETERS` and `GIT_PREFIX` in every Git-dispatched run while passing on a direct invocation. Assertions must be subset assertions (expected names present) or invariant assertions (sorted, no `=`), never equality with the invoking environment.

#### 6.6.3.2 Interface Testing Strategy

There is no HTTP interface. The three interfaces are the configuration keys, the hook process contract and the artifact file format; all three are testable with `git config --get`, a byte count and a text assertion.

| Interface | Contract | Assertion | Observed |
|---|---|---|---|
| `core.hooksPath` | Written as the relative path `.githooks` | `git config --local --get core.hooksPath` equals `.githooks` | `.githooks` |
| `core.fsmonitor` | Absolute path `<toplevel>/.githooks/fsmon` | Value is absolute and its suffix is `/.githooks/fsmon` | `/tmp/tprobe/.githooks/fsmon` |
| `fsmon` stdout | Empty, so the token stream is well formed | `wc -c` on stdout equals 0 | 0 bytes |
| Marker line | Exactly `AINF3190 HOOK <basename> ran` on descriptor 2 | One line per dispatch, matching `^AINF3190 HOOK .+ ran$` | `AINF3190 HOOK post-commit ran` |
| Artifact format | Sorted identifiers, one per line, newline-terminated, no `=` | `sort -c`, `grep -c '='` equals 0, `tail -c1` is a newline | All three hold in every artifact |
| Exit status | 0 for every dispatch whose target is writable | `$?` after the Git command | 0 for status, checkout, commit |

The artifact format assertion is the one that must be written carefully: `grep -c '='` returns 0 for a file that has partially leaked a value through a multi-line variable (6.6.2.6), so the format case also asserts that the line count equals the number of variables the hook saw.

#### 6.6.3.3 Persistence Integration Testing

Persistence is the filesystem, and the store has exactly one rule per file. The table states each property, the assertion and whether it held in the probe.

| Property | Assertion | Result |
|---|---|---|
| Naming | Filename equals `AINF3190-` plus the hook script's own basename | Held for all five; a copy named `probe-copy` produced `AINF3190-probe-copy.txt` |
| Sort order | `sort -c` exits 0 for each artifact | Held for every artifact produced |
| Masking | `grep -c '='` equals 0 | Held for every artifact, including a value containing `=` |
| Overwrite, not append | Two dispatches leave one file with the same line count and a newer mtime | Held: 4 lines before and after, mtime advanced |
| Freshness | The artifact reflects the most recent dispatch only | Held by design; two `reference-transaction` dispatches collapsed to one file |
| Permissions | Mode follows the process umask | `0644` under `umask 022`, `0600` under `umask 077` |
| Containment | Files land at the work-tree top level | Held when `--show-toplevel` resolves; collapses to `/AINF3190-.txt` when it does not |
| Cleanup | Nothing deletes or ignores the files | No `.gitignore`, no removal statement; files persist as untracked |

#### 6.6.3.4 External Dependency Mocking

The external dependencies are Git itself and the coreutils the pipeline calls. Substituting them is the most informative test available, because the redirect target is computed from `git rev-parse` and the filename from `basename` inside the *same* line that writes the file.

| Substitution | What it proves | Result observed |
|---|---|---|
| `git` stub exiting 128 | A failed `--show-toplevel` collapses the target to the filesystem root | Target computed as `/AINF3190-fsmon.txt`; no file written during the probe |
| `PATH` without `git`, `basename`, `env`, `cut`, `sort` | The whole capture degrades at once | `setup.sh` exit 127 with `chmod: not found` and two `git: not found` lines; hook exit 127 |
| `PATH` with `env`, `cut`, `sort` and `git` but no `basename` | Attribution is the only thing lost — and the loss is silent | Marker became `AINF3190 HOOK  ran`; the file was written as `/AINF3190-.txt` at the filesystem root; hook exited 0 |
| Execute bit cleared on a hook | The distinction between the fail-open and fail-closed entry points once Git refuses to run a hook | Git printed the ignored-not-executable hint and the command exited 0 with no artifact until `setup.sh` line 2 restored the bit |
| Directory placed at the artifact path | The distinction between the fail-open and fail-closed entry points | `post-commit`: `Is a directory`, commit exit 0. `reference-transaction`: `fatal: ref updates aborted by hook`, commit exit 128 |
| `bash` in place of `dash` | Interpreter substitution changes the captured names, not the format | Identical lists plus bash's `SHLVL` and `_` |

The third row is the most important integration result in this section: a hook can exit 0, print its marker and write its evidence *outside the repository* under an empty name, so "the command succeeded" is never evidence that evidence was captured. Any harness must assert artifact presence inside the probe clone, not the Git command's exit status alone.

#### 6.6.3.5 Test Environment Management

A clone moves through four states, and a case is only valid in the state it asserts. Nothing in the repository transitions between them automatically (3.7), so every case must establish its own state.

| State | How it is reached | Observable signature |
|---|---|---|
| Unprovisioned | Fresh `git clone`; the hooks already carry mode 0755 from the index; neither configuration key set | Zero markers, zero artifacts, no hint printed — the hooks are executable but nothing routes to them |
| Provisioned | `sh setup.sh` run from the work-tree top level | Exit 0, both keys set, five hooks still 0755, and `git status --porcelain` empty |
| Relocated | Provisioned clone moved or renamed | Every command prints `fatal: cannot exec '<old path>/.githooks/fsmon'` |
| Neutralised | `git config --local --unset core.hooksPath` and `--unset core.fsmonitor` | Zero markers and zero artifacts on `git status`, confirmed in the probe |

Three management rules follow. Isolation: one clone per case, because five fixed artifact names and an absolute `core.fsmonitor` path make a shared clone unsafe (6.6.5.3). Provisioning position: `sh setup.sh` must run from the top level — from a sub-directory it exits 0 while printing `chmod: cannot access '.githooks/*': No such file or directory` and recording `core.fsmonitor` under the sub-directory, after which Git prints `fatal: cannot exec` twice on every command while the four `hooksPath` hooks keep working. Restoration: `git checkout -- .githooks` restores the five hooks at their committed mode 100755, so no `chmod` is required, and the artifacts must be deleted by the harness because nothing else does.

The host prerequisites for any of these states are the ones 3.7 verified: a POSIX `/bin/sh` (dash 0.5.12 here), Git 2.43.0 with `core.hooksPath`, an external `core.fsmonitor` and `reference-transaction`, GNU coreutils 9.4 for `env`, `cut`, `sort`, `basename` and `chmod`, a transport that preserves the committed execute bit, and a POSIX filesystem whose top level and `.git/config` are writable. No network access, no container and no package installation is involved at any point.

### 6.6.4 End-to-End Testing

An end-to-end case here runs a real Git command in a provisioned clone and asserts what a QA engineer would see: markers on standard error, files at the work-tree top level and the exit status of the command. This is the level at which the fixture's purpose is actually verified, because dispatch and capture only exist as a pair.

#### 6.6.4.1 End-to-End Test Scenarios

The ten scenarios below are the complete end-to-end set. Each was executed against the probe clone with a sanitized environment (`env -i PATH=/usr/bin:/bin HOME=… PROBE_ALPHA=one PROBE_BETA=two`), which is why the observed counts are lower than they would be inside a real CI job image.

| ID | Scenario | Pass observables | Observed |
|---|---|---|---|
| `ES-01` | Fresh clone, never provisioned; `git status` | No markers, no artifacts, no hint — hooks are simply inert | As specified; nothing dispatched |
| `ES-02` | `sh setup.sh` from the top level | Exit 0; both keys set; five hooks 0755; ` M .githooks/*` in status | Met; second run also exits 0 with one value per key |
| `ES-03` | Provisioned; `git checkout -b <name>` | `post-checkout` and `reference-transaction` artifacts; markers on stderr | 4 markers: `fsmon`, `reference-transaction` ×2, `post-checkout` |
| `ES-04` | Provisioned; `git commit` | `post-commit` artifact plus a marker | 5 markers: `fsmon` ×2, `reference-transaction` ×2, `post-commit` |
| `ES-05` | Provisioned; `git merge --no-ff` of a divergent branch | `post-merge` artifact plus a marker | 9 markers: `fsmon` ×4, `reference-transaction` ×4, `post-merge` |
| `ES-06` | Provisioned; read-only `git status` | `AINF3190-fsmon.txt` only, plus Git's fsmonitor warning | 1 marker, one artifact, `warning: Empty last update token.` |
| `ES-07` | Full cycle: branch, commit on two lines, merge | 5 of 5 distinct artifacts | 5 of 5; 50 lines and 674 bytes in total in the minimal environment |
| `ES-08` | `chmod -x .githooks/post-commit`; then commit | Git's `hint:` line, command exit 0, no `post-commit` artifact | Met: `hint: The '.githooks/post-commit' hook was ignored because it's not set as executable.` |
| `ES-09` | Directory in place of `AINF3190-reference-transaction.txt`; then commit | `Is a directory` on stderr, `fatal: ref updates aborted by hook`, exit 128 | Met; the same trick on `post-commit` leaves exit 0 |
| `ES-10` | Teardown: unset both keys, delete artifacts | Zero markers, zero artifacts | Met |

The marker counts in `ES-03` to `ES-05` disagree with two other places in this specification, and the disagreement is information rather than error: 6.5.2.1 records 1/3/4/9 for status/checkout/commit/merge and 5.4.6 records 1/3/4/7. This section measured 1/4/5/9 in a sanitized environment with a fresh index. The `fsmon` entry point is consulted once per index refresh, so the count varies with the number of refreshes a command needs, which depends on index state, work-tree size and Git build. **No end-to-end assertion may pin a marker count**; assertions must be on artifact presence, on the ordered subset of expected markers, or on the count of markers for one named hook within one command.

#### 6.6.4.2 Interface Automation Approach

There is no UI, no browser and no DOM, so the automated interface is the command line plus the two files it produces. The table names what would be automated in a harness, with the tool that already exists on the host.

| Automation target | Mechanism | Assertion produced |
|---|---|---|
| Provisioning | `sh setup.sh` in a scratch clone | Exit 0, two configuration values, five executable bits |
| Dispatch | `git status`, `git checkout -b`, `git commit`, `git merge --no-ff` with stderr redirected to a file | Presence and order of `AINF3190 HOOK …` lines |
| Hook body in isolation | `git hook run <name>` or direct `sh .githooks/<name>` | Artifact written without any Git operation |
| Evidence | `ls AINF3190-*.txt`, `wc -lc`, `grep -c '='`, `sort -c` | Filename set, size, masking and order invariants |
| Teardown | `git config --local --unset`, `rm -f AINF3190-*.txt` | Subsequent `git status` is silent |

`git hook run` is worth naming explicitly as the automation seam for the hook body: it invokes one named hook with no commit, no checkout and no history, which makes `U-04` through `U-06` cheap to automate on a fresh clone. It is available on the host's Git 2.43.0 and is unused by the repository (3.7).

#### 6.6.4.3 Test Data Setup and Teardown

Setup and teardown are the part of an end-to-end case most likely to produce a false result, because three of the four environment states in 6.6.3.5 are reachable only by explicit action and the fixture cleans up nothing.

| Step | Command | Why it is required |
|---|---|---|
| Isolate | `git clone <repo> /tmp/case-NN && cd /tmp/case-NN` | Fixed artifact names and an absolute fsmonitor path make a shared clone unsafe |
| Neutralise inherited environment | Run Git under `env -i PATH=… HOME=…` with named probe variables | The artifact records whatever the process inherits; an inherited job environment makes results incomparable |
| Provision from the top level | `sh setup.sh` | From a sub-directory it exits 0 with a broken `core.fsmonitor` (6.6.3.5) |
| Clear prior evidence | `rm -f AINF3190-*.txt` | Each dispatch overwrites its own file but never the other four |
| Run the command under test | `git … 2> stderr.log` | Dispatch order exists only on standard error |
| Tear down | `git config --local --unset core.hooksPath; git config --local --unset core.fsmonitor`, `rm -f AINF3190-*.txt` | Verified: the next `git status` produces zero markers and zero artifacts |

Two side effects must be tolerated rather than corrected, because both are inherent to provisioning: `core.filemode = true` makes the five hooks appear modified (` M .githooks/*`) as soon as `setup.sh` runs, and any artifact left in place appears as untracked (`?? AINF3190-<hook>.txt`) because the repository ships no `.gitignore`. A case that asserts a clean work tree must either restore the modes with `git checkout -- .githooks` and delete the artifacts first, or exclude both paths from its check.

#### 6.6.4.4 Performance Testing Requirements

There is no benchmark, no timing statement in any script and no threshold anywhere in the checkout. The measurements below were taken from outside the fixture and are stated as observations with the threshold a harness should enforce; none is enforced by the system.

| Quantity | Method | Observed | Recommended threshold |
|---|---|---|---|
| Capture pipeline cost | 200 sequential `env \| cut -d= -f1 \| sort` runs | 367 ms total, about 1.8 ms per run | Under 5 ms per dispatch |
| Dispatch round trip | Wall time of one `git status` that dispatches `fsmon` once | 9 ms | Under 25 ms for a read-only command |
| Evidence volume per clone | `wc -lc` over the full artifact set | 5 files, 50 lines, 674 bytes in a minimal environment | 5 files, under 4 KB each |
| Dispatch multiplicity | Count markers for one command | 1 to 9 depending on the command and index state | No threshold — assert presence, not count |

The dominant risk is not the fixture's own cost but the fsmonitor protocol gap: because `fsmon` writes no fsmonitor token, Git warns `warning: Empty last update token.` and falls back to a full index scan on every consultation, so the fixture makes large work trees slower rather than faster (6.5.3.2). A performance case should therefore measure a command both with provisioning and after teardown, and record the difference as the fixture's cost; a single absolute reading attributes Git's own index work to the fixture.

#### 6.6.4.5 Cross-Platform Testing Strategy

No browser matrix applies; the equivalent risk surface is the shell, the Git build, the coreutils and the filesystem, because every line of the fixture is a shell built-in or an external tool invoked by `/bin/sh`.

| Dimension | Values that matter | Effect on evidence | Verification approach |
|---|---|---|---|
| Shell | `/bin/sh` → dash 0.5.12 (observed); bash; POSIX-conforming busybox | `bash` adds `SHLVL` and `_` to the artifact; the format is unchanged | Run one hook under each shell and diff the identifier lists |
| Git build | Must support `core.hooksPath`, external `core.fsmonitor` and `reference-transaction`; 2.43.0 observed | A build lacking any of the three silently dispatches a subset of the five hooks | Read back both keys; require 5 of 5 artifacts after a full cycle |
| Coreutils | `env`, `cut`, `sort`, `basename`, `chmod` on `PATH` | A missing `basename` writes `/AINF3190-.txt` outside the repository and still exits 0 | Run one case with a reduced `PATH` (6.6.3.4) |
| Locale | `sort` runs with the caller's locale; only `C`, `C.utf8` and `POSIX` are installed here | Ordering observed was byte order (`HOME`, `LC_ALL`, `PATH`, `PROBE_Beta`, `PROBE_alpha`, `PWD`, `_ZED`) | Assert `sort -c` under the same locale the hook inherited |
| Filesystem | POSIX mode semantics and a writable top level; native Windows shells are out of scope | `chmod`-based activation and the shebang are both POSIX-only | Host must be Linux, macOS or another POSIX-like system |
| Privilege | `root` bypasses permission checks | A read-only top level does not fail the capture as root, so the fail-closed case must use the directory technique | Run the permission case as a non-root user |

The locale row is the subtle one. `sort` inside the hook inherits `LC_ALL`/`LANG` from the process that ran Git, and the pipeline never pins them, so the artifact's order is the caller's collation. A harness that re-sorts the file under a different locale can report `disorder` on a file the hook sorted correctly — observed on this host when a byte-ordered name list was checked while `PROBE_Beta` preceded `PROBE_alpha`. Assert `sort -c` under the same locale, or assert only that the line set matches the expected identifier set.

### 6.6.5 Test Automation

No test is automated today. The checkout contains no CI definition, no test runner, no assertion script and no reporting step, so this sub-section documents the automation that an adopting job must supply, together with what the fixture already does automatically and what it will never report.

#### 6.6.5.1 CI/CD Integration

No pipeline definition exists: there is no `.github/`, `.gitlab-ci.yml`, `.circleci/`, `Jenkinsfile` or `Makefile` anywhere in the seven fixture paths or in the 14-commit history. The obligations below are therefore inherited by any job that adopts the fixture, and each is traceable to a failure observed in the probe.

| Stage | Required action | Gate | Symptom if omitted |
|---|---|---|---|
| Checkout | Clone into a path that will not move for the life of the job, over a transport that preserves the committed execute bit | Path stability and file modes | `fatal: cannot exec '<old path>/.githooks/fsmon'` on every command, or every hook skipped with a `hint:` |
| Provision | `sh setup.sh` executed from the work-tree top level | Exit 0 | Exit 0 *and* broken configuration when run from a sub-directory |
| Verify activation | Read both keys back; `test -x` each of the five hooks | Key values and execute bits | Silent inert fixture: no markers, no artifacts, no hint |
| Exercise | Run the Git operations the job performs, capturing standard error | Markers present | Evidence collected without knowing which hook produced it |
| Collect | Copy the five artifacts and the captured stderr out of the clone | 5 of 5 artifacts for a full cycle | Each dispatch overwrites the previous one; late collection loses history |
| Clean | Delete `AINF3190-*.txt`; the hook modes need no restoration because 0755 is committed | Clean tree | Artifacts committed to history |

The provisioning and verification stages must be separate. `setup.sh` exits 0 in every failure mode observed — from a sub-directory, with `chmod` failing, with `git` missing from `PATH` — so the exit status carries no information about whether the fixture is provisioned; only the readback of `core.hooksPath`, `core.fsmonitor` and the five execute bits does.

#### 6.6.5.2 Automated Test Triggers

One trigger is automatic, and it belongs to Git rather than to the repository: every index refresh, reference update, checkout, commit and merge dispatches the corresponding hook. Everything else is manual.

| Trigger | What runs | Automated today |
|---|---|---|
| A Git command in a provisioned clone | The dispatched hook body | Yes — this is the fixture's mechanism, not a test |
| Clone or workspace relocation | Nothing; the clone stays inert until provisioned | No |
| Commit or pull request | No suite, no gate, no check | No |
| Schedule | Nothing; no workflow, no cron, no watcher | No |
| On demand | A reviewer reads the artifacts and the captured stderr | No — human judgement |

A harness built outside the repository would add two triggers of its own: run on every change to the six tracked scripts, because a one-character edit to a hook line changes every artifact; and run on every change to the job or image under measurement, because that is the variable the fixture exists to observe.

#### 6.6.5.3 Parallel Test Execution

Parallel execution is safe across clones and unsafe within one, and the reason is structural rather than incidental: each hook writes to one fixed filename at the work-tree top level, so two dispatches of the same hook in the same clone target the same path.

| Resource | Scope | Collision symptom |
|---|---|---|
| `AINF3190-<hook>.txt` (5 fixed names) | Per clone | Last write wins; the earlier content is destroyed, and no marker identifies which command wrote it |
| `core.fsmonitor` (absolute path) | Per clone's `.git/config` | A clone copied or moved keeps pointing at the old path, so all five dispatch points lose one |
| Hook file modes | Per clone | One worker's `chmod -x` fault injection silently disables that hook for every other worker |
| Captured standard error | Per command | Interleaved streams make dispatch order unreadable if two commands share one terminal |

Four concurrent `git status` runs in one clone were tested: they left a single well-formed `AINF3190-fsmon.txt` (7 lines, sorted, no `=`), because every dispatch wrote the same content. That result shows the *format* survives concurrency; it does not show the evidence is attributable, and it must not be read as permission to run cases in parallel within a clone. The rule is one clone per worker, with the artifact set collected before the clone is reused.

#### 6.6.5.4 Test Reporting Requirements

There is no reporter, no JUnit output, no log format and no summary artefact; the fixture's own output is a bare stderr line and a file list. A report that satisfies this specification must carry the fields below, because each is evidence that cannot be reconstructed afterwards.

| Field | Source | Why it must be recorded |
|---|---|---|
| Case identifier and result | Harness | Traceability to `TV-nn` in 6.6.9 |
| Provisioning readback | `git config --local --get` for both keys | Distinguishes a broken fixture from a failing assertion |
| Marker lines in order | Captured standard error of each command | The only evidence of dispatch order, and it is never persisted |
| Artifact inventory | Filenames, line counts and byte counts | Proves which entry points were reached and how wide the exposure was |
| Teardown confirmation | `git status --porcelain` after cleanup | Shows the run did not leave evidence behind for the next case |

The artifact contents themselves are the payload of the report: identifier lists are the measurement the fixture exists to produce, and they are safe to attach because values were discarded by `cut -d= -f1` (ADR-04). Their permissions are not safe by default — the file mode follows the umask, so `0644` under `umask 022` and `0600` under `umask 077` were both observed — and a report handler should treat the artifacts as readable by anyone who can read the clone.

#### 6.6.5.5 Failed Test Handling

Every failure mode this fixture can produce was exercised in the probe, and each maps to one classification and one action. A handler that conflates them will report a broken fixture as a legitimate measurement.

| Symptom | Classification | Action |
|---|---|---|
| No markers and no artifacts, and no hint | Fixture not provisioned | Run `sh setup.sh` from the top level, then re-read both keys and the execute bits |
| `hint: … ignored because it's not set as executable.` | Execute bit lost in a non-preserving transport | `chmod +x .githooks/*` or re-run `setup.sh`; the Git command itself succeeded |
| `fatal: cannot exec '<path>/.githooks/fsmon'` | Stale absolute path | Re-provision after the clone was moved or renamed |
| `cannot create … Is a directory`; `fatal: ref updates aborted by hook`; exit 128 | Capture target blocked, fail-closed entry point | Restore the target path; the ref update was rejected, so the operation must be repeated |
| `cannot create …` on a `post-*` hook with exit 0 | Capture lost, fail-open entry point | Treat the run as incomplete for that entry point; compare marker against artifact |
| `AINF3190 HOOK  ran` with an empty name, or `/AINF3190-.txt` at the filesystem root | `basename` or `git` missing from `PATH` | Fix the harness `PATH`; discard the out-of-tree file and delete it |
| Artifact contains a bare line that is not an identifier | Value contained a newline | Rebuild the capture environment with single-line values only (6.6.2.6) |

The last two rows are the cases a naive handler misreads as passes, because the Git command exits 0 in both. Failure classification must therefore key on artifacts, not on exit status.

#### 6.6.5.6 Flaky Test Management

The fixture is deterministic in its format and non-deterministic in its counts and contents, so flakiness is avoided by choosing assertions rather than by retrying cases.

| Non-determinism source | Symptom | Rule |
|---|---|---|
| Index refreshes per command | Marker count for the same command differs between runs (1/4/5/9 measured here versus 1/3/4/9 and 1/3/4/7 recorded elsewhere in this specification) | Assert artifact presence, never a marker count |
| Inherited environment | Identifier lists differ between hosts and between bash and dash (`SHLVL`, `_`) | Assert a required subset, or invariants only |
| Git's own injection | `GIT_EXEC_PATH`, `GIT_CONFIG_PARAMETERS`, `GIT_PREFIX` appear only in Git-dispatched runs | Never compare against the caller's environment |
| Locale | `sort` order follows the caller's collation | Assert `sort -c` under the same locale, or compare line sets |
| Artifact freshness | A second dispatch replaces the first snapshot | Collect artifacts immediately after the command under test |
| Expected warning | `warning: Empty last update token.` appears on every `fsmon` consultation | Treat as expected output, not as a failure |
| Privilege | Root bypasses the read-only top level, so a permission case can pass spuriously | Use the directory technique or run as a non-root user |

No quarantine mechanism, retry policy or flake tracker exists in the repository. The practical policy is to make a case incapable of flaking: assert invariants that hold regardless of environment (`grep -c '='` equals 0, `sort -c` succeeds, the five filenames exist after a full cycle), and record the variable values — marker count, identifier count, byte count — as observations in the report rather than as expectations.

### 6.6.6 Quality Metrics

The fixture defines no metric of its own, and the verification metrics that follow are targets for the harness described in 6.6.2. Each is stated so that it can be evaluated from the observable surface alone — configuration readback, artifact set, marker lines and exit status — because nothing in the repository measures anything.

#### 6.6.6.1 Code Coverage Targets

The code base has no branches at all: a grep for `if`, `then`, `else`, `elif`, `fi`, `while`, `for`, `case`, `esac`, `&&`, `||`, `test`, `exit` and `$?` across the six scripts returns nothing, so statement coverage and branch coverage are the same number and no instrumentation is needed to compute it.

| Coverage dimension | Target | Measurement |
|---|---|---|
| Statements | 13 of 13 — 3 in `setup.sh`, 2 in each of the five hooks | Statement enumeration; a run producing five artifacts and two key values has executed them |
| Hook entry points | 5 of 5 dispatched in a full cycle | Count of distinct `AINF3190-*.txt` files after checkout, commit and merge |
| Configuration keys | 2 of 2 written and read back | `git config --local --get core.hooksPath` and `--get core.fsmonitor` |
| Failure paths | 2 of 2 exercised — one fail-open, one fail-closed | Blocked-target fault injection on `post-commit` and on `reference-transaction` |
| Documentation contract | 1 of 1 — the readme's activation line names the command, the working directory and the target | Text match on `readme.md` line 5 (`TV-25`) |

Coverage below 13 of 13 is impossible to reach by running the fixture, because a full cycle executes every statement: the `chmod`, both `git config` writes, the `echo` and the pipeline in each hook. What a run can miss is *dispatch*, not statement coverage — an entry point that never fires leaves its two statements unexecuted — which is why the execute-bit check and the 5-of-5 artifact count carry the metric in practice.

#### 6.6.6.2 Test Success Rate Requirements

A case passes only when the fixture is proven provisioned and its invariants hold; success rate is therefore measured over valid runs, and a run that cannot show provisioning is discarded rather than counted as a failure.

| Criterion | Requirement | Basis |
|---|---|---|
| Provisioning validity | 100% of counted runs pass both key readbacks and the committed execute bit survived the clone | `setup.sh` exits 0 in every observed failure mode, so validity cannot come from its status |
| Invariant assertions | 100% pass — `grep -c '='` equals 0, `sort -c` succeeds, filenames match the hook set | These held in every artifact produced during this investigation |
| Coverage assertions | 5 of 5 artifacts after a checkout, commit and merge cycle | 5 of 5 observed after a full cycle in the probe |
| Documentation assertion | `readme.md` line 5 still matches the `sh setup.sh` command, the repository-root working directory and the `.githooks/` target | The line is the only documented link from the governance record to `F-001` |
| Tolerated variance | Marker counts, identifier counts and byte counts vary and are recorded, not asserted | 1/4/5/9 measured here; 1/3/4/9 and 1/3/4/7 recorded elsewhere in this specification |
| Retry policy | No retry for invariant failures; retry only after a provisioning fault is corrected | The failure modes in 6.6.5.5 are environmental and deterministic |

The practical threshold is 100% of invariant assertions on 100% of valid runs, with zero unexplained out-of-tree artifact: a file at `/AINF3190-*.txt` means the capture escaped the repository and the run's evidence is incomplete regardless of how many assertions passed.

#### 6.6.6.3 Performance Test Thresholds

No threshold exists in the checkout; the values below are recommendations derived from measurement, expressed so that a harness can enforce them without interpretation.

| Metric | Threshold | Observed | Action on breach |
|---|---|---|---|
| Capture pipeline per dispatch | Under 5 ms | About 1.8 ms (200 runs in 367 ms) | Investigate host load or an unusually wide environment |
| Read-only command round trip | Under 25 ms | 9 ms for one `git status` | Compare with the teardown baseline; the excess is the fixture's cost |
| Evidence per clone | 5 files, under 4 KB each | 5 files, 50 lines, 674 bytes total in a minimal environment | A larger set means an inherited environment is far wider than expected, or a target was redirected |
| Out-of-tree artifacts | Zero | Zero on a healthy run; produced when `--show-toplevel` fails | Treat as a defect in the run, not a performance reading |

The comparison baseline matters more than the absolute numbers: measure the same command after teardown (`core.hooksPath` and `core.fsmonitor` unset) and subtract, because `fsmon`'s empty token stream costs a full index scan that grows with work-tree size and would otherwise be attributed to the capture pipeline.

#### 6.6.6.4 Quality Gates

Six gates cover everything that can be checked automatically. Only the first is cheap enough to be a pre-commit check; the rest belong in the adopting job described in 6.6.5.1.

| Gate | Condition | Blocks |
|---|---|---|
| `QG-01` Syntax | `sh -n` and `bash -n` pass on all six scripts | Any edit to a hook or to `setup.sh` — 6 of 6 pass today |
| `QG-02` Provisioning | Both keys read back and all five hooks are executable, which the index mode already guarantees | Any evidence run; a failure here makes every later result meaningless |
| `QG-03` Coverage | 5 of 5 distinct artifacts after a full branch/commit/merge cycle | Release of an evidence package |
| `QG-04` Masking | `grep -c '='` equals 0 in every artifact, and line count equals identifier count | Sharing artifacts with a security reviewer |
| `QG-05` Hygiene | No `AINF3190-*.txt` staged or committed; no `/AINF3190-*.txt` present | Any commit in a provisioned clone |
| `QG-06` Fault behaviour | Fail-open and fail-closed cases reproduce their documented symptoms | A change to the hooks, since a single line decides which Git operations can be blocked |

`QG-05` is the gate with no repository support: there is no `.gitignore` and no pre-commit guard, so an artifact left in the tree is one `git add -A` away from entering history, where identifier lists persist past any later cleanup.

#### 6.6.6.5 Documentation Requirements

The repository carries no documentation of its verification: no `docs/` directory — the only documentation is the two prose records under `blitzy/documentation/` — no `CONTRIBUTING`, no changelog, no version number and no test plan. `readme.md` is five lines, 218 bytes, and states purpose, restriction and the one-time activation step. The requirements below are what a verification record must contain to be usable by the next reviewer.

| Record | Required content | Status in repository |
|---|---|---|
| Scope statement | Purpose and use restriction of the fixture | Present — `readme.md` lines 3–4 |
| Activation instruction | The provisioning command, its required working directory and its target directory, kept consistent with `setup.sh` lines 2–4 | Present — `readme.md` line 5; asserted by `TV-25`, executed and validated by nothing |
| Environment record | Shell, Git build, coreutils version, umask, locale, privilege level | Absent — must be recorded per run |
| Evidence package | The five artifacts plus captured standard error, in dispatch order | Absent — produced per run, then overwritten |
| Result record | Case identifiers, pass/fail, observed counts and byte sizes | Absent — no reporter exists (6.6.5.4) |
| Known limitations | fsmonitor protocol gap, out-of-tree write path, no cleanup, multi-line value leak, fail-open captures | Absent — recorded in this specification instead |

Three of those limitations are the ones a reviewer must know before trusting any result: a `post-*` capture can fail while the Git command succeeds, an artifact name can lose its hook identity when `basename` is unavailable, and an environment value containing a newline leaves a fragment of the value in the artifact. Documenting them beside the evidence is the difference between a measurement and a guess.

### 6.6.7 Required Diagrams: Execution Flow, Environment Architecture and Data Flow

The three figures below describe the verification a harness must perform, drawn from the mechanics observed in the probe clone rather than from a designed pipeline. Figure 6.6-1 is the order of operations and where each gate can stop a run; Figure 6.6-2 is the tiers involved and which of them exist; Figure 6.6-3 is the path a single environment identifier takes from the caller to a report.

**Figure 6.6-1 — Test execution flow: provisioning is the first gate and every later gate reads evidence, not exit status.**

```mermaid
flowchart TD
    subgraph Isolation["Isolation and provisioning"]
        Clone["Clone into a scratch path<br/>one clone per case"]
        Sanitize["Build sanitized environment<br/>env -i plus named probe variables"]
        Provision["Run sh setup.sh from the work-tree top level"]
        ReadbackCheck{"Both keys read back and<br/>all five hooks executable?"}
        ProvisionFault["Classify as provisioning fault<br/>correct, discard run, re-provision"]
    end

    subgraph Gates["Verification gates"]
        SyntaxGate["QG-01 syntax gate<br/>sh -n and bash -n on six scripts"]
        RunCycle["Run checkout, commit and merge<br/>with standard error captured"]
        CoverageCheck{"QG-03: five distinct<br/>artifacts present?"}
    end

    subgraph Evidence["Assertions on evidence"]
        MaskCheck{"QG-04: zero equals signs<br/>and line count equals identifier count?"}
        OrderCheck{"sort -c succeeds under<br/>the inherited locale?"}
        SymptomClass["Classify symptom per 6.6.5.5<br/>fail-open, fail-closed, capture lost"]
    end

    subgraph Closing["Record and clean"]
        PassRecord["Record PASS with artifact inventory<br/>and captured stderr"]
        Teardown["Unset both keys, delete artifacts,<br/>restore hook modes"]
        Emit["Emit report: case ids, observed counts,<br/>byte sizes, environment record"]
    end

    Clone --> Sanitize
    Sanitize --> Provision
    Provision --> ReadbackCheck
    ReadbackCheck -->|"no"| ProvisionFault
    ProvisionFault --> Provision
    ReadbackCheck -->|"yes"| SyntaxGate
    SyntaxGate --> RunCycle
    RunCycle --> CoverageCheck
    CoverageCheck -->|"no"| SymptomClass
    CoverageCheck -->|"yes"| MaskCheck
    MaskCheck -->|"no"| SymptomClass
    MaskCheck -->|"yes"| OrderCheck
    OrderCheck -->|"no"| SymptomClass
    OrderCheck -->|"yes"| PassRecord
    PassRecord --> Teardown
    SymptomClass --> Emit
    Teardown --> Emit
```

Two properties of this flow are not negotiable. The provisioning gate precedes everything, because `setup.sh` returns 0 in every failure mode observed — from a sub-directory, with `chmod` failing, with `git` missing — so an exit-status check would pass a fixture that dispatches nothing. And no gate after `CoverageCheck` inspects a Git exit status: the fail-open entry points return 0 even when their capture fails, so a run is judged on artifacts and markers alone.

**Figure 6.6-2 — Test environment architecture: five tiers, three of which must be supplied by the adopting job.**

```mermaid
flowchart TB
    subgraph HostTier["Host tier - present"]
        ShellDash["/bin/sh as dash 0.5.12"]
        ShellBash["bash - portability comparison"]
        GitBin["git 2.43.0"]
        Coreutils["coreutils 9.4<br/>env cut sort basename chmod grep wc"]
        PyHarness["python3 - optional harness language"]
    end

    subgraph IsoTier["Isolation tier - supplied per case by the harness"]
        ScratchClone["Scratch clone, one per case"]
        CleanEnv["Sanitized environment<br/>single-line values only"]
        ArtifactSet["Per-case artifact set<br/>deleted before and after"]
    end

    subgraph FixtureTier["Fixture under test - committed to the repository"]
        SetupScript["setup.sh - four lines"]
        ConfigKeys["core.hooksPath and core.fsmonitor"]
        HookScripts["Five hook scripts, 148 bytes each"]
    end

    subgraph ObserveTier["Observable surface - what assertions read"]
        StderrMarkers["Stderr markers in dispatch order"]
        ArtifactFiles["AINF3190-hook.txt at work-tree top level"]
        ConfigReadback["Configuration readback"]
        ExitStatus["Exit status of the Git command"]
    end

    subgraph AbsentTier["Absent tiers - confirmed missing"]
        NoCI["No CI definition or pipeline"]
        NoFramework["No bats, shunit2, shellcheck or make"]
        NoCoverage["No coverage or instrumentation tool"]
        NoReporter["No reporter, no dashboard, no tracker"]
    end

    ShellDash --> SetupScript
    GitBin --> HookScripts
    Coreutils --> HookScripts
    ScratchClone --> SetupScript
    CleanEnv --> HookScripts
    SetupScript --> ConfigKeys
    ConfigKeys --> HookScripts
    HookScripts --> StderrMarkers
    HookScripts --> ArtifactFiles
    SetupScript --> ConfigReadback
    StderrMarkers --> ArtifactSet
    ArtifactFiles --> ArtifactSet
    NoCI -.->|"not implemented"| ScratchClone
    NoFramework -.->|"not implemented"| ShellBash
    NoCoverage -.->|"not implemented"| PyHarness
    NoReporter -.->|"not implemented"| ExitStatus
```

| Tier | Contents | Must be supplied by | Evidence of absence or presence |
|---|---|---|---|
| Host | Shell, Git, coreutils, optional python3 | The adopting job | Versions verified in 3.7 and re-observed here |
| Isolation | Scratch clone, sanitized environment, per-case artifact set | The harness | No test directory or fixture file exists in the checkout |
| Fixture | `setup.sh`, two configuration keys, five hooks | The repository | Seven tracked files, 19 lines, 858 bytes |
| Observable | Markers, artifacts, configuration, exit status | The fixture at run time | Produced on every dispatch; nothing retains them |
| Absent | CI, framework, coverage tooling, reporter | Nobody today | Keyword sweep of all seven files; no dotfile besides `.githooks` |

The separation between the isolation and fixture tiers is what makes the results comparable: the fixture writes whatever environment it inherits, so the only way two runs can be compared is for the harness to construct the environment explicitly rather than accept the job's.

**Figure 6.6-3 — Test data flow: one identifier per variable through four transformations, with the two escape paths branch-marked.**

```mermaid
flowchart LR
    subgraph Input["Input stage"]
        CallerEnv["Caller environment<br/>plus Git-injected GIT_EXEC_PATH,<br/>GIT_CONFIG_PARAMETERS, GIT_PREFIX"]
        ProbeVars["Harness probe variables<br/>single-line values only"]
    end

    subgraph Transform["Transform stage - hook line 3"]
        EnvBuiltin["env builtin<br/>NAME equals VALUE per line"]
        CutField["cut -d= -f1<br/>drops every value"]
        SortStage["sort under inherited locale"]
    end

    subgraph Destination["Destination stage"]
        ToplevelResolved{"git rev-parse --show-toplevel<br/>resolves?"}
        InTreeFile["AINF3190-basename.txt<br/>at work-tree top level"]
        OutOfTree["/AINF3190-.txt<br/>filesystem root, empty name"]
    end

    subgraph Assert["Assertion stage"]
        MaskAssert["grep -c equals 0<br/>and line count equals identifier count"]
        OrderAssert["sort -c under the same locale"]
        NameAssert["filename equals the hook set"]
        ReportCollect["Report: inventory, counts,<br/>captured stderr"]
    end

    CallerEnv --> EnvBuiltin
    ProbeVars --> EnvBuiltin
    EnvBuiltin --> CutField
    CutField --> SortStage
    SortStage --> ToplevelResolved
    ToplevelResolved -->|"yes"| InTreeFile
    ToplevelResolved -->|"no"| OutOfTree
    InTreeFile --> MaskAssert
    MaskAssert --> OrderAssert
    OrderAssert --> NameAssert
    NameAssert --> ReportCollect
    OutOfTree -->|"flag as capture escape"| ReportCollect
```

| Stage | Transformation | What an assertion can rely on |
|---|---|---|
| Input | Git augments the caller's environment with three of its own variables | The artifact is a superset of the caller's names, never equal to it |
| Transform | `cut -d= -f1` removes every value; `sort` orders the remaining names | No `=` in the file; order follows the caller's locale, not a fixed collation |
| Destination | The path is composed from `$(git rev-parse --show-toplevel)` and `$(basename "$0")` | A file inside the tree proves both substitutions succeeded; a root-level file proves one did not |
| Assertion | Invariants checked against the file set and contents | Presence, masking, order and naming are assertable; identifier counts are observations |

The escape path is the branch to instrument deliberately, since it is the one failure that produces no symptom in the Git command: when either substitution fails, the hook still exits 0, so only the absence of an expected filename plus the presence of `/AINF3190-.txt` distinguishes a shipped measurement from a lost one.

### 6.6.8 Security Testing Requirements

The fixture's security surface is narrow and entirely its own output: it reads the environment and writes identifier names to a file. There is no authentication, no authorization, no session, no input parser, no network call and no credential handling — the hooks invoke only `env`, `cut`, `sort`, `basename` and `git rev-parse`, and the observed `.git/config` has `credential.helper` empty and `credential.interactive=false`, so nothing can prompt for a secret. Security testing therefore concentrates on one question: can the evidence leak more than an identifier name, and can it escape the repository?

| ID | Security requirement | Verification method | Result observed |
|---|---|---|---|
| `SEC-01` | No value content is retained for a single-line variable | `grep -c '='` equals 0 in every artifact | Held in all five artifacts, including a value containing `=` (`PROBE_EQ=a=b` produced the single line `PROBE_EQ`) |
| `SEC-02` | A multi-line value must not leak its continuation lines | Artifact line count equals the number of variables the hook saw | **Fails**: with `PROBE_MULTI=$'alpha\nbeta'` the artifact gained a bare `beta` line while `grep -c '='` still returned 0 |
| `SEC-03` | Evidence is not world-readable unless intended | `ls -l` on the artifact against the process umask | Mode `0644` under `umask 022`, `0600` under `umask 077` — the default exposes the identifier list |
| `SEC-04` | Evidence never enters repository history | `git diff --cached --name-only` before commit | No `.gitignore` and no guard; artifacts appear as untracked `?? AINF3190-<hook>.txt` and one `git add -A` stages them |
| `SEC-05` | Evidence never escapes the repository | Presence of `/AINF3190-*.txt` at the filesystem root | Produced when `--show-toplevel` or `basename` fails; a 0-byte `/AINF3190-.txt` and a 14-byte `/AINF3190-.txt` were both observed |
| `SEC-06` | Hook identity cannot be silently lost | Artifact filename matches `^AINF3190-.+\.txt$` and the marker name is non-empty | Fails with a reduced `PATH`: marker becomes `AINF3190 HOOK  ran` and the file `/AINF3190-.txt` |
| `SEC-07` | The capture writes only to its declared target | Static inspection for any other write or network call | Held: one redirection, one `echo` to descriptor 2, no other output statement |
| `SEC-08` | Security cases run with realistic privileges | Harness privilege check | Root bypasses mode 0555, so a read-only top level does not fail the capture; permission cases must run unprivileged |

`SEC-02` is the finding that matters most to a security reviewer, because the masking rule (ADR-04) is the reason the artifacts can be shared at all. `cut -d= -f1` strips everything from the first `=` to end of line, so a single-line value is removed completely; a value containing a newline, however, spans several lines of `env` output and each continuation line has no `=`, so `cut -f1` passes it through verbatim. Any environment variable that carries embedded newlines — a certificate, a key blob, a multi-line JSON document or a formatted message — contributes those continuation lines to the artifact. The masking guarantee therefore holds for the values the probe delivered (all single-line) but is not a property of the pipeline; it is a property of the environment being measured.

| Threat | Test that detects it | Handling |
|---|---|---|
| Value disclosure | `SEC-01` plus the line-count assertion of `SEC-02` | Treat a line that is not a valid identifier as a disclosure and delete the artifact |
| Enumeration of the platform | `SEC-04` staging check | Identifier names alone reveal tooling and infrastructure even without values, so artifacts stay out of history |
| Evidence outside the repository | `SEC-05` root sweep; `SEC-06` name check | Delete out-of-tree files and fix `PATH` before re-running |
| Excessive file permissions | `SEC-03` umask comparison | Run the harness under `umask 077`, or restrict read access to the clone |
| False assurance from a fail-open capture | `SEC-07` artifact-presence assertion | A `post-*` hook exits 0 even when its capture fails, so presence must be asserted, not assumed |

Two boundaries limit these requirements. The fixture cannot protect anything the *job* leaks independently: the identifier names it records describe the environment that ran Git, and if that environment is itself sensitive the artifact inherits that sensitivity. And nothing here covers the CI system, image or Git host that runs the fixture — their credential handling, log retention and artifact storage are outside the seven tracked files.

### 6.6.9 Test Requirements Matrix and Strategy Matrices

The twenty-five verification cases below are the complete testable set for this repository; the identifiers `TV-01` through `TV-25` are the ones referenced in 6.6.2.5, 6.6.5.4 and 6.6.6.4. All twenty-five are scriptable with the tools in 6.6.2.1, and none is currently implemented anywhere.

#### 6.6.9.1 Unit Test Requirements

Ten cases cover the six scripts and the readme without Git in the loop wherever possible.

| ID | Verification target | Method | Pass criterion |
|---|---|---|---|
| `TV-01` | Syntax under the POSIX interpreter | `sh -n` on `setup.sh` and the five hooks | Six of six exit 0 |
| `TV-02` | Syntax portability | `bash -n` on the same six | Six of six exit 0 |
| `TV-03` | `U-01` executable bit | `git ls-files -s .githooks` at clone time, then run `sh setup.sh` from the top level and re-check with `stat -c %a` | Index mode 100755 for all five files, work-tree mode 755 unchanged by the run, and `git status --porcelain` empty |
| `TV-04` | `U-02`, `U-03` configuration | `git config --local --get` on both keys | `.githooks`, and an absolute path ending `/.githooks/fsmon` |
| `TV-05` | `U-05` masking | `grep -c '='` and `wc -l` on each artifact | Zero `=` characters and line count equals identifier count |
| `TV-06` | `U-05` ordering | `sort -c` under the inherited locale | Exit 0 for every artifact |
| `TV-07` | `U-06` attribution | Copy a hook to a new name, invoke it directly | Artifact named after the copy, not after the hook role |
| `TV-08` | `U-04` descriptor discipline | Invoke `fsmon` with stdout and stderr captured separately | 0 bytes on stdout; marker on stderr |
| `TV-09` | `U-04` marker format | Pattern match each dispatch line | Matches `AINF3190 HOOK <name> ran` with a non-empty name |
| `TV-25` | `U-10` documentation contract | Text match on `readme.md` line 5 | The line names `sh setup.sh`, the repository root as working directory and `.githooks/` as target, and stays consistent with `setup.sh` lines 2–4 |

#### 6.6.9.2 Integration Test Requirements

Eight cases exercise the Git and filesystem contracts; each needs a provisioned clone.

| ID | Verification target | Method | Pass criterion |
|---|---|---|---|
| `TV-10` | `I-01` hook-path resolution | `git status` with the key set, then with it unset | Markers in the first case, none in the second |
| `TV-11` | `I-02` external fsmonitor | Read-only `git status` on a clean index | `AINF3190-fsmon.txt` created although no state changed |
| `TV-12` | `I-03` reference-transaction | `git checkout -b <name>` with stderr captured | Two markers for that hook, one artifact |
| `TV-13` | `I-04` notification dispatch | `git commit`; then `git merge --no-ff` of a divergent branch | `post-commit` and `post-merge` artifacts present |
| `TV-14` | `I-05` environment injection | Dispatch one hook under `env -i` with three named variables | Artifact is a superset containing `GIT_EXEC_PATH` and `GIT_PREFIX` |
| `TV-15` | `I-03` freshness and overwrite | Dispatch the same hook twice, one second apart | One file, same line count, newer modification time |
| `TV-16` | `SEC-03` artifact permissions | Dispatch under `umask 022` and again under `umask 077` | Modes `0644` and `0600` respectively |
| `TV-17` | `I-06` teardown neutrality | Unset both keys, then `git status` | Zero markers, zero artifacts |

#### 6.6.9.3 End-to-End Test Requirements

Seven cases run real Git commands and assert what a reviewer would look at. Each maps to a scenario in 6.6.4.1.

| ID | Scenario | Method | Pass criterion |
|---|---|---|---|
| `TV-18` | `ES-01` unprovisioned clone | `git status` in a fresh clone | Zero markers, zero artifacts, no `hint:` line, hooks executable at rest |
| `TV-19` | `ES-07` full-cycle coverage | Branch checkout, two commits, `--no-ff` merge | Five distinct artifacts, 5 of 5 |
| `TV-20` | `ES-09` fail-open capture | Directory in place of `AINF3190-post-commit.txt`, then commit | Commit exits 0, `cannot create` on stderr, no artifact |
| `TV-21` | `ES-09` fail-closed capture | Directory in place of `AINF3190-reference-transaction.txt`, then commit | `fatal: ref updates aborted by hook` and exit 128 |
| `TV-22` | `ES-08` execute bit lost | Clear the execute bit on one hook, then commit | `hint:` line, commit exits 0, that artifact absent until `setup.sh` line 2 restores the mode |
| `TV-23` | `ES-02` positional provisioning | `sh ../setup.sh` from a sub-directory, then `git status` | `chmod: cannot access`, broken `core.fsmonitor`, `fatal: cannot exec`, hooks otherwise still executable |
| `TV-24` | `SEC-05`, `SEC-06` PATH degradation | `PATH` without `basename` and `git`, invoke one hook | Empty-name marker and `/AINF3190-.txt`; artifact absent from the tree |

#### 6.6.9.4 Feature Traceability and Automation Maturity

Every feature in section 2 has at least one case; `F-006`'s restriction is declared in prose and enforced by nothing, and its activation instruction is covered only by a text assertion.

| Feature | Verification cases | Automation status |
|---|---|---|
| `F-001` Tracked Hook Activation and Provisioning | `TV-03`, `TV-04`, `TV-10`, `TV-23` | Scriptable, not implemented |
| `F-002` Hook Dispatch Diagnostics | `TV-08`, `TV-09`, `TV-11`, `TV-12`, `TV-13` | Scriptable, not implemented |
| `F-003` Environment Identifier Capture | `TV-05`, `TV-06`, `TV-14`, `TV-16` | Scriptable, not implemented |
| `F-004` Hook-Attributed Evidence Placement | `TV-07`, `TV-15`, `TV-19`, `TV-24` | Scriptable, not implemented |
| `F-005` Non-Intrusive Git Operation | `TV-20`, `TV-21`, `TV-22` | Scriptable, not implemented |
| `F-006` Fixture Intent and Use Restriction | `TV-25` — static text assertion on `readme.md` line 5 | Scriptable for the activation instruction; the use restriction stays unverifiable at run time |

| Discipline | Current state | Nearest substitute |
|---|---|---|
| Unit framework | Absent | `sh -n`, `bash -n`, `git hook run <name>`, direct invocation |
| Integration harness | Absent | Provisioned scratch clone plus `git config --get` and text assertions |
| End-to-end automation | Absent | Manual Git commands with stderr captured to a file |
| CI pipeline | Absent | Obligations an adopting job inherits (6.6.5.1) |
| Coverage tooling | Absent | Statement enumeration: 13 statements, no branches |
| Reporting | Absent | Captured stderr plus an artifact inventory |
| Test data fixtures | Absent | Generated per case under `env -i` with single-line values |
| Security scanning | Absent | The `SEC-*` invariant greps in 6.6.8 |

### 6.6.10 Test Environment Specifications and Resource Requirements

The environment needed to verify this fixture is the environment needed to run it, plus an isolated scratch path. The values below are the ones verified on the host used throughout this specification (3.7) and re-observed for this section.

| Prerequisite | Requirement | Verified value | Failure symptom if unmet |
|---|---|---|---|
| Shell | A POSIX `/bin/sh` implementing the constructs used by the six scripts | dash 0.5.12 as `/bin/sh`; bash also present | `sh -n` failure, or a hook that aborts at the first unsupported construct |
| Git | A build with `core.hooksPath`, an external `core.fsmonitor` and `reference-transaction` | 2.43.0 | A silent subset of the five probes, or none |
| Coreutils | `env`, `cut`, `sort`, `basename`, `chmod`, `grep`, `wc`, `ls`, `stat` on `PATH` | GNU coreutils 9.4 | Capture degradation; a missing `basename` writes `/AINF3190-.txt` and still exits 0 |
| Filesystem | A POSIX work tree whose top level and `.git/config` are writable; mode semantics honoured | Linux, `core.filemode = true` | No artifacts, or provisioning that reports success without taking effect |
| Privilege | Unprivileged user for the permission cases | Probe ran as `root`, which bypasses mode 0555 | A read-only-top-level case passes without testing anything |
| umask | Known and recorded per run | `022` observed, producing `0644` artifacts | Evidence more or less readable than assumed |
| Locale | Known and recorded per run | Only `C`, `C.utf8` and `POSIX` installed | `sort -c` assertions disagree with the hook's own ordering |
| Network, container, package installation | Not required | None used | Not applicable — the fixture installs nothing |

Resource requirements are negligible, which is itself a design property worth recording: a full case — clone, provision, three commits, a merge, assertions and teardown — completed in 257 ms and occupied 584 KB.

| Resource | Requirement | Observed | Note |
|---|---|---|---|
| Wall clock per case | Under 2 s | 257 ms for a complete end-to-end case | Dominated by the clone, not by the fixture |
| Wall clock for the suite | Under 60 s serial | About 7 s at 24 cases × 0.26 s | Only the provisioning and evidence cases need a fresh clone |
| Disk per worker | Under 1 MB | 584 KB per case clone; 674 bytes of artifacts | Clones must be deleted, since nothing cleans them up |
| CPU | Negligible; no busy waiting | Capture pipeline about 1.8 ms per dispatch | The dominant cost is Git's full index scan caused by the empty fsmon token, not the fixture |
| Parallel workers | One clone per worker | Four concurrent `git status` runs left one well-formed artifact | Parallelism across clones only (6.6.5.3) |
| Processes retained after a run | None | Every script is a short-lived `/bin/sh` child | Nothing to stop, drain or reap |

Three environment specifications decide whether a result is comparable at all, and each belongs in the run record beside the evidence: the umask, because it sets the artifact mode; the locale, because `sort` order follows it; and the privilege level, because `root` defeats permission-based fault injection. The remaining variables — shell, Git build, coreutils version and `core.filemode` — decide whether the fixture works at all, and together with the four above they form the environment record that 6.6.6.5 requires.

One specification is absolute regardless of host choices: the probe clone must live at a path that does not change for the life of the case. `setup.sh` stores `$(pwd)`-derived absolute paths in `core.fsmonitor`, so a workspace that the CI system relocates between stages loses all five dispatch points to `fatal: cannot exec` even though the clone itself is intact.

### 6.6.11 References

**Repository files and folders**

- `setup.sh` — the four-line provisioning bootstrap whose statements are units `U-01` to `U-03`; establishes the `chmod +x .githooks/*` execute-bit confirmation, the `core.hooksPath` write, the `$(pwd)`-derived `core.fsmonitor` write, and the absence of any error handling that would let its exit status prove success.
- `readme.md` — five lines, 218 bytes: the purpose and use restriction ("QA test repo for AINF-3190 … Do not use for anything else"), which bounds the testing scope to a QA fixture and explains why any harness belongs outside the repository, plus the activation instruction on line 5 that `TV-25` asserts; it is also the only occurrence of test vocabulary in the whole checkout.
- `.githooks/` — the only directory of executable content; holds the five probes, committed at index mode 100755, that every end-to-end case exercises.
- `.githooks/fsmon` — the entry point Git executes on nearly every command; establishes the empty-token protocol gap and the `warning: Empty last update token.` that a harness must treat as expected output, and its zero-byte stdout is the basis of `TV-08`.
- `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge` — the fail-open entry points; a blocked capture here leaves exit status 0, which is the reason assertions read artifacts rather than exit codes.
- `.githooks/reference-transaction` — the only fail-closed entry point; a blocked capture produces `fatal: ref updates aborted by hook` and exit 128, the single blocking fault case in the suite.
- `.git/config` — clone-local state read by every gate: `core.hooksPath` and `core.fsmonitor` readback, `core.filemode = true` (which now produces no status noise at all, since the hook modes are committed), and the empty `credential.helper` with `credential.interactive=false` behind the statement that no hook can prompt for a secret.
- `.git/hooks/` — contains only inactive `*.sample` files, confirming that no hook fires by the conventional mechanism and that dispatch depends entirely on provisioning.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked prose records that complete the nine-path census; they contain no harness and are read by no test.

**Measurements taken for this section**

- Throwaway probe clone (`/tmp/tprobe`) of this repository, provisioned with `sh setup.sh` from the top level and driven with a sanitized environment (`env -i PATH=/usr/bin:/bin HOME=… PROBE_ALPHA=one PROBE_BETA=two`), so no host environment reached any artifact: exit 0, five hooks still 0755, `core.hooksPath=.githooks`, `core.fsmonitor=<clone>/.githooks/fsmon`, and an unmodified tracked tree.
- Dispatch counts from that probe: `git status` 1 marker, `git checkout -b` 4, `git commit` 5, `git merge --no-ff` 9 — recorded alongside 6.5.2.1's 1/3/4/9 and 5.4.6's 1/3/4/7 because the count varies with index state.
- Coverage and invariants: 5 of 5 distinct artifacts after a branch/commit/merge cycle, 50 lines and 674 bytes in total; `grep -c '='` 0 and `sort -c` succeeding in every artifact.
- Fault injection: a hook whose execute bit had been cleared (`hint:` line, exit 0); directory at the artifact path (`cannot create … Is a directory`, exit 0 for `post-commit`, exit 128 with `fatal: ref updates aborted by hook` for `reference-transaction`); `sh ../setup.sh` from a sub-directory (exit 0, `chmod: cannot access`, broken `core.fsmonitor`, `fatal: cannot exec` on every command while the other four hooks kept working); `setup.sh` outside a Git repository (exit 128); bare repository (`--show-toplevel` empty, exit 128, target collapsing to `/AINF3190-fsmon.txt`); `PATH` without `basename` (marker `AINF3190 HOOK  ran`, artifact written as `/AINF3190-.txt` at the filesystem root, hook exit 0). All root-level files created during these probes were deleted afterwards.
- Data-format limits: a single-line value containing `=` is masked correctly; a multi-line value (`PROBE_MULTI=$'alpha\nbeta'`) left the line `beta` in the artifact while `grep -c '='` still returned 0; artifact mode 0644 under `umask 022` and 0600 under `umask 077`.
- Toolchain and timing: `sh -n` and `bash -n` pass on all six scripts; 200 capture-pipeline runs took 367 ms (about 1.8 ms each); one `git status` round trip took 9 ms; a complete end-to-end case (clone, provision, three commits, merge, assertions, teardown) took 257 ms in a 584 KB clone; only `C`, `C.utf8` and `POSIX` locales are installed.
- Exhaustive text sweep of the seven fixture paths for `test`, `spec`, `assert`, `expect`, `bats`, `shunit`, `shellcheck`, `pytest`, `junit`, `ci`, `pipeline`, `workflow`, `coverage`, `lint`, `makefile` — two hits, both the phrase "test repo" in `readme.md`; a sweep for `if`, `then`, `else`, `while`, `for`, `case`, `&&`, `||`, `test`, `exit`, `$?` across the six scripts — no hits, confirming that statement and branch coverage are the same measurement.
- `find` over the work tree and presence checks for `.gitignore`, `.github/`, `.gitlab-ci.yml`, `.circleci/`, `Jenkinsfile`, `Makefile`, `Dockerfile`, `package.json`, `tests/` — none present; `git ls-files` reports nine tracked paths.

**Technical specification sections referenced**

- 2.13 Requirement Priority, Complexity and Verification Conventions — the four verification classes reused verbatim in 6.6.1 and the per-requirement verification methods expressed as `TV-01`–`TV-25`.
- 1.3 Scope — the exclusion of automated verification, the documented absence of a test runner, and the statement that a verifier would live outside this repository.
- 3.7 Development & Deployment — verified host versions (dash 0.5.12, Git 2.43.0, coreutils 9.4), the build-free provisioning sequence, and the failure-mode table that 6.6.5.5 extends.
- 5.4 Cross-Cutting Concerns — error-handling and performance observations, including the 1/3/4/7 marker counts reconciled in 6.6.4.1.
- 6.5 Monitoring and Observability — the signal inventory, the measured artifact sizes (22–25 identifiers, 286–353 bytes) and the alert thresholds that the gates in 6.6.6.4 mirror.
- 6.4 Security Architecture — the masking rule (ADR-04) and the accidental-commit exposure that `SEC-04` and `QG-05` test.

No external web source was consulted; every statement rests on the repository files listed above and on observations made directly against this checkout and throwaway clones of it.

# 7. User Interface Design

## 7.1 No User Interface Required

**No user interface required.**

The repository defines no graphical, web, mobile or interactive terminal user interface. It tracks nine paths: the seven fixture paths — a four-line POSIX shell bootstrap (`setup.sh`), five byte-identical hook scripts in `.githooks/`, and a five-line `readme.md` — plus two Markdown prose records under `blitzy/documentation/`. No file in the work tree, or in the 14-commit history across every ref, is a stylesheet, client script, view template, icon, image or static asset, and no code renders any of the three Markdown documents; no process in the repository listens on a socket or answers a request. The extension census of the entire tree is five extensionless files, three `.md` files and one `.sh` file, so the only markup in the checkout is prose that nothing parses. A case-insensitive search of the seven fixture paths for `html`, `css`, `javascript`, `jsx`, `tsx`, `vue`, `svelte`, `react`, `tailwind`, `electron`, `component`, `screen`, `view`, `browser`, `dom`, `frontend`, `dashboard`, `form`, `render`, `stylesheet`, `localhost`, `listen`, `port` and `http` returns no match; the two documentation records are outside that sweep because they discuss such concepts in prose while containing no interface asset. `.git/hooks` holds only Git's fourteen inactive `*.sample` templates, which are not project assets.

### 7.1.1 Prompt Dimensions and Their Verdict

| Interface dimension | Verdict | Evidence |
|---|---|---|
| Core UI technologies | None | No front-end framework, stylesheet language, templating engine, client runtime or build toolchain exists; the stack is `/bin/sh`, Git and GNU coreutils only (3.1), and the only non-script files are the three Markdown documents, none of which is rendered |
| UI use cases | None | Every capability is exercised from a shell: provisioning via `sh setup.sh`, and observation via Git commands. The four workflows in 1.3.1 — provision a clone, collect evidence, repeat or compare, re-provision — are all terminal operations |
| UI / backend interaction boundaries | None — there is no backend | 1.2.1 records exactly four integration surfaces: repository-local Git configuration, Git hook dispatch, the read-only process environment, and `AINF3190-*.txt` files in the working copy. No fixture path performs a network request, opens a socket or contacts a service (3.5, 6.3) |
| UI schemas | None — no view model, form contract or client payload | The nearest thing to a data contract is the artefact format itself: sorted environment-variable names, one per LF-terminated line, no header, no values, no markup (2.4, 6.2) |
| Screens required | Zero | The repository contains no page, panel, dialog or console screen definition; a user's "view" is whatever text their shell and editor already render |
| User interactions | Typing shell commands and reading plain text | The only feedback authored by this repository is one marker line per dispatch on standard error, plus the artefacts a person opens with `cat`, an editor or `diff` |
| Visual design considerations | None | No palette, typography, spacing, iconography, layout, responsive breakpoint, localisation or accessibility surface exists. The only presentational decisions in the codebase are `sort` ordering artefact lines for comparability, LF-terminated plain-text lines, and pinning the dispatch marker to file descriptor 2 so narration never contaminates a data channel |

### 7.1.2 The Interaction Surface That Does Exist

The fixture is observed, not operated. Its human-facing output is a single line of standard-error text naming the hook Git just dispatched — the second line of every hook body — followed by the identifier list the hook wrote to disk. Verified in a throwaway clone provisioned with `sh setup.sh`, a commit renders exactly this on the terminal:

```text
AINF3190 HOOK fsmon ran
warning: Empty last update token.
AINF3190 HOOK reference-transaction ran
AINF3190 HOOK reference-transaction ran
AINF3190 HOOK post-commit ran
```

The accompanying artefacts (`AINF3190-fsmon.txt` 286 B, `AINF3190-post-commit.txt` 328 B, `AINF3190-reference-transaction.txt` 302 B) are mode 0644 plain text, one identifier per line, zero `=` characters, and no markup or entity syntax; the `warning:` line is Git's own message about `fsmon` not speaking its monitor protocol, not output of the fixture. This path involves no window, prompt, form or rendered view at any step.

```mermaid
flowchart LR
    Human["QA engineer / reviewer"]
    Shell["POSIX shell (sh, git)"]
    Dispatch["Git hook dispatch"]
    Hook["Probe hook body"]
    Stderr["Standard error:<br/>AINF3190 HOOK name ran"]
    Artefact["Plain-text artefact:<br/>AINF3190-name.txt"]
    Editor["Terminal tools:<br/>cat, editor, diff"]

    Human -->|"types sh setup.sh, then a Git command"| Shell
    Shell --> Dispatch
    Dispatch --> Hook
    Hook --> Stderr
    Hook --> Artefact
    Stderr -->|"read inline in the terminal"| Human
    Artefact --> Editor
    Editor --> Human
```

Because no interface layer exists, this section carries no screen inventory, wireframe, component hierarchy, navigation map, state model for views or design-token set. The absence is by design rather than an omission: `readme.md` bounds the repository to QA evidence for ticket AINF-3190 with the instruction "Do not use for anything else" and documents only the shell command that activates it (2.7), and 1.3.2 excludes dashboards, hosted functionality and any consumer without a clone. Should a visual surface ever be required, it would sit outside this repository, consuming the `AINF3190-*.txt` files at the work-tree top level as the reference consumer described in 2.5.3 does.

## 7.2 References

- `readme.md` — five-line, 218-byte intent record: the repository is the AINF-3190 QA fixture for "git hooks leaking the job environment" with the restriction "Do not use for anything else" and the one-time activation command on line 5; one of the three Markdown files in the checkout and, like the other two, rendered by nothing.
- `setup.sh` — four-line `/bin/sh` bootstrap (`chmod +x .githooks/*`, `git config core.hooksPath .githooks`, `git config core.fsmonitor "$(pwd)/.githooks/fsmon"`); confirms provisioning is a shell command rather than an application entry point.
- `.githooks/` — contains `fsmon`, `post-checkout`, `post-commit`, `post-merge`, `reference-transaction`, all byte-identical (blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`, 148 B, index mode 100755); each body's `echo "AINF3190 HOOK $(basename "$0") ran" >&2` is the sole authored human-readable output, and the `env | cut -d= -f1 | sort > "$(git rev-parse --show-toplevel)/AINF3190-$(basename "$0").txt"` pipeline defines the plain-text artefact format.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked Markdown records that complete the nine-path census; prose only, with no style, script or template alongside them, which is why their presence changes the file census without adding an interface surface.
- `.git/hooks/` — holds only Git's fourteen inactive `*.sample` templates; establishes that the only other executable text in the clone is stock Git tooling, not project UI.
- `git ls-files -s`, `git log --all --name-only`, and a case-insensitive content grep over the seven fixture paths — establish the complete nine-path inventory (five extensionless scripts, one `.sh`, three `.md`), the absence of any UI asset in the 14-commit history, and the absence of any `html`/`css`/`js`/`component`/`screen`/`view`/`http` term in the executable code.
- Verification in a throwaway clone (`sh setup.sh`, then `git commit --allow-empty`) — produced the exact standard-error transcript quoted in 7.1.2, the three plain-text artefacts at the work-tree top level, and zero `=` characters and zero markup in them.
- Cross-referenced sections of this specification: 1.2.1 (integration surfaces), 1.3.1 (terminal-only workflows), 1.3.2 (dashboards and hosted functionality excluded), 2.4 (identifier capture), 2.5 and 2.5.3 (artefact placement and its out-of-repository consumer), 2.7 (fixture intent restriction), 3.1 (default front-end stack not adopted; no front end, no build toolchain, no stylesheet), 3.5 (no third-party services), 6.2 (artefact data format), 6.3 (no API or message layer).

# 8. Infrastructure

## 8.1 Applicability Determination

**Detailed Infrastructure Architecture is not applicable for this system.**

The repository is a nine-path QA fixture: seven fixture paths — `setup.sh` (118 bytes), `readme.md` (218 bytes) and five byte-identical 148-byte POSIX shell scripts under `.githooks/` (single blob `acac0be`, 858 bytes of shell across six scripts) — plus two Markdown prose records under `blitzy/documentation/`. Tracked content totals 1,076 bytes over 24 lines for the fixture paths. It has no service, no daemon, no deployable artifact, no dependency manifest and no runtime environment of its own. Nothing in it is provisioned, hosted, scheduled or scaled. Its only execution model is that Git forks a short-lived `/bin/sh` child inside whatever working-copy clone already exists, and that child exits after writing one file; `readme.md` fixes that scope in five lines: "QA test repo for AINF-3190 (git hooks leaking the job environment). Do not use for anything else. Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/."

The non-applicability is established by absence, verified rather than assumed. A case-insensitive sweep of the seven fixture paths with `git grep` for `docker`, `kubernetes`, `k8s`, `helm`, `terraform`, `ansible`, `cloudformation`, `pulumi`, `vagrant`, `aws`, `gcp`, `azure`, `s3`, `ec2`, `lambda`, `serverless`, `vercel`, `netlify`, `heroku`, `nginx`, `apache`, `load balancer`, `ci/cd`, `continuous integration`, `github-actions`, `gitlab`, `jenkins`, `circleci`, `travis`, `buildx`, `registry`, `image`, `deploy`, `release`, `artifact`, `metric`, `cost`, `billing`, `budget`, `license`, `sla`, `uptime`, `backup`, `restore`, `disaster`, `replica` and `failover` returns zero hits; the two documentation records are outside the sweep because they discuss such concepts in prose without defining any tier. A presence check for `Dockerfile`, `docker-compose.yml`, `.dockerignore`, `.github/`, `.gitlab-ci.yml`, `.circleci/`, `Jenkinsfile`, `.gitignore`, `.gitattributes`, `Makefile`, `package.json`, `pyproject.toml`, `setup.cfg`, `tox.ini`, `.editorconfig`, `LICENSE`, `CHANGELOG.md` and `docs/` finds none of them — the only documentation directory is `blitzy/documentation/`, holding two prose records. `git ls-files` reports exactly nine paths: the five hooks at mode `100755` and `setup.sh`, `readme.md` and the two records at `100644`, across 14 commits and no tags.

**What the section documents instead.** The infrastructure that exists is the minimum any consumer must supply and the one provisioning step that must run. Both are reduced to the four statements of `setup.sh`, and both are documented here in full.

| Infra-structural concern | Determination | Evidence |
|---|---|---|
| Deployment environment owned by the system | None — the consuming host supplies shell, Git and filesystem | `setup.sh` invokes only `chmod`, `pwd` and `git config`; hooks invoke only `env`, `cut`, `sort`, `basename`, `git` |
| Build step | One imperative provisioning script, no compilation, packaging or bundling | Nothing in the tree is derived from another file; `setup.sh` confirms the committed modes and writes two config keys in place |
| Distribution channel | `git clone` of the repository; no package, image, binary or release artifact | No manifest, no registry reference, no tag; origin observed as `https://github.com/lakshya-blitzy/AINF-3190.git` |
| Runtime configuration surface | Two repository-local Git keys; the five hook modes are committed rather than set at run time | `setup.sh` lines 2–4; index modes `100755` |
| Runtime output artifacts | Five `AINF3190-<hook>.txt` files at the work-tree top level | Hook body line 3; 286–375 bytes each, 1,761 bytes measured for the full set |

**Figure 8.1-1 — Infrastructure architecture as built: one clone on a consuming host, four absent tiers.**

```mermaid
flowchart TB
    subgraph Host["Consuming host - developer workstation or CI runner"]
        subgraph Tool["Host toolchain - prerequisites, never installed by the repository"]
            GitBin["git - must support core.hooksPath,<br/>core.fsmonitor and reference-transaction"]
            ShellBin["/bin/sh - dash observed"]
            Coreutils["coreutils - chmod, pwd, env, cut, sort, basename"]
        end
        subgraph Runtime["Only runtime footprint - one work-tree clone"]
            Provision["setup.sh - 3 statements<br/>6 ms, idempotent"]
            HookDir[".githooks/ - 5 scripts of 148 bytes, mode 100755"]
            GitConfig[".git/config - 2 keys written once"]
            Artefacts["AINF3190-*.txt - at most 5 files<br/>286-375 bytes each"]
        end
        Operator["QA operator or job definition"]
    end

    subgraph Dist["Distribution endpoint"]
        Origin["origin remote over HTTPS"]
    end

    subgraph Absent["Absent tiers - no definition in any tracked file"]
        NoCloud["No cloud account, SDK, endpoint or credential"]
        NoImage["No image, registry or base image"]
        NoOrch["No cluster, scheduler or autoscaler"]
        NoPipeline["No pipeline file, trigger or job definition"]
    end

    Origin -->|"git clone, fetch, push"| Provision
    Operator -->|"runs once per clone, from the top level"| Provision
    Provision -->|"chmod +x - modes already 0755, tree stays clean"| HookDir
    Provision -->|"writes both keys"| GitConfig
    GitConfig -->|"directs hook lookup and fsmonitor exec"| GitBin
    GitBin -->|"forks one hook child per dispatch"| HookDir
    ShellBin --> HookDir
    Coreutils --> HookDir
    HookDir -->|"truncating redirection"| Artefacts
    Operator -->|"reads and copies evidence"| Artefacts
    NoCloud -.->|"absent"| Provision
    NoImage -.->|"absent"| Artefacts
    NoOrch -.->|"absent"| GitBin
    NoPipeline -.->|"absent"| Operator
```

**Boundary of the claim.** This determination covers the repository's own files and the two configuration keys they set. It says nothing about the infrastructure of whatever host, Git server or CI system a consumer runs: those layers own the machine image, the credential used for `git clone`, the log sink that captures hook diagnostics and the retention of copied artifacts. Every requirement in this section that the repository cannot satisfy is therefore stated as an obligation the adopting environment inherits, not as a repository feature.

## 8.2 Deployment Environment

### 8.2.1 Target Environment Assessment

**Environment type.** The system has no environment of its own in the on-premises / cloud / hybrid / multi-cloud taxonomy, and the taxonomy does not apply: there is nothing deployed, hosted or served. The fixture's target environment is *whatever POSIX host already holds a clone* — a developer workstation or a CI runner — and its footprint inside that host is one Git working copy. The nearest classification is "customer-supplied on-premises process": the compute is the consumer's shell, the storage is the consumer's filesystem, and the network is used only by Git itself before and after the fixture runs.

| Assessment dimension | Finding | Evidence |
|---|---|---|
| Environment type | Host-agnostic POSIX; no cloud, on-premises or hybrid infrastructure is defined, selected or assumed | No provider names, SDKs, endpoints or credentials in any tracked file; keyword sweep in 8.1 returns zero hits |
| Deployment unit | One Git working-copy clone, provisioned in place — nothing is installed outside it | `setup.sh` confirms the committed modes in `.githooks/` and writes two keys in `.git/config` |
| Ambient state created | Up to five `AINF3190-*.txt` files at the work-tree top level | Hook body line 3; 1,761 bytes measured for the full set |
| Host platform | POSIX-like host with `chmod` semantics and a `/bin/sh` shebang; native Windows shells are out of scope | 1.3.2; observed host is Linux with `/bin/sh` pointing at `dash` |
| Privilege required | Write permission on the work-tree top level and on `.git/config`; no elevated privilege, no service account | Provisioning probe: `core.hooksPath` and `core.fsmonitor` written as an ordinary user |

**Geographic distribution.** None. Each clone is a self-contained probe: it writes evidence to its own top level and transmits nothing, so there is no region, zone, data-residency or replication requirement to state. The only geographic consideration is the location of the origin remote, which determines clone latency and is a property of the Git host rather than of this repository. Aggregation across clones — the only cross-site activity the fixture's purpose implies — is an out-of-repository concern (1.3.2).

**Resource requirements, measured.** All figures below were measured against a fresh clone of this repository; they are observations of this content, not guarantees.

| Resource | Requirement | Measured basis |
|---|---|---|
| Compute | One `/bin/sh` fork/exec per Git dispatch; provisioning is three statements | `sh setup.sh`: 0.006 s wall, 0.002 s user + 0.005 s system; one hook child: 0.004 s user + 0.004 s system |
| Memory | A single short-lived shell process per dispatch; no resident component | Peak RSS 7,316 kB for `setup.sh` and 5,848 kB for one hook child (`wait4` `ru_maxrss`) |
| Storage | One working copy; evidence capped structurally at five files | `.git` 284 kB, work tree excluding `.git` 60 kB; artefacts 286–375 bytes each, 1,761 bytes total, rewritten in place |
| Network | Zero bytes attributable to the fixture; only Git's own transport to the origin | No network utility appears in any of the seven fixture paths; `C-01` forbids network access at run time |

**Sizing guidelines.** Because nothing aggregates, sizing is per clone and linear in the number of clones a host provisions.

| Usage scenario | Compute | Storage |
|---|---|---|
| Single developer clone, one evidence session | Indistinguishable from the Git commands themselves; 6 ms one-off provisioning, about 2 ms per capture | About 344 kB per clone plus about 1.8 kB of evidence |
| CI job that provisions, exercises and deletes the clone per run | One-off 6 ms per run; 1,000 provisioning runs amount to roughly 6 s of CPU in total | Ephemeral; bounded by the runner's workspace |
| Many concurrent clones on one host | No shared state, so no contention beyond disk and page cache | Multiplies per clone; evidence multiplies with it and is never centrally accounted (6.5.3.5) |

**Compliance and regulatory requirements.** None are claimed, declared or enforceable from the repository, and no licence file, terms document or data-classification statement exists. What the code does provide is a deliberate minimisation rule a compliance reviewer can rely on: the capture pipeline keeps only the field before the first `=`, so an artifact records environment variable *names* and never values (`ADR-04`, `C-04`). Three residual obligations belong to the consuming environment:

| Obligation | Why it falls outside the repository | Basis |
|---|---|---|
| Preventing evidence from entering history | Commit hooks are observational only and there is no `.gitignore`; nothing blocks a commit of `AINF3190-*.txt` | `F-006`, `AL-07`, 6.4.4.3 |
| Controlling who may read the evidence | Files are created with the process umask; observed mode `0644`, so names are host-readable, and no permission statement exists in any hook | Hook body line 3; measured `-rw-r--r--` |
| Restricting use to ticket AINF-3190 | The restriction is declarative text in `readme.md`, unenforced by any mechanism | `F-006`, `C-12` |

### 8.2.2 Environment Management

**Infrastructure as Code.** There is no declarative IaC layer — no Terraform, CloudFormation, Pulumi, Ansible or Kubernetes manifest — and there is no state file, plan/apply cycle, module structure or drift detection. The entirety of the automation is `setup.sh`: four lines of `/bin/sh` that confirm five committed file modes and write two configuration keys.

| IaC property | Present | Basis |
|---|---|---|
| Declarative desired state | No — three imperative statements executed in a fixed order | `setup.sh` lines 2–4; with the modes committed, step 1 is a repair rather than a prerequisite for steps 2–3 (3.7) |
| Idempotent application | Yes — verified: two consecutive runs leave exactly one `core.hooksPath` and one `core.fsmonitor` entry and no tracked change | Probe of a fresh clone; `C-06`, `C-09` |
| State file, locking, drift detection | No — the "state" is `.git/config` and the filesystem itself | No such artifact in the tree; drift is observable only by reading the keys (`M-02`) |
| Parameterisation | No — no arguments, variables, flags or environment inputs | `C-02`; the script body contains none |
| Positional correctness | Required but unenforced — the relative `chmod .githooks/*` glob and the `$(pwd)` path both depend on the caller's directory | Sub-directory probe: exit 0, `chmod: cannot access '.githooks/*'`, hooks left at their committed `0755`, `core.fsmonitor` set to a path under the sub-directory |

**Configuration management.** Configuration is two repository-local Git keys plus the executable bit the index already records on five files, and nothing else — no config file, no environment variable, no command-line override.

| Configuration item | Set by | Value observed after provisioning | Drift symptom |
|---|---|---|---|
| `core.hooksPath` | `setup.sh` line 3 | `.githooks`, a relative path | Unset or wrong value: no hook fires and no marker appears |
| `core.fsmonitor` | `setup.sh` line 4 | Absolute path `<clone>/.githooks/fsmon` | Stale path: `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` on every Git command |
| Hook file mode | Committed at index `100755`; `setup.sh` line 2 restores it only if a transport dropped it | `755` on all five hooks, already true at clone time | Mode lost in transit: Git prints `hint: ... ignored because it's not set as executable.` until line 2 runs |

Because the two keys live in `.git/config`, configuration is clone-local and invisible to version control: a fresh clone is always unprovisioned, and the checkout used for this specification had both keys unset while the hook modes were already 0755. Verification is manual and consists of reading the two keys and testing the executable bit — the check is defined as `M-02` in 6.5.6.1 and as Panel 1 in 6.5.5.

**Environment promotion strategy.** There are no `dev`, `staging` or `production` environments, no gate between them and no promotion artifact. The nearest structure is a lifecycle of clone states, each of which a consumer reaches in sequence and none of which is a separate machine.

| State | Entered by | Observable state | Exit criterion |
|---|---|---|---|
| Unprovisioned | `git clone` alone | Both keys unset, hooks already `0755` from the index, no evidence | `sh setup.sh` run from the work-tree top level |
| Provisioned | `sh setup.sh` | Keys set, hooks `0755`, evidence still absent, tracked tree clean | A Git command that dispatches a hook |
| Exercising | The Git operations under investigation | Markers on standard error; artefacts appear and are overwritten per dispatch | The operation set completed and standard error captured |
| Harvested | Copying the five artefacts out of the clone | Evidence outside the work tree | Artefacts deleted and the tree returned to a clean state |
| Deactivated | Unsetting both keys; the committed modes need no restoration | No markers, no new artefacts | Clone safe for ordinary use |

The promotion flow is drawn in Figure 8.6-2, and every transition is a manual command rather than a pipeline stage: nothing in the repository triggers `setup.sh` or a cleanup; `readme.md` line 5 documents the first transition and nothing documents the rest.

**Backup and disaster recovery.** There is no durable state to protect. Repository content is reconstructed from the origin remote, provisioning is reproducible in 6 ms, and the only distinctive data — the evidence artifacts — is disposable by design and explicitly read, compared and deleted by a consumer outside the repository (`A-08`, `C-10`).

| Asset | Durability today | Recovery |
|---|---|---|
| Tracked content (9 paths) | Durable at the origin remote; commit `e77350b` is the version of record (2.12.1) | `git clone` again; the working copy is 284 kB of `.git` plus 60 kB of tree |
| Provisioning state (2 keys) | Derived, not backed up; the file modes are committed with the code | Re-run `sh setup.sh` from the work-tree top level |
| Evidence artifacts | Last-write-wins per hook, never backed up | Re-run the Git operations that dispatch the hooks; the previous snapshot is unrecoverable once overwritten (`SL-07`) |
| Captured standard error | Not retained by the fixture at all | Only the surrounding job's log, if it captured standard error (6.5.2.2) |

The recovery objectives follow directly: **RPO** is the last push to the origin remote, because nothing else is authoritative; **RTO** is one clone plus 6 ms of provisioning, with network transfer the dominant and unbounded term (a same-filesystem clone of this repository took 0.011 s). No replication, failover path or restore drill exists, and none is meaningful for a fixture whose output the Git commands under test regenerate on demand.

## 8.3 Cloud Services

**The system does not use cloud services, and no cloud architecture is documented here.**

The reason is structural rather than a matter of degree. Nothing in the repository can consume a cloud service: there is no SDK, no client library, no endpoint, no credential reference, no managed-service name and no network utility in any of the seven fixture paths, and the only commands any of them invokes are `chmod`, `pwd` and `git config` in `setup.sh`, plus `env`, `cut`, `sort`, `basename` and `git` in the hook bodies. `C-01` records the same property as a constraint: no dependency may be installed and no network access may occur. Every computation the fixture performs is local, every artifact it produces is a file in the work tree, and every dispatch is a child process of a Git command that the consumer already ran.

The keyword sweep in 8.1 searched the seven fixture paths case-insensitively for `aws`, `gcp`, `azure`, `s3`, `ec2`, `lambda`, `serverless`, `vercel`, `netlify`, `heroku`, `cloudformation`, `terraform`, `pulumi` and `serverless` alongside the container and pipeline vocabulary, and returned zero hits; the two tracked `blitzy/documentation/` records are outside that sweep, being prose that names such services without binding to one. Presence checks for provider configuration files and credential stores also found nothing, and the fixture holds no account identifier, region, role or secret name that a provider-side control could attach to.

| Cloud concern | Status in this system | Basis |
|---|---|---|
| Provider selection and justification | No provider is selected or referenced | Zero provider-name hits across the seven fixture paths |
| Core services with versions | None — no managed compute, storage, queue, database or identity service is used | No SDK, endpoint, bucket, queue or role name appears anywhere |
| High availability design | Not applicable — no hosted component to make highly available; availability is the host's Git binary and filesystem | The fixture is a child process of a command the consumer invokes |
| Cost optimisation | Not applicable — no metered resource is created | The only metered costs are the host's disk and the CI runner's minutes, both external |
| Security and compliance | No cloud control plane, IAM policy, key management or audit trail exists to configure | Evidence is written to the local filesystem only; `ADR-04` keeps values out of it |

**Nearest equivalent, and why it is not a dependency.** One third-party hosted service appears in the picture at all: the Git host that serves the origin remote, observed in `.git/config` as `https://github.com/lakshya-blitzy/AINF-3190.git`. It is used exclusively by Git for `clone`, `fetch` and `push` — the fixture never contacts it — and it can be replaced by any transport able to deliver the nine tracked paths, including a local path or a filesystem copy. Whether anonymous read succeeds against that URL could not be verified from this environment; the observed clone carries an empty `credential.helper` and `credential.interactive=false`, so a consumer that needs authenticated access must supply its own credential mechanism outside the repository.

| Property of the Git host | Relevance to the fixture | Control available in the repository |
|---|---|---|
| Availability during `git clone` | Determines whether a consumer can obtain the fixture at all | None — no mirror, cache or vendored copy exists |
| Authentication and authorisation | Governs read and push access to the tracked paths | None — no credential reference in any tracked file |
| Retention of pushed history | The only durable copy of the fixture (`RPO`, 8.2.2) | None — no backup, tag or release artifact |
| Provider-side audit and logging | Records who cloned or pushed | None — the fixture produces no telemetry (6.5) |

Cloud services are therefore absent by construction, not by omission, and no cloud requirement can be satisfied from inside this repository. Any cloud posture a reviewer needs — identity, network egress control, key management, provider-side audit — belongs entirely to the environment that hosts a clone.

## 8.4 Containerization

**The system does not use containers, and no containerization architecture is documented here.**

There is no `Dockerfile`, no `docker-compose.yml`, no `.dockerignore`, no registry reference, no image name or tag, and no build context definition anywhere in the seven fixture paths or in the 14-commit history. The stack does not need one: the three host packages that carry the entire implementation — a POSIX shell, Git and GNU coreutils — are prerequisites on any host that can run a Git command at all, and the fixture's complete runtime footprint is a 284 kB `.git` directory plus a 60 kB work tree. An image would add a distribution layer, a base-image lifecycle and a scanning obligation to a system whose tracked content is 1,076 bytes over 24 lines, and would introduce a failure mode the fixture does not have today: the absolute `core.fsmonitor` path is captured at provisioning time, so an image that provisions at build time and runs the clone at a different path breaks fsmon on every command — the exact failure measured when a provisioned clone was renamed (`fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory`).

If a consumer chooses to wrap the fixture in an image anyway — the common case being a CI job that must characterise a specific job image — the obligations below follow from the code and from the provisioning and relocation probes, and they are obligations of that consumer's image, not of this repository.

| Container concern | Determination for this repository | Basis |
|---|---|---|
| Platform selection | None; the fixture is container-agnostic and assumes only a POSIX filesystem | `setup.sh` and hook bodies invoke nothing container-specific |
| Base image strategy | Consumer's choice; must provide `/bin/sh`, Git with `core.hooksPath`, `core.fsmonitor` and `reference-transaction`, and `chmod`/`env`/`cut`/`sort`/`basename` | `A-01`, `A-02`, `C-01`, `C-02` |
| Image versioning | The commit identifier is the only version of record — `e77350b` at the time of writing | No tag, image tag, changelog or version file exists (2.12.1) |
| Build optimisation | Nothing to compile or bundle; the build context is 1,076 bytes of tracked content, so layer caching and multi-stage builds have no subject | No generated, vendored or compiled artifact in the tree |

**Build and run rules for a consumer image.** Four rules follow from measured behaviour, and each addresses a failure that produces no error at build time:

| Rule | Reason | Failure if violated |
|---|---|---|
| Run `sh setup.sh` at container start from the work-tree top level, not at build time | `core.fsmonitor` stores `$(pwd)`; a build-time path rarely matches the runtime path | `fatal: cannot exec ... fsmon` on every Git command, while the other four hooks still fire |
| Provision as the same user that will run Git, with the work tree writable | The write targets are `.git/config` and the work-tree top level | Provisioning succeeds but no artifact can be written, or `reference-transaction` aborts the ref update with exit 128 |
| Carry the committed execute bit through the build context — a copy that does not preserve modes, or a Windows host, will drop it, and `setup.sh` line 2 is the repair | The five hooks are committed at index mode 100755, so a mode-preserving `COPY` or clone needs no `chmod` at all | Without the bit and without the repair run, Git prints `hint: ... ignored because it's not set as executable.` and no evidence appears |
| Copy artifacts out before the container exits, then delete them | Each dispatch truncates its file and nothing persists after the container ends | Evidence lost with the container; committed evidence would enter history |

**Security scanning.** The repository introduces no dependency that a scanner would examine: no package manifest, no lockfile, no vendored source and no downloaded binary. Scanning effort therefore belongs entirely to the consumer's base image and to the Git binary the image ships, and any finding belongs to that image rather than to this fixture. The fixture's own security-relevant properties are limited to three: the artifacts contain environment variable names only (`ADR-04`), they are created with the process umask — observed `0644`, so they are readable by other users of the host — and no hook can block a Git operation.

## 8.5 Orchestration

**The system does not require orchestration, and no orchestration architecture is documented here.**

There is no cluster, no scheduler, no service definition, no replica count, no health probe, no service discovery mechanism, no autoscaler and no resource quota in the repository — and nothing to orchestrate. The fixture has no long-lived process, does not bind a port and holds no state that a second instance could share or block on. Each clone is independent: two clones on one host write their own five files under their own top levels and never observe each other, and the fixture's declared purpose is a single working copy per environment (1.3.2). Adding an orchestrator would give it nothing to schedule.

| Orchestration concern | Status in this system | Basis |
|---|---|---|
| Platform selection | None — no Kubernetes, Nomad, Swarm, ECS or systemd unit exists | No manifest, unit file or orchestrator vocabulary in any tracked file |
| Cluster architecture | None — no control plane, node pool, namespace or scheduling constraint | Nothing is scheduled; the process starts because a consumer ran Git |
| Service deployment strategy | None — the artifact being "deployed" is a working-copy clone, provisioned in place (8.6.2) | `setup.sh` mutates a clone; nothing is rolled out |
| Auto-scaling configuration | Not applicable — process count is one shell child per Git dispatch, set by Git rather than by a policy | Hook body is a single three-statement script with no fork beyond its pipeline |
| Resource allocation policies | None — no CPU or memory limit, quota, priority class or eviction policy | `setup.sh` reads no limit and sets none; measured peak is 7.3 MB RSS |

**The only orchestration that exists is Git's own dispatch sequence.** It is deterministic per command, driven by the hooks Git chooses to run, and it is the sequence a reviewer must understand in place of a scheduler.

| Git command, as measured in a provisioned probe clone | Hook sequence on standard error |
|---|---|
| `git status` | `fsmon` |
| `git checkout -b <branch>` | `fsmon`, `reference-transaction` ×2, `post-checkout` |
| `git commit` | `fsmon`, `reference-transaction` ×2, `post-commit` |
| `git merge --no-ff <branch>` | `fsmon` (repeated per index consultation), `reference-transaction` ×2, `post-merge` |

Two consequences follow for anyone treating these dispatches as scheduled work. First, ordering is observable only on the live standard-error stream; the artifacts themselves carry no sequence information, so a harness that needs order must capture stderr (6.5.2.2). Second, **there is no concurrency control at all**: each hook writes its single fixed target with a truncating redirection, so two Git commands running concurrently in the same clone interleave their writes to `AINF3190-<hook>.txt` on a last-writer-wins basis, and nothing detects or serialises that. Parallelism is therefore safe across clones and unmanaged within one clone — a consumer that runs Git concurrently in a single provisioned work tree must accept that the evidence is one interleaving rather than one snapshot per command.

## 8.6 CI/CD Pipeline

**No CI/CD pipeline exists in the repository, by design.** There is no `.github/` directory, no `.gitlab-ci.yml`, no `.circleci/`, no `Jenkinsfile`, no pipeline vocabulary in any tracked file, and therefore no trigger, stage, gate, runner requirement or release job that can be described as implemented. `readme.md` bounds the fixture to ticket AINF-3190, and `C-11` records that no automated assertion exists at all. What follows is therefore stated in two parts, as everywhere else in this section: the pipeline the repository *has* — a manual clone-and-provision sequence — and the obligations an adopting pipeline inherits when it wraps that sequence.

### 8.6.1 Build Pipeline

**Source control triggers.** None. Nothing in the repository observes a commit, a push, a tag or a schedule. Fourteen commits exist, no tags exist, and the refs have diverged: `0112_01`, `origin/0112_01` and `HEAD` sit at `e77350b` (the version of record, 2.12.1), `main`, `origin/main` and `origin/HEAD` at `8bb92c7`, and `origin/blitzy-97c86802-3ae2-4d42-a366-1ff4e0230a87` at `e6d16a0`. Provisioning is invoked by a person typing `sh setup.sh`, as `readme.md` line 5 instructs, or by a job definition written outside this repository.

| Trigger type | Present | Basis |
|---|---|---|
| Push or pull-request trigger | No | No pipeline definition in the tree; nothing runs on commit |
| Tag or release trigger | No | No tag exists and no release artifact is produced |
| Scheduled or cron trigger | No | No scheduler, timer or cron entry anywhere |
| Manual invocation | Yes — the only trigger that exists | `setup.sh` is a script a consumer runs by hand from the work-tree top level |

**Build environment requirements.** The build environment is the runner's own host; the repository supplies no image or toolchain definition. Requirements below restate the prerequisites established in 3.7 and are the minimum a runner must satisfy before the pipeline can work at all.

| Requirement | Why it is required | Observed on this host |
|---|---|---|
| POSIX `/bin/sh` | Every script carries a `#!/bin/sh` shebang and uses no Bash construct (`C-02`) | `dash` |
| Git supporting `core.hooksPath`, `core.fsmonitor` and `reference-transaction` | Each key and hook name is load-bearing; an older build silently dispatches a subset (`A-01`) | 2.43.0 |
| `chmod`, `env`, `cut`, `sort`, `basename` on `PATH` | Provisioning and the capture pipeline in every hook body (`A-02`) | GNU coreutils 9.4 |
| Writable work-tree top level and `.git/config` | The only two write targets in the whole system | Available; provisioning succeeded as an ordinary user |
| A transport that preserves the committed execute bit | The hooks are index mode 100755; a mode-dropping checkout needs line 2 of `setup.sh` to repair it | Preserved by `git clone` on this host |
| No package manager, no network at run time | `C-01` forbids installing a dependency or reaching the network | Verified — the fixture makes no network call |

**Dependency management.** There is nothing to manage: no manifest, no lockfile, no vendored source, no version pin and no download step. The consequence is a version-skew risk rather than a supply-chain risk — the Git and coreutils versions a runner happens to ship are unpinned, and `A-01` records that no version floor is declared anywhere in the checkout, so a runner whose Git lacks `core.fsmonitor` or `reference-transaction` produces a silent subset of the five probes rather than an error.

**Artifact generation and storage.** The "build output" of this system is a provisioned clone and the evidence that clone writes. Neither is published anywhere; there is no registry, package feed, bucket or release asset.

| Artifact | Produced by | Size observed | Storage recommendation |
|---|---|---|---|
| Provisioned clone (2 keys; the hook modes are committed) | `sh setup.sh` | `.git` 284 kB + tree 60 kB | Not an artifact — regenerate it in 6 ms instead of caching it |
| Five evidence files | One Git dispatch per hook | 286–375 bytes each; 1,761 bytes total | Copy out of the clone into the job log or an evidence store, then delete; never commit (`AL-07`) |
| Standard-error stream | The Git commands and the hooks | One line per dispatch plus Git's own warnings | Capture as the job log; it is the only place dispatch order exists (6.5.2.2) |
| Commit identifier | `git rev-parse HEAD` | `e77350b` today | Record it beside the evidence so a result can be tied to a fixture version |

**Quality gates.** None exist — no test runner, no expected-output fixture, no comparison script, and no hook that can fail a Git operation. The gates below are recommendations an adopting pipeline can implement externally; each is defined already in 6.5.6.2 and restated here as the build-side check that corresponds to it.

| Recommended gate | Evaluation | Threshold | Reference |
|---|---|---|---|
| Provisioning applied | Read both keys and test the executable bit on all five hooks | Any missing key, or a hook whose committed mode was lost and not restored → fail | `M-02`, `AL-01`, `AL-02` |
| Coverage reached | Count `AINF3190-*.txt` at the top level after the exercise sequence | Fewer than 5 → fail or flag | `M-03`, `AL-03` |
| Capture non-empty | Line count of each artifact | Any artifact with 0 lines → fail | `M-04`, `AL-04` |
| Evidence not staged | `git diff --cached --name-only` matched against `AINF3190-` | Any match → fail before commit | `AL-07` |
| Outside-tree writes | Existence of `/AINF3190-*.txt` | Any file → fail | `M-09`, `AL-06` |

### 8.6.2 Deployment Pipeline

| Re-apply (idempotent re-provision) | Applicable — the supported technique | Two consecutive runs leave exactly one `core.hooksPath` and one `core.fsmonitor` entry and no tracked change (`C-06`, `C-09`) |

**Figure 8.6-1 — Deployment workflow as built: a manual sequence with two failure branches.**

```mermaid
flowchart TD
    TriggerNode["Trigger - a consumer decides to characterise a job environment"]
    CheckoutNode["git clone from origin<br/>9 tracked paths, 284 kB of .git"]
    ProvisionNode["sh setup.sh from the work-tree top level<br/>chmod + 2 git config writes, 6 ms"]
    VerifyNode{"Both keys set<br/>and all 5 hooks 0755?"}
    ReprovisionNode["Re-run from the top level<br/>or chmod +x .githooks/*"]
    ExerciseNode["Run the Git operations under investigation"]
    CaptureNode["Capture standard error of every command"]
    HarvestNode["Copy AINF3190-*.txt out of the clone"]
    CleanupNode["Delete artefacts and unset both keys;<br/>the committed hook modes need no restoration"]
    FailNode["Evidence partial or invalid<br/>hooks silent, or fsmon cannot exec"]

    TriggerNode --> CheckoutNode --> ProvisionNode --> VerifyNode
    VerifyNode -->|"no"| ReprovisionNode
    ReprovisionNode --> VerifyNode
    VerifyNode -->|"yes"| ExerciseNode
    ExerciseNode --> CaptureNode --> HarvestNode --> CleanupNode
    ExerciseNode -->|"exit 128, or cannot exec fsmon"| FailNode
    VerifyNode -->|"exit 0 but hooks silent"| FailNode
```

The two failure branches are the operational point of the figure. A provisioning run from a sub-directory exits **0** while printing `chmod: cannot access '.githooks/*'` — so the exit status cannot be the gate, and `VerifyNode` must read the keys and modes instead; the hook modes themselves survive that mistake because they are committed. A clone that moved after provisioning produces `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` on every Git command, while the other four hooks still fire, so the evidence looks present but is incomplete.

**Environment promotion workflow.** There are no `dev`, `staging` or `production` tiers. The workflow below is the closest structure that exists: a sequence of clone states, each entered by one manual command and each with a check that must pass before the next is meaningful. The state definitions are in 8.2.2 and the checks are `M-02` and `M-03` in 6.5.6.1.

**Figure 8.6-2 — Environment promotion flow: five clone states, four gates, no separate machines.**

```mermaid
flowchart LR
    subgraph Unprov["State 1 - Unprovisioned"]
        U1["Fresh clone: both keys unset,<br/>hooks already 0755 from the index, no evidence"]
    end

    subgraph Prov["State 2 - Provisioned"]
        P1["Keys set, hooks 0755,<br/>evidence still absent, tree clean"]
    end

    subgraph Exerc["State 3 - Exercising"]
        E1["Markers on stderr,<br/>artefacts rewritten per dispatch"]
    end

    subgraph Harv["State 4 - Harvested"]
        H1["Evidence copied out,<br/>artefacts deleted from the tree"]
    end

    subgraph Deact["State 5 - Deactivated"]
        D1["Keys unset, hooks still 0755 as committed,<br/>no markers produced"]
    end

    U1 -->|"sh setup.sh from the top level - gate M-02"| P1
    P1 -->|"Git dispatch - gate: marker present"| E1
    E1 -->|"gate M-03: 5 of 5 artefacts"| H1
    H1 -->|"gate: tree clean, nothing staged"| D1
    D1 -.->|"re-provision for a new session"| P1
```

Promotion is not a move between machines but a move between states of one clone; the deactivated state is reachable from the harvested state and returns to provisioned only by re-running `setup.sh`. Two of the four gates are the ones most often skipped in practice: `M-03` (all five artifacts present) separates an unexercised entry point from a failed capture, and the pre-commit gate protects history, because no `.gitignore` and no hook prevents an artifact from being committed.

**Rollback procedures.** Rollback is a four-command teardown, verified against a provisioned probe clone: after it, both keys are unset, the hooks remain at their committed `0755` mode, no markers appear, and `git status` is clean. There is no partial rollback state and nothing is left behind, because the fixture's footprint is exactly the two keys and up to five files — the file modes belong to the commit, not to the provisioning run.

| Step | Command | Verification |
|---|---|---|
| 1 | `git config --local --unset core.hooksPath` | `git config --local --get core.hooksPath` exits 1 |
| 2 | `git config --local --unset core.fsmonitor` | `git config --local --get core.fsmonitor` exits 1 |
| 3 | `git checkout -- .githooks` (only needed after a local edit; a checkout restores the committed `100755` mode) | `git ls-files -s .githooks` reports `100755` and `stat -c %a` reports 755 |
| 4 | `rm -f AINF3190-*.txt` | `git status --porcelain` empty; no marker on the next Git command |

**Post-deployment validation.** Validation is the three readings of Panel 1 and Panel 2 in 6.5.5, performed manually or by an external script: both configuration keys present, all five hooks executable, and — after the exercise sequence — five artifacts present with non-zero line counts. Nothing validates itself, and a failure in the third reading has two distinct causes that must be distinguished by comparing the standard-error markers against the artifact set: an entry point that never fired, or a capture whose write failed.

**Release management.** No release process exists: no tags, no release notes, no changelog, no version file, no artifact publication and no environment-specific promotion artifact. The commit identifier is the whole of the release record, and `2.12.1` establishes `e77350b` as the single version of record for the requirement set, with `main` and `origin/main` still at `8bb92c7`. Any consumer that needs reproducibility must pin that identifier in its own job definition, because nothing inside the repository declares a version for itself.

## 8.7 Infrastructure Monitoring

**No monitoring infrastructure exists.** There is no agent, exporter, scrape target, log shipper or alerting rule in the repository, and the keyword sweep in 8.1 returns zero hits for `metric`, `monitor`, `alert`, `dashboard`, `health`, `uptime`, `sla` and `log`. Nothing runs long enough to be watched: every unit of execution is a three-statement shell child that starts when a Git command dispatches it and exits immediately afterwards. Section 6.5 documents the observable surface in full — the two signal channels, the derivable metrics `M-01`–`M-10`, the thresholds `AL-01`–`AL-10` and the bounded expectations `SL-01`–`SL-07`. This sub-section states only what an infrastructure owner must do instead, per monitoring concern.

### 8.7.1 Resource Monitoring

Nothing measures CPU, memory, disk or inode consumption. The four readings below are available on demand and are the entire resource-monitoring surface; each is a snapshot, none is recorded, and none is compared against a threshold by anything in the repository.

| Resource | Reading available | How to take it | What the reading means |
|---|---|---|---|
| Disk per clone | Working copy + evidence size | `du -sk . .git` and `ls -l AINF3190-*.txt` | About 344 kB per clone; evidence capped at five files because each dispatch truncates its target |
| Process count | Shell children per Git command | Count `AINF3190 HOOK` lines in the captured standard error | 1 to 9 observed per command, driven by Git's dispatch, never by a policy |
| Provisioning time | One-off cost per clone | Time `sh setup.sh` | 0.006 s measured; 0.002 s user + 0.005 s system |
| Evidence growth | Files that would enter history if committed | `git status --porcelain` matched against `AINF3190-` | Up to five untracked files per clone, permanently, because no `.gitignore` exists (`M-10`) |

### 8.7.2 Performance Metrics Collection

No metric is collected, timed or exported; no hook records a start or end time, so no duration can be recovered from an artifact after the fact. The figures below were measured from outside the fixture and are observations, not guarantees.

| Quantity | Measured value | Instrument that produced it |
|---|---|---|
| Provisioning round trip | 0.006 s wall, 7,316 kB peak RSS | External timing of `sh setup.sh` |
| Capture pipeline cost | About 2.0 ms per run | 200 consecutive `env \| cut -d= -f1 \| sort` runs in 401 ms (`M-06`, 6.5.3.2) |
| Whole dispatch round trip | About 9 ms for one `git status` including its `fsmon` dispatch (`M-07`) | Wall time around the Git command |
| Dominant cost risk | One full index scan plus a warning line per command | Git's `warning: Empty last update token.`, because `fsmon` writes no token to standard output |

The only performance objective the code supports is relative — dispatch cost must stay small beside the Git operation that triggers it — and nothing enforces it, because no timing statement exists in any hook.

### 8.7.3 Cost Monitoring and Optimisation

No metered resource is created, so there is nothing for a cost monitor to observe and no budget, tag, quota or chargeback dimension to attach. The complete set of cost vectors is external to the repository.

| Cost vector | Metered by the repository | Optimisation available |
|---|---|---|
| Host disk | No — 344 kB per clone, evidence capped at about 1.8 kB | Delete artifacts after harvesting; do not keep provisioned clones as cached images, since re-provisioning costs 6 ms |
| CI runner minutes | No — a job pays for the Git operations it runs, not for the fixture | Provision once per job rather than per command; keep the exercise sequence no longer than the entry points under test |
| Developer time | No | Automate the `M-02`/`M-03` checks instead of reading keys and counting files by hand |
| Network transfer | No — nothing is downloaded at run time | None needed; the only transfer is the initial clone |

### 8.7.4 Security Monitoring

Nothing monitors security events: no audit rule, file-integrity check, permission watchdog or secret scanner is configured, and no hook can alert. Three signatures are nonetheless observable on the standard error of a Git command, and they are the nearest thing to a security signal the fixture produces.

| Signature | Security meaning | Action |
|---|---|---|
| `AINF3190-*.txt` staged or committed | Environment identifier names would persist in history permanently | Unstage and delete before the commit completes (`AL-07`, 6.4.4.3) |
| Evidence file mode `0644` | Names are readable by every local user of the host; no hook sets a tighter mode | Apply a restrictive umask in the consuming environment if the host is shared |
| `fatal: ref updates aborted by hook` with exit 128 | The one fail-closed path: an unwritable target makes `reference-transaction` block a reference update | Treat as an availability incident, not a security one; make the top level writable (`AL-08`) |

What the design does remove from the security surface is worth stating plainly: values are cut away before any file is written (`ADR-04`, `C-04`), so no evidence file can leak a credential, and no hook reads anything except `env`.

### 8.7.5 Compliance Auditing

There is no audit trail. The only durable records of activity are Git's own: the reflog, enabled by `core.logallrefupdates=true` in the observed clone, records reference movements, and filesystem modification times record when an artifact was last written. Neither is an audit log, and neither is retained by the fixture.

| Audit question | Evidence available | Retention |
|---|---|---|
| Which fixture version produced this evidence? | `git rev-parse HEAD` — `e77350b` at the time of writing, with `main` and `origin/main` still at `8bb92c7` | Durable at the origin remote |
| Which entry points were exercised? | Presence of `AINF3190-<hook>.txt` at the top level | Until the next dispatch or a cleanup |
| When was the evidence captured? | The file's modification time; nothing inside the file | Overwritten on the next dispatch of that hook (`SL-07`) |
| Which variables were visible? | Identifier names only, one per line, sorted | Same last-write-wins limit |
| Who provisioned the clone? | Nothing — provisioning leaves no record, and the hook modes are identical before and after | Not available at all |

A compliance process that depends on this fixture must therefore capture three things around it: the commit identifier, the standard-error stream of every command, and a copy of the artifacts. Nothing in the repository will retain them.

## 8.8 Network Architecture

**No network architecture is required, because the system opens no network connection at run time.** The seven fixture paths contain no network utility — no `curl`, `wget`, `ssh`, `nc` or socket call — and `C-01` records the absence as a constraint: nothing may be installed and nothing may reach the network. Every byte the fixture processes is already in the local clone, and every byte it emits is written to the local filesystem or to the standard error of the process that ran Git.

| Network property | Determination | Basis |
|---|---|---|
| Listening ports | None — no process binds a socket, so there is no inbound surface at all | Each unit of execution is a short-lived shell child with no server construct |
| Egress at run time | None — zero network calls attributable to the fixture | No network utility in any of the seven fixture paths; verified by inspection of their complete bodies |
| DNS and TLS terminated by the fixture | None — any name resolution or TLS belongs to Git's transport, not to this code | Only `git` and coreutils are invoked |
| Protocol and framing | None — output is one plain sentence on descriptor 2 and a plain sorted list in a file | Hook body lines 2 and 3; no serialisation, no header, no content type |

**The single network edge that exists is Git's own.** The observed clone carries `remote.origin.url = https://github.com/lakshya-blitzy/AINF-3190.git`, used for `clone`, `fetch` and `push` and for nothing else. It is a property of how the fixture is distributed, not of how it runs: the same nine tracked paths delivered by a local path or a filesystem copy need no network whatsoever.

**Figure 8.8-1 — Network surface as built: one outbound transport edge used only to obtain the fixture.**

```mermaid
flowchart LR
    subgraph Consuming["Consuming host - no listener, no inbound path"]
        GitClient["git client<br/>clone, fetch, push"]
        ProvisionNode["setup.sh - local only<br/>no network call"]
        HookNode["hook child - local only<br/>reads env, writes one file"]
        Evidence["AINF3190-*.txt<br/>local filesystem"]
    end

    subgraph GitHost["Origin remote - any Git transport"]
        OriginNode["https://github.com/lakshya-blitzy/AINF-3190.git"]
    end

    subgraph Outside["Outside the security boundary of this system"]
        ProxyNode["Optional corporate proxy or TLS terminator"]
        RunnerNet["Runner or host network policy"]
    end

    OriginNode -->|"HTTPS: clone, fetch"| GitClient
    GitClient -->|"push"| OriginNode
    ProxyNode -.->|"may interpose on the Git transport only"| OriginNode
    RunnerNet -.->|"governs the clone step; irrelevant once cloned"| GitClient
    GitClient --> ProvisionNode
    ProvisionNode --> HookNode
    HookNode --> Evidence
```

**Requirements a consumer's network policy must satisfy.** Exactly one: outbound VCS access to the origin remote at clone time, in whatever form the host's policy allows (HTTPS, SSH or a local mirror), together with whatever authentication that path needs — the observed clone carries an empty `credential.helper` and `credential.interactive=false`, so credentials must come from the environment. After the clone, the fixture works fully offline: no inbound rule, no port, no proxy exemption and no egress allowance is needed for provisioning, dispatch or evidence capture. The only other network-dependent action is `git push`, which is how the fixture's content and history are updated and is unrelated to running it.

## 8.9 Cost Estimates, Resource Sizing and External Dependencies

**Cost estimates.** The repository itself creates no billable resource of any kind: no compute instance, storage bucket, managed service, licence or subscription is defined, referenced or required, so its own infrastructure cost is **$0.00**. Every cost it induces is a marginal draw on resources the consumer already pays for, and the table below expresses those draws in the units the measurements support rather than in currency, because the price of a CPU-second or a runner-minute belongs to the consuming environment and cannot be derived from this repository.

| Cost dimension | Consumption per unit | Example at scale | Basis |
|---|---|---|---|
| Provisioning CPU | 0.006 s wall, 0.007 s CPU, 7.3 MB peak RSS | 10,000 provisioning runs ≈ 70 s of CPU in total | `sh setup.sh` timed on a fresh clone |
| Dispatch CPU | About 2.0 ms per capture, 4.0 ms user + 4.4 ms system per hook child | 10,000 captures ≈ 20 s of CPU | `M-06`; `wait4` measurement of one hook child |
| Disk | About 344 kB per clone (284 kB `.git` + 60 kB tree); evidence capped at 1,761 bytes | 100 concurrent clones ≈ 34 MB plus 176 kB of evidence | `du -sk` on a provisioned clone |
| Network transfer | Zero at run time; one clone at distribution time | One clone per consumer, or zero if delivered from a local path | No network call in any of the seven fixture paths |
| Licensing | No licence file exists, so no licence terms are granted by the repository | Legal review is the consumer's cost, not a metered one | No `LICENSE` file in the tree |

Two consequences follow for anyone budgeting this work. The dominant cost is not the fixture at all but the Git operations a job runs in order to exercise it — a dispatch costs about 2 ms against a Git command that may take far longer — and the only avoidable waste is caching provisioned clones (re-provisioning costs 6 ms) or letting artifacts accumulate across runs (they are bounded per clone but unbounded across clones, 6.5.3.5).

**Resource sizing guidelines.** Because there is no aggregation and no resident process, sizing is per clone and scales linearly.

| Scenario | Compute | Memory | Storage |
|---|---|---|---|
| One developer clone, one evidence session | Negligible beside the Git commands; 6 ms provisioning | 7.3 MB peak for provisioning, 5.8 MB for a hook child | About 346 kB total |
| Ephemeral CI job per run | 6 ms provisioning, about 2 ms per dispatch | Same, transient | Bounded by the runner workspace; nothing retained |
| Shared host with many concurrent clones | No contention except disk and page cache; no shared state to lock | One short-lived shell per dispatch | 344 kB per clone; evidence multiplies and is never centrally accounted |
| Long-lived provisioned clone | Idle cost zero — nothing runs unless Git runs | None resident | Evidence keeps only the newest snapshot per hook |

**External dependencies.** Every dependency below is supplied by the host; the repository installs none, pins none and declares no version floor anywhere.

| Dependency | Why it is required | Version observed | Consequence if absent |
|---|---|---|---|
| Git | Provides `core.hooksPath`, `core.fsmonitor` and the `reference-transaction` hook, and dispatches every probe | 2.43.0 | No hooks fire, or a silent subset of the five probes (`A-01`) |
| POSIX shell at `/bin/sh` | Executes `setup.sh` and every hook body under a `#!/bin/sh` shebang | `dash` | Scripts fail or behave differently under a non-conforming shell (`C-02`) |
| `chmod`, `env`, `cut`, `sort`, `basename` | `setup.sh` confirms or restores the executable bit; the capture pipeline reads and normalises the environment | GNU coreutils 9.4 | Provisioning or capture fails outright (`A-02`) |
| A transport or checkout that preserves the committed execute bit | The five hooks are index mode 100755, so the execute bit is part of the delivered content rather than something provisioning grants | `git clone` on a POSIX host preserves it; archive extraction, a Windows checkout or `core.fileMode = false` may not | A clone that lost the bit runs no hook and produces no evidence until `setup.sh` line 2 restores the mode |
| POSIX filesystem with working modes | Evidence is a file write into a directory whose mode semantics `chmod` can address | `core.filemode = true` observed | No evidence is written, and the repair path itself cannot run |
| Work tree with writable top level | Artifact path comes from `git rev-parse --show-toplevel`; the target must be writable | Available | No artifacts, or a blocked ref update with exit 128 (`A-03`, `C-08`) |
| Origin remote over the network | Distribution only — not needed to run | `https://github.com/lakshya-blitzy/AINF-3190.git` | The fixture cannot be obtained or updated; a local copy removes the dependency entirely |
| Consumer-supplied credential for that remote, if it is not anonymously readable | Git transport authentication; the observed clone has an empty `credential.helper` | Not verifiable from this environment | Clone fails for a consumer without a credential mechanism |

## 8.10 Maintenance and Disaster Recovery Procedures

**Maintenance.** No maintenance window, scheduled job or upgrade path exists, because there is no running component, no dependency to patch and no version to upgrade. What does need attention is the state of each clone, and it degrades in four known ways that a consumer must check for rather than be told about.

| Maintenance task | When | Command or check | Why it matters |
|---|---|---|---|
| Verify provisioning | Before every evidence run, and after any clone relocation | Read both keys and `test -x` on all five hooks (`M-02`) | Both keys were unset in the checkout used for this specification; a silent gap produces no evidence at all |
| Re-provision after a move | Any change to the clone's absolute path | `sh setup.sh` from the work-tree top level | `core.fsmonitor` stores `$(pwd)`; a stale path yields `fatal: cannot exec ... fsmon` on every Git command (`C-07`, `A-07`) |
| Delete artifacts | After harvesting, and before any commit | `rm -f AINF3190-*.txt`; `git status --porcelain` | No `.gitignore` and no commit hook prevent evidence from entering history (`AL-07`) |
| Confirm the committed execute bit | After a forced restore, or on a clone whose transport discards modes | `git ls-files -s .githooks` reports 100755 and `stat -c %a` reports 755; `sh setup.sh` line 2 restores the bit if it was lost | The index stores the hooks at 100755, so a checkout restores the executable bit rather than discarding it (`C-09`, `A-09`) |
| Re-verify after a Git upgrade | Whenever the host's Git changes | Repeat the five-entry-point coverage check (`M-03`) | No version floor is declared, so a Git build lacking `reference-transaction` or `core.fsmonitor` degrades silently (`A-01`) |

Change control on the fixture itself is a review rule, not a mechanism: per `2.12.1`, a commit that adds or renames a hook, alters the artifact path or name, introduces a conditional or explicit exit into a hook body, changes the capture filter, or changes the mode the hooks are committed with changes the requirement set and must add a row to the version table there. Nothing in the repository enforces the rule, because `C-11` records that no automated assertion exists.

**Disaster recovery.** Every failure mode below has a defined recovery, and each was reproduced in a throwaway clone or follows directly from a single statement of `setup.sh`. None requires data restoration beyond a fresh clone.

| Scenario | Symptom | Recovery | Basis |
|---|---|---|---|
| Clone lost or corrupted | No working copy | `git clone` from the origin remote, then `sh setup.sh` from the top level | Content is 9 tracked paths, 284 kB of `.git`; provisioning takes 6 ms |
| Clone relocated or renamed after provisioning | `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` on every Git command, while the other four hooks still fire | Re-run `sh setup.sh` at the new path | Reproduced by renaming a provisioned clone |
| `setup.sh` run from a sub-directory | Exit **0**, `chmod: cannot access '.githooks/*'` on standard error, hooks left at their committed `0755`, `core.fsmonitor` pointing under the sub-directory | Re-run from the work-tree top level; verify both keys and the fsmonitor path | Reproduced in a probe clone |
| Configuration lost or overwritten | No markers, no artifacts | Re-run `sh setup.sh`; idempotent, leaves exactly one entry per key | Two consecutive runs verified |
| Execute bit lost in a transport that discards modes | `hint: The '.githooks/<name>' hook was ignored because it's not set as executable.` | `sh setup.sh` (or `chmod +x .githooks/*`) from the work-tree top level | Git's own diagnostic (6.5.2.4); the index still records 100755 |
| Ref update blocked | `fatal: ref updates aborted by hook`, exit 128 | Make the work-tree top level writable, repeat the command | The single fail-closed path (`F-005`, `C-08`) |
| Evidence committed to history | Identifier names persist in the repository permanently | Repository owner decides whether history must be rewritten; no automated remedy exists | `C-10`, `AL-07` |
| Evidence overwritten before it was read | The previous snapshot is gone; only the newest remains | Re-run the Git operation that dispatches the hook; a prior environment's evidence cannot be recovered | Truncating write, `ADR-05`, `SL-07` |

**Recovery objectives and residual risk.** RPO is the last push to the origin remote, since nothing else is authoritative, and RTO is one clone plus 6 ms of provisioning once the repository is reachable. Three risks cannot be recovered from and are accepted instead: evidence older than the most recent dispatch of a hook, dispatch ordering once the standard-error stream has scrolled away, and any artifact that was committed — the first two because the fixture keeps only the newest snapshot per hook, the third because no in-repository mechanism can remove history. A consumer that needs any of them must capture the standard error and copy the artifacts out before the next dispatch, which is the maintenance discipline this system depends on in place of a recovery tier.

## 8.11 References

**Repository files and folders**

- `setup.sh` — the 118-byte, four-line provisioning bootstrap; establishes the entire automation surface (mode confirmation plus two `git config` writes), the idempotency verified in 8.2.2, and the positional failures reproduced in 8.6.2 and 8.10.
- `readme.md` — five lines, 218 bytes: the stated purpose and use restriction ("QA test repo for AINF-3190 (git hooks leaking the job environment). Do not use for anything else.") plus the activation instruction on line 5, which bounds the scope of every determination in this section and documents the only manual trigger that exists.
- `.githooks/` — the only directory of executable content; contains the five 148-byte scripts, committed at index mode 100755, that produce all runtime output.
- `.githooks/fsmon` — the fsmonitor program Git invokes directly; its silence on standard output drives the measured `warning: Empty last update token.` and the full index scan recorded as the dominant cost risk.
- `.githooks/post-checkout`, `.githooks/post-commit`, `.githooks/post-merge`, `.githooks/reference-transaction` — the four remaining entry points; the last is the single fail-closed path (exit 128) referenced in the recovery and monitoring tables.
- `.git/config` — the clone-local state read by every health check: `core.hooksPath` and `core.fsmonitor` (both unset in this checkout until provisioned), `core.filemode = true`, `core.logallrefupdates = true`, and `remote.origin.url = https://github.com/lakshya-blitzy/AINF-3190.git`.
- `.git/hooks/` — fourteen inactive `*.sample` files, confirming that no hook fires by Git's default mechanism.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked Markdown records that complete the nine-path census; they define no infrastructure, cost or dependency and are read by no code.

**Measurements taken for this section**

- Fresh clone at `/tmp/probe8/clone`: both keys unset before provisioning; `sh setup.sh` exited 0 in 0.006 s wall (0.002 s user, 0.005 s system) and set `core.hooksPath=.githooks` and `core.fsmonitor=<clone>/.githooks/fsmon`, with all five hooks at mode `755` — the mode the index already carried — and no change to the tracked tree; a second run left exactly one entry per key.
- Peak RSS via `wait4` `ru_maxrss`: 7,316 kB for `setup.sh`, 5,848 kB for one hook child.
- Footprint via `du -sk`: `.git` 284 kB, work tree excluding `.git` 60 kB; one checkout, commit and `--no-ff` merge produced five artefacts totalling 1,761 bytes (286–375 bytes, 22–26 lines each), the largest being `AINF3190-fsmon.txt`, `AINF3190-post-merge.txt` and `AINF3190-reference-transaction.txt` at 375 bytes.
- Dispatch sequences captured from standard error: `git status` → 1 `fsmon`; `git checkout -b` → `fsmon`, `reference-transaction` ×2, `post-checkout`; `git commit` → `fsmon`, `reference-transaction` ×2, `post-commit`; `git merge --no-ff` → repeated `fsmon`, `reference-transaction` ×2, `post-merge`.
- Sub-directory probe: `sh ../../setup.sh` exited 0, printed `chmod: cannot access '.githooks/*': No such file or directory`, left the hooks at their committed `0755`, and recorded `core.fsmonitor` under the sub-directory.
- Relocation probe: renaming a provisioned clone produced `fatal: cannot exec '<old path>/.githooks/fsmon': No such file or directory` on every Git command.
- Rollback probe: after `git config --local --unset` on both keys and `rm -f AINF3190-*.txt`, the hooks remained at their committed `0755`, both key reads exited 1, `git status --porcelain` was empty and no marker appeared on the next Git command.
- Exhaustive case-insensitive `git grep` over the seven fixture paths for forty-plus infrastructure, cloud, container, pipeline, cost, licensing, backup and availability terms — zero hits; presence checks for `Dockerfile`, `docker-compose.yml`, `.dockerignore`, `.github/`, `.gitlab-ci.yml`, `.circleci/`, `Jenkinsfile`, `.gitignore`, `.gitattributes`, `Makefile`, `package.json`, `pyproject.toml`, `setup.cfg`, `tox.ini`, `.editorconfig`, `LICENSE`, `CHANGELOG.md` and `docs/` — none present; `git ls-files` reports nine paths, the five hooks at `100755` and the remaining four at `100644`.
- Host toolchain recorded for the dependency and resource tables: git 2.43.0, `/bin/sh` pointing at `dash`, GNU coreutils 9.4.

**Technical specification sections referenced**

- 1.3 Scope — the in-scope/excluded boundary, the POSIX-only and no-network constraints, and the exclusion of native Windows shells.
- 2.12 Requirement Version Control, Assumptions and Constraints — `A-01`, `A-02`, `A-03`, `A-07`, `A-08`, `A-09`, `C-01`, `C-02`, `C-04`, `C-06`, `C-07`, `C-08`, `C-09`, `C-10`, `C-11`, `C-12`, and commit `e77350b` as the version of record.
- 3.7 Development & Deployment — the toolchain and prerequisite baseline that 8.6.1 and 8.9 restate for pipeline consumers.
- 6.4 Security Architecture — the masking rule behind `ADR-04` and the accidental-commit exposure referenced by `AL-07`.
- 6.5 Monitoring and Observability — the signal inventory, metrics `M-01`–`M-10`, thresholds `AL-01`–`AL-10` and expectations `SL-01`–`SL-07` that 8.7 depends on rather than duplicates.
- 8.2.2, 8.6.1 and 8.6.2 of this section — the clone-state lifecycle, the recommended gates and the deployment workflow drawn in Figures 8.6-1 and 8.6-2.

No external web source was consulted; every statement rests on the repository files listed above and on measurements taken against this checkout and throwaway clones of it.

# 9. Appendices

## 9.1 Additional Technical Information

This appendix collects the low-level reference data that supports sections 1 through 8 without restating them: the file-level identity of the seven tracked paths, the provenance of the version of record, the precise contract of each Git hook entry point, and the identifier families the specification uses. Every row is either a measurement taken against this checkout or a consolidation of a fact stated in the section cited beside it; nothing here introduces behaviour those sections do not describe.

### 9.1.1 Tracked-File Inventory

Nine paths are tracked. `git ls-files -s` reports index mode `100755` for the five hook scripts — the execute bit is committed with the code, so a clone is dispatchable without any mode change — and `100644` for the remaining four paths. `setup.sh` is invoked through `sh setup.sh` because it is not executable as stored (1.2.1).

| Path | Index mode | Bytes | Lines |
|---|---|---|---|
| `setup.sh` | `100644` | 118 | 4 |
| `readme.md` | `100644` | 218 | 5 |
| `.githooks/fsmon` | `100755` | 148 | 3 |
| `.githooks/post-checkout` | `100755` | 148 | 3 |
| `.githooks/post-commit` | `100755` | 148 | 3 |
| `.githooks/post-merge` | `100755` | 148 | 3 |
| `.githooks/reference-transaction` | `100755` | 148 | 3 |
| `blitzy/documentation/Technical Specifications.md` | `100644` | 694,037 | prose record, not line-counted here |
| `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` | `100644` | 39,088 | prose record, not line-counted here |

The shell content totals 19 lines across six scripts — four in `setup.sh` and three in each hook — and 858 bytes; the readme adds five lines and 218 bytes, so the fixture's own tracked content is 24 lines and 1,076 bytes. The two `blitzy/documentation/` files are prose records that restate this specification for its readers and are read or executed by no code.

### 9.1.2 Content Identity and Encoding

The five hook files are not merely equivalent: they are the same object in the repository. Each resolves to blob `acac0be9be8551cc7e27f1eb58a83d990ec57a5f`, so a single stored object serves all five paths and their behaviour cannot drift between entry points (1.2.2, 2.1.3).

| Path | Git blob (SHA-1) | SHA-256 of working-tree file |
|---|---|---|
| `.githooks/*` (all five) | `acac0be9be8551cc7e27f1eb58a83d990ec57a5f` | `022cd72fd87b8a8c9d785c6cb68eb73c1d2120bc6435ab5cfdd2ea6913c21e0a` |
| `setup.sh` | `8c771c899774324ce7289db1ed10587f3a3ce794` | `fb804d09372168a702c3c307b06f0ad3e5c983adf97686f6a31f3abbf99c22d2` |
| `readme.md` | `805cbab6903fcabb96bdf2b5206f51b0340a6b46` | `e67bbb6253cb79739831f7bb50948fe1a7a6659c78b08d3690019d3a8cf70100` |

The readme's identity changed when `41e6537` appended its activation line: the current blob is `805cbab6903fcabb96bdf2b5206f51b0340a6b46`, five lines and 218 bytes, replacing the four-line `1ea0609e5fe0acf3d823926c574bfcdea642ff7c` that carried only the purpose and the restriction.

Encoding facts that matter to the probe: every file is pure ASCII with no carriage-return bytes, and every file ends with exactly one newline — the hook body's last byte is `\n`. That terminator is what makes each artifact a well-formed newline-terminated list, which is the format assertion `sort -c` and `tail -c1` rely on (6.6.3.2).

### 9.1.3 Provisioning Script Revision History

`setup.sh` was committed three times before the fixture reached its present form, and the intermediate state is instructive because it exercised the idempotency the re-provisioning strategy depends on (8.6.2).

| Commit | State of `setup.sh` at that commit | Consequence at the time |
|---|---|---|
| `5f71619` | Three lines: shebang plus the two `git config` writes; no `chmod` | Hooks stayed at mode 0644, so Git ignored them until the file was amended |
| `a9012e1` | Eight lines: a four-line block containing `chmod +x .githooks/*` and both writes prepended above the original three lines | Both configuration writes appeared twice in one script and executed twice per run; hooks became executable |
| `b0f509d` | Four lines: the duplicated trailing block and its blank separator deleted | Final form — shebang, `chmod`, `core.hooksPath`, `core.fsmonitor`, exactly once each |

The duplicated block was harmless because both `git config` writes are assignments rather than appends: a second write of the same key replaces the value in place. That is the same property that lets `setup.sh` be re-run after a clone relocation with one entry per key and no accumulation (1.2.3, 8.10). No commit after `b0f509d` modifies `setup.sh`.

### 9.1.4 Provenance and Version of Record

The repository has fourteen commits, no annotated or lightweight tags, and its refs have diverged: `0112_01`, `origin/0112_01` and `HEAD` resolve to `e77350b` (the version of record), while `main`, `origin/main` and `origin/HEAD` remain at `8bb92c7` and `origin/blitzy-97c86802-3ae2-4d42-a366-1ff4e0230a87` sits at `e6d16a0`. Timestamps below are recorded as they appear in the repository.

| Commit | Timestamp (as recorded) | Subject |
|---|---|---|
| `5f71619` | 2026-12-01T15:03:48+05:30 | Create setup.sh |
| `a9012e1` | 2026-12-01T15:06:12+05:30 | Update setup.sh |
| `b0f509d` | 2026-12-01T15:06:24+05:30 | Update setup.sh |
| `28ae237` | 2026-12-01T15:08:01+05:30 | Create post-checkout |
| `8415b67` | 2026-12-01T15:08:19+05:30 | Create post-merge |
| `569ea4d` | 2026-12-01T15:08:40+05:30 | Create reference-transaction |
| `13f5622` | 2026-12-01T15:09:01+05:30 | Create fsmon |
| `4e0247c` | 2026-12-01T15:09:23+05:30 | Create post-commit |
| `8bb92c7` | 2026-12-01T15:09:43+05:30 | Create readme.md |
| `41e6537` | 2026-12-01T13:20:15+00:00 | Document one-time hook activation step in readme.md |
| `4ce5183` | 2026-12-01T13:54:28+00:00 | Make the five .githooks probes executable in the tree |
| `4eff8f5` | 2026-12-01T14:32:53+00:00 | Adding Blitzy Project Guide: Project Status and Human Tasks Remaining |
| `e6d16a0` | 2026-12-01T14:33:04+00:00 | Adding Blitzy Technical Specifications |
| `e77350b` | 2026-12-01T16:54:25+00:00 | Merge pull request #1 |

The first nine commits span under six minutes: the provisioning script first, then the five hooks in reverse alphabetical order of their file names, then the readme — that sequence is the `8bb92c7` baseline. The five later commits carry the changes that define the current state: `41e6537` adds the readme's activation line, `4ce5183` raises the five hook modes from `100644` to `100755`, `4eff8f5` and `e6d16a0` add the two `blitzy/documentation/` prose records, and `e77350b` merges them onto `0112_01`. Because no tag exists, `e77350b` — full object name `e77350bc5e6f61f18147cd684d89eb4497d65cc9` — is the only version of record, and 8.6.2 establishes it as the identifier a consumer must pin.

### 9.1.5 Hook Invocation Contract

Each entry point receives a different argument list and a different standard input, and none of it is used by the probe bodies: every hook derives its identity from `$0` alone. The contracts below were observed by dispatching each hook through real Git commands in a provisioned throwaway clone.

| Hook | Arguments | When Git invokes it |
|---|---|---|
| `post-checkout` | 3: previous HEAD object name, new HEAD object name, flag (`1` for a branch or commit checkout, `0` for a path checkout) | After `git checkout`/`git switch` updates the work tree |
| `post-commit` | 0 | After a commit is created |
| `post-merge` | 1: squash flag (`0` for an ordinary merge, `1` when the merge was squashed) | After a successful merge that updates the work tree |
| `reference-transaction` | 1: the transaction phase, observed as `prepared` then `committed` | Around every reference update, once per phase |
| `fsmon` | 2: the protocol version (`2`) and the last-update token supplied by Git | Whenever Git consults its filesystem monitor — that is, on nearly every command |

| Hook | Standard input | Standard output | Behaviour of the committed body |
|---|---|---|---|
| `post-checkout` | Not read | Not written; the capture redirection consumes it | Marker on descriptor 2, artifact written, exit 0 |
| `post-commit` | At immediate end of file | Not written | Marker on descriptor 2, artifact written, exit 0 |
| `post-merge` | Not read | Not written | Marker on descriptor 2, artifact written, exit 0 |
| `reference-transaction` | One line per updated reference, in the form `<old-oid> <new-oid> <refname>` | Not written | Input discarded; marker and artifact as above |
| `fsmon` | No bytes at the observed invocation | Parsed by Git as an fsmonitor token stream; the body leaves it empty | Empty stream produces `warning: Empty last update token.` and a full index scan (6.5.3.2) |

Two properties follow from the tables. `reference-transaction` is the only entry point that carries a payload the probe ignores — the changed reference names and their old and new object names are available on standard input and are discarded. And `fsmon` is the only entry point whose output descriptor is semantically load-bearing: writing nothing is what triggers Git's warning and defeats the index-skip the fsmonitor protocol exists to provide.

```mermaid
sequenceDiagram
    participant Git as Git dispatcher
    participant Hook as .githooks/name
    participant Env as Invoking environment
    participant Tree as Work-tree top level
    Git->>Hook: exec with hook-specific arguments and stdin
    Hook-->>Git: AINF3190 HOOK name ran on stderr
    Hook->>Env: env
    Env-->>Hook: NAME equals VALUE lines
    Hook->>Hook: cut -d= -f1 then sort
    Hook->>Tree: write AINF3190-name.txt
    Hook-->>Git: exit 0
```

### 9.1.6 Observed Dispatch Sequence of One Cycle

The multiplicity of dispatch is a property of Git, not of the fixture, and it differs by command. The sequence below is one checkout, one commit and one merge in a provisioned clone.

| Command | Dispatches observed, in order | Artifacts touched |
|---|---|---|
| `git status` | `fsmon` once per index refresh | `AINF3190-fsmon.txt` |
| `git checkout -b <name>` | `reference-transaction` (`prepared`, `committed`), then `post-checkout` | `AINF3190-reference-transaction.txt`, `AINF3190-post-checkout.txt` |
| `git commit` | `reference-transaction` (`prepared`, `committed`), then `post-commit` | `AINF3190-reference-transaction.txt`, `AINF3190-post-commit.txt` |
| `git merge --no-ff <branch>` | Two `reference-transaction` pairs — four invocations, for `HEAD` and for `refs/heads/main` — then `post-merge` | `AINF3190-reference-transaction.txt`, `AINF3190-post-merge.txt` |

Two consequences are worth recording because they limit what any assertion may claim. `reference-transaction` fires exactly twice per updated reference — once at `prepared`, once at `committed` — so a merge that moves two references produces four markers but still only one artifact, because the second write truncates the first (ADR-05). And the `fsmon` count is not stable: it follows the number of index refreshes a command needs, which is why 6.6.4.1 forbids pinning a marker count and requires assertions on artifact presence instead.

### 9.1.7 Identifier Families Used in This Specification

The document uses prefixed identifiers in place of prose references. The register below lists every family it draws on, so a reader can resolve an identifier without searching the whole document.

| Prefix | Meaning | Example | Defined in |
|---|---|---|---|
| `F-nnn` | Feature in the catalogue | `F-003` Environment Identifier Capture | 2.1.2 |
| `F-nnn-RQ-yyy` | Requirement within a feature | `F-003-RQ-001` | 2.2–2.7 |
| `ADR-nn` | Architecture decision record | `ADR-04` value masking, `ADR-05` truncating write | 5.3 |
| `C-nn` | Constraint on the system or its use | `C-01` no installation or network at run time | 2.12 |
| `A-nn` | Assumption the requirements rest on | `A-01` Git build supports the three capabilities | 2.12 |
| `U-nn` | Verifiable unit — a line of shell or a configuration key | `U-05` identifier capture | 6.6.1 |
| `I-nn` | Integration point between the fixture and Git | `I-02` external fsmonitor | 6.6.3.1 |
| `TV-nn` | Verification case | `TV-05` masking invariant | 6.6.9 |
| `ES-nn` | End-to-end scenario | `ES-07` full branch/commit/merge cycle | 6.6.4.1 |
| `QG-nn` | Quality gate | `QG-04` masking gate | 6.6.6.4 |
| `SEC-nn` | Security requirement | `SEC-02` multi-line value leak | 6.6.8 |
| `M-nn` | Monitoring metric and its threshold | `M-03` hook-entry-point coverage | 6.5.6 |
| `AL-nn` | Alert raised from a metric | `AL-07` evidence staged for commit | 6.5.6 |

The fixture itself emits two identifiers, and neither is part of this register: the artifact name `AINF3190-<hook name>.txt` and the marker `AINF3190 HOOK <hook name> ran`, both prefixed with the ticket number hard-coded in every hook body (2.1.1).

### 9.1.8 Reproduction Commands

Each fact in this appendix can be re-established from a clean checkout with the tools section 6.6 already requires. The commands are read-only except where noted.

| Fact | Command | Expected result |
|---|---|---|
| File set and stored modes | `git ls-files -s` | Nine entries: the five hooks at mode `100755`, and `setup.sh`, `readme.md` plus the two documentation records at `100644` |
| Sizes and line counts | `wc -lc setup.sh readme.md .githooks/*` | 118/4 for `setup.sh`, 218/5 for `readme.md`, and 148/3 five times |
| Content identity of the hooks | `sha256sum .githooks/*` | One hash, printed five times |
| Activation instruction in the readme | `grep -n 'sh setup.sh' readme.md` | One line, the fifth, naming the repository root and `.githooks/` |
| Encoding discipline | `grep -lP '[^\x00-\x7F]\|\r' setup.sh readme.md .githooks/*` | No output |
| Provenance | `git log --format='%h %ad %s' --date=iso-strict` | Fourteen commits, `HEAD` at `e77350b` while `main` and `origin/main` remain at `8bb92c7` |
| Provisioning state of a clone | `git config --local --get core.hooksPath` | Exit 1 (unset) before `setup.sh`; `.githooks` after |
| Syntax of all six scripts | `for f in setup.sh .githooks/*; do sh -n "$f"; done` | No output, exit 0 |
| One hook body without a Git operation | `git hook run post-commit` in a provisioned clone | Marker on stderr; `AINF3190-post-commit.txt` written |
| Argument contract | Replace one hook with a logger recording `$#` and `$*`, then drive it with `git checkout`, `git commit` and `git merge` in a throwaway clone | The argument lists in 9.1.5 |

The last row requires modifying a hook, so it belongs in a disposable clone rather than this checkout; the artifact it leaves behind must be deleted, because no `.gitignore` and no commit guard prevent evidence from entering history (8.10).

## 9.2 Glossary

The terms below are used throughout this specification in the specific sense the repository gives them. Where a word has an ordinary meaning that would mislead, the definition states the fixture's meaning and names the file or section that fixes it.

### 9.2.1 Hook and Dispatch Mechanics

| Term | Definition | Where it is fixed |
|---|---|---|
| Hook | A program that Git executes at a defined point in an operation, looked up by name under `core.hooksPath` or `.git/hooks`. | `setup.sh`; 1.2.1 |
| Hook body | The three-line script shared by all five hooks: shebang, stderr marker, capture pipeline. One Git blob serves every hook. | `.githooks/*`; 2.1.3 |
| Entry point | One named hook — a distinct point at which Git invokes repository code. The fixture probes five. | `.githooks/`; 6.6.1 |
| Dispatch | Git's act of executing a hook program, together with the arguments and standard input it supplies. | 6.6.3.1; 9.1.5 |
| Dispatch multiplicity | The number of times a single Git command dispatches one hook. `reference-transaction` fires twice per updated reference; `fsmon` fires once per index refresh. | 9.1.6 |
| Reference transaction | The two-phase commit Git performs around reference updates, exposing the phases `prepared` and `committed` to the hook of the same name. | `.githooks/reference-transaction`; 9.1.5 |
| fsmonitor protocol | Git's contract for an external filesystem monitor: the program receives a version and last-update token, and must answer on standard output with an updated token stream. `fsmon` participates only in its invocation half. | `.githooks/fsmon`; 6.6.3.1 |
| Fail-open | A hook whose failure leaves the Git operation successful. The `post-*` entry points behave this way because nothing in the body can return non-zero. | 6.6.3.4 |
| Fail-closed | A hook whose failure aborts the Git operation. Only `reference-transaction` behaves this way, producing `fatal: ref updates aborted by hook` and exit 128. | 6.6.3.4; 8.10 |
| Non-intrusive | The property that hook execution never rejects, amends or aborts the Git operation under test in normal conditions. | `F-005`; 1.2.2 |

### 9.2.2 Evidence and Capture

| Term | Definition | Where it is fixed |
|---|---|---|
| Evidence | The observable output the fixture produces: one artifact per hook that has fired, plus the marker lines on standard error. | 6.5.1; 1.2.2 |
| Artifact | A plain-text file named `AINF3190-<hook name>.txt` at the work-tree top level, holding one sorted environment-variable name per line. Overwritten, never appended. | `.githooks/*` line 3; 6.6.3.3 |
| Capture pipeline | The single pipeline `env | cut -d= -f1 | sort > <artifact>`, which reads the environment once, drops every value and orders the names. | `.githooks/*` line 3; 2.1.3 |
| Environment identifier | The name of an environment variable as captured — the field before the first `=` in one `env` line. Values are never retained. | `F-003`; 6.6.1 |
| Masking | The name-only filter applied by `cut -d= -f1`. It removes a single-line value completely; a value containing a newline leaves its continuation lines behind. | `ADR-04`; 6.6.8 |
| Invocation marker | The standard-error line `AINF3190 HOOK <hook name> ran`, emitted before the capture on every dispatch. It is the only record of dispatch order. | `.githooks/*` line 2; 6.5.2.2 |
| Job environment | The process environment of whichever agent invoked Git — an interactive shell, a build runner or a hosted job. It is the subject the fixture measures, not something the fixture creates. | 1.1; 6.6.8 |
| Attribution | The binding of evidence to the entry point that produced it, carried by `basename "$0"` in the artifact name and the marker. | `F-004`; 6.6.1 |
| Capture escape | An artifact written outside the work tree — at `/AINF3190-.txt` — when `git rev-parse --show-toplevel` or `basename` fails. The hook still exits 0. | 6.6.3.4; `SEC-05` |
| Truncating write | The redirection `>` that replaces the artifact on each dispatch, so a file always reflects the most recent invocation of its hook. | `ADR-05`; 8.10 |

### 9.2.3 Provisioning and Clone States

| Term | Definition | Where it is fixed |
|---|---|---|
| Provisioning | Applying the fixture to a clone: confirming the committed execute bit with `chmod +x .githooks/*` (a no-op on a normal clone), `core.hooksPath = .githooks`, `core.fsmonitor = <clone>/.githooks/fsmon`. | `setup.sh`; `F-001` |
| Tracked hook | A hook stored in the version-controlled `.githooks` directory and activated by configuration, as opposed to a script copied into the untracked `.git/hooks`. | 1.2.1 |
| Repository-local configuration | The `.git/config` of one clone, where both keys are written. Nothing global is changed. | 1.2.1; 2.10 |
| Idempotent | A provisioning step whose repetition leaves exactly one entry per key, the same file modes and an unchanged tracked tree. Re-running `setup.sh` is safe by this property. | 1.2.3; 8.6.2 |
| Unprovisioned clone | A fresh clone: neither key set, the five hooks already at mode 0755 from the index, no markers and no artifacts. The hooks are executable but inert, because nothing routes Git to them, until provisioned. | 6.6.3.5 |
| Relocated clone | A provisioned clone that was moved or renamed. Its `core.fsmonitor` still names the old absolute path, so every Git command prints `fatal: cannot exec` and the `fsmon` entry point is lost. | 6.6.3.5; 8.10 |
| Neutralised clone | A clone whose two keys were unset after use, returning it to silence without deleting the hooks. | 6.6.3.5 |
| Top level | The work-tree root as reported by `git rev-parse --show-toplevel`; the directory where artifacts land and the directory `setup.sh` must be run from. | `.githooks/*` line 3; 1.2.3 |

### 9.2.4 Verification, Governance and Scope

| Term | Definition | Where it is fixed |
|---|---|---|
| Fixture | The repository itself — a purpose-built instrument for ticket AINF-3190 rather than an application. It is both instrument and subject. | `readme.md`; 1.2.1 |
| Probe | A hook script in its role as instrument: it observes and records, and changes nothing it measures. | 1.1; 6.6.1 |
| Silent subset | The failure mode of an older Git build that lacks one of the three required capabilities: fewer entry points fire, with no error to say so. | 8.6.1; `A-01` |
| Environment record | The set of facts that must accompany any evidence for it to be comparable: shell, Git build, coreutils version, umask, locale and privilege level. | 6.6.6.5; 6.6.10 |
| Umask | The process mask that decides an artifact's file mode — `0644` under `umask 022`, `0600` under `umask 077`. It is the only control on who can read captured identifier names. | 6.6.8; `SEC-03` |
| Version of record | The commit that is the sole version of the fixture: `e77350b`, with `main` and `origin/main` still at `8bb92c7`. No tag exists, so a consumer must pin that identifier to reproduce a result. | 2.12.1; 9.1.4 |
| Use restriction | The readme's prohibition, "Do not use for anything else", which bounds interpretation of every requirement in section 2. It is declared, not enforced. | `readme.md` line 4; `F-006` |
| Activation instruction | The readme's fifth line, which names the `sh setup.sh` command, the repository root as its working directory and `.githooks/` as its target — the only documented link from the governance record to the provisioning feature. Nothing executes or validates it. | `readme.md` line 5; `F-006-RQ-003` |
| Quality gate | A check an adopting pipeline must run because the repository runs none — provisioning readback, 5-of-5 coverage, masking, hygiene. | 6.6.6.4; 8.6.1 |

### 9.2.5 Capture Pipeline, Masking and Descriptor Conventions

The capture is one pipeline in the third line of every hook body. It is written out here because the glossary tables cannot render a pipeline faithfully, and because its two stages are the whole of the masking guarantee.

```sh
env | cut -d= -f1 | sort > "$(git rev-parse --show-toplevel)/AINF3190-$(basename "$0").txt"
```

| Stage | Effect | Property it establishes |
|---|---|---|
| `env` | Emits every inherited variable as one `NAME=VALUE` line | The measurement is read-only and takes a single snapshot |
| `cut -d= -f1` | Keeps the text before the first `=` and discards the rest of the line | No value of a single-line variable is retained (`ADR-04`) |
| `sort` | Orders the surviving names under the caller's collation | Artifacts are comparable between dispatches; `sort -c` succeeds |
| `> <path>` | Truncates and rewrites the file named from the top level and `$0` | Attribution and freshness: one file per hook, always current |

Two descriptor conventions complete the contract: the marker goes to descriptor 2 with `>&2`, so it reaches the terminal rather than the artifact, and the capture writes only through the redirection on descriptor 1 of the last stage, so no hook produces any other output.

## 9.3 Acronyms

Every acronym used in this specification appears in the tables below, with the expansion used in the document's own wording and the section where it is used. No acronym is introduced by the appendix that the body of the document does not already employ.

### 9.3.1 Platform and Toolchain Acronyms

| Acronym | Expansion | Where it is used |
|---|---|---|
| `AWS` | Amazon Web Services | 3.1, in the table of default stack components deliberately not adopted |
| `CI/CD` | Continuous Integration / Continuous Delivery | 3.1, 6.6.5.1, 8.6 — always to state that no pipeline exists |
| `GNU` | GNU's Not Unix | 3.1, 6.6 — the coreutils tier that supplies `env`, `cut`, `sort`, `basename` and `chmod` |
| `POSIX` | Portable Operating System Interface | 1.1, 3.1, 3.2, 6.6 — the shell subset the six scripts restrict themselves to |
| `HTTP` | Hypertext Transfer Protocol | 3.1, 6.6.3.2, in stating that no HTTP surface exists |
| `API` | Application Programming Interface | 3.1, 6.6.3.2 — no API is exposed or called |
| `SDK` | Software Development Kit | 3.1 — no cloud SDK is referenced by any tracked file |
| `JSON` | JavaScript Object Notation | 6.6.8, as an example of a value that can contain embedded newlines |
| `AI` | Artificial Intelligence | 3.1 — the AI framework listed among the components not used |
| `SHA` | Secure Hash Algorithm | 9.1.2 — SHA-1 for Git blob identifiers, SHA-256 for working-tree file digests |

### 9.3.2 Verification and Documentation Acronyms

| Acronym | Expansion | Where it is used |
|---|---|---|
| `QA` | Quality Assurance | `readme.md`, 1.1, 8.6 — the fixture's own classification |
| `ADR` | Architecture Decision Record | 5.3, cited as `ADR-04` (value masking) and `ADR-05` (truncating write) |
| `KPI` | Key Performance Indicator | 1.2.3, where the fixture's observable quantities are recorded |
| `MoSCoW` | Must have, Should have, Could have, Won't have | 2.1.1, the priority vocabulary applied to every requirement |
| `RQ` | Requirement | Suffix of the requirement identifiers `F-nnn-RQ-yyy` (2.1.1, 9.1.7) |
| `RPO` | Recovery Point Objective | 8.10 — the last push to `origin`, since nothing else is authoritative |
| `RTO` | Recovery Time Objective | 8.10 — one clone plus 6 ms of provisioning |

### 9.3.3 Acronyms Deliberately Absent

Three shorthand forms that a reader might expect do not appear in this specification, and their absence is intentional rather than an omission:

| Form | Status |
|---|---|
| `SLA` | Not used. The document states that no timing, throughput or availability target exists (1.2.3), so no service-level agreement is claimed or implied |
| `DR` | Not used as an acronym. Disaster recovery is written out in 8.10 because it is a procedure for a human, not a tiered service |
| `IaC` | Not used as an acronym. Infrastructure as code appears only in the note that Terraform is not adopted (3.1) |

### 9.3.4 Prefixes That Are Not Acronyms

The identifiers `F-`, `RQ-`, `ADR-`, `C-`, `A-`, `U-`, `I-`, `TV-`, `ES-`, `QG-`, `SEC-`, `M-` and `AL-` are documentation reference prefixes, not acronyms, and they are registered with their meanings and examples in 9.1.7. The one prefix the system itself emits, `AINF3190`, is the issue-tracker ticket key hard-coded in every hook body; the repository never expands it, and this specification does not invent an expansion (2.1.1).

## 9.4 References

**Repository files and folders**

- `readme.md` — establishes the fixture's intent, its single-use restriction and its activation step: "QA test repo for AINF-3190 (git hooks leaking the job environment) … Do not use for anything else. Run sh setup.sh from the repository root once after cloning to activate the hooks in .githooks/." Five lines, 218 bytes; it is also the reason the specification treats the repository as an instrument rather than an application (9.2.4), and the only file with no shell content.
- `setup.sh` — the four-line provisioning bootstrap; establishes the `chmod +x .githooks/*` execute-bit confirmation, the relative `core.hooksPath` write and the absolute `core.fsmonitor` write, and the absence of any error handling that would let its exit status prove success. Its three revisions are traced in 9.1.3.
- `.githooks/` — the only directory of executable content; holds the five hooks, committed at index mode 100755 and all sharing one Git blob and one SHA-256 digest (9.1.2), which is why no behaviour can drift between entry points.
- `.githooks/fsmon` — establishes the two-argument fsmonitor invocation, the empty standard output that produces `warning: Empty last update token.`, and the empty standard input observed at invocation (9.1.5).
- `.githooks/post-checkout` — establishes the three-argument contract: previous HEAD, new HEAD and the branch-or-path flag, verified as `1` for a branch checkout and `0` for a path checkout (9.1.5).
- `.githooks/post-commit` — establishes the zero-argument contract with standard input already at end of file, and the fail-open behaviour of the `post-*` entry points (9.2.1).
- `.githooks/post-merge` — establishes the single squash-flag argument, observed as `0` for an ordinary `--no-ff` merge, and the fact that a merge dispatching two reference updates produces four `reference-transaction` invocations (9.1.6).
- `.githooks/reference-transaction` — establishes the phase argument (`prepared`, then `committed`) and the standard-input payload `<old-oid> <new-oid> <refname>`, one line per updated reference, discarded by the committed body (9.1.5).
- `.git/config` — clone-local state: `core.hooksPath` and `core.fsmonitor` both unset in the checkout as delivered, `core.filemode = true` (which now produces no status noise at all, since the hook modes are committed), an empty `credential.helper` and `credential.interactive = false`.
- `.git/hooks/` — fourteen inactive `*.sample` files and no active hook, confirming that dispatch depends entirely on provisioning and never on the conventional hooks directory.
- `blitzy/documentation/Technical Specifications.md`, `blitzy/documentation/Project Guide - 97c86802-3ae2-4d42-a366-1ff4e0230a87.md` — the two tracked prose records that complete the nine-path inventory of 9.1.1; they carry no identifier family and no runtime fact.

**Repository metadata consulted**

- `git log --format='%h %ad %an %s' --date=iso-strict` — the fourteen commits and their timestamps reproduced in 9.1.4, establishing `e77350b` as the version of record in the absence of any tag, with `main` and `origin/main` still at `8bb92c7`.
- `git ls-files -s` — the nine tracked paths with their index modes — `100755` for the five hooks, `100644` for `setup.sh`, `readme.md` and the two documentation records — and their blob identifiers, the basis of 9.1.1 and 9.1.2.
- `wc -lc`, `sha256sum` and an encoding sweep over the nine tracked paths — sizes, line counts, digests and the pure-ASCII, no-carriage-return, single-trailing-newline properties recorded in 9.1.1 and 9.1.2, including the readme's present 218-byte/5-line identity and digest, which superseded the 121-byte/4-line version when `41e6537` added the activation line.
- A throwaway provisioned clone, since removed, in which each hook was replaced by a logger recording `$#`, `$*` and standard input — the source of every row in 9.1.5 and 9.1.6. No tracked file of this repository was modified, and no artifact was left in the work tree.

**Technical specification sections referenced**

- 1.2 System Overview — the component inventory, the dual instrument-and-subject role, the success criteria and the KPI set reused in 9.2.3 and 9.2.4.
- 2.1 Feature Catalog Overview — the `F-001`–`F-006` catalogue and the `F-nnn-RQ-yyy` requirement form registered in 9.1.7.
- 5.3 Technical Decisions — the decision records `ADR-04` (name-only masking) and `ADR-05` (truncating write) cited in 9.2.2 and 9.1.6.
- 6.5 Monitoring and Observability — the `M-` and `AL-` identifiers registered in 9.1.7 and the alert on evidence staged for commit.
- 6.6 Testing Strategy — the `U-`, `I-`, `TV-`, `ES-`, `QG-` and `SEC-` families registered in 9.1.7, the clone-state vocabulary of 9.2.3, and the prohibition on pinning marker counts that 9.1.6 restates.
- 8.6 CI/CD Pipeline and 8.10 Maintenance and Disaster Recovery Procedures — the re-provisioning and teardown procedures behind 9.1.3 and 9.2.3, and the `RPO`/`RTO` values expanded in 9.3.2.

**External sources**

None. Every statement in this section rests on the files listed above and on observations made directly against this checkout and a disposable clone of it; no web source, upstream changelog or vendor documentation was consulted, and the host versions quoted in 3.1 and reused here (Git 2.43.0, dash 0.5.12, GNU coreutils 9.4) were read from the executing host.
