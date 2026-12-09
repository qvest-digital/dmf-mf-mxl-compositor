# dmf-mf-mxl-compositor - working rules

Builds one container image carrying the MXL mosaic compositor and its
companion binaries. Nothing else ships from here.

## STOP. Use a git worktree.

Before any mutation -- edit, write, commit, branch create, push, `gh pr
create` -- set up a dedicated worktree first. No change is small enough to
skip it: typos, one-line fixes and edits to this file all require it.
Multiple sessions work this tree in parallel, and two writers in one checkout
corrupt staging state and lose work.

Worktrees live under `<repo>/.claude/worktrees/`, nowhere else.

    git fetch origin
    id=$(openssl rand -hex 4)
    git worktree add .claude/worktrees/<topic>-$id -b <topic> origin/main
    cd .claude/worktrees/<topic>-$id

The main checkout is read-only: `git log`, `git diff`, `git status`, grep,
find, reading files. Anything touching the index, working tree, branch list or
remote happens in the worktree.

## Boundaries

- This repository builds an image. The Helm chart that deploys it and the
  `MediaFunctionClass` that registers it live in `dmf-catalog`. Never add a
  chart, a manifest or a Kubernetes object here.
- No deployment topology in this tree. No cluster names, addresses,
  namespaces, or assumptions about who consumes the image. Describe what a
  binary does and what it needs; the downstream choice is not this
  repository's to characterise.
- This repository is public. No internal environment detail, no ticket
  references, no private repository names, no notes left over from a working
  session.

## go-mxl lock-step

`ARG GO_MXL_TAG` selects both base images. MXL's
domain protocol requires every reader and writer sharing a domain to load a
byte-identical `libmxl.so`; a mismatch surfaces as `MXL_ERR_UNKNOWN` from
`mxlCreateFlowReader`, or as grains that read as garbage. A bump that
changes `/opt/libmxl/lib/libmxl.so*` of the runtime image breaks every other
process on the same domain until it loads the same library; one that leaves
the library byte-identical is local to this image. Renovate proposes the bump;
compare the library of the old and new runtime image before accepting it.

`ARG NVNMOS_REF` pins the NvNmos commit the NMOS Node is built from, and
names the libnvnmos image the build workflow publishes when it is missing.
It is independent of `GO_MXL_TAG`: libnvnmos does not link libmxl.

The MXL headers and `libmxl.so` come from the base image, under
`/opt/libmxl`.

## Voice

- Terse. Say the thing, stop. No preamble, no recap, no restating the task.
- No filler adjectives (robust, seamless, powerful, comprehensive). State what
  the code does, not how good it is.
- Comments explain *why*, not *what*. Delete comments that restate the code.
  Do not narrate what was tried first or what failed.
- Treat comments and docs as a whole rather than appending to them. Revalidate
  against the code and remove anything stale.
- Write declarative facts. No personal pronouns, no addressing a reader.
- ASCII only: `-`, `--`, `"`, `'`, `->`, `...`. No em-dash, no typographic
  quotes, no arrows, no emoji. Applies to code, comments, docs, commit
  messages and PR descriptions.

## Commits

Conventional commits, imperative, subject <= 72 chars, body wrapped at 72. The
type drives the version bump and the changelog section. Scope names the binary
where one applies (`fix(audio-preview): ...`). Breaking changes take `!` or a
`BREAKING CHANGE:` footer.

Merging squashes, so the PR title is the subject that lands on main and the only
one release-please reads: one changelog entry per squash, taken from that title.
The body is GitHub's list of the branch's commit messages, and `!`,
`BREAKING CHANGE:` and `Release-As:` are parsed only as footers at the bottom of
the squashed message, so a footer written into an intermediate commit is inert.
A PR carrying more than one release-relevant change is split, or carries a
`BEGIN_COMMIT_OVERRIDE` block in its PR body, which release-please reads from
the pull request over the API rather than from the commit.

Explain why the change exists; the diff already shows what. No ticket numbers.
No `Co-Authored-By` trailers. No checklists or "Summary" sections.

## Releasing

release-please, manifest mode, one package for the repository, `1.0.0-rc.N`
prereleases tagged `vX.Y.Z`. Publishing the release triggers the image build.
release-please runs with a DMF Access app token (`DMF_ACCESS_CLIENT_ID`
variable, `DMF_ACCESS_PRIVATE_KEY` secret), and that is load-bearing: a
release published with the default `GITHUB_TOKEN` starts no further workflow
and no version-tagged image appears.

## Before finishing

The image is the deliverable, so verify it builds. A change to the sources or
the Dockerfile is not done until `docker build` succeeds.
